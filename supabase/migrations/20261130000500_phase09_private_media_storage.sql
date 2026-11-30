-- EgvoX Phase 09: private media submission and storage. Private upload sessions bound to funded Work Orders,
-- resumable (TUS) upload into a private quarantine bucket with short-lived signed upload tokens, file registry with
-- immutable versions, SHA-256 verification, technical metadata, malware-scan gate (fail closed), access grants,
-- short-lived download authorization, append-only access events and retention. Ordered and idempotent.
-- Raw video is never public: the bucket is private, browser roles have no table or storage access, and every
-- signed URL is issued by FastAPI after authorization.
begin;

-- 1. Permissions ---------------------------------------------------------------------------------------------------
insert into public.permissions(id,description) values
 ('media.upload','Upload private media for own funded Work Orders'),
 ('media.vendor.read','Read media registry and authorized media of own organization Work Orders'),
 ('media.review','Review quarantined media and access it for QA under an audited grant'),
 ('media.admin','Manage media access grants, retention and break-glass access')
on conflict(id) do update set description=excluded.description;
insert into public.role_permissions(role_id,permission_id)
select r.id,p.id from public.roles r cross join public.permissions p
where (r.id in ('freelancer_contributor','freelancer_annotator','freelancer_qa_specialist') and p.id='media.upload')
   or (r.id in ('vendor_owner','vendor_admin','vendor_project_manager') and p.id='media.vendor.read')
   or (r.id in ('data_operations','qa_reviewer') and p.id='media.review')
   or (r.id in ('super_admin','compliance_officer') and p.id in ('media.review','media.admin'))
   or (r.id='data_operations' and p.id='media.admin')
on conflict do nothing;

-- 2. Private bucket (quarantine/raw zone). No browser policies: only server-issued signed tokens can write or read.
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('media-raw-private','media-raw-private',false,5368709120,array['video/mp4','video/quicktime','video/x-matroska','video/webm'])
on conflict(id) do update set public=false,file_size_limit=excluded.file_size_limit,allowed_mime_types=excluded.allowed_mime_types;
do $$ begin
 if exists(select 1 from storage.buckets where id='media-raw-private' and public) then
   raise exception 'media-raw-private must be private';
 end if;
end $$;

-- 3. Upload sessions -----------------------------------------------------------------------------------------------
create table if not exists public.media_upload_sessions (
 id uuid primary key default gen_random_uuid(),
 work_order_id uuid not null references public.work_orders(id) on delete restrict,
 uploader_user_id uuid not null references public.profiles(id) on delete restrict,
 media_file_id uuid,
 status text not null default 'created' check(status in ('created','uploading','uploaded','registered','expired','canceled','failed')),
 original_filename text not null check(length(original_filename) between 1 and 200 and original_filename !~ '[/\\\x00-\x1f]'),
 declared_mime text not null check(declared_mime in ('video/mp4','video/quicktime','video/x-matroska','video/webm')),
 declared_size_bytes bigint not null check(declared_size_bytes between 1 and 5368709120),
 declared_sha256 text not null check(declared_sha256 ~ '^[0-9a-f]{64}$'),
 bucket text not null default 'media-raw-private' check(bucket='media-raw-private'),
 object_key text not null unique check(object_key ~ '^wo/[0-9a-f-]{36}/[0-9a-f-]{36}/[0-9a-f-]{36}\.(mp4|mov|mkv|webm)$'),
 idempotency_key_hash text not null unique check(idempotency_key_hash ~ '^[0-9a-f]{64}$'),
 failure_reason text check(failure_reason is null or length(failure_reason)<=300),
 expires_at timestamptz not null,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 completed_at timestamptz,
 check(expires_at > created_at)
);
create index if not exists media_upload_sessions_wo_idx on public.media_upload_sessions(work_order_id,created_at desc);
create index if not exists media_upload_sessions_uploader_idx on public.media_upload_sessions(uploader_user_id,status,created_at desc);

-- 4. File registry and immutable versions ---------------------------------------------------------------------------
create table if not exists public.media_files (
 id uuid primary key default gen_random_uuid(),
 work_order_id uuid not null references public.work_orders(id) on delete restrict,
 organization_id uuid not null references public.organizations(id) on delete restrict,
 freelancer_user_id uuid not null references public.profiles(id) on delete restrict,
 title text not null check(length(title) between 1 and 200),
 current_version integer not null default 0 check(current_version between 0 and 100),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now()
);
create index if not exists media_files_wo_idx on public.media_files(work_order_id,created_at desc);
create index if not exists media_files_org_idx on public.media_files(organization_id,created_at desc);
do $$ begin
 if not exists(select 1 from pg_constraint where conname='media_upload_sessions_media_file_fk') then
   alter table public.media_upload_sessions add constraint media_upload_sessions_media_file_fk
     foreign key(media_file_id) references public.media_files(id) on delete restrict;
 end if;
end $$;

create table if not exists public.media_file_versions (
 id uuid primary key default gen_random_uuid(),
 media_file_id uuid not null references public.media_files(id) on delete restrict,
 version integer not null check(version between 1 and 100),
 upload_session_id uuid not null unique references public.media_upload_sessions(id) on delete restrict,
 bucket text not null check(bucket='media-raw-private'),
 object_key text not null unique,
 original_filename text not null,
 size_bytes bigint not null check(size_bytes>0),
 declared_sha256 text not null check(declared_sha256 ~ '^[0-9a-f]{64}$'),
 sha256 text check(sha256 is null or sha256 ~ '^[0-9a-f]{64}$'),
 mime_type text,
 container text,
 video_codec text,
 audio_codec text,
 duration_ms bigint check(duration_ms is null or duration_ms>=0),
 width integer check(width is null or width>0),
 height integer check(height is null or height>0),
 frame_rate numeric(8,3),
 status text not null default 'uploaded' check(status in ('uploaded','quarantined','technical_validation','human_review','accepted','rework_required','rejected','delivered','retained','expired','deleted')),
 status_reason text check(status_reason is null or length(status_reason)<=500),
 scan_result text not null default 'pending' check(scan_result in ('pending','clean','infected','unavailable','error')),
 uploaded_by uuid not null references public.profiles(id) on delete restrict,
 uploaded_at timestamptz not null default now(),
 validated_at timestamptz,
 retention_until timestamptz,
 deleted_at timestamptz,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 unique(media_file_id,version),
 check((status='deleted')=(deleted_at is not null)),
 check(status not in ('human_review','accepted','delivered','retained') or (sha256 is not null and sha256=declared_sha256 and scan_result='clean'))
);
create index if not exists media_file_versions_status_idx on public.media_file_versions(status,updated_at);
create index if not exists media_file_versions_retention_idx on public.media_file_versions(retention_until) where retention_until is not null and deleted_at is null;

create or replace function public.media_version_guard() returns trigger language plpgsql set search_path=public as $$
declare allowed boolean;
begin
 if tg_op='DELETE' then raise exception 'media versions are immutable' using errcode='55000'; end if;
 if new.media_file_id<>old.media_file_id or new.version<>old.version or new.upload_session_id<>old.upload_session_id
   or new.bucket<>old.bucket or new.object_key<>old.object_key or new.original_filename<>old.original_filename
   or new.size_bytes<>old.size_bytes or new.declared_sha256<>old.declared_sha256 or new.uploaded_by<>old.uploaded_by
   or new.uploaded_at<>old.uploaded_at or new.created_at<>old.created_at then
   raise exception 'media version identity is immutable' using errcode='55000';
 end if;
 -- Technical metadata is recorded once by validation and never rewritten.
 if (old.sha256 is not null and new.sha256 is distinct from old.sha256)
   or (old.mime_type is not null and new.mime_type is distinct from old.mime_type)
   or (old.duration_ms is not null and new.duration_ms is distinct from old.duration_ms)
   or (old.video_codec is not null and new.video_codec is distinct from old.video_codec) then
   raise exception 'media technical metadata is immutable once recorded' using errcode='55000';
 end if;
 if new.status<>old.status then
   allowed := case old.status
     when 'uploaded' then new.status in ('quarantined','rejected')
     when 'quarantined' then new.status in ('technical_validation','rejected','expired')
     when 'technical_validation' then new.status in ('human_review','quarantined','rejected')
     when 'human_review' then new.status in ('accepted','rework_required','rejected','quarantined')
     when 'accepted' then new.status in ('delivered','retained')
     when 'delivered' then new.status in ('retained')
     when 'rework_required' then new.status in ('expired','deleted')
     when 'rejected' then new.status in ('expired','deleted')
     when 'retained' then new.status in ('expired')
     when 'expired' then new.status in ('deleted')
     else false end;
   if not allowed then raise exception 'invalid media status transition % -> %',old.status,new.status using errcode='23514'; end if;
 end if;
 new.updated_at := now();
 return new;
end $$;
drop trigger if exists media_file_versions_guard on public.media_file_versions;
create trigger media_file_versions_guard before update or delete on public.media_file_versions
 for each row execute function public.media_version_guard();

-- 5. Technical validation results (append-only) ---------------------------------------------------------------------
create table if not exists public.media_validation_results (
 id uuid primary key default gen_random_uuid(),
 version_id uuid not null references public.media_file_versions(id) on delete restrict,
 check_name text not null check(check_name in ('object_present','size','checksum','signature','probe','duration','codec','malware_scan')),
 outcome text not null check(outcome in ('pass','fail','unavailable','error')),
 details jsonb not null default '{}'::jsonb check(jsonb_typeof(details)='object'),
 created_at timestamptz not null default now()
);
create index if not exists media_validation_results_version_idx on public.media_validation_results(version_id,created_at);

-- 6. Access grants and access events ---------------------------------------------------------------------------------
create table if not exists public.media_access_grants (
 id uuid primary key default gen_random_uuid(),
 version_id uuid not null references public.media_file_versions(id) on delete restrict,
 grantee_user_id uuid not null references public.profiles(id) on delete restrict,
 purpose text not null check(purpose in ('qa_review','vendor_review','delivery','break_glass')),
 reason text not null check(length(reason) between 5 and 500),
 granted_by uuid not null references public.profiles(id) on delete restrict,
 expires_at timestamptz not null,
 revoked_at timestamptz,
 revoked_by uuid references public.profiles(id),
 created_at timestamptz not null default now(),
 check(expires_at > created_at and expires_at <= created_at + interval '30 days'),
 check((revoked_at is null)=(revoked_by is null))
);
create index if not exists media_access_grants_lookup_idx on public.media_access_grants(version_id,grantee_user_id) where revoked_at is null;

create table if not exists public.media_access_events (
 id uuid primary key default gen_random_uuid(),
 version_id uuid references public.media_file_versions(id) on delete restrict,
 upload_session_id uuid references public.media_upload_sessions(id) on delete restrict,
 actor_user_id uuid references public.profiles(id),
 action text not null check(action in ('upload_authorized','upload_completed','upload_canceled','download_authorized','download_denied','grant_created','grant_revoked','retention_set','purged','validated')),
 purpose text,
 details jsonb not null default '{}'::jsonb check(jsonb_typeof(details)='object'),
 created_at timestamptz not null default now(),
 check(version_id is not null or upload_session_id is not null)
);
create index if not exists media_access_events_version_idx on public.media_access_events(version_id,created_at desc);

create or replace function public.media_append_only() returns trigger language plpgsql set search_path=public as $$
begin raise exception '% is append-only',tg_table_name using errcode='55000'; end $$;
drop trigger if exists media_validation_results_append_only on public.media_validation_results;
create trigger media_validation_results_append_only before update or delete on public.media_validation_results
 for each row execute function public.media_append_only();
drop trigger if exists media_access_events_append_only on public.media_access_events;
create trigger media_access_events_append_only before update or delete on public.media_access_events
 for each row execute function public.media_append_only();

-- 7. Processing jobs (durable, leased, idempotent) --------------------------------------------------------------------
create table if not exists public.media_processing_jobs (
 id uuid primary key default gen_random_uuid(),
 job_type text not null check(job_type in ('validate','purge')),
 version_id uuid references public.media_file_versions(id) on delete restrict,
 upload_session_id uuid references public.media_upload_sessions(id) on delete restrict,
 idempotency_key text not null unique check(length(idempotency_key) between 8 and 240),
 status text not null default 'queued' check(status in ('queued','running','retry','succeeded','dead_letter','cancelled')),
 attempt_count integer not null default 0 check(attempt_count>=0),
 max_attempts integer not null default 6 check(max_attempts between 1 and 20),
 available_at timestamptz not null default now(),
 lease_owner uuid,
 lease_expires_at timestamptz,
 last_error text check(last_error is null or length(last_error)<=1000),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 completed_at timestamptz,
 check((status='running')=(lease_owner is not null and lease_expires_at is not null)),
 check(version_id is not null or upload_session_id is not null)
);
create index if not exists media_processing_jobs_claim_idx on public.media_processing_jobs(status,available_at,created_at);

-- 8. Row level security ------------------------------------------------------------------------------------------------
alter table public.media_upload_sessions enable row level security;
alter table public.media_files enable row level security;
alter table public.media_file_versions enable row level security;
alter table public.media_validation_results enable row level security;
alter table public.media_access_grants enable row level security;
alter table public.media_access_events enable row level security;
alter table public.media_processing_jobs enable row level security;

create or replace function public.media_file_visible(p_media_file_id uuid) returns boolean language sql stable security definer set search_path=public as $$
 select exists(select 1 from public.media_files f where f.id=p_media_file_id and (
   f.freelancer_user_id=auth.uid() or public.has_permission('media.vendor.read',f.organization_id) or public.has_permission('media.review')))
$$;
revoke all on function public.media_file_visible(uuid) from public,anon,authenticated;
revoke all on function public.media_version_guard(),public.media_append_only() from public,anon,authenticated;
grant execute on function public.media_file_visible(uuid) to egvox_api;

drop policy if exists media_sessions_read on public.media_upload_sessions;
create policy media_sessions_read on public.media_upload_sessions for select to egvox_api
 using (uploader_user_id=auth.uid() or public.has_permission('media.review'));
drop policy if exists media_sessions_insert on public.media_upload_sessions;
create policy media_sessions_insert on public.media_upload_sessions for insert to egvox_api
 with check (uploader_user_id=auth.uid() and exists(select 1 from public.work_orders w where w.id=work_order_id
   and w.freelancer_user_id=auth.uid() and w.status in ('funding_confirmed','active')));
drop policy if exists media_sessions_update on public.media_upload_sessions;
create policy media_sessions_update on public.media_upload_sessions for update to egvox_api
 using (uploader_user_id=auth.uid()) with check (uploader_user_id=auth.uid());

drop policy if exists media_files_read on public.media_files;
create policy media_files_read on public.media_files for select to egvox_api
 using (freelancer_user_id=auth.uid() or public.has_permission('media.vendor.read',organization_id) or public.has_permission('media.review'));
drop policy if exists media_files_insert on public.media_files;
create policy media_files_insert on public.media_files for insert to egvox_api
 with check (freelancer_user_id=auth.uid() and exists(select 1 from public.work_orders w where w.id=work_order_id
   and w.freelancer_user_id=auth.uid() and w.organization_id=media_files.organization_id and w.status in ('funding_confirmed','active')));
drop policy if exists media_files_update on public.media_files;
create policy media_files_update on public.media_files for update to egvox_api
 using (freelancer_user_id=auth.uid()) with check (freelancer_user_id=auth.uid());

drop policy if exists media_versions_read on public.media_file_versions;
create policy media_versions_read on public.media_file_versions for select to egvox_api using (public.media_file_visible(media_file_id));
drop policy if exists media_versions_insert on public.media_file_versions;
create policy media_versions_insert on public.media_file_versions for insert to egvox_api
 with check (uploaded_by=auth.uid() and exists(select 1 from public.media_files f where f.id=media_file_id and f.freelancer_user_id=auth.uid()));
drop policy if exists media_versions_review_update on public.media_file_versions;
create policy media_versions_review_update on public.media_file_versions for update to egvox_api
 using (public.has_permission('media.admin')) with check (public.has_permission('media.admin'));

drop policy if exists media_validation_read on public.media_validation_results;
create policy media_validation_read on public.media_validation_results for select to egvox_api
 using (exists(select 1 from public.media_file_versions v where v.id=version_id and public.media_file_visible(v.media_file_id)));

drop policy if exists media_grants_read on public.media_access_grants;
create policy media_grants_read on public.media_access_grants for select to egvox_api
 using (grantee_user_id=auth.uid() or public.has_permission('media.admin'));
drop policy if exists media_grants_insert on public.media_access_grants;
create policy media_grants_insert on public.media_access_grants for insert to egvox_api
 with check (granted_by=auth.uid() and public.has_permission('media.admin'));
drop policy if exists media_grants_update on public.media_access_grants;
create policy media_grants_update on public.media_access_grants for update to egvox_api
 using (public.has_permission('media.admin')) with check (public.has_permission('media.admin'));

drop policy if exists media_events_read on public.media_access_events;
create policy media_events_read on public.media_access_events for select to egvox_api
 using (actor_user_id=auth.uid() or public.has_permission('media.admin'));
drop policy if exists media_events_insert on public.media_access_events;
create policy media_events_insert on public.media_access_events for insert to egvox_api
 with check (actor_user_id=auth.uid());

drop policy if exists media_jobs_enqueue on public.media_processing_jobs;
create policy media_jobs_enqueue on public.media_processing_jobs for insert to egvox_api
 with check (status='queued' and (
   (version_id is not null and exists(select 1 from public.media_file_versions v where v.id=version_id and v.uploaded_by=auth.uid()))
   or (upload_session_id is not null and exists(select 1 from public.media_upload_sessions s where s.id=upload_session_id and s.uploader_user_id=auth.uid()))
   or public.has_permission('media.admin')));

drop policy if exists media_jobs_read on public.media_processing_jobs;
create policy media_jobs_read on public.media_processing_jobs for select to egvox_api using (
 (version_id is not null and exists(select 1 from public.media_file_versions v where v.id=version_id and v.uploaded_by=auth.uid()))
 or (upload_session_id is not null and exists(select 1 from public.media_upload_sessions s where s.id=upload_session_id and s.uploader_user_id=auth.uid()))
 or public.has_permission('media.admin'));

-- Worker role: validation, retention and purge (no JWT context; RLS policies scoped to the worker role).
do $$ declare t text; begin
 foreach t in array array['media_upload_sessions','media_files','media_file_versions','media_validation_results','media_access_events','media_processing_jobs'] loop
   execute format('drop policy if exists %I on public.%I', t||'_worker_all', t);
   execute format('create policy %I on public.%I for all to egvox_worker using (true) with check (true)', t||'_worker_all', t);
 end loop;
end $$;

-- 9. Grants (no browser roles; no DELETE anywhere) ---------------------------------------------------------------------
revoke all on public.media_upload_sessions,public.media_files,public.media_file_versions,public.media_validation_results,
 public.media_access_grants,public.media_access_events,public.media_processing_jobs from anon,authenticated;
grant select,insert,update on public.media_upload_sessions,public.media_files,public.media_file_versions,public.media_access_grants to egvox_api;
grant select on public.media_validation_results to egvox_api;
grant select,insert on public.media_access_events to egvox_api;
grant select,insert on public.media_processing_jobs to egvox_api;
grant select,insert,update on public.media_upload_sessions,public.media_files,public.media_file_versions,public.media_processing_jobs to egvox_worker;
grant select,insert on public.media_validation_results,public.media_access_events to egvox_worker;
grant select on public.work_orders to egvox_worker;

commit;
