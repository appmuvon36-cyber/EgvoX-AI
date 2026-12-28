-- Capture C10: the QA item drives the recording, the helpers stay on the server and dispute_decision is not a reviewer's choice. Rolled back.
begin;
create extension if not exists pgtap;
select plan(8);

create temp table f(n text, api boolean);
insert into f values('qa_reworks_used',true),('capture_revision_requested',true),('create_capture_recording',true),('qa_decision_before',false),
 ('capture_qa_item_sync',false),('capture_qa_item_unique',false),('capture_recording_guard',false),('capture_reservation_guard',false);
create temp view p as select x.oid,x.proconfig,f.* from pg_proc x join pg_namespace s on s.oid=x.pronamespace and s.nspname='public' join f on f.n=x.proname;
select is((select count(*)::int from p where exists(select 1 from unnest(proconfig) c where c like 'search_path=%')),8,'Every function exists once with a fixed search path');
select is((select string_agg(n||':'||r,',') from p cross join unnest(array['anon','authenticated','egvox_api','egvox_worker','egvox_analysis']) r
  where has_function_privilege(r,oid,'EXECUTE')<>(r='egvox_api' and api)),null,'Only the API runs the commands, and nobody the triggers');
select is((select string_agg(tgname,',' order by tgname) from pg_trigger where tgrelid='public.qa_review_items'::regclass and tgname like '%capture%' and tgenabled='O'),
  'qa_review_items_capture_sync,qa_review_items_capture_unique','Both triggers are on');
select is((select status from public.qa_reason_codes where code='dispute_decision'),'inactive','The dispute outcome has a label and is not active');

create function pg_temp.u(p text) returns uuid language sql as $$ select ('ca000000-0000-0000-0000-'||lpad(p,12,'0'))::uuid $$;
create function pg_temp.rec(p text,s text,t interval) returns void language sql as $$
 insert into public.capture_recordings(id,client_recording_id,device_id,contributor_user_id,task_id,reservation_id,capture_session_id,profile_version_id,spec_version_id,
  started_at,timezone_offset_minutes,duration_ms,width,height,fps_milli,video_codec,has_audio,orientation,sidecar_sha256,sidecar_size_bytes,request_hash,state,created_at,
  media_file_id,video_verified_at,sidecar_verified_at)
 values(pg_temp.u(p),pg_temp.u(p),pg_temp.u('1'),pg_temp.u('2'),pg_temp.u('3'),pg_temp.u('4'),pg_temp.u('5'),pg_temp.u('6'),pg_temp.u('7'),now(),0,1000,1920,1080,30000,
  'hevc',false,'landscape',repeat('a',64),10,repeat('b',64),s,now()+t,pg_temp.u(p),now(),now()) $$;
set local session_replication_role=replica;
insert into public.capture_task_reservations(id,task_id,work_order_id,contributor_user_id,device_id,state,expires_at)
 values(pg_temp.u('4'),pg_temp.u('3'),pg_temp.u('8'),pg_temp.u('2'),pg_temp.u('1'),'SUBMITTED',now()+interval '1 hour');
select pg_temp.rec('11','REVISION_REQUIRED','0');
set local session_replication_role=origin;
select ok(public.capture_revision_requested(pg_temp.u('4')),'A revision opens the slot for one more recording');
set local session_replication_role=replica;
select pg_temp.rec('12','SERVER_REGISTERED','1 minute');
set local session_replication_role=origin;
select ok(not public.capture_revision_requested(pg_temp.u('4')),'A replacement closes it again');
select throws_ok($$update public.capture_recordings set state='ACCEPTED' where id=pg_temp.u('12')$$,'55000',null,'A recording cannot skip the review');
select throws_ok($$update public.capture_recordings set state='REVISION_REQUIRED' where id=pg_temp.u('12')$$,'55000',null,'Nor ask for a revision by itself');
select * from finish();
rollback;
