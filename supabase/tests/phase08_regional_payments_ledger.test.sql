-- Phase 08 regional payments and ledger: structure, region binding, ledger integrity, append-only records, privileges.
-- Synthetic fixtures inside this transaction only; rolled back. Never run against hosted data.
begin;
create extension if not exists pgtap;
select plan(26);

select ok((select count(*)=11 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relrowsecurity
  and c.relname in ('billing_profiles','payment_orders','provider_events','invoices','refunds','payout_accounts','payouts','ledger_accounts',
  'ledger_transactions','ledger_entries','reconciliation_runs')),'All Phase 08 tables have RLS enabled');
select ok((select count(*)=2 from public.payment_regions),'Exactly two regional payment services exist');
select ok(exists(select 1 from public.payment_regions where region='international' and provider='stripe' and currency='USD' and locale='en')
  and exists(select 1 from public.payment_regions where region='indonesia' and provider='midtrans' and currency='IDR' and locale='id'),
  'International = Stripe/USD/en and Indonesia = Midtrans/IDR/id');
select throws_ok($$update public.payment_regions set currency='EUR' where region='international'$$,'55000',null,'Region configuration is immutable');
select throws_ok($$insert into public.payment_regions(region,provider,currency,locale,invoice_prefix,min_topup_minor,max_topup_minor)
  values('international','midtrans','IDR','id','INV-XX',1,2)$$,null,null,'A region cannot be bound to the other provider or currency');
select ok(exists(select 1 from pg_roles where rolname='egvox_payments' and not rolcanlogin and not rolsuper and not rolbypassrls),
  'Webhook role is NOLOGIN, non-superuser and subject to RLS');
select ok(not has_table_privilege('egvox_api','public.ledger_entries','INSERT') and not has_table_privilege('egvox_api','public.ledger_transactions','INSERT')
  and not has_table_privilege('egvox_payments','public.ledger_entries','INSERT'),'Ledger rows are written only through the posting function');
select ok(not has_table_privilege('authenticated','public.payment_orders','SELECT') and not has_table_privilege('anon','public.ledger_entries','SELECT')
  and not has_table_privilege('authenticated','public.invoices','SELECT') and not has_table_privilege('authenticated','public.payout_accounts','SELECT'),
  'Browser roles cannot read payments, ledger, invoices or payout accounts');
select ok(not has_function_privilege('authenticated','public.post_ledger_transaction(text,text,text,text,uuid,text,text,jsonb)','EXECUTE')
  and has_function_privilege('egvox_api','public.post_ledger_transaction(text,text,text,text,uuid,text,text,jsonb)','EXECUTE'),
  'Ledger posting function is server-only');
select ok(exists(select 1 from pg_trigger where tgname='ledger_entries_balanced' and tgdeferrable),'Ledger balance is enforced by a deferred constraint trigger');
select ok(exists(select 1 from pg_constraint where conname='offer_versions_net_balance')
  and exists(select 1 from pg_constraint where conname='commission_policies_v2_rules'),'Freelancer-borne fee model is enforced in the database');
select ok(exists(select 1 from pg_constraint where conrelid='public.fund_reservations'::regclass and pg_get_constraintdef(oid) like '%provider_reference IS NOT NULL%'),
  'Phase 07 fail-closed reservation check remains in force');

-- Fixtures
insert into auth.users(id,email) values('08000000-0000-0000-0000-00000000000a','v@p08.test');
insert into public.organizations(id,kind,legal_name,country_code,registration_identifier,business_email,industry,contact_person,authorized_representative,
  business_purpose,terms_accepted_at,terms_version,verification_status,catalog_publishing_enabled,created_by) values
 ('08000000-0000-0000-0000-0000000000a1','vendor','P08 Vendor ID','ID','P08-A','a@p08.test','data','A','A','c',now(),'v1','approved',true,'08000000-0000-0000-0000-00000000000a'),
 ('08000000-0000-0000-0000-0000000000b1','vendor','P08 Vendor SG','SG','P08-B','b@p08.test','data','B','B','c',now(),'v1','approved',true,'08000000-0000-0000-0000-00000000000a');
insert into public.billing_profiles(organization_id,region,country_code,created_by) values
 ('08000000-0000-0000-0000-0000000000a1','indonesia','ID','08000000-0000-0000-0000-00000000000a'),
 ('08000000-0000-0000-0000-0000000000b1','international','SG','08000000-0000-0000-0000-00000000000a');

select throws_ok($$insert into public.billing_profiles(organization_id,region,country_code,created_by)
  values('08000000-0000-0000-0000-0000000000a1','international','ID','08000000-0000-0000-0000-00000000000a')$$,null,null,
  'An Indonesian organization cannot be bound to the international region');
select throws_ok($$update public.billing_profiles set region='international',country_code='SG' where organization_id='08000000-0000-0000-0000-0000000000a1'$$,
  '55000',null,'Billing region is immutable');
select throws_ok($$insert into public.payment_orders(organization_id,region,provider,currency,amount_minor,provider_order_id,idempotency_key_hash,created_by)
  values('08000000-0000-0000-0000-0000000000a1','indonesia','stripe','USD',1000,'EGX-ID-BADPROVIDER',repeat('a',64),'08000000-0000-0000-0000-00000000000a')$$,
  '23514',null,'A payment order must use its region provider and currency');
select throws_ok($$insert into public.payment_orders(organization_id,region,provider,currency,amount_minor,provider_order_id,idempotency_key_hash,created_by)
  values('08000000-0000-0000-0000-0000000000a1','indonesia','midtrans','IDR',5000050,'EGX-ID-FRACTION',repeat('b',64),'08000000-0000-0000-0000-00000000000a')$$,
  '23514',null,'IDR orders must be whole rupiah');
insert into public.payment_orders(id,organization_id,region,provider,currency,amount_minor,provider_order_id,idempotency_key_hash,created_by)
 values('08000000-0000-0000-0000-0000000000c1','08000000-0000-0000-0000-0000000000a1','indonesia','midtrans','IDR',10000000,'EGX-ID-OK000001',repeat('c',64),'08000000-0000-0000-0000-00000000000a');
select throws_ok($$update public.payment_orders set status='settled' where id='08000000-0000-0000-0000-0000000000c1'$$,'23514',null,
  'An order cannot be settled without a settlement timestamp');

-- Ledger integrity. The balance check is deferred to commit; the unbalanced case forces it immediately after posting.
select lives_ok($$select public.post_ledger_transaction('indonesia','IDR','topup_settled','payment_order','08000000-0000-0000-0000-0000000000c1',
  'test:topup:1','synthetic',jsonb_build_array(
    jsonb_build_object('owner_type','platform','owner_id','','account_type','provider_clearing','direction','debit','amount_minor',10000000),
    jsonb_build_object('owner_type','organization','owner_id','08000000-0000-0000-0000-0000000000a1','account_type','recruiter_available','direction','credit','amount_minor',10000000)))$$,
  'A balanced posting is accepted');
select is((select balance_minor from public.ledger_account_balances where owner_id='08000000-0000-0000-0000-0000000000a1' and account_type='recruiter_available'),
  10000000::bigint,'Settled top-up becomes available Recruitment Balance');
select is((select public.post_ledger_transaction('indonesia','IDR','topup_settled','payment_order','08000000-0000-0000-0000-0000000000c1',
  'test:topup:1','replay',jsonb_build_array(
    jsonb_build_object('owner_type','platform','owner_id','','account_type','provider_clearing','direction','debit','amount_minor',10000000),
    jsonb_build_object('owner_type','organization','owner_id','08000000-0000-0000-0000-0000000000a1','account_type','recruiter_available','direction','credit','amount_minor',10000000)))),
  (select id from public.ledger_transactions where idempotency_key='test:topup:1'),'A replayed posting is idempotent');
select is((select count(*)::int from public.ledger_transactions where idempotency_key='test:topup:1'),1,'Replays do not duplicate ledger transactions');
select throws_ok($$select public.post_ledger_transaction('indonesia','IDR','compensation','ledger_transaction','08000000-0000-0000-0000-0000000000c1',
  'test:unbalanced','x',jsonb_build_array(
    jsonb_build_object('owner_type','platform','owner_id','','account_type','provider_clearing','direction','debit','amount_minor',5),
    jsonb_build_object('owner_type','organization','owner_id','08000000-0000-0000-0000-0000000000a1','account_type','recruiter_available','direction','credit','amount_minor',4)));
  set constraints public.ledger_entries_balanced immediate$$,
  '23514',null,'An unbalanced posting is rejected');
select throws_ok($$select public.post_ledger_transaction('indonesia','IDR','reservation','offer','08000000-0000-0000-0000-0000000000c1',
  'test:overdraw','x',jsonb_build_array(
    jsonb_build_object('owner_type','organization','owner_id','08000000-0000-0000-0000-0000000000a1','account_type','recruiter_available','direction','debit','amount_minor',10000001),
    jsonb_build_object('owner_type','organization','owner_id','08000000-0000-0000-0000-0000000000a1','account_type','recruiter_reserved','direction','credit','amount_minor',10000001)))$$,
  '23514',null,'Reservations cannot overdraw settled funds (no overspending)');
select throws_ok($$select public.post_ledger_transaction('international','IDR','compensation','ledger_transaction','08000000-0000-0000-0000-0000000000c1',
  'test:currency','x','[]'::jsonb)$$,'22023',null,'A posting in the wrong currency for the region is rejected');
select throws_ok($$update public.ledger_entries set amount_minor=1$$,'55000',null,'Ledger entries are append-only');
select throws_ok($$delete from public.ledger_transactions$$,'55000',null,'Ledger transactions cannot be deleted');

select * from finish();
rollback;
