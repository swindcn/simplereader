-- Minimal functional purchase records, separate from optional analytics. Never store JWS.
create table public.apple_verified_transactions (
  environment text not null check(environment in ('Sandbox','Production')),
  transaction_id text not null check(transaction_id ~ '^[0-9]{1,40}$'),
  original_transaction_id text not null check(original_transaction_id ~ '^[0-9]{1,40}$'),
  product_id text not null check(product_id in ('com.simplevoice.reader.pro.monthly','com.simplevoice.reader.pro.annual','com.simplevoice.reader.pro.lifetime')),
  purchase_at timestamptz not null,
  expires_at timestamptz,
  revoked_at timestamptz,
  is_upgraded boolean not null default false,
  state_signed_at timestamptz not null,
  grace_expires_at timestamptz,
  force_inactive boolean not null default false,
  primary key(environment,transaction_id),
  check((product_id='com.simplevoice.reader.pro.lifetime' and expires_at is null) or
    (product_id<>'com.simplevoice.reader.pro.lifetime' and expires_at>purchase_at))
);
create index apple_transactions_chain on public.apple_verified_transactions(environment,original_transaction_id,purchase_at desc);
create table public.apple_device_purchase_bindings (
  device_id uuid not null references public.transfer_devices(id) on delete cascade,
  environment text not null check(environment in ('Sandbox','Production')),
  original_transaction_id text not null,
  created_at timestamptz not null default now(),
  primary key(device_id,environment,original_transaction_id)
);
create table public.apple_purchase_notifications (
  environment text not null check(environment in ('Sandbox','Production')),
  notification_id uuid not null,
  notification_type text not null,
  received_at timestamptz not null default now(),
  primary key(environment,notification_id)
);
alter table public.apple_verified_transactions enable row level security;
alter table public.apple_device_purchase_bindings enable row level security;
alter table public.apple_purchase_notifications enable row level security;
revoke all on public.apple_verified_transactions,public.apple_device_purchase_bindings,public.apple_purchase_notifications from anon,authenticated;
grant select,insert,update,delete on public.apple_verified_transactions,public.apple_device_purchase_bindings,public.apple_purchase_notifications to service_role;

create function public.record_apple_transaction(
  p_device_id uuid, p_transaction jsonb,
  p_notification_id uuid default null, p_notification_type text default null,
  p_notification_environment text default null
) returns void language plpgsql security invoker set search_path='' as $$
declare t public.apple_verified_transactions; inserted_count integer;
begin
  if p_notification_id is not null then
    insert into public.apple_purchase_notifications(environment,notification_id,notification_type)
      values(p_notification_environment,p_notification_id,p_notification_type) on conflict do nothing;
    get diagnostics inserted_count = row_count;
    if inserted_count=0 then return; end if;
  end if;
  if p_transaction is null then
    if p_notification_type is distinct from 'TEST' then raise exception 'invalid_transaction'; end if;
    return;
  end if;
  t := jsonb_populate_record(null::public.apple_verified_transactions,p_transaction);
  if p_notification_id is not null and t.environment is distinct from p_notification_environment then raise exception 'invalid_transaction'; end if;
  insert into public.apple_verified_transactions as stored values(t.*)
  on conflict(environment,transaction_id) do update set
    revoked_at=excluded.revoked_at, is_upgraded=excluded.is_upgraded,
    expires_at=excluded.expires_at, grace_expires_at=excluded.grace_expires_at,
    force_inactive=excluded.force_inactive, state_signed_at=excluded.state_signed_at
  where stored.original_transaction_id=excluded.original_transaction_id
    and stored.product_id=excluded.product_id and stored.purchase_at=excluded.purchase_at
    and (excluded.state_signed_at>stored.state_signed_at or
      (excluded.state_signed_at=stored.state_signed_at and excluded.revoked_at is not null));
  if p_device_id is not null then
    insert into public.apple_device_purchase_bindings(device_id,environment,original_transaction_id)
      values(p_device_id,t.environment,t.original_transaction_id) on conflict do nothing;
  end if;
end $$;

create function public.apple_device_entitlement(p_device_id uuid,p_environments text[])
returns jsonb language sql stable security invoker set search_path='' as $$
  with latest as (
    select distinct on(t.environment,t.original_transaction_id) t.*
    from public.apple_verified_transactions t
    join public.apple_device_purchase_bindings b using(environment,original_transaction_id)
    where b.device_id=p_device_id and t.environment=any(p_environments)
    order by t.environment,t.original_transaction_id,t.purchase_at desc,t.state_signed_at desc,t.transaction_id desc
  ), active as (
    select * from latest where revoked_at is null and not is_upgraded and not force_inactive
      and (product_id='com.simplevoice.reader.pro.lifetime' or greatest(expires_at,grace_expires_at)>now())
    order by (product_id='com.simplevoice.reader.pro.lifetime') desc, greatest(expires_at,grace_expires_at) desc nulls last limit 1
  )
  select coalesce((select jsonb_build_object('active',true,'product_id',product_id,'expires_at',greatest(expires_at,grace_expires_at)) from active),'{"active":false}'::jsonb);
$$;
revoke all on function public.record_apple_transaction(uuid,jsonb,uuid,text,text),public.apple_device_entitlement(uuid,text[]) from public,anon,authenticated;
grant execute on function public.record_apple_transaction(uuid,jsonb,uuid,text,text),public.apple_device_entitlement(uuid,text[]) to service_role;
