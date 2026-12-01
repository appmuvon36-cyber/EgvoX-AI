-- EgvoX Phase 13: Dataset Packaging & Delivery (Master PRD §10.1–10.3, §18.3 Rights, Phase 13).
-- Per-file rights and consent declarations verified by an independent platform rights reviewer (rights gate), versioned
-- dataset packages built only from QA-accepted media with verified rights and consistent license terms, immutable
-- manifests (dataset, file inventory, metadata, annotation, rights), time-boxed download grants with an append-only
-- access trail, and the recruiting organization's package acceptance. Enterprise delivery (Official Projects) remains
-- Phase 16. Ordered and idempotent.
begin;

-- 1. Permissions ---------------------------------------------------------------------------------------------------
insert into public.permissions(id,description) values
 ('vendor.delivery.manage','Build, validate and deliver dataset packages for own organization projects and manage download grants'),
 ('vendor.delivery.accept','Accept a delivered dataset package or request changes on behalf of the organization'),
 ('freelancer.rights.declare','Declare ownership, consent and rights evidence for own accepted media'),
 ('rights.review','Verify or reject rights and consent declarations as an independent platform reviewer'),
 ('delivery.operations.manage','Read dataset packaging and delivery operations across organizations')
on conflict(id) do update set description=excluded.description;
insert into public.role_permissions(role_id,permission_id)
select r.id,p.id from public.roles r cross join public.permissions p
where (r.id in ('vendor_owner','vendor_admin','vendor_project_manager') and p.id='vendor.delivery.manage')
   or (r.id in ('vendor_owner','vendor_admin') and p.id='vendor.delivery.accept')
   or (r.id='freelancer_contributor' and p.id='freelancer.rights.declare')
   or (r.id in ('compliance_officer','data_operations','super_admin') and p.id='rights.review')
   or (r.id in ('data_operations','compliance_officer','super_admin') and p.id='delivery.operations.manage')
on conflict do nothing;

create or replace function public.delivery_reject_mutation() returns trigger language plpgsql set search_path=pg_catalog,public as $$
begin raise exception '% rows are immutable/append-only',tg_table_name using errcode='55000'; end $$;
revoke all on function public.delivery_reject_mutation() from public,anon,authenticated;

-- 2. Rights and consent declarations (PRD §10.1–10.3; storage does not prove rights) ---------------------------------
create table if not exists public.media_rights_declarations (
 id uuid primary key default gen_random_uuid(),
 media_version_id uuid not null references public.media_file_versions(id) on delete restrict,
 media_file_id uuid not null references public.media_files(id) on delete restrict,
 work_order_id uuid not null references public.work_orders(id) on delete restrict,
 organization_id uuid not null references public.organizations(id) on delete restrict,
 contributor_user_id uuid not null references public.profiles(id) on delete restrict,
 ownership_basis text not null check(ownership_basis in ('created_by_contributor','licensed_from_rights_holder','employer_or_client_owned')),
 contributor_grant boolean not null check(contributor_grant),
 participant_consent text not null check(participant_consent in ('obtained','no_identifiable_participants')),
 bystander_handling text not null check(bystander_handling in ('none_identifiable','consent_obtained','redacted')),
 location_data text not null check(location_data in ('none','removed','permitted_by_terms')),
 site_permission text not null check(site_permission in ('not_required','obtained')),
 sensitive_environment boolean not null default false,
 evidence jsonb not null default '[]'::jsonb check(jsonb_typeof(evidence)='array' and jsonb_array_length(evidence)<=20),
 statement text not null check(length(trim(statement)) between 20 and 3000),
 status text not null default 'declared' check(status in ('declared','verified','rejected','revoked','superseded')),
 reviewer_user_id uuid references public.profiles(id) on delete restrict,
 review_notes text check(review_notes is null or length(review_notes)<=3000),
 reviewed_at timestamptz,
 revoked_by uuid references public.profiles(id) on delete restrict,
 revocation_reason text check(revocation_reason is null or length(trim(revocation_reason)) between 10 and 1000),
 revoked_at timestamptz,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 -- Consent or permission claims need at least one evidence reference (document hash) to be verifiable.
 check(not (participant_consent='obtained' or bystander_handling='consent_obtained' or site_permission='obtained'
   or ownership_basis<>'created_by_contributor') or jsonb_array_length(evidence)>=1),
 check((status in ('verified','rejected'))=(reviewer_user_id is not null and reviewed_at is not null) or status in ('revoked','superseded')),
 check(status<>'rejected' or length(trim(coalesce(review_notes,'')))>=10),
 check((status='revoked')=(revoked_at is not null))
);
create unique index if not exists media_rights_declarations_active_uq on public.media_rights_declarations(media_version_id)
 where status in ('declared','verified');
create index if not exists media_rights_declarations_review_idx on public.media_rights_declarations(status,created_at);
create index if not exists media_rights_declarations_org_idx on public.media_rights_declarations(organization_id,status);

create or replace function public.media_rights_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare mv record;
begin
 if tg_op='DELETE' then raise exception 'rights declarations are immutable' using errcode='55000'; end if;
 if tg_op='INSERT' then
   select v.status,f.id media_file_id,f.work_order_id,f.organization_id,f.freelancer_user_id into mv
     from public.media_file_versions v join public.media_files f on f.id=v.media_file_id where v.id=new.media_version_id;
   if mv is null or mv.media_file_id<>new.media_file_id or mv.work_order_id<>new.work_order_id or mv.organization_id<>new.organization_id
     or mv.freelancer_user_id<>new.contributor_user_id then
     raise exception 'rights declarations must match the media version, its Work Order and its contributor' using errcode='23514';
   end if;
   if mv.status not in ('accepted','delivered','retained') then
     raise exception 'rights are declared for QA-accepted media' using errcode='23514';
   end if;
   if new.status<>'declared' or new.reviewer_user_id is not null or new.revoked_at is not null then
     raise exception 'new declarations start as declared' using errcode='23514';
   end if;
   -- A new declaration supersedes an earlier open or rejected one (never a verified one: revoke it first).
   if exists(select 1 from public.media_rights_declarations d where d.media_version_id=new.media_version_id and d.status='verified') then
     raise exception 'a verified declaration exists; revoke it before declaring again' using errcode='23514';
   end if;
   update public.media_rights_declarations set status='superseded' where media_version_id=new.media_version_id and status='declared';
   return new;
 end if;
 if row(new.id,new.media_version_id,new.media_file_id,new.work_order_id,new.organization_id,new.contributor_user_id,new.ownership_basis,
        new.contributor_grant,new.participant_consent,new.bystander_handling,new.location_data,new.site_permission,new.sensitive_environment,
        new.evidence,new.statement,new.created_at)
    is distinct from row(old.id,old.media_version_id,old.media_file_id,old.work_order_id,old.organization_id,old.contributor_user_id,old.ownership_basis,
        old.contributor_grant,old.participant_consent,old.bystander_handling,old.location_data,old.site_permission,old.sensitive_environment,
        old.evidence,old.statement,old.created_at) then
   raise exception 'declared rights facts are immutable; submit a new declaration' using errcode='55000';
 end if;
 if new.status<>old.status and not (
   (old.status='declared' and new.status in ('verified','rejected','superseded')) or
   (old.status='verified' and new.status='revoked')) then
   raise exception 'invalid rights declaration transition % -> %',old.status,new.status using errcode='23514';
 end if;
 if new.status in ('verified','rejected') and old.status='declared' then
   -- Independent review: not the contributor and not a member of the recruiting organization.
   if new.reviewer_user_id=new.contributor_user_id or exists(select 1 from public.organization_members m
       where m.user_id=new.reviewer_user_id and m.organization_id=new.organization_id and m.status='active') then
     raise exception 'conflict of interest: rights reviewers must be independent of the contributor and the organization' using errcode='42501';
   end if;
   if not exists(select 1 from public.user_role_assignments u join public.role_permissions rp on rp.role_id=u.role_id
       where u.user_id=new.reviewer_user_id and u.organization_id is null and u.status='active' and rp.permission_id='rights.review') then
     raise exception 'rights reviewers need a platform rights review role' using errcode='42501';
   end if;
 elsif new.status=old.status and (new.reviewer_user_id is distinct from old.reviewer_user_id or new.reviewed_at is distinct from old.reviewed_at
   or new.review_notes is distinct from old.review_notes) then
   raise exception 'review results are immutable' using errcode='55000';
 end if;
 if new.status='revoked' and (new.revoked_by is null or new.revocation_reason is null) then
   raise exception 'revocation needs an actor and a reason' using errcode='23514';
 end if;
 new.updated_at:=now();
 return new;
end $$;
revoke all on function public.media_rights_guard() from public,anon,authenticated;
drop trigger if exists media_rights_declarations_guard on public.media_rights_declarations;
create trigger media_rights_declarations_guard before insert or update or delete on public.media_rights_declarations
 for each row execute function public.media_rights_guard();

-- 3. Versioned dataset packages -------------------------------------------------------------------------------------
create table if not exists public.dataset_packages (
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null,
 project_id uuid not null,
 version integer not null check(version between 1 and 1000),
 parent_package_id uuid references public.dataset_packages(id) on delete restrict,
 title text not null check(length(trim(title)) between 3 and 180),
 description text not null default '' check(length(description)<=5000),
 license_terms jsonb not null check(jsonb_typeof(license_terms)='object'),
 status text not null default 'draft' check(status in ('draft','validated','delivered','accepted','changes_requested','superseded','canceled')),
 manifest_sha256 text check(manifest_sha256 is null or manifest_sha256 ~ '^[0-9a-f]{64}$'),
 file_count integer not null default 0 check(file_count>=0),
 total_bytes bigint not null default 0 check(total_bytes>=0),
 validated_by uuid references public.profiles(id),
 validated_at timestamptz,
 delivered_by uuid references public.profiles(id),
 delivered_at timestamptz,
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 unique(project_id,version),
 foreign key(project_id,organization_id) references public.project_listings(id,organization_id) on delete restrict,
 check(license_terms ? 'license' and license_terms ? 'territory' and license_terms ? 'duration' and license_terms ? 'permitted_use'),
 check(status in ('draft','canceled') or (manifest_sha256 is not null and validated_at is not null and file_count>0)),
 check(status not in ('delivered','accepted','changes_requested') or delivered_at is not null)
);
create index if not exists dataset_packages_org_idx on public.dataset_packages(organization_id,created_at desc);

create table if not exists public.dataset_package_files (
 id uuid primary key default gen_random_uuid(),
 package_id uuid not null references public.dataset_packages(id) on delete restrict,
 media_version_id uuid not null references public.media_file_versions(id) on delete restrict,
 media_file_id uuid not null references public.media_files(id) on delete restrict,
 work_order_id uuid not null references public.work_orders(id) on delete restrict,
 contributor_user_id uuid not null references public.profiles(id) on delete restrict,
 rights_declaration_id uuid not null references public.media_rights_declarations(id) on delete restrict,
 qa_decision_id uuid references public.qa_decisions(id) on delete restrict,
 sha256 text not null check(sha256 ~ '^[0-9a-f]{64}$'),
 size_bytes bigint not null check(size_bytes>0),
 mime_type text, container text, video_codec text, audio_codec text,
 duration_ms bigint, width integer, height integer, frame_rate numeric(8,3),
 file_name text not null check(length(file_name) between 1 and 300),
 license_terms jsonb not null check(jsonb_typeof(license_terms)='object'),
 annotation_task_count integer not null default 0 check(annotation_task_count>=0),
 created_at timestamptz not null default now(),
 unique(package_id,media_version_id)
);
create index if not exists dataset_package_files_pkg_idx on public.dataset_package_files(package_id);

-- Inventory guard: only drafts accept files; each file needs QA-accepted media, a verified rights declaration of that
-- version and license terms identical to the package license (missing or inconsistent rights block delivery, §10.3).
create or replace function public.dataset_package_file_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare p record; mv record; d record;
begin
 select * into p from public.dataset_packages where id=coalesce(new.package_id,old.package_id) for update;
 if p.status<>'draft' then raise exception 'package files can change only while the package is a draft' using errcode='55000'; end if;
 if tg_op='DELETE' then return old; end if;
 if tg_op='UPDATE' then raise exception 'package files are immutable; remove and add again' using errcode='55000'; end if;
 select v.status,v.sha256,f.id media_file_id,f.work_order_id,f.freelancer_user_id,w.organization_id,w.project_id into mv
   from public.media_file_versions v join public.media_files f on f.id=v.media_file_id join public.work_orders w on w.id=f.work_order_id
   where v.id=new.media_version_id;
 if mv is null or mv.organization_id<>p.organization_id or mv.project_id<>p.project_id or mv.media_file_id<>new.media_file_id
   or mv.work_order_id<>new.work_order_id or mv.freelancer_user_id<>new.contributor_user_id or mv.sha256<>new.sha256 then
   raise exception 'package files must be media of the package project and organization' using errcode='23514';
 end if;
 if mv.status not in ('accepted','delivered','retained') then raise exception 'only QA-accepted media can be packaged' using errcode='23514'; end if;
 select * into d from public.media_rights_declarations where id=new.rights_declaration_id;
 if d is null or d.media_version_id<>new.media_version_id or d.status<>'verified' then
   raise exception 'rights gate: the media version needs a verified rights declaration' using errcode='23514';
 end if;
 if (new.license_terms->>'license') is distinct from (p.license_terms->>'license') or (new.license_terms->>'territory') is distinct from (p.license_terms->>'territory')
   or (new.license_terms->>'duration') is distinct from (p.license_terms->>'duration') or (new.license_terms->>'permitted_use') is distinct from (p.license_terms->>'permitted_use') then
   raise exception 'rights gate: Work Order license terms differ from the package license' using errcode='23514';
 end if;
 return new;
end $$;
revoke all on function public.dataset_package_file_guard() from public,anon,authenticated;
drop trigger if exists dataset_package_files_guard on public.dataset_package_files;
create trigger dataset_package_files_guard before insert or update or delete on public.dataset_package_files
 for each row execute function public.dataset_package_file_guard();

create table if not exists public.dataset_manifests (
 id uuid primary key default gen_random_uuid(),
 package_id uuid not null references public.dataset_packages(id) on delete restrict,
 kind text not null check(kind in ('dataset','inventory','metadata','annotation','rights')),
 content jsonb not null check(jsonb_typeof(content)='object'),
 sha256 text not null check(sha256 ~ '^[0-9a-f]{64}$'),
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 unique(package_id,kind)
);
drop trigger if exists dataset_manifests_immutable on public.dataset_manifests;
create trigger dataset_manifests_immutable before update or delete on public.dataset_manifests for each row execute function public.delivery_reject_mutation();

create table if not exists public.package_acceptances (
 id uuid primary key default gen_random_uuid(),
 package_id uuid not null unique references public.dataset_packages(id) on delete restrict,
 organization_id uuid not null references public.organizations(id) on delete restrict,
 decision text not null check(decision in ('accepted','changes_requested')),
 criteria_results jsonb not null check(jsonb_typeof(criteria_results)='array' and jsonb_array_length(criteria_results) between 1 and 50),
 notes text not null default '' check(length(notes)<=4000),
 manifest_sha256 text not null check(manifest_sha256 ~ '^[0-9a-f]{64}$'),
 decided_by uuid not null references public.profiles(id) on delete restrict,
 created_at timestamptz not null default now(),
 check(decision='accepted' or length(trim(notes))>=10)
);
drop trigger if exists package_acceptances_immutable on public.package_acceptances;
create trigger package_acceptances_immutable before update or delete on public.package_acceptances for each row execute function public.delivery_reject_mutation();

-- Package lifecycle: draft -> validated -> delivered -> accepted | changes_requested -> superseded. Validated content is
-- immutable; changes are a new version. Delivery marks accepted media as delivered. Acceptance is blocked when any file's
-- rights were revoked after packaging.
create or replace function public.dataset_package_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_kinds int; v_bad int;
begin
 if tg_op='DELETE' then raise exception 'dataset packages are immutable' using errcode='55000'; end if;
 if tg_op='INSERT' then
   if new.status<>'draft' or new.validated_at is not null or new.delivered_at is not null then
     raise exception 'packages start as drafts' using errcode='23514';
   end if;
   if new.parent_package_id is not null and not exists(select 1 from public.dataset_packages x where x.id=new.parent_package_id
       and x.project_id=new.project_id and x.organization_id=new.organization_id and x.version<new.version) then
     raise exception 'a new package version must follow an earlier version of the same project' using errcode='23514';
   end if;
   return new;
 end if;
 if row(new.id,new.organization_id,new.project_id,new.version,new.parent_package_id,new.created_by,new.created_at)
    is distinct from row(old.id,old.organization_id,old.project_id,old.version,old.parent_package_id,old.created_by,old.created_at) then
   raise exception 'package identity is immutable' using errcode='55000';
 end if;
 if old.status<>'draft' and row(new.title,new.description,new.license_terms,new.manifest_sha256,new.file_count,new.total_bytes,new.validated_by,new.validated_at)
    is distinct from row(old.title,old.description,old.license_terms,old.manifest_sha256,old.file_count,old.total_bytes,old.validated_by,old.validated_at) then
   raise exception 'validated packages are immutable; create a new version' using errcode='55000';
 end if;
 if old.status='draft' and new.status='draft' and new.license_terms is distinct from old.license_terms
    and exists(select 1 from public.dataset_package_files f where f.package_id=new.id) then
   raise exception 'remove files before changing the package license' using errcode='55000';
 end if;
 if new.status<>old.status and not (
   (old.status='draft' and new.status in ('validated','canceled')) or
   (old.status='validated' and new.status in ('delivered','canceled')) or
   (old.status='delivered' and new.status in ('accepted','changes_requested')) or
   (old.status='changes_requested' and new.status='superseded')) then
   raise exception 'invalid package transition % -> %',old.status,new.status using errcode='23514';
 end if;
 if new.status='validated' and old.status='draft' then
   select count(*) into v_kinds from public.dataset_manifests m where m.package_id=new.id and m.kind in ('dataset','inventory','metadata','annotation','rights');
   if v_kinds<>5 then raise exception 'validation requires the dataset, inventory, metadata, annotation and rights manifests' using errcode='23514'; end if;
   if new.file_count<>(select count(*) from public.dataset_package_files where package_id=new.id) then
     raise exception 'file count does not match the inventory' using errcode='23514';
   end if;
 end if;
 if new.status in ('delivered','accepted') and old.status<>new.status then
   select count(*) into v_bad from public.dataset_package_files f join public.media_rights_declarations d on d.id=f.rights_declaration_id
     join public.media_file_versions v on v.id=f.media_version_id
     where f.package_id=new.id and (d.status<>'verified' or v.status not in ('accepted','delivered','retained'));
   if v_bad>0 then raise exception 'rights gate: % packaged file(s) lost verified rights or QA acceptance',v_bad using errcode='23514'; end if;
 end if;
 if new.status='delivered' and old.status='validated' then
   update public.media_file_versions v set status='delivered' from public.dataset_package_files f
     where f.package_id=new.id and v.id=f.media_version_id and v.status='accepted';
 end if;
 if new.status='accepted' and not exists(select 1 from public.package_acceptances a where a.package_id=new.id and a.decision='accepted') then
   raise exception 'package acceptance needs an acceptance record' using errcode='23514';
 end if;
 if new.status='changes_requested' and not exists(select 1 from public.package_acceptances a where a.package_id=new.id and a.decision='changes_requested') then
   raise exception 'change requests need an acceptance record' using errcode='23514';
 end if;
 new.updated_at:=now();
 return new;
end $$;
revoke all on function public.dataset_package_guard() from public,anon,authenticated;
drop trigger if exists dataset_packages_guard on public.dataset_packages;
create trigger dataset_packages_guard before insert or update or delete on public.dataset_packages for each row execute function public.dataset_package_guard();

-- 4. Download grants and access trail --------------------------------------------------------------------------------
create table if not exists public.delivery_grants (
 id uuid primary key default gen_random_uuid(),
 package_id uuid not null references public.dataset_packages(id) on delete restrict,
 grantee_user_id uuid not null references public.profiles(id) on delete restrict,
 granted_by uuid not null references public.profiles(id) on delete restrict,
 expires_at timestamptz not null,
 max_downloads integer not null check(max_downloads between 1 and 10000),
 downloads_used integer not null default 0 check(downloads_used>=0),
 status text not null default 'active' check(status in ('active','revoked')),
 revoked_by uuid references public.profiles(id),
 revoked_at timestamptz,
 revocation_reason text check(revocation_reason is null or length(revocation_reason)<=500),
 created_at timestamptz not null default now(),
 check(downloads_used<=max_downloads),
 check(expires_at>created_at and expires_at<=created_at+interval '30 days'),
 check((status='revoked')=(revoked_at is not null))
);
create index if not exists delivery_grants_grantee_idx on public.delivery_grants(grantee_user_id,status,expires_at);
create or replace function public.delivery_grant_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare p record;
begin
 if tg_op='DELETE' then raise exception 'delivery grants are immutable' using errcode='55000'; end if;
 select * into p from public.dataset_packages where id=new.package_id;
 if tg_op='INSERT' then
   if p.status not in ('delivered','accepted','changes_requested') then raise exception 'grants are issued for delivered packages' using errcode='23514'; end if;
   if not exists(select 1 from public.organization_members m where m.user_id=new.grantee_user_id and m.organization_id=p.organization_id and m.status='active') then
     raise exception 'grantees must be active members of the receiving organization' using errcode='42501';
   end if;
   if new.status<>'active' or new.downloads_used<>0 then raise exception 'grants start active and unused' using errcode='23514'; end if;
   return new;
 end if;
 if row(new.id,new.package_id,new.grantee_user_id,new.granted_by,new.expires_at,new.max_downloads,new.created_at)
    is distinct from row(old.id,old.package_id,old.grantee_user_id,old.granted_by,old.expires_at,old.max_downloads,old.created_at) then
   raise exception 'grant terms are immutable' using errcode='55000';
 end if;
 if old.status='revoked' then raise exception 'revoked grants are final' using errcode='55000'; end if;
 if new.downloads_used<old.downloads_used then raise exception 'download counters only increase' using errcode='55000'; end if;
 return new;
end $$;
revoke all on function public.delivery_grant_guard() from public,anon,authenticated;
drop trigger if exists delivery_grants_guard on public.delivery_grants;
create trigger delivery_grants_guard before insert or update or delete on public.delivery_grants for each row execute function public.delivery_grant_guard();

create table if not exists public.delivery_events (
 id bigint generated always as identity primary key,
 actor_user_id uuid not null references public.profiles(id) on delete restrict,
 action text not null check(action ~ '^delivery\.[a-z_.]{3,80}$'),
 target_type text not null check(target_type in ('rights_declaration','dataset_package','dataset_manifest','package_file','delivery_grant','package_acceptance')),
 target_id text not null check(length(target_id) between 3 and 80),
 metadata jsonb not null default '{}'::jsonb check(jsonb_typeof(metadata)='object'),
 created_at timestamptz not null default now()
);
create index if not exists delivery_events_target_idx on public.delivery_events(target_type,target_id,created_at);
drop trigger if exists delivery_events_append_only on public.delivery_events;
create trigger delivery_events_append_only before update or delete on public.delivery_events for each row execute function public.delivery_reject_mutation();

-- 5. Visibility helpers (SECURITY DEFINER; server role only) ----------------------------------------------------------
create or replace function public.dataset_package_visible(p_package_id uuid) returns boolean language sql stable security definer
set search_path=pg_catalog,public as $$
 select exists(select 1 from public.dataset_packages p where p.id=p_package_id and (
   public.has_permission('vendor.delivery.manage',p.organization_id) or public.has_permission('vendor.delivery.accept',p.organization_id)
   or public.has_permission('vendor.work_order.read',p.organization_id) or public.has_permission('delivery.operations.manage',null)
   or exists(select 1 from public.delivery_grants g where g.package_id=p.id and g.grantee_user_id=auth.uid())))
$$;
-- Read-only Work Order context (rights terms and code) for platform rights reviewers who are not Work Order parties.
create or replace function public.rights_declaration_context(p_declaration_id uuid) returns jsonb language plpgsql stable security definer
set search_path=pg_catalog,public as $$
declare v jsonb;
begin
 if not exists(select 1 from public.media_rights_declarations d where d.id=p_declaration_id and (d.contributor_user_id=auth.uid()
     or public.has_permission('rights.review',null) or public.has_permission('vendor.delivery.manage',d.organization_id))) then
   return null;
 end if;
 select jsonb_build_object('work_order_code',w.code,'rights',tv.terms->'rights','consent_duties',tv.terms->'consent_duties',
   'organization_name',o.legal_name,'media_title',f.title,'version',v.version,'duration_ms',v.duration_ms,
   'qa_privacy',coalesce((select jsonb_agg(jsonb_build_object('decision',q.decision,'reason_codes',q.reason_codes,'criteria',q.criteria_results) order by q.created_at)
      from public.qa_decisions q where q.media_version_id=v.id),'[]'::jsonb))
   into v from public.media_rights_declarations d join public.work_orders w on w.id=d.work_order_id
   join public.work_order_term_versions tv on tv.work_order_id=w.id and tv.version_number=w.current_terms_version
   join public.organizations o on o.id=d.organization_id join public.media_files f on f.id=d.media_file_id
   join public.media_file_versions v on v.id=d.media_version_id where d.id=p_declaration_id;
 return v;
end $$;
-- Packages affected by a rights revocation and the organization members who manage them (contributors and rights
-- reviewers cannot read packages; this returns identifiers only, for notifications).
create or replace function public.rights_revocation_impact(p_declaration_id uuid) returns jsonb language plpgsql stable security definer
set search_path=pg_catalog,public as $$
declare v_org uuid;
begin
 select organization_id into v_org from public.media_rights_declarations d where d.id=p_declaration_id
   and (d.contributor_user_id=auth.uid() or public.has_permission('rights.review',null));
 if v_org is null then return null; end if;
 return jsonb_build_object(
  'packages',coalesce((select jsonb_agg(distinct f.package_id) from public.dataset_package_files f join public.dataset_packages p on p.id=f.package_id
     where f.rights_declaration_id=p_declaration_id and p.status in ('draft','validated','delivered','changes_requested')),'[]'::jsonb),
  'recipients',coalesce((select jsonb_agg(distinct m.user_id) from public.organization_members m where m.organization_id=v_org and m.status='active'
     and m.role_id in ('vendor_owner','vendor_admin','vendor_project_manager')),'[]'::jsonb));
end $$;
revoke all on function public.dataset_package_visible(uuid),public.rights_declaration_context(uuid),public.rights_revocation_impact(uuid) from public,anon,authenticated;
grant execute on function public.dataset_package_visible(uuid),public.rights_declaration_context(uuid),public.rights_revocation_impact(uuid) to egvox_api;

-- 6. Row level security ----------------------------------------------------------------------------------------------
alter table public.media_rights_declarations enable row level security;
alter table public.dataset_packages enable row level security;
alter table public.dataset_package_files enable row level security;
alter table public.dataset_manifests enable row level security;
alter table public.package_acceptances enable row level security;
alter table public.delivery_grants enable row level security;
alter table public.delivery_events enable row level security;

drop policy if exists media_rights_read on public.media_rights_declarations;
create policy media_rights_read on public.media_rights_declarations for select to egvox_api using (
 contributor_user_id=auth.uid() or public.has_permission('rights.review',null) or public.has_permission('vendor.delivery.manage',organization_id)
 or public.has_permission('delivery.operations.manage',null));
drop policy if exists media_rights_insert on public.media_rights_declarations;
create policy media_rights_insert on public.media_rights_declarations for insert to egvox_api
 with check (contributor_user_id=auth.uid() and public.has_permission('freelancer.rights.declare',null));
drop policy if exists media_rights_update on public.media_rights_declarations;
create policy media_rights_update on public.media_rights_declarations for update to egvox_api
 using (contributor_user_id=auth.uid() or public.has_permission('rights.review',null))
 with check (contributor_user_id=auth.uid() or public.has_permission('rights.review',null));

drop policy if exists dataset_packages_read on public.dataset_packages;
create policy dataset_packages_read on public.dataset_packages for select to egvox_api using (
 public.has_permission('vendor.delivery.manage',organization_id) or public.dataset_package_visible(id));
drop policy if exists dataset_packages_insert on public.dataset_packages;
create policy dataset_packages_insert on public.dataset_packages for insert to egvox_api
 with check (created_by=auth.uid() and public.has_permission('vendor.delivery.manage',organization_id));
drop policy if exists dataset_packages_update on public.dataset_packages;
create policy dataset_packages_update on public.dataset_packages for update to egvox_api
 using (public.has_permission('vendor.delivery.manage',organization_id) or public.has_permission('vendor.delivery.accept',organization_id))
 with check (public.has_permission('vendor.delivery.manage',organization_id) or public.has_permission('vendor.delivery.accept',organization_id));

drop policy if exists dataset_package_files_read on public.dataset_package_files;
create policy dataset_package_files_read on public.dataset_package_files for select to egvox_api using (public.dataset_package_visible(package_id));
drop policy if exists dataset_package_files_write on public.dataset_package_files;
create policy dataset_package_files_write on public.dataset_package_files for insert to egvox_api
 with check (exists(select 1 from public.dataset_packages p where p.id=package_id and public.has_permission('vendor.delivery.manage',p.organization_id)));
drop policy if exists dataset_package_files_delete on public.dataset_package_files;
create policy dataset_package_files_delete on public.dataset_package_files for delete to egvox_api
 using (exists(select 1 from public.dataset_packages p where p.id=package_id and public.has_permission('vendor.delivery.manage',p.organization_id)));

drop policy if exists dataset_manifests_read on public.dataset_manifests;
create policy dataset_manifests_read on public.dataset_manifests for select to egvox_api using (public.dataset_package_visible(package_id));
drop policy if exists dataset_manifests_insert on public.dataset_manifests;
create policy dataset_manifests_insert on public.dataset_manifests for insert to egvox_api
 with check (created_by=auth.uid() and exists(select 1 from public.dataset_packages p where p.id=package_id and p.status='draft'
   and public.has_permission('vendor.delivery.manage',p.organization_id)));

drop policy if exists package_acceptances_read on public.package_acceptances;
create policy package_acceptances_read on public.package_acceptances for select to egvox_api using (public.dataset_package_visible(package_id));
drop policy if exists package_acceptances_insert on public.package_acceptances;
create policy package_acceptances_insert on public.package_acceptances for insert to egvox_api
 with check (decided_by=auth.uid() and public.has_permission('vendor.delivery.accept',organization_id)
   and exists(select 1 from public.dataset_packages p where p.id=package_id and p.organization_id=package_acceptances.organization_id and p.status='delivered'
     and p.manifest_sha256=package_acceptances.manifest_sha256));

drop policy if exists delivery_grants_read on public.delivery_grants;
create policy delivery_grants_read on public.delivery_grants for select to egvox_api using (
 grantee_user_id=auth.uid() or exists(select 1 from public.dataset_packages p where p.id=package_id
   and (public.has_permission('vendor.delivery.manage',p.organization_id) or public.has_permission('delivery.operations.manage',null))));
drop policy if exists delivery_grants_insert on public.delivery_grants;
create policy delivery_grants_insert on public.delivery_grants for insert to egvox_api
 with check (granted_by=auth.uid() and exists(select 1 from public.dataset_packages p where p.id=package_id and public.has_permission('vendor.delivery.manage',p.organization_id)));
drop policy if exists delivery_grants_update on public.delivery_grants;
create policy delivery_grants_update on public.delivery_grants for update to egvox_api
 using (grantee_user_id=auth.uid() or exists(select 1 from public.dataset_packages p where p.id=package_id and public.has_permission('vendor.delivery.manage',p.organization_id)))
 with check (grantee_user_id=auth.uid() or exists(select 1 from public.dataset_packages p where p.id=package_id and public.has_permission('vendor.delivery.manage',p.organization_id)));

drop policy if exists delivery_events_read on public.delivery_events;
create policy delivery_events_read on public.delivery_events for select to egvox_api
 using (actor_user_id=auth.uid() or public.has_permission('delivery.operations.manage',null));
drop policy if exists delivery_events_insert on public.delivery_events;
create policy delivery_events_insert on public.delivery_events for insert to egvox_api with check (actor_user_id=auth.uid());

-- 7. Grants (no browser roles) ---------------------------------------------------------------------------------------
revoke all on public.media_rights_declarations,public.dataset_packages,public.dataset_package_files,public.dataset_manifests,
 public.package_acceptances,public.delivery_grants,public.delivery_events from public,anon,authenticated;
revoke all on sequence public.delivery_events_id_seq from public,anon,authenticated;
grant select,insert,update on public.media_rights_declarations,public.dataset_packages,public.delivery_grants to egvox_api;
grant select,insert,delete on public.dataset_package_files to egvox_api;
grant select,insert on public.dataset_manifests,public.package_acceptances,public.delivery_events to egvox_api;
grant usage on sequence public.delivery_events_id_seq to egvox_api;

commit;
