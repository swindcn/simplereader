-- Business aggregates only. No analytics, purchase or device identifiers are retained here.
create table public.catalog_statistics_metadata (
  singleton boolean primary key default true check(singleton),
  started_at timestamptz not null default now()
);
insert into public.catalog_statistics_metadata(singleton) values(true);
create table public.catalog_download_daily (
  day date not null,
  catalog_book_id text not null,
  edition_version text not null,
  first_grants bigint not null default 0 check(first_grants >= 0),
  confirmed_completions bigint not null default 0 check(confirmed_completions >= 0),
  primary key(day,catalog_book_id,edition_version)
);
alter table public.catalog_download_reservations add column completed_at timestamptz;
alter table public.catalog_statistics_metadata enable row level security;
alter table public.catalog_download_daily enable row level security;
revoke all on public.catalog_statistics_metadata,public.catalog_download_daily from public,anon,authenticated;
grant select,insert,update,delete on public.catalog_statistics_metadata,public.catalog_download_daily to service_role;

create function public.aggregate_catalog_download() returns trigger
language plpgsql security invoker set search_path='' as $$
declare version text;
begin
  if TG_TABLE_NAME='catalog_download_grants' then
    select edition_version into version from public.catalog_items where id=new.catalog_book_id;
    insert into public.catalog_download_daily(day,catalog_book_id,edition_version,first_grants)
      values((now() at time zone 'UTC')::date,new.catalog_book_id,version,1)
      on conflict(day,catalog_book_id,edition_version) do update
      set first_grants=public.catalog_download_daily.first_grants+1;
  elsif new.completed_at is not null and old.completed_at is null then
    insert into public.catalog_download_daily(day,catalog_book_id,edition_version,confirmed_completions)
      values((new.completed_at at time zone 'UTC')::date,new.catalog_book_id,new.edition_version,1)
      on conflict(day,catalog_book_id,edition_version) do update
      set confirmed_completions=public.catalog_download_daily.confirmed_completions+1;
  end if;
  return new;
end $$;
create trigger catalog_grant_statistics after insert on public.catalog_download_grants
  for each row execute function public.aggregate_catalog_download();
create trigger catalog_completion_statistics after update of completed_at on public.catalog_download_reservations
  for each row execute function public.aggregate_catalog_download();

create or replace function public.complete_catalog_download(p_device_id uuid,p_reservation_id uuid)
returns void language plpgsql security invoker set search_path='' as $$
declare reservation public.catalog_download_reservations%rowtype;
begin
  perform 1 from public.transfer_devices where id=p_device_id for update;
  if not found then raise exception 'invalid_device_auth'; end if;
  select * into reservation from public.catalog_download_reservations
    where id=p_reservation_id and device_id=p_device_id for update;
  if not found then raise exception 'reservation_not_found'; end if;
  if reservation.state='completed' then return; end if;
  -- URL expiry does not invalidate an authenticated receipt for an already authorized ticket.
  -- Cancellation remains terminal; after retention no ticket is reconstructed from client claims.
  if reservation.state not in ('active','expired') or reservation.created_at<=now()-interval '30 days' then
    raise exception 'reservation_inactive';
  end if;
  update public.catalog_download_reservations set state='completed',completed_at=now()
    where id=p_reservation_id;
end $$;

create or replace function public.cancel_catalog_download(p_device_id uuid,p_reservation_id uuid)
returns void language plpgsql security invoker set search_path='' as $$
begin
  perform 1 from public.transfer_devices where id=p_device_id for update;
  if not found then raise exception 'invalid_device_auth'; end if;
  -- Expired tickets can receive late receipts, so cancellation must close them too.
  update public.catalog_download_reservations set state='cancelled'
    where id=p_reservation_id and device_id=p_device_id and state in ('active','expired');
end $$;

create function public.catalog_download_statistics(
  p_from date,p_to date,p_book_ids text[] default null,p_edition text default null,
  p_sort text default 'completions',p_page integer default 1,p_page_size integer default 25
) returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare result jsonb;
begin
  if p_from is null or p_to is null or p_to<p_from or p_to-p_from>365
    or p_to>(now() at time zone 'UTC')::date or p_sort not in ('completions','grants','book')
    or p_page not between 1 and 10000 or p_page_size not between 1 and 100
    or coalesce(array_length(p_book_ids,1),0)>5000 or length(p_edition)>100 then
    raise exception 'invalid_query';
  end if;
  with filtered as (
    select * from public.catalog_download_daily where day between p_from and p_to
      and (p_book_ids is null or catalog_book_id=any(p_book_ids))
      and (p_edition is null or edition_version=p_edition)
  ), books as (
    select catalog_book_id,edition_version,sum(first_grants) as first_grants,
      sum(confirmed_completions) as confirmed_completions from filtered group by 1,2
  ), ordered as (
    select * from books order by
      case when p_sort='completions' then confirmed_completions end desc,
      case when p_sort='grants' then first_grants end desc,catalog_book_id,edition_version
    limit p_page_size offset (p_page-1)*p_page_size
  ), daily as (
    select day,sum(first_grants) as first_grants,sum(confirmed_completions) as confirmed_completions
      from filtered group by day order by day
  ) select jsonb_build_object(
    'started_at',(select started_at from public.catalog_statistics_metadata where singleton),
    'timezone','UTC','historical_completions_complete',false,
    'summary',jsonb_build_object('first_grants',coalesce((select sum(first_grants) from filtered),0),
      'confirmed_completions',coalesce((select sum(confirmed_completions) from filtered),0)),
    'daily',coalesce((select jsonb_agg(to_jsonb(daily)) from daily),'[]'::jsonb),
    'books',coalesce((select jsonb_agg(to_jsonb(ordered)) from ordered),'[]'::jsonb),
    'total_rows',(select count(*) from books),'page',p_page,'page_size',p_page_size,
    'from',p_from,'to',p_to) into result;
  return result;
end $$;
revoke all on function public.aggregate_catalog_download(),
  public.catalog_download_statistics(date,date,text[],text,text,integer,integer) from public,anon,authenticated;
grant execute on function public.aggregate_catalog_download(),
  public.catalog_download_statistics(date,date,text[],text,text,integer,integer) to service_role;
