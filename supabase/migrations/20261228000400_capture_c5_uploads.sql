-- EgvoX Capture C5: resumable uploads of a recording's video and sidecar, server verification and the processing monitor
-- (FR-C-30, 31, 33, 35, 96, 98). It extends the Phase 09 upload sessions, media registry and job queue; there is no second registry.
-- A recording becomes SERVER_REGISTERED only when the worker has verified both files. The API and the worker write only through functions.
begin;

-- Permission and system reason codes ---------------------------------------------------------------------------------------
insert into public.permissions(id,description) values
 ('capture.processing.manage','Watch the media processing queue and requeue failed jobs')
on conflict(id) do update set description=excluded.description;
insert into public.role_permissions(role_id,permission_id)
select r.id,'capture.processing.manage' from public.roles r where r.id in ('data_operations','super_admin')
on conflict do nothing;

-- Inactive: the server sets these codes, so reviewers cannot choose them for a QA decision.
insert into public.qa_reason_codes(code,layer,label_en,label_id,decisions,status,sort_order) values
 ('malware_detected','technical','The file failed the malware scan','File gagal pemindaian malware','{rejected}','inactive',900),
 ('embedded_metadata','privacy','The file carries metadata that is not allowed, such as a location','File memuat metadata yang tidak diizinkan, misalnya lokasi','{rejected}','inactive',910),
 ('sidecar_invalid','metadata','The sensor file of the recording is not valid','File sensor rekaman tidak valid','{rejected}','inactive',920),
 ('checksum_mismatch','technical','The received file differs from the file on the phone','File yang diterima berbeda dari file di ponsel','{rejected}','inactive',930),
 ('duplicate_content','content','The same video was already submitted','Video yang sama sudah pernah dikirim','{rejected}','inactive',940),
 ('files_deleted','technical','The files were deleted before the upload was completed','File dihapus sebelum pengiriman selesai','{rejected}','inactive',950)
on conflict(code) do nothing;

-- Upload sessions ----------------------------------------------------------------------------------------------------------
update storage.buckets set allowed_mime_types=array_append(allowed_mime_types,'application/x-ndjson')
 where id='media-raw-private' and not ('application/x-ndjson'=any(allowed_mime_types));

alter table public.media_upload_sessions add column if not exists capture_recording_id uuid references public.capture_recordings(id) on delete restrict;
alter table public.media_upload_sessions add column if not exists capture_kind text;
alter table public.media_upload_sessions drop constraint if exists media_upload_sessions_capture_check;
alter table public.media_upload_sessions add constraint media_upload_sessions_capture_check
 check ((capture_recording_id is null)=(capture_kind is null) and (capture_kind is null or capture_kind in ('video','sidecar')));
alter table public.media_upload_sessions drop constraint if exists media_upload_sessions_declared_mime_check;
alter table public.media_upload_sessions add constraint media_upload_sessions_declared_mime_check check (
 case when capture_kind='sidecar' then declared_mime='application/x-ndjson'
  else declared_mime in ('video/mp4','video/quicktime','video/x-matroska','video/webm') end);
alter table public.media_upload_sessions drop constraint if exists media_upload_sessions_object_key_check;
alter table public.media_upload_sessions add constraint media_upload_sessions_object_key_check check (
 case when capture_kind='sidecar' then object_key ~ '^wo/[0-9a-f-]{36}/[0-9a-f-]{36}/[0-9a-f-]{36}\.jsonl$'
  else object_key ~ '^wo/[0-9a-f-]{36}/[0-9a-f-]{36}/[0-9a-f-]{36}\.(mp4|mov|mkv|webm)$' end);
create index if not exists media_upload_sessions_capture_idx on public.media_upload_sessions(capture_recording_id,capture_kind,created_at desc)
 where capture_recording_id is not null;
-- One file of each kind is on its way at a time.
create unique index if not exists media_upload_sessions_capture_open_idx on public.media_upload_sessions(capture_recording_id,capture_kind)
 where capture_recording_id is not null and status in ('created','uploading','uploaded');

alter table public.media_processing_jobs drop constraint if exists media_processing_jobs_job_type_check;
alter table public.media_processing_jobs add constraint media_processing_jobs_job_type_check check (job_type in ('validate','purge','capture_sidecar'));
create index if not exists media_processing_jobs_created_idx on public.media_processing_jobs(created_at desc,id desc);
alter table public.media_validation_results drop constraint if exists media_validation_results_check_name_check;
alter table public.media_validation_results add constraint media_validation_results_check_name_check
 check (check_name in ('object_present','size','checksum','signature','probe','duration','codec','malware_scan','metadata'));

-- Recordings ---------------------------------------------------------------------------------------------------------------
alter table public.capture_recordings add column if not exists video_verified_at timestamptz;
alter table public.capture_recordings add column if not exists sidecar_verified_at timestamptz;
alter table public.capture_recordings drop constraint if exists capture_recordings_verified_check;
alter table public.capture_recordings add constraint capture_recordings_verified_check check (
 state not in ('SERVER_REGISTERED','SERVER_PROCESSING','QA_PENDING','ACCEPTED','REVISION_REQUIRED','REVIEW_REQUIRED')
 or (media_file_id is not null and video_verified_at is not null and sidecar_verified_at is not null));

create or replace function public.capture_recording_guard() returns trigger language plpgsql set search_path=pg_catalog,public as $$
declare v_open text[] := array['last_event_seq','last_event_offset_ms','updated_at','state','reason_codes','media_file_id','video_verified_at','sidecar_verified_at'];
begin
 if (to_jsonb(new)-v_open) is distinct from (to_jsonb(old)-v_open)
   or (old.media_file_id is not null and new.media_file_id is distinct from old.media_file_id)
   or (old.video_verified_at is not null and new.video_verified_at is distinct from old.video_verified_at)
   or (old.sidecar_verified_at is not null and new.sidecar_verified_at is distinct from old.sidecar_verified_at) then
   raise exception 'a capture recording cannot be rewritten' using errcode='55000';
 end if;
 if new.last_event_seq<old.last_event_seq or new.last_event_offset_ms<old.last_event_offset_ms then
   raise exception 'the capture event log only grows' using errcode='55000';
 end if;
 -- Later phases add their own transitions together with the code that decides them.
 if new.state<>old.state and not (case old.state
     when 'CREATED' then new.state in ('UPLOADING','DISCARDED_BY_USER')
     when 'UPLOADING' then new.state in ('UPLOADED','CHECKSUM_MISMATCH','REJECTED','POLICY_BLOCKED','DISCARDED_BY_USER')
     when 'UPLOADED' then new.state in ('SERVER_REGISTERED','CHECKSUM_MISMATCH','REJECTED','POLICY_BLOCKED')
     when 'CHECKSUM_MISMATCH' then new.state in ('UPLOADING','REJECTED','POLICY_BLOCKED','PROCESSING_FAILED','DISCARDED_BY_USER')
     else false end) then
   raise exception 'invalid capture recording transition % -> %',old.state,new.state using errcode='55000';
 end if;
 new.updated_at := now();
 return new;
end $$;

-- Helpers ------------------------------------------------------------------------------------------------------------------
-- Uploading needs a live reservation and a funded Work Order, checked again for every new token (SEC-ST-2).
create or replace function public.capture_upload_allowed(p_recording_id uuid) returns boolean
language sql stable security definer set search_path=pg_catalog,public as $$
 select exists(select 1 from public.capture_recordings r join public.capture_task_reservations x on x.id=r.reservation_id
   join public.work_orders w on w.id=x.work_order_id
  where r.id=p_recording_id and x.state='ACTIVE' and w.status in ('funding_confirmed','active') and w.freelancer_user_id=r.contributor_user_id)
$$;
-- A file of this kind arrived and was not refused.
create or replace function public.capture_file_received(p_recording_id uuid,p_kind text) returns boolean
language sql stable security definer set search_path=pg_catalog,public as $$
 select exists(select 1 from public.media_upload_sessions s left join public.media_file_versions v on v.upload_session_id=s.id
  where s.capture_recording_id=p_recording_id and s.capture_kind=p_kind and s.status='registered' and v.status is distinct from 'rejected')
$$;

-- Commands of the app ------------------------------------------------------------------------------------------------------
-- Outcome: ok, not_found, key_conflict, session_ended, already_registered, not_allowed or sidecar_mismatch. FastAPI adds the storage token.
create or replace function public.open_capture_upload(
 p_recording_id uuid,p_device_id uuid,p_key_hash text,p_kind text,p_mime text,p_size bigint,p_sha256 text,
 out outcome text,out session_id uuid,out object_key text,out status text,out expires_at timestamptz
) language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_uid uuid := auth.uid(); r public.capture_recordings; s public.media_upload_sessions; v_wo uuid; v_ext text; v_id uuid := gen_random_uuid();
begin
 if not public.has_permission('freelancer.capture.manage',null) or public.check_capture_device(p_device_id)<>'ok' then
   raise exception 'Insufficient permission' using errcode='42501';
 end if;
 select * into r from public.capture_recordings x where x.id=p_recording_id and x.contributor_user_id=v_uid and x.device_id=p_device_id for update;
 if r.id is null then outcome := 'not_found'; return; end if;
 select * into s from public.media_upload_sessions x where x.idempotency_key_hash=p_key_hash;
 if s.id is not null and (s.capture_recording_id is distinct from r.id or s.capture_kind<>p_kind or s.declared_mime<>p_mime
     or s.declared_size_bytes<>p_size or s.declared_sha256<>p_sha256) then outcome := 'key_conflict'; return; end if;
 if r.state not in ('CREATED','UPLOADING','CHECKSUM_MISMATCH') or public.capture_file_received(r.id,p_kind) then
   outcome := 'already_registered'; return;
 end if;
 if not public.capture_upload_allowed(r.id) then outcome := 'not_allowed'; return; end if;
 if s.id is null then
   if p_kind='sidecar' and (p_sha256<>r.sidecar_sha256 or p_size<>r.sidecar_size_bytes) then outcome := 'sidecar_mismatch'; return; end if;
   update public.media_upload_sessions x set status='canceled',failure_reason='replaced by a new upload session',updated_at=now()
    where x.capture_recording_id=r.id and x.capture_kind=p_kind and x.status in ('created','uploading','uploaded');
   select x.work_order_id into v_wo from public.capture_task_reservations x where x.id=r.reservation_id;
   v_ext := case p_mime when 'video/mp4' then 'mp4' when 'video/quicktime' then 'mov' when 'application/x-ndjson' then 'jsonl' end;
   insert into public.media_upload_sessions(id,work_order_id,uploader_user_id,original_filename,declared_mime,declared_size_bytes,declared_sha256,
     object_key,idempotency_key_hash,expires_at,capture_session_id,capture_recording_id,capture_kind)
     values(v_id,v_wo,v_uid,'capture-'||r.client_recording_id||'.'||v_ext,p_mime,p_size,p_sha256,
     'wo/'||v_wo||'/'||v_uid||'/'||v_id||'.'||v_ext,p_key_hash,now()+interval '24 hours',r.capture_session_id,r.id,p_kind) returning * into s;
   insert into public.media_access_events(upload_session_id,actor_user_id,action,details)
     values(s.id,v_uid,'upload_authorized',jsonb_build_object('size_bytes',p_size,'mime',p_mime,'recording_id',r.id));
   if r.state<>'UPLOADING' then update public.capture_recordings x set state='UPLOADING',reason_codes='{}' where x.id=r.id; end if;
 elsif s.status not in ('created','uploading') or s.expires_at<=now() then
   outcome := 'session_ended'; return;
 end if;
 outcome := 'ok'; session_id := s.id; object_key := s.object_key; status := s.status; expires_at := s.expires_at;
end $$;

-- Outcome: ok, not_found, key_conflict, not_allowed, session_expired, upload_incomplete or checksum_mismatch. p_stored_size is what
-- storage reports, null when there is no object. A finished session answers ok again and creates nothing.
create or replace function public.complete_capture_upload(
 p_recording_id uuid,p_device_id uuid,p_key_hash text,p_request_hash text,p_session_id uuid,p_sha256 text,p_size bigint,p_stored_size bigint
) returns text language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_uid uuid := auth.uid(); v_key public.command_idempotency; r public.capture_recordings; s public.media_upload_sessions;
 v_file uuid; v_version integer; v_version_id uuid;
begin
 if not public.has_permission('freelancer.capture.manage',null) or public.check_capture_device(p_device_id)<>'ok' then
   raise exception 'Insufficient permission' using errcode='42501';
 end if;
 select * into r from public.capture_recordings x where x.id=p_recording_id and x.contributor_user_id=v_uid and x.device_id=p_device_id for update;
 if r.id is null then return 'not_found'; end if;
 select * into v_key from public.command_idempotency c where c.actor_user_id=v_uid and c.command='capture.upload.complete' and c.key_hash=p_key_hash;
 if v_key.id is not null then return case when v_key.request_hash=p_request_hash and v_key.resource_id=r.id then 'ok' else 'key_conflict' end; end if;
 select * into s from public.media_upload_sessions x where x.id=p_session_id and x.capture_recording_id=r.id for update;
 if s.id is null then return 'not_found'; end if;
 if s.declared_sha256<>p_sha256 or s.declared_size_bytes<>p_size then return 'checksum_mismatch'; end if;
 if s.status<>'registered' then
   if s.status not in ('created','uploading','uploaded') then return 'session_expired'; end if;
   if not public.capture_upload_allowed(r.id) then return 'not_allowed'; end if;
   if p_stored_size is null then return case when s.expires_at<=now() then 'session_expired' else 'upload_incomplete' end; end if;
   if p_stored_size<>s.declared_size_bytes then return 'checksum_mismatch'; end if;
   if s.capture_kind='video' then
     v_file := r.media_file_id;
     if v_file is null then
       insert into public.media_files(work_order_id,organization_id,freelancer_user_id,title)
         select w.id,w.organization_id,v_uid,left(t.title,200) from public.work_orders w,public.capture_tasks t where w.id=s.work_order_id and t.id=r.task_id
         returning id into v_file;
       insert into public.capture_session_media(session_id,media_file_id,linked_by) values(r.capture_session_id,v_file,v_uid);
     end if;
     select coalesce(max(v.version),0)+1 into v_version from public.media_file_versions v where v.media_file_id=v_file;
     insert into public.media_file_versions(media_file_id,version,upload_session_id,bucket,object_key,original_filename,size_bytes,declared_sha256,
       uploaded_by,status,status_reason) values(v_file,v_version,s.id,s.bucket,s.object_key,s.original_filename,s.declared_size_bytes,s.declared_sha256,
       v_uid,'quarantined','awaiting technical validation') returning id into v_version_id;
     update public.media_files set current_version=v_version,updated_at=now() where id=v_file;
     insert into public.media_processing_jobs(job_type,version_id,idempotency_key) values('validate',v_version_id,'validate:'||v_version_id||':1');
   else
     insert into public.media_processing_jobs(job_type,upload_session_id,idempotency_key) values('capture_sidecar',s.id,'capture-sidecar:'||s.id);
   end if;
   update public.media_upload_sessions set status='registered',media_file_id=v_file,completed_at=now(),updated_at=now() where id=s.id;
   update public.capture_recordings x set media_file_id=coalesce(x.media_file_id,v_file),
     state=case when x.state='UPLOADING' and public.capture_file_received(x.id,'video') and public.capture_file_received(x.id,'sidecar')
       then 'UPLOADED' else x.state end where x.id=r.id;
   insert into public.media_access_events(version_id,upload_session_id,actor_user_id,action,details)
     values(v_version_id,s.id,v_uid,'upload_completed',jsonb_build_object('recording_id',r.id,'kind',s.capture_kind));
 end if;
 insert into public.command_idempotency(actor_user_id,command,resource_id,key_hash,request_hash,response)
   values(v_uid,'capture.upload.complete',r.id,p_key_hash,p_request_hash,jsonb_build_object('upload_session_id',s.id));
 return 'ok';
end $$;

-- Give up a recording whose files never fully arrived, for example a damaged file on the phone. Outcome: ok (also when repeated),
-- not_found or not_discardable. It works after the task has ended, needs no reservation and frees the slot.
create or replace function public.discard_capture_recording(p_recording_id uuid,p_device_id uuid,p_reason text,p_retention_days integer) returns text
language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_uid uuid := auth.uid(); r public.capture_recordings;
begin
 if not public.has_permission('freelancer.capture.manage',null) or public.check_capture_device(p_device_id)<>'ok' then
   raise exception 'Insufficient permission' using errcode='42501';
 end if;
 if p_reason is null or p_reason not in ('local_file_damaged','not_wanted') then raise exception 'unknown reason' using errcode='22023'; end if;
 -- The versions first, in the same order as the worker.
 perform 1 from public.media_file_versions v join public.capture_recordings x on x.media_file_id=v.media_file_id
  where x.id=p_recording_id and x.contributor_user_id=v_uid order by v.version for no key update of v;
 select * into r from public.capture_recordings x where x.id=p_recording_id and x.contributor_user_id=v_uid and x.device_id=p_device_id for update;
 if r.id is null then return 'not_found'; end if;
 if r.state='DISCARDED_BY_USER' then return 'ok'; end if;
 if r.state not in ('CREATED','UPLOADING','CHECKSUM_MISMATCH') then return 'not_discardable'; end if;
 update public.capture_recordings set state='DISCARDED_BY_USER' where id=r.id;
 -- A sidecar that arrived has no version of its own, so its session ends and the queue deletes the object.
 update public.media_upload_sessions set status=case status when 'registered' then 'failed' else 'canceled' end,failure_reason='discarded',updated_at=now()
  where capture_recording_id=r.id and (status in ('created','uploading','uploaded') or (status='registered' and capture_kind='sidecar'));
 update public.media_file_versions set status='rejected',status_reason='discarded',
   retention_until=now()+(public.retention_days_for('rejected_media',p_retention_days)*interval '1 day')
  where media_file_id=r.media_file_id and status in ('quarantined','technical_validation','human_review');
 perform public.capture_audit('capture.recording_discarded','capture_recording',r.id,jsonb_build_object('reason',p_reason,'from_state',r.state));
 return 'ok';
end $$;

-- Worker -------------------------------------------------------------------------------------------------------------------
-- What the worker needs to check one file. Null for an upload that is not from Capture.
create or replace function public.capture_upload_context(p_session_id uuid) returns jsonb
language sql stable security definer set search_path=pg_catalog,public as $$
 select jsonb_build_object('recording_id',r.id,'kind',s.capture_kind,'client_recording_id',r.client_recording_id,'has_audio',r.has_audio,
   'object_key',s.object_key,'sha256',s.declared_sha256,'size_bytes',s.declared_size_bytes,'status',s.status)
  from public.media_upload_sessions s join public.capture_recordings r on r.id=s.capture_recording_id where s.id=p_session_id
$$;

-- p_outcome: verified, checksum_mismatch, rejected or blocked. A result for a recording that is already settled changes nothing.
create or replace function public.record_capture_upload_result(p_session_id uuid,p_outcome text,p_reason text,p_retention_days integer) returns void
language plpgsql security definer set search_path=pg_catalog,public as $$
declare r public.capture_recordings; s public.media_upload_sessions; v_duplicate boolean := false;
begin
 if p_outcome not in ('verified','checksum_mismatch','rejected','blocked') or (p_outcome='verified')<>(p_reason is null) then
   raise exception 'invalid capture upload result' using errcode='22023';
 end if;
 select x.* into r from public.capture_recordings x where x.id=(select u.capture_recording_id from public.media_upload_sessions u where u.id=p_session_id) for update;
 select * into s from public.media_upload_sessions u where u.id=p_session_id for update;
 if r.id is null or s.status<>'registered' or r.state not in ('UPLOADING','UPLOADED','CHECKSUM_MISMATCH') then return; end if;
 if p_outcome='verified' then
   if s.capture_kind='video' then
     perform pg_advisory_xact_lock(hashtextextended('capture_content:'||s.declared_sha256,0));
     v_duplicate := exists(select 1 from public.media_file_versions v where v.sha256=s.declared_sha256 and v.media_file_id<>r.media_file_id and v.status<>'rejected');
   end if;
   update public.capture_recordings x set
     video_verified_at=case when s.capture_kind='video' then coalesce(x.video_verified_at,now()) else x.video_verified_at end,
     sidecar_verified_at=case when s.capture_kind='sidecar' then coalesce(x.sidecar_verified_at,now()) else x.sidecar_verified_at end,
     reason_codes=case when v_duplicate then array_append(x.reason_codes,'duplicate_content') else x.reason_codes end
    where x.id=r.id returning * into r;
   if r.state='UPLOADED' and r.video_verified_at is not null and r.sidecar_verified_at is not null then
     update public.capture_recordings set state='SERVER_REGISTERED' where id=r.id;
     update public.capture_task_reservations set state='SUBMITTED' where id=r.reservation_id and state='ACTIVE';
   end if;
   return;
 end if;
 update public.capture_recordings set reason_codes=array[p_reason],
   state=case p_outcome when 'checksum_mismatch' then 'CHECKSUM_MISMATCH' when 'rejected' then 'REJECTED' else 'POLICY_BLOCKED' end where id=r.id;
 if s.capture_kind='sidecar' then
   update public.media_upload_sessions set status='failed',failure_reason=p_reason,updated_at=now() where id=s.id;
 end if;
 if p_outcome<>'checksum_mismatch' then
   -- The recording has ended: stop open uploads, and keep a video whose sidecar was refused out of review.
   update public.media_upload_sessions set status='canceled',failure_reason=p_reason,updated_at=now()
    where capture_recording_id=r.id and status in ('created','uploading','uploaded');
   update public.media_file_versions set status='rejected',status_reason=p_reason,
     retention_until=now()+(public.retention_days_for('rejected_media',p_retention_days)*interval '1 day')
    where media_file_id=r.media_file_id and status in ('quarantined','technical_validation','human_review');
 end if;
end $$;

-- Called after the worker deleted a video version. The sidecar never outlives the video; the queue then removes the object.
create or replace function public.expire_capture_sidecar(p_version_id uuid) returns void
language plpgsql security definer set search_path=pg_catalog,public as $$
declare r public.capture_recordings;
begin
 select x.* into r from public.capture_recordings x join public.media_file_versions v on v.media_file_id=x.media_file_id
   join public.media_files f on f.id=v.media_file_id and f.current_version=v.version
  where v.id=p_version_id and v.status='deleted' for update of x;
 if r.id is null then return; end if;
 update public.media_upload_sessions set status='failed',failure_reason='files_deleted',updated_at=now()
  where capture_recording_id=r.id and capture_kind='sidecar' and status in ('created','uploading','uploaded','registered');
 if r.state='CHECKSUM_MISMATCH' then
   update public.capture_recordings set state='PROCESSING_FAILED',reason_codes=array['files_deleted'] where id=r.id;
 end if;
end $$;

-- Processing monitor -------------------------------------------------------------------------------------------------------
create or replace function public.list_capture_jobs(p_status text,p_before timestamptz,p_before_id uuid,p_limit integer,p_id uuid default null)
returns table(id uuid,job_type text,status text,attempt_count integer,max_attempts integer,available_at timestamptz,last_error text,
 recording_id uuid,created_at timestamptz)
language plpgsql stable security definer set search_path=pg_catalog,public as $$
begin
 perform public.capture_require_staff('capture.processing.manage');
 return query select j.id,j.job_type,j.status,j.attempt_count,j.max_attempts,j.available_at,j.last_error,s.capture_recording_id,j.created_at
   from public.media_processing_jobs j left join public.media_file_versions v on v.id=j.version_id
   left join public.media_upload_sessions s on s.id=coalesce(j.upload_session_id,v.upload_session_id)
  where (p_id is null or j.id=p_id) and (p_status is null or j.status=p_status)
   and (p_before is null or (j.created_at,j.id)<(p_before,p_before_id))
  order by j.created_at desc,j.id desc limit least(greatest(p_limit,1),101);
end $$;

-- Queue depth: how many jobs wait, run, retry or gave up.
create or replace function public.count_capture_jobs() returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public as $$
begin
 perform public.capture_require_staff('capture.processing.manage');
 return (select jsonb_build_object('queued',count(*) filter(where j.status='queued'),'running',count(*) filter(where j.status='running'),
   'retry',count(*) filter(where j.status='retry'),'dead_letter',count(*) filter(where j.status='dead_letter'))
   from public.media_processing_jobs j where j.status in ('queued','running','retry','dead_letter'));
end $$;

create or replace function public.requeue_capture_job(p_job_id uuid,p_reason text) returns text
language plpgsql security definer set search_path=pg_catalog,public as $$
declare j public.media_processing_jobs;
begin
 perform public.capture_require_staff('capture.processing.manage');
 if p_reason is null or length(trim(p_reason)) not between 5 and 500 then raise exception 'a reason is required' using errcode='22023'; end if;
 select * into j from public.media_processing_jobs x where x.id=p_job_id for update;
 if j.id is null then return 'not_found'; end if;
 if j.status<>'dead_letter' then return 'not_requeueable'; end if;
 update public.media_processing_jobs set status='queued',attempt_count=0,available_at=now(),completed_at=null,updated_at=now() where id=j.id;
 perform public.capture_audit('capture.job_requeued','media_processing_job',j.id,
   jsonb_build_object('reason',trim(p_reason),'job_type',j.job_type,'last_error',j.last_error));
 return 'ok';
end $$;

-- Access -------------------------------------------------------------------------------------------------------------------
-- The Marketplace upload routes cannot touch the files of a Capture recording.
drop policy if exists media_sessions_no_capture_insert on public.media_upload_sessions;
create policy media_sessions_no_capture_insert on public.media_upload_sessions as restrictive for insert to egvox_api
 with check (capture_recording_id is null and not exists(select 1 from public.capture_sessions s where s.id=capture_session_id and s.reservation_id is not null));
drop policy if exists media_sessions_no_capture_update on public.media_upload_sessions;
create policy media_sessions_no_capture_update on public.media_upload_sessions as restrictive for update to egvox_api
 using (capture_recording_id is null) with check (capture_recording_id is null);
drop policy if exists media_versions_no_capture_insert on public.media_file_versions;
create policy media_versions_no_capture_insert on public.media_file_versions as restrictive for insert to egvox_api
 with check (not exists(select 1 from public.capture_recordings r where r.media_file_id=media_file_versions.media_file_id));
drop policy if exists capture_session_media_no_direct_link on public.capture_session_media;
create policy capture_session_media_no_direct_link on public.capture_session_media as restrictive for insert to egvox_api
 with check (not exists(select 1 from public.capture_sessions s where s.id=session_id and s.reservation_id is not null));

revoke all on function public.capture_recording_guard(),public.capture_upload_allowed(uuid),public.capture_file_received(uuid,text),
 public.open_capture_upload(uuid,uuid,text,text,text,bigint,text),
 public.complete_capture_upload(uuid,uuid,text,text,uuid,text,bigint,bigint),public.discard_capture_recording(uuid,uuid,text,integer),public.capture_upload_context(uuid),
 public.record_capture_upload_result(uuid,text,text,integer),public.expire_capture_sidecar(uuid),
 public.list_capture_jobs(text,timestamptz,uuid,integer,uuid),public.requeue_capture_job(uuid,text),public.count_capture_jobs()
 from public,anon,authenticated,egvox_api,egvox_worker;
grant execute on function public.open_capture_upload(uuid,uuid,text,text,text,bigint,text),
 public.complete_capture_upload(uuid,uuid,text,text,uuid,text,bigint,bigint),public.discard_capture_recording(uuid,uuid,text,integer),
 public.list_capture_jobs(text,timestamptz,uuid,integer,uuid),public.requeue_capture_job(uuid,text),public.count_capture_jobs() to egvox_api;
grant execute on function public.capture_upload_context(uuid),public.record_capture_upload_result(uuid,text,text,integer),
 public.expire_capture_sidecar(uuid) to egvox_worker;

commit;
