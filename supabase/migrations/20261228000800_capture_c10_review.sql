-- EgvoX Capture C10, part 1: a verified recording goes through the existing QA domain (FR-C-64 to 68). There is no second decision table:
-- qa_reviews, qa_decisions and acceptance_records stay the only authority, and a recording only mirrors the state of its QA item.
-- A requested revision is recorded again in the same slot, and the Work Order's revision limit counts for the slot, not for each new file.
-- The same video cannot be accepted twice when one of the files comes from Capture (F5, SEC-ST-6).
begin;

-- One recording per slot. An accepted one keeps the slot through create_capture_recording; the index leaves it out so that a dispute can
-- still overturn a decision after the slot was recorded again.
drop index if exists public.capture_recordings_slot_idx;
create unique index capture_recordings_slot_idx on public.capture_recordings(reservation_id)
 where state not in ('ACCEPTED','REVISION_REQUIRED','REJECTED','POLICY_BLOCKED','PROCESSING_FAILED','DISCARDED_BY_USER');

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
     -- C10: the state follows the QA item. A dispute can overturn a decision.
     when 'SERVER_REGISTERED' then new.state='QA_PENDING'
     when 'QA_PENDING' then new.state in ('SERVER_REGISTERED','ACCEPTED','REVISION_REQUIRED','REJECTED')
     when 'ACCEPTED' then new.state='REJECTED'
     when 'REVISION_REQUIRED' then new.state='ACCEPTED'
     when 'REJECTED' then new.state='ACCEPTED'
     else false end) then
   raise exception 'invalid capture recording transition % -> %',old.state,new.state using errcode='55000';
 end if;
 new.updated_at := now();
 return new;
end $$;

create or replace function public.capture_reservation_guard() returns trigger language plpgsql set search_path=pg_catalog,public as $$
begin
 if row(new.id,new.task_id,new.work_order_id,new.contributor_user_id,new.device_id,new.created_at)
    is distinct from row(old.id,old.task_id,old.work_order_id,old.contributor_user_id,old.device_id,old.created_at) then
   raise exception 'capture reservation identity is immutable' using errcode='55000';
 end if;
 if new.state<>old.state and (old.state,new.state) not in (('HELD','ACTIVE'),('HELD','EXPIRED'),('HELD','RELEASED_BY_USER'),
    ('HELD','REVOKED_BY_OPS'),('ACTIVE','SUBMITTED'),('ACTIVE','EXPIRED'),('ACTIVE','REVOKED_BY_OPS'),('SUBMITTED','CLOSED'),('EXPIRED','ACTIVE'),('SUBMITTED','ACTIVE')) then
   raise exception 'invalid capture reservation transition from % to %',old.state,new.state using errcode='55000';
 end if;
 new.updated_at := now();
 return new;
end $$;

-- Rework decisions so far: for this file, or for every file of the same Capture slot.
create or replace function public.qa_reworks_used(p_media_file_id uuid) returns integer
language sql stable security definer set search_path=pg_catalog,public as $$
 select count(*)::int from public.qa_decisions d join public.qa_review_items x on x.id=d.item_id where d.decision='rework' and (x.media_file_id=p_media_file_id
  or x.media_file_id in (select b.media_file_id from public.capture_recordings a join public.capture_recordings b on b.reservation_id=a.reservation_id
   where a.media_file_id=p_media_file_id))
$$;

-- The label of the outcome that a dispute gives a recording. Inactive: a reviewer cannot choose it.
insert into public.qa_reason_codes(code,layer,label_en,label_id,decisions,status,sort_order) values
 ('dispute_decision','content','Decided in a dispute','Diputuskan melalui sengketa','{rework,rejected}','inactive',10000) on conflict(code) do nothing;

-- The Phase 11 rules; only the count of earlier revisions changed, and dispute_decision is never a reviewer's reason.
create or replace function public.qa_decision_before() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare ii record; rr record; aa record; v_bad int; v_reworks int;
begin
 select * into ii from public.qa_review_items where id=new.item_id;
 select * into rr from public.qa_reviews where id=new.review_id;
 select * into aa from public.qa_assignments where id=new.assignment_id;
 if ii is null or ii.review_id<>new.review_id or not ii.active or ii.status<>'pending' then
   raise exception 'item is not awaiting a decision in this batch' using errcode='55000';
 end if;
 if rr.status not in ('submitted','in_review') then raise exception 'batch is not open for decisions' using errcode='55000'; end if;
 if aa is null or aa.review_id<>new.review_id or aa.reviewer_user_id<>new.reviewer_user_id or aa.status not in ('assigned','reviewing') then
   raise exception 'decisions require the reviewer''s active assignment for this batch' using errcode='42501';
 end if;
 if new.spec_version_id<>rr.spec_version_id or new.media_version_id<>ii.version_id then
   raise exception 'decision must reference the batch specification version and the item media version' using errcode='23514';
 end if;
 select count(*) into v_bad from unnest(new.reason_codes) c where not exists(select 1 from public.qa_reason_codes q
   where q.code=c and q.code<>'dispute_decision' and q.status='active' and new.decision=any(q.decisions));
 if v_bad>0 then raise exception 'reason codes must be active and allowed for this decision' using errcode='23514'; end if;
 if new.decision='accepted' and ii.technical_outcome='fail' and new.tolerance_note is null then
   raise exception 'accepting an item that failed a required technical check needs a documented tolerance' using errcode='23514';
 end if;
 v_reworks := public.qa_reworks_used(ii.media_file_id);
 if new.decision='rework' and v_reworks>=rr.revision_limit then
   raise exception 'revision limit reached: accept or reject with a reason code' using errcode='23514';
 end if;
 new.revision_number:=v_reworks+case when new.decision='rework' then 1 else 0 end;
 return new;
end $$;

-- True while the newest recording of the slot needs a replacement.
create or replace function public.capture_revision_requested(p_reservation_id uuid) returns boolean
language sql stable security definer set search_path=pg_catalog,public as $$
 select coalesce((select r.state='REVISION_REQUIRED' from public.capture_recordings r join public.capture_task_reservations x on x.id=r.reservation_id
  where x.id=p_reservation_id and x.state='SUBMITTED' order by r.created_at desc,r.id desc limit 1),false)
$$;

-- The C4 command; new is that a slot whose recording needs a revision takes another one. New outcome: other_slot_open.
create or replace function public.create_capture_recording(
 p_device_id uuid,p_key_hash text,p_request_hash text,p_input jsonb,out recording_id uuid,out outcome text,out reasons text[]
) language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_uid uuid := auth.uid(); v_key public.command_idempotency; v_seen public.capture_recordings; r public.capture_task_reservations;
 t public.capture_tasks; v_profile jsonb; v_session uuid; v_mounts jsonb;
 v_end timestamptz; v_late boolean; v_slots record; v_state text;
begin
 if not public.has_permission('freelancer.capture.manage',null) or public.check_capture_device(p_device_id)<>'ok' then
   raise exception 'Insufficient permission' using errcode='42501';
 end if;
 perform pg_advisory_xact_lock(hashtextextended('capture_recording:'||v_uid::text,0));
 select * into v_key from public.command_idempotency c where c.actor_user_id=v_uid and c.command='capture.recording.create' and c.key_hash=p_key_hash;
 if v_key.id is not null then
   if v_key.request_hash<>p_request_hash then outcome := 'key_conflict'; return; end if;
   recording_id := (v_key.response->>'recording_id')::uuid; outcome := 'ok'; return;
 end if;
 select * into v_seen from public.capture_recordings x where x.device_id=p_device_id and x.client_recording_id=(p_input->>'client_recording_id')::uuid;
 if v_seen.id is not null then
   if v_seen.request_hash<>p_request_hash or v_seen.contributor_user_id<>v_uid then outcome := 'key_conflict'; return; end if;
   recording_id := v_seen.id;
 else
   -- The task row first, in the same order as reserving and revoking.
   select * into t from public.capture_tasks k where k.id=(select x.task_id from public.capture_task_reservations x
     where x.id=(p_input->>'reservation_id')::uuid and x.contributor_user_id=v_uid) for update;
   select * into r from public.capture_task_reservations x where x.id=(p_input->>'reservation_id')::uuid and x.contributor_user_id=v_uid for update;
   if r.id is null or r.device_id<>p_device_id then outcome := 'reservation_expired'; return; end if;
   v_state := case when public.capture_revision_requested(r.id) then 'ACTIVE' else r.state end;
   if v_state in ('SUBMITTED','CLOSED') then outcome := 'slot_recorded'; return; end if;
   v_end := public.capture_recording_end(v_state,r.expires_at,t.state,t.window_end);
   v_late := v_state='EXPIRED' or v_end<=now();
   if t.state<>'released' or t.window_end+public.capture_recording_grace()<=now() then outcome := 'expired'; return; end if;
   if v_end is null or (v_late and (v_end+public.capture_recording_grace()<=now() or (p_input->>'started_at')::timestamptz>=v_end)) then
     outcome := case when t.window_end<=now() then 'expired' else 'reservation_expired' end; return;
   end if;
   if exists(select 1 from public.capture_recordings x where x.reservation_id=r.id
       and x.state not in ('REVISION_REQUIRED','REJECTED','POLICY_BLOCKED','PROCESSING_FAILED','DISCARDED_BY_USER')) then outcome := 'slot_recorded'; return; end if;
   if r.state='SUBMITTED' and exists(select 1 from public.capture_task_reservations x
       where x.task_id=t.id and x.contributor_user_id=v_uid and x.id<>r.id and x.state in ('HELD','ACTIVE') and (x.state='ACTIVE' or x.expires_at>now())) then
     outcome := 'other_slot_open'; return;
   end if;
   if v_late and v_state<>'ACTIVE' then
     select * into v_slots from public.capture_task_slots(t.id);
     if v_slots.held>=t.slots_total or v_slots.mine>=t.slots_per_contributor or exists(select 1 from public.capture_task_reservations x
         where x.task_id=t.id and x.contributor_user_id=v_uid and x.id<>r.id and x.state in ('HELD','ACTIVE')) then
       outcome := 'reservation_expired'; return;
     end if;
   end if;
   reasons := public.capture_task_ineligible_reasons(t.id);
   if v_late then reasons := array_remove(reasons,'window_not_open'); end if;
   if cardinality(reasons)>0 then outcome := 'not_eligible'; return; end if;
   if not public.capture_consent_accepted(t.id) then outcome := 'consent_required'; return; end if;
   if (p_input->>'profile_version_id')::uuid<>t.profile_version_id or (p_input->>'specification_version_id')::uuid<>t.spec_version_id then
     outcome := 'version_mismatch'; return;
   end if;
   select p.profile into v_profile from public.capture_profile_versions p where p.id=t.profile_version_id;
   if (p_input->>'has_audio')::boolean and v_profile#>>'{video,audio}'<>'on' then outcome := 'audio_not_allowed'; return; end if;
   select s.id into v_session from public.capture_sessions s where s.reservation_id=r.id;
   if v_session is null then
     v_mounts := v_profile->'mounting';
     insert into public.capture_sessions(work_order_id,binding_version,contributor_user_id,title,device_model,camera_mounting,status,started_at,
       capture_task_id,reservation_id,device_id,profile_version_id)
       select r.work_order_id,(public.capture_current_binding(r.work_order_id)).binding_version,v_uid,t.title,
         case when length(d.model) between 2 and 120 then d.model end,case when jsonb_array_length(v_mounts)=1 then v_mounts->>0 end,
         'in_progress',now(),t.id,r.id,p_device_id,t.profile_version_id
       from public.capture_devices d where d.id=p_device_id returning id into v_session;
   end if;
   insert into public.capture_recordings(client_recording_id,device_id,contributor_user_id,task_id,reservation_id,capture_session_id,
     profile_version_id,spec_version_id,started_at,timezone_offset_minutes,duration_ms,width,height,fps_milli,video_codec,has_audio,orientation,
     sidecar_sha256,sidecar_size_bytes,request_hash)
     values((p_input->>'client_recording_id')::uuid,p_device_id,v_uid,t.id,r.id,v_session,t.profile_version_id,t.spec_version_id,
     (p_input->>'started_at')::timestamptz,(p_input->>'timezone_offset_minutes')::smallint,(p_input->>'duration_ms')::int,(p_input->>'width')::int,
     (p_input->>'height')::int,(p_input->>'fps_milli')::int,p_input->>'video_codec',(p_input->>'has_audio')::boolean,p_input->>'orientation',
     p_input#>>'{sidecar,sha256}',(p_input#>>'{sidecar,size_bytes}')::bigint,p_request_hash) returning id into recording_id;
   -- An expired hold that no command has stored yet would still count as open.
   if r.state='SUBMITTED' then
     update public.capture_task_reservations x set state='EXPIRED' where x.task_id=t.id and x.contributor_user_id=v_uid and x.state='HELD' and x.expires_at<=now();
   end if;
   if r.state<>'ACTIVE' then update public.capture_task_reservations set state='ACTIVE' where id=r.id; end if;
 end if;
 insert into public.command_idempotency(actor_user_id,command,resource_id,key_hash,request_hash,response)
   values(v_uid,'capture.recording.create',recording_id,p_key_hash,p_request_hash,jsonb_build_object('recording_id',recording_id));
 outcome := 'ok';
end $$;

-- The C3 command; new is that the rules can also be accepted for a slot that has to be recorded again.
create or replace function public.record_capture_consent(
 p_task_id uuid,p_device_id uuid,p_binding_version integer,p_consent_document_id uuid,p_prohibited_scenes_document_id uuid,
 out outcome text,out reasons text[]
) language plpgsql security definer set search_path=pg_catalog,public as $$
declare t public.capture_tasks; v_uid uuid := auth.uid(); v_wo uuid; v_country text; v_age smallint;
begin
 if not public.has_permission('freelancer.capture.manage',null) or public.check_capture_device(p_device_id)<>'ok' then
   raise exception 'Insufficient permission' using errcode='42501';
 end if;
 select * into t from public.capture_tasks where id=p_task_id for share;
 select m.work_order_id into v_wo from public.my_capture_task_work_orders() m where m.task_id=p_task_id;
 if v_wo is null then outcome := 'not_found'; return; end if;
 if t.state<>'released' or t.window_end<=now() then outcome := 'expired'; return; end if;
 if not exists(select 1 from public.capture_task_reservations r where r.task_id=p_task_id and r.contributor_user_id=v_uid
     and r.device_id=p_device_id and (r.state='ACTIVE' or (r.state='HELD' and r.expires_at>now()) or public.capture_revision_requested(r.id))) then
   outcome := 'reservation_expired'; return;
 end if;
 reasons := public.capture_task_ineligible_reasons(p_task_id);
 if cardinality(reasons)>0 then outcome := 'not_eligible'; return; end if;
 select p.country_code::text,c.capture_minimum_age into v_country,v_age from public.profiles p
   left join public.country_configurations c on c.country_code=p.country_code where p.id=v_uid;
 if v_age is null or p_binding_version is distinct from (public.capture_current_binding(v_wo)).binding_version
    or not exists(select 1 from public.country_legal_documents d where d.id=p_consent_document_id
      and d.document_kind='capture_consent' and d.country_code=v_country and d.status='published')
    or not exists(select 1 from public.country_legal_documents d where d.id=p_prohibited_scenes_document_id
      and d.document_kind='capture_prohibited_scenes' and d.country_code=v_country and d.status='published') then
   outcome := 'outdated'; return;
 end if;
 if not exists(select 1 from public.capture_acknowledgements a where a.work_order_id=v_wo and a.binding_version=p_binding_version
     and a.contributor_user_id=v_uid) then
   raise exception 'acknowledge the capture specification first' using errcode='55000';
 end if;
 insert into public.capture_consents(task_id,contributor_user_id,work_order_id,binding_version,consent_document_id,
   prohibited_scenes_document_id,country_code,minimum_age_confirmed)
   values(p_task_id,v_uid,v_wo,p_binding_version,p_consent_document_id,p_prohibited_scenes_document_id,v_country,v_age)
   on conflict do nothing;
 outcome := 'ok';
end $$;

-- The QA item is the only source of these states. Marketplace files pass through unchanged.
create or replace function public.capture_qa_item_sync() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare r public.capture_recordings; v_state text; v_reasons text[] := '{}';
begin
 select * into r from public.capture_recordings x where x.media_file_id=new.media_file_id for update;
 if r.id is null then return null; end if;
 if tg_op='INSERT' then
   if r.state<>'SERVER_REGISTERED' then raise exception 'this capture recording is not ready for review' using errcode='23514'; end if;
   v_state := 'QA_PENDING';
 elsif new.status<>old.status then
   v_state := case new.status when 'accepted' then 'ACCEPTED' when 'rework' then 'REVISION_REQUIRED' else 'REJECTED' end;
   v_reasons := case when old.status='pending' then coalesce((select d.reason_codes from public.qa_decisions d where d.item_id=new.id),'{}')
     else array['dispute_decision'] end;
 elsif old.active and not new.active then
   v_state := 'SERVER_REGISTERED';
 else
   return null;
 end if;
 update public.capture_recordings set state=v_state,reason_codes=v_reasons where id=r.id;
 -- A revision keeps the slot open for one more recording; the other decisions end it.
 if v_state in ('ACCEPTED','REJECTED') then
   update public.capture_task_reservations set state='CLOSED' where id=r.reservation_id and state='SUBMITTED' and not exists(
     select 1 from public.capture_recordings x where x.reservation_id=r.reservation_id and x.id<>r.id
      and x.state not in ('ACCEPTED','REVISION_REQUIRED','REJECTED','POLICY_BLOCKED','PROCESSING_FAILED','DISCARDED_BY_USER'));
 end if;
 return null;
end $$;
drop trigger if exists qa_review_items_capture_sync on public.qa_review_items;
create trigger qa_review_items_capture_sync after insert or update of status,active on public.qa_review_items
 for each row execute function public.capture_qa_item_sync();

-- One slot has at most one accepted recording, and the same bytes are accepted once, also when a dispute decides it.
create or replace function public.capture_qa_item_unique() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_sha text; v_slot uuid;
begin
 if new.status<>'accepted' or old.status='accepted' then return new; end if;
 select r.reservation_id into v_slot from public.capture_recordings r where r.media_file_id=new.media_file_id;
 if v_slot is not null then
   perform pg_advisory_xact_lock(hashtextextended('capture_slot:'||v_slot,0));
   if exists(select 1 from public.capture_recordings r join public.qa_review_items i on i.media_file_id=r.media_file_id
       where r.reservation_id=v_slot and i.status='accepted' and i.media_file_id<>new.media_file_id) then
     raise exception 'this slot already has an accepted recording' using errcode='23514';
   end if;
 end if;
 select v.sha256 into v_sha from public.media_file_versions v where v.id=new.version_id;
 if v_sha is null then return new; end if;
 perform pg_advisory_xact_lock(hashtextextended('capture_content:'||v_sha,0));
 if exists(select 1 from public.qa_review_items i join public.media_file_versions v on v.id=i.version_id
     where v.sha256=v_sha and i.status='accepted' and i.media_file_id<>new.media_file_id
      and exists(select 1 from public.capture_recordings r where r.media_file_id in (new.media_file_id,i.media_file_id))) then
   raise exception 'the same video was already accepted' using errcode='23514';
 end if;
 return new;
end $$;
drop trigger if exists qa_review_items_capture_unique on public.qa_review_items;
create trigger qa_review_items_capture_unique before update of status on public.qa_review_items
 for each row execute function public.capture_qa_item_unique();

-- C8 made analysis jobs only for recordings that were not submitted yet. Reviewed ones need them too, also when the worker comes later.
create or replace function public.claim_capture_analysis(p_worker uuid,p_analysis_version integer,p_lease_seconds integer) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public as $$
declare j public.media_processing_jobs; v_result jsonb;
begin
 insert into public.media_processing_jobs(job_type,version_id,idempotency_key)
  select 'analyse',v.id,'capture:analyse:'||v.id||':'||p_analysis_version
   from public.capture_recordings r join public.media_file_versions v on v.media_file_id=r.media_file_id
   where public.capture_analysis_wanted(v.id) and v.sha256 is not null
    and not exists(select 1 from public.media_processing_jobs x where x.idempotency_key='capture:analyse:'||v.id||':'||p_analysis_version)
   order by v.created_at limit 100
  on conflict(idempotency_key) do nothing;
 loop
   update public.media_processing_jobs x set status='running',attempt_count=x.attempt_count+1,lease_owner=p_worker,
     lease_expires_at=now()+make_interval(secs=>least(greatest(p_lease_seconds,60),7200)),updated_at=now()
    where x.id=(select q.id from public.media_processing_jobs q where q.job_type='analyse' and q.idempotency_key='capture:analyse:'||q.version_id||':'||p_analysis_version
      and ((q.status in ('queued','retry') and q.available_at<=now()) or (q.status='running' and q.lease_expires_at<now() and q.attempt_count<q.max_attempts))
      order by q.available_at limit 1 for update skip locked)
    returning * into j;
   if j.id is null then return null; end if;
   if public.capture_analysis_wanted(j.version_id) then
     delete from public.capture_analysis_links l where l.job_id=j.id;
     insert into public.capture_analysis_links(job_id,lease_owner,purpose,bucket,object_key)
      select j.id,p_worker,'video','media-raw-private',v.object_key from public.media_file_versions v where v.id=j.version_id
      union all select j.id,p_worker,'sidecar','media-raw-private',s.object_key from public.media_file_versions v
       join public.capture_recordings r on r.media_file_id=v.media_file_id
       join public.media_upload_sessions s on s.capture_recording_id=r.id and s.capture_kind='sidecar' and s.status='registered' where v.id=j.version_id;
     select jsonb_build_object('job_id',j.id,'version_id',v.id,'attempt',j.attempt_count,
       'video',jsonb_build_object('sha256',v.sha256,'size_bytes',v.size_bytes,'duration_ms',v.duration_ms),
       'sidecar',(select jsonb_build_object('sha256',s.declared_sha256,'size_bytes',s.declared_size_bytes)
         from public.media_upload_sessions s where s.capture_recording_id=r.id and s.capture_kind='sidecar' and s.status='registered'))
      into v_result from public.media_file_versions v join public.capture_recordings r on r.media_file_id=v.media_file_id where v.id=j.version_id;
     return v_result;
   end if;
   update public.media_processing_jobs x set status='cancelled',lease_owner=null,lease_expires_at=null,completed_at=now(),updated_at=now() where x.id=j.id;
 end loop;
end $$;

revoke all on function public.capture_recording_guard(),public.capture_reservation_guard(),public.qa_decision_before(),public.capture_qa_item_sync(),
 public.capture_qa_item_unique(),public.qa_reworks_used(uuid),public.capture_revision_requested(uuid),
 public.create_capture_recording(uuid,text,text,jsonb),public.record_capture_consent(uuid,uuid,integer,uuid,uuid) from public,anon,authenticated,egvox_api,egvox_worker,egvox_analysis;
grant execute on function public.qa_reworks_used(uuid),public.capture_revision_requested(uuid),
 public.create_capture_recording(uuid,text,text,jsonb),public.record_capture_consent(uuid,uuid,integer,uuid,uuid) to egvox_api;

commit;
