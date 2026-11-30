-- EgvoX Phase 06: Discovery, deterministic matching, QA conflict checks, shortlist, non-binding screening
-- and draft recruitment requests. Ordered and idempotent. Hosted application is a separately authorized release.
-- Explicitly out of scope (Phase 07+): private offers, counteroffers, funds checks/reservations, agreements,
-- Work Orders, payments and payouts. No table in this migration carries price, rate, fee, budget or currency.
begin;

-- 1. Permissions -------------------------------------------------------------------------------------------
insert into public.permissions(id,description) values
 ('vendor.discovery.read','Discover eligible freelancers for own published projects'),
 ('vendor.shortlist.manage','Manage own project candidate shortlist and non-binding screening'),
 ('vendor.recruitment_request.read','Read own draft recruitment requests'),
 ('vendor.recruitment_request.write','Create and cancel own draft recruitment requests'),
 ('freelancer.conflict.manage','Manage own conflict-of-interest declarations'),
 ('freelancer.screening.respond','Read and respond to own non-binding screening invitations')
on conflict(id) do update set description=excluded.description;

insert into public.role_permissions(role_id,permission_id)
select r.id,p.id from public.roles r cross join public.permissions p
where (r.id in ('vendor_owner','vendor_admin','vendor_project_manager')
       and p.id in ('vendor.discovery.read','vendor.shortlist.manage','vendor.recruitment_request.read','vendor.recruitment_request.write'))
   or (r.id in ('freelancer_contributor','freelancer_annotator','freelancer_qa_specialist')
       and p.id in ('freelancer.conflict.manage','freelancer.screening.respond'))
on conflict do nothing;

-- 2. Versioned, immutable ranking policy (configuration, not business data) ---------------------------------
create table if not exists public.discovery_ranking_policies (
 version integer primary key check(version between 1 and 10000),
 weights jsonb not null check(jsonb_typeof(weights)='object'),
 fairness jsonb not null check(jsonb_typeof(fairness)='object'),
 excluded_signals text[] not null,
 description text not null check(length(trim(description)) between 10 and 2000),
 created_at timestamptz not null default now(),
 check(not (weights ?| array['price','price_fit','rate','budget','fee','cost','commission'])),
 check(excluded_signals @> array['price','rate','budget','fee']::text[])
);
create or replace function public.reject_ranking_policy_mutation() returns trigger language plpgsql
set search_path=pg_catalog,public as $$
begin raise exception 'Discovery ranking policies are immutable; publish a new version' using errcode='55000'; end; $$;
drop trigger if exists discovery_ranking_policies_immutable on public.discovery_ranking_policies;
create trigger discovery_ranking_policies_immutable before update or delete on public.discovery_ranking_policies
 for each row execute function public.reject_ranking_policy_mutation();

insert into public.discovery_ranking_policies(version,weights,fairness,excluded_signals,description) values
(1,
 '{"capability_match":25,"specification_compatibility":15,"verified_skills":15,"availability_capacity":15,"sla_fit":5,"profile_completeness":5,"performance_quality":10,"fairness_exposure":10}'::jsonb,
 '{"new_listing_days":30,"low_exposure_shortlists":3,"min_performance_sample":5}'::jsonb,
 array['price','rate','budget','fee','price_fit','low_price','gender','age','religion','ethnicity','nationality_preference','disability'],
 'Phase 06 deterministic ranking v1: hard eligibility first, then capability, specification compatibility, verified skills, availability/capacity, SLA, completeness, performance (only above minimum sample) and bounded new-freelancer exposure. Price is never a signal.')
on conflict(version) do nothing;

-- 3. Conflict-of-interest declarations -----------------------------------------------------------------------
create table if not exists public.freelancer_conflict_declarations (
 id uuid primary key default gen_random_uuid(),
 user_id uuid not null references public.freelancer_profiles(user_id) on delete cascade,
 subject_type text not null check(subject_type in ('organization','project')),
 organization_id uuid references public.organizations(id) on delete restrict,
 project_id uuid references public.project_listings(id) on delete restrict,
 relationship text not null check(relationship in ('employment','ownership','family','prior_contribution','financial_interest','other')),
 description text not null default '' check(length(description)<=2000),
 status text not null default 'active' check(status in ('active','withdrawn')),
 created_at timestamptz not null default now(),
 withdrawn_at timestamptz,
 check((subject_type='organization' and organization_id is not null and project_id is null)
    or (subject_type='project' and project_id is not null and organization_id is null)),
 check((status='withdrawn')=(withdrawn_at is not null))
);
create unique index if not exists freelancer_conflict_active_org_uidx on public.freelancer_conflict_declarations(user_id,organization_id)
 where status='active' and subject_type='organization';
create unique index if not exists freelancer_conflict_active_project_uidx on public.freelancer_conflict_declarations(user_id,project_id)
 where status='active' and subject_type='project';

-- 4. Project candidate shortlist ------------------------------------------------------------------------------
create table if not exists public.project_shortlist_entries (
 id uuid primary key default gen_random_uuid(),
 project_id uuid not null,
 organization_id uuid not null,
 freelancer_user_id uuid not null references public.freelancer_profiles(user_id) on delete restrict,
 listing_id uuid not null,
 role_id text not null check(role_id in ('freelancer_contributor','freelancer_annotator','freelancer_qa_specialist')),
 source text not null check(source in ('discovery','application','invitation','catalog')),
 application_id uuid references public.project_applications(id) on delete restrict,
 status text not null default 'shortlisted'
  check(status in ('shortlisted','screening_invited','screening_responded','screening_declined','qualified','not_qualified','removed')),
 match_score numeric(6,3) not null check(match_score between 0 and 100),
 match_snapshot jsonb not null check(jsonb_typeof(match_snapshot)='object'),
 policy_version integer not null references public.discovery_ranking_policies(version),
 vendor_note text not null default '' check(length(vendor_note)<=2000),
 decision_reason text check(decision_reason is null or length(decision_reason)<=2000),
 created_by uuid not null references public.profiles(id),
 decided_by uuid references public.profiles(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 unique(project_id,freelancer_user_id),
 unique(id,project_id),
 foreign key(project_id,organization_id) references public.project_listings(id,organization_id) on delete restrict,
 foreign key(listing_id,freelancer_user_id) references public.service_listings(id,freelancer_user_id) on delete restrict
);
create index if not exists project_shortlist_project_idx on public.project_shortlist_entries(project_id,status,match_score desc);
create index if not exists project_shortlist_freelancer_idx on public.project_shortlist_entries(freelancer_user_id,status);

-- 5. Non-binding screening invitations ------------------------------------------------------------------------
create table if not exists public.screening_invitations (
 id uuid primary key default gen_random_uuid(),
 shortlist_entry_id uuid not null,
 project_id uuid not null,
 freelancer_user_id uuid not null references public.profiles(id) on delete restrict,
 invited_by uuid not null references public.profiles(id),
 questions jsonb not null check(jsonb_typeof(questions)='array' and jsonb_array_length(questions) between 1 and 10),
 invitation_note text not null default '' check(length(invitation_note)<=2000),
 non_binding boolean not null default true check(non_binding),
 disclaimer text not null check(length(disclaimer) between 40 and 1000),
 status text not null default 'pending' check(status in ('pending','responded','declined','expired','revoked')),
 answers jsonb not null default '{}'::jsonb check(jsonb_typeof(answers)='object'),
 responded_at timestamptz,
 expires_at timestamptz not null,
 created_at timestamptz not null default now(),
 foreign key(shortlist_entry_id,project_id) references public.project_shortlist_entries(id,project_id) on delete restrict
);
create unique index if not exists screening_invitations_one_pending_uidx on public.screening_invitations(shortlist_entry_id) where status='pending';
create index if not exists screening_invitations_freelancer_idx on public.screening_invitations(freelancer_user_id,status,created_at desc);

-- 6. Draft recruitment requests (Phase 06 exit: create a recruitment request from discovery). Phase 07 extends
-- the lifecycle (eligibility_check/open/offer preparation); Phase 06 only permits draft and canceled.
create table if not exists public.recruitment_requests (
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null,
 project_id uuid not null,
 project_version integer not null,
 role_id text not null check(role_id in ('freelancer_contributor','freelancer_annotator','freelancer_qa_specialist')),
 title text not null check(length(trim(title)) between 5 and 180),
 scope_summary text not null check(length(trim(scope_summary)) between 20 and 3000),
 quantity numeric(14,2) check(quantity is null or quantity>0),
 quantity_unit text not null default 'clips' check(length(quantity_unit) between 1 and 40),
 location jsonb not null default '{}'::jsonb check(jsonb_typeof(location)='object'),
 deadline timestamptz,
 status text not null default 'draft' check(status in ('draft','canceled')),
 cancel_reason text check(cancel_reason is null or length(cancel_reason)<=2000),
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 check((status='canceled')=(cancel_reason is not null)),
 foreign key(project_id,organization_id) references public.project_listings(id,organization_id) on delete restrict,
 foreign key(project_id,project_version) references public.project_listing_versions(project_id,version_number) on delete restrict
);
create index if not exists recruitment_requests_org_idx on public.recruitment_requests(organization_id,status,created_at desc);

create table if not exists public.recruitment_request_candidates (
 request_id uuid not null references public.recruitment_requests(id) on delete restrict,
 shortlist_entry_id uuid not null references public.project_shortlist_entries(id) on delete restrict,
 freelancer_user_id uuid not null references public.profiles(id) on delete restrict,
 listing_id uuid not null references public.service_listings(id) on delete restrict,
 match_score numeric(6,3) not null check(match_score between 0 and 100),
 match_snapshot jsonb not null check(jsonb_typeof(match_snapshot)='object'),
 policy_version integer not null references public.discovery_ranking_policies(version),
 created_at timestamptz not null default now(),
 primary key(request_id,freelancer_user_id),
 unique(request_id,shortlist_entry_id)
);

-- Supporting index for capability tag search in the public catalog.
create index if not exists service_listings_capability_tags_gin on public.service_listings using gin(capability_tags) where status='published';

-- 7. RLS ---------------------------------------------------------------------------------------------------------
alter table public.discovery_ranking_policies enable row level security;
alter table public.freelancer_conflict_declarations enable row level security;
alter table public.project_shortlist_entries enable row level security;
alter table public.screening_invitations enable row level security;
alter table public.recruitment_requests enable row level security;
alter table public.recruitment_request_candidates enable row level security;

drop policy if exists discovery_policies_api_read on public.discovery_ranking_policies;
create policy discovery_policies_api_read on public.discovery_ranking_policies for select to egvox_api using (true);

drop policy if exists conflict_declarations_owner_read on public.freelancer_conflict_declarations;
create policy conflict_declarations_owner_read on public.freelancer_conflict_declarations for select to egvox_api
 using (user_id=auth.uid() or public.has_permission('freelancer.moderation.read',null));
drop policy if exists conflict_declarations_owner_insert on public.freelancer_conflict_declarations;
create policy conflict_declarations_owner_insert on public.freelancer_conflict_declarations for insert to egvox_api
 with check (user_id=auth.uid() and status='active' and public.has_permission('freelancer.conflict.manage',null));
drop policy if exists conflict_declarations_owner_update on public.freelancer_conflict_declarations;
create policy conflict_declarations_owner_update on public.freelancer_conflict_declarations for update to egvox_api
 using (user_id=auth.uid() and public.has_permission('freelancer.conflict.manage',null))
 with check (user_id=auth.uid() and public.has_permission('freelancer.conflict.manage',null));

drop policy if exists shortlist_vendor_read on public.project_shortlist_entries;
create policy shortlist_vendor_read on public.project_shortlist_entries for select to egvox_api
 using (public.has_permission('vendor.shortlist.manage',organization_id) or public.has_permission('vendor.recruitment_request.read',organization_id));
drop policy if exists shortlist_vendor_insert on public.project_shortlist_entries;
create policy shortlist_vendor_insert on public.project_shortlist_entries for insert to egvox_api
 with check (created_by=auth.uid() and public.has_permission('vendor.shortlist.manage',organization_id));
drop policy if exists shortlist_vendor_update on public.project_shortlist_entries;
create policy shortlist_vendor_update on public.project_shortlist_entries for update to egvox_api
 using (public.has_permission('vendor.shortlist.manage',organization_id))
 with check (public.has_permission('vendor.shortlist.manage',organization_id));

drop policy if exists screening_scoped_read on public.screening_invitations;
create policy screening_scoped_read on public.screening_invitations for select to egvox_api
 using (freelancer_user_id=auth.uid() or exists(select 1 from public.project_listings p where p.id=project_id
   and public.has_permission('vendor.shortlist.manage',p.organization_id)));
drop policy if exists screening_vendor_insert on public.screening_invitations;
create policy screening_vendor_insert on public.screening_invitations for insert to egvox_api
 with check (invited_by=auth.uid() and exists(select 1 from public.project_listings p where p.id=project_id
   and public.has_permission('vendor.shortlist.manage',p.organization_id)));
drop policy if exists screening_vendor_update on public.screening_invitations;
create policy screening_vendor_update on public.screening_invitations for update to egvox_api
 using (exists(select 1 from public.project_listings p where p.id=project_id and public.has_permission('vendor.shortlist.manage',p.organization_id)))
 with check (exists(select 1 from public.project_listings p where p.id=project_id and public.has_permission('vendor.shortlist.manage',p.organization_id)));
drop policy if exists screening_freelancer_update on public.screening_invitations;
create policy screening_freelancer_update on public.screening_invitations for update to egvox_api
 using (freelancer_user_id=auth.uid() and public.has_permission('freelancer.screening.respond',null))
 with check (freelancer_user_id=auth.uid() and public.has_permission('freelancer.screening.respond',null));

drop policy if exists recruitment_requests_vendor_read on public.recruitment_requests;
create policy recruitment_requests_vendor_read on public.recruitment_requests for select to egvox_api
 using (public.has_permission('vendor.recruitment_request.read',organization_id));
drop policy if exists recruitment_requests_vendor_insert on public.recruitment_requests;
create policy recruitment_requests_vendor_insert on public.recruitment_requests for insert to egvox_api
 with check (created_by=auth.uid() and status='draft' and public.has_permission('vendor.recruitment_request.write',organization_id));
drop policy if exists recruitment_requests_vendor_update on public.recruitment_requests;
create policy recruitment_requests_vendor_update on public.recruitment_requests for update to egvox_api
 using (public.has_permission('vendor.recruitment_request.write',organization_id))
 with check (public.has_permission('vendor.recruitment_request.write',organization_id));

drop policy if exists recruitment_candidates_vendor_read on public.recruitment_request_candidates;
create policy recruitment_candidates_vendor_read on public.recruitment_request_candidates for select to egvox_api
 using (exists(select 1 from public.recruitment_requests r where r.id=request_id and public.has_permission('vendor.recruitment_request.read',r.organization_id)));
drop policy if exists recruitment_candidates_vendor_insert on public.recruitment_request_candidates;
create policy recruitment_candidates_vendor_insert on public.recruitment_request_candidates for insert to egvox_api
 with check (exists(select 1 from public.recruitment_requests r where r.id=request_id and r.status='draft'
   and public.has_permission('vendor.recruitment_request.write',r.organization_id)));

revoke all on public.discovery_ranking_policies,public.freelancer_conflict_declarations,public.project_shortlist_entries,
 public.screening_invitations,public.recruitment_requests,public.recruitment_request_candidates from public,anon,authenticated;
grant select on public.discovery_ranking_policies to egvox_api;
grant select,insert,update on public.freelancer_conflict_declarations,public.project_shortlist_entries,
 public.screening_invitations,public.recruitment_requests to egvox_api;
grant select,insert on public.recruitment_request_candidates to egvox_api;

-- 8. Candidate signals: the only cross-tenant read Phase 06 needs. SECURITY DEFINER is required because a Vendor
-- must not read another user's role assignments, memberships, conflict declarations or other Vendors' shortlists;
-- the function returns only booleans, reason codes and an exposure count, and checks project permission first.
create or replace function public.discovery_candidate_signals(p_project_id uuid,p_freelancer_user_ids uuid[])
returns table(freelancer_user_id uuid,persona_roles text[],conflict_reasons text[],
  active_qa_entry boolean,active_non_qa_entry boolean,exposure_count integer)
language plpgsql stable security definer
set search_path=pg_catalog,public,auth as $$
declare v_org uuid; v_creator uuid;
begin
  select p.organization_id,p.created_by into v_org,v_creator from public.project_listings p where p.id=p_project_id;
  if v_org is null then raise exception 'project not found' using errcode='P0002'; end if;
  if not (public.has_permission('vendor.discovery.read',v_org) or public.has_permission('vendor.shortlist.manage',v_org)
          or public.has_permission('vendor.project.invite',v_org)) then
    raise exception 'permission denied' using errcode='42501';
  end if;
  if coalesce(cardinality(p_freelancer_user_ids),0)>500 then
    raise exception 'too many candidates requested' using errcode='22023';
  end if;
  return query
  select u.id,
    coalesce((select array_agg(ura.role_id order by ura.role_id) from public.user_role_assignments ura
      where ura.user_id=u.id and ura.organization_id is null and ura.status='active'
        and ura.role_id in ('freelancer_contributor','freelancer_annotator','freelancer_qa_specialist')),'{}'::text[]),
    array_remove(array[
      case when u.id=v_creator then 'project_creator' end,
      case when exists(select 1 from public.organization_members m where m.organization_id=v_org and m.user_id=u.id and m.status='active')
        then 'vendor_organization_member' end,
      case when exists(select 1 from public.freelancer_conflict_declarations d where d.user_id=u.id and d.status='active'
        and ((d.subject_type='organization' and d.organization_id=v_org) or (d.subject_type='project' and d.project_id=p_project_id)))
        then 'declared_conflict' end
    ],null)::text[],
    exists(select 1 from public.project_shortlist_entries e where e.project_id=p_project_id and e.freelancer_user_id=u.id
      and e.role_id='freelancer_qa_specialist' and e.status not in ('removed','not_qualified','screening_declined')),
    exists(select 1 from public.project_shortlist_entries e where e.project_id=p_project_id and e.freelancer_user_id=u.id
      and e.role_id<>'freelancer_qa_specialist' and e.status not in ('removed','not_qualified','screening_declined')),
    (select count(*)::int from public.project_shortlist_entries e where e.freelancer_user_id=u.id and e.status<>'removed')
  from unnest(coalesce(p_freelancer_user_ids,'{}'::uuid[])) as u(id);
end;
$$;
revoke all on function public.discovery_candidate_signals(uuid,uuid[]) from public,anon,authenticated;
grant execute on function public.discovery_candidate_signals(uuid,uuid[]) to egvox_api;

-- 8b. Screening integrity: a freelancer may only answer/decline a pending invitation; immutable invitation terms.
-- The AFTER trigger is SECURITY DEFINER so a freelancer's response can advance the Vendor-owned shortlist entry
-- without granting freelancers any write access to shortlist rows. Trigger functions are not directly callable.
-- SECURITY DEFINER because plpgsql resolves auth.uid() by name at run time and egvox_api has no USAGE on the
-- Supabase-managed auth schema. The function only validates and cannot be called outside the trigger.
create or replace function public.guard_screening_invitation_update() returns trigger language plpgsql security definer
set search_path=pg_catalog,public,auth as $$
begin
  if new.shortlist_entry_id<>old.shortlist_entry_id or new.project_id<>old.project_id
     or new.freelancer_user_id<>old.freelancer_user_id or new.invited_by<>old.invited_by
     or new.questions<>old.questions or new.invitation_note<>old.invitation_note
     or new.non_binding<>old.non_binding or new.disclaimer<>old.disclaimer
     or new.expires_at<>old.expires_at or new.created_at<>old.created_at then
    raise exception 'screening invitation terms are immutable' using errcode='55000';
  end if;
  if new.status<>old.status and not (old.status='pending' and new.status in ('responded','declined','expired','revoked')) then
    raise exception 'screening invitation transition is not allowed' using errcode='55000';
  end if;
  if new.status in ('responded','declined') and new.status<>old.status then
    if auth.uid() is distinct from old.freelancer_user_id then
      raise exception 'only the invited freelancer can respond' using errcode='42501';
    end if;
    if old.expires_at<=now() then raise exception 'screening invitation has expired' using errcode='55000'; end if;
  elsif new.status='revoked' and new.status<>old.status and auth.uid()=old.freelancer_user_id then
    raise exception 'freelancers cannot revoke screening invitations' using errcode='42501';
  end if;
  if new.answers<>old.answers and not (old.status='pending' and new.status='responded') then
    raise exception 'answers can only be submitted with a response' using errcode='55000';
  end if;
  return new;
end; $$;
revoke all on function public.guard_screening_invitation_update() from public,anon,authenticated;
drop trigger if exists screening_invitations_guard on public.screening_invitations;
create trigger screening_invitations_guard before update on public.screening_invitations
 for each row execute function public.guard_screening_invitation_update();

create or replace function public.sync_shortlist_from_screening() returns trigger language plpgsql security definer
set search_path=pg_catalog,public,auth as $$
begin
  if new.status in ('responded','declined') and old.status='pending' then
    update public.project_shortlist_entries
      set status=case when new.status='responded' then 'screening_responded' else 'screening_declined' end,updated_at=now()
      where id=new.shortlist_entry_id and project_id=new.project_id and freelancer_user_id=new.freelancer_user_id
        and status='screening_invited';
  end if;
  return new;
end; $$;
revoke all on function public.sync_shortlist_from_screening() from public,anon,authenticated;
drop trigger if exists screening_invitations_sync_shortlist on public.screening_invitations;
create trigger screening_invitations_sync_shortlist after update on public.screening_invitations
 for each row execute function public.sync_shortlist_from_screening();

-- 9. Phase 06 audit writer (separate allowlist; validates actor, permission and target ownership) -------------
create or replace function public.write_discovery_audit_event(
  p_action text,p_target_type text,p_target_id uuid,p_metadata jsonb default '{}'::jsonb
) returns void language plpgsql security definer
set search_path=pg_catalog,public,auth as $$
declare v_org uuid;
begin
  if auth.uid() is null or not exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active') then
    raise exception 'active actor required' using errcode='42501';
  end if;
  if p_action='discovery.candidates_viewed' and p_target_type='project' then
    select organization_id into v_org from public.project_listings where id=p_target_id;
    if v_org is null or not public.has_permission('vendor.discovery.read',v_org) then raise exception 'discovery permission required' using errcode='42501'; end if;
  elsif p_action in ('discovery.shortlist_added','discovery.shortlist_decision') and p_target_type='project_shortlist_entry' then
    select organization_id into v_org from public.project_shortlist_entries where id=p_target_id;
    if v_org is null or not public.has_permission('vendor.shortlist.manage',v_org) then raise exception 'shortlist permission required' using errcode='42501'; end if;
  elsif p_action='discovery.screening_invited' and p_target_type='screening_invitation' then
    select p.organization_id into v_org from public.screening_invitations s join public.project_listings p on p.id=s.project_id
      where s.id=p_target_id and s.invited_by=auth.uid();
    if v_org is null or not public.has_permission('vendor.shortlist.manage',v_org) then raise exception 'screening permission required' using errcode='42501'; end if;
  elsif p_action='discovery.screening_responded' and p_target_type='screening_invitation' then
    if not exists(select 1 from public.screening_invitations where id=p_target_id and freelancer_user_id=auth.uid())
      or not public.has_permission('freelancer.screening.respond',null) then raise exception 'screening response target invalid' using errcode='42501'; end if;
  elsif p_action in ('discovery.recruitment_request_created','discovery.recruitment_request_canceled') and p_target_type='recruitment_request' then
    select organization_id into v_org from public.recruitment_requests where id=p_target_id;
    if v_org is null or not public.has_permission('vendor.recruitment_request.write',v_org) then raise exception 'recruitment request permission required' using errcode='42501'; end if;
  elsif p_action in ('freelancer.conflict_declared','freelancer.conflict_withdrawn') and p_target_type='freelancer_conflict_declaration' then
    if not exists(select 1 from public.freelancer_conflict_declarations where id=p_target_id and user_id=auth.uid())
      or not public.has_permission('freelancer.conflict.manage',null) then raise exception 'conflict declaration target invalid' using errcode='42501'; end if;
  else
    raise exception 'unsupported Phase 06 audit action' using errcode='22023';
  end if;
  insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
    values(auth.uid(),p_action,p_target_type,p_target_id,coalesce(p_metadata,'{}'::jsonb));
end;
$$;
revoke all on function public.write_discovery_audit_event(text,text,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.write_discovery_audit_event(text,text,uuid,jsonb) to egvox_api;
commit;
