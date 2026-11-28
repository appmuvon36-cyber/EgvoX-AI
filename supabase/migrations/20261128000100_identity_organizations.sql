-- EgvoX Phase 02 Identity & Organizations.
-- Reviewed migration artifact. Do not apply to hosted production without separate release authorization.
begin;

do $$
begin
  if not exists(select 1 from pg_roles where rolname='egvox_api') then
    execute 'create role egvox_api nologin nosuperuser nocreatedb nocreaterole noinherit noreplication';
  end if;
end;
$$;
do $$
begin
  if exists(select 1 from pg_roles where rolname='egvox_api' and (rolcanlogin or rolsuper or rolbypassrls)) then
    raise exception 'egvox_api must remain NOLOGIN, non-superuser and subject to RLS';
  end if;
end;
$$;
grant egvox_api to postgres;
grant usage on schema public,auth to egvox_api;

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text,
  phone text,
  country_code char(2),
  city text,
  bio text,
  status text not null default 'active' check (status in ('active','suspended','deleted')),
  onboarding_completed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.user_preferences (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  locale text not null default 'id' check (locale in ('id','en')),
  timezone text not null default 'Asia/Jakarta',
  active_organization_id uuid,
  updated_at timestamptz not null default now()
);

create table public.roles (
  id text primary key,
  scope text not null check (scope in ('persona','organization','platform')),
  display_name text not null,
  is_privileged boolean not null default false
);
create table public.permissions (
  id text primary key,
  description text not null
);
create table public.role_permissions (
  role_id text not null references public.roles(id) on delete cascade,
  permission_id text not null references public.permissions(id) on delete cascade,
  primary key (role_id, permission_id)
);

create table public.organizations (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('vendor','enterprise')),
  legal_name text not null,
  trading_name text,
  country_code char(2) not null check (country_code ~ '^[A-Z]{2}$'),
  registration_identifier text not null check (length(trim(registration_identifier)) between 2 and 100),
  website text,
  business_email text not null,
  address jsonb not null default '{}'::jsonb,
  industry text not null,
  contact_person text not null,
  authorized_representative text not null,
  business_purpose text not null,
  terms_accepted_at timestamptz not null,
  terms_version text not null,
  verification_status text not null default 'submitted'
    check (verification_status in ('draft','submitted','under_review','changes_requested','approved','rejected')),
  catalog_publishing_enabled boolean not null default false,
  verified_at timestamptz,
  created_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (country_code, registration_identifier)
);
create unique index organizations_country_registration_normalized_key
  on public.organizations(upper(country_code),upper(registration_identifier));
alter table public.user_preferences
  add constraint user_preferences_active_org_fk
  foreign key (active_organization_id) references public.organizations(id) on delete set null;

create table public.organization_members (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  role_id text not null references public.roles(id),
  status text not null default 'active' check (status in ('invited','active','suspended','removed')),
  created_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (organization_id, user_id)
);

create table public.organization_invitations (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id) on delete cascade,
  email text not null,
  role_id text not null references public.roles(id),
  token_hash text not null unique check (length(token_hash)=64),
  status text not null default 'pending' check (status in ('pending','accepted','rejected','revoked','expired')),
  expires_at timestamptz not null,
  invited_by uuid not null references public.profiles(id),
  accepted_by uuid references public.profiles(id),
  responded_at timestamptz,
  created_at timestamptz not null default now()
);
create unique index organization_invitations_pending_email_key
  on public.organization_invitations (organization_id, lower(email)) where status='pending';
create index organization_members_user_status_idx on public.organization_members(user_id,status);
create index organization_invitations_token_idx on public.organization_invitations(token_hash,status,expires_at);

create table public.user_role_assignments (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  role_id text not null references public.roles(id),
  organization_id uuid references public.organizations(id) on delete cascade,
  status text not null default 'active' check (status in ('active','suspended','revoked')),
  created_by uuid references public.profiles(id),
  created_at timestamptz not null default now(),
  unique nulls not distinct (user_id, role_id, organization_id)
);

create table public.resource_assignments (
  id uuid primary key default gen_random_uuid(),
  resource_type text not null check (resource_type ~ '^[a-z][a-z0-9_]{1,63}$'),
  resource_id uuid not null,
  organization_id uuid not null references public.organizations(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  role_id text not null references public.roles(id),
  status text not null default 'active' check (status in ('active','suspended','revoked')),
  assigned_by uuid references public.profiles(id),
  reason text not null,
  created_at timestamptz not null default now(),
  unique(resource_type,resource_id,user_id,role_id)
);
create index resource_assignments_user_resource_idx
  on public.resource_assignments(user_id,resource_type,resource_id,status);

create table public.verification_cases (
  id uuid primary key default gen_random_uuid(),
  subject_type text not null check (subject_type in ('freelancer','organization')),
  subject_id uuid not null,
  case_type text not null,
  status text not null default 'draft'
    check (status in ('draft','submitted','under_review','changes_requested','approved','rejected')),
  notes text,
  review_reason text,
  submitted_by uuid not null references public.profiles(id),
  reviewed_by uuid references public.profiles(id),
  created_at timestamptz not null default now(),
  submitted_at timestamptz,
  reviewed_at timestamptz
);
create index verification_cases_subject_idx on public.verification_cases(subject_type,subject_id,status);
create index verification_cases_review_idx on public.verification_cases(status,created_at);

create table public.verification_documents (
  id uuid primary key default gen_random_uuid(),
  case_id uuid not null references public.verification_cases(id) on delete cascade,
  storage_path text not null unique,
  original_filename text not null,
  mime_type text not null check (mime_type in ('application/pdf','image/jpeg','image/png')),
  size_bytes bigint not null check (size_bytes between 1 and 10485760),
  uploaded_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now()
);

create table public.audit_events (
  id bigint generated always as identity primary key,
  actor_user_id uuid references public.profiles(id),
  action text not null,
  target_type text not null,
  target_id uuid,
  metadata jsonb not null default '{}'::jsonb,
  request_id text default nullif(current_setting('egvox.request_id',true),''),
  created_at timestamptz not null default now()
);
create index audit_events_target_idx on public.audit_events(target_type,target_id,created_at desc);
create index audit_events_actor_idx on public.audit_events(actor_user_id,created_at desc);

-- Backend-only fixed-window rate-limit counters; no client role can read or mutate them.
create table public.identity_rate_limits (
  user_id uuid not null references public.profiles(id) on delete cascade,
  action text not null check (action ~ '^[a-z][a-z0-9_.-]{1,63}

insert into public.roles (id,scope,display_name,is_privileged) values
  ('guest','persona','Guest',false),
  ('freelancer_contributor','persona','Freelancer Contributor',false),
  ('freelancer_annotator','persona','Freelancer Annotator',false),
  ('freelancer_qa_specialist','persona','Freelancer QA Specialist',false),
  ('vendor_owner','organization','Vendor Owner',false),
  ('vendor_admin','organization','Vendor Admin',false),
  ('vendor_project_manager','organization','Vendor Project Manager',false),
  ('enterprise_owner','organization','Enterprise Owner',false),
  ('enterprise_member','organization','Enterprise Member',false),
  ('platform_sales_partnership','platform','Platform Sales/Partnership',true),
  ('platform_project_manager','platform','Platform Project Manager',true),
  ('data_operations','platform','Data Operations',true),
  ('qa_reviewer','platform','QA Reviewer',true),
  ('finance_operator','platform','Finance Operator',true),
  ('trust_safety','platform','Trust & Safety',true),
  ('compliance_officer','platform','Compliance Officer',true),
  ('super_admin','platform','Super Admin',true);

insert into public.permissions (id,description) values
  ('profile.read','Read own profile'),
  ('profile.write','Update own profile'),
  ('organization.read','Read organization'),
  ('organization.manage','Manage organization profile'),
  ('organization.members.read','Read organization members'),
  ('organization.members.invite','Invite organization members'),
  ('organization.members.manage','Manage organization memberships'),
  ('verification.submit','Submit verification'),
  ('verification.read','Read verification status'),
  ('verification.review','Review verification cases'),
  ('platform.identity.manage','Manage platform identity'),
  ('platform.audit.read','Read platform audit trail'),
  ('resource.read','Read explicitly assigned resources'),
  ('resource.contribute','Contribute to explicitly assigned resources'),
  ('resource.annotate','Annotate explicitly assigned resources'),
  ('resource.review','Review explicitly assigned resources'),
  ('resource.manage','Manage resources within assigned scope');

insert into public.role_permissions(role_id,permission_id)
  select 'super_admin', id from public.permissions;
insert into public.role_permissions(role_id,permission_id) values
  ('freelancer_contributor','profile.read'),('freelancer_contributor','profile.write'),
  ('freelancer_contributor','verification.submit'),('freelancer_contributor','verification.read'),
  ('freelancer_annotator','profile.read'),('freelancer_annotator','profile.write'),
  ('freelancer_annotator','verification.submit'),('freelancer_annotator','verification.read'),
  ('freelancer_qa_specialist','profile.read'),('freelancer_qa_specialist','profile.write'),
  ('freelancer_qa_specialist','verification.submit'),('freelancer_qa_specialist','verification.read'),
  ('vendor_owner','profile.read'),('vendor_owner','profile.write'),('vendor_owner','organization.read'),
  ('vendor_owner','organization.manage'),('vendor_owner','organization.members.read'),
  ('vendor_owner','organization.members.invite'),('vendor_owner','organization.members.manage'),
  ('vendor_owner','verification.submit'),('vendor_owner','verification.read'),
  ('vendor_admin','organization.read'),('vendor_admin','organization.manage'),
  ('vendor_admin','organization.members.read'),('vendor_admin','organization.members.invite'),
  ('vendor_admin','organization.members.manage'),('vendor_admin','verification.submit'),('vendor_admin','verification.read'),
  ('vendor_project_manager','organization.read'),('vendor_project_manager','organization.members.read'),
  ('enterprise_owner','profile.read'),('enterprise_owner','profile.write'),
  ('enterprise_owner','organization.read'),('enterprise_owner','organization.manage'),
  ('enterprise_owner','organization.members.read'),('enterprise_owner','organization.members.invite'),
  ('enterprise_owner','organization.members.manage'),('enterprise_owner','verification.submit'),
  ('enterprise_owner','verification.read'),
  ('enterprise_member','organization.read'),('enterprise_member','organization.members.read'),
  ('platform_sales_partnership','organization.read'),('platform_sales_partnership','verification.read'),
  ('platform_project_manager','verification.read'),('data_operations','verification.read'),
  ('qa_reviewer','verification.read'),('qa_reviewer','verification.review'),
  ('trust_safety','verification.read'),('trust_safety','verification.review'),
  ('compliance_officer','verification.read'),('compliance_officer','verification.review'),
  ('finance_operator','platform.audit.read');

insert into public.role_permissions(role_id,permission_id) values
  ('freelancer_contributor','resource.read'),('freelancer_contributor','resource.contribute'),
  ('freelancer_annotator','resource.read'),('freelancer_annotator','resource.annotate'),
  ('freelancer_qa_specialist','resource.read'),('freelancer_qa_specialist','resource.review'),
  ('vendor_owner','resource.read'),('vendor_owner','resource.manage'),
  ('vendor_admin','resource.read'),('vendor_admin','resource.manage'),
  ('vendor_project_manager','resource.read'),('vendor_project_manager','resource.manage'),
  ('enterprise_owner','resource.read'),('enterprise_owner','resource.manage'),
  ('enterprise_member','resource.read'),
  ('platform_sales_partnership','resource.read'),
  ('platform_project_manager','resource.read'),('platform_project_manager','resource.manage'),
  ('data_operations','resource.read'),('data_operations','resource.contribute'),
  ('qa_reviewer','resource.read'),('qa_reviewer','resource.review'),
  ('trust_safety','resource.read'),('trust_safety','resource.review'),
  ('compliance_officer','resource.read'),('compliance_officer','resource.review');

create or replace function public.consume_identity_rate_limit(
  p_action text,p_limit integer,p_window_seconds integer
)
returns boolean language plpgsql security definer
set search_path=pg_catalog,public,auth as $
declare
  v_uid uuid := auth.uid();
  v_window timestamptz;
  v_hits integer;
begin
  if v_uid is null then raise exception 'authenticated actor required' using errcode='28000'; end if;
  if p_action !~ '^[a-z][a-z0-9_.-]{1,63}
returns boolean language sql stable security definer
set search_path=pg_catalog,public,auth as $$
  select exists (
    select 1 from public.profiles p where p.id=auth.uid() and p.status='active'
  ) and (
    not exists (
      select 1 from public.user_role_assignments u join public.roles r on r.id=u.role_id
      where u.user_id=auth.uid() and u.organization_id is null
        and u.status='active' and r.scope='platform'
    )
    or (
      coalesce(auth.jwt()->>'aal','aal1')='aal2'
      and exists (
        select 1 from jsonb_array_elements(coalesce(auth.jwt()->'amr','[]'::jsonb)) as amr(value)
        where amr.value->>'method'='totp'
          and coalesce(amr.value->>'timestamp','') ~ '^[0-9]+
$$;

create or replace function public.has_resource_permission(
  p_permission text,p_resource_type text,p_resource_id uuid,p_organization_id uuid
)
returns boolean language sql stable security definer
set search_path=pg_catalog,public,auth as $$
  select exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active')
    and (
      public.has_permission(p_permission,null)
      or exists(
        select 1 from public.resource_assignments a
        join public.role_permissions rp on rp.role_id=a.role_id
        join public.user_preferences up on up.user_id=a.user_id and up.active_organization_id=a.organization_id
        where a.user_id=auth.uid() and a.resource_type=p_resource_type
          and a.resource_id=p_resource_id and a.organization_id=p_organization_id
          and a.status='active' and rp.permission_id=p_permission
      )
    );
$$;

create or replace function public.is_active_org_member(p_organization_id uuid)
returns boolean language sql stable security definer
set search_path=pg_catalog,public,auth as $$
  select exists (
    select 1 from public.organization_members m
    join public.profiles p on p.id=m.user_id
    where m.organization_id=p_organization_id and m.user_id=auth.uid()
      and m.status='active' and p.status='active'
  );
$$;

create or replace function public.organization_owner_role_valid(p_org_id uuid,p_role_id text)
returns boolean language sql stable security definer
set search_path=pg_catalog,public,auth as $$
  select exists (
    select 1 from public.organizations o
    where o.id=p_org_id and o.created_by=auth.uid()
      and ((o.kind='vendor' and p_role_id='vendor_owner')
        or (o.kind='enterprise' and p_role_id='enterprise_owner'))
  );
$$;

create or replace function public.accept_org_invitation(
  p_token_hash text,p_expected_organization_id uuid default null
)
returns uuid language plpgsql security definer
set search_path=pg_catalog,public,auth as $
declare
  v_inv public.organization_invitations%rowtype;
  v_uid uuid := auth.uid();
  v_email text := lower(coalesce(auth.jwt()->>'email',''));
begin
  if v_uid is null or v_email='' or not exists (
    select 1 from public.profiles p where p.id=v_uid and p.status='active'
  ) or not exists(select 1 from auth.users u where u.id=v_uid and u.email_confirmed_at is not null) then
    raise exception 'active authentication required' using errcode='28000';
  end if;
  select * into v_inv from public.organization_invitations
    where token_hash=p_token_hash for update;
  if not found then
    raise exception 'invitation invalid or expired' using errcode='22023';
  end if;
  -- Bind the path organization to the invitation before any membership mutation.
  if p_expected_organization_id is not null and v_inv.organization_id<>p_expected_organization_id then
    raise exception 'invitation organization mismatch' using errcode='42501';
  end if;
  if v_inv.status<>'pending' or v_inv.expires_at<=now() then
    raise exception 'invitation invalid or expired' using errcode='22023';
  end if;
  if lower(v_inv.email)<>v_email then
    raise exception 'invitation email mismatch' using errcode='42501';
  end if;
  if not exists (
    select 1 from public.organizations o where o.id=v_inv.organization_id
      and ((o.kind='vendor' and v_inv.role_id in ('vendor_admin','vendor_project_manager'))
        or (o.kind='enterprise' and v_inv.role_id='enterprise_member'))
  ) then
    raise exception 'invitation role does not match organization' using errcode='22023';
  end if;
  if exists(select 1 from public.organization_members m where m.organization_id=v_inv.organization_id and m.user_id=v_uid) then
    raise exception 'user is already an organization member' using errcode='23505';
  end if;
  insert into public.organization_members(organization_id,user_id,role_id,status,created_by)
    values(v_inv.organization_id,v_uid,v_inv.role_id,'active',v_inv.invited_by);
  update public.organization_invitations
    set status='accepted',accepted_by=v_uid,responded_at=now() where id=v_inv.id;
  insert into public.audit_events(actor_user_id,action,target_type,target_id)
    values(v_uid,'organization.invitation_accepted','invitation',v_inv.id);
  return v_inv.organization_id;
end;
$$;

create or replace function public.reject_org_invitation(p_token_hash text)
returns boolean language plpgsql security definer
set search_path=pg_catalog,public,auth as $$
declare
  v_inv public.organization_invitations%rowtype;
  v_uid uuid := auth.uid();
  v_email text := lower(coalesce(auth.jwt()->>'email',''));
begin
  select * into v_inv from public.organization_invitations
    where token_hash=p_token_hash for update;
  if not found or v_inv.status<>'pending' or v_inv.expires_at<=now() then
    raise exception 'invitation invalid or expired' using errcode='22023';
  end if;
  if v_uid is null or lower(v_inv.email)<>v_email or not exists (
    select 1 from public.profiles p where p.id=v_uid and p.status='active'
  ) or not exists(select 1 from auth.users u where u.id=v_uid and u.email_confirmed_at is not null) then
    raise exception 'invitation identity mismatch or inactive profile' using errcode='42501';
  end if;
  update public.organization_invitations set status='rejected',responded_at=now() where id=v_inv.id;
  insert into public.audit_events(actor_user_id,action,target_type,target_id)
    values(v_uid,'organization.invitation_rejected','invitation',v_inv.id);
  return true;
end;
$$;

create or replace function public.mutate_org_invitation(
  p_org_id uuid,p_invitation_id uuid,p_action text,p_new_hash text default null
)
returns boolean language plpgsql security definer
set search_path=pg_catalog,public,auth as $$
begin
  if not exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=p_org_id)
    or not public.has_permission('organization.members.invite',p_org_id) then
    raise exception 'permission denied' using errcode='42501';
  end if;
  if p_action='revoke' then
    update public.organization_invitations set status='revoked',responded_at=now()
      where id=p_invitation_id and organization_id=p_org_id and status='pending';
  elsif p_action='resend' and p_new_hash is not null and length(p_new_hash)=64 then
    update public.organization_invitations set token_hash=p_new_hash,status='pending',
      expires_at=now()+interval '7 days',responded_at=null
      where id=p_invitation_id and organization_id=p_org_id and status in ('pending','expired');
  else
    raise exception 'invalid invitation action' using errcode='22023';
  end if;
  if found then
    insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
      values(auth.uid(),'organization.invitation_'||p_action,'invitation',p_invitation_id,
        jsonb_build_object('organization_id',p_org_id));
  end if;
  return found;
end;
$$;

create or replace function public.submit_verification_case(p_case_id uuid)
returns table(id uuid,status text,submitted_at timestamptz)
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare v_case public.verification_cases%rowtype;
begin
 if auth.uid() is null or not exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active') then raise exception 'active profile required' using errcode='42501'; end if;
 select * into v_case from public.verification_cases where id=p_case_id and submitted_by=auth.uid() and status='draft' for update;
 if not found then raise exception 'verification draft not found' using errcode='P0002'; end if;
 if v_case.subject_type='freelancer' and v_case.subject_id<>auth.uid() then raise exception 'subject mismatch' using errcode='42501';
 elsif v_case.subject_type='organization' then
  if not exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=v_case.subject_id) or not public.has_permission('verification.submit',v_case.subject_id) then raise exception 'active organization permission required' using errcode='42501'; end if;
 end if;
 update public.verification_cases set status='submitted',submitted_at=now() where id=v_case.id returning * into v_case;
 insert into public.audit_events(actor_user_id,action,target_type,target_id) values(auth.uid(),'verification.submitted','verification_case',v_case.id);
 return query select v_case.id,v_case.status,v_case.submitted_at;
end; $$;

create or replace function public.review_verification_case(p_case_id uuid,p_status text,p_reason text)
returns table(id uuid,status text,review_reason text,reviewed_at timestamptz)
language plpgsql security definer
set search_path=pg_catalog,public,auth as $$
declare
  v_case public.verification_cases%rowtype;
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
  ) then
    raise exception 'recent MFA re-authentication required' using errcode='42501';
  end if;
  if p_status in ('changes_requested','rejected') and coalesce(trim(p_reason),'')='' then raise exception 'review reason is required' using errcode='22023'; end if;
  if not public.has_permission('verification.review',null) then
    raise exception 'permission denied' using errcode='42501';
  end if;
  if p_status not in ('under_review','changes_requested','approved','rejected') then
    raise exception 'invalid decision' using errcode='22023';
  end if;
  update public.verification_cases set status=p_status,review_reason=p_reason,
    reviewed_by=auth.uid(),reviewed_at=now()
    where id=p_case_id and status in ('submitted','under_review','changes_requested')
    returning * into v_case;
  if not found then raise exception 'reviewable case not found' using errcode='P0002'; end if;
  if v_case.submitted_by=auth.uid() then raise exception 'self-review is not permitted' using errcode='42501'; end if;
  if p_status='approved' and not exists(select 1 from public.verification_documents d where d.case_id=v_case.id) then raise exception 'verification documents required' using errcode='23514'; end if;
  if v_case.subject_type='organization' and p_status='under_review' then
    update public.organizations set verification_status='under_review',updated_at=now() where id=v_case.subject_id;
  elsif v_case.subject_type='organization' and p_status='approved' then
    update public.organizations set verification_status='approved',verified_at=now(),updated_at=now()
      where id=v_case.subject_id;
  elsif v_case.subject_type='organization' and p_status in ('changes_requested','rejected') then
    update public.organizations set verification_status=p_status,updated_at=now()
      where id=v_case.subject_id;
  end if;
  insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
    values(auth.uid(),'verification.decision','verification_case',v_case.id,
      jsonb_build_object('status',p_status,'reason',p_reason));
  return query select v_case.id,v_case.status,v_case.review_reason,v_case.reviewed_at;
end;
$$;

create or replace function public.write_audit_event(
  p_action text,p_target_type text,p_target_id uuid,p_metadata jsonb default '{}'::jsonb
)
returns void language plpgsql security definer
set search_path=pg_catalog,public,auth as $$
begin
  if auth.uid() is null or not exists (
    select 1 from public.profiles p where p.id=auth.uid() and p.status='active'
  ) then
    raise exception 'active actor required for audit event' using errcode='42501';
  end if;
  if p_action='identity.freelancer_onboarded' then
    if p_target_type<>'profile' or p_target_id<>auth.uid() then
      raise exception 'invalid identity audit target' using errcode='42501';
    end if;
  elsif p_action='organization.created' then
    if p_target_type<>'organization' or not exists (
      select 1 from public.organizations o where o.id=p_target_id and o.created_by=auth.uid()
    ) then raise exception 'invalid organization audit target' using errcode='42501'; end if;
  elsif p_action='organization.invitation_created' then
    if p_target_type<>'invitation' or not exists (
      select 1 from public.organization_invitations i where i.id=p_target_id and i.invited_by=auth.uid()
    ) then raise exception 'invalid invitation audit target' using errcode='42501'; end if;
  elsif p_action='organization.membership_status_updated' then
    if p_target_type<>'organization_member' or not exists (
      select 1 from public.organization_members m
      where m.id=p_target_id and public.has_permission('organization.members.manage',m.organization_id)
    ) then raise exception 'invalid membership audit target' using errcode='42501'; end if;
  elsif p_action='verification.submitted' then
    if p_target_type<>'verification_case' or not exists (
      select 1 from public.verification_cases c where c.id=p_target_id and c.submitted_by=auth.uid()
    ) then raise exception 'invalid verification audit target' using errcode='42501'; end if;
  elsif p_action='verification.document_uploaded' then
    if p_target_type<>'verification_document' or not exists (
      select 1 from public.verification_documents d
      join public.verification_cases c on c.id=d.case_id
      where d.id=p_target_id and (
        c.submitted_by=auth.uid()
        or (c.subject_type='organization'
          and exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=c.subject_id)
          and public.has_permission('verification.submit',c.subject_id))
      )
    ) then raise exception 'invalid verification document audit target' using errcode='42501'; end if;
  else
    raise exception 'unsupported audit action' using errcode='22023';
  end if;
  insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
    values(auth.uid(),p_action,p_target_type,p_target_id,coalesce(p_metadata,'{}'::jsonb));
end;
$$;

create or replace function public.provision_platform_role(p_user_id uuid,p_role_id text,p_reason text)
returns void language plpgsql security definer
set search_path=pg_catalog,public,auth as $$
begin
  if coalesce(auth.role(),'')<>'service_role' then
    raise exception 'service role provisioning required' using errcode='42501';
  end if;
  if coalesce(trim(p_reason),'')='' then raise exception 'platform role provisioning reason required' using errcode='22023'; end if;
  if not exists(select 1 from public.profiles where id=p_user_id and status='active') then
    raise exception 'active user profile required' using errcode='22023';
  end if;
  if not exists(select 1 from public.roles where id=p_role_id and scope='platform') then
    raise exception 'invalid platform role' using errcode='22023';
  end if;
  insert into public.user_role_assignments(user_id,role_id,status,created_by)
    values(p_user_id,p_role_id,'active',null)
    on conflict(user_id,role_id,organization_id) do update set status='active';
  insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
    values(null,'platform.role_provisioned','profile',p_user_id,
      jsonb_build_object('role_id',p_role_id,'reason',p_reason));
end;
$$;

create or replace function public.set_profile_status(p_user_id uuid,p_status text,p_reason text)
returns void language plpgsql security definer set search_path=pg_catalog,public,auth as $$
begin
 if coalesce(auth.role(),'')<>'service_role' then raise exception 'service role required' using errcode='42501'; end if;
 if p_status not in ('active','suspended','deleted') or coalesce(trim(p_reason),'')='' then raise exception 'valid status and reason required' using errcode='22023'; end if;
 update public.profiles set status=p_status,updated_at=now() where id=p_user_id;
 if not found then raise exception 'profile not found' using errcode='P0002'; end if;
 insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata) values(null,'identity.profile_status_changed','profile',p_user_id,jsonb_build_object('status',p_status,'reason',p_reason));
end; $$;

create or replace function public.provision_resource_assignment(
  p_user_id uuid,p_resource_type text,p_resource_id uuid,p_organization_id uuid,p_role_id text,p_reason text
)
returns uuid language plpgsql security definer
set search_path=pg_catalog,public,auth as $$
declare v_id uuid;
begin
  if coalesce(auth.role(),'')<>'service_role' then raise exception 'service role resource assignment required' using errcode='42501'; end if;
  if coalesce(trim(p_reason),'')='' or p_resource_type !~ '^[a-z][a-z0-9_]{1,63}$' then raise exception 'valid resource assignment reason and type required' using errcode='22023'; end if;
  if not exists(select 1 from public.profiles where id=p_user_id and status='active') then raise exception 'active user profile required' using errcode='22023'; end if;
  if not exists(select 1 from public.roles where id=p_role_id and scope in ('persona','organization')) then raise exception 'resource assignment role must be persona or organization scope' using errcode='22023'; end if;
  insert into public.resource_assignments(resource_type,resource_id,organization_id,user_id,role_id,assigned_by,reason)
    values(p_resource_type,p_resource_id,p_organization_id,p_user_id,p_role_id,null,p_reason)
    on conflict(resource_type,resource_id,user_id,role_id) do update set status='active',reason=excluded.reason,assigned_by=null
    returning id into v_id;
  insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
    values(null,'identity.resource_assignment_provisioned','resource_assignment',v_id,
      jsonb_build_object('user_id',p_user_id,'resource_type',p_resource_type,'resource_id',p_resource_id,
        'organization_id',p_organization_id,'role_id',p_role_id,'reason',p_reason));
  return v_id;
end;
$$;

create or replace function public.create_profile_for_auth_user()
returns trigger language plpgsql security definer
set search_path=pg_catalog,public as $$
begin
  insert into public.profiles(id,display_name)
    values(new.id,nullif(new.raw_user_meta_data->>'full_name','')) on conflict(id) do nothing;
  insert into public.user_preferences(user_id) values(new.id) on conflict(user_id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created_profile on auth.users;
create trigger on_auth_user_created_profile after insert on auth.users
for each row execute function public.create_profile_for_auth_user();

alter table public.profiles enable row level security;
alter table public.user_preferences enable row level security;
alter table public.roles enable row level security;
alter table public.permissions enable row level security;
alter table public.role_permissions enable row level security;
alter table public.organizations enable row level security;
alter table public.organization_members enable row level security;
alter table public.organization_invitations enable row level security;
alter table public.user_role_assignments enable row level security;
alter table public.resource_assignments enable row level security;
alter table public.verification_cases enable row level security;
alter table public.verification_documents enable row level security;
alter table public.audit_events enable row level security;
alter table public.identity_rate_limits enable row level security;

create policy profiles_select_self on public.profiles for select to authenticated,egvox_api
  using (id=auth.uid() or exists (
    select 1 from public.organization_members m where m.user_id=profiles.id and m.status='active'
      and exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=m.organization_id) and public.has_permission('organization.members.read',m.organization_id)
  ));
create policy profiles_update_self on public.profiles for update to authenticated,egvox_api
  using (id=auth.uid() and status='active') with check (id=auth.uid() and status='active');
create policy preferences_self on public.user_preferences for all to authenticated,egvox_api
  using (user_id=auth.uid())
  with check (user_id=auth.uid() and (active_organization_id is null or public.is_active_org_member(active_organization_id) or public.has_permission('organization.read',active_organization_id) or exists(select 1 from public.resource_assignments ra where ra.user_id=auth.uid() and ra.organization_id=active_organization_id and ra.status='active')));
create policy roles_read on public.roles for select to authenticated,egvox_api using (true);
create policy permissions_read on public.permissions for select to authenticated,egvox_api using (true);
create policy role_permissions_read on public.role_permissions for select to authenticated,egvox_api using (true);

create policy organizations_read_member on public.organizations for select to authenticated,egvox_api
  using (public.is_active_org_member(id) or public.has_permission('organization.read',id) or exists(select 1 from public.resource_assignments ra where ra.user_id=auth.uid() and ra.organization_id=id and ra.status='active') and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active'));
create policy organizations_create_self on public.organizations for insert to authenticated,egvox_api
  with check (created_by=auth.uid() and verification_status='submitted' and catalog_publishing_enabled=false
    and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active'));
create policy organizations_update_manager on public.organizations for update to authenticated,egvox_api
  using (exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=id) and public.has_permission('organization.manage',id))
  with check (exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=id) and public.has_permission('organization.manage',id) and catalog_publishing_enabled=false);

create policy members_read on public.organization_members for select to authenticated,egvox_api
  using (exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active') and (user_id=auth.uid() or (exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=organization_id) and public.has_permission('organization.members.read',organization_id))));
create policy members_create_owner on public.organization_members for insert to authenticated,egvox_api
  with check (user_id=auth.uid() and created_by=auth.uid() and status='active'
    and public.organization_owner_role_valid(organization_id,role_id)
    and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active'));
create policy members_manage on public.organization_members for update to authenticated,egvox_api
  using (exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=organization_id) and public.has_permission('organization.members.manage',organization_id)
    and role_id not in ('vendor_owner','enterprise_owner'))
  with check (exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=organization_id) and public.has_permission('organization.members.manage',organization_id)
    and role_id not in ('vendor_owner','enterprise_owner'));

create policy invitations_read on public.organization_invitations for select to authenticated,egvox_api
  using (exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active') and ((exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=organization_id) and public.has_permission('organization.members.read',organization_id))
    or lower(email)=lower(coalesce(auth.jwt()->>'email',''))));
create policy invitations_create on public.organization_invitations for insert to authenticated,egvox_api
  with check (exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=organization_id) and public.has_permission('organization.members.invite',organization_id)
    and invited_by=auth.uid() and status='pending'
    and exists(select 1 from public.organizations o where o.id=organization_id
      and ((o.kind='vendor' and role_id in ('vendor_admin','vendor_project_manager'))
        or (o.kind='enterprise' and role_id='enterprise_member'))));

create policy role_assignments_read_self on public.user_role_assignments for select to authenticated,egvox_api
  using (user_id=auth.uid() and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active'));
create policy resource_assignments_read_self on public.resource_assignments for select to authenticated,egvox_api
  using (user_id=auth.uid() and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active'));
create policy role_assignments_freelancer_self on public.user_role_assignments for insert to authenticated,egvox_api
  with check (user_id=auth.uid() and created_by=auth.uid() and organization_id is null
    and role_id in ('freelancer_contributor','freelancer_annotator','freelancer_qa_specialist')
    and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active'));

create policy verification_read on public.verification_cases for select to authenticated,egvox_api
  using (exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active') and (submitted_by=auth.uid()
    or (subject_type='freelancer' and subject_id=auth.uid())
    or (subject_type='organization' and public.is_active_org_member(subject_id) and exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=subject_id))
    or public.has_permission('verification.read',null)
    or public.has_permission('verification.review',null)));
create policy verification_draft_create on public.verification_cases for insert to authenticated,egvox_api with check (submitted_by=auth.uid() and status='draft' and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active') and ((subject_type='freelancer' and subject_id=auth.uid()) or (subject_type='organization' and exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=subject_id) and public.has_permission('verification.submit',subject_id))));
create policy verification_submit on public.verification_cases for insert to authenticated,egvox_api
  with check (submitted_by=auth.uid() and status='submitted'
    and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active')
    and ((subject_type='freelancer' and subject_id=auth.uid())
      or (subject_type='organization' and exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=subject_id) and public.has_permission('verification.submit',subject_id))));
-- No direct UPDATE policy: verification decisions use the MFA-enforcing RPC.
create policy verification_docs_read on public.verification_documents for select to authenticated,egvox_api
  using (exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active') and (uploaded_by=auth.uid()
    or exists(select 1 from public.verification_cases c where c.id=case_id and (
      public.has_permission('verification.review',null)
      or (c.subject_type='organization'
        and exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=c.subject_id)
        and public.has_permission('verification.read',c.subject_id))
    ))));
create policy verification_docs_create on public.verification_documents for insert to authenticated,egvox_api
  with check (uploaded_by=auth.uid()
    and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active')
    and exists(select 1 from public.verification_cases c where c.id=case_id
      and c.status in ('draft','submitted') and (
        c.submitted_by=auth.uid()
        or (c.subject_type='organization'
          and exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=c.subject_id)
          and public.has_permission('verification.submit',c.subject_id))
      )));

create policy audit_read on public.audit_events for select to authenticated,egvox_api
  using (public.has_permission('platform.audit.read',null));

revoke all on public.profiles,public.user_preferences,public.roles,public.permissions,public.role_permissions,
  public.organizations,public.organization_members,public.organization_invitations,public.user_role_assignments,
  public.resource_assignments,public.verification_cases,public.verification_documents,public.audit_events
  from anon,authenticated;
grant select on public.profiles,public.user_preferences,public.roles,public.permissions,public.role_permissions,
  public.organizations,public.organization_members,public.organization_invitations,public.user_role_assignments,
  public.resource_assignments,public.verification_cases,public.verification_documents,public.audit_events
  to authenticated;
grant select on public.profiles,public.roles,public.permissions,public.role_permissions,
  public.resource_assignments,public.audit_events to egvox_api;
grant select,update(display_name,phone,country_code,city,bio,updated_at) on public.profiles to egvox_api;
grant select,insert,update(locale,timezone,active_organization_id,updated_at) on public.user_preferences to egvox_api;
grant select,insert,update(legal_name,trading_name,website,business_email,address,industry,contact_person,authorized_representative,business_purpose,updated_at)
  on public.organizations to egvox_api;
grant select,insert,update(status,updated_at) on public.organization_members to egvox_api;
grant select,insert on public.organization_invitations to egvox_api;
grant select,insert on public.user_role_assignments to egvox_api;
grant select on public.resource_assignments to egvox_api;
grant select,insert on public.verification_cases to egvox_api;
grant select,insert on public.verification_documents to egvox_api;
grant select on public.audit_events to egvox_api;


revoke execute on function public.has_permission(text,uuid),
  public.is_active_org_member(uuid),public.organization_owner_role_valid(uuid,text),
  public.has_resource_permission(text,text,uuid,uuid),
  public.accept_org_invitation(text,uuid),public.reject_org_invitation(text),
  public.mutate_org_invitation(uuid,uuid,text,text),public.submit_verification_case(uuid),
  public.review_verification_case(uuid,text,text),public.write_audit_event(text,text,uuid,jsonb)
  from public,anon,authenticated,egvox_api;
grant execute on function public.has_permission(text,uuid),
  public.is_active_org_member(uuid),public.organization_owner_role_valid(uuid,text),
  public.has_resource_permission(text,text,uuid,uuid)
  to authenticated,egvox_api;
grant execute on function public.accept_org_invitation(text,uuid),public.reject_org_invitation(text),
  public.mutate_org_invitation(uuid,uuid,text,text),public.submit_verification_case(uuid),
  public.review_verification_case(uuid,text,text),public.write_audit_event(text,text,uuid,jsonb)
  to egvox_api;
revoke execute on function public.consume_identity_rate_limit(text,integer,integer)
  from public,anon,authenticated,egvox_api;
grant execute on function public.consume_identity_rate_limit(text,integer,integer) to egvox_api;

revoke execute on function public.provision_platform_role(uuid,text,text),
  public.provision_resource_assignment(uuid,text,uuid,uuid,text,text),
  public.set_profile_status(uuid,text,text)
  from public,anon,authenticated,egvox_api;
revoke execute on function public.create_profile_for_auth_user()
  from public,anon,authenticated,egvox_api;
grant execute on function public.provision_platform_role(uuid,text,text),
  public.set_profile_status(uuid,text,text),
  public.provision_resource_assignment(uuid,text,uuid,uuid,text,text)
  to service_role;

do $$
begin
  if to_regprocedure('public.rls_auto_enable()') is not null then
    execute 'revoke execute on function public.rls_auto_enable() from public, anon, authenticated, egvox_api';
  end if;
end;
$$;

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values ('verification-private','verification-private',false,10485760,
  array['application/pdf','image/jpeg','image/png'])
on conflict(id) do nothing;
do $$ begin
 if not exists(select 1 from storage.buckets where id='verification-private' and public=false and file_size_limit=10485760 and allowed_mime_types @> array['application/pdf','image/jpeg','image/png']) then raise exception 'verification-private bucket security mismatch'; end if;
end; $$;

-- No authenticated Storage policies: private document upload/download uses FastAPI and its backend-only service role.
commit;
),
  window_started_at timestamptz not null,
  hit_count integer not null default 0 check (hit_count > 0),
  primary key(user_id,action,window_started_at)
);
create index identity_rate_limits_window_idx on public.identity_rate_limits(window_started_at);

insert into public.roles (id,scope,display_name,is_privileged) values
  ('guest','persona','Guest',false),
  ('freelancer_contributor','persona','Freelancer Contributor',false),
  ('freelancer_annotator','persona','Freelancer Annotator',false),
  ('freelancer_qa_specialist','persona','Freelancer QA Specialist',false),
  ('vendor_owner','organization','Vendor Owner',false),
  ('vendor_admin','organization','Vendor Admin',false),
  ('vendor_project_manager','organization','Vendor Project Manager',false),
  ('enterprise_owner','organization','Enterprise Owner',false),
  ('enterprise_member','organization','Enterprise Member',false),
  ('platform_sales_partnership','platform','Platform Sales/Partnership',true),
  ('platform_project_manager','platform','Platform Project Manager',true),
  ('data_operations','platform','Data Operations',true),
  ('qa_reviewer','platform','QA Reviewer',true),
  ('finance_operator','platform','Finance Operator',true),
  ('trust_safety','platform','Trust & Safety',true),
  ('compliance_officer','platform','Compliance Officer',true),
  ('super_admin','platform','Super Admin',true);

insert into public.permissions (id,description) values
  ('profile.read','Read own profile'),
  ('profile.write','Update own profile'),
  ('organization.read','Read organization'),
  ('organization.manage','Manage organization profile'),
  ('organization.members.read','Read organization members'),
  ('organization.members.invite','Invite organization members'),
  ('organization.members.manage','Manage organization memberships'),
  ('verification.submit','Submit verification'),
  ('verification.read','Read verification status'),
  ('verification.review','Review verification cases'),
  ('platform.identity.manage','Manage platform identity'),
  ('platform.audit.read','Read platform audit trail'),
  ('resource.read','Read explicitly assigned resources'),
  ('resource.contribute','Contribute to explicitly assigned resources'),
  ('resource.annotate','Annotate explicitly assigned resources'),
  ('resource.review','Review explicitly assigned resources'),
  ('resource.manage','Manage resources within assigned scope');

insert into public.role_permissions(role_id,permission_id)
  select 'super_admin', id from public.permissions;
insert into public.role_permissions(role_id,permission_id) values
  ('freelancer_contributor','profile.read'),('freelancer_contributor','profile.write'),
  ('freelancer_contributor','verification.submit'),('freelancer_contributor','verification.read'),
  ('freelancer_annotator','profile.read'),('freelancer_annotator','profile.write'),
  ('freelancer_annotator','verification.submit'),('freelancer_annotator','verification.read'),
  ('freelancer_qa_specialist','profile.read'),('freelancer_qa_specialist','profile.write'),
  ('freelancer_qa_specialist','verification.submit'),('freelancer_qa_specialist','verification.read'),
  ('vendor_owner','profile.read'),('vendor_owner','profile.write'),('vendor_owner','organization.read'),
  ('vendor_owner','organization.manage'),('vendor_owner','organization.members.read'),
  ('vendor_owner','organization.members.invite'),('vendor_owner','organization.members.manage'),
  ('vendor_owner','verification.submit'),('vendor_owner','verification.read'),
  ('vendor_admin','organization.read'),('vendor_admin','organization.manage'),
  ('vendor_admin','organization.members.read'),('vendor_admin','organization.members.invite'),
  ('vendor_admin','organization.members.manage'),('vendor_admin','verification.submit'),('vendor_admin','verification.read'),
  ('vendor_project_manager','organization.read'),('vendor_project_manager','organization.members.read'),
  ('enterprise_owner','profile.read'),('enterprise_owner','profile.write'),
  ('enterprise_owner','organization.read'),('enterprise_owner','organization.manage'),
  ('enterprise_owner','organization.members.read'),('enterprise_owner','organization.members.invite'),
  ('enterprise_owner','organization.members.manage'),('enterprise_owner','verification.submit'),
  ('enterprise_owner','verification.read'),
  ('enterprise_member','organization.read'),('enterprise_member','organization.members.read'),
  ('platform_sales_partnership','organization.read'),('platform_sales_partnership','verification.read'),
  ('platform_project_manager','verification.read'),('data_operations','verification.read'),
  ('qa_reviewer','verification.read'),('qa_reviewer','verification.review'),
  ('trust_safety','verification.read'),('trust_safety','verification.review'),
  ('compliance_officer','verification.read'),('compliance_officer','verification.review'),
  ('finance_operator','platform.audit.read');

insert into public.role_permissions(role_id,permission_id) values
  ('freelancer_contributor','resource.read'),('freelancer_contributor','resource.contribute'),
  ('freelancer_annotator','resource.read'),('freelancer_annotator','resource.annotate'),
  ('freelancer_qa_specialist','resource.read'),('freelancer_qa_specialist','resource.review'),
  ('vendor_owner','resource.read'),('vendor_owner','resource.manage'),
  ('vendor_admin','resource.read'),('vendor_admin','resource.manage'),
  ('vendor_project_manager','resource.read'),('vendor_project_manager','resource.manage'),
  ('enterprise_owner','resource.read'),('enterprise_owner','resource.manage'),
  ('enterprise_member','resource.read'),
  ('platform_sales_partnership','resource.read'),
  ('platform_project_manager','resource.read'),('platform_project_manager','resource.manage'),
  ('data_operations','resource.read'),('data_operations','resource.contribute'),
  ('qa_reviewer','resource.read'),('qa_reviewer','resource.review'),
  ('trust_safety','resource.read'),('trust_safety','resource.review'),
  ('compliance_officer','resource.read'),('compliance_officer','resource.review');

create or replace function public.has_permission(p_permission text,p_organization_id uuid default null)
returns boolean language sql stable security definer
set search_path=pg_catalog,public,auth as $$
  select exists (
    select 1 from public.profiles p where p.id=auth.uid() and p.status='active'
  ) and (
    not exists (
      select 1 from public.user_role_assignments u join public.roles r on r.id=u.role_id
      where u.user_id=auth.uid() and u.organization_id is null
        and u.status='active' and r.scope='platform'
    )
    or (
      coalesce(auth.jwt()->>'aal','aal1')='aal2'
      and exists (
        select 1 from jsonb_array_elements(coalesce(auth.jwt()->'amr','[]'::jsonb)) as amr(value)
        where amr.value->>'method'='totp'
          and coalesce(amr.value->>'timestamp','') ~ '^[0-9]+
$$;

create or replace function public.has_resource_permission(
  p_permission text,p_resource_type text,p_resource_id uuid,p_organization_id uuid
)
returns boolean language sql stable security definer
set search_path=pg_catalog,public,auth as $$
  select exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active')
    and (
      public.has_permission(p_permission,null)
      or exists(
        select 1 from public.resource_assignments a
        join public.role_permissions rp on rp.role_id=a.role_id
        join public.user_preferences up on up.user_id=a.user_id and up.active_organization_id=a.organization_id
        where a.user_id=auth.uid() and a.resource_type=p_resource_type
          and a.resource_id=p_resource_id and a.organization_id=p_organization_id
          and a.status='active' and rp.permission_id=p_permission
      )
    );
$$;

create or replace function public.is_active_org_member(p_organization_id uuid)
returns boolean language sql stable security definer
set search_path=pg_catalog,public,auth as $$
  select exists (
    select 1 from public.organization_members m
    join public.profiles p on p.id=m.user_id
    where m.organization_id=p_organization_id and m.user_id=auth.uid()
      and m.status='active' and p.status='active'
  );
$$;

create or replace function public.organization_owner_role_valid(p_org_id uuid,p_role_id text)
returns boolean language sql stable security definer
set search_path=pg_catalog,public,auth as $$
  select exists (
    select 1 from public.organizations o
    where o.id=p_org_id and o.created_by=auth.uid()
      and ((o.kind='vendor' and p_role_id='vendor_owner')
        or (o.kind='enterprise' and p_role_id='enterprise_owner'))
  );
$$;

create or replace function public.accept_org_invitation(
  p_token_hash text,p_expected_organization_id uuid default null
)
returns uuid language plpgsql security definer
set search_path=pg_catalog,public,auth as $
declare
  v_inv public.organization_invitations%rowtype;
  v_uid uuid := auth.uid();
  v_email text := lower(coalesce(auth.jwt()->>'email',''));
begin
  if v_uid is null or v_email='' or not exists (
    select 1 from public.profiles p where p.id=v_uid and p.status='active'
  ) or not exists(select 1 from auth.users u where u.id=v_uid and u.email_confirmed_at is not null) then
    raise exception 'active authentication required' using errcode='28000';
  end if;
  select * into v_inv from public.organization_invitations
    where token_hash=p_token_hash for update;
  if not found then
    raise exception 'invitation invalid or expired' using errcode='22023';
  end if;
  -- Bind the path organization to the invitation before any membership mutation.
  if p_expected_organization_id is not null and v_inv.organization_id<>p_expected_organization_id then
    raise exception 'invitation organization mismatch' using errcode='42501';
  end if;
  if v_inv.status<>'pending' or v_inv.expires_at<=now() then
    raise exception 'invitation invalid or expired' using errcode='22023';
  end if;
  if lower(v_inv.email)<>v_email then
    raise exception 'invitation email mismatch' using errcode='42501';
  end if;
  if not exists (
    select 1 from public.organizations o where o.id=v_inv.organization_id
      and ((o.kind='vendor' and v_inv.role_id in ('vendor_admin','vendor_project_manager'))
        or (o.kind='enterprise' and v_inv.role_id='enterprise_member'))
  ) then
    raise exception 'invitation role does not match organization' using errcode='22023';
  end if;
  if exists(select 1 from public.organization_members m where m.organization_id=v_inv.organization_id and m.user_id=v_uid) then
    raise exception 'user is already an organization member' using errcode='23505';
  end if;
  insert into public.organization_members(organization_id,user_id,role_id,status,created_by)
    values(v_inv.organization_id,v_uid,v_inv.role_id,'active',v_inv.invited_by);
  update public.organization_invitations
    set status='accepted',accepted_by=v_uid,responded_at=now() where id=v_inv.id;
  insert into public.audit_events(actor_user_id,action,target_type,target_id)
    values(v_uid,'organization.invitation_accepted','invitation',v_inv.id);
  return v_inv.organization_id;
end;
$$;

create or replace function public.reject_org_invitation(p_token_hash text)
returns boolean language plpgsql security definer
set search_path=pg_catalog,public,auth as $$
declare
  v_inv public.organization_invitations%rowtype;
  v_uid uuid := auth.uid();
  v_email text := lower(coalesce(auth.jwt()->>'email',''));
begin
  select * into v_inv from public.organization_invitations
    where token_hash=p_token_hash for update;
  if not found or v_inv.status<>'pending' or v_inv.expires_at<=now() then
    raise exception 'invitation invalid or expired' using errcode='22023';
  end if;
  if v_uid is null or lower(v_inv.email)<>v_email or not exists (
    select 1 from public.profiles p where p.id=v_uid and p.status='active'
  ) or not exists(select 1 from auth.users u where u.id=v_uid and u.email_confirmed_at is not null) then
    raise exception 'invitation identity mismatch or inactive profile' using errcode='42501';
  end if;
  update public.organization_invitations set status='rejected',responded_at=now() where id=v_inv.id;
  insert into public.audit_events(actor_user_id,action,target_type,target_id)
    values(v_uid,'organization.invitation_rejected','invitation',v_inv.id);
  return true;
end;
$$;

create or replace function public.mutate_org_invitation(
  p_org_id uuid,p_invitation_id uuid,p_action text,p_new_hash text default null
)
returns boolean language plpgsql security definer
set search_path=pg_catalog,public,auth as $$
begin
  if not exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=p_org_id)
    or not public.has_permission('organization.members.invite',p_org_id) then
    raise exception 'permission denied' using errcode='42501';
  end if;
  if p_action='revoke' then
    update public.organization_invitations set status='revoked',responded_at=now()
      where id=p_invitation_id and organization_id=p_org_id and status='pending';
  elsif p_action='resend' and p_new_hash is not null and length(p_new_hash)=64 then
    update public.organization_invitations set token_hash=p_new_hash,status='pending',
      expires_at=now()+interval '7 days',responded_at=null
      where id=p_invitation_id and organization_id=p_org_id and status in ('pending','expired');
  else
    raise exception 'invalid invitation action' using errcode='22023';
  end if;
  if found then
    insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
      values(auth.uid(),'organization.invitation_'||p_action,'invitation',p_invitation_id,
        jsonb_build_object('organization_id',p_org_id));
  end if;
  return found;
end;
$$;

create or replace function public.submit_verification_case(p_case_id uuid)
returns table(id uuid,status text,submitted_at timestamptz)
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare v_case public.verification_cases%rowtype;
begin
 if auth.uid() is null or not exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active') then raise exception 'active profile required' using errcode='42501'; end if;
 select * into v_case from public.verification_cases where id=p_case_id and submitted_by=auth.uid() and status='draft' for update;
 if not found then raise exception 'verification draft not found' using errcode='P0002'; end if;
 if v_case.subject_type='freelancer' and v_case.subject_id<>auth.uid() then raise exception 'subject mismatch' using errcode='42501';
 elsif v_case.subject_type='organization' then
  if not exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=v_case.subject_id) or not public.has_permission('verification.submit',v_case.subject_id) then raise exception 'active organization permission required' using errcode='42501'; end if;
 end if;
 update public.verification_cases set status='submitted',submitted_at=now() where id=v_case.id returning * into v_case;
 insert into public.audit_events(actor_user_id,action,target_type,target_id) values(auth.uid(),'verification.submitted','verification_case',v_case.id);
 return query select v_case.id,v_case.status,v_case.submitted_at;
end; $$;

create or replace function public.review_verification_case(p_case_id uuid,p_status text,p_reason text)
returns table(id uuid,status text,review_reason text,reviewed_at timestamptz)
language plpgsql security definer
set search_path=pg_catalog,public,auth as $$
declare
  v_case public.verification_cases%rowtype;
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
  ) then
    raise exception 'recent MFA re-authentication required' using errcode='42501';
  end if;
  if p_status in ('changes_requested','rejected') and coalesce(trim(p_reason),'')='' then raise exception 'review reason is required' using errcode='22023'; end if;
  if not public.has_permission('verification.review',null) then
    raise exception 'permission denied' using errcode='42501';
  end if;
  if p_status not in ('under_review','changes_requested','approved','rejected') then
    raise exception 'invalid decision' using errcode='22023';
  end if;
  update public.verification_cases set status=p_status,review_reason=p_reason,
    reviewed_by=auth.uid(),reviewed_at=now()
    where id=p_case_id and status in ('submitted','under_review','changes_requested')
    returning * into v_case;
  if not found then raise exception 'reviewable case not found' using errcode='P0002'; end if;
  if v_case.submitted_by=auth.uid() then raise exception 'self-review is not permitted' using errcode='42501'; end if;
  if p_status='approved' and not exists(select 1 from public.verification_documents d where d.case_id=v_case.id) then raise exception 'verification documents required' using errcode='23514'; end if;
  if v_case.subject_type='organization' and p_status='under_review' then
    update public.organizations set verification_status='under_review',updated_at=now() where id=v_case.subject_id;
  elsif v_case.subject_type='organization' and p_status='approved' then
    update public.organizations set verification_status='approved',verified_at=now(),updated_at=now()
      where id=v_case.subject_id;
  elsif v_case.subject_type='organization' and p_status in ('changes_requested','rejected') then
    update public.organizations set verification_status=p_status,updated_at=now()
      where id=v_case.subject_id;
  end if;
  insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
    values(auth.uid(),'verification.decision','verification_case',v_case.id,
      jsonb_build_object('status',p_status,'reason',p_reason));
  return query select v_case.id,v_case.status,v_case.review_reason,v_case.reviewed_at;
end;
$$;

create or replace function public.write_audit_event(
  p_action text,p_target_type text,p_target_id uuid,p_metadata jsonb default '{}'::jsonb
)
returns void language plpgsql security definer
set search_path=pg_catalog,public,auth as $$
begin
  if auth.uid() is null or not exists (
    select 1 from public.profiles p where p.id=auth.uid() and p.status='active'
  ) then
    raise exception 'active actor required for audit event' using errcode='42501';
  end if;
  if p_action='identity.freelancer_onboarded' then
    if p_target_type<>'profile' or p_target_id<>auth.uid() then
      raise exception 'invalid identity audit target' using errcode='42501';
    end if;
  elsif p_action='organization.created' then
    if p_target_type<>'organization' or not exists (
      select 1 from public.organizations o where o.id=p_target_id and o.created_by=auth.uid()
    ) then raise exception 'invalid organization audit target' using errcode='42501'; end if;
  elsif p_action='organization.invitation_created' then
    if p_target_type<>'invitation' or not exists (
      select 1 from public.organization_invitations i where i.id=p_target_id and i.invited_by=auth.uid()
    ) then raise exception 'invalid invitation audit target' using errcode='42501'; end if;
  elsif p_action='organization.membership_status_updated' then
    if p_target_type<>'organization_member' or not exists (
      select 1 from public.organization_members m
      where m.id=p_target_id and public.has_permission('organization.members.manage',m.organization_id)
    ) then raise exception 'invalid membership audit target' using errcode='42501'; end if;
  elsif p_action='verification.submitted' then
    if p_target_type<>'verification_case' or not exists (
      select 1 from public.verification_cases c where c.id=p_target_id and c.submitted_by=auth.uid()
    ) then raise exception 'invalid verification audit target' using errcode='42501'; end if;
  elsif p_action='verification.document_uploaded' then
    if p_target_type<>'verification_document' or not exists (
      select 1 from public.verification_documents d
      join public.verification_cases c on c.id=d.case_id
      where d.id=p_target_id and (
        c.submitted_by=auth.uid()
        or (c.subject_type='organization'
          and exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=c.subject_id)
          and public.has_permission('verification.submit',c.subject_id))
      )
    ) then raise exception 'invalid verification document audit target' using errcode='42501'; end if;
  else
    raise exception 'unsupported audit action' using errcode='22023';
  end if;
  insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
    values(auth.uid(),p_action,p_target_type,p_target_id,coalesce(p_metadata,'{}'::jsonb));
end;
$$;

create or replace function public.provision_platform_role(p_user_id uuid,p_role_id text,p_reason text)
returns void language plpgsql security definer
set search_path=pg_catalog,public,auth as $$
begin
  if coalesce(auth.role(),'')<>'service_role' then
    raise exception 'service role provisioning required' using errcode='42501';
  end if;
  if coalesce(trim(p_reason),'')='' then raise exception 'platform role provisioning reason required' using errcode='22023'; end if;
  if not exists(select 1 from public.profiles where id=p_user_id and status='active') then
    raise exception 'active user profile required' using errcode='22023';
  end if;
  if not exists(select 1 from public.roles where id=p_role_id and scope='platform') then
    raise exception 'invalid platform role' using errcode='22023';
  end if;
  insert into public.user_role_assignments(user_id,role_id,status,created_by)
    values(p_user_id,p_role_id,'active',null)
    on conflict(user_id,role_id,organization_id) do update set status='active';
  insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
    values(null,'platform.role_provisioned','profile',p_user_id,
      jsonb_build_object('role_id',p_role_id,'reason',p_reason));
end;
$$;

create or replace function public.set_profile_status(p_user_id uuid,p_status text,p_reason text)
returns void language plpgsql security definer set search_path=pg_catalog,public,auth as $$
begin
 if coalesce(auth.role(),'')<>'service_role' then raise exception 'service role required' using errcode='42501'; end if;
 if p_status not in ('active','suspended','deleted') or coalesce(trim(p_reason),'')='' then raise exception 'valid status and reason required' using errcode='22023'; end if;
 update public.profiles set status=p_status,updated_at=now() where id=p_user_id;
 if not found then raise exception 'profile not found' using errcode='P0002'; end if;
 insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata) values(null,'identity.profile_status_changed','profile',p_user_id,jsonb_build_object('status',p_status,'reason',p_reason));
end; $$;

create or replace function public.provision_resource_assignment(
  p_user_id uuid,p_resource_type text,p_resource_id uuid,p_organization_id uuid,p_role_id text,p_reason text
)
returns uuid language plpgsql security definer
set search_path=pg_catalog,public,auth as $$
declare v_id uuid;
begin
  if coalesce(auth.role(),'')<>'service_role' then raise exception 'service role resource assignment required' using errcode='42501'; end if;
  if coalesce(trim(p_reason),'')='' or p_resource_type !~ '^[a-z][a-z0-9_]{1,63}$' then raise exception 'valid resource assignment reason and type required' using errcode='22023'; end if;
  if not exists(select 1 from public.profiles where id=p_user_id and status='active') then raise exception 'active user profile required' using errcode='22023'; end if;
  if not exists(select 1 from public.roles where id=p_role_id and scope in ('persona','organization')) then raise exception 'resource assignment role must be persona or organization scope' using errcode='22023'; end if;
  insert into public.resource_assignments(resource_type,resource_id,organization_id,user_id,role_id,assigned_by,reason)
    values(p_resource_type,p_resource_id,p_organization_id,p_user_id,p_role_id,null,p_reason)
    on conflict(resource_type,resource_id,user_id,role_id) do update set status='active',reason=excluded.reason,assigned_by=null
    returning id into v_id;
  insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
    values(null,'identity.resource_assignment_provisioned','resource_assignment',v_id,
      jsonb_build_object('user_id',p_user_id,'resource_type',p_resource_type,'resource_id',p_resource_id,
        'organization_id',p_organization_id,'role_id',p_role_id,'reason',p_reason));
  return v_id;
end;
$$;

create or replace function public.create_profile_for_auth_user()
returns trigger language plpgsql security definer
set search_path=pg_catalog,public as $$
begin
  insert into public.profiles(id,display_name)
    values(new.id,nullif(new.raw_user_meta_data->>'full_name','')) on conflict(id) do nothing;
  insert into public.user_preferences(user_id) values(new.id) on conflict(user_id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created_profile on auth.users;
create trigger on_auth_user_created_profile after insert on auth.users
for each row execute function public.create_profile_for_auth_user();

alter table public.profiles enable row level security;
alter table public.user_preferences enable row level security;
alter table public.roles enable row level security;
alter table public.permissions enable row level security;
alter table public.role_permissions enable row level security;
alter table public.organizations enable row level security;
alter table public.organization_members enable row level security;
alter table public.organization_invitations enable row level security;
alter table public.user_role_assignments enable row level security;
alter table public.resource_assignments enable row level security;
alter table public.verification_cases enable row level security;
alter table public.verification_documents enable row level security;
alter table public.audit_events enable row level security;

create policy profiles_select_self on public.profiles for select to authenticated,egvox_api
  using (id=auth.uid() or exists (
    select 1 from public.organization_members m where m.user_id=profiles.id and m.status='active'
      and exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=m.organization_id) and public.has_permission('organization.members.read',m.organization_id)
  ));
create policy profiles_update_self on public.profiles for update to authenticated,egvox_api
  using (id=auth.uid() and status='active') with check (id=auth.uid() and status='active');
create policy preferences_self on public.user_preferences for all to authenticated,egvox_api
  using (user_id=auth.uid())
  with check (user_id=auth.uid() and (active_organization_id is null or public.is_active_org_member(active_organization_id) or public.has_permission('organization.read',active_organization_id) or exists(select 1 from public.resource_assignments ra where ra.user_id=auth.uid() and ra.organization_id=active_organization_id and ra.status='active')));
create policy roles_read on public.roles for select to authenticated,egvox_api using (true);
create policy permissions_read on public.permissions for select to authenticated,egvox_api using (true);
create policy role_permissions_read on public.role_permissions for select to authenticated,egvox_api using (true);

create policy organizations_read_member on public.organizations for select to authenticated,egvox_api
  using (public.is_active_org_member(id) or public.has_permission('organization.read',id) or exists(select 1 from public.resource_assignments ra where ra.user_id=auth.uid() and ra.organization_id=id and ra.status='active') and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active'));
create policy organizations_create_self on public.organizations for insert to authenticated,egvox_api
  with check (created_by=auth.uid() and verification_status='submitted' and catalog_publishing_enabled=false
    and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active'));
create policy organizations_update_manager on public.organizations for update to authenticated,egvox_api
  using (exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=id) and public.has_permission('organization.manage',id))
  with check (exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=id) and public.has_permission('organization.manage',id) and catalog_publishing_enabled=false);

create policy members_read on public.organization_members for select to authenticated,egvox_api
  using (exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active') and (user_id=auth.uid() or (exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=organization_id) and public.has_permission('organization.members.read',organization_id))));
create policy members_create_owner on public.organization_members for insert to authenticated,egvox_api
  with check (user_id=auth.uid() and created_by=auth.uid() and status='active'
    and public.organization_owner_role_valid(organization_id,role_id)
    and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active'));
create policy members_manage on public.organization_members for update to authenticated,egvox_api
  using (exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=organization_id) and public.has_permission('organization.members.manage',organization_id)
    and role_id not in ('vendor_owner','enterprise_owner'))
  with check (exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=organization_id) and public.has_permission('organization.members.manage',organization_id)
    and role_id not in ('vendor_owner','enterprise_owner'));

create policy invitations_read on public.organization_invitations for select to authenticated,egvox_api
  using (exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active') and ((exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=organization_id) and public.has_permission('organization.members.read',organization_id))
    or lower(email)=lower(coalesce(auth.jwt()->>'email',''))));
create policy invitations_create on public.organization_invitations for insert to authenticated,egvox_api
  with check (exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=organization_id) and public.has_permission('organization.members.invite',organization_id)
    and invited_by=auth.uid() and status='pending'
    and exists(select 1 from public.organizations o where o.id=organization_id
      and ((o.kind='vendor' and role_id in ('vendor_admin','vendor_project_manager'))
        or (o.kind='enterprise' and role_id='enterprise_member'))));

create policy role_assignments_read_self on public.user_role_assignments for select to authenticated,egvox_api
  using (user_id=auth.uid() and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active'));
create policy resource_assignments_read_self on public.resource_assignments for select to authenticated,egvox_api
  using (user_id=auth.uid() and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active'));
create policy role_assignments_freelancer_self on public.user_role_assignments for insert to authenticated,egvox_api
  with check (user_id=auth.uid() and created_by=auth.uid() and organization_id is null
    and role_id in ('freelancer_contributor','freelancer_annotator','freelancer_qa_specialist')
    and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active'));

create policy verification_read on public.verification_cases for select to authenticated,egvox_api
  using (exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active') and (submitted_by=auth.uid()
    or (subject_type='freelancer' and subject_id=auth.uid())
    or (subject_type='organization' and public.is_active_org_member(subject_id) and exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=subject_id))
    or public.has_permission('verification.read',null)
    or public.has_permission('verification.review',null)));
create policy verification_draft_create on public.verification_cases for insert to authenticated,egvox_api with check (submitted_by=auth.uid() and status='draft' and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active') and ((subject_type='freelancer' and subject_id=auth.uid()) or (subject_type='organization' and exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=subject_id) and public.has_permission('verification.submit',subject_id))));
create policy verification_submit on public.verification_cases for insert to authenticated,egvox_api
  with check (submitted_by=auth.uid() and status='submitted'
    and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active')
    and ((subject_type='freelancer' and subject_id=auth.uid())
      or (subject_type='organization' and exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=subject_id) and public.has_permission('verification.submit',subject_id))));
-- No direct UPDATE policy: verification decisions use the MFA-enforcing RPC.
create policy verification_docs_read on public.verification_documents for select to authenticated,egvox_api
  using (exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active') and (uploaded_by=auth.uid()
    or exists(select 1 from public.verification_cases c where c.id=case_id and (
      public.has_permission('verification.review',null)
      or (c.subject_type='organization'
        and exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=c.subject_id)
        and public.has_permission('verification.read',c.subject_id))
    ))));
create policy verification_docs_create on public.verification_documents for insert to authenticated,egvox_api
  with check (uploaded_by=auth.uid()
    and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active')
    and exists(select 1 from public.verification_cases c where c.id=case_id
      and c.status in ('draft','submitted') and (
        c.submitted_by=auth.uid()
        or (c.subject_type='organization'
          and exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=c.subject_id)
          and public.has_permission('verification.submit',c.subject_id))
      )));

create policy audit_read on public.audit_events for select to authenticated,egvox_api
  using (public.has_permission('platform.audit.read',null));

revoke all on public.profiles,public.user_preferences,public.roles,public.permissions,public.role_permissions,
  public.organizations,public.organization_members,public.organization_invitations,public.user_role_assignments,
  public.resource_assignments,public.verification_cases,public.verification_documents,public.audit_events
  from anon,authenticated;
grant select on public.profiles,public.user_preferences,public.roles,public.permissions,public.role_permissions,
  public.organizations,public.organization_members,public.organization_invitations,public.user_role_assignments,
  public.resource_assignments,public.verification_cases,public.verification_documents,public.audit_events
  to authenticated;
grant select on public.profiles,public.roles,public.permissions,public.role_permissions,
  public.resource_assignments,public.audit_events to egvox_api;
grant select,update(display_name,phone,country_code,city,bio,updated_at) on public.profiles to egvox_api;
grant select,insert,update(locale,timezone,active_organization_id,updated_at) on public.user_preferences to egvox_api;
grant select,insert,update(legal_name,trading_name,website,business_email,address,industry,contact_person,authorized_representative,business_purpose,updated_at)
  on public.organizations to egvox_api;
grant select,insert,update(status,updated_at) on public.organization_members to egvox_api;
grant select,insert on public.organization_invitations to egvox_api;
grant select,insert on public.user_role_assignments to egvox_api;
grant select on public.resource_assignments to egvox_api;
grant select,insert on public.verification_cases to egvox_api;
grant select,insert on public.verification_documents to egvox_api;
grant select on public.audit_events to egvox_api;


revoke execute on function public.has_permission(text,uuid),
  public.is_active_org_member(uuid),public.organization_owner_role_valid(uuid,text),
  public.has_resource_permission(text,text,uuid,uuid),
  public.accept_org_invitation(text,uuid),public.reject_org_invitation(text),
  public.mutate_org_invitation(uuid,uuid,text,text),public.submit_verification_case(uuid),
  public.review_verification_case(uuid,text,text),public.write_audit_event(text,text,uuid,jsonb)
  from public,anon,authenticated,egvox_api;
grant execute on function public.has_permission(text,uuid),
  public.is_active_org_member(uuid),public.organization_owner_role_valid(uuid,text),
  public.has_resource_permission(text,text,uuid,uuid)
  to authenticated,egvox_api;
grant execute on function public.accept_org_invitation(text,uuid),public.reject_org_invitation(text),
  public.mutate_org_invitation(uuid,uuid,text,text),public.submit_verification_case(uuid),
  public.review_verification_case(uuid,text,text),public.write_audit_event(text,text,uuid,jsonb)
  to egvox_api;
revoke execute on function public.provision_platform_role(uuid,text,text),
  public.provision_resource_assignment(uuid,text,uuid,uuid,text,text),
  public.set_profile_status(uuid,text,text)
  from public,anon,authenticated,egvox_api;
revoke execute on function public.create_profile_for_auth_user()
  from public,anon,authenticated,egvox_api;
grant execute on function public.provision_platform_role(uuid,text,text),
  public.set_profile_status(uuid,text,text),
  public.provision_resource_assignment(uuid,text,uuid,uuid,text,text)
  to service_role;

do $$
begin
  if to_regprocedure('public.rls_auto_enable()') is not null then
    execute 'revoke execute on function public.rls_auto_enable() from public, anon, authenticated, egvox_api';
  end if;
end;
$$;

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values ('verification-private','verification-private',false,10485760,
  array['application/pdf','image/jpeg','image/png'])
on conflict(id) do nothing;
do $$ begin
 if not exists(select 1 from storage.buckets where id='verification-private' and public=false and file_size_limit=10485760 and allowed_mime_types @> array['application/pdf','image/jpeg','image/png']) then raise exception 'verification-private bucket security mismatch'; end if;
end; $$;

-- No authenticated Storage policies: private document upload/download uses FastAPI and its backend-only service role.
commit;
 or p_limit not between 1 and 1000
     or p_window_seconds not between 1 and 86400 then
    raise exception 'invalid rate limit policy' using errcode='22023';
  end if;
  v_window := to_timestamp(floor(extract(epoch from clock_timestamp()) / p_window_seconds) * p_window_seconds);
  insert into public.identity_rate_limits(user_id,action,window_started_at,hit_count)
    values(v_uid,p_action,v_window,1)
    on conflict(user_id,action,window_started_at)
    do update set hit_count=public.identity_rate_limits.hit_count+1
    returning hit_count into v_hits;
  delete from public.identity_rate_limits where window_started_at < now()-interval '2 days';
  return v_hits <= p_limit;
end;
$;

create or replace function public.has_permission(p_permission text,p_organization_id uuid default null)
returns boolean language sql stable security definer
set search_path=pg_catalog,public,auth as $$
  select exists (
    select 1 from public.profiles p where p.id=auth.uid() and p.status='active'
  ) and (
    not exists (
      select 1 from public.user_role_assignments u join public.roles r on r.id=u.role_id
      where u.user_id=auth.uid() and u.organization_id is null
        and u.status='active' and r.scope='platform'
    )
    or (
      coalesce(auth.jwt()->>'aal','aal1')='aal2'
      and exists (
        select 1 from jsonb_array_elements(coalesce(auth.jwt()->'amr','[]'::jsonb)) as amr(value)
        where amr.value->>'method'='totp'
          and coalesce(amr.value->>'timestamp','') ~ '^[0-9]+
$$;

create or replace function public.has_resource_permission(
  p_permission text,p_resource_type text,p_resource_id uuid,p_organization_id uuid
)
returns boolean language sql stable security definer
set search_path=pg_catalog,public,auth as $$
  select exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active')
    and (
      public.has_permission(p_permission,null)
      or exists(
        select 1 from public.resource_assignments a
        join public.role_permissions rp on rp.role_id=a.role_id
        join public.user_preferences up on up.user_id=a.user_id and up.active_organization_id=a.organization_id
        where a.user_id=auth.uid() and a.resource_type=p_resource_type
          and a.resource_id=p_resource_id and a.organization_id=p_organization_id
          and a.status='active' and rp.permission_id=p_permission
      )
    );
$$;

create or replace function public.is_active_org_member(p_organization_id uuid)
returns boolean language sql stable security definer
set search_path=pg_catalog,public,auth as $$
  select exists (
    select 1 from public.organization_members m
    join public.profiles p on p.id=m.user_id
    where m.organization_id=p_organization_id and m.user_id=auth.uid()
      and m.status='active' and p.status='active'
  );
$$;

create or replace function public.organization_owner_role_valid(p_org_id uuid,p_role_id text)
returns boolean language sql stable security definer
set search_path=pg_catalog,public,auth as $$
  select exists (
    select 1 from public.organizations o
    where o.id=p_org_id and o.created_by=auth.uid()
      and ((o.kind='vendor' and p_role_id='vendor_owner')
        or (o.kind='enterprise' and p_role_id='enterprise_owner'))
  );
$$;

create or replace function public.accept_org_invitation(
  p_token_hash text,p_expected_organization_id uuid default null
)
returns uuid language plpgsql security definer
set search_path=pg_catalog,public,auth as $
declare
  v_inv public.organization_invitations%rowtype;
  v_uid uuid := auth.uid();
  v_email text := lower(coalesce(auth.jwt()->>'email',''));
begin
  if v_uid is null or v_email='' or not exists (
    select 1 from public.profiles p where p.id=v_uid and p.status='active'
  ) or not exists(select 1 from auth.users u where u.id=v_uid and u.email_confirmed_at is not null) then
    raise exception 'active authentication required' using errcode='28000';
  end if;
  select * into v_inv from public.organization_invitations
    where token_hash=p_token_hash for update;
  if not found then
    raise exception 'invitation invalid or expired' using errcode='22023';
  end if;
  -- Bind the path organization to the invitation before any membership mutation.
  if p_expected_organization_id is not null and v_inv.organization_id<>p_expected_organization_id then
    raise exception 'invitation organization mismatch' using errcode='42501';
  end if;
  if v_inv.status<>'pending' or v_inv.expires_at<=now() then
    raise exception 'invitation invalid or expired' using errcode='22023';
  end if;
  if lower(v_inv.email)<>v_email then
    raise exception 'invitation email mismatch' using errcode='42501';
  end if;
  if not exists (
    select 1 from public.organizations o where o.id=v_inv.organization_id
      and ((o.kind='vendor' and v_inv.role_id in ('vendor_admin','vendor_project_manager'))
        or (o.kind='enterprise' and v_inv.role_id='enterprise_member'))
  ) then
    raise exception 'invitation role does not match organization' using errcode='22023';
  end if;
  if exists(select 1 from public.organization_members m where m.organization_id=v_inv.organization_id and m.user_id=v_uid) then
    raise exception 'user is already an organization member' using errcode='23505';
  end if;
  insert into public.organization_members(organization_id,user_id,role_id,status,created_by)
    values(v_inv.organization_id,v_uid,v_inv.role_id,'active',v_inv.invited_by);
  update public.organization_invitations
    set status='accepted',accepted_by=v_uid,responded_at=now() where id=v_inv.id;
  insert into public.audit_events(actor_user_id,action,target_type,target_id)
    values(v_uid,'organization.invitation_accepted','invitation',v_inv.id);
  return v_inv.organization_id;
end;
$$;

create or replace function public.reject_org_invitation(p_token_hash text)
returns boolean language plpgsql security definer
set search_path=pg_catalog,public,auth as $$
declare
  v_inv public.organization_invitations%rowtype;
  v_uid uuid := auth.uid();
  v_email text := lower(coalesce(auth.jwt()->>'email',''));
begin
  select * into v_inv from public.organization_invitations
    where token_hash=p_token_hash for update;
  if not found or v_inv.status<>'pending' or v_inv.expires_at<=now() then
    raise exception 'invitation invalid or expired' using errcode='22023';
  end if;
  if v_uid is null or lower(v_inv.email)<>v_email or not exists (
    select 1 from public.profiles p where p.id=v_uid and p.status='active'
  ) or not exists(select 1 from auth.users u where u.id=v_uid and u.email_confirmed_at is not null) then
    raise exception 'invitation identity mismatch or inactive profile' using errcode='42501';
  end if;
  update public.organization_invitations set status='rejected',responded_at=now() where id=v_inv.id;
  insert into public.audit_events(actor_user_id,action,target_type,target_id)
    values(v_uid,'organization.invitation_rejected','invitation',v_inv.id);
  return true;
end;
$$;

create or replace function public.mutate_org_invitation(
  p_org_id uuid,p_invitation_id uuid,p_action text,p_new_hash text default null
)
returns boolean language plpgsql security definer
set search_path=pg_catalog,public,auth as $$
begin
  if not exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=p_org_id)
    or not public.has_permission('organization.members.invite',p_org_id) then
    raise exception 'permission denied' using errcode='42501';
  end if;
  if p_action='revoke' then
    update public.organization_invitations set status='revoked',responded_at=now()
      where id=p_invitation_id and organization_id=p_org_id and status='pending';
  elsif p_action='resend' and p_new_hash is not null and length(p_new_hash)=64 then
    update public.organization_invitations set token_hash=p_new_hash,status='pending',
      expires_at=now()+interval '7 days',responded_at=null
      where id=p_invitation_id and organization_id=p_org_id and status in ('pending','expired');
  else
    raise exception 'invalid invitation action' using errcode='22023';
  end if;
  if found then
    insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
      values(auth.uid(),'organization.invitation_'||p_action,'invitation',p_invitation_id,
        jsonb_build_object('organization_id',p_org_id));
  end if;
  return found;
end;
$$;

create or replace function public.submit_verification_case(p_case_id uuid)
returns table(id uuid,status text,submitted_at timestamptz)
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare v_case public.verification_cases%rowtype;
begin
 if auth.uid() is null or not exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active') then raise exception 'active profile required' using errcode='42501'; end if;
 select * into v_case from public.verification_cases where id=p_case_id and submitted_by=auth.uid() and status='draft' for update;
 if not found then raise exception 'verification draft not found' using errcode='P0002'; end if;
 if v_case.subject_type='freelancer' and v_case.subject_id<>auth.uid() then raise exception 'subject mismatch' using errcode='42501';
 elsif v_case.subject_type='organization' then
  if not exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=v_case.subject_id) or not public.has_permission('verification.submit',v_case.subject_id) then raise exception 'active organization permission required' using errcode='42501'; end if;
 end if;
 update public.verification_cases set status='submitted',submitted_at=now() where id=v_case.id returning * into v_case;
 insert into public.audit_events(actor_user_id,action,target_type,target_id) values(auth.uid(),'verification.submitted','verification_case',v_case.id);
 return query select v_case.id,v_case.status,v_case.submitted_at;
end; $$;

create or replace function public.review_verification_case(p_case_id uuid,p_status text,p_reason text)
returns table(id uuid,status text,review_reason text,reviewed_at timestamptz)
language plpgsql security definer
set search_path=pg_catalog,public,auth as $$
declare
  v_case public.verification_cases%rowtype;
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
  ) then
    raise exception 'recent MFA re-authentication required' using errcode='42501';
  end if;
  if p_status in ('changes_requested','rejected') and coalesce(trim(p_reason),'')='' then raise exception 'review reason is required' using errcode='22023'; end if;
  if not public.has_permission('verification.review',null) then
    raise exception 'permission denied' using errcode='42501';
  end if;
  if p_status not in ('under_review','changes_requested','approved','rejected') then
    raise exception 'invalid decision' using errcode='22023';
  end if;
  update public.verification_cases set status=p_status,review_reason=p_reason,
    reviewed_by=auth.uid(),reviewed_at=now()
    where id=p_case_id and status in ('submitted','under_review','changes_requested')
    returning * into v_case;
  if not found then raise exception 'reviewable case not found' using errcode='P0002'; end if;
  if v_case.submitted_by=auth.uid() then raise exception 'self-review is not permitted' using errcode='42501'; end if;
  if p_status='approved' and not exists(select 1 from public.verification_documents d where d.case_id=v_case.id) then raise exception 'verification documents required' using errcode='23514'; end if;
  if v_case.subject_type='organization' and p_status='under_review' then
    update public.organizations set verification_status='under_review',updated_at=now() where id=v_case.subject_id;
  elsif v_case.subject_type='organization' and p_status='approved' then
    update public.organizations set verification_status='approved',verified_at=now(),updated_at=now()
      where id=v_case.subject_id;
  elsif v_case.subject_type='organization' and p_status in ('changes_requested','rejected') then
    update public.organizations set verification_status=p_status,updated_at=now()
      where id=v_case.subject_id;
  end if;
  insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
    values(auth.uid(),'verification.decision','verification_case',v_case.id,
      jsonb_build_object('status',p_status,'reason',p_reason));
  return query select v_case.id,v_case.status,v_case.review_reason,v_case.reviewed_at;
end;
$$;

create or replace function public.write_audit_event(
  p_action text,p_target_type text,p_target_id uuid,p_metadata jsonb default '{}'::jsonb
)
returns void language plpgsql security definer
set search_path=pg_catalog,public,auth as $$
begin
  if auth.uid() is null or not exists (
    select 1 from public.profiles p where p.id=auth.uid() and p.status='active'
  ) then
    raise exception 'active actor required for audit event' using errcode='42501';
  end if;
  if p_action='identity.freelancer_onboarded' then
    if p_target_type<>'profile' or p_target_id<>auth.uid() then
      raise exception 'invalid identity audit target' using errcode='42501';
    end if;
  elsif p_action='organization.created' then
    if p_target_type<>'organization' or not exists (
      select 1 from public.organizations o where o.id=p_target_id and o.created_by=auth.uid()
    ) then raise exception 'invalid organization audit target' using errcode='42501'; end if;
  elsif p_action='organization.invitation_created' then
    if p_target_type<>'invitation' or not exists (
      select 1 from public.organization_invitations i where i.id=p_target_id and i.invited_by=auth.uid()
    ) then raise exception 'invalid invitation audit target' using errcode='42501'; end if;
  elsif p_action='organization.membership_status_updated' then
    if p_target_type<>'organization_member' or not exists (
      select 1 from public.organization_members m
      where m.id=p_target_id and public.has_permission('organization.members.manage',m.organization_id)
    ) then raise exception 'invalid membership audit target' using errcode='42501'; end if;
  elsif p_action='verification.submitted' then
    if p_target_type<>'verification_case' or not exists (
      select 1 from public.verification_cases c where c.id=p_target_id and c.submitted_by=auth.uid()
    ) then raise exception 'invalid verification audit target' using errcode='42501'; end if;
  elsif p_action='verification.document_uploaded' then
    if p_target_type<>'verification_document' or not exists (
      select 1 from public.verification_documents d
      join public.verification_cases c on c.id=d.case_id
      where d.id=p_target_id and (
        c.submitted_by=auth.uid()
        or (c.subject_type='organization'
          and exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=c.subject_id)
          and public.has_permission('verification.submit',c.subject_id))
      )
    ) then raise exception 'invalid verification document audit target' using errcode='42501'; end if;
  else
    raise exception 'unsupported audit action' using errcode='22023';
  end if;
  insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
    values(auth.uid(),p_action,p_target_type,p_target_id,coalesce(p_metadata,'{}'::jsonb));
end;
$$;

create or replace function public.provision_platform_role(p_user_id uuid,p_role_id text,p_reason text)
returns void language plpgsql security definer
set search_path=pg_catalog,public,auth as $$
begin
  if coalesce(auth.role(),'')<>'service_role' then
    raise exception 'service role provisioning required' using errcode='42501';
  end if;
  if coalesce(trim(p_reason),'')='' then raise exception 'platform role provisioning reason required' using errcode='22023'; end if;
  if not exists(select 1 from public.profiles where id=p_user_id and status='active') then
    raise exception 'active user profile required' using errcode='22023';
  end if;
  if not exists(select 1 from public.roles where id=p_role_id and scope='platform') then
    raise exception 'invalid platform role' using errcode='22023';
  end if;
  insert into public.user_role_assignments(user_id,role_id,status,created_by)
    values(p_user_id,p_role_id,'active',null)
    on conflict(user_id,role_id,organization_id) do update set status='active';
  insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
    values(null,'platform.role_provisioned','profile',p_user_id,
      jsonb_build_object('role_id',p_role_id,'reason',p_reason));
end;
$$;

create or replace function public.set_profile_status(p_user_id uuid,p_status text,p_reason text)
returns void language plpgsql security definer set search_path=pg_catalog,public,auth as $$
begin
 if coalesce(auth.role(),'')<>'service_role' then raise exception 'service role required' using errcode='42501'; end if;
 if p_status not in ('active','suspended','deleted') or coalesce(trim(p_reason),'')='' then raise exception 'valid status and reason required' using errcode='22023'; end if;
 update public.profiles set status=p_status,updated_at=now() where id=p_user_id;
 if not found then raise exception 'profile not found' using errcode='P0002'; end if;
 insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata) values(null,'identity.profile_status_changed','profile',p_user_id,jsonb_build_object('status',p_status,'reason',p_reason));
end; $$;

create or replace function public.provision_resource_assignment(
  p_user_id uuid,p_resource_type text,p_resource_id uuid,p_organization_id uuid,p_role_id text,p_reason text
)
returns uuid language plpgsql security definer
set search_path=pg_catalog,public,auth as $$
declare v_id uuid;
begin
  if coalesce(auth.role(),'')<>'service_role' then raise exception 'service role resource assignment required' using errcode='42501'; end if;
  if coalesce(trim(p_reason),'')='' or p_resource_type !~ '^[a-z][a-z0-9_]{1,63}$' then raise exception 'valid resource assignment reason and type required' using errcode='22023'; end if;
  if not exists(select 1 from public.profiles where id=p_user_id and status='active') then raise exception 'active user profile required' using errcode='22023'; end if;
  if not exists(select 1 from public.roles where id=p_role_id and scope in ('persona','organization')) then raise exception 'resource assignment role must be persona or organization scope' using errcode='22023'; end if;
  insert into public.resource_assignments(resource_type,resource_id,organization_id,user_id,role_id,assigned_by,reason)
    values(p_resource_type,p_resource_id,p_organization_id,p_user_id,p_role_id,null,p_reason)
    on conflict(resource_type,resource_id,user_id,role_id) do update set status='active',reason=excluded.reason,assigned_by=null
    returning id into v_id;
  insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
    values(null,'identity.resource_assignment_provisioned','resource_assignment',v_id,
      jsonb_build_object('user_id',p_user_id,'resource_type',p_resource_type,'resource_id',p_resource_id,
        'organization_id',p_organization_id,'role_id',p_role_id,'reason',p_reason));
  return v_id;
end;
$$;

create or replace function public.create_profile_for_auth_user()
returns trigger language plpgsql security definer
set search_path=pg_catalog,public as $$
begin
  insert into public.profiles(id,display_name)
    values(new.id,nullif(new.raw_user_meta_data->>'full_name','')) on conflict(id) do nothing;
  insert into public.user_preferences(user_id) values(new.id) on conflict(user_id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created_profile on auth.users;
create trigger on_auth_user_created_profile after insert on auth.users
for each row execute function public.create_profile_for_auth_user();

alter table public.profiles enable row level security;
alter table public.user_preferences enable row level security;
alter table public.roles enable row level security;
alter table public.permissions enable row level security;
alter table public.role_permissions enable row level security;
alter table public.organizations enable row level security;
alter table public.organization_members enable row level security;
alter table public.organization_invitations enable row level security;
alter table public.user_role_assignments enable row level security;
alter table public.resource_assignments enable row level security;
alter table public.verification_cases enable row level security;
alter table public.verification_documents enable row level security;
alter table public.audit_events enable row level security;

create policy profiles_select_self on public.profiles for select to authenticated,egvox_api
  using (id=auth.uid() or exists (
    select 1 from public.organization_members m where m.user_id=profiles.id and m.status='active'
      and exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=m.organization_id) and public.has_permission('organization.members.read',m.organization_id)
  ));
create policy profiles_update_self on public.profiles for update to authenticated,egvox_api
  using (id=auth.uid() and status='active') with check (id=auth.uid() and status='active');
create policy preferences_self on public.user_preferences for all to authenticated,egvox_api
  using (user_id=auth.uid())
  with check (user_id=auth.uid() and (active_organization_id is null or public.is_active_org_member(active_organization_id) or public.has_permission('organization.read',active_organization_id) or exists(select 1 from public.resource_assignments ra where ra.user_id=auth.uid() and ra.organization_id=active_organization_id and ra.status='active')));
create policy roles_read on public.roles for select to authenticated,egvox_api using (true);
create policy permissions_read on public.permissions for select to authenticated,egvox_api using (true);
create policy role_permissions_read on public.role_permissions for select to authenticated,egvox_api using (true);

create policy organizations_read_member on public.organizations for select to authenticated,egvox_api
  using (public.is_active_org_member(id) or public.has_permission('organization.read',id) or exists(select 1 from public.resource_assignments ra where ra.user_id=auth.uid() and ra.organization_id=id and ra.status='active') and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active'));
create policy organizations_create_self on public.organizations for insert to authenticated,egvox_api
  with check (created_by=auth.uid() and verification_status='submitted' and catalog_publishing_enabled=false
    and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active'));
create policy organizations_update_manager on public.organizations for update to authenticated,egvox_api
  using (exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=id) and public.has_permission('organization.manage',id))
  with check (exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=id) and public.has_permission('organization.manage',id) and catalog_publishing_enabled=false);

create policy members_read on public.organization_members for select to authenticated,egvox_api
  using (exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active') and (user_id=auth.uid() or (exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=organization_id) and public.has_permission('organization.members.read',organization_id))));
create policy members_create_owner on public.organization_members for insert to authenticated,egvox_api
  with check (user_id=auth.uid() and created_by=auth.uid() and status='active'
    and public.organization_owner_role_valid(organization_id,role_id)
    and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active'));
create policy members_manage on public.organization_members for update to authenticated,egvox_api
  using (exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=organization_id) and public.has_permission('organization.members.manage',organization_id)
    and role_id not in ('vendor_owner','enterprise_owner'))
  with check (exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=organization_id) and public.has_permission('organization.members.manage',organization_id)
    and role_id not in ('vendor_owner','enterprise_owner'));

create policy invitations_read on public.organization_invitations for select to authenticated,egvox_api
  using (exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active') and ((exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=organization_id) and public.has_permission('organization.members.read',organization_id))
    or lower(email)=lower(coalesce(auth.jwt()->>'email',''))));
create policy invitations_create on public.organization_invitations for insert to authenticated,egvox_api
  with check (exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=organization_id) and public.has_permission('organization.members.invite',organization_id)
    and invited_by=auth.uid() and status='pending'
    and exists(select 1 from public.organizations o where o.id=organization_id
      and ((o.kind='vendor' and role_id in ('vendor_admin','vendor_project_manager'))
        or (o.kind='enterprise' and role_id='enterprise_member'))));

create policy role_assignments_read_self on public.user_role_assignments for select to authenticated,egvox_api
  using (user_id=auth.uid() and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active'));
create policy resource_assignments_read_self on public.resource_assignments for select to authenticated,egvox_api
  using (user_id=auth.uid() and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active'));
create policy role_assignments_freelancer_self on public.user_role_assignments for insert to authenticated,egvox_api
  with check (user_id=auth.uid() and created_by=auth.uid() and organization_id is null
    and role_id in ('freelancer_contributor','freelancer_annotator','freelancer_qa_specialist')
    and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active'));

create policy verification_read on public.verification_cases for select to authenticated,egvox_api
  using (exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active') and (submitted_by=auth.uid()
    or (subject_type='freelancer' and subject_id=auth.uid())
    or (subject_type='organization' and public.is_active_org_member(subject_id) and exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=subject_id))
    or public.has_permission('verification.read',null)
    or public.has_permission('verification.review',null)));
create policy verification_draft_create on public.verification_cases for insert to authenticated,egvox_api with check (submitted_by=auth.uid() and status='draft' and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active') and ((subject_type='freelancer' and subject_id=auth.uid()) or (subject_type='organization' and exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=subject_id) and public.has_permission('verification.submit',subject_id))));
create policy verification_submit on public.verification_cases for insert to authenticated,egvox_api
  with check (submitted_by=auth.uid() and status='submitted'
    and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active')
    and ((subject_type='freelancer' and subject_id=auth.uid())
      or (subject_type='organization' and exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=subject_id) and public.has_permission('verification.submit',subject_id))));
-- No direct UPDATE policy: verification decisions use the MFA-enforcing RPC.
create policy verification_docs_read on public.verification_documents for select to authenticated,egvox_api
  using (exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active') and (uploaded_by=auth.uid()
    or exists(select 1 from public.verification_cases c where c.id=case_id and (
      public.has_permission('verification.review',null)
      or (c.subject_type='organization'
        and exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=c.subject_id)
        and public.has_permission('verification.read',c.subject_id))
    ))));
create policy verification_docs_create on public.verification_documents for insert to authenticated,egvox_api
  with check (uploaded_by=auth.uid()
    and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active')
    and exists(select 1 from public.verification_cases c where c.id=case_id
      and c.status in ('draft','submitted') and (
        c.submitted_by=auth.uid()
        or (c.subject_type='organization'
          and exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=c.subject_id)
          and public.has_permission('verification.submit',c.subject_id))
      )));

create policy audit_read on public.audit_events for select to authenticated,egvox_api
  using (public.has_permission('platform.audit.read',null));

revoke all on public.profiles,public.user_preferences,public.roles,public.permissions,public.role_permissions,
  public.organizations,public.organization_members,public.organization_invitations,public.user_role_assignments,
  public.resource_assignments,public.verification_cases,public.verification_documents,public.audit_events
  from anon,authenticated;
grant select on public.profiles,public.user_preferences,public.roles,public.permissions,public.role_permissions,
  public.organizations,public.organization_members,public.organization_invitations,public.user_role_assignments,
  public.resource_assignments,public.verification_cases,public.verification_documents,public.audit_events
  to authenticated;
grant select on public.profiles,public.roles,public.permissions,public.role_permissions,
  public.resource_assignments,public.audit_events to egvox_api;
grant select,update(display_name,phone,country_code,city,bio,updated_at) on public.profiles to egvox_api;
grant select,insert,update(locale,timezone,active_organization_id,updated_at) on public.user_preferences to egvox_api;
grant select,insert,update(legal_name,trading_name,website,business_email,address,industry,contact_person,authorized_representative,business_purpose,updated_at)
  on public.organizations to egvox_api;
grant select,insert,update(status,updated_at) on public.organization_members to egvox_api;
grant select,insert on public.organization_invitations to egvox_api;
grant select,insert on public.user_role_assignments to egvox_api;
grant select on public.resource_assignments to egvox_api;
grant select,insert on public.verification_cases to egvox_api;
grant select,insert on public.verification_documents to egvox_api;
grant select on public.audit_events to egvox_api;


revoke execute on function public.has_permission(text,uuid),
  public.is_active_org_member(uuid),public.organization_owner_role_valid(uuid,text),
  public.has_resource_permission(text,text,uuid,uuid),
  public.accept_org_invitation(text,uuid),public.reject_org_invitation(text),
  public.mutate_org_invitation(uuid,uuid,text,text),public.submit_verification_case(uuid),
  public.review_verification_case(uuid,text,text),public.write_audit_event(text,text,uuid,jsonb)
  from public,anon,authenticated,egvox_api;
grant execute on function public.has_permission(text,uuid),
  public.is_active_org_member(uuid),public.organization_owner_role_valid(uuid,text),
  public.has_resource_permission(text,text,uuid,uuid)
  to authenticated,egvox_api;
grant execute on function public.accept_org_invitation(text,uuid),public.reject_org_invitation(text),
  public.mutate_org_invitation(uuid,uuid,text,text),public.submit_verification_case(uuid),
  public.review_verification_case(uuid,text,text),public.write_audit_event(text,text,uuid,jsonb)
  to egvox_api;
revoke execute on function public.provision_platform_role(uuid,text,text),
  public.provision_resource_assignment(uuid,text,uuid,uuid,text,text),
  public.set_profile_status(uuid,text,text)
  from public,anon,authenticated,egvox_api;
revoke execute on function public.create_profile_for_auth_user()
  from public,anon,authenticated,egvox_api;
grant execute on function public.provision_platform_role(uuid,text,text),
  public.set_profile_status(uuid,text,text),
  public.provision_resource_assignment(uuid,text,uuid,uuid,text,text)
  to service_role;

do $$
begin
  if to_regprocedure('public.rls_auto_enable()') is not null then
    execute 'revoke execute on function public.rls_auto_enable() from public, anon, authenticated, egvox_api';
  end if;
end;
$$;

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values ('verification-private','verification-private',false,10485760,
  array['application/pdf','image/jpeg','image/png'])
on conflict(id) do nothing;
do $$ begin
 if not exists(select 1 from storage.buckets where id='verification-private' and public=false and file_size_limit=10485760 and allowed_mime_types @> array['application/pdf','image/jpeg','image/png']) then raise exception 'verification-private bucket security mismatch'; end if;
end; $$;

-- No authenticated Storage policies: private document upload/download uses FastAPI and its backend-only service role.
commit;
),
  window_started_at timestamptz not null,
  hit_count integer not null default 0 check (hit_count > 0),
  primary key(user_id,action,window_started_at)
);
create index identity_rate_limits_window_idx on public.identity_rate_limits(window_started_at);

insert into public.roles (id,scope,display_name,is_privileged) values
  ('guest','persona','Guest',false),
  ('freelancer_contributor','persona','Freelancer Contributor',false),
  ('freelancer_annotator','persona','Freelancer Annotator',false),
  ('freelancer_qa_specialist','persona','Freelancer QA Specialist',false),
  ('vendor_owner','organization','Vendor Owner',false),
  ('vendor_admin','organization','Vendor Admin',false),
  ('vendor_project_manager','organization','Vendor Project Manager',false),
  ('enterprise_owner','organization','Enterprise Owner',false),
  ('enterprise_member','organization','Enterprise Member',false),
  ('platform_sales_partnership','platform','Platform Sales/Partnership',true),
  ('platform_project_manager','platform','Platform Project Manager',true),
  ('data_operations','platform','Data Operations',true),
  ('qa_reviewer','platform','QA Reviewer',true),
  ('finance_operator','platform','Finance Operator',true),
  ('trust_safety','platform','Trust & Safety',true),
  ('compliance_officer','platform','Compliance Officer',true),
  ('super_admin','platform','Super Admin',true);

insert into public.permissions (id,description) values
  ('profile.read','Read own profile'),
  ('profile.write','Update own profile'),
  ('organization.read','Read organization'),
  ('organization.manage','Manage organization profile'),
  ('organization.members.read','Read organization members'),
  ('organization.members.invite','Invite organization members'),
  ('organization.members.manage','Manage organization memberships'),
  ('verification.submit','Submit verification'),
  ('verification.read','Read verification status'),
  ('verification.review','Review verification cases'),
  ('platform.identity.manage','Manage platform identity'),
  ('platform.audit.read','Read platform audit trail'),
  ('resource.read','Read explicitly assigned resources'),
  ('resource.contribute','Contribute to explicitly assigned resources'),
  ('resource.annotate','Annotate explicitly assigned resources'),
  ('resource.review','Review explicitly assigned resources'),
  ('resource.manage','Manage resources within assigned scope');

insert into public.role_permissions(role_id,permission_id)
  select 'super_admin', id from public.permissions;
insert into public.role_permissions(role_id,permission_id) values
  ('freelancer_contributor','profile.read'),('freelancer_contributor','profile.write'),
  ('freelancer_contributor','verification.submit'),('freelancer_contributor','verification.read'),
  ('freelancer_annotator','profile.read'),('freelancer_annotator','profile.write'),
  ('freelancer_annotator','verification.submit'),('freelancer_annotator','verification.read'),
  ('freelancer_qa_specialist','profile.read'),('freelancer_qa_specialist','profile.write'),
  ('freelancer_qa_specialist','verification.submit'),('freelancer_qa_specialist','verification.read'),
  ('vendor_owner','profile.read'),('vendor_owner','profile.write'),('vendor_owner','organization.read'),
  ('vendor_owner','organization.manage'),('vendor_owner','organization.members.read'),
  ('vendor_owner','organization.members.invite'),('vendor_owner','organization.members.manage'),
  ('vendor_owner','verification.submit'),('vendor_owner','verification.read'),
  ('vendor_admin','organization.read'),('vendor_admin','organization.manage'),
  ('vendor_admin','organization.members.read'),('vendor_admin','organization.members.invite'),
  ('vendor_admin','organization.members.manage'),('vendor_admin','verification.submit'),('vendor_admin','verification.read'),
  ('vendor_project_manager','organization.read'),('vendor_project_manager','organization.members.read'),
  ('enterprise_owner','profile.read'),('enterprise_owner','profile.write'),
  ('enterprise_owner','organization.read'),('enterprise_owner','organization.manage'),
  ('enterprise_owner','organization.members.read'),('enterprise_owner','organization.members.invite'),
  ('enterprise_owner','organization.members.manage'),('enterprise_owner','verification.submit'),
  ('enterprise_owner','verification.read'),
  ('enterprise_member','organization.read'),('enterprise_member','organization.members.read'),
  ('platform_sales_partnership','organization.read'),('platform_sales_partnership','verification.read'),
  ('platform_project_manager','verification.read'),('data_operations','verification.read'),
  ('qa_reviewer','verification.read'),('qa_reviewer','verification.review'),
  ('trust_safety','verification.read'),('trust_safety','verification.review'),
  ('compliance_officer','verification.read'),('compliance_officer','verification.review'),
  ('finance_operator','platform.audit.read');

insert into public.role_permissions(role_id,permission_id) values
  ('freelancer_contributor','resource.read'),('freelancer_contributor','resource.contribute'),
  ('freelancer_annotator','resource.read'),('freelancer_annotator','resource.annotate'),
  ('freelancer_qa_specialist','resource.read'),('freelancer_qa_specialist','resource.review'),
  ('vendor_owner','resource.read'),('vendor_owner','resource.manage'),
  ('vendor_admin','resource.read'),('vendor_admin','resource.manage'),
  ('vendor_project_manager','resource.read'),('vendor_project_manager','resource.manage'),
  ('enterprise_owner','resource.read'),('enterprise_owner','resource.manage'),
  ('enterprise_member','resource.read'),
  ('platform_sales_partnership','resource.read'),
  ('platform_project_manager','resource.read'),('platform_project_manager','resource.manage'),
  ('data_operations','resource.read'),('data_operations','resource.contribute'),
  ('qa_reviewer','resource.read'),('qa_reviewer','resource.review'),
  ('trust_safety','resource.read'),('trust_safety','resource.review'),
  ('compliance_officer','resource.read'),('compliance_officer','resource.review');

create or replace function public.has_permission(p_permission text,p_organization_id uuid default null)
returns boolean language sql stable security definer
set search_path=pg_catalog,public,auth as $$
  select exists (
    select 1 from public.profiles p where p.id=auth.uid() and p.status='active'
  ) and (
    not exists (
      select 1 from public.user_role_assignments u join public.roles r on r.id=u.role_id
      where u.user_id=auth.uid() and u.organization_id is null
        and u.status='active' and r.scope='platform'
    )
    or (
      coalesce(auth.jwt()->>'aal','aal1')='aal2'
      and exists (
        select 1 from jsonb_array_elements(coalesce(auth.jwt()->'amr','[]'::jsonb)) as amr(value)
        where amr.value->>'method'='totp'
          and coalesce(amr.value->>'timestamp','') ~ '^[0-9]+
$$;

create or replace function public.has_resource_permission(
  p_permission text,p_resource_type text,p_resource_id uuid,p_organization_id uuid
)
returns boolean language sql stable security definer
set search_path=pg_catalog,public,auth as $$
  select exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active')
    and (
      public.has_permission(p_permission,null)
      or exists(
        select 1 from public.resource_assignments a
        join public.role_permissions rp on rp.role_id=a.role_id
        join public.user_preferences up on up.user_id=a.user_id and up.active_organization_id=a.organization_id
        where a.user_id=auth.uid() and a.resource_type=p_resource_type
          and a.resource_id=p_resource_id and a.organization_id=p_organization_id
          and a.status='active' and rp.permission_id=p_permission
      )
    );
$$;

create or replace function public.is_active_org_member(p_organization_id uuid)
returns boolean language sql stable security definer
set search_path=pg_catalog,public,auth as $$
  select exists (
    select 1 from public.organization_members m
    join public.profiles p on p.id=m.user_id
    where m.organization_id=p_organization_id and m.user_id=auth.uid()
      and m.status='active' and p.status='active'
  );
$$;

create or replace function public.organization_owner_role_valid(p_org_id uuid,p_role_id text)
returns boolean language sql stable security definer
set search_path=pg_catalog,public,auth as $$
  select exists (
    select 1 from public.organizations o
    where o.id=p_org_id and o.created_by=auth.uid()
      and ((o.kind='vendor' and p_role_id='vendor_owner')
        or (o.kind='enterprise' and p_role_id='enterprise_owner'))
  );
$$;

create or replace function public.accept_org_invitation(
  p_token_hash text,p_expected_organization_id uuid default null
)
returns uuid language plpgsql security definer
set search_path=pg_catalog,public,auth as $
declare
  v_inv public.organization_invitations%rowtype;
  v_uid uuid := auth.uid();
  v_email text := lower(coalesce(auth.jwt()->>'email',''));
begin
  if v_uid is null or v_email='' or not exists (
    select 1 from public.profiles p where p.id=v_uid and p.status='active'
  ) or not exists(select 1 from auth.users u where u.id=v_uid and u.email_confirmed_at is not null) then
    raise exception 'active authentication required' using errcode='28000';
  end if;
  select * into v_inv from public.organization_invitations
    where token_hash=p_token_hash for update;
  if not found then
    raise exception 'invitation invalid or expired' using errcode='22023';
  end if;
  -- Bind the path organization to the invitation before any membership mutation.
  if p_expected_organization_id is not null and v_inv.organization_id<>p_expected_organization_id then
    raise exception 'invitation organization mismatch' using errcode='42501';
  end if;
  if v_inv.status<>'pending' or v_inv.expires_at<=now() then
    raise exception 'invitation invalid or expired' using errcode='22023';
  end if;
  if lower(v_inv.email)<>v_email then
    raise exception 'invitation email mismatch' using errcode='42501';
  end if;
  if not exists (
    select 1 from public.organizations o where o.id=v_inv.organization_id
      and ((o.kind='vendor' and v_inv.role_id in ('vendor_admin','vendor_project_manager'))
        or (o.kind='enterprise' and v_inv.role_id='enterprise_member'))
  ) then
    raise exception 'invitation role does not match organization' using errcode='22023';
  end if;
  if exists(select 1 from public.organization_members m where m.organization_id=v_inv.organization_id and m.user_id=v_uid) then
    raise exception 'user is already an organization member' using errcode='23505';
  end if;
  insert into public.organization_members(organization_id,user_id,role_id,status,created_by)
    values(v_inv.organization_id,v_uid,v_inv.role_id,'active',v_inv.invited_by);
  update public.organization_invitations
    set status='accepted',accepted_by=v_uid,responded_at=now() where id=v_inv.id;
  insert into public.audit_events(actor_user_id,action,target_type,target_id)
    values(v_uid,'organization.invitation_accepted','invitation',v_inv.id);
  return v_inv.organization_id;
end;
$$;

create or replace function public.reject_org_invitation(p_token_hash text)
returns boolean language plpgsql security definer
set search_path=pg_catalog,public,auth as $$
declare
  v_inv public.organization_invitations%rowtype;
  v_uid uuid := auth.uid();
  v_email text := lower(coalesce(auth.jwt()->>'email',''));
begin
  select * into v_inv from public.organization_invitations
    where token_hash=p_token_hash for update;
  if not found or v_inv.status<>'pending' or v_inv.expires_at<=now() then
    raise exception 'invitation invalid or expired' using errcode='22023';
  end if;
  if v_uid is null or lower(v_inv.email)<>v_email or not exists (
    select 1 from public.profiles p where p.id=v_uid and p.status='active'
  ) or not exists(select 1 from auth.users u where u.id=v_uid and u.email_confirmed_at is not null) then
    raise exception 'invitation identity mismatch or inactive profile' using errcode='42501';
  end if;
  update public.organization_invitations set status='rejected',responded_at=now() where id=v_inv.id;
  insert into public.audit_events(actor_user_id,action,target_type,target_id)
    values(v_uid,'organization.invitation_rejected','invitation',v_inv.id);
  return true;
end;
$$;

create or replace function public.mutate_org_invitation(
  p_org_id uuid,p_invitation_id uuid,p_action text,p_new_hash text default null
)
returns boolean language plpgsql security definer
set search_path=pg_catalog,public,auth as $$
begin
  if not exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=p_org_id)
    or not public.has_permission('organization.members.invite',p_org_id) then
    raise exception 'permission denied' using errcode='42501';
  end if;
  if p_action='revoke' then
    update public.organization_invitations set status='revoked',responded_at=now()
      where id=p_invitation_id and organization_id=p_org_id and status='pending';
  elsif p_action='resend' and p_new_hash is not null and length(p_new_hash)=64 then
    update public.organization_invitations set token_hash=p_new_hash,status='pending',
      expires_at=now()+interval '7 days',responded_at=null
      where id=p_invitation_id and organization_id=p_org_id and status in ('pending','expired');
  else
    raise exception 'invalid invitation action' using errcode='22023';
  end if;
  if found then
    insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
      values(auth.uid(),'organization.invitation_'||p_action,'invitation',p_invitation_id,
        jsonb_build_object('organization_id',p_org_id));
  end if;
  return found;
end;
$$;

create or replace function public.submit_verification_case(p_case_id uuid)
returns table(id uuid,status text,submitted_at timestamptz)
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare v_case public.verification_cases%rowtype;
begin
 if auth.uid() is null or not exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active') then raise exception 'active profile required' using errcode='42501'; end if;
 select * into v_case from public.verification_cases where id=p_case_id and submitted_by=auth.uid() and status='draft' for update;
 if not found then raise exception 'verification draft not found' using errcode='P0002'; end if;
 if v_case.subject_type='freelancer' and v_case.subject_id<>auth.uid() then raise exception 'subject mismatch' using errcode='42501';
 elsif v_case.subject_type='organization' then
  if not exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=v_case.subject_id) or not public.has_permission('verification.submit',v_case.subject_id) then raise exception 'active organization permission required' using errcode='42501'; end if;
 end if;
 update public.verification_cases set status='submitted',submitted_at=now() where id=v_case.id returning * into v_case;
 insert into public.audit_events(actor_user_id,action,target_type,target_id) values(auth.uid(),'verification.submitted','verification_case',v_case.id);
 return query select v_case.id,v_case.status,v_case.submitted_at;
end; $$;

create or replace function public.review_verification_case(p_case_id uuid,p_status text,p_reason text)
returns table(id uuid,status text,review_reason text,reviewed_at timestamptz)
language plpgsql security definer
set search_path=pg_catalog,public,auth as $$
declare
  v_case public.verification_cases%rowtype;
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
  ) then
    raise exception 'recent MFA re-authentication required' using errcode='42501';
  end if;
  if p_status in ('changes_requested','rejected') and coalesce(trim(p_reason),'')='' then raise exception 'review reason is required' using errcode='22023'; end if;
  if not public.has_permission('verification.review',null) then
    raise exception 'permission denied' using errcode='42501';
  end if;
  if p_status not in ('under_review','changes_requested','approved','rejected') then
    raise exception 'invalid decision' using errcode='22023';
  end if;
  update public.verification_cases set status=p_status,review_reason=p_reason,
    reviewed_by=auth.uid(),reviewed_at=now()
    where id=p_case_id and status in ('submitted','under_review','changes_requested')
    returning * into v_case;
  if not found then raise exception 'reviewable case not found' using errcode='P0002'; end if;
  if v_case.submitted_by=auth.uid() then raise exception 'self-review is not permitted' using errcode='42501'; end if;
  if p_status='approved' and not exists(select 1 from public.verification_documents d where d.case_id=v_case.id) then raise exception 'verification documents required' using errcode='23514'; end if;
  if v_case.subject_type='organization' and p_status='under_review' then
    update public.organizations set verification_status='under_review',updated_at=now() where id=v_case.subject_id;
  elsif v_case.subject_type='organization' and p_status='approved' then
    update public.organizations set verification_status='approved',verified_at=now(),updated_at=now()
      where id=v_case.subject_id;
  elsif v_case.subject_type='organization' and p_status in ('changes_requested','rejected') then
    update public.organizations set verification_status=p_status,updated_at=now()
      where id=v_case.subject_id;
  end if;
  insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
    values(auth.uid(),'verification.decision','verification_case',v_case.id,
      jsonb_build_object('status',p_status,'reason',p_reason));
  return query select v_case.id,v_case.status,v_case.review_reason,v_case.reviewed_at;
end;
$$;

create or replace function public.write_audit_event(
  p_action text,p_target_type text,p_target_id uuid,p_metadata jsonb default '{}'::jsonb
)
returns void language plpgsql security definer
set search_path=pg_catalog,public,auth as $$
begin
  if auth.uid() is null or not exists (
    select 1 from public.profiles p where p.id=auth.uid() and p.status='active'
  ) then
    raise exception 'active actor required for audit event' using errcode='42501';
  end if;
  if p_action='identity.freelancer_onboarded' then
    if p_target_type<>'profile' or p_target_id<>auth.uid() then
      raise exception 'invalid identity audit target' using errcode='42501';
    end if;
  elsif p_action='organization.created' then
    if p_target_type<>'organization' or not exists (
      select 1 from public.organizations o where o.id=p_target_id and o.created_by=auth.uid()
    ) then raise exception 'invalid organization audit target' using errcode='42501'; end if;
  elsif p_action='organization.invitation_created' then
    if p_target_type<>'invitation' or not exists (
      select 1 from public.organization_invitations i where i.id=p_target_id and i.invited_by=auth.uid()
    ) then raise exception 'invalid invitation audit target' using errcode='42501'; end if;
  elsif p_action='organization.membership_status_updated' then
    if p_target_type<>'organization_member' or not exists (
      select 1 from public.organization_members m
      where m.id=p_target_id and public.has_permission('organization.members.manage',m.organization_id)
    ) then raise exception 'invalid membership audit target' using errcode='42501'; end if;
  elsif p_action='verification.submitted' then
    if p_target_type<>'verification_case' or not exists (
      select 1 from public.verification_cases c where c.id=p_target_id and c.submitted_by=auth.uid()
    ) then raise exception 'invalid verification audit target' using errcode='42501'; end if;
  elsif p_action='verification.document_uploaded' then
    if p_target_type<>'verification_document' or not exists (
      select 1 from public.verification_documents d
      join public.verification_cases c on c.id=d.case_id
      where d.id=p_target_id and (
        c.submitted_by=auth.uid()
        or (c.subject_type='organization'
          and exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=c.subject_id)
          and public.has_permission('verification.submit',c.subject_id))
      )
    ) then raise exception 'invalid verification document audit target' using errcode='42501'; end if;
  else
    raise exception 'unsupported audit action' using errcode='22023';
  end if;
  insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
    values(auth.uid(),p_action,p_target_type,p_target_id,coalesce(p_metadata,'{}'::jsonb));
end;
$$;

create or replace function public.provision_platform_role(p_user_id uuid,p_role_id text,p_reason text)
returns void language plpgsql security definer
set search_path=pg_catalog,public,auth as $$
begin
  if coalesce(auth.role(),'')<>'service_role' then
    raise exception 'service role provisioning required' using errcode='42501';
  end if;
  if coalesce(trim(p_reason),'')='' then raise exception 'platform role provisioning reason required' using errcode='22023'; end if;
  if not exists(select 1 from public.profiles where id=p_user_id and status='active') then
    raise exception 'active user profile required' using errcode='22023';
  end if;
  if not exists(select 1 from public.roles where id=p_role_id and scope='platform') then
    raise exception 'invalid platform role' using errcode='22023';
  end if;
  insert into public.user_role_assignments(user_id,role_id,status,created_by)
    values(p_user_id,p_role_id,'active',null)
    on conflict(user_id,role_id,organization_id) do update set status='active';
  insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
    values(null,'platform.role_provisioned','profile',p_user_id,
      jsonb_build_object('role_id',p_role_id,'reason',p_reason));
end;
$$;

create or replace function public.set_profile_status(p_user_id uuid,p_status text,p_reason text)
returns void language plpgsql security definer set search_path=pg_catalog,public,auth as $$
begin
 if coalesce(auth.role(),'')<>'service_role' then raise exception 'service role required' using errcode='42501'; end if;
 if p_status not in ('active','suspended','deleted') or coalesce(trim(p_reason),'')='' then raise exception 'valid status and reason required' using errcode='22023'; end if;
 update public.profiles set status=p_status,updated_at=now() where id=p_user_id;
 if not found then raise exception 'profile not found' using errcode='P0002'; end if;
 insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata) values(null,'identity.profile_status_changed','profile',p_user_id,jsonb_build_object('status',p_status,'reason',p_reason));
end; $$;

create or replace function public.provision_resource_assignment(
  p_user_id uuid,p_resource_type text,p_resource_id uuid,p_organization_id uuid,p_role_id text,p_reason text
)
returns uuid language plpgsql security definer
set search_path=pg_catalog,public,auth as $$
declare v_id uuid;
begin
  if coalesce(auth.role(),'')<>'service_role' then raise exception 'service role resource assignment required' using errcode='42501'; end if;
  if coalesce(trim(p_reason),'')='' or p_resource_type !~ '^[a-z][a-z0-9_]{1,63}$' then raise exception 'valid resource assignment reason and type required' using errcode='22023'; end if;
  if not exists(select 1 from public.profiles where id=p_user_id and status='active') then raise exception 'active user profile required' using errcode='22023'; end if;
  if not exists(select 1 from public.roles where id=p_role_id and scope in ('persona','organization')) then raise exception 'resource assignment role must be persona or organization scope' using errcode='22023'; end if;
  insert into public.resource_assignments(resource_type,resource_id,organization_id,user_id,role_id,assigned_by,reason)
    values(p_resource_type,p_resource_id,p_organization_id,p_user_id,p_role_id,null,p_reason)
    on conflict(resource_type,resource_id,user_id,role_id) do update set status='active',reason=excluded.reason,assigned_by=null
    returning id into v_id;
  insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
    values(null,'identity.resource_assignment_provisioned','resource_assignment',v_id,
      jsonb_build_object('user_id',p_user_id,'resource_type',p_resource_type,'resource_id',p_resource_id,
        'organization_id',p_organization_id,'role_id',p_role_id,'reason',p_reason));
  return v_id;
end;
$$;

create or replace function public.create_profile_for_auth_user()
returns trigger language plpgsql security definer
set search_path=pg_catalog,public as $$
begin
  insert into public.profiles(id,display_name)
    values(new.id,nullif(new.raw_user_meta_data->>'full_name','')) on conflict(id) do nothing;
  insert into public.user_preferences(user_id) values(new.id) on conflict(user_id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created_profile on auth.users;
create trigger on_auth_user_created_profile after insert on auth.users
for each row execute function public.create_profile_for_auth_user();

alter table public.profiles enable row level security;
alter table public.user_preferences enable row level security;
alter table public.roles enable row level security;
alter table public.permissions enable row level security;
alter table public.role_permissions enable row level security;
alter table public.organizations enable row level security;
alter table public.organization_members enable row level security;
alter table public.organization_invitations enable row level security;
alter table public.user_role_assignments enable row level security;
alter table public.resource_assignments enable row level security;
alter table public.verification_cases enable row level security;
alter table public.verification_documents enable row level security;
alter table public.audit_events enable row level security;

create policy profiles_select_self on public.profiles for select to authenticated,egvox_api
  using (id=auth.uid() or exists (
    select 1 from public.organization_members m where m.user_id=profiles.id and m.status='active'
      and exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=m.organization_id) and public.has_permission('organization.members.read',m.organization_id)
  ));
create policy profiles_update_self on public.profiles for update to authenticated,egvox_api
  using (id=auth.uid() and status='active') with check (id=auth.uid() and status='active');
create policy preferences_self on public.user_preferences for all to authenticated,egvox_api
  using (user_id=auth.uid())
  with check (user_id=auth.uid() and (active_organization_id is null or public.is_active_org_member(active_organization_id) or public.has_permission('organization.read',active_organization_id) or exists(select 1 from public.resource_assignments ra where ra.user_id=auth.uid() and ra.organization_id=active_organization_id and ra.status='active')));
create policy roles_read on public.roles for select to authenticated,egvox_api using (true);
create policy permissions_read on public.permissions for select to authenticated,egvox_api using (true);
create policy role_permissions_read on public.role_permissions for select to authenticated,egvox_api using (true);

create policy organizations_read_member on public.organizations for select to authenticated,egvox_api
  using (public.is_active_org_member(id) or public.has_permission('organization.read',id) or exists(select 1 from public.resource_assignments ra where ra.user_id=auth.uid() and ra.organization_id=id and ra.status='active') and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active'));
create policy organizations_create_self on public.organizations for insert to authenticated,egvox_api
  with check (created_by=auth.uid() and verification_status='submitted' and catalog_publishing_enabled=false
    and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active'));
create policy organizations_update_manager on public.organizations for update to authenticated,egvox_api
  using (exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=id) and public.has_permission('organization.manage',id))
  with check (exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=id) and public.has_permission('organization.manage',id) and catalog_publishing_enabled=false);

create policy members_read on public.organization_members for select to authenticated,egvox_api
  using (exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active') and (user_id=auth.uid() or (exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=organization_id) and public.has_permission('organization.members.read',organization_id))));
create policy members_create_owner on public.organization_members for insert to authenticated,egvox_api
  with check (user_id=auth.uid() and created_by=auth.uid() and status='active'
    and public.organization_owner_role_valid(organization_id,role_id)
    and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active'));
create policy members_manage on public.organization_members for update to authenticated,egvox_api
  using (exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=organization_id) and public.has_permission('organization.members.manage',organization_id)
    and role_id not in ('vendor_owner','enterprise_owner'))
  with check (exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=organization_id) and public.has_permission('organization.members.manage',organization_id)
    and role_id not in ('vendor_owner','enterprise_owner'));

create policy invitations_read on public.organization_invitations for select to authenticated,egvox_api
  using (exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active') and ((exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=organization_id) and public.has_permission('organization.members.read',organization_id))
    or lower(email)=lower(coalesce(auth.jwt()->>'email',''))));
create policy invitations_create on public.organization_invitations for insert to authenticated,egvox_api
  with check (exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=organization_id) and public.has_permission('organization.members.invite',organization_id)
    and invited_by=auth.uid() and status='pending'
    and exists(select 1 from public.organizations o where o.id=organization_id
      and ((o.kind='vendor' and role_id in ('vendor_admin','vendor_project_manager'))
        or (o.kind='enterprise' and role_id='enterprise_member'))));

create policy role_assignments_read_self on public.user_role_assignments for select to authenticated,egvox_api
  using (user_id=auth.uid() and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active'));
create policy resource_assignments_read_self on public.resource_assignments for select to authenticated,egvox_api
  using (user_id=auth.uid() and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active'));
create policy role_assignments_freelancer_self on public.user_role_assignments for insert to authenticated,egvox_api
  with check (user_id=auth.uid() and created_by=auth.uid() and organization_id is null
    and role_id in ('freelancer_contributor','freelancer_annotator','freelancer_qa_specialist')
    and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active'));

create policy verification_read on public.verification_cases for select to authenticated,egvox_api
  using (exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active') and (submitted_by=auth.uid()
    or (subject_type='freelancer' and subject_id=auth.uid())
    or (subject_type='organization' and public.is_active_org_member(subject_id) and exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=subject_id))
    or public.has_permission('verification.read',null)
    or public.has_permission('verification.review',null)));
create policy verification_draft_create on public.verification_cases for insert to authenticated,egvox_api with check (submitted_by=auth.uid() and status='draft' and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active') and ((subject_type='freelancer' and subject_id=auth.uid()) or (subject_type='organization' and exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=subject_id) and public.has_permission('verification.submit',subject_id))));
create policy verification_submit on public.verification_cases for insert to authenticated,egvox_api
  with check (submitted_by=auth.uid() and status='submitted'
    and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active')
    and ((subject_type='freelancer' and subject_id=auth.uid())
      or (subject_type='organization' and exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=subject_id) and public.has_permission('verification.submit',subject_id))));
-- No direct UPDATE policy: verification decisions use the MFA-enforcing RPC.
create policy verification_docs_read on public.verification_documents for select to authenticated,egvox_api
  using (exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active') and (uploaded_by=auth.uid()
    or exists(select 1 from public.verification_cases c where c.id=case_id and (
      public.has_permission('verification.review',null)
      or (c.subject_type='organization'
        and exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=c.subject_id)
        and public.has_permission('verification.read',c.subject_id))
    ))));
create policy verification_docs_create on public.verification_documents for insert to authenticated,egvox_api
  with check (uploaded_by=auth.uid()
    and exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active')
    and exists(select 1 from public.verification_cases c where c.id=case_id
      and c.status in ('draft','submitted') and (
        c.submitted_by=auth.uid()
        or (c.subject_type='organization'
          and exists(select 1 from public.user_preferences up where up.user_id=auth.uid() and up.active_organization_id=c.subject_id)
          and public.has_permission('verification.submit',c.subject_id))
      )));

create policy audit_read on public.audit_events for select to authenticated,egvox_api
  using (public.has_permission('platform.audit.read',null));

revoke all on public.profiles,public.user_preferences,public.roles,public.permissions,public.role_permissions,
  public.organizations,public.organization_members,public.organization_invitations,public.user_role_assignments,
  public.resource_assignments,public.verification_cases,public.verification_documents,public.audit_events
  from anon,authenticated;
grant select on public.profiles,public.user_preferences,public.roles,public.permissions,public.role_permissions,
  public.organizations,public.organization_members,public.organization_invitations,public.user_role_assignments,
  public.resource_assignments,public.verification_cases,public.verification_documents,public.audit_events
  to authenticated;
grant select on public.profiles,public.roles,public.permissions,public.role_permissions,
  public.resource_assignments,public.audit_events to egvox_api;
grant select,update(display_name,phone,country_code,city,bio,updated_at) on public.profiles to egvox_api;
grant select,insert,update(locale,timezone,active_organization_id,updated_at) on public.user_preferences to egvox_api;
grant select,insert,update(legal_name,trading_name,website,business_email,address,industry,contact_person,authorized_representative,business_purpose,updated_at)
  on public.organizations to egvox_api;
grant select,insert,update(status,updated_at) on public.organization_members to egvox_api;
grant select,insert on public.organization_invitations to egvox_api;
grant select,insert on public.user_role_assignments to egvox_api;
grant select on public.resource_assignments to egvox_api;
grant select,insert on public.verification_cases to egvox_api;
grant select,insert on public.verification_documents to egvox_api;
grant select on public.audit_events to egvox_api;


revoke execute on function public.has_permission(text,uuid),
  public.is_active_org_member(uuid),public.organization_owner_role_valid(uuid,text),
  public.has_resource_permission(text,text,uuid,uuid),
  public.accept_org_invitation(text,uuid),public.reject_org_invitation(text),
  public.mutate_org_invitation(uuid,uuid,text,text),public.submit_verification_case(uuid),
  public.review_verification_case(uuid,text,text),public.write_audit_event(text,text,uuid,jsonb)
  from public,anon,authenticated,egvox_api;
grant execute on function public.has_permission(text,uuid),
  public.is_active_org_member(uuid),public.organization_owner_role_valid(uuid,text),
  public.has_resource_permission(text,text,uuid,uuid)
  to authenticated,egvox_api;
grant execute on function public.accept_org_invitation(text,uuid),public.reject_org_invitation(text),
  public.mutate_org_invitation(uuid,uuid,text,text),public.submit_verification_case(uuid),
  public.review_verification_case(uuid,text,text),public.write_audit_event(text,text,uuid,jsonb)
  to egvox_api;
revoke execute on function public.provision_platform_role(uuid,text,text),
  public.provision_resource_assignment(uuid,text,uuid,uuid,text,text),
  public.set_profile_status(uuid,text,text)
  from public,anon,authenticated,egvox_api;
revoke execute on function public.create_profile_for_auth_user()
  from public,anon,authenticated,egvox_api;
grant execute on function public.provision_platform_role(uuid,text,text),
  public.set_profile_status(uuid,text,text),
  public.provision_resource_assignment(uuid,text,uuid,uuid,text,text)
  to service_role;

do $$
begin
  if to_regprocedure('public.rls_auto_enable()') is not null then
    execute 'revoke execute on function public.rls_auto_enable() from public, anon, authenticated, egvox_api';
  end if;
end;
$$;

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values ('verification-private','verification-private',false,10485760,
  array['application/pdf','image/jpeg','image/png'])
on conflict(id) do nothing;
do $$ begin
 if not exists(select 1 from storage.buckets where id='verification-private' and public=false and file_size_limit=10485760 and allowed_mime_types @> array['application/pdf','image/jpeg','image/png']) then raise exception 'verification-private bucket security mismatch'; end if;
end; $$;

-- No authenticated Storage policies: private document upload/download uses FastAPI and its backend-only service role.
commit;
