-- Capture C7: only staff functions write prompt catalogs and a signed catalog is final (SEC-DB-1, SEC-DB-2, SEC-DB-3, FR-C-93). Rolled back.
begin;
create extension if not exists pgtap;
select plan(11);

create temp table f(n text, api boolean);
insert into f values('capture_prompt_catalog_guard',false),('save_capture_prompt_catalog',true),('publish_capture_prompt_catalog',true),('capture_task_prompt_catalog',true);
create temp view p as select x.oid,x.proconfig,f.* from pg_proc x join pg_namespace s on s.oid=x.pronamespace and s.nspname='public' join f on f.n=x.proname;
select is((select count(*)::int from p where exists(select 1 from unnest(proconfig) c where c like 'search_path=%')),4,'Every function exists once with a fixed search path');
select is((select count(*)::int from p where has_function_privilege('anon',oid,'EXECUTE') or has_function_privilege('authenticated',oid,'EXECUTE')
  or has_function_privilege('egvox_worker',oid,'EXECUTE')),0,'Browser roles and the worker execute none of them');
select is((select string_agg(n,',') from p where has_function_privilege('egvox_api',oid,'EXECUTE')<>api),null,'The API role executes only its own');
select ok((select relrowsecurity from pg_class where oid='public.capture_prompt_catalogs'::regclass),'RLS is on');
select is((select string_agg(grantee||':'||privilege_type,',') from information_schema.role_table_grants where table_name='capture_prompt_catalogs'
  and grantee in ('anon','authenticated','egvox_api','egvox_worker','PUBLIC')),'egvox_api:SELECT','The API role only reads, browsers and the worker get nothing');
select is((select count(*)::int from public.capture_prompt_catalogs),0,'The migration seeds no text');

create function pg_temp.u(p text) returns uuid language sql as $$ select ('c7000000-0000-0000-0000-'||lpad(p,12,'0'))::uuid $$;
set local session_replication_role=replica;
insert into public.capture_prompt_catalogs(id,version,catalog,status,envelope,sha256,key_id,created_by,published_by,published_at) values
 (pg_temp.u('2'),2000000001,'{}','published','{}',repeat('c',64),'cap-202601-01',pg_temp.u('1'),pg_temp.u('1'),now()),
 (pg_temp.u('3'),2000000002,'{}','draft',null,null,null,pg_temp.u('1'),null,null);
set local session_replication_role=origin;
select throws_ok($$update public.capture_prompt_catalogs set catalog='{"a":1}' where id=pg_temp.u('2')$$,'55000',null,'A signed catalog is final');
select throws_ok($$delete from public.capture_prompt_catalogs where id=pg_temp.u('3')$$,'55000',null,'A catalog is never deleted');
select throws_ok($$update public.capture_prompt_catalogs set status='published' where id=pg_temp.u('3')$$,'23514',null,'Publishing needs the signed envelope');
create function pg_temp.as_api(p_sql text) returns void language plpgsql as $$
begin
 set local role egvox_api;
 begin execute p_sql; exception when others then reset role; raise; end;
 reset role;
end $$;
select throws_ok($$select pg_temp.as_api('select public.save_capture_prompt_catalog(gen_random_uuid(),''{}'',true)')$$,'42501',null,'Saving needs the staff permission');
create temp table seen(n int); grant insert,select on seen to egvox_api;
select pg_temp.as_api('insert into pg_temp.seen select count(*) from public.capture_prompt_catalogs');
select is((select n from seen),0,'RLS hides the catalogs from other sessions');
select * from finish();
rollback;
