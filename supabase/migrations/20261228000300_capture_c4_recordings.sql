-- EgvoX Capture C4: the server mirror of a device recording and its append-only event log (FR-C-24, 26, 33). A recording belongs to
-- one reserved slot and one existing capture_sessions row. Device values are untrusted until C5 verifies the files. There is no
-- location column, and FastAPI validates events against a closed schema. The API role reads under RLS and writes only here.
begin;

-- capture_sessions -----------------------------------------------------------------------------------------------------------
alter table public.capture_sessions add column if not exists capture_task_id uuid references public.capture_tasks(id) on delete restrict;
alter table public.capture_sessions add column if not exists reservation_id uuid references public.capture_task_reservations(id) on delete restrict;
alter table public.capture_sessions add column if not exists device_id uuid references public.capture_devices(id) on delete restrict;
alter table public.capture_sessions add column if not exists profile_version_id uuid references public.capture_profile_versions(id) on delete restrict;
alter table public.capture_sessions drop constraint if exists capture_sessions_capture_check;
alter table public.capture_sessions add constraint capture_sessions_capture_check
 check (num_nonnulls(capture_task_id,reservation_id,device_id,profile_version_id) in (0,4));
create unique index if not exists capture_sessions_reservation_idx on public.capture_sessions(reservation_id) where reservation_id is not null;

-- The Phase 10 rules are unchanged; the Capture link joins the immutable identity.
create or replace function public.capture_session_guard() returns trigger language plpgsql set search_path=pg_catalog,public as $$
begin
 if new.work_order_id<>old.work_order_id or new.binding_version<>old.binding_version or new.contributor_user_id<>old.contributor_user_id
   or new.created_at<>old.created_at or row(new.capture_task_id,new.reservation_id,new.device_id,new.profile_version_id)
     is distinct from row(old.capture_task_id,old.reservation_id,old.device_id,old.profile_version_id) then
   raise exception 'capture session identity is immutable' using errcode='55000';
 end if;
 if new.status<>old.status and not (
   (old.status='planned' and new.status in ('in_progress','canceled')) or
   (old.status='in_progress' and new.status in ('completed','canceled'))) then
   raise exception 'invalid capture session transition % -> %',old.status,new.status using errcode='23514';
 end if;
 if old.status in ('completed','canceled') and row(new.*) is distinct from row(old.*) then
   raise exception 'closed capture sessions are immutable' using errcode='55000';
 end if;
 new.updated_at:=now();
 return new;
end $$;

-- Tables -------------------------------------------------------------------------------------------------------------------
create table if not exists public.capture_recordings (
 id uuid primary key default gen_random_uuid(),
 client_recording_id uuid not null,
 device_id uuid not null references public.capture_devices(id) on delete restrict,
 contributor_user_id uuid not null references public.profiles(id) on delete restrict,
 task_id uuid not null references public.capture_tasks(id) on delete restrict,
 reservation_id uuid not null references public.capture_task_reservations(id) on delete restrict,
 capture_session_id uuid not null references public.capture_sessions(id) on delete restrict,
 profile_version_id uuid not null references public.capture_profile_versions(id) on delete restrict,
 spec_version_id uuid not null references public.capture_specification_versions(id) on delete restrict,
 -- As reported by the device.
 started_at timestamptz not null,
 timezone_offset_minutes smallint not null check(timezone_offset_minutes between -840 and 840),
 duration_ms integer not null check(duration_ms>=1),
 width integer not null check(width>=1),
 height integer not null check(height>=1),
 fps_milli integer not null check(fps_milli>=1),
 video_codec text not null check(video_codec in ('hevc','h264')),
 has_audio boolean not null,
 orientation text not null check(orientation in ('landscape','portrait')),
 sidecar_sha256 text not null check(sidecar_sha256 ~ '^[0-9a-f]{64}$'),
 sidecar_size_bytes bigint not null check(sidecar_size_bytes>=1),
 request_hash text not null check(request_hash ~ '^[0-9a-f]{64}$'),
 state text not null default 'CREATED' check(state in ('CREATED','UPLOADING','UPLOADED','SERVER_REGISTERED','SERVER_PROCESSING','QA_PENDING',
  'ACCEPTED','REVISION_REQUIRED','REJECTED','REVIEW_REQUIRED','POLICY_BLOCKED','CHECKSUM_MISMATCH','PROCESSING_FAILED','DISCARDED_BY_USER')),
 media_file_id uuid unique references public.media_files(id) on delete restrict,
 last_event_seq bigint not null default 0 check(last_event_seq>=0),
 last_event_offset_ms bigint not null default 0 check(last_event_offset_ms>=0),
 reason_codes text[] not null default '{}',
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 unique(device_id,client_recording_id)
);
-- One recording per slot. Only a recording that ended without a usable result makes room for another one.
create unique index if not exists capture_recordings_slot_idx on public.capture_recordings(reservation_id)
 where state not in ('REVISION_REQUIRED','REJECTED','POLICY_BLOCKED','PROCESSING_FAILED','DISCARDED_BY_USER');
create index if not exists capture_recordings_contributor_idx on public.capture_recordings(contributor_user_id,created_at desc,id desc);
create index if not exists capture_recordings_session_idx on public.capture_recordings(capture_session_id);
create index if not exists capture_recordings_task_idx on public.capture_recordings(task_id,created_at desc);

create table if not exists public.capture_recording_events (
 recording_id uuid not null references public.capture_recordings(id) on delete restrict,
 seq bigint not null check(seq>=1),
 event_type text not null check(event_type ~ '^[a-z_]{3,60}$'),
 offset_ms bigint not null check(offset_ms>=0),
 device_at timestamptz not null,
 data jsonb not null check(jsonb_typeof(data)='object' and pg_column_size(data)<=8192),
 received_at timestamptz not null default now(),
 primary key(recording_id,seq)
);

-- Guards -------------------------------------------------------------------------------------------------------------------
create or replace function public.capture_recording_guard() returns trigger language plpgsql set search_path=pg_catalog,public as $$
begin
 if (to_jsonb(new)-array['last_event_seq','last_event_offset_ms','updated_at'])
    is distinct from (to_jsonb(old)-array['last_event_seq','last_event_offset_ms','updated_at']) then
   -- C5 opens the upload states together with the code that verifies the files.
   raise exception 'a capture recording cannot be changed' using errcode='55000';
 end if;
 if new.last_event_seq<old.last_event_seq or new.last_event_offset_ms<old.last_event_offset_ms then
   raise exception 'the capture event log only grows' using errcode='55000';
 end if;
 new.updated_at := now();
 return new;
end $$;
drop trigger if exists capture_recordings_guard on public.capture_recordings;
create trigger capture_recordings_guard before update on public.capture_recordings for each row execute function public.capture_recording_guard();
drop trigger if exists capture_recordings_no_delete on public.capture_recordings;
create trigger capture_recordings_no_delete before delete on public.capture_recordings for each row execute function public.capture_reject_mutation();
drop trigger if exists capture_recording_events_immutable on public.capture_recording_events;
create trigger capture_recording_events_immutable before update or delete on public.capture_recording_events
 for each row execute function public.capture_reject_mutation();

-- C3 rule plus one transition: a recording that arrives within the grace period takes its expired slot again.
create or replace function public.capture_reservation_guard() returns trigger language plpgsql set search_path=pg_catalog,public as $$
begin
 if row(new.id,new.task_id,new.work_order_id,new.contributor_user_id,new.device_id,new.created_at)
    is distinct from row(old.id,old.task_id,old.work_order_id,old.contributor_user_id,old.device_id,old.created_at) then
   raise exception 'capture reservation identity is immutable' using errcode='55000';
 end if;
 if new.state<>old.state and (old.state,new.state) not in (('HELD','ACTIVE'),('HELD','EXPIRED'),('HELD','RELEASED_BY_USER'),
    ('HELD','REVOKED_BY_OPS'),('ACTIVE','SUBMITTED'),('ACTIVE','EXPIRED'),('ACTIVE','REVOKED_BY_OPS'),('SUBMITTED','CLOSED'),('EXPIRED','ACTIVE')) then
   raise exception 'invalid capture reservation transition from % to %',old.state,new.state using errcode='55000';
 end if;
 new.updated_at := now();
 return new;
end $$;

-- Late recordings (FR-C-17, owner decision of 2026-12-28): the phone may have been offline, so a recording that started before this end
-- is accepted until the end plus the grace period. A held slot ends with its reservation, a used one with the task. Null: not accepted.
create or replace function public.capture_recording_end(p_reservation_state text,p_expires_at timestamptz,p_task_state text,p_window_end timestamptz)
returns timestamptz language sql immutable set search_path=pg_catalog,public as $$
 select case when p_task_state<>'released' then null when p_reservation_state='ACTIVE' then p_window_end
  when p_reservation_state in ('HELD','EXPIRED') then least(p_expires_at,p_window_end) end
$$;
create or replace function public.capture_recording_grace() returns interval language sql immutable set search_path=pg_catalog,public as $$ select interval '24 hours' $$;

-- Commands -----------------------------------------------------------------------------------------------------------------
-- Outcome: ok, key_conflict, reservation_expired, slot_recorded, expired, not_eligible, consent_required, version_mismatch or
-- audio_not_allowed. In the grace period a revoked task, or a slot that someone else took, stays refused. The start time comes
-- from the phone, so it is a claim. A repeated request returns the first recording, also after the reservation has ended. The body is validated by
-- FastAPI and p_request_hash covers all of it.
create or replace function public.create_capture_recording(
 p_device_id uuid,p_key_hash text,p_request_hash text,p_input jsonb,out recording_id uuid,out outcome text,out reasons text[]
) language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_uid uuid := auth.uid(); v_key public.command_idempotency; v_seen public.capture_recordings; r public.capture_task_reservations;
 t public.capture_tasks; v_profile jsonb; v_session uuid; v_mounts jsonb;
 v_end timestamptz; v_late boolean; v_slots record;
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
   v_end := public.capture_recording_end(r.state,r.expires_at,t.state,t.window_end);
   v_late := r.state='EXPIRED' or v_end<=now();
   if t.state<>'released' or t.window_end+public.capture_recording_grace()<=now() then outcome := 'expired'; return; end if;
   if v_end is null or (v_late and (v_end+public.capture_recording_grace()<=now() or (p_input->>'started_at')::timestamptz>=v_end)) then
     outcome := case when t.window_end<=now() then 'expired' else 'reservation_expired' end; return;
   end if;
   if exists(select 1 from public.capture_recordings x where x.reservation_id=r.id
       and x.state not in ('REVISION_REQUIRED','REJECTED','POLICY_BLOCKED','PROCESSING_FAILED','DISCARDED_BY_USER')) then outcome := 'slot_recorded'; return; end if;
   if v_late and r.state<>'ACTIVE' then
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
   if r.state<>'ACTIVE' then update public.capture_task_reservations set state='ACTIVE' where id=r.id; end if;
 end if;
 insert into public.command_idempotency(actor_user_id,command,resource_id,key_hash,request_hash,response)
   values(v_uid,'capture.recording.create',recording_id,p_key_hash,p_request_hash,jsonb_build_object('recording_id',recording_id));
 outcome := 'ok';
end $$;

-- Outcome: ok, not_found, wrong_recording, key_conflict or sequence_conflict (a gap, a time that runs back, or a stored seq with other content).
create or replace function public.append_capture_events(
 p_recording_id uuid,p_device_id uuid,p_key_hash text,p_request_hash text,p_client_recording_id uuid,p_events jsonb,
 out outcome text,out accepted integer,out duplicates integer,out last_seq bigint
) language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_uid uuid := auth.uid(); v_key public.command_idempotency; r public.capture_recordings; v_first bigint; v_offset bigint;
begin
 if not public.has_permission('freelancer.capture.manage',null) or public.check_capture_device(p_device_id)<>'ok' then
   raise exception 'Insufficient permission' using errcode='42501';
 end if;
 select * into r from public.capture_recordings x where x.id=p_recording_id and x.contributor_user_id=v_uid and x.device_id=p_device_id for update;
 if r.id is null then outcome := 'not_found'; return; end if;
 select * into v_key from public.command_idempotency c where c.actor_user_id=v_uid and c.command='capture.recording.events' and c.key_hash=p_key_hash;
 if v_key.id is not null then
   if v_key.request_hash<>p_request_hash or v_key.resource_id<>r.id then outcome := 'key_conflict'; return; end if;
   accepted := (v_key.response->>'accepted')::int; duplicates := (v_key.response->>'duplicates')::int;
   last_seq := (v_key.response->>'last_seq')::bigint; outcome := 'ok'; return;
 end if;
 if r.client_recording_id<>p_client_recording_id then outcome := 'wrong_recording'; return; end if;
 -- FastAPI has checked that the batch itself has no gap and that its offsets never run back.
 select min((e->>'seq')::bigint),count(*) filter(where (e->>'seq')::bigint<=r.last_event_seq),count(*) filter(where (e->>'seq')::bigint>r.last_event_seq),
   min((e->>'offset_ms')::bigint) filter(where (e->>'seq')::bigint>r.last_event_seq)
   into v_first,duplicates,accepted,v_offset from jsonb_array_elements(p_events) e;
 if v_first>r.last_event_seq+1 or v_offset<r.last_event_offset_ms or exists(
     select 1 from jsonb_array_elements(p_events) e join public.capture_recording_events s on s.recording_id=r.id and s.seq=(e->>'seq')::bigint
      where row(s.event_type,s.offset_ms,s.device_at,s.data) is distinct from row(e->>'type',(e->>'offset_ms')::bigint,(e->>'at')::timestamptz,e->'data')) then
   outcome := 'sequence_conflict'; accepted := 0; duplicates := 0; last_seq := r.last_event_seq; return;
 end if;
 insert into public.capture_recording_events(recording_id,seq,event_type,offset_ms,device_at,data)
   select r.id,(e->>'seq')::bigint,e->>'type',(e->>'offset_ms')::bigint,(e->>'at')::timestamptz,e->'data' from jsonb_array_elements(p_events) e
    where (e->>'seq')::bigint>r.last_event_seq;
 last_seq := r.last_event_seq+accepted;
 if accepted>0 then
   update public.capture_recordings set last_event_seq=last_seq,last_event_offset_ms=(select max((e->>'offset_ms')::bigint) from jsonb_array_elements(p_events) e)
    where id=r.id;
 end if;
 insert into public.command_idempotency(actor_user_id,command,resource_id,key_hash,request_hash,response)
   values(v_uid,'capture.recording.events',r.id,p_key_hash,p_request_hash,
     jsonb_build_object('accepted',accepted,'duplicates',duplicates,'last_seq',last_seq));
 outcome := 'ok';
end $$;

-- Access -------------------------------------------------------------------------------------------------------------------
alter table public.capture_recordings enable row level security;
alter table public.capture_recording_events enable row level security;
drop policy if exists capture_recordings_read on public.capture_recordings;
create policy capture_recordings_read on public.capture_recordings for select to egvox_api
 using (contributor_user_id=(select auth.uid()) or (select public.has_permission('capture.task.manage',null)));
drop policy if exists capture_recording_events_read on public.capture_recording_events;
create policy capture_recording_events_read on public.capture_recording_events for select to egvox_api
 using (recording_id in (select r.id from public.capture_recordings r));
-- Contributors plan Marketplace sessions directly; only create_capture_recording links one to a task.
drop policy if exists capture_sessions_no_direct_link on public.capture_sessions;
create policy capture_sessions_no_direct_link on public.capture_sessions as restrictive for insert to egvox_api with check (reservation_id is null);

revoke all on public.capture_recordings,public.capture_recording_events from public,anon,authenticated,egvox_api,egvox_worker;
grant select on public.capture_recordings,public.capture_recording_events to egvox_api;
revoke all on function public.capture_recording_end(text,timestamptz,text,timestamptz),public.capture_recording_grace(),public.capture_session_guard(),public.capture_recording_guard(),
 public.create_capture_recording(uuid,text,text,jsonb),public.append_capture_events(uuid,uuid,text,text,uuid,jsonb)
 from public,anon,authenticated,egvox_api;
grant execute on function public.capture_recording_end(text,timestamptz,text,timestamptz),public.capture_recording_grace(),
 public.create_capture_recording(uuid,text,text,jsonb),public.append_capture_events(uuid,uuid,text,text,uuid,jsonb) to egvox_api;

commit;
