begin;
create schema analytics_private;
revoke all on schema analytics_private from public, anon, authenticated;
grant usage on schema analytics_private to service_role;

create function analytics_private.valid_properties(n text,p jsonb) returns boolean
language sql immutable security invoker set search_path='' as $$
 select jsonb_typeof(p)='object' and
 (not (p ? 'duration_seconds') or case when jsonb_typeof(p->'duration_seconds')='number' then (p->>'duration_seconds')::numeric>0 and (p->>'duration_seconds')::numeric<=86400 else false end) and
 (not (p ? 'error_code') or p->>'error_code' in ('none','network','unsupported_format','file_too_large','file_access','conversion','publication','storage','purchase_unavailable','verification','unknown')) and
 case n
 when 'app_open' then p='{}'
 when 'screen_view' then p-array['screen']='{}' and p->>'screen' in ('library','reader','listening','import','settings','web_transfer','paywall','help')
 when 'app_foreground_duration' then p-array['duration_seconds']='{}' and p ? 'duration_seconds'
 when 'screen_duration' then p-array['screen','duration_seconds']='{}' and p ? 'duration_seconds' and p->>'screen' in ('library','reader','listening','import','settings','web_transfer','paywall','help')
 when 'reading_duration' then p-array['reading_mode','duration_seconds']='{}' and p ? 'duration_seconds' and p->>'reading_mode' in ('vertical_scroll','horizontal_pagination')
 when 'listening_duration' then p-array['app_state','duration_seconds']='{}' and p ? 'duration_seconds' and p->>'app_state' in ('foreground','background')
 when 'paywall_view' then p-array['entry']='{}' and p->>'entry' in ('launch','reader','listening','settings')
 when 'import_started' then p-array['format','source','operation_id']='{}' and p->>'format' in ('txt','epub') and p->>'source' in ('device','external','web_transfer','bundled') and p->>'operation_id' ~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-8][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$'
 when 'import_result' then p-array['format','source','operation_id','result','error_code']='{}' and p->>'format' in ('txt','epub') and p->>'source' in ('device','external','web_transfer','bundled') and p->>'operation_id' ~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-8][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$' and p->>'result' in ('success','failure','cancelled')
 when 'transfer_receive_result' then p-array['result','error_code']='{}' and p->>'result' in ('success','failure','cancelled','no_files')
 when 'purchase_result' then p-array['product_type','result','error_code']='{}' and p->>'product_type' in ('monthly','annual','lifetime') and p->>'result' in ('success','failure','cancelled','pending')
 when 'restore_purchase_result' then p-array['result','error_code']='{}' and p->>'result' in ('success','failure','cancelled','no_purchases')
 else false end
$$;

create table analytics_private.devices (
 id uuid primary key, credential_hash text not null check(credential_hash ~ '^[0-9a-f]{64}$'),
 first_seen_at timestamptz, first_app_version text, first_os_version text,
 last_received_at timestamptz not null default now()
);
create table analytics_private.events (
 event_id uuid primary key, analytics_id uuid not null references analytics_private.devices(id) on delete cascade,
 occurred_at timestamptz not null, received_at timestamptz not null default now(),
 app_version text not null check(app_version ~ '^\d{1,3}\.\d{1,3}\.\d{1,3}$'), os_version text not null default 'unknown' check(os_version='unknown' or os_version ~ '^\d{1,3}\.\d{1,3}\.\d{1,3}$'), schema_version int not null default 1 check(schema_version in (0,1)),
 event_name text not null check(event_name in ('app_open','app_foreground_duration','screen_view','screen_duration','reading_duration','listening_duration','import_started','import_result','transfer_receive_result','paywall_view','purchase_result','restore_purchase_result')),
 properties jsonb not null check(analytics_private.valid_properties(event_name,properties) is true)
);
create index analytics_events_time on analytics_private.events(occurred_at);
create index analytics_events_device_time on analytics_private.events(analytics_id,occurred_at);
create index analytics_active_time on analytics_private.events(occurred_at,analytics_id) where event_name='app_open';
create index analytics_active_device_time on analytics_private.events(analytics_id,occurred_at) where event_name='app_open';
create index analytics_devices_first_seen on analytics_private.devices(first_seen_at);
create table analytics_private.rate_limits (key text not null, bucket bigint not null, hits int not null, expires_at timestamptz not null, primary key(key,bucket));
create table analytics_private.quality (
 day date primary key, accepted bigint not null default 0, duplicates bigint not null default 0,
 rejected bigint not null default 0, late bigint not null default 0, last_received_at timestamptz
);
create table analytics_private.dirty_dates (day date primary key);
create table analytics_private.daily_metrics (day date primary key, data jsonb not null, calculated_at timestamptz not null default now());
create table analytics_private.maintenance_state (singleton boolean primary key default true check(singleton), completed_at timestamptz not null, processed_days int not null);
create table analytics_private.admin_audit_logs (id bigint generated always as identity primary key, admin_id uuid not null, action text not null check(action in ('summary','history')), occurred_at timestamptz not null default now());
alter table analytics_private.devices enable row level security;
alter table analytics_private.events enable row level security;
alter table analytics_private.rate_limits enable row level security;
alter table analytics_private.quality enable row level security;
alter table analytics_private.dirty_dates enable row level security;
alter table analytics_private.daily_metrics enable row level security;
alter table analytics_private.maintenance_state enable row level security;
alter table analytics_private.admin_audit_logs enable row level security;
revoke all on all tables in schema analytics_private from public,anon,authenticated;
grant select,insert,update,delete on all tables in schema analytics_private to service_role;
grant usage,select on all sequences in schema analytics_private to service_role;

create function analytics_private.consume_rate(p_key text,p_seconds int,p_limit int) returns boolean
language plpgsql security invoker set search_path='' as $$
declare n int; bucket_id bigint := floor(extract(epoch from now())/p_seconds);
begin
 insert into analytics_private.rate_limits(key,bucket,hits,expires_at)
 values(p_key,bucket_id,1,to_timestamp((bucket_id+1)*p_seconds))
 on conflict(key,bucket) do update set hits=analytics_private.rate_limits.hits+1 returning hits into n;
 return n<=p_limit;
end $$;
create function analytics_private.matches_os(version text,requested text) returns boolean
language sql immutable security invoker set search_path='' as $$
 select requested='' or version=requested or (requested ~ '^\d+$' and split_part(version,'.',1)=requested)
$$;

create function public.analytics_ingest(p_id uuid,p_hash text,p_rate_key text,p_events jsonb,p_rejected int)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare existing text; item jsonb; result jsonb := '[]'; inserted uuid; owner_id uuid;
 stamp timestamptz; prior_first timestamptz; os text; a int:=0; d int:=0; r int:=p_rejected; l int:=0;
begin
 if p_hash !~ '^[0-9a-f]{64}$' or p_rate_key !~ '^[0-9a-f]{64}$' or jsonb_typeof(p_events)<>'array' or jsonb_array_length(p_events)>50 or p_rejected not between 0 and 50 then
  return jsonb_build_object('error','invalid_batch');
 end if;
 -- Return errors instead of raising, so failed requests still consume their rate budget.
 if not analytics_private.consume_rate('ingest-ip:'||p_rate_key,60,120) or not analytics_private.consume_rate('identity:'||p_id::text,60,30) then
  return jsonb_build_object('error','rate_limited');
 end if;
 select credential_hash into existing from analytics_private.devices where id=p_id;
 if existing is null then
  if not analytics_private.consume_rate('registration-ip:'||p_rate_key,3600,20) or not analytics_private.consume_rate('registration-global',3600,1000) then
   return jsonb_build_object('error','rate_limited');
  end if;
  insert into analytics_private.devices(id,credential_hash) values(p_id,p_hash) on conflict(id) do nothing;
  select credential_hash into existing from analytics_private.devices where id=p_id;
 end if;
 if existing<>p_hash then return jsonb_build_object('error','invalid_credentials'); end if;
 update analytics_private.devices set last_received_at=now() where id=p_id;
 for item in select value from jsonb_array_elements(p_events) loop
  stamp:=(item->>'occurred_at')::timestamptz;
  os:=coalesce((item->'os_version'->>'major')||'.'||(item->'os_version'->>'minor')||'.'||(item->'os_version'->>'patch'),'unknown');
  if item->>'analytics_id'<>p_id::text or stamp<now()-interval '7 days' or stamp>now()+interval '5 minutes' then
   result:=result||jsonb_build_array(jsonb_build_object('event_id',item->>'event_id','status','rejected')); r:=r+1; continue;
  end if;
  inserted:=null;
  insert into analytics_private.events(event_id,analytics_id,occurred_at,app_version,os_version,schema_version,event_name,properties)
  values((item->>'event_id')::uuid,p_id,stamp,item->>'app_version',os,(item->>'schema_version')::int,item->'payload'->>'name',(item->'payload')-'name')
  on conflict(event_id) do nothing returning event_id into inserted;
  if inserted is null then
   select analytics_id into owner_id from analytics_private.events where event_id=(item->>'event_id')::uuid;
   if owner_id=p_id then d:=d+1; else r:=r+1; end if;
   result:=result||jsonb_build_array(jsonb_build_object('event_id',item->>'event_id','status',case when owner_id=p_id then 'duplicate' else 'rejected' end));
  else
   a:=a+1; if stamp<now()-interval '5 minutes' then l:=l+1; end if;
   select first_seen_at into prior_first from analytics_private.devices where id=p_id;
   if prior_first is not null and stamp<prior_first then
    insert into analytics_private.dirty_dates values((prior_first at time zone 'Asia/Shanghai')::date) on conflict do nothing;
   end if;
   update analytics_private.devices set
    first_app_version=case when first_seen_at is null or stamp<first_seen_at then item->>'app_version' else first_app_version end,
    first_os_version=case when first_seen_at is null or stamp<first_seen_at then os else first_os_version end,
    first_seen_at=least(first_seen_at,stamp) where id=p_id;
   insert into analytics_private.dirty_dates values((stamp at time zone 'Asia/Shanghai')::date) on conflict do nothing;
   result:=result||jsonb_build_array(jsonb_build_object('event_id',item->>'event_id','status','accepted'));
  end if;
 end loop;
 insert into analytics_private.quality(day,accepted,duplicates,rejected,late,last_received_at)
 values((now() at time zone 'Asia/Shanghai')::date,a,d,r,l,now())
 on conflict(day) do update set accepted=analytics_private.quality.accepted+a,duplicates=analytics_private.quality.duplicates+d,
 rejected=analytics_private.quality.rejected+r,late=analytics_private.quality.late+l,last_received_at=now();
 return jsonb_build_object('results',result);
end $$;

create function analytics_private.snapshot(p_from date,p_to date,p_app_version text,p_os_version text)
returns jsonb language sql stable security invoker set search_path='' as $$
with bounds as (select p_from::timestamp at time zone 'Asia/Shanghai' lo,(p_to+1)::timestamp at time zone 'Asia/Shanghai' hi),
 all_events as (select e.* from analytics_private.events e,bounds b where e.occurred_at>=b.lo and e.occurred_at<b.hi and (p_app_version='' or e.app_version=p_app_version)),
 base as (select * from all_events where analytics_private.matches_os(os_version,p_os_version)),
 last_active as (select distinct on(analytics_id) analytics_id,os_version from all_events where event_name='app_open' order by analytics_id,occurred_at desc,event_id desc),
 active as (select * from last_active where analytics_private.matches_os(os_version,p_os_version)),
 rolling as (select distinct on(e.analytics_id,n) e.analytics_id,e.os_version,n from analytics_private.events e cross join bounds b cross join unnest(array[1,7,30]) n where e.event_name='app_open' and e.occurred_at>=b.hi-n*interval '1 day' and e.occurred_at<b.hi and (p_app_version='' or e.app_version=p_app_version) order by e.analytics_id,n,e.occurred_at desc,e.event_id desc),
 day_active_last as (select distinct on((occurred_at at time zone 'Asia/Shanghai')::date,analytics_id) (occurred_at at time zone 'Asia/Shanghai')::date as day,analytics_id,os_version from all_events where event_name='app_open' order by (occurred_at at time zone 'Asia/Shanghai')::date,analytics_id,occurred_at desc,event_id desc),
 daily_active as (select day,count(*) active_devices from day_active_last where analytics_private.matches_os(os_version,p_os_version) group by day),
 daily_first as (select (first_seen_at at time zone 'Asia/Shanghai')::date as day,count(*) new_devices from analytics_private.devices d,bounds b
 where d.first_seen_at>=b.lo and d.first_seen_at<b.hi and (p_app_version='' or d.first_app_version=p_app_version) and analytics_private.matches_os(d.first_os_version,p_os_version) group by 1),
 daily_time as (select (occurred_at at time zone 'Asia/Shanghai')::date as day,
 coalesce(sum((properties->>'duration_seconds')::numeric) filter(where event_name='reading_duration'),0) reading_seconds,
 coalesce(sum((properties->>'duration_seconds')::numeric) filter(where event_name='listening_duration'),0) listening_seconds from base where event_name in ('reading_duration','listening_duration') group by 1),
 daily as (select days.bucket::date as day,coalesce(a.active_devices,0) active_devices,coalesce(f.new_devices,0) new_devices,coalesce(t.reading_seconds,0) reading_seconds,coalesce(t.listening_seconds,0) listening_seconds
 from generate_series(p_from::timestamp,p_to::timestamp,interval '1 day') as days(bucket)
 left join daily_active a on a.day=days.bucket::date left join daily_first f on f.day=days.bucket::date left join daily_time t on t.day=days.bucket::date),
 versions as (select os_version version,count(*) devices,round(count(*)*100.0/nullif((select count(*) from active),0),2) percentage from active group by os_version),
 screens as (select properties->>'screen' screen,count(distinct analytics_id) filter(where event_name='screen_view') devices,count(*) filter(where event_name='screen_view') visits,
 coalesce(sum((properties->>'duration_seconds')::numeric) filter(where event_name='screen_duration'),0) seconds from base where event_name in ('screen_view','screen_duration') group by properties->>'screen'),
 durations as (select event_name,coalesce(properties->>'reading_mode',properties->>'app_state','') dimension,count(distinct analytics_id) devices,
 sum((properties->>'duration_seconds')::numeric) seconds from base where event_name in ('reading_duration','listening_duration') group by event_name,coalesce(properties->>'reading_mode',properties->>'app_state','')),
 features as (select event_name,coalesce(properties->>'result','view') result,coalesce(properties->>'product_type',properties->>'format','') category,count(*) events from base where event_name in ('import_started','import_result','transfer_receive_result','paywall_view','purchase_result','restore_purchase_result') group by event_name,coalesce(properties->>'result','view'),coalesce(properties->>'product_type',properties->>'format','')),
 cohorts as (select (first_seen_at at time zone 'Asia/Shanghai')::date as day,array_agg(id) ids,count(*) devices from analytics_private.devices,bounds b
 where first_seen_at>=b.lo and first_seen_at<b.hi and (p_app_version='' or first_app_version=p_app_version) and analytics_private.matches_os(first_os_version,p_os_version) group by 1),
 retention as (select c.day,c.devices,
 (select jsonb_object_agg('day_'||n::text,case when c.day+n<=(now() at time zone 'Asia/Shanghai')::date then
 (select round(count(distinct e.analytics_id)*100.0/nullif(c.devices,0),2) from analytics_private.events e where e.analytics_id=any(c.ids) and e.event_name='app_open' and e.occurred_at>=((c.day+n)::timestamp at time zone 'Asia/Shanghai') and e.occurred_at<((c.day+n+1)::timestamp at time zone 'Asia/Shanghai')) else null end) from unnest(array[1,7,30]) n) rates from cohorts c)
select jsonb_build_object(
 'from',p_from,'to',p_to,'timezone','Asia/Shanghai','coverage','consented_reported_devices','updated_at',now(),
 'overview',jsonb_build_object('active_devices',(select count(*) from active),
 'dau',(select count(*) from rolling where n=1 and analytics_private.matches_os(os_version,p_os_version)),
 'wau',case when p_to-6>=(now() at time zone 'Asia/Shanghai')::date-59 then (select count(*) from rolling where n=7 and analytics_private.matches_os(os_version,p_os_version)) else null end,
 'mau',case when p_to-29>=(now() at time zone 'Asia/Shanghai')::date-59 then (select count(*) from rolling where n=30 and analytics_private.matches_os(os_version,p_os_version)) else null end,
 'new_devices',(select coalesce(sum(new_devices),0) from daily),
 'reading_seconds',coalesce((select sum((properties->>'duration_seconds')::numeric) from base where event_name='reading_duration'),0),
 'listening_seconds',coalesce((select sum((properties->>'duration_seconds')::numeric) from base where event_name='listening_duration'),0),
 'foreground_seconds',coalesce((select sum((properties->>'duration_seconds')::numeric) from base where event_name='app_foreground_duration'),0)),
 'daily',coalesce((select jsonb_agg(to_jsonb(d) order by day) from daily d),'[]'),
 'system_versions',coalesce((select jsonb_agg(to_jsonb(v) order by devices desc,version) from versions v),'[]'),
 'screens',coalesce((select jsonb_agg(to_jsonb(s) order by visits desc,screen) from screens s),'[]'),
 'durations',coalesce((select jsonb_agg(to_jsonb(d) order by event_name,dimension) from durations d),'[]'),
 'features',coalesce((select jsonb_agg(to_jsonb(f) order by event_name,result,category) from features f),'[]'),
 'retention',coalesce((select jsonb_agg(to_jsonb(r) order by day) from retention r),'[]'),
 'quality',jsonb_build_object('accepted',(select coalesce(sum(accepted),0) from analytics_private.quality where day between p_from and p_to),
 'duplicates',(select coalesce(sum(duplicates),0) from analytics_private.quality where day between p_from and p_to),
 'rejected',(select coalesce(sum(rejected),0) from analytics_private.quality where day between p_from and p_to),
 'late',(select coalesce(sum(late),0) from analytics_private.quality where day between p_from and p_to),
 'last_received_at',(select max(last_received_at) from analytics_private.quality),
 'pending_days',(select count(*) from analytics_private.dirty_dates),'last_aggregated_at',(select completed_at from analytics_private.maintenance_state where singleton)),
 'audit',coalesce((select jsonb_agg(to_jsonb(a) order by occurred_at desc) from (select action,occurred_at from analytics_private.admin_audit_logs order by occurred_at desc limit 20) a),'[]'),
 'filters',jsonb_build_object('app_versions',coalesce((select jsonb_agg(distinct app_version) from analytics_private.events where occurred_at>=now()-interval '60 days'),'[]'),
 'os_versions',coalesce((select jsonb_agg(distinct os_version) from analytics_private.events where event_name='app_open' and occurred_at>=now()-interval '60 days'),'[]'))
)
$$;
create function public.analytics_summary(p_from date,p_to date,p_app_version text default '',p_os_version text default '') returns jsonb
language plpgsql stable security invoker set search_path='' as $$
begin
 if p_from>p_to or p_from<(now() at time zone 'Asia/Shanghai')::date-59 or p_to>(now() at time zone 'Asia/Shanghai')::date then raise exception 'invalid analytics range'; end if;
 return analytics_private.snapshot(p_from,p_to,p_app_version,p_os_version);
end $$;
create function public.analytics_history(p_from date,p_to date) returns jsonb
language sql stable security invoker set search_path='' as $$
 select coalesce(jsonb_agg(jsonb_build_object('day',day,'overview',data->'overview','system_versions',data->'system_versions','calculated_at',calculated_at) order by day),'[]')
 from analytics_private.daily_metrics where day between greatest(p_from,((now() at time zone 'Asia/Shanghai')::date-interval '2 years')::date) and least(p_to,(now() at time zone 'Asia/Shanghai')::date)
$$;
create function public.analytics_audit(p_admin_id uuid,p_action text) returns void language sql security invoker set search_path='' as $$
 insert into analytics_private.admin_audit_logs(admin_id,action) values(p_admin_id,p_action)
$$;
create function public.analytics_maintenance() returns jsonb language plpgsql security invoker set search_path='' as $$
declare dirty record; processed int:=0;
begin
 perform pg_advisory_xact_lock(11223344,110);
 for dirty in select day from analytics_private.dirty_dates order by day limit 62 for update skip locked loop
  insert into analytics_private.daily_metrics(day,data,calculated_at) values(dirty.day,analytics_private.snapshot(dirty.day,dirty.day,'','')-array['audit','quality','filters','retention'],now())
  on conflict(day) do update set data=excluded.data,calculated_at=excluded.calculated_at;
  delete from analytics_private.dirty_dates where day=dirty.day; processed:=processed+1;
 end loop;
 delete from analytics_private.events where occurred_at<now()-interval '60 days';
 -- Retain only minimal authentication/first-seen metadata beyond the raw-event window.
 delete from analytics_private.devices where last_received_at<now()-interval '2 years';
 delete from analytics_private.daily_metrics where day<(now() at time zone 'Asia/Shanghai')::date-interval '2 years';
 delete from analytics_private.quality where day<(now() at time zone 'Asia/Shanghai')::date-interval '2 years';
 delete from analytics_private.rate_limits where expires_at<now()-interval '1 hour';
 delete from analytics_private.admin_audit_logs where occurred_at<now()-interval '90 days';
 insert into analytics_private.maintenance_state(singleton,completed_at,processed_days) values(true,now(),processed)
 on conflict(singleton) do update set completed_at=excluded.completed_at,processed_days=excluded.processed_days;
 return jsonb_build_object('processed_days',processed,'completed_at',now());
end $$;

revoke all on all functions in schema analytics_private from public,anon,authenticated;
grant execute on all functions in schema analytics_private to service_role;
revoke all on function public.analytics_ingest(uuid,text,text,jsonb,integer),public.analytics_summary(date,date,text,text),public.analytics_history(date,date),public.analytics_audit(uuid,text),public.analytics_maintenance() from public,anon,authenticated;
grant execute on function public.analytics_ingest(uuid,text,text,jsonb,integer),public.analytics_summary(date,date,text,text),public.analytics_history(date,date),public.analytics_audit(uuid,text),public.analytics_maintenance() to service_role;
do $$ begin
 if exists(select 1 from pg_extension where extname='pg_cron') then
  perform cron.schedule('lucidread-analytics-maintenance','*/15 * * * *','select public.analytics_maintenance()');
 end if;
end $$;
commit;
