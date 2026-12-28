-- EgvoX Capture C8: the analysis job of a verified recording, its result and the registry of derived files (FR-C-60).
-- Derived files hold the same personal content as their source, so they live in a private bucket and go away with it.
-- The analysis worker is a separate process. Its role egvox_analysis has no table access and only runs the queue functions below
-- (SEC-WK-2). It holds no storage credential: the media worker inside egvox-api signs links for exact objects of one job, and reads
-- every uploaded file back before the result counts (SEC-WK-3). Results are evidence: nothing here changes a recording, a QA decision or money.
begin;

do $$ begin
 if not exists(select 1 from pg_roles where rolname='egvox_analysis') then create role egvox_analysis nologin; end if;
 -- It cannot log in until the owner sets a password.
 if not exists(select 1 from pg_roles where rolname='egvox_analysis_app') then create role egvox_analysis_app login noinherit connection limit 3; end if;
end $$;
grant egvox_analysis to egvox_analysis_app;
grant usage on schema public to egvox_analysis;

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
 values('media-derived-private','media-derived-private',false,1073741824,array['application/x-ndjson','video/mp4','image/jpeg'])
on conflict(id) do nothing;
do $$ begin
 if exists(select 1 from storage.buckets where id='media-derived-private' and public) then
   raise exception 'media-derived-private must be private';
 end if;
end $$;

-- The media worker that is live since C5 claims only the job types it knows, so it leaves the new types alone.
alter table public.media_processing_jobs drop constraint if exists media_processing_jobs_job_type_check;
alter table public.media_processing_jobs add constraint media_processing_jobs_job_type_check check (job_type in ('validate','purge','capture_sidecar','analyse','capture_derived_check','capture_derived_purge'));

-- Tables -------------------------------------------------------------------------------------------------------------------
-- One result per media version and analysis version. A new analysis version adds a row and leaves the old one alone.
create table if not exists public.capture_analyses (
 id uuid primary key default gen_random_uuid(),
 recording_id uuid not null references public.capture_recordings(id),
 version_id uuid not null references public.media_file_versions(id),
 analysis_version integer not null check(analysis_version>=1),
 job_id uuid not null references public.media_processing_jobs(id),
 status text not null default 'storing' check(status in ('storing','checking','succeeded','failed')),
 reason text check(reason ~ '^[a-z][a-z0-9_]{2,79}$'),
 summary jsonb check(summary is null or (jsonb_typeof(summary)='object' and pg_column_size(summary)<=262144)),
 created_at timestamptz not null default now(),
 completed_at timestamptz,
 unique(version_id,analysis_version),
 check((status in ('succeeded','failed'))=(completed_at is not null)),
 check((status in ('checking','succeeded'))=(summary is not null)),
 check((status='failed')=(reason is not null))
);
create index if not exists capture_analyses_recording_idx on public.capture_analyses(recording_id);

-- A row exists before its object is uploaded, so an interrupted upload can always be found and deleted. Every attempt has its own
-- object keys, so a late upload of an older attempt cannot replace a file that was checked.
create table if not exists public.capture_derived_files (
 id uuid primary key default gen_random_uuid(),
 analysis_id uuid not null references public.capture_analyses(id),
 kind text not null check(kind in ('signals','proxy','frame')),
 name text not null check(name ~ '^[a-z0-9]+([._/-][a-z0-9]+)*$' and length(name)<=120),
 object_key text not null unique check(length(object_key)<=300),
 sha256 text not null check(sha256 ~ '^[0-9a-f]{64}$'),
 size_bytes bigint not null check(size_bytes between 1 and 1073741824),
 media_type text not null check(media_type in ('application/x-ndjson','video/mp4','image/jpeg')),
 attempt integer not null check(attempt>=1),
 created_at timestamptz not null default now(),
 stored_at timestamptz,
 deleted_at timestamptz,
 unique(analysis_id,attempt,name)
);

-- Short-lived signed links of a running job. Nobody can read the table; the functions give a link to the lease owner only.
create table if not exists public.capture_analysis_links (
 id uuid primary key default gen_random_uuid(),
 job_id uuid not null references public.media_processing_jobs(id),
 lease_owner uuid not null,
 purpose text not null check(purpose in ('video','sidecar','upload')),
 file_id uuid references public.capture_derived_files(id),
 bucket text not null,
 object_key text not null,
 url text check(length(url)<=4000),
 created_at timestamptz not null default now(),
 check((purpose='upload')=(file_id is not null)),
 unique(job_id,lease_owner,object_key)
);
create index if not exists capture_analysis_links_unsigned_idx on public.capture_analysis_links(created_at) where url is null;
create index if not exists capture_derived_files_live_idx on public.capture_derived_files(analysis_id) where deleted_at is null;

create or replace function public.capture_analysis_guard() returns trigger language plpgsql set search_path=pg_catalog,public as $$
begin
 if tg_op='DELETE' or old.status in ('succeeded','failed') then raise exception 'a finished capture analysis cannot be changed' using errcode='55000'; end if;
 if (new.id,new.recording_id,new.version_id,new.analysis_version,new.created_at) is distinct from (old.id,old.recording_id,old.version_id,old.analysis_version,old.created_at) then
   raise exception 'capture analysis identity is immutable' using errcode='55000';
 end if;
 return new;
end $$;
create or replace function public.capture_derived_file_guard() returns trigger language plpgsql set search_path=pg_catalog,public as $$
begin
 if tg_op='DELETE' or old.deleted_at is not null
    or (old.stored_at is not null and (to_jsonb(new)-'deleted_at') is distinct from (to_jsonb(old)-'deleted_at')) then
   raise exception 'a stored capture file cannot be changed' using errcode='55000';
 end if;
 return new;
end $$;
drop trigger if exists capture_analyses_guard on public.capture_analyses;
create trigger capture_analyses_guard before update or delete on public.capture_analyses for each row execute function public.capture_analysis_guard();
drop trigger if exists capture_derived_files_guard on public.capture_derived_files;
create trigger capture_derived_files_guard before update or delete on public.capture_derived_files
 for each row execute function public.capture_derived_file_guard();

-- Queue --------------------------------------------------------------------------------------------------------------------
-- A recording is analysed while it waits for review or later. A refused, blocked or deleted one is not.
create or replace function public.capture_analysis_wanted(p_version_id uuid) returns boolean
language sql stable security definer set search_path=pg_catalog,public as $$
 select exists(select 1 from public.media_file_versions v join public.capture_recordings r on r.media_file_id=v.media_file_id
  where v.id=p_version_id and v.status in ('human_review','accepted','delivered','retained')
   and r.state not in ('CREATED','UPLOADING','CHECKSUM_MISMATCH','REJECTED','POLICY_BLOCKED','PROCESSING_FAILED','DISCARDED_BY_USER'))
$$;

-- Creates the missing jobs, then leases one. Jobs come into being only here, so none pile up while no analysis worker exists.
create or replace function public.claim_capture_analysis(p_worker uuid,p_analysis_version integer,p_lease_seconds integer) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public as $$
declare j public.media_processing_jobs; v_result jsonb;
begin
 insert into public.media_processing_jobs(job_type,version_id,idempotency_key)
  select 'analyse',v.id,'capture:analyse:'||v.id||':'||p_analysis_version
   from public.capture_recordings r join public.media_file_versions v on v.media_file_id=r.media_file_id
   where r.state='SERVER_REGISTERED' and v.status='human_review'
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

-- The job row, locked, while this worker holds its lease.
create or replace function public.capture_analysis_lease(p_job_id uuid,p_worker uuid) returns public.media_processing_jobs
language plpgsql security definer set search_path=pg_catalog,public as $$
declare j public.media_processing_jobs;
begin
 select * into j from public.media_processing_jobs x where x.id=p_job_id and x.job_type='analyse' and x.status='running' and x.lease_owner=p_worker for update;
 return j;
end $$;

-- False when the lease is lost or the recording is no longer wanted: the worker stops.
create or replace function public.extend_capture_analysis(p_job_id uuid,p_worker uuid,p_lease_seconds integer) returns boolean
language plpgsql security definer set search_path=pg_catalog,public as $$
declare j public.media_processing_jobs := public.capture_analysis_lease(p_job_id,p_worker);
begin
 if j.id is null or not public.capture_analysis_wanted(j.version_id) then return false; end if;
 update public.media_processing_jobs x set lease_expires_at=now()+make_interval(secs=>least(greatest(p_lease_seconds,60),7200)),updated_at=now() where x.id=j.id;
 return true;
end $$;

-- The signed links of this lease as {name: url}: 'video' and 'sidecar', and after registration the names of the files to upload.
-- Null while the media worker has not signed them all, and when the lease is lost (extend_capture_analysis tells which).
create or replace function public.capture_analysis_urls(p_job_id uuid,p_worker uuid,p_upload boolean) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public as $$
declare j public.media_processing_jobs := public.capture_analysis_lease(p_job_id,p_worker);
begin
 if j.id is null then return null; end if;
 return (select case when bool_and(l.url is not null) then jsonb_object_agg(coalesce(d.name,l.purpose),l.url) end
  from public.capture_analysis_links l left join public.capture_derived_files d on d.id=l.file_id
  where l.job_id=j.id and l.lease_owner=p_worker and (l.purpose='upload')=p_upload);
end $$;

-- Once per lease, before the upload. p_files: [{kind,name,sha256,size_bytes,media_type}]. False when the lease is lost.
create or replace function public.register_capture_analysis_files(p_job_id uuid,p_worker uuid,p_files jsonb) returns boolean
language plpgsql security definer set search_path=pg_catalog,public as $$
declare j public.media_processing_jobs := public.capture_analysis_lease(p_job_id,p_worker); v_version integer; v_id uuid; v_attempt integer;
begin
 if j.id is null or not public.capture_analysis_wanted(j.version_id) then return false; end if;
 if jsonb_typeof(p_files)<>'array' or jsonb_array_length(p_files) not between 1 and 200 then raise exception 'invalid file list' using errcode='22023'; end if;
 v_version := split_part(j.idempotency_key,':',4)::int;
 insert into public.capture_analyses(recording_id,version_id,analysis_version,job_id)
  select r.id,j.version_id,v_version,j.id from public.capture_recordings r join public.media_file_versions v on v.media_file_id=r.media_file_id where v.id=j.version_id
  on conflict(version_id,analysis_version) do nothing;
 select a.id into v_id from public.capture_analyses a where a.version_id=j.version_id and a.analysis_version=v_version and a.status='storing';
 if v_id is null or exists(select 1 from public.capture_analysis_links l where l.job_id=j.id and l.lease_owner=p_worker and l.purpose='upload') then
   raise exception 'files cannot be registered now' using errcode='22023';
 end if;
 select coalesce(max(d.attempt),0)+1 into v_attempt from public.capture_derived_files d where d.analysis_id=v_id;
 insert into public.capture_derived_files(analysis_id,kind,name,object_key,sha256,size_bytes,media_type,attempt)
  select v_id,f->>'kind',f->>'name','derived/'||j.version_id||'/'||v_version||'/'||v_attempt||'/'||(f->>'name'),f->>'sha256',(f->>'size_bytes')::bigint,
    f->>'media_type',v_attempt from jsonb_array_elements(p_files) f;
 insert into public.capture_analysis_links(job_id,lease_owner,purpose,file_id,bucket,object_key)
  select j.id,p_worker,'upload',d.id,'media-derived-private',d.object_key from public.capture_derived_files d where d.analysis_id=v_id and d.attempt=v_attempt;
 return true;
end $$;

-- The worker says that all files are uploaded. The result counts only after the media worker has read them back.
-- Outcome: ok, stopped (the recording is no longer wanted; purge removes the files with their source) or lost.
create or replace function public.complete_capture_analysis(p_job_id uuid,p_worker uuid,p_summary jsonb) returns text
language plpgsql security definer set search_path=pg_catalog,public as $$
declare j public.media_processing_jobs; v_id uuid; v_attempt integer; v_wanted boolean;
begin
 -- The version first, as the media worker does: a purge either sees these files or this call sees the deletion.
 perform 1 from public.media_file_versions v where v.id=(select x.version_id from public.media_processing_jobs x where x.id=p_job_id) for share;
 j := public.capture_analysis_lease(p_job_id,p_worker);
 if j.id is null then return 'lost'; end if;
 v_wanted := public.capture_analysis_wanted(j.version_id);
 if v_wanted then
   select d.analysis_id,d.attempt into v_id,v_attempt from public.capture_analysis_links l join public.capture_derived_files d on d.id=l.file_id
    where l.job_id=j.id and l.lease_owner=p_worker limit 1;
   if v_id is null then raise exception 'no files were registered' using errcode='22023'; end if;
   update public.capture_analyses a set status='checking',summary=p_summary where a.id=v_id;
   insert into public.media_processing_jobs(job_type,version_id,idempotency_key) values('capture_derived_check',j.version_id,'capture:derived-check:'||v_id||':'||v_attempt);
 end if;
 update public.media_processing_jobs x set status=case when v_wanted then 'succeeded' else 'cancelled' end,lease_owner=null,lease_expires_at=null,last_error=null,
   completed_at=now(),updated_at=now() where x.id=j.id;
 delete from public.capture_analysis_links l where l.job_id=j.id;
 return case when v_wanted then 'ok' else 'stopped' end;
end $$;

-- p_final: the file itself cannot be analysed, so the failure is the result. Otherwise the job is tried again until it is a dead letter.
-- Outcome: the new job status, or lost.
create or replace function public.fail_capture_analysis(p_job_id uuid,p_worker uuid,p_final boolean,p_reason text,p_delay_seconds integer) returns text
language plpgsql security definer set search_path=pg_catalog,public as $$
declare j public.media_processing_jobs := public.capture_analysis_lease(p_job_id,p_worker); v_status text;
begin
 if j.id is null then return 'lost'; end if;
 if not public.capture_analysis_wanted(j.version_id) then
   v_status := 'cancelled';
 elsif p_final then
   v_status := 'succeeded';
   insert into public.capture_analyses(recording_id,version_id,analysis_version,job_id,status,reason,completed_at)
    select r.id,j.version_id,split_part(j.idempotency_key,':',4)::int,j.id,'failed',p_reason,now()
     from public.capture_recordings r join public.media_file_versions v on v.media_file_id=r.media_file_id where v.id=j.version_id
    on conflict(version_id,analysis_version) do update set status='failed',reason=excluded.reason,completed_at=now();
 else
   v_status := case when j.attempt_count>=j.max_attempts then 'dead_letter' else 'retry' end;
 end if;
 update public.media_processing_jobs x set status=v_status,lease_owner=null,lease_expires_at=null,last_error=left(p_reason,1000),
   available_at=now()+make_interval(secs=>least(greatest(p_delay_seconds,0),86400)),completed_at=case when v_status<>'retry' then now() end,updated_at=now() where x.id=j.id;
 delete from public.capture_analysis_links l where l.job_id=j.id;
 return v_status;
end $$;

-- For the media worker inside egvox-api -----------------------------------------------------------------------------------
-- Links that a running job waits for. Upload links are signed only for fresh rows, so no upload can start later than three hours after
-- its row was made (a link works for two hours).
create or replace function public.capture_links_to_sign() returns table(id uuid,purpose text,bucket text,object_key text)
language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 delete from public.capture_analysis_links l where not exists(select 1 from public.media_processing_jobs j
   where j.id=l.job_id and j.status='running' and j.lease_owner=l.lease_owner and j.lease_expires_at>now());
 return query select l.id,l.purpose,l.bucket,l.object_key from public.capture_analysis_links l where l.url is null and l.created_at>now()-interval '30 minutes'
  order by l.created_at limit 200;
end $$;
create or replace function public.sign_capture_link(p_id uuid,p_url text) returns void
language sql security definer set search_path=pg_catalog,public as $$
 update public.capture_analysis_links l set url=p_url where l.id=p_id and l.url is null
$$;

-- The files that a capture_derived_check job has to read back.
create or replace function public.capture_derived_check_files(p_job_id uuid) returns table(object_key text,sha256 text,size_bytes bigint)
language sql stable security definer set search_path=pg_catalog,public as $$
 select d.object_key,d.sha256,d.size_bytes from public.media_processing_jobs j join public.capture_analyses a on a.id=split_part(j.idempotency_key,':',3)::uuid
  join public.capture_derived_files d on d.analysis_id=a.id and d.attempt=split_part(j.idempotency_key,':',4)::int
  where j.id=p_job_id and j.job_type='capture_derived_check' and a.status='checking' order by d.name
$$;
-- The caller holds the lease of the check job. A missing or different file sends the analysis back for another attempt.
create or replace function public.record_capture_derived_check(p_job_id uuid,p_ok boolean) returns void
language plpgsql security definer set search_path=pg_catalog,public as $$
declare a public.capture_analyses; v_attempt integer; v_wanted boolean; c public.media_processing_jobs;
begin
 select * into c from public.media_processing_jobs x where x.id=p_job_id and x.job_type='capture_derived_check' and x.status='running';
 perform 1 from public.media_file_versions v where v.id=c.version_id for share;
 select x.* into a from public.capture_analyses x where x.id=split_part(c.idempotency_key,':',3)::uuid for update;
 if a.id is null or a.status<>'checking' then return; end if;
 v_attempt := split_part(c.idempotency_key,':',4)::int;
 v_wanted := public.capture_analysis_wanted(a.version_id);
 if p_ok and v_wanted then
   update public.capture_derived_files d set stored_at=now() where d.analysis_id=a.id and d.attempt=v_attempt;
   update public.capture_analyses x set status='succeeded',completed_at=now() where x.id=a.id;
 else
   update public.capture_analyses x set status='storing',summary=null where x.id=a.id;
   update public.media_processing_jobs x set status=case when not v_wanted then 'cancelled' when x.attempt_count>=x.max_attempts then 'dead_letter' else 'retry' end,
     last_error='derived_file_mismatch',available_at=now()+interval '1 minute',completed_at=case when v_wanted and x.attempt_count<x.max_attempts then null else now() end,
     updated_at=now() where x.id=a.job_id and x.status='succeeded';
 end if;
end $$;

-- Derived files to delete: those of a deleted source, and those of attempts that did not become the result. A legal hold keeps the
-- source, and with it these files. A file that never counted waits until its upload link has expired, so nothing can appear afterwards.
create or replace function public.capture_derived_due(p_version_id uuid default null) returns table(version_id uuid,file_id uuid,object_key text)
language sql stable security definer set search_path=pg_catalog,public as $$
 select a.version_id,d.id,d.object_key from public.capture_derived_files d join public.capture_analyses a on a.id=d.analysis_id
  join public.media_file_versions v on v.id=a.version_id
  where d.deleted_at is null and (p_version_id is null or a.version_id=p_version_id)
   and (d.stored_at is not null or d.created_at<now()-interval '3 hours')
   and (v.status='deleted' or (d.stored_at is null and a.status in ('succeeded','failed') and not public.media_version_on_hold(v.id)))
$$;
create or replace function public.capture_derived_deleted(p_file_ids uuid[]) returns void
language sql security definer set search_path=pg_catalog,public as $$
 update public.capture_derived_files d set deleted_at=now() where d.id=any(p_file_ids) and d.id in (select f.file_id from public.capture_derived_due() f)
$$;

-- Access -------------------------------------------------------------------------------------------------------------------
alter table public.capture_analyses enable row level security;
alter table public.capture_derived_files enable row level security;
alter table public.capture_analysis_links enable row level security;
drop policy if exists capture_analyses_read on public.capture_analyses;
create policy capture_analyses_read on public.capture_analyses for select to egvox_api using ((select public.has_permission('capture.processing.manage',null)));
drop policy if exists capture_derived_files_read on public.capture_derived_files;
create policy capture_derived_files_read on public.capture_derived_files for select to egvox_api
 using ((select public.has_permission('capture.processing.manage',null)));
drop policy if exists capture_analysis_links_none on public.capture_analysis_links;
create policy capture_analysis_links_none on public.capture_analysis_links for all to egvox_api using (false) with check (false);

revoke all on public.capture_analyses,public.capture_derived_files,public.capture_analysis_links from public,anon,authenticated,egvox_api,egvox_worker,egvox_analysis;
grant select on public.capture_analyses,public.capture_derived_files to egvox_api;
revoke all on function public.capture_analysis_guard(),public.capture_derived_file_guard(),public.capture_analysis_wanted(uuid),
 public.claim_capture_analysis(uuid,integer,integer),public.capture_analysis_lease(uuid,uuid),public.extend_capture_analysis(uuid,uuid,integer),
 public.register_capture_analysis_files(uuid,uuid,jsonb),public.complete_capture_analysis(uuid,uuid,jsonb),
 public.fail_capture_analysis(uuid,uuid,boolean,text,integer),public.capture_analysis_urls(uuid,uuid,boolean),public.capture_links_to_sign(),
 public.sign_capture_link(uuid,text),public.capture_derived_check_files(uuid),public.record_capture_derived_check(uuid,boolean),
 public.capture_derived_due(uuid),public.capture_derived_deleted(uuid[])
 from public,anon,authenticated,egvox_api,egvox_worker,egvox_analysis;
grant execute on function public.claim_capture_analysis(uuid,integer,integer),public.extend_capture_analysis(uuid,uuid,integer),
 public.register_capture_analysis_files(uuid,uuid,jsonb),public.complete_capture_analysis(uuid,uuid,jsonb),
 public.fail_capture_analysis(uuid,uuid,boolean,text,integer),public.capture_analysis_urls(uuid,uuid,boolean) to egvox_analysis;
grant execute on function public.capture_links_to_sign(),public.sign_capture_link(uuid,text),public.capture_derived_check_files(uuid),
 public.record_capture_derived_check(uuid,boolean),public.capture_derived_due(uuid),public.capture_derived_deleted(uuid[]) to egvox_worker;

commit;
