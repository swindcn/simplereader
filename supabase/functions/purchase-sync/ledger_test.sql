\set ON_ERROR_STOP on
begin;
insert into public.transfer_devices(id) values ('11111111-1111-4111-8111-111111111111');
select public.record_apple_transaction('11111111-1111-4111-8111-111111111111',
'{"environment":"Sandbox","transaction_id":"2","original_transaction_id":"1","product_id":"com.simplevoice.reader.pro.annual","purchase_at":"2026-01-01Z","expires_at":"2099-01-01Z","state_signed_at":"2026-01-02Z","revoked_at":null,"is_upgraded":false,"force_inactive":false,"grace_expires_at":null}'::jsonb);
do $$ begin
  if not (public.apple_device_entitlement('11111111-1111-4111-8111-111111111111',array['Sandbox'])->>'active')::boolean then raise exception 'active purchase denied'; end if;
  if (public.apple_device_entitlement('11111111-1111-4111-8111-111111111111',array['Production'])->>'active')::boolean then raise exception 'cross environment'; end if;
end $$;
select public.record_apple_transaction(null,
'{"environment":"Sandbox","transaction_id":"2","original_transaction_id":"1","product_id":"com.simplevoice.reader.pro.annual","purchase_at":"2026-01-01Z","expires_at":"2099-01-01Z","state_signed_at":"2026-01-03Z","revoked_at":"2026-01-03Z","is_upgraded":false,"force_inactive":false,"grace_expires_at":null}'::jsonb,
'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','REFUND','Sandbox');
select public.record_apple_transaction('11111111-1111-4111-8111-111111111111',
'{"environment":"Sandbox","transaction_id":"2","original_transaction_id":"1","product_id":"com.simplevoice.reader.pro.annual","purchase_at":"2026-01-01Z","expires_at":"2099-01-01Z","state_signed_at":"2026-01-02Z","revoked_at":null,"is_upgraded":false,"force_inactive":false,"grace_expires_at":null}'::jsonb);
do $$ begin
  if (public.apple_device_entitlement('11111111-1111-4111-8111-111111111111',array['Sandbox'])->>'active')::boolean then raise exception 'replay restored refunded purchase'; end if;
end $$;
select public.record_apple_transaction('11111111-1111-4111-8111-111111111111',
'{"environment":"Sandbox","transaction_id":"3","original_transaction_id":"1","product_id":"com.simplevoice.reader.pro.annual","purchase_at":"2026-02-01Z","expires_at":"2099-01-01Z","state_signed_at":"2026-02-02Z","revoked_at":null,"is_upgraded":false,"force_inactive":false,"grace_expires_at":null}'::jsonb);
do $$ begin
  if not (public.apple_device_entitlement('11111111-1111-4111-8111-111111111111',array['Sandbox'])->>'active')::boolean then raise exception 'old refund denied newer renewal'; end if;
  if has_function_privilege('authenticated','public.apple_device_entitlement(uuid,text[])','EXECUTE') then raise exception 'public rpc'; end if;
  if not (select relrowsecurity from pg_class where oid='public.apple_verified_transactions'::regclass) then raise exception 'missing rls'; end if;
end $$;
-- Duplicate notification cannot rewrite a different state.
select public.record_apple_transaction(null,
'{"environment":"Sandbox","transaction_id":"3","original_transaction_id":"1","product_id":"com.simplevoice.reader.pro.annual","purchase_at":"2026-02-01Z","expires_at":"2099-01-01Z","state_signed_at":"2026-02-03Z","revoked_at":"2026-02-03Z","is_upgraded":false,"force_inactive":false,"grace_expires_at":null}'::jsonb,
'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','REFUND','Sandbox');
do $$ begin
  if not (public.apple_device_entitlement('11111111-1111-4111-8111-111111111111',array['Sandbox'])->>'active')::boolean then raise exception 'duplicate notification was applied'; end if;
end $$;
-- Grace comes from signed renewal info; expired subscriptions without grace are inactive.
select public.record_apple_transaction('11111111-1111-4111-8111-111111111111',
'{"environment":"Sandbox","transaction_id":"4","original_transaction_id":"1","product_id":"com.simplevoice.reader.pro.annual","purchase_at":"2026-03-01Z","expires_at":"2026-03-02Z","state_signed_at":"2026-03-03Z","revoked_at":null,"is_upgraded":false,"force_inactive":false,"grace_expires_at":"2099-01-01Z"}'::jsonb);
do $$ begin
  if not (public.apple_device_entitlement('11111111-1111-4111-8111-111111111111',array['Sandbox'])->>'active')::boolean then raise exception 'signed grace denied'; end if;
end $$;
select public.record_apple_transaction(null,
'{"environment":"Sandbox","transaction_id":"4","original_transaction_id":"1","product_id":"com.simplevoice.reader.pro.annual","purchase_at":"2026-03-01Z","expires_at":"2026-03-02Z","state_signed_at":"2026-03-04Z","revoked_at":null,"is_upgraded":false,"force_inactive":true,"grace_expires_at":"2099-01-01Z"}'::jsonb,
'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','GRACE_PERIOD_EXPIRED','Sandbox');
do $$ begin
  if (public.apple_device_entitlement('11111111-1111-4111-8111-111111111111',array['Sandbox'])->>'active')::boolean then raise exception 'expired grace allowed'; end if;
end $$;
rollback;
