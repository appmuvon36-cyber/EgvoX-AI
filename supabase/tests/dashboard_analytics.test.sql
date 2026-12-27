-- Dashboard analytics: every scope is authorized server-side; no cross-organization or cross-persona reads.
begin;
create extension if not exists pgtap;
select plan(10);

insert into auth.users(id,email) values
 ('22200000-0000-0000-0000-00000000000a','v@p222.test'),('22200000-0000-0000-0000-00000000000e','x@p222.test'),
 ('22200000-0000-0000-0000-00000000000f','f@p222.test'),('22200000-0000-0000-0000-00000000000b','n@p222.test'),('22200000-0000-0000-0000-0000000000a3','sa@p222.test');
insert into public.profiles(id) values('22200000-0000-0000-0000-00000000000a'),('22200000-0000-0000-0000-00000000000e'),
 ('22200000-0000-0000-0000-00000000000f'),('22200000-0000-0000-0000-00000000000b'),('22200000-0000-0000-0000-0000000000a3') on conflict do nothing;
insert into public.organizations(id,kind,legal_name,country_code,registration_identifier,business_email,industry,contact_person,authorized_representative,
  business_purpose,terms_accepted_at,terms_version,verification_status,catalog_publishing_enabled,created_by) values
 ('22200000-0000-0000-0000-0000000000a1','vendor','P222 Vendor A','ID','P222-A','a@p222.test','data','A','A','c',now(),'v1','approved',true,'22200000-0000-0000-0000-00000000000a'),
 ('22200000-0000-0000-0000-0000000000b1','vendor','P222 Vendor B','ID','P222-B','b@p222.test','data','B','B','c',now(),'v1','approved',true,'22200000-0000-0000-0000-00000000000e');
insert into public.organization_members(organization_id,user_id,role_id,status,created_by) values
 ('22200000-0000-0000-0000-0000000000a1','22200000-0000-0000-0000-00000000000a','vendor_owner','active','22200000-0000-0000-0000-00000000000a'),
 ('22200000-0000-0000-0000-0000000000b1','22200000-0000-0000-0000-00000000000e','vendor_owner','active','22200000-0000-0000-0000-00000000000e');
update public.user_preferences set active_organization_id='22200000-0000-0000-0000-0000000000a1' where user_id='22200000-0000-0000-0000-00000000000a';
update public.user_preferences set active_organization_id='22200000-0000-0000-0000-0000000000b1' where user_id='22200000-0000-0000-0000-00000000000e';
insert into public.freelancer_profiles(user_id,public_handle,headline,biography,country_code,city,service_scope,profile_status)
 values('22200000-0000-0000-0000-00000000000f','p222-free','Synthetic dashboard freelancer','Synthetic biography for isolated tests only.','ID','Jakarta','Synthetic scope','approved');
insert into public.user_role_assignments(user_id,role_id,organization_id,status) values
 ('22200000-0000-0000-0000-00000000000f','freelancer_contributor',null,'active'),('22200000-0000-0000-0000-00000000000b','freelancer_annotator',null,'active'),('22200000-0000-0000-0000-0000000000a3','super_admin',null,'active');
insert into auth.mfa_factors(id,user_id,factor_type,status,created_at,updated_at) values(gen_random_uuid(),'22200000-0000-0000-0000-0000000000a3','totp','verified',now(),now());

create temp table r(k text primary key, v jsonb); grant all on r to egvox_api;
create function pg_temp.as_user(u text, aal text default 'aal2') returns void language sql as $$
 select set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','aal',aal,
   'amr',jsonb_build_array(jsonb_build_object('method',case when aal='aal2' then 'totp' else 'password' end,'timestamp',extract(epoch from now())::bigint::text)))::text,true) $$;
create function pg_temp.try(q text) returns jsonb language plpgsql as $$
declare v jsonb; begin execute q into v; return coalesce(v,'"ok"'::jsonb); exception when others then return to_jsonb(sqlstate); end $$;
grant execute on function pg_temp.try(text) to egvox_api;

select ok(not has_function_privilege('authenticated','public.dashboard_analytics(text,uuid,integer)','EXECUTE'),'clients cannot call the analytics function directly');

select pg_temp.as_user('22200000-0000-0000-0000-00000000000f'); set local role egvox_api;
insert into r select 'f_own',public.dashboard_analytics('freelancer',null,6);
insert into r select 'f_platform',pg_temp.try($$select public.dashboard_analytics('platform',null,6)$$);
insert into r select 'f_vendor',pg_temp.try($$select public.dashboard_analytics('vendor','22200000-0000-0000-0000-0000000000a1',6)$$);
reset role;
select is((select v->>'scope' from r where k='f_own'),'freelancer','a freelancer reads their own dashboard');
select is((select v#>>'{}' from r where k='f_platform'),'42501','a freelancer cannot read the platform dashboard');
select is((select v#>>'{}' from r where k='f_vendor'),'42501','a freelancer cannot read a vendor dashboard');

select pg_temp.as_user('22200000-0000-0000-0000-00000000000b'); set local role egvox_api;
insert into r select 'n_own',pg_temp.try($$select public.dashboard_analytics('freelancer',null,6)$$);
reset role;
select is((select v->>'scope' from r where k='n_own'),'freelancer','a freelancer with an active role but no public profile yet reads their own dashboard');

select pg_temp.as_user('22200000-0000-0000-0000-00000000000a'); set local role egvox_api;
insert into r select 'v_own',public.dashboard_analytics('vendor','22200000-0000-0000-0000-0000000000a1',6);
insert into r select 'v_other',pg_temp.try($$select public.dashboard_analytics('vendor','22200000-0000-0000-0000-0000000000b1',6)$$);
insert into r select 'v_free',pg_temp.try($$select public.dashboard_analytics('freelancer',null,6)$$);
reset role;
select is((select (v->>'money_visible')::boolean from r where k='v_own'),true,'a vendor owner sees their organization money totals');
select is((select v#>>'{}' from r where k='v_other'),'42501','a vendor cannot read another organization dashboard');
select is((select v#>>'{}' from r where k='v_free'),'42501','the freelancer dashboard needs a freelancer role or profile');

select pg_temp.as_user('22200000-0000-0000-0000-0000000000a3','aal1'); set local role egvox_api;
insert into r select 'sa_aal1',pg_temp.try($$select public.dashboard_analytics('platform',null,6)$$);
reset role;
select is((select v#>>'{}' from r where k='sa_aal1'),'42501','platform reporting requires a recent MFA session');
select pg_temp.as_user('22200000-0000-0000-0000-0000000000a3'); set local role egvox_api;
insert into r select 'sa',public.dashboard_analytics('platform',null,6);
reset role;
select is((select v->>'scope' from r where k='sa'),'platform','super admin with MFA reads the platform dashboard');

select * from finish();
rollback;
