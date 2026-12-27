-- Payout workflow: reservation on request, cancel, finance review with dual control, destination cooling-off, guarded transitions.
begin;
create extension if not exists pgtap;
select plan(18);

insert into auth.users(id,email) values
 ('22100000-0000-0000-0000-00000000000f','f@p221.test'),('22100000-0000-0000-0000-0000000000a1','fa@p221.test'),
 ('22100000-0000-0000-0000-0000000000a2','fb@p221.test'),('22100000-0000-0000-0000-0000000000a3','sa@p221.test');
insert into public.profiles(id) values('22100000-0000-0000-0000-00000000000f'),('22100000-0000-0000-0000-0000000000a1'),
 ('22100000-0000-0000-0000-0000000000a2'),('22100000-0000-0000-0000-0000000000a3') on conflict do nothing;
update public.profiles set country_code='ID' where id='22100000-0000-0000-0000-00000000000f';
insert into public.freelancer_profiles(user_id,public_handle,headline,biography,country_code,city,service_scope,profile_status)
 values('22100000-0000-0000-0000-00000000000f','p221-free','Synthetic payout freelancer','Synthetic biography for isolated tests only.','ID','Jakarta','Synthetic scope','approved');
insert into public.user_role_assignments(user_id,role_id,organization_id,status) values
 ('22100000-0000-0000-0000-00000000000f','freelancer_contributor',null,'active'),
 ('22100000-0000-0000-0000-0000000000a1','finance_operator',null,'active'),('22100000-0000-0000-0000-0000000000a2','finance_operator',null,'active'),
 ('22100000-0000-0000-0000-0000000000a3','super_admin',null,'active');
insert into auth.mfa_factors(id,user_id,factor_type,status,created_at,updated_at) values(gen_random_uuid(),'22100000-0000-0000-0000-0000000000a1','totp','verified',now(),now()),(gen_random_uuid(),'22100000-0000-0000-0000-0000000000a2','totp','verified',now(),now()),
 (gen_random_uuid(),'22100000-0000-0000-0000-0000000000a3','totp','verified',now(),now());
insert into public.payout_accounts(id,freelancer_user_id,region,provider,provider_account_ref,status,display_hint)
 values('22100000-0000-0000-0000-0000000000b1','22100000-0000-0000-0000-00000000000f','indonesia','midtrans','alias-p221-a','active','BCA ••••1234');
-- payable balance from accepted work (synthetic)
select public.post_ledger_transaction('indonesia','IDR','milestone_acceptance','work_order','22100000-0000-0000-0000-0000000000c1','p221:accepted','synthetic',
 '[{"owner_type":"platform","owner_id":"","account_type":"provider_clearing","direction":"debit","amount_minor":5000000},
   {"owner_type":"freelancer","owner_id":"22100000-0000-0000-0000-00000000000f","account_type":"freelancer_payable","direction":"credit","amount_minor":5000000}]');

create temp table r(k text primary key, v jsonb); grant all on r to egvox_api;
create function pg_temp.as_user(u text) returns void language sql as $$
 select set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','aal','aal2',
   'amr',jsonb_build_array(jsonb_build_object('method','totp','timestamp',extract(epoch from now())::bigint::text)))::text,true) $$;
create function pg_temp.try(q text) returns jsonb language plpgsql as $$
declare v jsonb; begin execute q into v; return coalesce(v,'"ok"'::jsonb); exception when others then return to_jsonb(sqlstate); end $$;
grant execute on function pg_temp.try(text) to egvox_api;
create function pg_temp.payable() returns bigint language sql as $$
 select coalesce(sum(balance_minor),0)::bigint from public.ledger_account_balances where owner_id='22100000-0000-0000-0000-00000000000f' and account_type='freelancer_payable' $$;

-- request + cancel (no policy configured: second approval required)
select pg_temp.as_user('22100000-0000-0000-0000-00000000000f'); set local role egvox_api;
insert into r select 'req1',public.payout_request('indonesia',1000000,repeat('a',64));
insert into r select 'replay',public.payout_request('indonesia',1000000,repeat('a',64));
insert into r select 'second_open',pg_temp.try($$select public.payout_request('indonesia',100000,'$$||repeat('b',64)||$$')$$);
reset role;
select is((select v->>'status' from r where k='req1'),'queued','a payout request is queued for finance review');
select is((select (v->>'requires_second_approval')::boolean from r where k='req1'),true,'without a configured policy every payout needs two approvers');
select is(pg_temp.payable(),4000000::bigint,'the requested amount is reserved out of the payable balance');
select is((select (v->>'replayed')::boolean from r where k='replay'),true,'the same idempotency key replays the request');
select is((select v#>>'{}' from r where k='second_open'),'23514','only one open payout per region');
select pg_temp.as_user('22100000-0000-0000-0000-00000000000f'); set local role egvox_api;
insert into r select 'cancel',public.payout_cancel((select (v->>'id')::uuid from r where k='req1'));
reset role;
select is(pg_temp.payable(),5000000::bigint,'cancelling releases the reservation back to payable');

-- policy (super admin) then request above threshold: dual control
select pg_temp.as_user('22100000-0000-0000-0000-0000000000a3'); set local role egvox_api;
select public.payout_policy_upsert('indonesia',500000,2000000,48);
reset role;
select pg_temp.as_user('22100000-0000-0000-0000-00000000000f'); set local role egvox_api;
insert into r select 'below_min',pg_temp.try($$select public.payout_request('indonesia',100000,'$$||repeat('c',64)||$$')$$);
insert into r select 'req2',public.payout_request('indonesia',3000000,repeat('d',64));
insert into r select 'self_review',pg_temp.try($$select public.payout_review('$$||(select v->>'id' from r where k='req2')||$$','approved',null)$$);
reset role;
select is((select v#>>'{}' from r where k='below_min'),'23514','amounts below the configured minimum are refused');
select is((select v#>>'{}' from r where k='self_review'),'42501','the payee cannot review their own payout');
select pg_temp.as_user('22100000-0000-0000-0000-0000000000a1'); set local role egvox_api;
insert into r select 'a1',public.payout_review((select (v->>'id')::uuid from r where k='req2'),'approved',null);
insert into r select 'a1_again',pg_temp.try($$select public.payout_review('$$||(select v->>'id' from r where k='req2')||$$','approved',null)$$);
reset role;
select is((select v->>'awaiting' from r where k='a1'),'second_approval','above the threshold the first approval waits for a second approver');
select is((select v#>>'{}' from r where k='a1_again'),'42501','the same operator cannot give the second approval');
select pg_temp.as_user('22100000-0000-0000-0000-0000000000a2'); set local role egvox_api;
insert into r select 'a2',public.payout_review((select (v->>'id')::uuid from r where k='req2'),'approved',null);
reset role;
select is((select v->>'status' from r where k='a2'),'approved','a different finance operator approves');

-- guarded transitions and immutability
select pg_temp.as_user('22100000-0000-0000-0000-00000000000f'); set local role egvox_api;
insert into r select 'self_paid',pg_temp.try($$update public.payouts set status='paid' where id='$$||(select v->>'id' from r where k='req2')||$$' returning null::jsonb$$);
reset role;
select ok((select status from public.payouts where id=(select (v->>'id')::uuid from r where k='req2'))='approved','the payee cannot mark their payout paid');
select pg_temp.as_user('22100000-0000-0000-0000-0000000000a1'); set local role egvox_api;
insert into r select 'amount_edit',pg_temp.try($$update public.payouts set amount_minor=1 where id='$$||(select v->>'id' from r where k='req2')||$$' returning null::jsonb$$);
insert into r select 'skip',pg_temp.try($$update public.payouts set status='reversed' where id='$$||(select v->>'id' from r where k='req2')||$$' returning null::jsonb$$);
reset role;
select is((select v#>>'{}' from r where k='amount_edit'),'23514','payout amounts are immutable');
select is((select v#>>'{}' from r where k='skip'),'23514','invalid state transitions are refused');

-- destination change: blocked while open, cooling-off afterwards
select pg_temp.as_user('22100000-0000-0000-0000-00000000000f'); set local role egvox_api;
insert into r select 'dest_open',pg_temp.try($$update public.payout_accounts set provider_account_ref='alias-p221-b' where region='indonesia' returning null::jsonb$$);
reset role;
select is((select v#>>'{}' from r where k='dest_open'),'23514','the destination cannot change while a payout is open');
select pg_temp.as_user('22100000-0000-0000-0000-0000000000a1');
update public.payouts set status='failed' where id=(select (v->>'id')::uuid from r where k='req2');
select pg_temp.as_user('22100000-0000-0000-0000-00000000000f'); set local role egvox_api;
update public.payout_accounts set provider_account_ref='alias-p221-b' where region='indonesia';
insert into r select 'hold',pg_temp.try($$select public.payout_request('indonesia',1000000,'$$||repeat('e',64)||$$')$$);
reset role;
select is((select v#>>'{}' from r where k='hold'),'23514','after a destination change payouts wait for the cooling-off period');

-- provider reversal after payment (payments webhook role only): compensating posting back to payable
insert into public.payouts(id,freelancer_user_id,payout_account_id,region,currency,amount_minor,status,idempotency_key_hash,provider_payout_ref)
 values('22100000-0000-0000-0000-0000000000d1','22100000-0000-0000-0000-00000000000f','22100000-0000-0000-0000-0000000000b1','indonesia','IDR',100000,'paid',repeat('f',64),'tr_p221');
select ok(not has_function_privilege('egvox_api','public.payout_provider_reversed(uuid,text)','EXECUTE'),'only the payments webhook role can record a provider reversal');
select pg_temp.as_user('22100000-0000-0000-0000-0000000000a1');
create temp table before_rev as select pg_temp.payable() v;
set local role egvox_payments;
select public.payout_provider_reversed('22100000-0000-0000-0000-0000000000d1','tr_p221');
reset role;
select is(pg_temp.payable()-(select v from before_rev),100000::bigint,'a reversed payout returns the amount to payable through a compensating posting');

select * from finish();
rollback;
