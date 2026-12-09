\set ON_ERROR_STOP on
begin;
create function pg_temp.check_true(ok boolean, label text) returns void language plpgsql as $$
begin if ok is distinct from true then raise exception 'assertion failed: %', label; end if; end $$;
create function pg_temp.event(eid uuid, aid uuid, stamp timestamptz, name text default 'app_open', properties jsonb default '{}', os int default 26)
returns jsonb language sql as $$ select jsonb_build_object('event_id',eid,'analytics_id',aid,'occurred_at',stamp,
'app_version','1.1.0','schema_version',1,'os_version',jsonb_build_object('major',os,'minor',4,'patch',0),'payload',jsonb_build_object('name',name)||properties) $$;
set local role service_role;
do $$
declare
 a uuid := '11111111-1111-4111-8111-111111111111';
 b uuid := '22222222-2222-4222-8222-222222222222';
 operation uuid := '33333333-3333-4333-8333-333333333333';
 today date := (now() at time zone 'Asia/Shanghai')::date;
 stamp timestamptz := ((now() at time zone 'Asia/Shanghai')::date::timestamp at time zone 'Asia/Shanghai')-interval '1 hour';
 payload jsonb; events jsonb := '[]'; r jsonb; s jsonb; v jsonb; invalid jsonb;
begin
 for payload in select value from jsonb_array_elements(jsonb_build_array(
  '{"name":"voice_selected","voice_id":"af"}'::jsonb,
  '{"name":"voice_preview_result","voice_id":"af","result":"success"}'::jsonb,
  '{"name":"voice_preview_result","voice_id":"af","result":"failure","error_code":"synthesis"}'::jsonb,
  jsonb_build_object('name','voice_download_started','voice_id','af','operation_id',operation),
  jsonb_build_object('name','voice_download_result','voice_id','af','operation_id',operation,'result','success'),
  jsonb_build_object('name','voice_download_result','voice_id','af','operation_id',gen_random_uuid(),'result','failure','error_code','checksum'),
  jsonb_build_object('name','voice_download_result','voice_id','af','operation_id',gen_random_uuid(),'result','cancelled'),
  '{"name":"voice_deleted","voice_id":"af"}'::jsonb,
  '{"name":"voice_playback_started","voice_id":"af"}'::jsonb,
  '{"name":"voice_usage_duration","voice_id":"af","duration_seconds":30,"app_state":"foreground"}'::jsonb,
  '{"name":"voice_usage_duration","voice_id":"af","duration_seconds":45,"app_state":"background"}'::jsonb,
  '{"name":"listening_duration","duration_seconds":75,"app_state":"background"}'::jsonb,
  '{"name":"screen_view","screen":"voices"}'::jsonb
 )) loop
  events := events || jsonb_build_array(pg_temp.event(gen_random_uuid(),a,stamp,payload->>'name',payload-'name'));
 end loop;
 r := public.analytics_ingest(a,repeat('a',64),repeat('1',64),events,0);
 perform pg_temp.check_true(not exists(select from jsonb_array_elements(r->'results') x where x->>'status'<>'accepted'),'all voice events accepted');
 r := public.analytics_ingest(b,repeat('b',64),repeat('2',64),jsonb_build_array(
  pg_temp.event(gen_random_uuid(),b,stamp,'voice_selected','{"voice_id":"system"}',27),
  pg_temp.event(gen_random_uuid(),b,stamp,'voice_selected','{"voice_id":"af"}',27)),0);
 s := public.analytics_summary(today-1,today,'','');
 select value into v from jsonb_array_elements(s->'voices') where value->>'voice_id'='af';
 perform pg_temp.check_true(v=jsonb_build_object('voice_id','af','selections',2,'previews',2,'preview_successes',1,'downloads_started',1,'download_successes',1,'download_failures',1,'deletions',1,'playback_starts',1,'listening_seconds',75,'devices',2),'exact voice aggregate shape and device deduplication');
 perform pg_temp.check_true((s->'overview'->>'listening_seconds')::numeric=75,'voice attribution must not double overall listening totals');
 perform pg_temp.check_true(jsonb_array_length(s->'durations')=1,'voice attribution not added to duration dimensions');
 perform pg_temp.check_true((select sum((x->>'listening_seconds')::numeric) from jsonb_array_elements(s->'daily') x)=75,'voice attribution not added to daily totals');
 perform pg_temp.check_true((select (x->>'devices')::int from jsonb_array_elements(public.analytics_summary(today-1,today,'','26')->'voices') x where x->>'voice_id'='af')=1,'voice OS filtering uses event OS');
 perform pg_temp.check_true(public.analytics_summary(today-1,today,'9.9.9','')->'voices'='[]','voice app version filter and empty shape');
 perform pg_temp.check_true(not exists(select from analytics_private.events where properties ? 'name'),'DB properties omit API event name');
 perform pg_temp.check_true(s->'voices' is not null and not ((s->'voices')::text like '%'||a::text||'%'),'aggregate excludes identity');
 for invalid in select value from jsonb_array_elements('[
  {"voice_id":"private voice"}, {"voice_id":"com.apple.voice.private"}, {"voice_id":"AF"}, {"voice_id":null},
  {"voice_id":"af","voice_name":"Private"}, {"voice_id":"af","text":"Book text"}, {"voice_id":"af","url":"https://private.test"}
 ]') loop
  perform pg_temp.check_true(analytics_private.valid_properties('voice_selected',invalid) is not true,'DB rejects arbitrary voice identifiers and PII');
  begin
   insert into analytics_private.events(event_id,analytics_id,occurred_at,app_version,event_name,properties)
   values(gen_random_uuid(),a,stamp,'1.1.0','voice_selected',invalid);
   raise exception 'database accepted invalid voice properties';
  exception when check_violation then null; end;
 end loop;
 perform pg_temp.check_true(analytics_private.valid_properties('voice_download_result','{"voice_id":"af","operation_id":"private","result":"success"}') is not true,'DB validates operation UUID');
 perform pg_temp.check_true(analytics_private.valid_properties('voice_preview_result','{"voice_id":"af","result":"success","error_code":"private"}') is not true,'DB validates error enum');
 perform pg_temp.check_true(analytics_private.valid_properties('voice_usage_duration','{"voice_id":"af","duration_seconds":-1,"app_state":"background"}') is not true,'DB preserves duration bounds');
 perform pg_temp.check_true(analytics_private.valid_properties('voice_usage_duration','{"voice_id":"af","duration_seconds":30,"app_state":"unknown"}') is not true,'DB validates app state');
 perform pg_temp.check_true(not has_function_privilege('anon','analytics_private.snapshot(date,date,text,text)','EXECUTE'),'snapshot remains service-only');
 perform pg_temp.check_true(not has_function_privilege('authenticated','analytics_private.valid_properties(text,jsonb)','EXECUTE'),'validation remains service-only');
 perform public.analytics_maintenance();
 perform pg_temp.check_true((select data->'voices' is not null from analytics_private.daily_metrics where day=today-1),'new daily snapshots retain voice aggregates');
end $$;
rollback;
