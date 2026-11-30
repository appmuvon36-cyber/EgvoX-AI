create extension if not exists pgtap with schema extensions;
begin;
select plan(29);
select has_table('public','profiles','profiles table exists');
select has_table('public','user_preferences','user preferences table exists');
select has_table('public','organizations','organizations table exists');
select has_table('public','organization_members','organization memberships exist');
select has_table('public','organization_invitations','organization invitations exist');
select has_table('public','resource_assignments','resource and project assignments exist');
select has_table('public','identity_rate_limits','durable identity rate limits exist');
select has_table('public','user_role_assignments','role assignments exist');
select has_table('public','verification_cases','verification cases exist');
select has_table('public','verification_documents','verification documents exist');
select ok((select relrowsecurity from pg_class where oid='public.profiles'::regclass),'profiles RLS enabled');
select ok((select relrowsecurity from pg_class where oid='public.organizations'::regclass),'organizations RLS enabled');
select ok((select relrowsecurity from pg_class where oid='public.identity_rate_limits'::regclass),'identity rate limits RLS enabled');
select ok((select relrowsecurity from pg_class where oid='public.organization_members'::regclass),'membership RLS enabled');
select ok((select not has_function_privilege('anon','public.provision_platform_role(uuid,text,text)','EXECUTE')),'anon cannot provision platform roles');
select ok((select not has_function_privilege('authenticated','public.provision_resource_assignment(uuid,text,uuid,uuid,text,text)','EXECUTE')),'authenticated cannot provision resource assignments');
select ok((select not has_table_privilege('authenticated','public.verification_cases','UPDATE')),'verification decisions cannot bypass the MFA RPC');
select ok((select not has_table_privilege('authenticated','public.organizations','INSERT')),'browser clients cannot create organizations outside FastAPI');
select ok((select not has_function_privilege('authenticated','public.accept_org_invitation(text,uuid)','EXECUTE')),'browser clients cannot mutate invitations outside FastAPI');
select ok((select has_function_privilege('egvox_api','public.accept_org_invitation(text,uuid)','EXECUTE')),'FastAPI can accept organization-bound invitations');
select ok((select not has_function_privilege('authenticated','public.consume_identity_rate_limit(text,integer,integer)','EXECUTE')),'browser clients cannot consume backend rate limits');
select ok((select has_function_privilege('egvox_api','public.consume_identity_rate_limit(text,integer,integer)','EXECUTE')),'FastAPI can consume durable identity rate limits');
select ok((select not has_function_privilege('authenticated','public.is_auth_session_active(uuid,uuid)','EXECUTE')),'browser clients cannot inspect server session state');
select ok((select has_function_privilege('egvox_api','public.is_auth_session_active(uuid,uuid)','EXECUTE')),'FastAPI can validate live Supabase session state');
select ok((select has_table_privilege('egvox_api','public.organizations','INSERT')),'private FastAPI role can create organizations through RLS');
select ok((select not has_function_privilege('authenticated','public.submit_verification_case(uuid)','EXECUTE')),'browser clients cannot submit verification outside FastAPI');
select ok((select not has_function_privilege('authenticated','public.write_audit_event(text,text,uuid,jsonb)','EXECUTE')),'browser clients cannot forge audit events');
select ok((select has_function_privilege('egvox_api','public.submit_verification_case(uuid)','EXECUTE')),'private FastAPI role can submit verification');
-- Browser roles have no table access (20261130000600); the recursion check runs as the FastAPI role. The role switch
-- result is captured in a temp table because pgTAP itself is not executable by egvox_api.
create temp table p02_recursion_check(passed boolean not null) on commit drop;
grant insert on p02_recursion_check to egvox_api;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
select set_config('request.jwt.claims','{"sub":"00000000-0000-0000-0000-000000000001","role":"authenticated"}',true);
set local role egvox_api;
do $$ begin
  perform count(*) from public.profiles;
  insert into p02_recursion_check values(true);
exception when others then
  insert into p02_recursion_check values(false);
end $$;
reset role;
select ok((select bool_and(passed) from p02_recursion_check),'profile read does not recurse through organization membership RLS');
select * from finish();
rollback;
