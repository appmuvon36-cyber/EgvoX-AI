-- EgvoX Phase 04 continuation: private video previews, rights evidence vault and durable lifecycle workers.
-- Ordered, idempotent schema change. Never apply to hosted Supabase without separate release authorization.
begin;

do $$
begin
  if not exists(select 1 from pg_roles where rolname='egvox_worker') then
    create role egvox_worker nologin nosuperuser nocreatedb nocreaterole noinherit noreplication;
  end if;
  if exists(select 1 from pg_roles where rolname='egvox_worker' and (rolcanlogin or rolsuper or rolbypassrls)) then
    raise exception 'egvox_worker must remain NOLOGIN, non-superuser and subject to RLS';
  end if;
end;
$$;
grant egvox_worker to postgres;

alter table public.portfolio_assets
  add column if not exists media_kind text not null default 'image',
  add column if not exists media_processing_status text not null default 'ready',
  add column if not exists media_version integer not null default 1,
  add column if not exists preview_mime_type text not null default 'image/webp',
  add column if not exists thumbnail_storage_path text,
  add column if not exists media_duration_seconds numeric(8,2),
  add column if not exists media_width integer,
  add column if not exists media_height integer,
  add column if not exists media_video_codec text,
  add column if not exists media_audio_codec text,
  add column if not exists media_error text,
  add column if not exists media_processed_at timestamptz,
  add column if not exists quarantined_at timestamptz,
  add column if not exists retention_until timestamptz not null default (now()+interval '30 days'),
  add column if not exists preview_expires_at timestamptz,
  add column if not exists scheduled_takedown_at timestamptz,
  add column if not exists legal_hold boolean not null default false,
  add column if not exists ownership_confirmed boolean not null default false,
  add column if not exists permission_to_publish_preview boolean not null default false,
  add column if not exists permission_to_redistribute boolean not null default false,
  add column if not exists permission_for_commercial_use boolean not null default false,
  add column if not exists rights_evidence_document_id uuid;

alter table public.portfolio_assets drop constraint if exists portfolio_assets_mime_type_check;
alter table public.portfolio_assets add constraint portfolio_assets_mime_type_check
  check (mime_type in ('image/jpeg','image/png','image/webp','video/mp4','video/quicktime','video/webm'));
alter table public.portfolio_assets drop constraint if exists portfolio_assets_size_bytes_check;
alter table public.portfolio_assets add constraint portfolio_assets_size_bytes_check
  check (size_bytes between 1 and 104857600);
alter table public.portfolio_assets drop constraint if exists portfolio_assets_media_kind_check;
alter table public.portfolio_assets add constraint portfolio_assets_media_kind_check
  check (media_kind in ('image','video'));
alter table public.portfolio_assets drop constraint if exists portfolio_assets_processing_status_check;
alter table public.portfolio_assets add constraint portfolio_assets_processing_status_check
  check (media_processing_status in ('quarantined','queued','processing','ready','failed','expired'));
alter table public.portfolio_assets drop constraint if exists portfolio_assets_preview_mime_type_check;
alter table public.portfolio_assets add constraint portfolio_assets_preview_mime_type_check
  check (preview_mime_type in ('image/webp','video/mp4'));
alter table public.portfolio_assets drop constraint if exists portfolio_assets_media_version_check;
alter table public.portfolio_assets add constraint portfolio_assets_media_version_check
  check (media_version between 1 and 1000);
alter table public.portfolio_assets drop constraint if exists portfolio_assets_media_dimensions_check;
alter table public.portfolio_assets add constraint portfolio_assets_media_dimensions_check
  check ((media_width is null or media_width between 1 and 7680) and (media_height is null or media_height between 1 and 4320));
alter table public.portfolio_assets drop constraint if exists portfolio_assets_media_duration_check;
alter table public.portfolio_assets add constraint portfolio_assets_media_duration_check
  check (media_duration_seconds is null or media_duration_seconds between 0 and 600);
alter table public.portfolio_assets drop constraint if exists portfolio_assets_preview_permission_check;
alter table public.portfolio_assets add constraint portfolio_assets_preview_permission_check
  check (not permission_to_publish_preview or (ownership_confirmed and consent_confirmed));
do $phase04$
begin
  if not exists(select 1 from pg_constraint where conname='portfolio_assets_id_owner_unique') then
    alter table public.portfolio_assets add constraint portfolio_assets_id_owner_unique unique(id,freelancer_user_id);
  end if;
end;
$phase04$;

create table if not exists public.rights_evidence_documents (
  id uuid primary key default gen_random_uuid(),
  freelancer_user_id uuid not null references public.freelancer_profiles(user_id) on delete restrict,
  evidence_type text not null check (evidence_type in ('ownership','consent','license','release','authorization','other')),
  document_version integer not null check (document_version between 1 and 1000),
  storage_path text not null unique,
  original_filename text not null check (length(original_filename) between 1 and 240),
  mime_type text not null check (mime_type in ('application/pdf','image/jpeg','image/png')),
  size_bytes bigint not null check (size_bytes between 1 and 10485760),
  checksum_sha256 text not null check (checksum_sha256 ~ '^[a-f0-9]{64}$'),
  document_status text not null default 'pending' check (document_status in ('pending','under_review','approved','rejected','revoked','expired')),
  reviewer_reason text,
  reviewed_by uuid references public.profiles(id),
  reviewed_at timestamptz,
  expires_at timestamptz,
  revoked_at timestamptz,
  retention_until timestamptz not null default (now()+interval '365 days'),
  legal_hold boolean not null default false,
  purged_at timestamptz,
  uploaded_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint rights_evidence_version_unique unique(freelancer_user_id,evidence_type,document_version)
);
alter table public.portfolio_assets drop constraint if exists portfolio_assets_rights_evidence_document_fk;
alter table public.portfolio_assets add constraint portfolio_assets_rights_evidence_document_fk
  foreign key(rights_evidence_document_id) references public.rights_evidence_documents(id) on delete restrict
  deferrable initially deferred;

create unique index if not exists portfolio_assets_evidence_document_unique
  on public.portfolio_assets(rights_evidence_document_id) where rights_evidence_document_id is not null;
create index if not exists rights_evidence_owner_idx
  on public.rights_evidence_documents(freelancer_user_id,evidence_type,document_version desc);
create index if not exists rights_evidence_expiry_idx
  on public.rights_evidence_documents(expires_at) where document_status in ('pending','under_review','approved');

create table if not exists public.portfolio_lifecycle_jobs (
  id uuid primary key default gen_random_uuid(),
  job_type text not null check (job_type in ('video_transcode','consent_expiry','portfolio_expiry','evidence_expiry','storage_purge','storage_reconcile')),
  resource_type text not null check (resource_type in ('portfolio_asset','rights_evidence_document','system')),
  resource_id uuid,
  idempotency_key text not null unique check (length(idempotency_key) between 8 and 240),
  payload jsonb not null default '{}'::jsonb check (jsonb_typeof(payload)='object'),
  status text not null default 'queued' check (status in ('queued','running','retry','succeeded','dead_letter','cancelled')),
  attempt_count integer not null default 0 check (attempt_count>=0),
  max_attempts integer not null default 8 check (max_attempts between 1 and 20),
  available_at timestamptz not null default now(),
  lease_owner uuid,
  lease_expires_at timestamptz,
  last_error text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  completed_at timestamptz,
  constraint portfolio_lifecycle_job_lease_check check ((status='running')=(lease_owner is not null and lease_expires_at is not null))
);
create index if not exists portfolio_lifecycle_jobs_claim_idx
  on public.portfolio_lifecycle_jobs(status,available_at,created_at)
  where status in ('queued','retry','running');
create index if not exists portfolio_lifecycle_jobs_resource_idx
  on public.portfolio_lifecycle_jobs(resource_type,resource_id,job_type);

create table if not exists public.portfolio_lifecycle_events (
  id bigint generated always as identity primary key,
  job_id uuid references public.portfolio_lifecycle_jobs(id) on delete set null,
  resource_type text not null check (resource_type in ('portfolio_asset','rights_evidence_document','system')),
  resource_id uuid,
  event_type text not null,
  details jsonb not null default '{}'::jsonb check (jsonb_typeof(details)='object'),
  created_at timestamptz not null default now()
);
create index if not exists portfolio_lifecycle_events_resource_idx
  on public.portfolio_lifecycle_events(resource_type,resource_id,created_at desc);

alter table public.rights_evidence_documents enable row level security;
alter table public.portfolio_lifecycle_jobs enable row level security;
alter table public.portfolio_lifecycle_events enable row level security;

drop policy if exists rights_evidence_api_select on public.rights_evidence_documents;
create policy rights_evidence_api_select on public.rights_evidence_documents for select to egvox_api
 using (freelancer_user_id=auth.uid()
   or public.has_permission('freelancer.moderation.read',null)
   or (document_status='approved' and revoked_at is null and purged_at is null
     and (expires_at is null or expires_at>now())));
drop policy if exists rights_evidence_api_insert on public.rights_evidence_documents;
create policy rights_evidence_api_insert on public.rights_evidence_documents for insert to egvox_api
 with check (freelancer_user_id=auth.uid() and uploaded_by=auth.uid());
drop policy if exists rights_evidence_api_update on public.rights_evidence_documents;
create policy rights_evidence_api_update on public.rights_evidence_documents for update to egvox_api
 using (public.has_permission('freelancer.moderation.decide',null) or freelancer_user_id=auth.uid())
 with check (public.has_permission('freelancer.moderation.decide',null) or
   (freelancer_user_id=auth.uid() and document_status in ('pending','revoked')));

drop policy if exists rights_evidence_worker_all on public.rights_evidence_documents;
create policy rights_evidence_worker_all on public.rights_evidence_documents for all to egvox_worker
 using (true) with check (true);
drop policy if exists portfolio_jobs_api_insert on public.portfolio_lifecycle_jobs;
create policy portfolio_jobs_api_insert on public.portfolio_lifecycle_jobs for insert to egvox_api
 with check (
   (job_type in ('video_transcode','portfolio_expiry') and resource_type='portfolio_asset'
     and (public.has_permission('freelancer.portfolio.manage',null) or public.has_permission('freelancer.moderation.decide',null))
     and exists(select 1 from public.portfolio_assets a where a.id=resource_id
       and (a.freelancer_user_id=auth.uid() or public.has_permission('freelancer.moderation.decide',null))))
   or (job_type='storage_purge' and resource_type='portfolio_asset'
     and public.has_permission('freelancer.portfolio.manage',null)
     and exists(select 1 from public.portfolio_assets a where a.id=resource_id
       and a.freelancer_user_id=auth.uid() and a.rights_status='revoked' and a.storage_purge_pending))
   or (public.has_permission('freelancer.moderation.decide',null)
       and job_type in ('video_transcode','consent_expiry','portfolio_expiry','evidence_expiry','storage_purge','storage_reconcile')
       and resource_type in ('portfolio_asset','rights_evidence_document','system'))
 );
drop policy if exists portfolio_jobs_api_select on public.portfolio_lifecycle_jobs;
create policy portfolio_jobs_api_select on public.portfolio_lifecycle_jobs for select to egvox_api
 using (public.has_permission('freelancer.moderation.read',null));

drop policy if exists portfolio_jobs_worker_all on public.portfolio_lifecycle_jobs;
create policy portfolio_jobs_worker_all on public.portfolio_lifecycle_jobs for all to egvox_worker
 using (true) with check (true);
drop policy if exists portfolio_events_worker_all on public.portfolio_lifecycle_events;
create policy portfolio_events_worker_all on public.portfolio_lifecycle_events for all to egvox_worker
 using (true) with check (true);
drop policy if exists portfolio_events_api_select on public.portfolio_lifecycle_events;
create policy portfolio_events_api_select on public.portfolio_lifecycle_events for select to egvox_api
 using (public.has_permission('freelancer.moderation.read',null));
drop policy if exists portfolio_events_api_insert on public.portfolio_lifecycle_events;
create policy portfolio_events_api_insert on public.portfolio_lifecycle_events for insert to egvox_api
 with check (
   public.has_permission('freelancer.moderation.decide',null)
   or (resource_type='portfolio_asset' and exists(select 1 from public.portfolio_assets a
       where a.id=resource_id and a.freelancer_user_id=auth.uid()))
   or (resource_type='rights_evidence_document' and exists(select 1 from public.rights_evidence_documents d
       where d.id=resource_id and d.freelancer_user_id=auth.uid()))
 );

drop policy if exists portfolio_assets_api_select on public.portfolio_assets;
create policy portfolio_assets_api_select on public.portfolio_assets for select to egvox_api
 using (freelancer_user_id=auth.uid() or (
   moderation_status='approved' and rights_status='active' and media_processing_status='ready'
   and ownership_confirmed=true and permission_to_publish_preview=true and consent_confirmed=true
   and (consent_expires_at is null or consent_expires_at>now())
   and (preview_expires_at is null or preview_expires_at>now())
   and (scheduled_takedown_at is null or scheduled_takedown_at>now())
   and exists(select 1 from public.rights_evidence_documents d where d.id=rights_evidence_document_id
     and d.document_status='approved' and d.revoked_at is null and d.purged_at is null
     and (d.expires_at is null or d.expires_at>now()))
   and exists(select 1 from public.service_listings l join public.freelancer_profiles p
     on p.user_id=l.freelancer_user_id and p.profile_status='approved'
     where l.id=listing_id and l.status='published')
 ) or public.has_permission('freelancer.moderation.read',null));

drop policy if exists portfolio_assets_worker_all on public.portfolio_assets;
create policy portfolio_assets_worker_all on public.portfolio_assets for all to egvox_worker
 using (true) with check (true);
drop policy if exists service_listings_worker_select on public.service_listings;
create policy service_listings_worker_select on public.service_listings for select to egvox_worker using (true);
drop policy if exists freelancer_profiles_worker_select on public.freelancer_profiles;
create policy freelancer_profiles_worker_select on public.freelancer_profiles for select to egvox_worker using (true);

revoke all on public.rights_evidence_documents,public.portfolio_lifecycle_jobs,public.portfolio_lifecycle_events
  from public,anon,authenticated;
grant select,insert,update on public.rights_evidence_documents to egvox_api;
grant select,insert on public.portfolio_lifecycle_jobs to egvox_api;
grant usage on schema public to egvox_worker;
grant select on public.portfolio_lifecycle_events to egvox_api;
grant insert on public.portfolio_lifecycle_events to egvox_api;
grant usage,select on sequence public.portfolio_lifecycle_events_id_seq to egvox_api;

grant select,update(media_kind,media_processing_status,media_version,preview_mime_type,preview_storage_path,thumbnail_storage_path,
  media_duration_seconds,media_width,media_height,media_video_codec,media_audio_codec,media_error,media_processed_at,
  quarantined_at,retention_until,legal_hold,ownership_confirmed,permission_to_publish_preview,permission_to_redistribute,
  permission_for_commercial_use,rights_evidence_document_id,storage_purge_pending,rights_status,moderation_status,
  revoked_at,updated_at) on public.portfolio_assets to egvox_worker;
grant select on public.rights_evidence_documents,public.service_listings,public.freelancer_profiles to egvox_worker;
grant update(document_status,reviewer_reason,expires_at,revoked_at,retention_until,legal_hold,purged_at,updated_at)
  on public.rights_evidence_documents to egvox_worker;
grant select,insert,update on public.portfolio_lifecycle_jobs to egvox_worker;
grant insert on public.portfolio_lifecycle_events to egvox_worker;
grant usage,select on sequence public.portfolio_lifecycle_events_id_seq to egvox_worker;

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('egvox-freelancer-rights-evidence','egvox-freelancer-rights-evidence',false,10485760,
  array['application/pdf','image/jpeg','image/png'])
on conflict(id) do update set public=false,file_size_limit=excluded.file_size_limit,allowed_mime_types=excluded.allowed_mime_types;
update storage.buckets set file_size_limit=104857600,
  allowed_mime_types=array['image/jpeg','image/png','image/webp','video/mp4','video/quicktime','video/webm']
where id='egvox-freelancer-portfolio' and public=false;

commit;
