begin;
-- Replace existing function bodies in place to preserve callers and privilege grants.
create or replace function analytics_private.valid_properties(n text,p jsonb) returns boolean
language sql immutable security invoker set search_path='' as $$
 select jsonb_typeof(p)='object' and
 (not (p ? 'duration_seconds') or case when jsonb_typeof(p->'duration_seconds')='number' then (p->>'duration_seconds')::numeric>0 and (p->>'duration_seconds')::numeric<=86400 else false end) and
 (not (p ? 'error_code') or p->>'error_code' in ('none','network','unsupported_format','file_too_large','file_access','conversion','publication','storage','purchase_unavailable','verification','unknown','voice_resources','checksum','synthesis','download_unavailable')) and
 case n
 when 'app_open' then p='{}'
 when 'screen_view' then p-array['screen']='{}' and p->>'screen' in ('library','reader','listening','import','settings','web_transfer','paywall','help','voices')
 when 'app_foreground_duration' then p-array['duration_seconds']='{}' and p ? 'duration_seconds'
 when 'screen_duration' then p-array['screen','duration_seconds']='{}' and p ? 'duration_seconds' and p->>'screen' in ('library','reader','listening','import','settings','web_transfer','paywall','help','voices')
 when 'reading_duration' then p-array['reading_mode','duration_seconds']='{}' and p ? 'duration_seconds' and p->>'reading_mode' in ('vertical_scroll','horizontal_pagination')
 when 'listening_duration' then p-array['app_state','duration_seconds']='{}' and p ? 'duration_seconds' and p->>'app_state' in ('foreground','background')
 when 'paywall_view' then p-array['entry']='{}' and p->>'entry' in ('launch','reader','listening','settings')
 when 'import_started' then p-array['format','source','operation_id']='{}' and p->>'format' in ('txt','epub') and p->>'source' in ('device','external','web_transfer','bundled') and p->>'operation_id' ~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-8][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$'
 when 'import_result' then p-array['format','source','operation_id','result','error_code']='{}' and p->>'format' in ('txt','epub') and p->>'source' in ('device','external','web_transfer','bundled') and p->>'operation_id' ~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-8][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$' and p->>'result' in ('success','failure','cancelled')
 when 'transfer_receive_result' then p-array['result','error_code']='{}' and p->>'result' in ('success','failure','cancelled','no_files')
 when 'purchase_result' then p-array['product_type','result','error_code']='{}' and p->>'product_type' in ('monthly','annual','lifetime') and p->>'result' in ('success','failure','cancelled','pending')
 when 'restore_purchase_result' then p-array['result','error_code']='{}' and p->>'result' in ('success','failure','cancelled','no_purchases')
 when 'voice_selected' then p-array['voice_id']='{}' and p->>'voice_id' in ('system','af','af_bella','af_nicole','af_sarah','af_sky','am_adam','am_michael','bf_emma','bf_isabella','bm_george','bm_lewis')
 when 'voice_deleted' then p-array['voice_id']='{}' and p->>'voice_id' in ('system','af','af_bella','af_nicole','af_sarah','af_sky','am_adam','am_michael','bf_emma','bf_isabella','bm_george','bm_lewis')
 when 'voice_playback_started' then p-array['voice_id']='{}' and p->>'voice_id' in ('system','af','af_bella','af_nicole','af_sarah','af_sky','am_adam','am_michael','bf_emma','bf_isabella','bm_george','bm_lewis')
 when 'voice_preview_result' then p-array['voice_id','result','error_code']='{}' and p->>'voice_id' in ('system','af','af_bella','af_nicole','af_sarah','af_sky','am_adam','am_michael','bf_emma','bf_isabella','bm_george','bm_lewis') and p->>'result' in ('success','failure','cancelled')
 when 'voice_download_started' then p-array['voice_id','operation_id']='{}' and p->>'voice_id' in ('system','af','af_bella','af_nicole','af_sarah','af_sky','am_adam','am_michael','bf_emma','bf_isabella','bm_george','bm_lewis') and p->>'operation_id' ~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-8][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$'
 when 'voice_download_result' then p-array['voice_id','operation_id','result','error_code']='{}' and p->>'voice_id' in ('system','af','af_bella','af_nicole','af_sarah','af_sky','am_adam','am_michael','bf_emma','bf_isabella','bm_george','bm_lewis') and p->>'operation_id' ~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-8][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$' and p->>'result' in ('success','failure','cancelled')
 when 'voice_usage_duration' then p-array['voice_id','duration_seconds','app_state']='{}' and p->>'voice_id' in ('system','af','af_bella','af_nicole','af_sarah','af_sky','am_adam','am_michael','bf_emma','bf_isabella','bm_george','bm_lewis') and p ? 'duration_seconds' and p->>'app_state' in ('foreground','background')
 else false end
$$;

alter table analytics_private.events drop constraint events_event_name_check;
alter table analytics_private.events add constraint events_event_name_check check(event_name in (
 'app_open','app_foreground_duration','screen_view','screen_duration','reading_duration','listening_duration',
 'import_started','import_result','transfer_receive_result','paywall_view','purchase_result','restore_purchase_result',
 'voice_selected','voice_preview_result','voice_download_started','voice_download_result','voice_deleted','voice_playback_started','voice_usage_duration'));

-- Voice attribution is separate from listening_duration and never contributes to overall totals.
create or replace function analytics_private.snapshot(p_from date,p_to date,p_app_version text,p_os_version text)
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
 voices as (
 select properties->>'voice_id' voice_id,
 count(*) filter(where event_name='voice_selected') selections,
 count(*) filter(where event_name='voice_preview_result') previews,
 count(*) filter(where event_name='voice_preview_result' and properties->>'result'='success') preview_successes,
 count(*) filter(where event_name='voice_download_started') downloads_started,
 count(*) filter(where event_name='voice_download_result' and properties->>'result'='success') download_successes,
 count(*) filter(where event_name='voice_download_result' and properties->>'result'='failure') download_failures,
 count(*) filter(where event_name='voice_deleted') deletions,
 count(*) filter(where event_name='voice_playback_started') playback_starts,
 coalesce(sum((properties->>'duration_seconds')::numeric) filter(where event_name='voice_usage_duration'),0) listening_seconds,
 count(distinct analytics_id) devices
 from base where event_name in ('voice_selected','voice_preview_result','voice_download_started','voice_download_result','voice_deleted','voice_playback_started','voice_usage_duration')
 group by properties->>'voice_id'),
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
 'voices',coalesce((select jsonb_agg(to_jsonb(v) order by voice_id) from voices v),'[]'),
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
commit;
