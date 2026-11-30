-- EgvoX Phase 10: capture taxonomy, capture specification templates, versioned capture specifications and SOPs,
-- immutable Work Order binding to an exact specification version, contributor acknowledgement, capture sessions,
-- submission tracking (session ↔ private media) and the collection dashboard data model (Master PRD §5, Phase 10).
-- Ordered and idempotent. QA decisions remain Phase 11.
begin;

-- 1. Permissions ---------------------------------------------------------------------------------------------------
insert into public.permissions(id,description) values
 ('capture.taxonomy.manage','Manage the hierarchical capture activity taxonomy'),
 ('capture.template.manage','Publish capture specification template versions'),
 ('capture.operations.read','Read capture specifications, sessions and collection progress across organizations'),
 ('vendor.capture.manage','Create and publish capture specifications and SOPs for own organization projects'),
 ('freelancer.capture.manage','Acknowledge capture specifications and manage own capture sessions')
on conflict(id) do update set description=excluded.description;
insert into public.role_permissions(role_id,permission_id)
select r.id,p.id from public.roles r cross join public.permissions p
where (r.id in ('super_admin','data_operations') and p.id in ('capture.taxonomy.manage','capture.template.manage','capture.operations.read'))
   or (r.id in ('platform_project_manager','qa_reviewer','compliance_officer') and p.id='capture.operations.read')
   or (r.id in ('vendor_owner','vendor_admin','vendor_project_manager') and p.id='vendor.capture.manage')
   or (r.id in ('freelancer_contributor','freelancer_annotator','freelancer_qa_specialist') and p.id='freelancer.capture.manage')
on conflict do nothing;

create or replace function public.capture_reject_mutation() returns trigger language plpgsql set search_path=pg_catalog,public as $$
begin raise exception '% rows are immutable; create a new version',tg_table_name using errcode='55000'; end $$;
revoke all on function public.capture_reject_mutation() from public,anon,authenticated;

-- 2. Capture taxonomy (approved labels; hierarchical and extensible) ------------------------------------------------
create table if not exists public.capture_taxonomy_nodes (
 id uuid primary key default gen_random_uuid(),
 parent_id uuid references public.capture_taxonomy_nodes(id) on delete restrict,
 slug text not null unique check(slug ~ '^[a-z0-9]+(?:-[a-z0-9]+)*$' and length(slug) between 2 and 120),
 level smallint not null check(level between 1 and 3),
 label_en text not null check(length(trim(label_en)) between 2 and 120),
 label_id text not null check(length(trim(label_id)) between 2 and 120),
 sensitive boolean not null default false,
 policy_reviewed_by uuid references public.profiles(id),
 policy_reviewed_at timestamptz,
 status text not null default 'active' check(status in ('active','inactive')),
 sort_order integer not null default 0 check(sort_order between -10000 and 10000),
 created_by uuid references public.profiles(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 check((level=1)=(parent_id is null)),
 -- Healthcare and other sensitive environments need policy/legal review before activation (PRD §5.1).
 check(not sensitive or status<>'active' or policy_reviewed_at is not null)
);
create index if not exists capture_taxonomy_parent_idx on public.capture_taxonomy_nodes(parent_id,sort_order);

insert into public.capture_taxonomy_nodes(slug,level,label_en,label_id,sort_order) values
 ('automotive-mechanical',1,'Automotive & Mechanical','Otomotif & Mekanik',10),
 ('warehouse-logistics',1,'Warehouse & Logistics','Gudang & Logistik',20),
 ('manufacturing-assembly',1,'Manufacturing & Assembly','Manufaktur & Perakitan',30),
 ('household-activities',1,'Household Activities','Aktivitas Rumah Tangga',40),
 ('food-preparation-kitchen',1,'Food Preparation & Kitchen','Persiapan Makanan & Dapur',50),
 ('retail-store-operations',1,'Retail & Store Operations','Operasional Ritel & Toko',60),
 ('agriculture',1,'Agriculture','Pertanian',70),
 ('construction-maintenance',1,'Construction & Maintenance','Konstruksi & Pemeliharaan',80),
 ('office-professional-tasks',1,'Office/Professional Tasks','Tugas Kantor/Profesional',90)
on conflict(slug) do nothing;

-- 3. Capture specification templates (platform-managed, versioned) -------------------------------------------------
create table if not exists public.capture_spec_templates (
 id uuid primary key default gen_random_uuid(),
 slug text not null unique check(slug ~ '^[a-z0-9]+(?:-[a-z0-9]+)*$' and length(slug) between 3 and 120),
 name text not null check(length(trim(name)) between 3 and 160),
 description text not null default '' check(length(description)<=2000),
 status text not null default 'active' check(status in ('active','archived')),
 current_version integer not null default 0 check(current_version between 0 and 1000),
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now()
);
create table if not exists public.capture_spec_template_versions (
 id uuid primary key default gen_random_uuid(),
 template_id uuid not null references public.capture_spec_templates(id) on delete restrict,
 version integer not null check(version between 1 and 1000),
 fields jsonb not null check(jsonb_typeof(fields)='object'),
 change_note text not null default '' check(length(change_note)<=1000),
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 unique(template_id,version)
);
drop trigger if exists capture_template_versions_immutable on public.capture_spec_template_versions;
create trigger capture_template_versions_immutable before update or delete on public.capture_spec_template_versions
 for each row execute function public.capture_reject_mutation();

-- 4. Capture specifications (vendor-owned) and immutable versions --------------------------------------------------
create table if not exists public.capture_specifications (
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null,
 project_id uuid not null,
 title text not null check(length(trim(title)) between 3 and 180),
 taxonomy_node_id uuid references public.capture_taxonomy_nodes(id) on delete restrict,
 template_version_id uuid references public.capture_spec_template_versions(id) on delete restrict,
 draft_fields jsonb not null default '{}'::jsonb check(jsonb_typeof(draft_fields)='object'),
 current_version integer not null default 0 check(current_version between 0 and 1000),
 status text not null default 'draft' check(status in ('draft','published','archived')),
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 foreign key(project_id,organization_id) references public.project_listings(id,organization_id) on delete restrict,
 check(status='draft' or current_version>0)
);
create index if not exists capture_specifications_project_idx on public.capture_specifications(project_id,updated_at desc);

create table if not exists public.capture_specification_versions (
 id uuid primary key default gen_random_uuid(),
 specification_id uuid not null references public.capture_specifications(id) on delete restrict,
 version integer not null check(version between 1 and 1000),
 fields jsonb not null check(jsonb_typeof(fields)='object'),
 fields_sha256 text not null check(fields_sha256 ~ '^[0-9a-f]{64}$'),
 taxonomy_node_id uuid references public.capture_taxonomy_nodes(id) on delete restrict,
 template_version_id uuid references public.capture_spec_template_versions(id) on delete restrict,
 change_note text not null default '' check(length(change_note)<=1000),
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 unique(specification_id,version)
);
drop trigger if exists capture_spec_versions_immutable on public.capture_specification_versions;
create trigger capture_spec_versions_immutable before update or delete on public.capture_specification_versions
 for each row execute function public.capture_reject_mutation();

create table if not exists public.capture_sop_versions (
 id uuid primary key default gen_random_uuid(),
 specification_id uuid not null references public.capture_specifications(id) on delete restrict,
 version integer not null check(version between 1 and 1000),
 title text not null check(length(trim(title)) between 3 and 180),
 body text not null check(length(trim(body)) between 20 and 50000),
 body_sha256 text not null check(body_sha256 ~ '^[0-9a-f]{64}$'),
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 unique(specification_id,version)
);
drop trigger if exists capture_sop_versions_immutable on public.capture_sop_versions;
create trigger capture_sop_versions_immutable before update or delete on public.capture_sop_versions
 for each row execute function public.capture_reject_mutation();

-- 5. Work Order binding to an exact specification version (and optional SOP version) ------------------------------
create table if not exists public.work_order_capture_bindings (
 work_order_id uuid not null references public.work_orders(id) on delete restrict,
 binding_version integer not null check(binding_version between 1 and 100),
 spec_version_id uuid not null references public.capture_specification_versions(id) on delete restrict,
 sop_version_id uuid references public.capture_sop_versions(id) on delete restrict,
 change_request_id uuid references public.change_requests(id) on delete restrict,
 bound_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 primary key(work_order_id,binding_version),
 -- PRD §5.3: changes after agreement require an accepted Change Request.
 check(binding_version=1 or change_request_id is not null)
);
drop trigger if exists capture_bindings_immutable on public.work_order_capture_bindings;
create trigger capture_bindings_immutable before update or delete on public.work_order_capture_bindings
 for each row execute function public.capture_reject_mutation();

create table if not exists public.capture_acknowledgements (
 id uuid primary key default gen_random_uuid(),
 work_order_id uuid not null,
 binding_version integer not null,
 spec_version_id uuid not null references public.capture_specification_versions(id) on delete restrict,
 sop_version_id uuid references public.capture_sop_versions(id) on delete restrict,
 contributor_user_id uuid not null references public.profiles(id) on delete restrict,
 statement_sha256 text not null check(statement_sha256 ~ '^[0-9a-f]{64}$'),
 acknowledged_at timestamptz not null default now(),
 foreign key(work_order_id,binding_version) references public.work_order_capture_bindings(work_order_id,binding_version) on delete restrict,
 unique(work_order_id,binding_version,contributor_user_id)
);
drop trigger if exists capture_acknowledgements_immutable on public.capture_acknowledgements;
create trigger capture_acknowledgements_immutable before update or delete on public.capture_acknowledgements
 for each row execute function public.capture_reject_mutation();

-- 6. Capture sessions and submission tracking ------------------------------------------------------------------------
create table if not exists public.capture_sessions (
 id uuid primary key default gen_random_uuid(),
 work_order_id uuid not null,
 binding_version integer not null,
 contributor_user_id uuid not null references public.profiles(id) on delete restrict,
 title text not null check(length(trim(title)) between 3 and 180),
 planned_start timestamptz,
 planned_end timestamptz,
 -- Coarse location only (no GPS coordinates are stored; PRD §5.2 GPS/location policy).
 location_country char(2) check(location_country is null or location_country ~ '^[A-Z]{2}$'),
 location_city text check(location_city is null or length(location_city) between 2 and 120),
 device_model text check(device_model is null or length(device_model) between 2 and 120),
 camera_mounting text check(camera_mounting is null or camera_mounting in ('head','chest','glasses','handheld','other')),
 notes text not null default '' check(length(notes)<=2000),
 status text not null default 'planned' check(status in ('planned','in_progress','completed','canceled')),
 started_at timestamptz,
 completed_at timestamptz,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 foreign key(work_order_id,binding_version) references public.work_order_capture_bindings(work_order_id,binding_version) on delete restrict,
 check(planned_end is null or planned_start is null or planned_end>planned_start),
 check((status in ('in_progress','completed'))<=(started_at is not null)),
 check((status='completed')=(completed_at is not null))
);
create index if not exists capture_sessions_wo_idx on public.capture_sessions(work_order_id,created_at desc);
create index if not exists capture_sessions_contributor_idx on public.capture_sessions(contributor_user_id,status,created_at desc);

create or replace function public.capture_session_guard() returns trigger language plpgsql set search_path=pg_catalog,public as $$
begin
 if new.work_order_id<>old.work_order_id or new.binding_version<>old.binding_version or new.contributor_user_id<>old.contributor_user_id
   or new.created_at<>old.created_at then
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
revoke all on function public.capture_session_guard() from public,anon,authenticated;
drop trigger if exists capture_sessions_guard on public.capture_sessions;
create trigger capture_sessions_guard before update on public.capture_sessions for each row execute function public.capture_session_guard();
drop trigger if exists capture_sessions_no_delete on public.capture_sessions;
create trigger capture_sessions_no_delete before delete on public.capture_sessions for each row execute function public.capture_reject_mutation();

create table if not exists public.capture_session_media (
 session_id uuid not null references public.capture_sessions(id) on delete restrict,
 media_file_id uuid not null unique references public.media_files(id) on delete restrict,
 linked_by uuid not null references public.profiles(id),
 linked_at timestamptz not null default now(),
 primary key(session_id,media_file_id)
);
-- Uploads may name the capture session they belong to; completion links the registered file (submission tracking).
alter table public.media_upload_sessions add column if not exists capture_session_id uuid references public.capture_sessions(id) on delete restrict;

drop trigger if exists capture_session_media_immutable on public.capture_session_media;
create trigger capture_session_media_immutable before update or delete on public.capture_session_media
 for each row execute function public.capture_reject_mutation();

-- 7. Visibility helpers (SECURITY DEFINER; server role only) -------------------------------------------------------
create or replace function public.capture_work_order_party(p_work_order_id uuid) returns text language sql stable security definer
set search_path=pg_catalog,public as $$
 select case when w.freelancer_user_id=auth.uid() then 'contributor'
   when public.has_permission('vendor.work_order.read',w.organization_id) then 'organization'
   when public.has_permission('capture.operations.read',null) then 'operations' else null end
 from public.work_orders w where w.id=p_work_order_id
$$;
create or replace function public.capture_spec_visible(p_specification_id uuid) returns boolean language sql stable security definer
set search_path=pg_catalog,public as $$
 select exists(select 1 from public.capture_specifications s where s.id=p_specification_id and (
   public.has_permission('vendor.capture.manage',s.organization_id) or public.has_permission('vendor.project.read',s.organization_id)
   or public.has_permission('capture.operations.read',null)
   or exists(select 1 from public.work_order_capture_bindings b join public.capture_specification_versions v on v.id=b.spec_version_id
     join public.work_orders w on w.id=b.work_order_id where v.specification_id=s.id and w.freelancer_user_id=auth.uid())))
$$;
revoke all on function public.capture_work_order_party(uuid), public.capture_spec_visible(uuid) from public,anon,authenticated;
grant execute on function public.capture_work_order_party(uuid), public.capture_spec_visible(uuid) to egvox_api;

-- 8. Row level security ----------------------------------------------------------------------------------------------
alter table public.capture_taxonomy_nodes enable row level security;
alter table public.capture_spec_templates enable row level security;
alter table public.capture_spec_template_versions enable row level security;
alter table public.capture_specifications enable row level security;
alter table public.capture_specification_versions enable row level security;
alter table public.capture_sop_versions enable row level security;
alter table public.work_order_capture_bindings enable row level security;
alter table public.capture_acknowledgements enable row level security;
alter table public.capture_sessions enable row level security;
alter table public.capture_session_media enable row level security;

drop policy if exists capture_taxonomy_read on public.capture_taxonomy_nodes;
create policy capture_taxonomy_read on public.capture_taxonomy_nodes for select to egvox_api
 using (status='active' or public.has_permission('capture.taxonomy.manage',null));
drop policy if exists capture_taxonomy_write on public.capture_taxonomy_nodes;
create policy capture_taxonomy_write on public.capture_taxonomy_nodes for all to egvox_api
 using (public.has_permission('capture.taxonomy.manage',null)) with check (public.has_permission('capture.taxonomy.manage',null));

drop policy if exists capture_templates_read on public.capture_spec_templates;
create policy capture_templates_read on public.capture_spec_templates for select to egvox_api
 using (status='active' or public.has_permission('capture.template.manage',null));
drop policy if exists capture_templates_write on public.capture_spec_templates;
create policy capture_templates_write on public.capture_spec_templates for all to egvox_api
 using (public.has_permission('capture.template.manage',null)) with check (public.has_permission('capture.template.manage',null));
drop policy if exists capture_template_versions_read on public.capture_spec_template_versions;
create policy capture_template_versions_read on public.capture_spec_template_versions for select to egvox_api using (true);
drop policy if exists capture_template_versions_insert on public.capture_spec_template_versions;
create policy capture_template_versions_insert on public.capture_spec_template_versions for insert to egvox_api
 with check (created_by=auth.uid() and public.has_permission('capture.template.manage',null));

drop policy if exists capture_specs_read on public.capture_specifications;
-- The organization check is inline so INSERT ... RETURNING sees the new row (a STABLE helper cannot see it yet).
create policy capture_specs_read on public.capture_specifications for select to egvox_api
 using (public.has_permission('vendor.capture.manage',organization_id) or public.has_permission('vendor.project.read',organization_id)
   or public.capture_spec_visible(id));
drop policy if exists capture_specs_insert on public.capture_specifications;
create policy capture_specs_insert on public.capture_specifications for insert to egvox_api
 with check (created_by=auth.uid() and public.has_permission('vendor.capture.manage',organization_id));
drop policy if exists capture_specs_update on public.capture_specifications;
create policy capture_specs_update on public.capture_specifications for update to egvox_api
 using (public.has_permission('vendor.capture.manage',organization_id)) with check (public.has_permission('vendor.capture.manage',organization_id));

drop policy if exists capture_spec_versions_read on public.capture_specification_versions;
create policy capture_spec_versions_read on public.capture_specification_versions for select to egvox_api using (public.capture_spec_visible(specification_id));
drop policy if exists capture_spec_versions_insert on public.capture_specification_versions;
create policy capture_spec_versions_insert on public.capture_specification_versions for insert to egvox_api
 with check (created_by=auth.uid() and exists(select 1 from public.capture_specifications s where s.id=specification_id
   and public.has_permission('vendor.capture.manage',s.organization_id)));
drop policy if exists capture_sops_read on public.capture_sop_versions;
create policy capture_sops_read on public.capture_sop_versions for select to egvox_api using (public.capture_spec_visible(specification_id));
drop policy if exists capture_sops_insert on public.capture_sop_versions;
create policy capture_sops_insert on public.capture_sop_versions for insert to egvox_api
 with check (created_by=auth.uid() and exists(select 1 from public.capture_specifications s where s.id=specification_id
   and public.has_permission('vendor.capture.manage',s.organization_id)));

drop policy if exists capture_bindings_read on public.work_order_capture_bindings;
create policy capture_bindings_read on public.work_order_capture_bindings for select to egvox_api
 using (public.capture_work_order_party(work_order_id) is not null);
drop policy if exists capture_bindings_insert on public.work_order_capture_bindings;
create policy capture_bindings_insert on public.work_order_capture_bindings for insert to egvox_api
 with check (bound_by=auth.uid() and exists(select 1 from public.work_orders w where w.id=work_order_id
   and public.has_permission('vendor.work_order.manage',w.organization_id)));

drop policy if exists capture_acks_read on public.capture_acknowledgements;
create policy capture_acks_read on public.capture_acknowledgements for select to egvox_api
 using (public.capture_work_order_party(work_order_id) is not null);
drop policy if exists capture_acks_insert on public.capture_acknowledgements;
create policy capture_acks_insert on public.capture_acknowledgements for insert to egvox_api
 with check (contributor_user_id=auth.uid() and public.has_permission('freelancer.capture.manage',null)
   and exists(select 1 from public.work_orders w where w.id=work_order_id and w.freelancer_user_id=auth.uid()));

drop policy if exists capture_sessions_read on public.capture_sessions;
create policy capture_sessions_read on public.capture_sessions for select to egvox_api
 using (public.capture_work_order_party(work_order_id) is not null);
drop policy if exists capture_sessions_insert on public.capture_sessions;
create policy capture_sessions_insert on public.capture_sessions for insert to egvox_api
 with check (contributor_user_id=auth.uid() and public.has_permission('freelancer.capture.manage',null)
   and exists(select 1 from public.work_orders w where w.id=work_order_id and w.freelancer_user_id=auth.uid() and w.status in ('funding_confirmed','active'))
   and exists(select 1 from public.capture_acknowledgements a where a.work_order_id=capture_sessions.work_order_id
     and a.binding_version=capture_sessions.binding_version and a.contributor_user_id=auth.uid()));
drop policy if exists capture_sessions_update on public.capture_sessions;
create policy capture_sessions_update on public.capture_sessions for update to egvox_api
 using (contributor_user_id=auth.uid()) with check (contributor_user_id=auth.uid());

drop policy if exists capture_session_media_read on public.capture_session_media;
create policy capture_session_media_read on public.capture_session_media for select to egvox_api
 using (exists(select 1 from public.capture_sessions s where s.id=session_id and public.capture_work_order_party(s.work_order_id) is not null));
drop policy if exists capture_session_media_insert on public.capture_session_media;
create policy capture_session_media_insert on public.capture_session_media for insert to egvox_api
 with check (linked_by=auth.uid() and exists(select 1 from public.capture_sessions s join public.media_files f on f.work_order_id=s.work_order_id
   where s.id=session_id and f.id=media_file_id and s.contributor_user_id=auth.uid() and f.freelancer_user_id=auth.uid() and s.status<>'canceled'));

-- 9. Grants (no browser roles; no DELETE) ----------------------------------------------------------------------------
revoke all on public.capture_taxonomy_nodes,public.capture_spec_templates,public.capture_spec_template_versions,public.capture_specifications,
 public.capture_specification_versions,public.capture_sop_versions,public.work_order_capture_bindings,public.capture_acknowledgements,
 public.capture_sessions,public.capture_session_media from public,anon,authenticated;
grant select,insert,update on public.capture_taxonomy_nodes,public.capture_spec_templates,public.capture_specifications,public.capture_sessions to egvox_api;
grant select,insert on public.capture_spec_template_versions,public.capture_specification_versions,public.capture_sop_versions,
 public.work_order_capture_bindings,public.capture_acknowledgements,public.capture_session_media to egvox_api;

commit;
