-- Capture C6: only staff functions fill the model registry, a signed bundle and a revocation are final, and phones see ids only
-- (SEC-DB-1, SEC-DB-2, SEC-DB-3, FR-C-45, FR-C-94, FR-C-98). Synthetic rows, rolled back.
begin;
create extension if not exists pgtap;
select plan(20);

create temp table f(n text, api boolean);
insert into f values('capture_model_file_guard',false),('capture_model_bundle_guard',false),('my_capture_model_bundles',false),
 ('register_capture_model_file',true),('verify_capture_model_file',true),('save_capture_model_bundle',true),('capture_model_bundle_issues',true),
 ('publish_capture_model_bundle',true),('revoke_capture_model',true),('capture_task_model_bundle',true),('capture_model_file_access',true),
 ('capture_revoked_model_versions',true);
create temp view p as select x.oid,x.proconfig,x.prosecdef,f.* from pg_proc x join pg_namespace s on s.oid=x.pronamespace and s.nspname='public' join f on f.n=x.proname;
select is((select count(*)::int from p),12,'Every function exists once');
select is((select count(*)::int from p where has_function_privilege('anon',oid,'EXECUTE') or has_function_privilege('authenticated',oid,'EXECUTE')
  or has_function_privilege('egvox_worker',oid,'EXECUTE')),0,'Browser roles and the worker execute none of them');
select is((select string_agg(n,',') from p where has_function_privilege('egvox_api',oid,'EXECUTE')<>api),null,'The API role executes only its own');
select is((select count(*)::int from p where not exists(select 1 from unnest(proconfig) c where c like 'search_path=%')),0,'Each has a fixed search path');
select is((select array_agg(role_id order by role_id) from public.role_permissions where permission_id='capture.model.manage'),array['data_operations','super_admin'],'Two staff roles manage models');
select is((select public from storage.buckets where id='capture-models-private'),false,'The model bucket is private');
select is((select count(*)::int from pg_class where oid in ('public.capture_model_files'::regclass,'public.capture_model_bundles'::regclass,
  'public.capture_model_revocations'::regclass) and relrowsecurity),3,'RLS is on for the three tables');
select is((select string_agg(distinct grantee||':'||privilege_type,',') from information_schema.role_table_grants where table_name in
  ('capture_model_files','capture_model_bundles','capture_model_revocations') and grantee in ('anon','authenticated','egvox_api','egvox_worker','PUBLIC')),
  'egvox_api:SELECT','The API role only reads, browsers and the worker get nothing');

create function pg_temp.u(p text) returns uuid language sql as $$ select ('c6000000-0000-0000-0000-'||lpad(p,12,'0'))::uuid $$;
set local session_replication_role=replica;
insert into public.capture_model_files(sha256,size_bytes,format,created_by,verified_by,verified_at) values
 (repeat('a',64),10,'tflite',pg_temp.u('1'),pg_temp.u('1'),now()),(repeat('b',64),10,'tflite',pg_temp.u('1'),null,null);
insert into public.capture_model_bundles(id,bundle_key,version,manifest,provenance,status,envelope,sha256,key_id,created_by,published_by,published_at) values
 (pg_temp.u('2'),'pgtap-models',1,'{"models":[]}','[]','published','{}',repeat('c',64),'cap-202601-01',pg_temp.u('1'),pg_temp.u('1'),now()),
 (pg_temp.u('3'),'pgtap-models',2,'{"models":[]}','[]','draft',null,null,null,pg_temp.u('1'),null,null);
insert into public.capture_model_revocations(version_id,kind,reason,revoked_by) values(pg_temp.u('2'),'bundle','Synthetic',pg_temp.u('1'));
set local session_replication_role=origin;

select throws_ok($$update public.capture_model_files set verified_at=null,verified_by=null where sha256=repeat('a',64)$$,'55000',null,'A verified file is final');
select throws_ok($$update public.capture_model_files set size_bytes=11 where sha256=repeat('b',64)$$,'55000',null,'A registered size does not change');
select throws_ok($$delete from public.capture_model_files where sha256=repeat('b',64)$$,'55000',null,'A file record is never deleted');
select throws_ok($$update public.capture_model_bundles set manifest='{}' where id=pg_temp.u('2')$$,'55000',null,'A signed bundle is final');
select throws_ok($$delete from public.capture_model_bundles where id=pg_temp.u('3')$$,'55000',null,'A bundle is never deleted');
select throws_ok($$update public.capture_model_bundles set status='published' where id=pg_temp.u('3')$$,'23514',null,'Publishing needs the signed envelope');
select throws_ok($$delete from public.capture_model_revocations where version_id=pg_temp.u('2')$$,'55000',null,'A revocation cannot be undone');
select throws_ok($$update public.capture_model_revocations set reason='Other' where version_id=pg_temp.u('2')$$,'55000',null,'or rewritten');

-- The production role of the API without a staff session.
create function pg_temp.as_api(p_sql text) returns void language plpgsql as $$
begin
 set local role egvox_api;
 begin execute p_sql; exception when others then reset role; raise; end;
 reset role;
end $$;
select throws_ok($$select pg_temp.as_api('select public.revoke_capture_model(gen_random_uuid(),''Synthetic'')')$$,'42501',null,'Revoking needs the staff permission');
select throws_ok($$select pg_temp.as_api('select public.capture_revoked_model_versions()')$$,'42501',null,'The list needs a contributor');
select throws_ok($$select pg_temp.as_api('insert into public.capture_model_revocations(version_id,kind,reason,revoked_by) values(gen_random_uuid(),''model'',''abc'',gen_random_uuid())')$$,
  '42501',null,'The API role cannot write the tables directly');
create temp table seen(n int); grant insert,select on seen to egvox_api;
select pg_temp.as_api('insert into pg_temp.seen select (select count(*) from public.capture_model_files)+(select count(*) from public.capture_model_bundles)+(select count(*) from public.capture_model_revocations)');
select is((select n from seen),0,'RLS hides the registry from other sessions');
select * from finish();
rollback;
