-- Capture C12: the helpers of the account deletion are reachable through the compliance functions only. Rolled back.
begin;
create extension if not exists pgtap;
select plan(4);
create temp view p as select x.oid,x.proname,x.proconfig,x.prosecdef from pg_proc x join pg_namespace s on s.oid=x.pronamespace and s.nspname='public'
 where x.proname in ('capture_erase_account','erase_sign_in','capture_account_export');
select is((select count(*)::int from p where prosecdef and exists(select 1 from unnest(proconfig) c where c like 'search_path=%')),3,'Every helper exists once with a fixed search path');
select is((select string_agg(proname||':'||r,',') from p cross join unnest(array['anon','authenticated','service_role','egvox_api','egvox_worker','egvox_analysis']) r
  where has_function_privilege(r,oid,'EXECUTE')),null,'No role calls a helper directly');
select is((select count(*)::int from pg_proc where proname in ('dsr_erasure_assessment','dsr_apply_erasure','dsr_build_export') and has_function_privilege('egvox_api',oid,'EXECUTE')
  and not has_function_privilege('authenticated',oid,'EXECUTE')),3,'The compliance functions keep their grants');

insert into auth.users(id,email,encrypted_password) values('c1200000-0000-0000-0000-000000000001','person@c12.test','x');
select public.erase_sign_in('c1200000-0000-0000-0000-000000000001');
insert into auth.users(id,email) values('c1200000-0000-0000-0000-000000000002','person@c12.test');
select is((select email||(banned_until>now())::text from auth.users where id='c1200000-0000-0000-0000-000000000001'),
 'deleted-c1200000-0000-0000-0000-000000000001@deleted.invalidtrue','The address is free for a new account and the old one cannot sign in');
select * from finish();
rollback;
