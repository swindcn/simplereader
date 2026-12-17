create table public.catalog_request_limits (
  device_id uuid primary key references public.transfer_devices(id) on delete cascade,
  window_start timestamptz not null default now(),
  request_count integer not null default 1 check(request_count > 0)
);
alter table public.catalog_request_limits enable row level security;
revoke all on public.catalog_request_limits from public,anon,authenticated;
grant select,insert,update,delete on public.catalog_request_limits to service_role;

create function public.check_catalog_rate_limit(p_device_id uuid)
returns void language plpgsql security invoker set search_path='' as $$
declare requests integer;
begin
  insert into public.catalog_request_limits as stored(device_id) values(p_device_id)
  on conflict(device_id) do update set
    window_start=case when stored.window_start <= now()-interval '5 minutes' then now() else stored.window_start end,
    request_count=case when stored.window_start <= now()-interval '5 minutes' then 1 else stored.request_count+1 end
  returning request_count into requests;
  if requests > 120 then raise exception 'rate_limited'; end if;
end $$;

create index catalog_ticket_retention on public.catalog_download_reservations(created_at);
create function public.maintain_catalog_downloads()
returns void language plpgsql security invoker set search_path='' as $$
begin
  update public.catalog_download_reservations set state='expired' where state='active' and expires_at<=now();
  delete from public.catalog_download_reservations where state<>'active' and created_at<now()-interval '30 days';
  delete from public.catalog_request_limits where window_start<now()-interval '1 day';
  -- Permanent same-book retry rights are not maintenance data.
end $$;
revoke all on function public.check_catalog_rate_limit(uuid),public.maintain_catalog_downloads() from public,anon,authenticated;
grant execute on function public.check_catalog_rate_limit(uuid),public.maintain_catalog_downloads() to service_role;
do $schedule$ begin
  if exists(select 1 from pg_catalog.pg_namespace where nspname='cron') then
    perform cron.schedule('lucidread-catalog-maintenance','17 * * * *','select public.maintain_catalog_downloads()');
  end if;
end $schedule$;
