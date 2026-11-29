-- EgvoX Phase 04: Freelancer Network, Capability Catalog, Portfolio Rights and Moderation.
-- Ordered/idempotent migration. Apply to hosted Supabase only under separate release authorization.
begin;

create table if not exists public.freelancer_profiles (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  public_handle text not null unique check (public_handle ~ '^[a-z0-9][a-z0-9-]{2,39}$'),
  headline text not null check (length(trim(headline)) between 5 and 160),
  biography text not null check (length(trim(biography)) between 20 and 3000),
  experience_years numeric(4,1) not null default 0 check (experience_years between 0 and 80),
  country_code char(2) not null check (country_code ~ '^[A-Z]{2}$'),
  city text not null check (length(trim(city)) between 2 and 120),
  coverage jsonb not null default '[]'::jsonb check (jsonb_typeof(coverage)='array'),
  capacity_units integer not null default 1 check (capacity_units between 1 and 100000),
  capacity_period text not null default 'week' check (capacity_period in ('day','week','month')),
  availability_status text not null default 'available' check (availability_status in ('available','limited','unavailable')),
  sla_response_hours integer not null default 48 check (sla_response_hours between 1 and 720),
  service_scope text not null check (length(trim(service_scope)) between 10 and 3000),
  exclusions text not null default '' check (length(exclusions)<=3000),
  profile_status text not null default 'draft'
    check (profile_status in ('draft','submitted','under_review','changes_requested','approved','suspended','archived')),
  review_reason text,
  reviewed_by uuid references public.profiles(id),
  reviewed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.freelancer_profile_roles (
  user_id uuid not null references public.freelancer_profiles(user_id) on delete cascade,
  role_id text not null references public.roles(id),
  role_details jsonb not null default '{}'::jsonb check (jsonb_typeof(role_details)='object'),
  qualification_status text not null default 'unverified'
    check (qualification_status in ('unverified','pending','verified','rejected')),
  updated_at timestamptz not null default now(),
  primary key(user_id,role_id),
  check (role_id in ('freelancer_contributor','freelancer_annotator','freelancer_qa_specialist'))
);

create table if not exists public.freelancer_skills (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.freelancer_profiles(user_id) on delete cascade,
  skill_code text not null check (skill_code ~ '^[a-z0-9][a-z0-9_.-]{1,79}$'),
  display_name text not null check (length(trim(display_name)) between 2 and 120),
  category text not null check (category in ('capture','annotation','quality_assurance','domain','tool','format')),
  verification_status text not null default 'unverified'
    check (verification_status in ('unverified','pending','verified','rejected')),
  evidence_reference text,
  verified_by uuid references public.profiles(id),
  verified_at timestamptz,
  created_at timestamptz not null default now(),
  unique(user_id,skill_code)
);

create table if not exists public.service_listings (
  id uuid primary key default gen_random_uuid(),
  freelancer_user_id uuid not null references public.freelancer_profiles(user_id) on delete cascade,
  slug text not null unique check (slug ~ '^[a-z0-9]+(?:-[a-z0-9]+)*$' and length(slug) between 3 and 140),
  role_id text not null references public.roles(id),
  title text not null check (length(trim(title)) between 5 and 160),
  summary text not null check (length(trim(summary)) between 20 and 500),
  description text not null check (length(trim(description)) between 30 and 5000),
  capability_tags text[] not null default '{}',
  equipment_tools text[] not null default '{}',
  qualifications text[] not null default '{}',
  technical_details jsonb not null default '{}'::jsonb check (jsonb_typeof(technical_details)='object'),
  capacity_units integer not null check (capacity_units between 1 and 100000),
  capacity_period text not null check (capacity_period in ('day','week','month')),
  availability_status text not null check (availability_status in ('available','limited','unavailable')),
  sla_response_hours integer not null check (sla_response_hours between 1 and 720),
  service_scope text not null check (length(trim(service_scope)) between 10 and 3000),
  exclusions text not null default '' check (length(exclusions)<=3000),
  status text not null default 'draft'
    check (status in ('draft','submitted','under_review','changes_requested','approved','published','suspended','archived','rejected')),
  review_reason text,
  reviewed_by uuid references public.profiles(id),
  reviewed_at timestamptz,
  published_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(id,freelancer_user_id),
  constraint service_listing_persona_fk foreign key (freelancer_user_id,role_id) references public.freelancer_profile_roles(user_id,role_id) on delete restrict,
  check (role_id in ('freelancer_contributor','freelancer_annotator','freelancer_qa_specialist'))
);
create index if not exists service_listings_public_catalog_idx
  on public.service_listings(role_id,published_at desc,id)
  where status='published';
create index if not exists service_listings_owner_idx
  on public.service_listings(freelancer_user_id,status,updated_at desc);

create table if not exists public.service_listing_skills (
  listing_id uuid not null references public.service_listings(id) on delete cascade,
  skill_id uuid not null references public.freelancer_skills(id) on delete restrict,
  created_at timestamptz not null default now(),
  primary key(listing_id,skill_id)
);

create table if not exists public.portfolio_assets (
  id uuid primary key default gen_random_uuid(),
  freelancer_user_id uuid not null references public.freelancer_profiles(user_id) on delete cascade,
  listing_id uuid not null,
  storage_path text not null unique,
  preview_storage_path text not null unique,
  original_filename text not null check (length(original_filename) between 1 and 240),
  mime_type text not null check (mime_type in ('image/jpeg','image/png','image/webp')),
  size_bytes bigint not null check (size_bytes between 1 and 8388608),
  checksum_sha256 text not null check (checksum_sha256 ~ '^[a-f0-9]{64}$'),
  ownership_basis text not null check (ownership_basis in ('created_by_uploader','licensed','authorized_agent')),
  consent_confirmed boolean not null check (consent_confirmed=true),
  license_identifier text not null check (length(trim(license_identifier)) between 2 and 160),
  permitted_purpose text[] not null check (cardinality(permitted_purpose)>0 and permitted_purpose <@ array['public_portfolio_preview']::text[]),
  redistribution_rights boolean not null default false check (redistribution_rights=false),
  ai_training_allowed boolean not null default false check (ai_training_allowed=false),
  restriction_notes text not null default '' check (length(restriction_notes)<=2000),
  rights_evidence_reference text not null check (length(trim(rights_evidence_reference)) between 3 and 500),
  data_rights_manifest jsonb not null check (jsonb_typeof(data_rights_manifest)='object'),
  anonymized boolean not null default false,
  watermark_applied boolean not null default true,
  preview_duration_seconds integer not null default 0 check (preview_duration_seconds between 0 and 30),
  consent_expires_at timestamptz,
  rights_status text not null default 'active' check (rights_status in ('active','revoked','expired','takedown')),
  moderation_status text not null default 'pending' check (moderation_status in ('pending','under_review','approved','rejected','changes_requested','suspended','archived')),
  moderation_reason text,
  moderated_by uuid references public.profiles(id),
  moderated_at timestamptz,
  revoked_at timestamptz,
  storage_purge_pending boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint portfolio_listing_owner_fk foreign key(listing_id,freelancer_user_id) references public.service_listings(id,freelancer_user_id) on delete restrict
);
create index if not exists portfolio_assets_public_preview_idx
  on public.portfolio_assets(listing_id,created_at desc)
  where moderation_status='approved' and rights_status='active' and consent_confirmed=true;
create index if not exists portfolio_assets_owner_idx
  on public.portfolio_assets(freelancer_user_id,moderation_status,created_at desc);

create table if not exists public.freelancer_moderation_events (
  id bigint generated always as identity primary key,
  resource_type text not null check (resource_type in ('profile','listing','portfolio','skill')),
  resource_id uuid not null,
  freelancer_user_id uuid not null references public.profiles(id) on delete cascade,
  previous_status text,
  new_status text not null,
  decision text not null check (decision in ('profile.updated','created','submitted','start_review','skill.verified','skill.rejected','skill.revision_requested','qualification.verified','qualification.rejected','qualification.revision_requested','approve','publish','reject','request_revision','restore','suspend','approved','published','rejected','changes_requested','suspended','restored','archived','consent_revoked','takedown')),
  reason text,
  moderator_user_id uuid references public.profiles(id),
  request_id text default nullif(current_setting('egvox.request_id',true),''),
  created_at timestamptz not null default now()
);
create index if not exists freelancer_moderation_events_resource_idx
  on public.freelancer_moderation_events(resource_type,resource_id,created_at desc);

-- No commercial fields exist in service_listings. Write DTOs use extra=forbid as a second boundary.
insert into public.permissions(id,description) values
 ('freelancer.profile.read','Read own freelancer profile'),
 ('freelancer.profile.write','Create and update own freelancer profile'),
 ('freelancer.listing.read','Read own capability listings'),
 ('freelancer.listing.write','Create and update own capability listings'),
 ('freelancer.listing.submit','Submit own capability listings for moderation'),
 ('freelancer.portfolio.manage','Manage own rights-controlled portfolio previews'),
 ('freelancer.moderation.read','Read freelancer moderation queues'),
 ('freelancer.moderation.decide','Review freelancer profiles, listings and portfolio rights')
on conflict(id) do update set description=excluded.description;

insert into public.role_permissions(role_id,permission_id)
select r.id,p.id
from public.roles r
cross join public.permissions p
where r.id in ('freelancer_contributor','freelancer_annotator','freelancer_qa_specialist')
and p.id in ('freelancer.profile.read','freelancer.profile.write','freelancer.listing.read',
 'freelancer.listing.write','freelancer.listing.submit','freelancer.portfolio.manage')
on conflict do nothing;

insert into public.role_permissions(role_id,permission_id)
select r.id,p.id
from public.roles r
cross join public.permissions p
where r.id in ('super_admin','trust_safety','compliance_officer')
and p.id in ('freelancer.moderation.read','freelancer.moderation.decide')
on conflict do nothing;

alter table public.freelancer_profiles enable row level security;
alter table public.freelancer_profile_roles enable row level security;
alter table public.freelancer_skills enable row level security;
alter table public.service_listings enable row level security;
alter table public.service_listing_skills enable row level security;
alter table public.portfolio_assets enable row level security;
alter table public.freelancer_moderation_events enable row level security;

drop policy if exists freelancer_profiles_api_select on public.freelancer_profiles;
create policy freelancer_profiles_api_select on public.freelancer_profiles for select to egvox_api
 using (user_id=auth.uid() or profile_status='approved' or public.has_permission('freelancer.moderation.read',null));
drop policy if exists freelancer_profiles_api_insert on public.freelancer_profiles;
create policy freelancer_profiles_api_insert on public.freelancer_profiles for insert to egvox_api
 with check (user_id=auth.uid() and public.has_permission('freelancer.profile.write',null));
drop policy if exists freelancer_profiles_api_update on public.freelancer_profiles;
create policy freelancer_profiles_api_update on public.freelancer_profiles for update to egvox_api
 using ((user_id=auth.uid() and public.has_permission('freelancer.profile.write',null)) or public.has_permission('freelancer.moderation.decide',null))
 with check ((user_id=auth.uid() and public.has_permission('freelancer.profile.write',null)) or public.has_permission('freelancer.moderation.decide',null));

drop policy if exists freelancer_profile_roles_api_all on public.freelancer_profile_roles;
create policy freelancer_profile_roles_api_all on public.freelancer_profile_roles for all to egvox_api
 using (user_id=auth.uid() or (
   exists(select 1 from public.service_listings l
     join public.freelancer_profiles p on p.user_id=l.freelancer_user_id and p.profile_status='approved'
     where l.freelancer_user_id=freelancer_profile_roles.user_id
       and l.role_id=freelancer_profile_roles.role_id and l.status='published')
 ) or public.has_permission('freelancer.moderation.read',null))
 with check ((user_id=auth.uid() and public.has_permission('freelancer.profile.write',null)) or public.has_permission('freelancer.moderation.decide',null));

drop policy if exists freelancer_skills_api_all on public.freelancer_skills;
create policy freelancer_skills_api_all on public.freelancer_skills for all to egvox_api
 using (user_id=auth.uid() or (
   verification_status='verified' and exists(
     select 1 from public.service_listing_skills ls
     join public.service_listings l on l.id=ls.listing_id and l.status='published'
     join public.freelancer_profiles p on p.user_id=l.freelancer_user_id and p.profile_status='approved'
     where ls.skill_id=freelancer_skills.id
   )
 ) or public.has_permission('freelancer.moderation.read',null))
 with check ((user_id=auth.uid() and public.has_permission('freelancer.profile.write',null)) or public.has_permission('freelancer.moderation.decide',null));

drop policy if exists service_listings_api_select on public.service_listings;
create policy service_listings_api_select on public.service_listings for select to egvox_api
 using (freelancer_user_id=auth.uid() or (status='published' and exists(select 1 from public.freelancer_profiles p where p.user_id=service_listings.freelancer_user_id and p.profile_status='approved')) or public.has_permission('freelancer.moderation.read',null));
drop policy if exists service_listings_api_insert on public.service_listings;
create policy service_listings_api_insert on public.service_listings for insert to egvox_api
 with check (freelancer_user_id=auth.uid() and public.has_permission('freelancer.listing.write',null));
drop policy if exists service_listings_api_update on public.service_listings;
create policy service_listings_api_update on public.service_listings for update to egvox_api
 using ((freelancer_user_id=auth.uid() and public.has_permission('freelancer.listing.write',null)) or public.has_permission('freelancer.moderation.decide',null))
 with check ((freelancer_user_id=auth.uid() and public.has_permission('freelancer.listing.write',null)) or public.has_permission('freelancer.moderation.decide',null));

drop policy if exists service_listing_skills_api_all on public.service_listing_skills;
create policy service_listing_skills_api_all on public.service_listing_skills for all to egvox_api
 using (exists(select 1 from public.service_listings l where l.id=listing_id and ((l.freelancer_user_id=auth.uid() and public.has_permission('freelancer.listing.read',null)) or (l.status='published' and exists(select 1 from public.freelancer_profiles p where p.user_id=l.freelancer_user_id and p.profile_status='approved')) or public.has_permission('freelancer.moderation.read',null))))
 with check (exists(select 1 from public.service_listings l where l.id=listing_id and ((l.freelancer_user_id=auth.uid() and public.has_permission('freelancer.listing.write',null)) or public.has_permission('freelancer.moderation.decide',null))));

drop policy if exists portfolio_assets_api_select on public.portfolio_assets;
create policy portfolio_assets_api_select on public.portfolio_assets for select to egvox_api
 using (freelancer_user_id=auth.uid() or (
   moderation_status='approved' and rights_status='active' and consent_confirmed=true
   and (consent_expires_at is null or consent_expires_at>now())
   and exists(select 1 from public.service_listings l join public.freelancer_profiles p on p.user_id=l.freelancer_user_id and p.profile_status='approved' where l.id=listing_id and l.status='published')
 ) or public.has_permission('freelancer.moderation.read',null));
drop policy if exists portfolio_assets_api_insert on public.portfolio_assets;
create policy portfolio_assets_api_insert on public.portfolio_assets for insert to egvox_api
 with check (freelancer_user_id=auth.uid() and public.has_permission('freelancer.portfolio.manage',null));
drop policy if exists portfolio_assets_api_update on public.portfolio_assets;
create policy portfolio_assets_api_update on public.portfolio_assets for update to egvox_api
 using ((freelancer_user_id=auth.uid() and public.has_permission('freelancer.portfolio.manage',null)) or public.has_permission('freelancer.moderation.decide',null))
 with check ((freelancer_user_id=auth.uid() and public.has_permission('freelancer.portfolio.manage',null)) or public.has_permission('freelancer.moderation.decide',null));

drop policy if exists freelancer_moderation_events_api_select on public.freelancer_moderation_events;
create policy freelancer_moderation_events_api_select on public.freelancer_moderation_events for select to egvox_api
 using (freelancer_user_id=auth.uid() or public.has_permission('freelancer.moderation.read',null));
drop policy if exists freelancer_moderation_events_api_insert on public.freelancer_moderation_events;
create policy freelancer_moderation_events_api_insert on public.freelancer_moderation_events for insert to egvox_api
 with check (freelancer_user_id=auth.uid() or public.has_permission('freelancer.moderation.decide',null));

revoke all on public.freelancer_profiles,public.freelancer_profile_roles,public.freelancer_skills,
 public.service_listings,public.service_listing_skills,public.portfolio_assets,public.freelancer_moderation_events
 from public,anon,authenticated;
grant select,insert,update on public.freelancer_profiles,public.freelancer_profile_roles,public.freelancer_skills,
 public.service_listings,public.portfolio_assets to egvox_api;
grant select,insert,update,delete on public.service_listing_skills to egvox_api;
grant select,insert on public.freelancer_moderation_events to egvox_api;
grant usage,select on sequence public.freelancer_moderation_events_id_seq to egvox_api;

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('egvox-freelancer-portfolio','egvox-freelancer-portfolio',false,8388608,
 array['image/jpeg','image/png','image/webp'])
on conflict(id) do update set public=false,file_size_limit=excluded.file_size_limit,allowed_mime_types=excluded.allowed_mime_types;

-- Portfolio is backend-only. No anon/authenticated Storage object policy is created.
commit;
