-- Freelancer referral program (ADR-0004): privileges and RLS, owner-configured programs (nothing seeded), code claim
-- abuse controls, milestone bonuses for both sides from QA-approved hours only, ledger postings, grandfathered and immutable
-- programs, and compensating voids. Synthetic fixtures inside this transaction only; QA/Work Order foreign keys and the
-- QA item guard are relaxed inside the transaction so approved durations can be set up directly.
begin;
create extension if not exists pgtap;
select plan(23);

create function pg_temp.as_user(u text, aal text default 'aal2') returns void language sql as $$
 select set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','aal',aal,
   'amr',jsonb_build_array(jsonb_build_object('method',case when aal='aal2' then 'totp' else 'password' end,'timestamp',extract(epoch from now())::bigint::text)))::text,true) $$;
create function pg_temp.try(q text) returns jsonb language plpgsql as $$
declare v jsonb; begin execute q into v; return coalesce(v,'"ok"'::jsonb); exception when others then return to_jsonb(sqlstate); end $$;
grant execute on function pg_temp.try(text) to egvox_api;
create temp table r(k text primary key, v jsonb);
grant all on r to egvox_api;

select ok((select count(*)=6 from pg_class where relrowsecurity and relnamespace='public'::regnamespace and relname in
  ('referral_programs','referral_program_milestones','referral_codes','referrals','referral_rewards','referral_evaluation_issues')),'Referral tables have RLS');
select ok(not has_table_privilege('authenticated','public.referrals','SELECT') and not has_table_privilege('anon','public.referral_rewards','SELECT')
  and not has_table_privilege('egvox_api','public.referral_rewards','INSERT') and not has_table_privilege('egvox_api','public.referrals','UPDATE'),
  'No browser access and no direct API writes');
select ok(not has_function_privilege('authenticated','public.referral_claim(text)','EXECUTE')
  and not has_function_privilege('egvox_api','public._referral_evaluate(uuid)','EXECUTE')
  and has_function_privilege('egvox_api','public.referral_overview()','EXECUTE'),'Referral functions are server-only; evaluation is internal');
select is((select count(*)::int from public.referral_programs),0,'No referral program is seeded');

-- Fixtures: A refers B (both Indonesia), C is in the US, F already has approved work, D is Super Admin.
-- One global USD program applies to every freelancer (Atlas Capture parity, ADR-0004 revision 1).
insert into auth.users(id,email) values('24000000-0000-0000-0000-00000000000a','a@ref.test'),('24000000-0000-0000-0000-00000000000b','b@ref.test'),
 ('24000000-0000-0000-0000-00000000000c','c@ref.test'),('24000000-0000-0000-0000-00000000000d','d@ref.test'),('24000000-0000-0000-0000-00000000000f','f@ref.test');
update public.profiles set display_name='Ayu Lestari' where id='24000000-0000-0000-0000-00000000000a';
update public.profiles set display_name='Budi Santoso' where id='24000000-0000-0000-0000-00000000000b';
insert into auth.users(id,email) values('24000000-0000-0000-0000-00000000000e','e@ref.test');
update auth.users set email_confirmed_at=now() where id::text like '24000000-0000-0000-0000-00000000000%';
update public.profiles set onboarding_completed_at=now() where id::text like '24000000-0000-0000-0000-00000000000%';
insert into public.user_role_assignments(user_id,role_id,organization_id,status) values('24000000-0000-0000-0000-00000000000d','super_admin',null,'active'),
 ('24000000-0000-0000-0000-00000000000a','freelancer_contributor',null,'active'),('24000000-0000-0000-0000-00000000000b','freelancer_contributor',null,'active'),
 ('24000000-0000-0000-0000-00000000000c','freelancer_annotator',null,'active'),('24000000-0000-0000-0000-00000000000f','freelancer_contributor',null,'active'),
 ('24000000-0000-0000-0000-00000000000e','freelancer_contributor',null,'active');
insert into public.freelancer_profiles(user_id,public_handle,headline,biography,country_code,city,service_scope,profile_status)
 select u,h,'Referral synthetic freelancer','Synthetic biography for isolated tests only.',cc,'Jakarta','Synthetic scope','approved'
 from (values ('24000000-0000-0000-0000-00000000000a'::uuid,'ref-a','ID'),('24000000-0000-0000-0000-00000000000b'::uuid,'ref-b','ID'),
   ('24000000-0000-0000-0000-00000000000c'::uuid,'ref-c','US'),('24000000-0000-0000-0000-00000000000f'::uuid,'ref-f','ID')) v(u,h,cc);

alter table public.qa_review_items disable trigger qa_review_items_guard;
alter table public.qa_review_items drop constraint qa_review_items_review_id_fkey, drop constraint qa_review_items_media_file_id_fkey,
  drop constraint qa_review_items_version_id_fkey;
alter table public.acceptance_records drop constraint acceptance_records_review_id_fkey, drop constraint acceptance_records_work_order_id_fkey,
  drop constraint acceptance_records_organization_id_fkey, drop constraint acceptance_records_milestone_id_fkey, drop constraint acceptance_records_dispute_fk;
create function pg_temp.accept(p_item uuid,p_user uuid,p_minutes int,p_reverse boolean default false) returns void language sql as $$
 insert into public.qa_review_items(id,review_id,media_file_id,version_id,status,technical_outcome,technical_results,duration_ms,decided_at)
   select p_item,gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),'accepted','pass','[]',p_minutes::bigint*60000,now() where not p_reverse;
 insert into public.acceptance_records(kind,review_id,dispute_id,work_order_id,organization_id,contributor_user_id,milestone_id,milestone_sequence,
   accepted_item_ids,reversed_item_ids,price_basis,direction,currency,platform_fee_payer,payment_status,evidence,evidence_sha256,created_by)
 values(case when p_reverse then 'dispute_adjustment' else 'batch_acceptance' end,gen_random_uuid(),case when p_reverse then gen_random_uuid() end,
   gen_random_uuid(),gen_random_uuid(),p_user,gen_random_uuid(),1,case when p_reverse then '{}'::uuid[] else array[p_item] end,
   case when p_reverse then array[p_item] else '{}'::uuid[] end,'clip','none','IDR','freelancer','not_payable','{}',repeat('a',64),p_user);
$$;
select pg_temp.accept('24000000-0000-0000-0000-0000000000f1','24000000-0000-0000-0000-00000000000f',90);

-- Codes and the no-program state.
select pg_temp.as_user('24000000-0000-0000-0000-00000000000a'); set local role egvox_api;
insert into r values('a_code',pg_temp.try($$select to_jsonb(public.referral_my_code())$$)),
 ('a_code_again',pg_temp.try($$select to_jsonb(public.referral_my_code())$$)),
 ('a_save',pg_temp.try($$select to_jsonb(public.referral_program_save(null,'international',30,'',
    '[{"approved_minutes":60,"referrer_reward_minor":1000,"referee_reward_minor":1000}]'::jsonb))$$));
reset role;
select pg_temp.as_user('24000000-0000-0000-0000-00000000000e'); set local role egvox_api;
insert into r values('e_code',pg_temp.try($$select to_jsonb(public.referral_my_code())$$));
reset role;
select pg_temp.as_user('24000000-0000-0000-0000-00000000000d'); set local role egvox_api;
insert into r values('d_code',pg_temp.try($$select to_jsonb(public.referral_my_code())$$));
reset role;
select ok((select v#>>'{}' ~ '^[A-HJ-NP-Z2-9]{8}$' from r where k='e_code') and (select v from r where k='d_code')='"55000"'::jsonb,
  'Registered freelancers get a code without the optional capability profile; non-freelancers do not');
select pg_temp.as_user('24000000-0000-0000-0000-00000000000b'); set local role egvox_api;
insert into r values('b_claim_noprog',pg_temp.try(format('select public.referral_claim(%L)',(select v#>>'{}' from r where k='a_code'))));
reset role;
select ok((select v#>>'{}' ~ '^[A-HJ-NP-Z2-9]{8}$' from r where k='a_code') and (select v from r where k='a_code')=(select v from r where k='a_code_again'),
  'Each freelancer gets one stable 8-character code');
select is((select v from r where k='a_save'),'"42501"'::jsonb,'Freelancers cannot configure referral programs');
select is((select v from r where k='b_claim_noprog'),'"55000"'::jsonb,'Codes cannot be applied while no program is active in the region');

-- Super Admin configures and activates the program (Atlas Capture: 1/20/50 approved hours, USD 10/50/100 each side).
select pg_temp.as_user('24000000-0000-0000-0000-00000000000d'); set local role egvox_api;
insert into r values('bad_idr',pg_temp.try($$select to_jsonb(public.referral_program_save(null,'indonesia',30,'',
    '[{"approved_minutes":60,"referrer_reward_minor":16500000,"referee_reward_minor":16500000}]'::jsonb))$$));
insert into r values('prog',pg_temp.try($$select to_jsonb(public.referral_program_save(null,'international',30,'Owner terms summary',
    '[{"approved_minutes":60,"referrer_reward_minor":1000,"referee_reward_minor":1000},
      {"approved_minutes":1200,"referrer_reward_minor":5000,"referee_reward_minor":5000},
      {"approved_minutes":3000,"referrer_reward_minor":10000,"referee_reward_minor":10000}]'::jsonb))$$));
insert into r values('activate',pg_temp.try(format('select public.referral_program_activate(%L)',(select v#>>'{}' from r where k='prog'))));
reset role;
select is((select v from r where k='bad_idr'),'"23514"'::jsonb,'Programs are USD only (no separate rupiah program)');
select is((select status from public.referral_programs where id=(select (v#>>'{}')::uuid from r where k='prog')),'active','The owner activates the program');
select throws_ok(format($$update public.referral_program_milestones set referrer_reward_minor=1 where program_id=%L$$,(select v#>>'{}' from r where k='prog')),
  '55000',null,'An activated program is immutable');

-- Claim rules.
select pg_temp.as_user('24000000-0000-0000-0000-00000000000a'); set local role egvox_api;
insert into r values('a_own',pg_temp.try(format('select public.referral_claim(%L)',(select v#>>'{}' from r where k='a_code'))));
reset role;
select pg_temp.as_user('24000000-0000-0000-0000-00000000000c'); set local role egvox_api;
insert into r values('c_region',pg_temp.try(format('select public.referral_claim(%L)',(select v#>>'{}' from r where k='a_code'))));
reset role;
select pg_temp.as_user('24000000-0000-0000-0000-00000000000f'); set local role egvox_api;
insert into r values('f_worked',pg_temp.try(format('select public.referral_claim(%L)',(select v#>>'{}' from r where k='a_code'))));
reset role;
select pg_temp.as_user('24000000-0000-0000-0000-00000000000b'); set local role egvox_api;
insert into r values('b_claim',pg_temp.try(format('select public.referral_claim(lower(%L))',(select v#>>'{}' from r where k='a_code')))),
 ('b_claim_again',pg_temp.try(format('select public.referral_claim(%L)',(select v#>>'{}' from r where k='a_code')))),
 ('b_code',pg_temp.try($$select to_jsonb(public.referral_my_code())$$));
reset role;
select pg_temp.as_user('24000000-0000-0000-0000-00000000000a'); set local role egvox_api;
insert into r values('a_mutual',pg_temp.try(format('select public.referral_claim(%L)',(select v#>>'{}' from r where k='b_code'))));
reset role;
select is((select v from r where k='a_own'),'"23514"'::jsonb,'Self-referral is rejected');
select ok((select v->>'currency'='USD' and v->>'region'='international' from r where k='c_region'),
  'Indonesian and other freelancers share the global USD program');
select is((select v from r where k='f_worked'),'"23514"'::jsonb,'Codes must be applied before the first approved work');
select ok((select v ? 'id' from r where k='b_claim') and (select v from r where k='b_claim_again')='"23505"'::jsonb,
  'A freelancer applies one code once (case-insensitive)');
select is((select v from r where k='a_mutual'),'"23514"'::jsonb,'Mutual referrals are rejected');

-- Approved hours drive the milestones; both sides are paid once per milestone through the ledger.
select pg_temp.accept('24000000-0000-0000-0000-0000000000b1','24000000-0000-0000-0000-00000000000b',30);
select is((select count(*)::int from public.referral_rewards),0,'No bonus below the first milestone');
select pg_temp.accept('24000000-0000-0000-0000-0000000000b2','24000000-0000-0000-0000-00000000000b',40);
select ok((select count(*)=2 and sum(amount_minor)=2000 from public.referral_rewards where milestone_sequence=1)
  and (select balance_minor from public.ledger_account_balances where owner_id='24000000-0000-0000-0000-00000000000a' and account_type='freelancer_payable' and region='international')=1000
  and (select balance_minor from public.ledger_account_balances where owner_id='24000000-0000-0000-0000-00000000000b' and account_type='freelancer_payable' and region='international')=1000,
  'At the first milestone both referrer and referred freelancer are credited');
select ok((select count(*)=1 from public.notifications where recipient_user_id='24000000-0000-0000-0000-00000000000a' and event_type='referral.reward.earned'),
  'The referrer is notified');
select pg_temp.accept('24000000-0000-0000-0000-0000000000b2','24000000-0000-0000-0000-00000000000b',0,true);
select pg_temp.accept('24000000-0000-0000-0000-0000000000b3','24000000-0000-0000-0000-00000000000b',35);
select is((select count(*)::int from public.referral_rewards),2,'Reversed items do not count and milestones are paid once');

-- Dashboard data and administration.
select pg_temp.as_user('24000000-0000-0000-0000-00000000000a'); set local role egvox_api;
insert into r values('a_over',pg_temp.try('select public.referral_overview()'));
reset role;
select ok((select jsonb_array_length(v->'friends')=2 and f->>'first_name'='Budi' and (f->>'approved_ms')::bigint=65*60000
   and (f->>'earned_minor')::bigint=1000 and f->'email' is null
   from r, jsonb_array_elements(r.v->'friends') f where r.k='a_over' and f->>'first_name'='Budi'),
  'The referrer sees the friend''s first name and approved-hour progress');
select pg_temp.as_user('24000000-0000-0000-0000-00000000000d'); set local role egvox_api;
insert into r values('void',pg_temp.try(format('select public.referral_reward_void(%L,%L)',
  (select id from public.referral_rewards where beneficiary_role='referrer'),'Duplicate account detected')));
insert into r values('void_again',pg_temp.try(format('select public.referral_reward_void(%L,%L)',
  (select id from public.referral_rewards where beneficiary_role='referrer'),'Duplicate account detected')));
reset role;
select ok((select status from public.referral_rewards where beneficiary_role='referrer')='voided'
  and (select balance_minor from public.ledger_account_balances where owner_id='24000000-0000-0000-0000-00000000000a' and account_type='freelancer_payable')=0
  and (select v from r where k='void_again')='"55000"'::jsonb,'Voiding posts a compensating entry once');
select throws_ok($$delete from public.referral_rewards$$,'55000',null,'Referral bonuses are append-only');

select * from finish();
rollback;
