-- EgvoX Phase 15: Official Project & Workforce Operations (Master PRD §11.3–11.4, Phase 15).
-- An Official Project is generated from a dual-signed enterprise contract with the scope/specification frozen at the
-- contract's confirmed requirement version, a budget equal to the contract total, an internal cost plan, work packages,
-- milestone gates from the contract payment schedule, an assigned platform project manager and data operations lead.
-- Workforce is allocated from the marketplace through restricted (never public) capacity calls to eligible freelancers;
-- invitations are NON-BINDING capacity confirmations: binding engagements need provider-settled funds (AGENTS.md §2) and
-- are created with enterprise production funding in Phase 16. Enterprises see project status and aggregates only,
-- never freelancer identities, and never recruit directly. Ordered and idempotent.
begin;

-- 1. Permissions ---------------------------------------------------------------------------------------------------
insert into public.permissions(id,description) values
 ('official_project.manage','Generate and run Official Projects: work packages, cost plan, milestones and workforce allocation'),
 ('official_project.read','Read Official Project operations across enterprises'),
 ('enterprise.project.read','Read own organization Official Project status, milestones and capacity aggregates'),
 ('freelancer.allocation.respond','Respond to restricted Official Project capacity invitations')
on conflict(id) do update set description=excluded.description;
insert into public.role_permissions(role_id,permission_id)
select r.id,p.id from public.roles r cross join public.permissions p
where (r.id in ('platform_project_manager','super_admin') and p.id in ('official_project.manage','official_project.read'))
   or (r.id in ('data_operations','platform_sales_partnership') and p.id='official_project.read')
   or (r.id in ('enterprise_owner','enterprise_member') and p.id='enterprise.project.read')
   or (r.id in ('freelancer_contributor','freelancer_annotator','freelancer_qa_specialist') and p.id='freelancer.allocation.respond')
on conflict do nothing;

create or replace function public.official_reject_mutation() returns trigger language plpgsql set search_path=pg_catalog,public as $$
begin raise exception '% rows are immutable/append-only',tg_table_name using errcode='55000'; end $$;
revoke all on function public.official_reject_mutation() from public,anon,authenticated;

-- 2. Official Projects (one per signed contract; restricted, never in the public catalog) ---------------------------
create table if not exists public.official_projects (
 id uuid primary key default gen_random_uuid(),
 code text not null unique check(code ~ '^OP-[0-9]{8}-[0-9a-f]{8}$'),
 contract_id uuid not null unique references public.enterprise_contracts(id) on delete restrict,
 request_id uuid not null references public.enterprise_requests(id) on delete restrict,
 organization_id uuid not null references public.organizations(id) on delete restrict,
 requirement_version_id uuid not null references public.enterprise_requirement_versions(id) on delete restrict,
 specification jsonb not null check(jsonb_typeof(specification)='object'),
 specification_sha256 text not null check(specification_sha256 ~ '^[0-9a-f]{64}$'),
 title text not null check(length(trim(title)) between 3 and 200),
 currency char(3) not null check(currency in ('USD','IDR')),
 budget_minor bigint not null check(budget_minor>0),
 cost_plan jsonb not null default '[]'::jsonb check(jsonb_typeof(cost_plan)='array'),
 planned_cost_minor bigint not null default 0 check(planned_cost_minor>=0),
 project_manager_user_id uuid not null references public.profiles(id),
 data_operations_user_id uuid references public.profiles(id),
 status text not null default 'planning' check(status in ('planning','active','paused','completed','canceled')),
 status_reason text check(status_reason is null or length(status_reason)<=1000),
 start_date date, end_date date,
 visibility text not null default 'restricted' check(visibility='restricted'),
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 check(end_date is null or start_date is null or end_date>=start_date)
);
create index if not exists official_projects_org_idx on public.official_projects(organization_id,created_at desc);

create or replace function public.official_project_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare c record; v record; v_sum bigint; v_bad int;
begin
 if tg_op='DELETE' then raise exception 'official projects are kept for audit' using errcode='55000'; end if;
 if tg_op='INSERT' then
   select * into c from public.enterprise_contracts where id=new.contract_id;
   if c is null or c.status<>'signed' then raise exception 'official projects are generated from a contract signed by both parties' using errcode='23514'; end if;
   if c.request_id<>new.request_id or c.organization_id<>new.organization_id or c.requirement_version_id<>new.requirement_version_id
      or c.currency<>new.currency or c.total_minor<>new.budget_minor then
     raise exception 'project scope, organization and budget must match the signed contract' using errcode='23514';
   end if;
   select * into v from public.enterprise_requirement_versions where id=new.requirement_version_id;
   if v.specification_sha256<>new.specification_sha256 or v.specification<>new.specification then
     raise exception 'the frozen specification must equal the confirmed requirement version' using errcode='23514';
   end if;
   if new.status<>'planning' then raise exception 'official projects start in planning' using errcode='23514'; end if;
 else
   if row(new.id,new.code,new.contract_id,new.request_id,new.organization_id,new.requirement_version_id,new.specification,new.specification_sha256,
          new.currency,new.budget_minor,new.created_by,new.created_at)
      is distinct from row(old.id,old.code,old.contract_id,old.request_id,old.organization_id,old.requirement_version_id,old.specification,old.specification_sha256,
          old.currency,old.budget_minor,old.created_by,old.created_at) then
     raise exception 'official project scope, specification and budget are frozen' using errcode='55000';
   end if;
   if old.status in ('completed','canceled') and row(new.*) is distinct from row(old.*) then
     raise exception 'closed official projects are immutable' using errcode='55000';
   end if;
   if new.status<>old.status and not (
     (old.status='planning' and new.status in ('active','canceled')) or
     (old.status='active' and new.status in ('paused','completed','canceled')) or
     (old.status='paused' and new.status in ('active','canceled'))) then
     raise exception 'invalid official project transition % -> %',old.status,new.status using errcode='23514';
   end if;
   if new.status='active' and old.status='planning' then
     if not exists(select 1 from public.official_project_work_packages w where w.project_id=new.id and w.status<>'canceled') then
       raise exception 'activate the project after planning at least one work package' using errcode='23514';
     end if;
     if not exists(select 1 from public.official_project_milestones m where m.project_id=new.id) then
       raise exception 'activate the project after creating its milestone gates' using errcode='23514';
     end if;
   end if;
   if new.status='completed' and exists(select 1 from public.official_project_milestones m where m.project_id=new.id and m.status not in ('ready_for_review','accepted')) then
     raise exception 'every milestone gate must be ready for review before completion' using errcode='23514';
   end if;
   if new.status in ('canceled','paused') and length(trim(coalesce(new.status_reason,'')))<5 then
     raise exception 'pausing or canceling needs a reason' using errcode='23514';
   end if;
 end if;
 -- Cost plan: integer minor lines per role; the plan may not exceed the contract budget.
 select count(*) into v_bad from jsonb_array_elements(new.cost_plan) l where jsonb_typeof(l->'amount_minor')<>'number'
   or (l->>'amount_minor')::numeric<>trunc((l->>'amount_minor')::numeric) or (l->>'amount_minor')::numeric<0 or length(coalesce(l->>'label',''))<2;
 if v_bad>0 then raise exception 'cost plan lines need a label and an integer minor amount' using errcode='23514'; end if;
 select coalesce(sum((l->>'amount_minor')::bigint),0) into v_sum from jsonb_array_elements(new.cost_plan) l;
 if v_sum<>new.planned_cost_minor then raise exception 'planned cost must equal the cost plan lines' using errcode='23514'; end if;
 if new.planned_cost_minor>new.budget_minor then raise exception 'the cost plan exceeds the contract budget' using errcode='23514'; end if;
 if not exists(select 1 from public.user_role_assignments u join public.role_permissions rp on rp.role_id=u.role_id
     where u.user_id=new.project_manager_user_id and u.organization_id is null and u.status='active' and rp.permission_id='official_project.manage') then
   raise exception 'the project manager needs official project management authority' using errcode='42501';
 end if;
 if new.data_operations_user_id is not null and not exists(select 1 from public.user_role_assignments u where u.user_id=new.data_operations_user_id
     and u.organization_id is null and u.status='active' and u.role_id in ('data_operations','super_admin')) then
   raise exception 'the data operations lead needs a data operations role' using errcode='42501';
 end if;
 new.updated_at:=now();
 return new;
end $$;
revoke all on function public.official_project_guard() from public,anon,authenticated;

-- 3. Work packages ----------------------------------------------------------------------------------------------------
create table if not exists public.official_project_work_packages (
 id uuid primary key default gen_random_uuid(),
 project_id uuid not null references public.official_projects(id) on delete restrict,
 code text not null check(code ~ '^WP-[0-9]{2,3}$'),
 title text not null check(length(trim(title)) between 3 and 200),
 scope text not null check(length(trim(scope)) between 10 and 5000),
 role_id text not null check(role_id in ('freelancer_contributor','freelancer_annotator','freelancer_qa_specialist')),
 target_quantity numeric(14,2) not null check(target_quantity>0),
 quantity_unit text not null check(quantity_unit in ('video_hours','clips','sessions','tasks','frames')),
 required_capacity integer not null check(required_capacity between 1 and 100000),
 capacity_period text not null default 'week' check(capacity_period in ('day','week','month')),
 acceptance_criteria jsonb not null default '[]'::jsonb check(jsonb_typeof(acceptance_criteria)='array'),
 target_locations jsonb not null default '[]'::jsonb check(jsonb_typeof(target_locations)='array'),
 milestone_sequence integer check(milestone_sequence between 1 and 24),
 due_date date,
 status text not null default 'draft' check(status in ('draft','open','in_progress','completed','canceled')),
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 unique(project_id,code)
);
create or replace function public.official_work_package_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare p record;
begin
 if tg_op='DELETE' then raise exception 'work packages are kept for audit; cancel instead' using errcode='55000'; end if;
 select * into p from public.official_projects where id=new.project_id;
 if p.status in ('completed','canceled') then raise exception 'closed official projects cannot change work packages' using errcode='55000'; end if;
 if tg_op='UPDATE' then
   if new.project_id<>old.project_id or new.code<>old.code or new.role_id<>old.role_id or new.created_at<>old.created_at then
     raise exception 'work package identity is immutable' using errcode='55000';
   end if;
   if old.status in ('completed','canceled') and row(new.*) is distinct from row(old.*) then raise exception 'closed work packages are immutable' using errcode='55000'; end if;
   if new.status<>old.status and not (
     (old.status='draft' and new.status in ('open','canceled')) or
     (old.status='open' and new.status in ('in_progress','canceled')) or
     (old.status='in_progress' and new.status in ('completed','canceled'))) then
     raise exception 'invalid work package transition % -> %',old.status,new.status using errcode='23514';
   end if;
   if new.status='in_progress' and old.status='open' and not exists(select 1 from public.workforce_allocations a where a.work_package_id=new.id and a.status='active') then
     raise exception 'work starts when at least one allocation is active' using errcode='23514';
   end if;
 end if;
 if new.milestone_sequence is not null and tg_op='UPDATE' and exists(select 1 from public.official_project_milestones m where m.project_id=new.project_id)
    and not exists(select 1 from public.official_project_milestones m where m.project_id=new.project_id and m.sequence=new.milestone_sequence) then
   raise exception 'work packages link to an existing milestone gate' using errcode='23514';
 end if;
 new.updated_at:=now();
 return new;
end $$;
revoke all on function public.official_work_package_guard() from public,anon,authenticated;
drop trigger if exists official_work_packages_guard on public.official_project_work_packages;
create trigger official_work_packages_guard before insert or update or delete on public.official_project_work_packages for each row execute function public.official_work_package_guard();

-- 4. Milestone gates (from the contract payment schedule; enterprise acceptance is Phase 16) ------------------------
create table if not exists public.official_project_milestones (
 id uuid primary key default gen_random_uuid(),
 project_id uuid not null references public.official_projects(id) on delete restrict,
 sequence integer not null check(sequence between 1 and 24),
 title text not null check(length(trim(title)) between 2 and 200),
 amount_minor bigint not null check(amount_minor>0),
 due_date date,
 acceptance_gate jsonb not null default '[]'::jsonb check(jsonb_typeof(acceptance_gate)='array'),
 status text not null default 'planned' check(status in ('planned','in_progress','ready_for_review','accepted','blocked')),
 status_reason text check(status_reason is null or length(status_reason)<=1000),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 unique(project_id,sequence)
);
create or replace function public.official_milestone_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_open int;
begin
 if tg_op='DELETE' then raise exception 'milestone gates are kept for audit' using errcode='55000'; end if;
 if tg_op='INSERT' then
   if new.status<>'planned' then raise exception 'milestone gates start planned' using errcode='23514'; end if;
   return new;
 end if;
 if row(new.project_id,new.sequence,new.amount_minor,new.created_at) is distinct from row(old.project_id,old.sequence,old.amount_minor,old.created_at) then
   raise exception 'milestone gates follow the contract payment schedule and are immutable' using errcode='55000';
 end if;
 if new.status<>old.status and not (
   (old.status='planned' and new.status in ('in_progress','blocked')) or
   (old.status='in_progress' and new.status in ('ready_for_review','blocked')) or
   (old.status='blocked' and new.status in ('in_progress')) or
   (old.status='ready_for_review' and new.status in ('in_progress','blocked'))) then
   -- 'accepted' is recorded by enterprise acceptance in Phase 16.
   raise exception 'invalid milestone gate transition % -> %',old.status,new.status using errcode='23514';
 end if;
 if new.status='ready_for_review' and old.status<>new.status then
   select count(*) into v_open from public.official_project_work_packages w where w.project_id=new.project_id and w.milestone_sequence=new.sequence
     and w.status not in ('completed','canceled');
   if v_open>0 then raise exception 'milestone gate is ready only when its % linked work package(s) are completed',v_open using errcode='23514'; end if;
   if not exists(select 1 from public.official_project_work_packages w where w.project_id=new.project_id and w.milestone_sequence=new.sequence and w.status='completed') then
     raise exception 'link and complete at least one work package before the gate is ready' using errcode='23514';
   end if;
 end if;
 if new.status='blocked' and length(trim(coalesce(new.status_reason,'')))<5 then raise exception 'blocked gates need a reason' using errcode='23514'; end if;
 new.updated_at:=now();
 return new;
end $$;
revoke all on function public.official_milestone_guard() from public,anon,authenticated;
drop trigger if exists official_milestones_guard on public.official_project_milestones;
create trigger official_milestones_guard before insert or update or delete on public.official_project_milestones for each row execute function public.official_milestone_guard();

drop trigger if exists official_projects_guard on public.official_projects;
create trigger official_projects_guard before insert or update or delete on public.official_projects for each row execute function public.official_project_guard();

-- 5. Workforce allocations: restricted capacity calls and allocation (non-binding until Phase 16 funding) ------------
create table if not exists public.workforce_allocations (
 id uuid primary key default gen_random_uuid(),
 project_id uuid not null references public.official_projects(id) on delete restrict,
 work_package_id uuid not null references public.official_project_work_packages(id) on delete restrict,
 freelancer_user_id uuid not null references public.profiles(id) on delete restrict,
 listing_id uuid not null references public.service_listings(id) on delete restrict,
 role_id text not null check(role_id in ('freelancer_contributor','freelancer_annotator','freelancer_qa_specialist')),
 capacity_units integer not null check(capacity_units between 1 and 100000),
 capacity_period text not null check(capacity_period in ('day','week','month')),
 message text not null default '' check(length(message)<=1000),
 status text not null default 'invited' check(status in ('invited','accepted','declined','active','released','replaced','expired','withdrawn')),
 response_reason text check(response_reason is null or length(response_reason)<=1000),
 replaces_allocation_id uuid references public.workforce_allocations(id) on delete restrict,
 invited_by uuid not null references public.profiles(id),
 responded_at timestamptz,
 expires_at timestamptz not null,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 check(expires_at>created_at and expires_at<=created_at+interval '30 days')
);
create unique index if not exists workforce_allocations_open_uq on public.workforce_allocations(work_package_id,freelancer_user_id)
 where status in ('invited','accepted','active');
create index if not exists workforce_allocations_freelancer_idx on public.workforce_allocations(freelancer_user_id,status);
create or replace function public.workforce_allocation_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare w record; p record; l record;
begin
 if tg_op='DELETE' then raise exception 'allocations are kept for audit' using errcode='55000'; end if;
 select * into w from public.official_project_work_packages where id=new.work_package_id;
 select * into p from public.official_projects where id=new.project_id;
 if tg_op='INSERT' then
   if w is null or w.project_id<>new.project_id or w.role_id<>new.role_id then
     raise exception 'allocations must match the work package and its role' using errcode='23514';
   end if;
   if p.status not in ('planning','active') or w.status not in ('draft','open','in_progress') then
     raise exception 'allocations are made for planning or active projects with open work packages' using errcode='23514';
   end if;
   if new.status<>'invited' then raise exception 'allocations start as restricted invitations' using errcode='23514'; end if;
   -- Eligibility (PRD §11.4): approved profile, verified qualification and a published, available listing of the role.
   select sl.freelancer_user_id,sl.role_id,sl.status,sl.availability_status into l from public.service_listings sl where sl.id=new.listing_id;
   if l is null or l.freelancer_user_id<>new.freelancer_user_id or l.role_id<>new.role_id or l.status<>'published' or l.availability_status='unavailable' then
     raise exception 'the freelancer needs a published, available listing for this role' using errcode='23514';
   end if;
   if not exists(select 1 from public.freelancer_profiles fp where fp.user_id=new.freelancer_user_id and fp.profile_status='approved')
      or not exists(select 1 from public.freelancer_profile_roles r where r.user_id=new.freelancer_user_id and r.role_id=new.role_id and r.qualification_status='verified') then
     raise exception 'the freelancer needs an approved profile and a verified qualification for this role' using errcode='23514';
   end if;
   if exists(select 1 from public.freelancer_conflict_declarations d where d.user_id=new.freelancer_user_id and d.status='active'
       and d.organization_id=p.organization_id) then
     raise exception 'conflict of interest: the freelancer declared a conflict with this enterprise' using errcode='42501';
   end if;
   if exists(select 1 from public.organization_members m where m.user_id=new.freelancer_user_id and m.organization_id=p.organization_id and m.status='active') then
     raise exception 'conflict of interest: members of the enterprise cannot be allocated to its project' using errcode='42501';
   end if;
   if new.replaces_allocation_id is not null and not exists(select 1 from public.workforce_allocations a where a.id=new.replaces_allocation_id
       and a.work_package_id=new.work_package_id and a.status in ('active','released','replaced')) then
     raise exception 'replacements reference an allocation of the same work package' using errcode='23514';
   end if;
   return new;
 end if;
 if row(new.id,new.project_id,new.work_package_id,new.freelancer_user_id,new.listing_id,new.role_id,new.capacity_units,new.capacity_period,
        new.message,new.replaces_allocation_id,new.invited_by,new.expires_at,new.created_at)
    is distinct from row(old.id,old.project_id,old.work_package_id,old.freelancer_user_id,old.listing_id,old.role_id,old.capacity_units,old.capacity_period,
        old.message,old.replaces_allocation_id,old.invited_by,old.expires_at,old.created_at) then
   raise exception 'allocation terms are immutable; invite again' using errcode='55000';
 end if;
 if new.status<>old.status and not (
   (old.status='invited' and new.status in ('accepted','declined','expired','withdrawn')) or
   (old.status='accepted' and new.status in ('active','withdrawn','released')) or
   (old.status='active' and new.status in ('released','replaced'))) then
   raise exception 'invalid allocation transition % -> %',old.status,new.status using errcode='23514';
 end if;
 if new.status in ('accepted','declined') and old.status='invited' then
   if old.expires_at<now() then raise exception 'the capacity invitation has expired' using errcode='23514'; end if;
   if new.status='declined' and length(trim(coalesce(new.response_reason,'')))<3 then raise exception 'declining needs a reason' using errcode='23514'; end if;
   new.responded_at:=now();
 end if;
 if new.status='active' and old.status='accepted' and p.status<>'active' then
   raise exception 'allocations become active when the project is active' using errcode='23514';
 end if;
 new.updated_at:=now();
 return new;
end $$;
revoke all on function public.workforce_allocation_guard() from public,anon,authenticated;
drop trigger if exists workforce_allocations_guard on public.workforce_allocations;
create trigger workforce_allocations_guard before insert or update or delete on public.workforce_allocations for each row execute function public.workforce_allocation_guard();

-- 6. Append-only operations log ---------------------------------------------------------------------------------------
create table if not exists public.official_project_events (
 id bigint generated always as identity primary key,
 project_id uuid not null references public.official_projects(id) on delete restrict,
 actor_user_id uuid not null references public.profiles(id) on delete restrict,
 action text not null check(action ~ '^official\.[a-z_.]{3,80}$'),
 target_type text not null check(target_type in ('official_project','work_package','milestone','allocation')),
 target_id text not null check(length(target_id) between 3 and 80),
 metadata jsonb not null default '{}'::jsonb check(jsonb_typeof(metadata)='object'),
 created_at timestamptz not null default now()
);
create index if not exists official_project_events_idx on public.official_project_events(project_id,created_at);
drop trigger if exists official_project_events_append_only on public.official_project_events;
create trigger official_project_events_append_only before update or delete on public.official_project_events for each row execute function public.official_reject_mutation();

-- 7. Helpers (SECURITY DEFINER; server role only) ----------------------------------------------------------------------
create or replace function public.official_project_visible(p_project_id uuid) returns boolean language sql stable security definer
set search_path=pg_catalog,public as $$
 select exists(select 1 from public.official_projects p where p.id=p_project_id and (
   public.has_permission('official_project.manage',null) or public.has_permission('official_project.read',null)
   or public.has_permission('enterprise.project.read',p.organization_id)
   or exists(select 1 from public.workforce_allocations a where a.project_id=p.id and a.freelancer_user_id=auth.uid())))
$$;
-- Eligible marketplace supply for a work package (identifiers and public listing facts only; no prices exist).
create or replace function public.official_eligible_freelancers(p_work_package_id uuid) returns jsonb language plpgsql stable security definer
set search_path=pg_catalog,public as $$
declare w record; p record;
begin
 if not public.has_permission('official_project.manage',null) then return null; end if;
 select * into w from public.official_project_work_packages where id=p_work_package_id;
 if w is null then return null; end if;
 select * into p from public.official_projects where id=w.project_id;
 return coalesce((select jsonb_agg(jsonb_build_object('freelancer_user_id',sl.freelancer_user_id,'listing_id',sl.id,'public_handle',fp.public_handle,
     'headline',fp.headline,'country_code',fp.country_code,'city',fp.city,'availability_status',sl.availability_status,'capacity_units',sl.capacity_units,
     'capacity_period',sl.capacity_period,'listing_title',sl.title,
     'allocated',exists(select 1 from public.workforce_allocations a where a.work_package_id=w.id and a.freelancer_user_id=sl.freelancer_user_id
        and a.status in ('invited','accepted','active'))) order by fp.public_handle)
   from public.service_listings sl join public.freelancer_profiles fp on fp.user_id=sl.freelancer_user_id
   join public.freelancer_profile_roles r on r.user_id=sl.freelancer_user_id and r.role_id=sl.role_id and r.qualification_status='verified'
   where sl.role_id=w.role_id and sl.status='published' and sl.availability_status<>'unavailable' and fp.profile_status='approved'
     and not exists(select 1 from public.freelancer_conflict_declarations d where d.user_id=sl.freelancer_user_id and d.status='active' and d.organization_id=p.organization_id)
     and not exists(select 1 from public.organization_members m where m.user_id=sl.freelancer_user_id and m.organization_id=p.organization_id and m.status='active')
     and (jsonb_array_length(w.target_locations)=0 or w.target_locations ? fp.country_code)),'[]'::jsonb);
end $$;
-- Capacity aggregates per work package (numbers only) for viewers who cannot read allocations, such as the enterprise.
create or replace function public.official_capacity_summary(p_project_id uuid) returns jsonb language plpgsql stable security definer
set search_path=pg_catalog,public as $$
begin
 if not public.official_project_visible(p_project_id) then return null; end if;
 return coalesce((select jsonb_object_agg(w.id::text,jsonb_build_object(
   'confirmed',coalesce((select sum(a.capacity_units) from public.workforce_allocations a where a.work_package_id=w.id and a.status in ('accepted','active')),0),
   'pending',coalesce((select sum(a.capacity_units) from public.workforce_allocations a where a.work_package_id=w.id and a.status='invited' and a.expires_at>now()),0),
   'active_allocations',(select count(*) from public.workforce_allocations a where a.work_package_id=w.id and a.status='active')))
  from public.official_project_work_packages w where w.project_id=p_project_id),'{}'::jsonb);
end $$;
revoke all on function public.official_project_visible(uuid),public.official_eligible_freelancers(uuid),public.official_capacity_summary(uuid) from public,anon,authenticated;
grant execute on function public.official_project_visible(uuid),public.official_eligible_freelancers(uuid),public.official_capacity_summary(uuid) to egvox_api;

-- 8. Row level security ------------------------------------------------------------------------------------------------
alter table public.official_projects enable row level security;
alter table public.official_project_work_packages enable row level security;
alter table public.official_project_milestones enable row level security;
alter table public.workforce_allocations enable row level security;
alter table public.official_project_events enable row level security;

drop policy if exists official_projects_read on public.official_projects;
-- Platform permissions inline so INSERT ... RETURNING sees the new row; other viewers through the definer helper.
create policy official_projects_read on public.official_projects for select to egvox_api using (
 public.has_permission('official_project.manage',null) or public.has_permission('official_project.read',null) or public.official_project_visible(id));
drop policy if exists official_projects_insert on public.official_projects;
create policy official_projects_insert on public.official_projects for insert to egvox_api
 with check (created_by=auth.uid() and public.has_permission('official_project.manage',null));
drop policy if exists official_projects_update on public.official_projects;
create policy official_projects_update on public.official_projects for update to egvox_api
 using (public.has_permission('official_project.manage',null)) with check (public.has_permission('official_project.manage',null));

drop policy if exists official_work_packages_read on public.official_project_work_packages;
create policy official_work_packages_read on public.official_project_work_packages for select to egvox_api using (public.official_project_visible(project_id));
drop policy if exists official_work_packages_write on public.official_project_work_packages;
create policy official_work_packages_write on public.official_project_work_packages for insert to egvox_api
 with check (created_by=auth.uid() and public.has_permission('official_project.manage',null));
drop policy if exists official_work_packages_update on public.official_project_work_packages;
create policy official_work_packages_update on public.official_project_work_packages for update to egvox_api
 using (public.has_permission('official_project.manage',null)) with check (public.has_permission('official_project.manage',null));

drop policy if exists official_milestones_read on public.official_project_milestones;
create policy official_milestones_read on public.official_project_milestones for select to egvox_api using (public.official_project_visible(project_id));
drop policy if exists official_milestones_write on public.official_project_milestones;
create policy official_milestones_write on public.official_project_milestones for insert to egvox_api with check (public.has_permission('official_project.manage',null));
drop policy if exists official_milestones_update on public.official_project_milestones;
create policy official_milestones_update on public.official_project_milestones for update to egvox_api
 using (public.has_permission('official_project.manage',null)) with check (public.has_permission('official_project.manage',null));

-- Enterprises never read allocations (no freelancer identities); freelancers read their own.
drop policy if exists workforce_allocations_read on public.workforce_allocations;
create policy workforce_allocations_read on public.workforce_allocations for select to egvox_api using (
 freelancer_user_id=auth.uid() or public.has_permission('official_project.manage',null) or public.has_permission('official_project.read',null));
drop policy if exists workforce_allocations_insert on public.workforce_allocations;
create policy workforce_allocations_insert on public.workforce_allocations for insert to egvox_api
 with check (invited_by=auth.uid() and public.has_permission('official_project.manage',null));
drop policy if exists workforce_allocations_update on public.workforce_allocations;
create policy workforce_allocations_update on public.workforce_allocations for update to egvox_api
 using (public.has_permission('official_project.manage',null) or (freelancer_user_id=auth.uid() and public.has_permission('freelancer.allocation.respond',null)))
 with check (public.has_permission('official_project.manage',null) or (freelancer_user_id=auth.uid() and public.has_permission('freelancer.allocation.respond',null)));

drop policy if exists official_project_events_read on public.official_project_events;
create policy official_project_events_read on public.official_project_events for select to egvox_api
 using (public.has_permission('official_project.manage',null) or public.has_permission('official_project.read',null));
drop policy if exists official_project_events_insert on public.official_project_events;
create policy official_project_events_insert on public.official_project_events for insert to egvox_api
 with check (actor_user_id=auth.uid() and public.official_project_visible(project_id));

-- 9. Grants (no browser roles) -----------------------------------------------------------------------------------------
revoke all on public.official_projects,public.official_project_work_packages,public.official_project_milestones,public.workforce_allocations,
 public.official_project_events from public,anon,authenticated;
revoke all on sequence public.official_project_events_id_seq from public,anon,authenticated;
grant select,insert,update on public.official_projects,public.official_project_work_packages,public.official_project_milestones,public.workforce_allocations to egvox_api;
grant select,insert on public.official_project_events to egvox_api;
grant usage on sequence public.official_project_events_id_seq to egvox_api;

commit;
