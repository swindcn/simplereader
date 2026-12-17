-- All smoke-test identities and events are rolled back, never retained in reports.
begin;
set local role service_role;
do $$
declare
  device uuid := gen_random_uuid();
  event uuid := gen_random_uuid();
  events jsonb;
  result jsonb;
begin
  events := jsonb_build_array(jsonb_build_object(
    'event_id', event, 'analytics_id', device, 'occurred_at', now(),
    'app_version', '1.1.0', 'os_version', jsonb_build_object('major', 26, 'minor', 5, 'patch', 0),
    'schema_version', 1, 'payload', jsonb_build_object('name', 'voice_selected', 'voice_id', 'system')));
  result := public.analytics_ingest(device, repeat('a',64), repeat('b',64), events, 0);
  if not (result::text like '%accepted%') then raise exception 'ingest_smoke_failed'; end if;
  result := public.analytics_ingest(device, repeat('a',64), repeat('b',64), events, 0);
  if not (result::text like '%duplicate%') then raise exception 'dedup_smoke_failed'; end if;
  if (select count(*) from analytics_private.events where event_id=event) <> 1 then
    raise exception 'event_count_smoke_failed';
  end if;
  if analytics_private.valid_properties('voice_selected', '{"voice_id":"system","book_title":"forbidden"}'::jsonb) is true then
    raise exception 'property_allowlist_smoke_failed';
  end if;
end $$;
rollback;
