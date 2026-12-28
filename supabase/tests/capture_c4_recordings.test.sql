-- Capture C4: recordings and events are written only through the functions, never move back and hold no location
-- (SEC-DB-1, SEC-DB-2, SEC-DB-3, SEC-DB-5, FR-C-24, FR-C-26). Synthetic rows, rolled back.
begin;
create extension if not exists pgtap;
select plan(18);

create temp table t(n text); insert into t values('public.capture_recordings'),('public.capture_recording_events');
select is((select count(*)::int from pg_class where relrowsecurity and oid in (select n::regclass from t)),2,'RLS is enabled');
select is((select count(*)::int from t,(values('anon'),('authenticated'),('egvox_worker')) r(x) where has_any_column_privilege(r.x,t.n,'SELECT,INSERT,UPDATE')
  or has_table_privilege(r.x,t.n,'DELETE')),0,'Browser and worker roles hold no privilege');
select is((select count(*)::int from t where has_any_column_privilege('egvox_api',n,'INSERT,UPDATE') or has_table_privilege('egvox_api',n,'DELETE')),0,'The API role cannot write directly');
select is((select count(*)::int from pg_proc p join pg_namespace s on s.oid=p.pronamespace where s.nspname='public' and p.proname in
  ('create_capture_recording','append_capture_events','capture_recording_guard','capture_session_guard')
  and (has_function_privilege('anon',p.oid,'EXECUTE') or has_function_privilege('authenticated',p.oid,'EXECUTE'))),0,'Browser roles execute none of the functions');
select is((select count(*)::int from information_schema.columns where table_name in ('capture_recordings','capture_recording_events')
  and column_name ~ 'lat|lon|gps|location|city'),0,'There is no location column');

create function pg_temp.u(p text) returns uuid language sql as $$ select ('c4000000-0000-0000-0000-'||lpad(p,12,'0'))::uuid $$;
-- The parent rows are not created, so the foreign keys are dropped inside this transaction.
do $$ declare c record; begin for c in select conrelid::regclass t,conname from pg_constraint where contype='f' and conrelid='public.capture_recordings'::regclass loop
  execute format('alter table %s drop constraint %I',c.t,c.conname); end loop; end $$;
insert into auth.users(id,email) values(pg_temp.u('a'),'a@c4.test');
set local session_replication_role=replica;
insert into public.capture_sessions(id,work_order_id,binding_version,contributor_user_id,title,status,started_at,capture_task_id,reservation_id,device_id,profile_version_id)
  values(pg_temp.u('1'),pg_temp.u('e1'),1,pg_temp.u('a'),'Synthetic session','in_progress',now(),pg_temp.u('e2'),pg_temp.u('e3'),pg_temp.u('e4'),pg_temp.u('e5'));
create function pg_temp.rec(p_id text,p_client text,p_state text default 'CREATED') returns void language sql as $$
 insert into public.capture_recordings(id,client_recording_id,device_id,contributor_user_id,task_id,reservation_id,capture_session_id,profile_version_id,
  spec_version_id,started_at,timezone_offset_minutes,duration_ms,width,height,fps_milli,video_codec,has_audio,orientation,sidecar_sha256,sidecar_size_bytes,request_hash,state)
  values(pg_temp.u(p_id),pg_temp.u(p_client),pg_temp.u('e4'),pg_temp.u('a'),pg_temp.u('e2'),pg_temp.u('e3'),pg_temp.u('1'),pg_temp.u('e5'),pg_temp.u('e6'),
  now(),0,1,1,1,1,'hevc',false,'landscape',repeat('a',64),1,repeat('b',64),p_state) $$;
select pg_temp.rec('2','c2');
insert into public.capture_recording_events(recording_id,seq,event_type,offset_ms,device_at,data) values(pg_temp.u('2'),1,'recording_started',0,now(),'{}');
set local session_replication_role=origin;

select throws_ok($$set local session_replication_role=replica; select pg_temp.rec('3','c3')$$,'23505',null,'A slot holds one recording');
select lives_ok($$set local session_replication_role=replica; select pg_temp.rec('4','c4','PROCESSING_FAILED')$$,'A failed recording leaves the slot free');
select throws_ok($$set local session_replication_role=replica; select pg_temp.rec('5','c4','REJECTED')$$,'23505',null,'A phone uses a recording id once');
set local session_replication_role=origin;
select throws_ok($$update public.capture_recordings set state='ACCEPTED' where id=pg_temp.u('2')$$,'55000',null,'A recording cannot be accepted here');
select throws_ok($$update public.capture_recordings set duration_ms=2 where id=pg_temp.u('2')$$,'55000',null,'Its device values cannot be rewritten');
select throws_ok($$delete from public.capture_recordings where id=pg_temp.u('2')$$,'55000',null,'It cannot be deleted');
select lives_ok($$update public.capture_recordings set last_event_seq=5,last_event_offset_ms=10 where id=pg_temp.u('2')$$,'The event counter grows');
select throws_ok($$update public.capture_recordings set last_event_seq=4 where id=pg_temp.u('2')$$,'55000',null,'and never shrinks');
select throws_ok($$update public.capture_recording_events set data='{"a":1}' where recording_id=pg_temp.u('2')$$,'55000',null,'Events cannot be rewritten');
select throws_ok($$delete from public.capture_recording_events where recording_id=pg_temp.u('2')$$,'55000',null,'or deleted');
select throws_ok($$update public.capture_sessions set device_id=pg_temp.u('ff') where id=pg_temp.u('1')$$,'55000',null,'The Capture link of a session is fixed');
select throws_ok($$insert into public.capture_sessions(work_order_id,binding_version,contributor_user_id,title,reservation_id)
  values(pg_temp.u('e1'),1,pg_temp.u('a'),'Half a link',pg_temp.u('e3'))$$,'23514',null,'A session carries the whole link or none');
select ok(exists(select 1 from pg_policies where policyname='capture_sessions_no_direct_link' and permissive='RESTRICTIVE' and cmd='INSERT'),
  'The API role cannot link a session to a slot directly');
select * from finish();
rollback;
