-- Functional download authorization only; never join this ledger to analytics.
-- First deployment follows the Apple migration; the earlier local-only timestamp was never deployed.
insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
values ('book-catalog', 'book-catalog', false, 262144000, array['application/epub+zip'])
on conflict (id) do nothing;
do $$ begin
  if exists(select 1 from storage.buckets where id='book-catalog' and public) then
    raise exception 'catalog_bucket_must_be_private';
  end if;
end $$;

insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
values ('book-catalog-assets', 'book-catalog-assets', true, 5242880,
  array['application/json','image/jpeg','image/png']) on conflict (id) do nothing;
do $$ begin
  if exists(select 1 from storage.buckets where id='book-catalog-assets' and not public) then
    raise exception 'catalog_assets_bucket_configuration_conflict';
  end if;
end $$;

create table public.catalog_items (
  id text primary key check (id ~ '^se-[a-zA-Z0-9_-]{1,80}$'),
  edition_version text not null check (length(edition_version) between 1 and 100),
  storage_path text not null check (
    storage_path ~ '^books/[a-zA-Z0-9_-]+/[a-zA-Z0-9._-]+/book\.epub$'
    and position('..' in storage_path) = 0
  ),
  byte_size bigint not null check (byte_size > 0 and byte_size <= 262144000),
  sha256 text not null check (sha256 ~ '^[0-9a-f]{64}$'),
  is_available boolean not null default true
);

create table public.catalog_download_grants (
  device_id uuid not null references public.transfer_devices(id) on delete cascade,
  catalog_book_id text not null references public.catalog_items(id),
  granted_at timestamptz not null default now(),
  primary key (device_id, catalog_book_id)
);

create table public.catalog_download_reservations (
  id uuid primary key default gen_random_uuid(),
  device_id uuid not null references public.transfer_devices(id) on delete cascade,
  catalog_book_id text not null references public.catalog_items(id),
  edition_version text not null,
  storage_path text not null,
  byte_size bigint not null,
  sha256 text not null,
  consumes_free_slot boolean not null,
  state text not null default 'active' check (state in ('active','completed','cancelled','expired')),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '24 hours'
);
create unique index catalog_one_active_reservation
  on public.catalog_download_reservations(device_id, catalog_book_id) where state = 'active';
create index catalog_reservation_device_state
  on public.catalog_download_reservations(device_id, state, expires_at);

alter table public.catalog_items enable row level security;
alter table public.catalog_download_grants enable row level security;
alter table public.catalog_download_reservations enable row level security;
revoke all on public.catalog_items, public.catalog_download_grants,
  public.catalog_download_reservations from public, anon, authenticated;
grant select, insert, update, delete on public.catalog_items,
  public.catalog_download_grants, public.catalog_download_reservations to service_role;

create function public.reserve_catalog_download(
  p_device_id uuid, p_catalog_book_id text, p_is_entitled boolean default false
) returns jsonb language plpgsql security invoker set search_path = '' as $$
declare
  item public.catalog_items%rowtype;
  reservation public.catalog_download_reservations%rowtype;
  completed_count bigint;
  previous_download boolean;
begin
  -- A device row is the mutex shared by reserve, complete and cancel.
  perform 1 from public.transfer_devices where id = p_device_id for update;
  if not found then raise exception 'invalid_device_auth'; end if;
  select * into item from public.catalog_items where id = p_catalog_book_id and is_available;
  if not found then raise exception 'catalog_book_unavailable'; end if;
  update public.catalog_download_reservations set state = 'expired'
    where device_id = p_device_id and state = 'active' and expires_at <= now();
  select * into reservation from public.catalog_download_reservations
    where device_id = p_device_id and catalog_book_id = p_catalog_book_id and state = 'active';
  if not found then
    select exists(select 1 from public.catalog_download_grants
      where device_id = p_device_id and catalog_book_id = p_catalog_book_id) into previous_download;
    select count(*) into completed_count from public.catalog_download_grants where device_id = p_device_id;
    if not previous_download and not coalesce(p_is_entitled, false)
      and completed_count >= 5 then
      raise exception 'subscription_required';
    end if;
    -- Grant once at authorization, not on a cooperative client's completion report.
    -- Cancellation, local deletion and failed transfers retain same-book retry rights.
    insert into public.catalog_download_grants(device_id, catalog_book_id)
      values (p_device_id, item.id) on conflict do nothing;
    insert into public.catalog_download_reservations(device_id, catalog_book_id,
      edition_version, storage_path, byte_size, sha256, consumes_free_slot)
    values (p_device_id, item.id, item.edition_version, item.storage_path, item.byte_size,
      item.sha256, not previous_download and not coalesce(p_is_entitled, false))
    returning * into reservation;
  end if;
  return jsonb_build_object('reservation_id', reservation.id,
    'catalog_book_id', reservation.catalog_book_id, 'edition_version', reservation.edition_version,
    'storage_path', reservation.storage_path, 'byte_size', reservation.byte_size,
    'sha256', reservation.sha256, 'consumes_free_slot', reservation.consumes_free_slot,
    'expires_at', reservation.expires_at);
end;
$$;

create function public.complete_catalog_download(p_device_id uuid, p_reservation_id uuid)
returns void language plpgsql security invoker set search_path = '' as $$
declare reservation public.catalog_download_reservations%rowtype;
begin
  perform 1 from public.transfer_devices where id = p_device_id for update;
  if not found then raise exception 'invalid_device_auth'; end if;
  select * into reservation from public.catalog_download_reservations
    where id = p_reservation_id and device_id = p_device_id;
  if not found then raise exception 'reservation_not_found'; end if;
  if reservation.state = 'completed' then return; end if;
  if reservation.state <> 'active' or reservation.expires_at <= now() then
    raise exception 'reservation_inactive';
  end if;
  update public.catalog_download_reservations set state = 'completed' where id = p_reservation_id;
end;
$$;

create function public.cancel_catalog_download(p_device_id uuid, p_reservation_id uuid)
returns void language plpgsql security invoker set search_path = '' as $$
begin
  perform 1 from public.transfer_devices where id = p_device_id for update;
  if not found then raise exception 'invalid_device_auth'; end if;
  -- Issued book rights remain even if cancelled or removed from the local shelf.
  update public.catalog_download_reservations set state = 'cancelled'
    where id = p_reservation_id and device_id = p_device_id and state = 'active';
end;
$$;

create function public.catalog_download_quota(p_device_id uuid)
returns jsonb language sql stable security invoker set search_path = '' as $$
  select jsonb_build_object('free_limit',5,
    'granted_count',(select count(*) from public.catalog_download_grants where device_id=p_device_id));
$$;

revoke all on function public.reserve_catalog_download(uuid,text,boolean),
  public.complete_catalog_download(uuid,uuid), public.cancel_catalog_download(uuid,uuid),
  public.catalog_download_quota(uuid) from public, anon, authenticated;
grant execute on function public.reserve_catalog_download(uuid,text,boolean),
  public.complete_catalog_download(uuid,uuid), public.cancel_catalog_download(uuid,uuid),
  public.catalog_download_quota(uuid) to service_role;
