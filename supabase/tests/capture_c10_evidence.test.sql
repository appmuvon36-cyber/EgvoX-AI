-- Capture C10: policies and evidence are written through functions only, evidence is final and not readable by the API role. Rolled back.
begin;
create extension if not exists pgtap;
select plan(10);

create temp table f(n text, r text);
insert into f values('save_capture_qa_policy','egvox_api'),('publish_capture_qa_policy','egvox_api'),('capture_qa_policy_published','egvox_api'),
 ('capture_review_ready','egvox_api'),('capture_review_evaluations','egvox_api'),('capture_qa_evaluations_due','egvox_worker'),
 ('record_capture_qa_evaluation','egvox_worker'),('capture_evidence_deadline',null),('capture_hard_gate_failed',null),('capture_qa_policy_guard',null);
create temp view p as select x.oid,x.proconfig,f.* from pg_proc x join pg_namespace s on s.oid=x.pronamespace and s.nspname='public' join f on f.n=x.proname;
select is((select count(*)::int from p where exists(select 1 from unnest(proconfig) c where c like 'search_path=%')),10,'Every function exists once with a fixed search path');
select is((select string_agg(n||':'||r2,',') from p cross join unnest(array['anon','authenticated','egvox_api','egvox_worker','egvox_analysis']) r2
  where has_function_privilege(r2,oid,'EXECUTE')<>coalesce(r2=r,false)),null,'Each function is executable by its one role only');
select is((select count(*)::int from pg_proc where proname='create_capture_task' and has_function_privilege('egvox_api',oid,'EXECUTE')),2,'The API before this migration still creates tasks');
select is((select count(*)::int from pg_class where oid in ('public.capture_qa_policies'::regclass,'public.capture_qa_evaluations'::regclass) and relrowsecurity),2,'RLS is on');
select is((select string_agg(distinct table_name||':'||grantee||':'||privilege_type,',') from information_schema.role_table_grants
  where table_name in ('capture_qa_policies','capture_qa_evaluations') and grantee in ('anon','authenticated','egvox_api','egvox_worker','egvox_analysis','PUBLIC')),
  'capture_qa_policies:egvox_api:SELECT','The API role reads policies, and nobody reads evidence directly');
select is((select count(*)::int from public.capture_qa_policies),0,'No policy is seeded');

create function pg_temp.u(p text) returns uuid language sql as $$ select ('cb000000-0000-0000-0000-'||lpad(p,12,'0'))::uuid $$;
set local session_replication_role=replica;
insert into public.capture_qa_policies(id,version,policy,status,sha256,needs_analysis,created_by,published_by,published_at)
 values(pg_temp.u('1'),900001,'{}','published',repeat('a',64),false,pg_temp.u('2'),pg_temp.u('2'),now());
insert into public.capture_qa_evaluations(id,recording_id,version_id,policy_version_id,evaluator_version,class,result,sha256)
 values(pg_temp.u('3'),pg_temp.u('4'),pg_temp.u('5'),pg_temp.u('1'),1,'ACCEPTED','{}',repeat('b',64));
set local session_replication_role=origin;
select throws_ok($$update public.capture_qa_policies set policy='{"a":1}' where id=pg_temp.u('1')$$,'55000',null,'A published policy is frozen');
select throws_ok($$update public.capture_qa_evaluations set class='REJECTED' where id=pg_temp.u('3')$$,null,null,'Evidence is final');
select throws_ok($$delete from public.capture_qa_evaluations where id=pg_temp.u('3')$$,null,null,'Evidence is never deleted');
select throws_ok($$select public.record_capture_qa_evaluation(pg_temp.u('5'),pg_temp.u('1'),null,1,'ACCEPTED','{"class":"ACCEPTED"}')$$,'22023',null,'Evidence belongs to a recording of a task with this policy');
select * from finish();
rollback;
