-- Phase 21 release readiness summary and credential-check audit: privileged platform staff only, no secrets.
begin;
create extension if not exists pgtap;
select plan(7);

insert into auth.users(id,email) values('21500000-0000-0000-0000-00000000000a','sa@p215.test'),('21500000-0000-0000-0000-00000000000b','u@p215.test');
insert into public.profiles(id) values('21500000-0000-0000-0000-00000000000a'),('21500000-0000-0000-0000-00000000000b') on conflict do nothing;
insert into public.user_role_assignments(user_id,role_id,organization_id,status) values('21500000-0000-0000-0000-00000000000a','super_admin',null,'active');
insert into auth.mfa_factors(id,user_id,factor_type,status,created_at,updated_at) values(gen_random_uuid(),'21500000-0000-0000-0000-00000000000a','totp','verified',now(),now());

create temp table r(k text primary key, v jsonb); grant all on r to egvox_api;
create function pg_temp.as_user(u text, aal text) returns void language sql as $$
 select set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','aal',aal,
   'amr',jsonb_build_array(jsonb_build_object('method','totp','timestamp',extract(epoch from now())::bigint::text)))::text,true) $$;

select pg_temp.as_user('21500000-0000-0000-0000-00000000000a','aal2');
set local role egvox_api;
insert into r select 'sa',public.admin_release_readiness();
select public.record_payment_credential_check('international','{"status":"verified","mode":"test","secret":"sk_live_should_not_be_stored"}');
reset role;
select pg_temp.as_user('21500000-0000-0000-0000-00000000000a','aal1');
set local role egvox_api;
insert into r select 'sa_aal1',public.admin_release_readiness();
reset role;
select pg_temp.as_user('21500000-0000-0000-0000-00000000000b','aal2');
set local role egvox_api;
insert into r select 'user',public.admin_release_readiness();
reset role;

select ok((select (v->>'super_admins')::int>=1 and (v->>'super_admins_with_mfa')::int>=1 from r where k='sa'),'privileged Super Admin sees MFA coverage');
select ok((select v->'legal_documents' ? 'privacy_notice' from r where k='sa'),'legal document coverage is reported per kind');
select is((select v from r where k='sa_aal1'),null,'without MFA the summary is withheld');
select is((select v from r where k='user'),null,'ordinary users get nothing');
select is((select metadata->>'status' from public.audit_events where action='platform.payment_credentials.verified' order by id desc limit 1),'verified','credential check is audited');
select ok((select not (metadata ? 'secret') from public.audit_events where action='platform.payment_credentials.verified' order by id desc limit 1),'audit keeps only region/status/mode, never other fields');
create function pg_temp.try_audit() returns text language plpgsql as $$
begin perform public.record_payment_credential_check('indonesia','{}'); return 'ok';
exception when others then return sqlstate; end $$;
select pg_temp.as_user('21500000-0000-0000-0000-00000000000b','aal2');
set local role egvox_api;
insert into r select 'user_audit',to_jsonb(pg_temp.try_audit());
reset role;
select is((select v#>>'{}' from r where k='user_audit'),'42501','non-admins cannot write the audit entry');

select * from finish();
rollback;
