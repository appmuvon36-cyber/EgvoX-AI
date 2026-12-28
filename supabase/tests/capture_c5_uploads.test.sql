-- Capture C5: only the functions move a recording forward, and only the worker marks its files as verified
-- (SEC-DB-1, SEC-DB-2, SEC-DB-3, SEC-ST-2, FR-C-33, FR-C-35). Synthetic rows, rolled back.
begin;
create extension if not exists pgtap;
select plan(24);

create temp table f(n text, api boolean, worker boolean);
insert into f values('capture_recording_guard',false,false),('capture_upload_allowed',false,false),('capture_file_received',false,false),
 ('open_capture_upload',true,false),('complete_capture_upload',true,false),('discard_capture_recording',true,false),('list_capture_jobs',true,false),('requeue_capture_job',true,false),('count_capture_jobs',true,false),
 ('capture_upload_context',false,true),('record_capture_upload_result',false,true),('expire_capture_sidecar',false,true);
create temp view p as select x.oid,x.proname,x.prosecdef,x.proconfig,f.* from pg_proc x join pg_namespace s on s.oid=x.pronamespace and s.nspname='public' join f on f.n=x.proname;
select is((select count(*)::int from p),12,'Every function exists once');
select is((select count(*)::int from p where has_function_privilege('anon',oid,'EXECUTE') or has_function_privilege('authenticated',oid,'EXECUTE')),0,'Browser roles execute none of them');
select is((select string_agg(n,',') from p where has_function_privilege('egvox_api',oid,'EXECUTE')<>api),null,'The API role executes only its own');
select is((select string_agg(n,',') from p where has_function_privilege('egvox_worker',oid,'EXECUTE')<>worker),null,'The worker executes only its own');
select is((select count(*)::int from p where not exists(select 1 from unnest(proconfig) c where c like 'search_path=%')),0,'Each has a fixed search path');
select is((select array_agg(role_id order by role_id) from public.role_permissions where permission_id='capture.processing.manage'),array['data_operations','super_admin'],'Two staff roles manage processing');
select is((select count(*)::int from pg_policies where permissive='RESTRICTIVE' and policyname in
  ('media_sessions_no_capture_insert','media_sessions_no_capture_update','media_versions_no_capture_insert','capture_session_media_no_direct_link')),4,'The API role cannot touch Capture files directly');
select is((select public from storage.buckets where id='media-raw-private'),false,'The bucket stays private');
select ok((select 'application/x-ndjson'=any(allowed_mime_types) from storage.buckets where id='media-raw-private'),'and accepts a sidecar');

create function pg_temp.u(p text) returns uuid language sql as $$ select ('c5000000-0000-0000-0000-'||lpad(p,12,'0'))::uuid $$;
-- The parent rows are not created, so the foreign keys are dropped inside this transaction.
do $$ declare c record; begin for c in select conrelid::regclass t,conname from pg_constraint where contype='f' and conrelid in
  ('public.capture_recordings'::regclass,'public.media_upload_sessions'::regclass) loop
  execute format('alter table %s drop constraint %I',c.t,c.conname); end loop; end $$;
create function pg_temp.rec(p_id text,p_state text) returns void language sql as $$
 insert into public.capture_recordings(id,client_recording_id,device_id,contributor_user_id,task_id,reservation_id,capture_session_id,profile_version_id,
  spec_version_id,started_at,timezone_offset_minutes,duration_ms,width,height,fps_milli,video_codec,has_audio,orientation,sidecar_sha256,sidecar_size_bytes,request_hash,state)
  values(pg_temp.u(p_id),pg_temp.u('c'||p_id),pg_temp.u('e4'),pg_temp.u('a'),pg_temp.u('e2'),pg_temp.u('d'||p_id),pg_temp.u('1'),pg_temp.u('e5'),pg_temp.u('e6'),
  now(),0,1,1,1,1,'hevc',false,'landscape',repeat('a',64),1,repeat('b',64),p_state) $$;
create function pg_temp.ses(p_id text,p_rec text,p_kind text,p_status text) returns void language sql as $$
 insert into public.media_upload_sessions(id,work_order_id,uploader_user_id,original_filename,declared_mime,declared_size_bytes,declared_sha256,object_key,
  idempotency_key_hash,expires_at,status,capture_session_id,capture_recording_id,capture_kind)
  values(pg_temp.u(p_id),pg_temp.u('e1'),pg_temp.u('a'),'f',case p_kind when 'video' then 'video/mp4' else 'application/x-ndjson' end,1,repeat('a',64),
  'wo/'||pg_temp.u('e1')||'/'||pg_temp.u('a')||'/'||pg_temp.u(p_id)||case p_kind when 'video' then '.mp4' else '.jsonl' end,
  repeat(right(p_id,1),64),now()+interval '1 day',p_status,pg_temp.u('1'),pg_temp.u(p_rec),p_kind) $$;
set local session_replication_role=replica;
select pg_temp.rec('2','UPLOADED'); select pg_temp.rec('3','CREATED'); select pg_temp.rec('4','UPLOADED');
select pg_temp.ses('b1','2','video','registered'); select pg_temp.ses('b2','2','sidecar','registered');
select pg_temp.ses('b3','4','sidecar','registered'); select pg_temp.ses('b4','3','video','created');
set local session_replication_role=origin;

select throws_ok($$select pg_temp.ses('b5','3','video','created')$$,'23505',null,'One open session per file');
select throws_ok($$insert into public.media_upload_sessions(work_order_id,uploader_user_id,original_filename,declared_mime,declared_size_bytes,declared_sha256,object_key,
  idempotency_key_hash,expires_at) values(pg_temp.u('e1'),pg_temp.u('a'),'f','application/x-ndjson',1,repeat('a',64),
  'wo/'||pg_temp.u('e1')||'/'||pg_temp.u('a')||'/'||pg_temp.u('b9')||'.jsonl',repeat('9',64),now()+interval '1 day')$$,'23514',null,'The Marketplace cannot upload a sidecar');
select throws_ok($$update public.capture_recordings set state='SERVER_REGISTERED' where id=pg_temp.u('2')$$,'23514',null,'A recording needs both verified files');
select throws_ok($$update public.capture_recordings set state='UPLOADED' where id=pg_temp.u('3')$$,'55000',null,'It cannot skip a step');
select throws_ok($$select public.record_capture_upload_result(pg_temp.u('b1'),'verified','x',30)$$,'22023',null,'A verified file has no reason');
select throws_ok($$select public.record_capture_upload_result(pg_temp.u('b1'),'accepted',null,30)$$,'22023',null,'The worker cannot accept');

-- The production role of the worker.
set local role egvox_worker;
do $$ begin
 perform public.record_capture_upload_result('c5000000-0000-0000-0000-0000000000b2','verified',null,30);
 perform public.record_capture_upload_result('c5000000-0000-0000-0000-0000000000b3','rejected','sidecar_invalid',30);
 perform public.record_capture_upload_result('c5000000-0000-0000-0000-0000000000b3','verified',null,30);
end $$;
reset role;
select is((select state||(sidecar_verified_at is not null)||(video_verified_at is null) from public.capture_recordings where id=pg_temp.u('2')),'UPLOADEDtruetrue','One verified file is not enough');
select is((select state||reason_codes[1] from public.capture_recordings where id=pg_temp.u('4')),'REJECTEDsidecar_invalid','A refused sidecar ends the recording, and a later result changes nothing');
select throws_ok($$update public.capture_recordings set state='UPLOADING' where id=pg_temp.u('4')$$,'55000',null,'An ended recording stays ended');
select throws_ok($$update public.capture_recordings set sidecar_verified_at=now()+interval '1 day' where id=pg_temp.u('2')$$,'55000',null,'A verification is not rewritten');
select throws_ok($$update public.capture_recordings set state='ACCEPTED' where id=pg_temp.u('2')$$,'55000',null,'A recording cannot be accepted here');

-- Run as the API role; the error takes the role back.
create function pg_temp.as_api(q text) returns void language plpgsql as $$ begin perform set_config('role','egvox_api',true); execute q; end $$;
select throws_ok($$select pg_temp.as_api($q$select public.record_capture_upload_result('c5000000-0000-0000-0000-0000000000b1','verified',null,30)$q$)$$,'42501',null,'The API cannot verify a file');
select throws_ok($$select pg_temp.as_api($q$select * from public.list_capture_jobs(null,null,null,10)$q$)$$,'42501',null,'The monitor needs a staff session');
select throws_ok($$select pg_temp.as_api($q$select public.requeue_capture_job(gen_random_uuid(),'A long reason')$q$)$$,'42501',null,'and so does a requeue');
select throws_ok($$select pg_temp.as_api($q$select * from public.open_capture_upload(gen_random_uuid(),gen_random_uuid(),'k','video','video/mp4',1,repeat('a',64))$q$)$$,'42501',null,'An upload needs a contributor');
select * from finish();
rollback;
