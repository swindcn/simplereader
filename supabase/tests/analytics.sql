\set ON_ERROR_STOP on
begin;
create function pg_temp.check_true(ok boolean, label text) returns void language plpgsql as $$
begin if ok is distinct from true then raise exception 'assertion failed: %', label; end if; end $$;
create function pg_temp.event(eid uuid, aid uuid, stamp timestamptz, name text default 'app_open', properties jsonb default '{}', os int default 26)
returns jsonb language sql as $$ select jsonb_build_object('event_id',eid,'analytics_id',aid,'occurred_at',stamp,
'app_version','1.1.0','schema_version',1,'os_version',jsonb_build_object('major',os,'minor',4,'patch',0),'payload',jsonb_build_object('name',name)||properties) $$;
set local role service_role;
do $$
declare a uuid := '11111111-1111-4111-8111-111111111111'; b uuid := '22222222-2222-4222-8222-222222222222';
 e uuid := '33333333-3333-4333-8333-333333333333'; r jsonb; s jsonb; i int;
 today date := (now() at time zone 'Asia/Shanghai')::date;
begin
 r := public.analytics_ingest(a,repeat('a',64),repeat('1',64),jsonb_build_array(pg_temp.event(e,a,now()-interval '2 hours')),0);
 perform pg_temp.check_true(r->'results'->0->>'status'='accepted','first batch accepted');
 r := public.analytics_ingest(a,repeat('a',64),repeat('1',64),jsonb_build_array(pg_temp.event(e,a,now()-interval '2 hours')),0);
 perform pg_temp.check_true(r->'results'->0->>'status'='duplicate','event idempotency');
 r := public.analytics_ingest(a,repeat('b',64),repeat('1',64),'[]',0);
 perform pg_temp.check_true(r->>'error'='invalid_credentials','credential cannot be replaced');
 r := public.analytics_ingest(b,repeat('b',64),repeat('2',64),jsonb_build_array(pg_temp.event(e,b,now())),0);
 perform pg_temp.check_true(r->'results'->0->>'status'='rejected','cross-device event ID is not accepted as duplicate');
 r := public.analytics_ingest(a,repeat('a',64),repeat('1',64),jsonb_build_array(pg_temp.event(gen_random_uuid(),a,now()-interval '1 hour','app_open','{}',27)),0);
 r := public.analytics_ingest(b,repeat('b',64),repeat('2',64),jsonb_build_array(
 pg_temp.event(gen_random_uuid(),b,now()-interval '10 minutes'),
 pg_temp.event(gen_random_uuid(),b,now()-interval '10 minutes','reading_duration','{"duration_seconds":30,"reading_mode":"vertical_scroll"}'),
 pg_temp.event(gen_random_uuid(),b,now()-interval '10 minutes','listening_duration','{"duration_seconds":60,"app_state":"background"}'),
 pg_temp.event(gen_random_uuid(),b,now()-interval '10 minutes','screen_view','{"screen":"reader"}')
 ),1);
 s := public.analytics_summary(today-2,today,'','');
 perform pg_temp.check_true((s->'overview'->>'active_devices')::int=2,'range activity deduplicated');
 perform pg_temp.check_true((s->'overview'->>'reading_seconds')::numeric=30,'reading sum');
 perform pg_temp.check_true((s->'overview'->>'listening_seconds')::numeric=60,'actual listening sum');
 perform pg_temp.check_true((select (x->>'active_devices')::int from jsonb_array_elements(s->'daily') x where x->>'day'=(today-1)::text)=0,'empty dates must not inherit all devices');
 perform pg_temp.check_true(jsonb_array_length(s->'system_versions')=2,'last-active iOS distribution');
 perform pg_temp.check_true((select sum((x->>'devices')::int) from jsonb_array_elements(s->'system_versions') x)=2,'one OS group per device');
 perform pg_temp.check_true((public.analytics_summary(today-2,today,'','27')->'overview'->>'active_devices')::int=1,'OS major filter');
 perform pg_temp.check_true((public.analytics_summary(today-2,today,'','26')->'overview'->>'dau')::int=1,'daily OS filter uses latest OS per device');
 perform pg_temp.check_true(public.analytics_summary(today-59,today-59,'','')->'overview'->'mau'='null'::jsonb,'incomplete rolling history must be unavailable, not zero');
 perform pg_temp.check_true(not has_schema_privilege('anon','analytics_private','USAGE'),'private schema hidden from anon');
 perform pg_temp.check_true(not has_table_privilege('authenticated','analytics_private.events','SELECT'),'raw data hidden from authenticated users');
 perform pg_temp.check_true(not has_function_privilege('anon','public.analytics_ingest(uuid,text,text,jsonb,integer)','EXECUTE'),'ingest RPC is service-only');
 perform pg_temp.check_true(not has_function_privilege('authenticated','public.analytics_summary(date,date,text,text)','EXECUTE'),'summary RPC is service-only');
 begin
  insert into analytics_private.events(event_id,analytics_id,occurred_at,app_version,os_version,event_name,properties)
  values(gen_random_uuid(),a,now(),'1.1.0','26.4.0','app_open','{"book_title":"must never persist"}');
  raise exception 'database accepted non-whitelisted business text';
 exception when check_violation then null; end;
 for i in 1..32 loop r := public.analytics_ingest(a,repeat('a',64),repeat('1',64),'[]',0); end loop;
 perform pg_temp.check_true(r->>'error'='rate_limited','transactional identity throttle');
 perform public.analytics_maintenance();
 perform pg_temp.check_true((select count(*) from analytics_private.daily_metrics)>0,'daily snapshots materialized');
 perform pg_temp.check_true(not exists(select from analytics_private.daily_metrics where data ?| array['audit','quality','filters','retention']),'transient management data cannot bypass retention in snapshots');
 perform pg_temp.check_true(jsonb_array_length(public.analytics_history(today-2,today))>0,'historical daily snapshots');
 r := public.analytics_ingest(b,repeat('b',64),repeat('2',64),jsonb_build_array(pg_temp.event(gen_random_uuid(),b,now()-interval '1 day')),0);
 perform public.analytics_maintenance();
 perform pg_temp.check_true((select (data->'overview'->>'new_devices')::int from analytics_private.daily_metrics where day=today)=1,'late first seen must invalidate previous new-device day');
 r := public.analytics_ingest('44444444-4444-4444-8444-444444444444',repeat('c',64),repeat('3',64),jsonb_build_array(
 pg_temp.event(gen_random_uuid(),'44444444-4444-4444-8444-444444444444',now()-interval '2 days'),
 pg_temp.event(gen_random_uuid(),'44444444-4444-4444-8444-444444444444',now()-interval '1 day')),0);
 s := public.analytics_summary(today-2,today,'','');
 perform pg_temp.check_true((select (x->'rates'->>'day_1')::numeric from jsonb_array_elements(s->'retention') x where x->>'day'=(today-2)::text)=100,'day-one cohort retention');
 insert into analytics_private.events(event_id,analytics_id,occurred_at,app_version,os_version,event_name,properties)
 values(gen_random_uuid(),b,now()-interval '61 days','1.1.0','26.4.0','app_open','{}');
 insert into analytics_private.daily_metrics(day,data) values(today-interval '3 years','{}');
 perform public.analytics_maintenance();
 perform pg_temp.check_true(not exists(select 1 from analytics_private.events where occurred_at<now()-interval '60 days'),'raw retention');
 perform pg_temp.check_true(not exists(select 1 from analytics_private.daily_metrics where day<today-interval '2 years'),'aggregate retention');
 update analytics_private.devices set first_seen_at=now()-interval '90 days',last_received_at=now()-interval '61 days' where id=b;
 perform public.analytics_maintenance();
 r := public.analytics_ingest(b,repeat('c',64),repeat('2',64),'[]',0);
 perform pg_temp.check_true(r->>'error'='invalid_credentials','minimal identity binding must outlive raw event retention');
end $$;
rollback;
