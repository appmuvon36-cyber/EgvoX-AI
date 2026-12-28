-- Capture C11 and FR-C-07: one posting per acceptance record, no overdraft, balanced entries, and the phone list. Rolled back.
begin;
create extension if not exists pgtap;
select plan(20);

create function pg_temp.u(p text) returns uuid language sql as $$ select ('cc110000-0000-0000-0000-'||lpad(p,12,'0'))::uuid $$;
create function pg_temp.e(p_owner text,p_id uuid,p_account text,p_side text,p_amount bigint) returns jsonb language sql as $$
 select jsonb_build_object('owner_type',p_owner,'owner_id',coalesce(p_id::text,''),'account_type',p_account,'direction',p_side,'amount_minor',p_amount) $$;
create function pg_temp.post(p_key text,p_amount bigint,p_credit bigint default null) returns uuid language sql as $$
 select public.post_ledger_transaction('international','USD','milestone_acceptance','acceptance_record',pg_temp.u('1'),p_key,'Test',jsonb_build_array(
  pg_temp.e('organization',pg_temp.u('2'),'recruiter_committed','debit',p_amount),pg_temp.e('freelancer',pg_temp.u('3'),'freelancer_payable','credit',coalesce(p_credit,p_amount)))) $$;
select public.post_ledger_transaction('international','USD','commitment','work_order',pg_temp.u('4'),'c11:test:funds','Test',jsonb_build_array(
 pg_temp.e('platform',null,'provider_clearing','debit',100),pg_temp.e('organization',pg_temp.u('2'),'recruiter_committed','credit',100)));

create temp table t as select pg_temp.post('c11:test:a',60) id;
select is(pg_temp.post('c11:test:a',60),(select id from t),'The same key returns the first posting');
select is((select count(*)::int from public.ledger_transactions where reference_id=pg_temp.u('1')),1,'A repeated posting adds no transaction');
select is((select balance_minor from public.ledger_account_balances where owner_id=pg_temp.u('3') and account_type='freelancer_payable'),60::bigint,'It is credited once');
select throws_ok($$select pg_temp.post('c11:test:b',60)$$,'23514',null,'Funds that are gone are not paid again');
select is((select balance_minor from public.ledger_account_balances where owner_id=pg_temp.u('2') and account_type='recruiter_committed'),40::bigint,'A refused posting leaves nothing behind');
select throws_ok($$select pg_temp.post('c11:test:c',10,9); set constraints all immediate$$,null,null,'Unbalanced entries are refused');
select is((select sum(case when direction='debit' then amount_minor else -amount_minor end) from public.ledger_entries where transaction_id=(select id from t)),0::numeric,'The posting is balanced');
select ok((select prosrc like '%for no key update%' from pg_proc where oid='public.post_ledger_transaction(text,text,text,text,uuid,text,text,jsonb)'::regprocedure),'Postings that share an account take turns');
select is((select count(*)::int from pg_indexes where indexname='acceptance_records_batch_uidx' and indexdef like 'CREATE UNIQUE%'),1,'A batch has one acceptance record');
select has_trigger('public','acceptance_records','acceptance_records_referral','The referral program still follows acceptances');

select ok((select relrowsecurity from pg_class where oid='public.capture_phone_models'::regclass),'RLS is on for the phone list');
select is((select string_agg(distinct grantee||':'||privilege_type,',') from information_schema.role_table_grants where table_name='capture_phone_models'
 and grantee in ('anon','authenticated','egvox_api','egvox_worker','egvox_analysis','PUBLIC')),'egvox_api:SELECT','The API role only reads the phone list');
select is((select string_agg(p.proname||':'||r,',') from pg_proc p cross join unnest(array['anon','authenticated','egvox_api','egvox_worker','egvox_analysis']) r
 where p.proname in ('save_capture_phone_model','capture_phone_model','capture_phone_model_json') and has_function_privilege(r,p.oid,'execute')<>(r='egvox_api')),null,'Only the API role runs its functions');
select is((select count(*)::int from public.capture_phone_models),0,'No phone is seeded');
set local session_replication_role=replica;
insert into public.capture_phone_models(id,platform,brand,name,recommendation,identifiers,status,created_by) values
 (pg_temp.u('5'),'android','T','A','known',array['ab_1'],'active',pg_temp.u('3')),(pg_temp.u('6'),'android','T','Long','known',array['Z AB_1'],'active',pg_temp.u('3')),
 (pg_temp.u('7'),'ios','T','Phone','known',array['iPhone0,1'],'active',pg_temp.u('3')),(pg_temp.u('8'),'android','T','Draft','known',array['draft1'],'draft',pg_temp.u('3'));
set local session_replication_role=origin;
select is(public.capture_phone_model('android','maker AB_1')->>'name','A','The code matches after the manufacturer, in any case');
select is(public.capture_phone_model('android','maker z ab_1')->>'name','Long','The longest code wins');
select is(public.capture_phone_model('android','maker abx1'),null,'An underscore is not a wildcard');
select is(public.capture_phone_model('ios','Apple iPhone0,1'),null,'An iPhone matches as a whole');
select is(public.capture_phone_model('android','maker draft1'),null,'A draft is not shown');
select throws_ok($$select public.save_capture_phone_model(pg_temp.u('9'),'{}',true)$$,'42501',null,'Staff authority is required');
select * from finish();
rollback;
