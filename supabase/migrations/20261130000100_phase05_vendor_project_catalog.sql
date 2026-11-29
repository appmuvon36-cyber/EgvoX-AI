-- EgvoX Phase 05: Vendor Portal, versioned Project Catalog, moderation and basic applications/invitations.
-- Ordered and idempotent. Hosted application remains a separately authorized release action.
begin;
alter table public.organizations add column if not exists verification_expires_at timestamptz, add column if not exists verification_suspended_at timestamptz, add column if not exists verification_suspension_reason text;
alter table public.organizations drop constraint if exists organizations_verification_status_check;
alter table public.organizations add constraint organizations_verification_status_check check (verification_status in ('draft','submitted','under_review','changes_requested','approved','rejected','suspended','expired'));
alter table public.verification_cases add column if not exists expires_at timestamptz, add column if not exists suspended_at timestamptz;
alter table public.verification_cases drop constraint if exists verification_cases_status_check;
alter table public.verification_cases add constraint verification_cases_status_check check (status in ('draft','submitted','under_review','changes_requested','approved','rejected','suspended','expired'));

create table if not exists public.vendor_profiles (
 organization_id uuid primary key references public.organizations(id) on delete cascade,
 business_description text not null default '' check(length(business_description)<=5000),
 operational_capabilities jsonb not null default '{}'::jsonb check(jsonb_typeof(operational_capabilities)='object'),
 authorized_representative_user_id uuid references public.profiles(id) on delete set null,
 profile_completion smallint not null default 0 check(profile_completion between 0 and 100),
 created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create table if not exists public.project_listings (
 id uuid primary key default gen_random_uuid(), organization_id uuid not null references public.organizations(id) on delete restrict,
 created_by uuid not null references public.profiles(id), slug text not null unique check(slug ~ '^[a-z0-9]+(?:-[a-z0-9]+)*$' and length(slug) between 3 and 160),
 title text not null check(length(trim(title)) between 5 and 180), summary text not null check(length(trim(summary)) between 20 and 700),
 description text not null check(length(trim(description)) between 30 and 10000), activity_category text not null check(length(trim(activity_category)) between 2 and 100),
 activity_subcategory text, collection_requirements jsonb not null default '{}'::jsonb check(jsonb_typeof(collection_requirements)='object'),
 target_quantity numeric(14,2) check(target_quantity is null or target_quantity>0), quantity_unit text not null default 'clips' check(length(quantity_unit) between 1 and 40),
 target_duration_days integer check(target_duration_days is null or target_duration_days between 1 and 3650),
 geography jsonb not null default '{}'::jsonb check(jsonb_typeof(geography)='object'),
 location_constraints jsonb not null default '{}'::jsonb check(jsonb_typeof(location_constraints)='object'),
 capture_specification jsonb not null default '{}'::jsonb check(jsonb_typeof(capture_specification)='object'),
 privacy_consent_requirements jsonb not null default '{}'::jsonb check(jsonb_typeof(privacy_consent_requirements)='object'),
 annotation_qa_requirements jsonb not null default '{}'::jsonb check(jsonb_typeof(annotation_qa_requirements)='object'),
 milestones jsonb not null default '[]'::jsonb check(jsonb_typeof(milestones)='array'),
 acceptance_criteria jsonb not null default '[]'::jsonb check(jsonb_typeof(acceptance_criteria)='array'),
 device_requirements jsonb not null default '{}'::jsonb check(jsonb_typeof(device_requirements)='object'),
 deadline timestamptz, application_closes_at timestamptz, budget_disclosure jsonb,
 current_version integer not null default 1 check(current_version between 1 and 1000), published_version integer,
 status text not null default 'draft' check(status in ('draft','submitted','under_review','changes_requested','approved','published','active','suspended','expired','archived','rejected','closed')),
 review_reason text, reviewed_by uuid references public.profiles(id), reviewed_at timestamptz, published_at timestamptz,
 created_at timestamptz not null default now(), updated_at timestamptz not null default now(), unique(id,organization_id)
);
create index if not exists project_listings_vendor_idx on public.project_listings(organization_id,status,updated_at desc);
create index if not exists project_listings_public_idx on public.project_listings(published_at desc,id) where status in ('published','active');
create index if not exists project_listings_closing_idx on public.project_listings(application_closes_at) where status in ('published','active');

create table if not exists public.project_listing_versions (
 id uuid primary key default gen_random_uuid(), project_id uuid not null references public.project_listings(id) on delete restrict,
 version_number integer not null check(version_number between 1 and 1000), snapshot jsonb not null check(jsonb_typeof(snapshot)='object'),
 created_by uuid not null references public.profiles(id), created_at timestamptz not null default now(),
 unique(project_id,version_number), unique(id,project_id)
);
create index if not exists project_listing_versions_history_idx on public.project_listing_versions(project_id,version_number desc);
create or replace function public.reject_project_version_mutation() returns trigger language plpgsql set search_path=pg_catalog,public as $$
begin raise exception 'Project listing versions are immutable' using errcode='55000'; end; $$;
drop trigger if exists project_listing_versions_immutable on public.project_listing_versions;
create trigger project_listing_versions_immutable before update or delete on public.project_listing_versions for each row execute function public.reject_project_version_mutation();

create table if not exists public.project_moderation_events (
 id bigint generated always as identity primary key, project_id uuid not null references public.project_listings(id) on delete restrict,
 version_number integer not null, actor_user_id uuid not null references public.profiles(id),
 action text not null check(action in ('submitted','start_review','approved','published','rejected','request_revision','suspended','unpublished','archived')),
 reason text, internal_notes text, created_at timestamptz not null default now(),
 foreign key(project_id,version_number) references public.project_listing_versions(project_id,version_number)
);
create index if not exists project_moderation_events_project_idx on public.project_moderation_events(project_id,created_at desc);

create table if not exists public.project_applications (
 id uuid primary key default gen_random_uuid(), project_id uuid not null references public.project_listings(id) on delete restrict,
 freelancer_user_id uuid not null references public.profiles(id) on delete restrict,
 capability_summary text not null check(length(trim(capability_summary)) between 10 and 3000),
 availability jsonb not null default '{}'::jsonb check(jsonb_typeof(availability)='object'),
 location jsonb not null default '{}'::jsonb check(jsonb_typeof(location)='object'),
 equipment jsonb not null default '{}'::jsonb check(jsonb_typeof(equipment)='object'),
 experience_summary text not null default '' check(length(experience_summary)<=3000),
 screening_answers jsonb not null default '{}'::jsonb check(jsonb_typeof(screening_answers)='object'),
 status text not null default 'submitted' check(status in ('submitted','viewed','shortlisted','screening_invited','qualified','not_qualified','rejected','withdrawn','expired')),
 vendor_reason text, created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 unique(project_id,freelancer_user_id), unique(id,project_id)
);
create index if not exists project_applications_project_idx on public.project_applications(project_id,status,created_at desc);
create index if not exists project_applications_freelancer_idx on public.project_applications(freelancer_user_id,status,created_at desc);

create table if not exists public.project_invitations (
 id uuid primary key default gen_random_uuid(), project_id uuid not null references public.project_listings(id) on delete restrict,
 freelancer_user_id uuid not null references public.profiles(id) on delete restrict, invited_by uuid not null references public.profiles(id),
 invitation_note text not null default '' check(length(invitation_note)<=2000),
 status text not null default 'pending' check(status in ('pending','accepted','declined','revoked','expired')),
 responded_at timestamptz, expires_at timestamptz not null, created_at timestamptz not null default now(),
 unique(project_id,freelancer_user_id), unique(id,project_id)
);
create index if not exists project_invitations_freelancer_idx on public.project_invitations(freelancer_user_id,status,created_at desc);
create table if not exists public.notifications (
 id uuid primary key default gen_random_uuid(), recipient_user_id uuid not null references public.profiles(id) on delete cascade,
 event_type text not null check(length(event_type) between 3 and 100), title text not null check(length(title) between 1 and 180),
 body text not null default '' check(length(body)<=1000), resource_type text, resource_id uuid,
 actor_user_id uuid references public.profiles(id), read_at timestamptz, created_at timestamptz not null default now()
);
create index if not exists notifications_recipient_idx on public.notifications(recipient_user_id,created_at desc);
create index if not exists notifications_unread_idx on public.notifications(recipient_user_id,created_at desc) where read_at is null;

insert into public.permissions(id,description) values
('vendor.profile.read','Read vendor organization profile'),('vendor.profile.write','Manage vendor organization profile'),
('vendor.project.read','Read vendor project catalog'),('vendor.project.write','Create and edit vendor projects'),
('vendor.project.submit','Submit vendor project versions for moderation'),('vendor.project.application.read','Read applications to own vendor projects'),
('vendor.project.application.manage','Manage basic application status on own projects'),('vendor.project.invite','Invite eligible freelancers to own projects'),
('vendor.verification.read','Read vendor KYB verification status'),('vendor.verification.submit','Submit vendor KYB verification'),
('vendor.verification.moderate','Review vendor KYB verification'),('project.moderation.read','Read project moderation queue'),
('project.moderation.decide','Make project publication moderation decisions'),('project.application.apply','Apply to an open published project'),
('project.invitation.read','Read own project invitations'),('project.invitation.respond','Respond to own project invitations')
on conflict(id) do nothing;

insert into public.role_permissions(role_id,permission_id)
select r.id,p.id from public.roles r cross join public.permissions p
where
(r.id in ('vendor_owner','vendor_admin') and p.id in ('vendor.profile.read','vendor.profile.write','vendor.project.read','vendor.project.write','vendor.project.submit','vendor.project.application.read','vendor.project.application.manage','vendor.project.invite','vendor.verification.read','vendor.verification.submit','organization.read','organization.manage'))
or (r.id='vendor_project_manager' and p.id in ('vendor.profile.read','vendor.project.read','vendor.project.write','vendor.project.submit','vendor.project.application.read','vendor.project.application.manage','vendor.project.invite','vendor.verification.read'))
or (r.id='super_admin' and p.id in ('vendor.verification.moderate','project.moderation.read','project.moderation.decide'))
or (r.id in ('platform_project_manager','platform_sales_partnership') and p.id in ('project.moderation.read','vendor.verification.read'))
or (r.id in ('freelancer_contributor','freelancer_annotator','freelancer_qa_specialist') and p.id in ('project.application.apply','project.invitation.read','project.invitation.respond'))
on conflict do nothing;

-- Public API reads only allowlisted Vendor identity fields; browser roles have no table grants.
drop policy if exists organizations_public_verified_vendor_read on public.organizations;
create policy organizations_public_verified_vendor_read on public.organizations for select to egvox_api
using(kind='vendor' and verification_status='approved' and catalog_publishing_enabled=true
  and (verification_expires_at is null or verification_expires_at>now()));
drop policy if exists vendor_profiles_public_verified_read on public.vendor_profiles;
create policy vendor_profiles_public_verified_read on public.vendor_profiles for select to egvox_api
using(exists(select 1 from public.organizations o where o.id=organization_id and o.kind='vendor'
  and o.verification_status='approved' and o.catalog_publishing_enabled=true
  and (o.verification_expires_at is null or o.verification_expires_at>now())));

alter table public.vendor_profiles enable row level security;
alter table public.project_listings enable row level security;
alter table public.project_listing_versions enable row level security;
alter table public.project_moderation_events enable row level security;
alter table public.project_applications enable row level security;
alter table public.project_invitations enable row level security;
alter table public.notifications enable row level security;

drop policy if exists vendor_profiles_member_read on public.vendor_profiles;
create policy vendor_profiles_member_read on public.vendor_profiles for select to egvox_api using(public.has_permission('vendor.profile.read',organization_id));
drop policy if exists vendor_profiles_member_write on public.vendor_profiles;
create policy vendor_profiles_member_write on public.vendor_profiles for all to egvox_api using(public.has_permission('vendor.profile.write',organization_id)) with check(public.has_permission('vendor.profile.write',organization_id));

drop policy if exists project_listings_vendor_read on public.project_listings;
create policy project_listings_vendor_read on public.project_listings for select to egvox_api using(public.has_permission('vendor.project.read',organization_id) or public.has_permission('project.moderation.read',null));
drop policy if exists project_listings_vendor_write on public.project_listings;
create policy project_listings_vendor_write on public.project_listings for all to egvox_api using(public.has_permission('vendor.project.write',organization_id)) with check(public.has_permission('vendor.project.write',organization_id));
drop policy if exists project_listings_moderator_write on public.project_listings;
create policy project_listings_moderator_write on public.project_listings for update to egvox_api using(public.has_permission('project.moderation.decide',null)) with check(public.has_permission('project.moderation.decide',null));
drop policy if exists project_listings_public_read on public.project_listings;
create policy project_listings_public_read on public.project_listings for select to egvox_api using(status in ('published','active') and published_version is not null and exists(select 1 from public.organizations o where o.id=organization_id and o.kind='vendor' and o.verification_status='approved' and o.catalog_publishing_enabled=true and (o.verification_expires_at is null or o.verification_expires_at>now())));

drop policy if exists project_versions_scoped_read on public.project_listing_versions;
create policy project_versions_scoped_read on public.project_listing_versions for select to egvox_api using(exists(select 1 from public.project_listings p where p.id=project_id and (public.has_permission('vendor.project.read',p.organization_id) or public.has_permission('project.moderation.read',null) or (p.published_version=version_number and p.status in ('published','active') and exists(select 1 from public.organizations o where o.id=p.organization_id and o.verification_status='approved' and o.catalog_publishing_enabled=true)))));
drop policy if exists project_versions_vendor_insert on public.project_listing_versions;
create policy project_versions_vendor_insert on public.project_listing_versions for insert to egvox_api with check(exists(select 1 from public.project_listings p where p.id=project_id and public.has_permission('vendor.project.write',p.organization_id)));

drop policy if exists project_moderation_read on public.project_moderation_events;
create policy project_moderation_read on public.project_moderation_events for select to egvox_api using(public.has_permission('project.moderation.read',null) or exists(select 1 from public.project_listings p where p.id=project_id and public.has_permission('vendor.project.read',p.organization_id)));
drop policy if exists project_moderation_insert on public.project_moderation_events;
create policy project_moderation_insert on public.project_moderation_events for insert to egvox_api with check(public.has_permission('project.moderation.decide',null) or exists(select 1 from public.project_listings p where p.id=project_id and public.has_permission('vendor.project.submit',p.organization_id)));

drop policy if exists project_applications_scoped_read on public.project_applications;
create policy project_applications_scoped_read on public.project_applications for select to egvox_api using(freelancer_user_id=auth.uid() or exists(select 1 from public.project_listings p where p.id=project_id and public.has_permission('vendor.project.application.read',p.organization_id)));
drop policy if exists project_applications_freelancer_insert on public.project_applications;
create policy project_applications_freelancer_insert on public.project_applications for insert to egvox_api with check(freelancer_user_id=auth.uid() and public.has_permission('project.application.apply',null));
drop policy if exists project_applications_freelancer_update on public.project_applications;
create policy project_applications_freelancer_update on public.project_applications for update to egvox_api using(freelancer_user_id=auth.uid()) with check(freelancer_user_id=auth.uid());
drop policy if exists project_applications_vendor_update on public.project_applications;
create policy project_applications_vendor_update on public.project_applications for update to egvox_api using(exists(select 1 from public.project_listings p where p.id=project_id and public.has_permission('vendor.project.application.manage',p.organization_id))) with check(exists(select 1 from public.project_listings p where p.id=project_id and public.has_permission('vendor.project.application.manage',p.organization_id)));

drop policy if exists project_invitations_scoped_read on public.project_invitations;
create policy project_invitations_scoped_read on public.project_invitations for select to egvox_api using(freelancer_user_id=auth.uid() or exists(select 1 from public.project_listings p where p.id=project_id and public.has_permission('vendor.project.invite',p.organization_id)));
drop policy if exists project_invitations_vendor_write on public.project_invitations;
create policy project_invitations_vendor_write on public.project_invitations for all to egvox_api using(exists(select 1 from public.project_listings p where p.id=project_id and public.has_permission('vendor.project.invite',p.organization_id))) with check(exists(select 1 from public.project_listings p where p.id=project_id and public.has_permission('vendor.project.invite',p.organization_id)));
drop policy if exists project_invitations_freelancer_update on public.project_invitations;
create policy project_invitations_freelancer_update on public.project_invitations for update to egvox_api using(freelancer_user_id=auth.uid()) with check(freelancer_user_id=auth.uid());

drop policy if exists notifications_recipient_read on public.notifications;
create policy notifications_recipient_read on public.notifications for select to egvox_api using(recipient_user_id=auth.uid());
drop policy if exists notifications_recipient_update on public.notifications;
create policy notifications_recipient_update on public.notifications for update to egvox_api using(recipient_user_id=auth.uid()) with check(recipient_user_id=auth.uid());
drop policy if exists notifications_insert_backend on public.notifications;
create policy notifications_insert_backend on public.notifications for insert to egvox_api with check(actor_user_id=auth.uid() or public.has_permission('project.moderation.decide',null));

grant select,insert,update on public.vendor_profiles,public.project_listings,public.project_applications,public.project_invitations,public.notifications to egvox_api;
grant select,insert on public.project_listing_versions,public.project_moderation_events to egvox_api;
grant usage,select on sequence public.project_moderation_events_id_seq to egvox_api;
revoke all on public.vendor_profiles,public.project_listings,public.project_listing_versions,public.project_moderation_events,public.project_applications,public.project_invitations,public.notifications from anon,authenticated;
-- Vendor KYB suspension follows the same recent-TOTP AAL2 and platform review guard as Phase 02.
create or replace function public.suspend_vendor_verification(p_case_id uuid,p_reason text)
returns table(id uuid,status text,review_reason text,reviewed_at timestamptz)
language plpgsql security definer
set search_path=pg_catalog,public,auth as $$
declare v_case public.verification_cases%rowtype;
begin
  if coalesce(auth.jwt()->>'aal','aal1')<>'aal2' then
    raise exception 'MFA AAL2 required' using errcode='42501';
  end if;
  if not exists (
    select 1 from jsonb_array_elements(coalesce(auth.jwt()->'amr','[]'::jsonb)) as amr(value)
    where amr.value->>'method'='totp'
      and coalesce(amr.value->>'timestamp','') ~ '^[0-9]+$'
      and (amr.value->>'timestamp')::bigint >= extract(epoch from now()-interval '10 minutes')::bigint
      and (amr.value->>'timestamp')::bigint <= extract(epoch from now()+interval '30 seconds')::bigint
  ) then raise exception 'recent MFA re-authentication required' using errcode='42501'; end if;
  if coalesce(trim(p_reason),'')='' then raise exception 'suspension reason is required' using errcode='22023'; end if;
  if not public.has_permission('verification.review',null) then raise exception 'permission denied' using errcode='42501'; end if;
  update public.verification_cases set status='suspended',review_reason=p_reason,reviewed_by=auth.uid(),
    reviewed_at=now(),suspended_at=now()
    where id=p_case_id and subject_type='organization' and case_type='vendor_kyb'
      and status in ('submitted','under_review','changes_requested')
    returning * into v_case;
  if not found then raise exception 'reviewable vendor KYB case not found' using errcode='P0002'; end if;
  if v_case.submitted_by=auth.uid() then raise exception 'self-review is not permitted' using errcode='42501'; end if;
  update public.organizations set verification_status='suspended',catalog_publishing_enabled=false,
    verification_suspended_at=now(),verification_suspension_reason=p_reason,updated_at=now()
    where id=v_case.subject_id;
  insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
    values(auth.uid(),'vendor.kyb_suspended','verification_case',v_case.id,jsonb_build_object('reason',p_reason));
  return query select v_case.id,v_case.status,v_case.review_reason,v_case.reviewed_at;
end;
$$;
revoke all on function public.suspend_vendor_verification(uuid,text) from public,anon,authenticated;
grant execute on function public.suspend_vendor_verification(uuid,text) to egvox_api;

-- Extend the shared Phase 02 private evidence vault with KYB evidence classification.
alter table public.verification_documents add column if not exists document_type text not null default 'supporting_document';
alter table public.verification_documents drop constraint if exists verification_documents_document_type_check;
alter table public.verification_documents add constraint verification_documents_document_type_check
  check(document_type in ('business_registration','tax_certificate','business_address','authorized_representative_identity','authorized_representative_authorization','supporting_document'));

-- Phase 05 audit writer is separate from the Phase 02 allowlisted audit function.
create or replace function public.write_vendor_audit_event(
  p_action text,p_target_type text,p_target_id uuid,p_metadata jsonb default '{}'::jsonb
) returns void language plpgsql security definer
set search_path=pg_catalog,public,auth as $$
declare v_org uuid;
begin
  if auth.uid() is null or not exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active') then
    raise exception 'active actor required' using errcode='42501';
  end if;
  if p_action='vendor.profile_updated' and p_target_type='organization' then
    if not public.has_permission('vendor.profile.write',p_target_id) then raise exception 'vendor profile permission required' using errcode='42501'; end if;
  elsif p_action='vendor.kyb_submitted' and p_target_type='verification_case' then
    if not exists(select 1 from public.verification_cases c where c.id=p_target_id and c.subject_type='organization'
      and c.case_type='vendor_kyb' and c.submitted_by=auth.uid() and public.has_permission('vendor.verification.submit',c.subject_id)) then
      raise exception 'vendor KYB submission audit target invalid' using errcode='42501';
    end if;
  elsif p_action='vendor.kyb_decision' and p_target_type='organization' then
    if not public.has_permission('vendor.verification.moderate',null) then raise exception 'vendor KYB review permission required' using errcode='42501'; end if;
  elsif p_action in ('vendor.project_created','vendor.project_version_created','vendor.project_submitted','vendor.project_archived') and p_target_type='project' then
    select organization_id into v_org from public.project_listings where id=p_target_id;
    if v_org is null or not public.has_permission(
      case when p_action='vendor.project_submitted' then 'vendor.project.submit' else 'vendor.project.write' end,v_org) then
      raise exception 'vendor project audit permission required' using errcode='42501';
    end if;
    if p_action='vendor.project_created' and not exists(select 1 from public.project_listings where id=p_target_id and created_by=auth.uid()) then
      raise exception 'vendor project creator mismatch' using errcode='42501';
    end if;
  elsif p_action like 'project.moderation_%' and p_target_type='project' then
    if not public.has_permission('project.moderation.decide',null) then raise exception 'project moderation permission required' using errcode='42501'; end if;
  elsif p_action='project.application_submitted' and p_target_type='project_application' then
    if not exists(select 1 from public.project_applications where id=p_target_id and freelancer_user_id=auth.uid())
      or not public.has_permission('project.application.apply',null) then raise exception 'application audit target invalid' using errcode='42501'; end if;
  elsif p_action='project.application_status_changed' and p_target_type='project_application' then
    if not exists(select 1 from public.project_applications a join public.project_listings p on p.id=a.project_id
      where a.id=p_target_id and public.has_permission('vendor.project.application.manage',p.organization_id)) then
      raise exception 'application management permission required' using errcode='42501';
    end if;
  elsif p_action='project.invitation_sent' and p_target_type='project_invitation' then
    if not exists(select 1 from public.project_invitations i join public.project_listings p on p.id=i.project_id
      where i.id=p_target_id and i.invited_by=auth.uid() and public.has_permission('vendor.project.invite',p.organization_id)) then
      raise exception 'project invitation audit target invalid' using errcode='42501';
    end if;
  elsif p_action='project.invitation_responded' and p_target_type='project_invitation' then
    if not exists(select 1 from public.project_invitations where id=p_target_id and freelancer_user_id=auth.uid())
      or not public.has_permission('project.invitation.respond',null) then raise exception 'invitation response audit target invalid' using errcode='42501'; end if;
  else
    raise exception 'unsupported Phase 05 audit action' using errcode='22023';
  end if;
  insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
    values(auth.uid(),p_action,p_target_type,p_target_id,coalesce(p_metadata,'{}'::jsonb));
end;
$$;
revoke all on function public.write_vendor_audit_event(text,text,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.write_vendor_audit_event(text,text,uuid,jsonb) to egvox_api;
commit;
