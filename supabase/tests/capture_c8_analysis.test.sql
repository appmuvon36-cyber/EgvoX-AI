-- Capture C8: the analysis role runs queue functions only, results are final, links are readable by nobody (SEC-WK-2, SEC-WK-3). Rolled back.
begin;
create extension if not exists pgtap;
select plan(17);

create temp table f(n text, r text);
insert into f values('claim_capture_analysis','egvox_analysis'),('extend_capture_analysis','egvox_analysis'),('capture_analysis_urls','egvox_analysis'),
 ('register_capture_analysis_files','egvox_analysis'),('complete_capture_analysis','egvox_analysis'),('fail_capture_analysis','egvox_analysis'),
 ('capture_links_to_sign','egvox_worker'),('sign_capture_link','egvox_worker'),('capture_derived_check_files','egvox_worker'),
 ('record_capture_derived_check','egvox_worker'),('capture_derived_due','egvox_worker'),('capture_derived_deleted','egvox_worker'),
 ('capture_analysis_wanted',null),('capture_analysis_lease',null),('capture_analysis_guard',null),('capture_derived_file_guard',null);
create temp view p as select x.oid,x.proconfig,f.* from pg_proc x join pg_namespace s on s.oid=x.pronamespace and s.nspname='public' join f on f.n=x.proname;
select is((select count(*)::int from p where exists(select 1 from unnest(proconfig) c where c like 'search_path=%')),16,'Every function exists once with a fixed search path');
select is((select string_agg(n||':'||r2,',') from p cross join unnest(array['anon','authenticated','egvox_api','egvox_worker','egvox_analysis']) r2
  where has_function_privilege(r2,oid,'EXECUTE')<>coalesce(r2=r,false)),null,'Each function is executable by its one role only');
select is((select string_agg(x.proname,',' order by x.proname) from pg_proc x join pg_namespace s on s.oid=x.pronamespace and s.nspname='public'
  where x.prosecdef and has_function_privilege('egvox_analysis',x.oid,'EXECUTE') and not has_function_privilege('anon',x.oid,'EXECUTE') and x.proname not in (select n from f where r='egvox_analysis')),
  null,'The analysis role runs no other definer function');
select is((select count(*)::int from information_schema.role_table_grants where grantee='egvox_analysis'),0,'The analysis role has no table access');
select is((select string_agg(rolname,',') from pg_roles where rolname<>'egvox_analysis_app' and pg_has_role('egvox_analysis_app',oid,'MEMBER')),'egvox_analysis',
  'Its login can become the analysis role only');
select ok((select rolcanlogin and rolconnlimit=3 and not rolsuper and not rolbypassrls and not rolcreaterole from pg_roles where rolname='egvox_analysis_app'),'The login is limited');
select ok(not pg_has_role('egvox_api','egvox_analysis','MEMBER') and not pg_has_role('egvox_worker','egvox_analysis','MEMBER'),'The other roles cannot become it');
select is((select count(*)::int from pg_class where oid in ('public.capture_analyses'::regclass,'public.capture_derived_files'::regclass,'public.capture_analysis_links'::regclass)
  and relrowsecurity),3,'RLS is on');
select is((select string_agg(distinct table_name||':'||grantee||':'||privilege_type,',' order by table_name||':'||grantee||':'||privilege_type) from information_schema.role_table_grants
  where table_name in ('capture_analyses','capture_derived_files','capture_analysis_links') and grantee in ('anon','authenticated','egvox_api','egvox_worker','egvox_analysis','PUBLIC')),
  'capture_analyses:egvox_api:SELECT,capture_derived_files:egvox_api:SELECT','The API reads results, and no role reads the links');
select is((select public from storage.buckets where id='media-derived-private'),false,'The bucket is private');

create function pg_temp.u(p text) returns uuid language sql as $$ select ('c8000000-0000-0000-0000-'||lpad(p,12,'0'))::uuid $$;
set local session_replication_role=replica;
insert into public.capture_analyses(id,recording_id,version_id,analysis_version,job_id,status,summary,completed_at) values
 (pg_temp.u('1'),pg_temp.u('9'),pg_temp.u('8'),1,pg_temp.u('7'),'succeeded','{}',now()),(pg_temp.u('2'),pg_temp.u('9'),pg_temp.u('8'),2,pg_temp.u('7'),'storing',null,null);
insert into public.capture_derived_files(id,analysis_id,kind,name,object_key,sha256,size_bytes,media_type,attempt,stored_at) values
 (pg_temp.u('3'),pg_temp.u('1'),'proxy','proxy.mp4','derived/c8-test',repeat('a',64),1,'video/mp4',1,now());
set local session_replication_role=origin;
select throws_ok($$update public.capture_analyses set summary='{"a":1}' where id=pg_temp.u('1')$$,'55000',null,'A finished result is final');
select throws_ok($$delete from public.capture_analyses where id=pg_temp.u('2')$$,'55000',null,'A result is never deleted');
select throws_ok($$update public.capture_analyses set version_id=pg_temp.u('5') where id=pg_temp.u('2')$$,'55000',null,'A result keeps its source');
select throws_ok($$update public.capture_analyses set status='succeeded',completed_at=now() where id=pg_temp.u('2')$$,'23514',null,'A success needs a summary');
select throws_ok($$update public.capture_derived_files set sha256=repeat('b',64) where id=pg_temp.u('3')$$,'55000',null,'A stored file is final');
select lives_ok($$update public.capture_derived_files set deleted_at=now() where id=pg_temp.u('3')$$,'A stored file can be marked as deleted');
select throws_ok($$delete from public.capture_derived_files where id=pg_temp.u('3')$$,'55000',null,'The record of a file stays');
select * from finish();
rollback;
