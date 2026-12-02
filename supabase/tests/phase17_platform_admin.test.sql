-- Phase 17 closure: platform role and account administration through audited functions (no service-role SQL), with guards
-- for self-revocation, the last Super Admin and self-suspension; unified review queue; governance summary.
begin;
create extension if not exists pgtap;
select plan(16);

select ok(not has_function_privilege('authenticated','public.admin_set_platform_role(uuid,text,boolean,text)','EXECUTE')
  and not has_function_privilege('anon','public.admin_find_users(text)','EXECUTE')
  and has_function_privilege('egvox_api','public.admin_set_account_status(uuid,text,text)','EXECUTE')
  and not has_function_privilege('egvox_api','public.admin_active_super_admins()','EXECUTE'),'Administration functions are server-only');

insert into auth.users(id,email) values('17200000-0000-0000-0000-00000000000a','root@p17a.test'),('17200000-0000-0000-0000-00000000000b','fin@p17a.test'),
 ('17200000-0000-0000-0000-00000000000c','ops@p17a.test');
insert into public.user_role_assignments(user_id,role_id,organization_id,status) values('17200000-0000-0000-0000-00000000000a','super_admin',null,'active'),
 ('17200000-0000-0000-0000-00000000000c','data_operations',null,'active');
update public.profiles set display_name='Root Admin' where id='17200000-0000-0000-0000-00000000000a';
update public.profiles set display_name='Fina Operator' where id='17200000-0000-0000-0000-00000000000b';
create function pg_temp.as_user(u text) returns void language sql as $$
 select set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','aal','aal2',
   'amr',jsonb_build_array(jsonb_build_object('method','totp','timestamp',extract(epoch from now())::bigint::text)))::text,true) $$;

select pg_temp.as_user('17200000-0000-0000-0000-00000000000c');
select throws_ok($$select public.admin_set_platform_role('17200000-0000-0000-0000-00000000000b','finance_operator',true,'Second finance operator')$$,'42501',null,
  'Only Super Admins manage platform roles');
select ok(public.admin_find_users('fin@p17a') is null,'Non-admins cannot search accounts');
select pg_temp.as_user('17200000-0000-0000-0000-00000000000a');
select is((public.admin_find_users('fin@p17a.test')->0->>'email'),'fin@p17a.test','Super Admin finds an account by email');
select throws_ok($$select public.admin_set_platform_role('17200000-0000-0000-0000-00000000000b','finance_operator',true,'short')$$,'23514',null,'A reason is required');
select throws_ok($$select public.admin_set_platform_role('17200000-0000-0000-0000-00000000000b','vendor_owner',true,'Not a platform role at all')$$,'22023',null,
  'Only platform roles are granted here');
select ok((public.admin_set_platform_role('17200000-0000-0000-0000-00000000000b','finance_operator',true,'Second finance operator for dual control')->>'changed')::boolean,
  'Super Admin grants Finance Operator');
select ok(exists(select 1 from public.audit_events where action='platform.role_granted' and target_id='17200000-0000-0000-0000-00000000000b'
  and actor_user_id='17200000-0000-0000-0000-00000000000a' and metadata->>'role_id'='finance_operator'),'Grants are audited with actor and reason');
select ok(not (public.admin_set_platform_role('17200000-0000-0000-0000-00000000000b','finance_operator',true,'Second finance operator for dual control')->>'changed')::boolean,
  'Granting twice is idempotent');
select throws_ok($$select public.admin_set_platform_role('17200000-0000-0000-0000-00000000000a','super_admin',false,'Stepping down from admin')$$,'42501',null,
  'Super Admins cannot revoke their own role');
select throws_ok($$select public.admin_set_account_status('17200000-0000-0000-0000-00000000000a','suspended','Testing self suspension')$$,'42501',null,
  'Admins cannot suspend themselves');
select is((public.admin_set_account_status('17200000-0000-0000-0000-00000000000b','suspended','Left the finance team')->>'status'),'suspended','Super Admin suspends an account');
select ok((public.admin_governance_summary()->'platform_roles'->>'finance_operator')::int=0,'Suspended holders do not count toward role coverage');
select ok((public.admin_set_account_status('17200000-0000-0000-0000-00000000000b','active','Returned to the finance team')->>'status')='active'
  and (public.admin_set_platform_role('17200000-0000-0000-0000-00000000000b','finance_operator',false,'Moved to another team')->>'status')='revoked',
  'Reactivation and revocation are supported');
select ok(jsonb_typeof(public.admin_review_queue())='array' and jsonb_typeof(public.admin_platform_roster())='array','Queue and roster are available to Super Admin');
-- Another Super Admin cannot remove the last one either.
insert into public.user_role_assignments(user_id,role_id,organization_id,status) values('17200000-0000-0000-0000-00000000000c','super_admin',null,'active');
select pg_temp.as_user('17200000-0000-0000-0000-00000000000c');
select public.admin_set_platform_role('17200000-0000-0000-0000-00000000000a','super_admin',false,'Rotating the root administrator');
select throws_ok($$select public.admin_set_account_status('17200000-0000-0000-0000-00000000000c','suspended','Cannot lock everyone out')$$,'42501',null,
  'The remaining Super Admin cannot lock the platform out');

select * from finish();
rollback;
