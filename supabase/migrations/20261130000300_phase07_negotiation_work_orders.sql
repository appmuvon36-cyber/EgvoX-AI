-- EgvoX Phase 07: Recruitment Request lifecycle, private offers with immutable versions, structured counteroffers and
-- clarifications (no chat), recruiter eligibility and funds checks, fund reservations, agreements, Work Orders, fee
-- disclosure snapshots, milestones and Change Requests. FAIL-CLOSED: no reservation can reach reserved/authorized
-- without a payment-provider reference, so binding offers cannot be sent until a Phase 08 provider adapter confirms
-- settled funds. Money is integer minor units with explicit ISO-4217 currency. Ordered and idempotent.
begin;

-- 1. Permissions ---------------------------------------------------------------------------------------------------
insert into public.permissions(id,description) values
 ('vendor.offer.manage','Prepare and revise private recruitment offers for own organization'),
 ('vendor.offer.send','Authorized recruiter: send binding offers and accept counteroffers'),
 ('vendor.work_order.read','Read own organization agreements and Work Orders'),
 ('vendor.work_order.manage','Confirm agreements and manage Change Requests for own organization'),
 ('freelancer.offer.respond','Read and respond to own private recruitment offers'),
 ('freelancer.work_order.read','Read own agreements and Work Orders'),
 ('commission.policy.read','Read commission and fee disclosure policies'),
 ('commission.policy.manage','Publish commission and fee disclosure policy versions')
on conflict(id) do update set description=excluded.description;

insert into public.role_permissions(role_id,permission_id)
select r.id,p.id from public.roles r cross join public.permissions p
where (r.id in ('vendor_owner','vendor_admin') and p.id in ('vendor.offer.manage','vendor.offer.send','vendor.work_order.read','vendor.work_order.manage'))
   or (r.id='vendor_project_manager' and p.id in ('vendor.offer.manage','vendor.work_order.read'))
   or (r.id in ('freelancer_contributor','freelancer_annotator','freelancer_qa_specialist') and p.id in ('freelancer.offer.respond','freelancer.work_order.read'))
   or (r.id in ('super_admin','finance_operator') and p.id in ('commission.policy.read','commission.policy.manage'))
   or (r.id in ('platform_project_manager','compliance_officer') and p.id='commission.policy.read')
on conflict do nothing;

-- 2. Recruitment Request lifecycle (extends the Phase 06 draft entity) ------------------------------------------------
alter table public.recruitment_requests drop constraint if exists recruitment_requests_status_check;
alter table public.recruitment_requests add constraint recruitment_requests_status_check
 check(status in ('draft','open','offer_preparation','partially_filled','filled','closed','canceled'));
alter table public.recruitment_requests
 add column if not exists acceptance_criteria jsonb not null default '[]'::jsonb check(jsonb_typeof(acceptance_criteria)='array'),
 add column if not exists milestones jsonb not null default '[]'::jsonb check(jsonb_typeof(milestones)='array'),
 add column if not exists revision_limit integer not null default 2 check(revision_limit between 0 and 20),
 add column if not exists rights_terms jsonb not null default '{}'::jsonb check(jsonb_typeof(rights_terms)='object'),
 add column if not exists consent_responsibilities text not null default '' check(length(consent_responsibilities)<=3000),
 add column if not exists data_security_terms text not null default '' check(length(data_security_terms)<=3000),
 add column if not exists cancellation_terms text not null default '' check(length(cancellation_terms)<=3000),
 add column if not exists offer_expiry_days integer not null default 7 check(offer_expiry_days between 1 and 30),
 add column if not exists funding_policy text not null default 'reservation_required' check(funding_policy='reservation_required'),
 add column if not exists opened_at timestamptz,
 add column if not exists opened_by uuid references public.profiles(id);

-- 3. Commission / fee disclosure policy (admin-configured; nothing seeded: commission is an open business decision) ----
create table if not exists public.commission_policies (
 version integer primary key check(version between 1 and 100000),
 currency char(3) not null check(currency ~ '^[A-Z]{3}$'),
 platform_fee_bps integer not null check(platform_fee_bps between 0 and 5000),
 platform_fee_payer text not null check(platform_fee_payer in ('recruiter','freelancer')),
 processing_fee_bps integer not null check(processing_fee_bps between 0 and 2000),
 withholding_bps integer not null check(withholding_bps between 0 and 5000),
 description text not null check(length(trim(description)) between 10 and 2000),
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 unique(version,currency)
);
create or replace function public.reject_phase07_immutable_mutation() returns trigger language plpgsql
set search_path=pg_catalog,public as $$
begin raise exception '% rows are immutable; create a new version',tg_table_name using errcode='55000'; end; $$;
drop trigger if exists commission_policies_immutable on public.commission_policies;
create trigger commission_policies_immutable before update or delete on public.commission_policies
 for each row execute function public.reject_phase07_immutable_mutation();

-- 4. Generic idempotency ledger for Phase 07 commands ------------------------------------------------------------------
create table if not exists public.command_idempotency (
 id bigint generated always as identity primary key,
 actor_user_id uuid not null references public.profiles(id),
 command text not null check(command ~ '^[a-z0-9_.]{3,80}$'),
 resource_id uuid not null,
 key_hash text not null check(key_hash ~ '^[a-f0-9]{64}$'),
 request_hash text not null check(request_hash ~ '^[a-f0-9]{64}$'),
 response jsonb not null check(jsonb_typeof(response)='object'),
 created_at timestamptz not null default now(),
 unique(actor_user_id,command,key_hash)
);

-- 5. Offers and immutable versions --------------------------------------------------------------------------------------
create table if not exists public.offers (
 id uuid primary key default gen_random_uuid(),
 request_id uuid not null references public.recruitment_requests(id) on delete restrict,
 organization_id uuid not null references public.organizations(id) on delete restrict,
 project_id uuid not null references public.project_listings(id) on delete restrict,
 freelancer_user_id uuid not null references public.profiles(id) on delete restrict,
 listing_id uuid not null references public.service_listings(id) on delete restrict,
 offer_type text not null default 'binding' check(offer_type='binding'),
 status text not null default 'draft' check(status in ('draft','sent','viewed','countered','accepted','rejected','expired','withdrawn')),
 current_version integer not null default 1 check(current_version between 1 and 100),
 currency char(3) not null check(currency ~ '^[A-Z]{3}$'),
 commission_policy_version integer not null,
 created_by uuid not null references public.profiles(id),
 sent_at timestamptz, viewed_at timestamptz, decided_at timestamptz,
 expires_at timestamptz,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 foreign key(commission_policy_version,currency) references public.commission_policies(version,currency),
 foreign key(request_id,freelancer_user_id) references public.recruitment_request_candidates(request_id,freelancer_user_id) on delete restrict,
 check(status='draft' or sent_at is not null)
);
create unique index if not exists offers_one_open_per_candidate_uidx on public.offers(request_id,freelancer_user_id)
 where status in ('draft','sent','viewed','countered','accepted');
create index if not exists offers_org_idx on public.offers(organization_id,status,updated_at desc);
create index if not exists offers_freelancer_idx on public.offers(freelancer_user_id,status,updated_at desc);

create table if not exists public.offer_versions (
 id uuid primary key default gen_random_uuid(),
 offer_id uuid not null references public.offers(id) on delete restrict,
 version_number integer not null check(version_number between 1 and 100),
 author_user_id uuid not null references public.profiles(id),
 author_role text not null check(author_role in ('recruiter','freelancer')),
 action text not null check(action in ('created','revised','countered')),
 terms jsonb not null check(jsonb_typeof(terms)='object'),
 changed_fields text[] not null default '{}',
 reason text not null default '' check(length(reason)<=2000),
 currency char(3) not null check(currency ~ '^[A-Z]{3}$'),
 commission_policy_version integer not null,
 freelancer_gross_minor bigint not null check(freelancer_gross_minor > 0),
 platform_fee_minor bigint not null check(platform_fee_minor >= 0),
 platform_fee_payer text not null check(platform_fee_payer in ('recruiter','freelancer')),
 processing_fee_minor bigint not null check(processing_fee_minor >= 0),
 withholding_minor bigint not null check(withholding_minor >= 0),
 recruiter_total_minor bigint not null check(recruiter_total_minor > 0),
 freelancer_net_minor bigint not null check(freelancer_net_minor >= 0),
 created_at timestamptz not null default now(),
 unique(offer_id,version_number),
 foreign key(commission_policy_version,currency) references public.commission_policies(version,currency),
 -- Fee waterfall must balance exactly (fee disclosure snapshot integrity).
 check(recruiter_total_minor = freelancer_gross_minor + processing_fee_minor + case when platform_fee_payer='recruiter' then platform_fee_minor else 0 end),
 check(freelancer_net_minor = freelancer_gross_minor - withholding_minor - case when platform_fee_payer='freelancer' then platform_fee_minor else 0 end)
);
drop trigger if exists offer_versions_immutable on public.offer_versions;
create trigger offer_versions_immutable before update or delete on public.offer_versions
 for each row execute function public.reject_phase07_immutable_mutation();

create table if not exists public.offer_events (
 id bigint generated always as identity primary key,
 offer_id uuid not null references public.offers(id) on delete restrict,
 version_number integer not null,
 actor_user_id uuid not null references public.profiles(id),
 event text not null check(event in ('created','revised','eligibility_failed','funds_check_failed','reservation_failed','sent','viewed',
   'countered','accepted','rejected','withdrawn','expired','clarification_requested','clarification_answered')),
 reason text not null default '' check(length(reason)<=2000),
 created_at timestamptz not null default now()
);
drop trigger if exists offer_events_immutable on public.offer_events;
create trigger offer_events_immutable before update or delete on public.offer_events
 for each row execute function public.reject_phase07_immutable_mutation();

-- 6. Eligibility checks and fund reservations ------------------------------------------------------------------------
create table if not exists public.recruitment_eligibility_checks (
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null references public.organizations(id) on delete restrict,
 offer_id uuid references public.offers(id) on delete restrict,
 request_id uuid references public.recruitment_requests(id) on delete restrict,
 checked_by uuid not null references public.profiles(id),
 kyb_passed boolean not null,
 authorized_recruiter boolean not null,
 candidate_eligible boolean not null,
 funds_status text not null check(funds_status in ('not_checked','provider_not_configured','insufficient','sufficient')),
 required_minor bigint check(required_minor is null or required_minor >= 0),
 currency char(3) check(currency is null or currency ~ '^[A-Z]{3}$'),
 result text not null check(result in ('passed','failed')),
 reasons text[] not null default '{}',
 created_at timestamptz not null default now(),
 check((result='passed')=(cardinality(reasons)=0))
);
drop trigger if exists recruitment_eligibility_checks_immutable on public.recruitment_eligibility_checks;
create trigger recruitment_eligibility_checks_immutable before update or delete on public.recruitment_eligibility_checks
 for each row execute function public.reject_phase07_immutable_mutation();

create table if not exists public.fund_reservations (
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null references public.organizations(id) on delete restrict,
 offer_id uuid not null references public.offers(id) on delete restrict,
 offer_version integer not null,
 currency char(3) not null check(currency ~ '^[A-Z]{3}$'),
 amount_minor bigint not null check(amount_minor > 0),
 status text not null check(status in ('requested','reserved','authorized','committed','released','expired','failed')),
 provider text not null default 'none' check(provider ~ '^[a-z0-9_]{2,40}$'),
 provider_reference text check(provider_reference is null or length(provider_reference) between 3 and 200),
 idempotency_key_hash text not null unique check(idempotency_key_hash ~ '^[a-f0-9]{64}$'),
 failure_reason text check(failure_reason is null or length(failure_reason)<=500),
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 -- FAIL-CLOSED: only a real provider confirmation (Phase 08 adapter) can move funds into reserved/authorized/committed.
 check(status not in ('reserved','authorized','committed') or (provider<>'none' and provider_reference is not null)),
 check((status='failed')=(failure_reason is not null))
);
create index if not exists fund_reservations_offer_idx on public.fund_reservations(offer_id,created_at desc);

-- 7. Structured clarifications (typed, scoped, bounded; not a chat) ---------------------------------------------------
create table if not exists public.structured_clarifications (
 id uuid primary key default gen_random_uuid(),
 offer_id uuid not null references public.offers(id) on delete restrict,
 offer_version integer not null,
 asked_by uuid not null references public.profiles(id),
 asked_role text not null check(asked_role in ('recruiter','freelancer')),
 topic text not null check(topic in ('scope','specification','deadline','acceptance_criteria','rights','milestones','data_security','other')),
 question text not null check(length(trim(question)) between 5 and 1000),
 answer text check(answer is null or length(trim(answer)) between 1 and 2000),
 answered_by uuid references public.profiles(id),
 status text not null default 'open' check(status in ('open','answered','closed')),
 created_at timestamptz not null default now(),
 answered_at timestamptz,
 check((status='answered')=(answer is not null))
);
create index if not exists structured_clarifications_offer_idx on public.structured_clarifications(offer_id,created_at);

-- 8. Agreements, Work Orders, milestones and Change Requests ------------------------------------------------------------
create table if not exists public.agreements (
 id uuid primary key default gen_random_uuid(),
 offer_id uuid not null unique references public.offers(id) on delete restrict,
 offer_version integer not null,
 organization_id uuid not null references public.organizations(id) on delete restrict,
 freelancer_user_id uuid not null references public.profiles(id) on delete restrict,
 terms_sha256 text not null check(terms_sha256 ~ '^[a-f0-9]{64}$'),
 signature_method text not null default 'click_through_confirmation' check(signature_method in ('click_through_confirmation')),
 status text not null default 'signature_pending' check(status in ('signature_pending','agreement_signed','canceled')),
 recruiter_confirmed_by uuid references public.profiles(id), recruiter_confirmed_at timestamptz,
 freelancer_confirmed_at timestamptz,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 check(status<>'agreement_signed' or (recruiter_confirmed_at is not null and freelancer_confirmed_at is not null))
);

create table if not exists public.work_orders (
 id uuid primary key default gen_random_uuid(),
 code text not null unique check(code ~ '^WO-[0-9]{8}-[A-F0-9]{8}$'),
 agreement_id uuid not null unique references public.agreements(id) on delete restrict,
 offer_id uuid not null unique references public.offers(id) on delete restrict,
 organization_id uuid not null references public.organizations(id) on delete restrict,
 project_id uuid not null references public.project_listings(id) on delete restrict,
 freelancer_user_id uuid not null references public.profiles(id) on delete restrict,
 status text not null check(status in ('funding_pending','funding_confirmed','active','canceled')),
 current_terms_version integer not null default 1,
 currency char(3) not null check(currency ~ '^[A-Z]{3}$'),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now()
);
create index if not exists work_orders_org_idx on public.work_orders(organization_id,status,created_at desc);
create index if not exists work_orders_freelancer_idx on public.work_orders(freelancer_user_id,status,created_at desc);

create table if not exists public.work_order_term_versions (
 work_order_id uuid not null references public.work_orders(id) on delete restrict,
 version_number integer not null check(version_number between 1 and 100),
 terms jsonb not null check(jsonb_typeof(terms)='object'),
 fee_snapshot jsonb not null check(jsonb_typeof(fee_snapshot)='object'),
 source text not null check(source in ('accepted_offer','change_request')),
 change_request_id uuid,
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 primary key(work_order_id,version_number)
);
drop trigger if exists work_order_term_versions_immutable on public.work_order_term_versions;
create trigger work_order_term_versions_immutable before update or delete on public.work_order_term_versions
 for each row execute function public.reject_phase07_immutable_mutation();

create table if not exists public.work_order_milestones (
 id uuid primary key default gen_random_uuid(),
 work_order_id uuid not null references public.work_orders(id) on delete restrict,
 terms_version integer not null,
 sequence integer not null check(sequence between 1 and 100),
 title text not null check(length(trim(title)) between 2 and 200),
 due_at timestamptz,
 amount_minor bigint not null check(amount_minor >= 0),
 currency char(3) not null check(currency ~ '^[A-Z]{3}$'),
 status text not null default 'pending' check(status in ('pending','superseded')),
 created_at timestamptz not null default now(),
 unique(work_order_id,terms_version,sequence),
 foreign key(work_order_id,terms_version) references public.work_order_term_versions(work_order_id,version_number)
);

create table if not exists public.change_requests (
 id uuid primary key default gen_random_uuid(),
 work_order_id uuid not null references public.work_orders(id) on delete restrict,
 base_terms_version integer not null,
 requested_by uuid not null references public.profiles(id),
 requested_role text not null check(requested_role in ('recruiter','freelancer')),
 change_type text not null check(change_type in ('scope','deadline','milestones','volume','acceptance_criteria','other')),
 proposed_terms jsonb not null check(jsonb_typeof(proposed_terms)='object'),
 reason text not null check(length(trim(reason)) between 5 and 2000),
 increases_commitment boolean not null default false,
 status text not null default 'proposed' check(status in ('proposed','accepted','rejected','withdrawn')),
 decided_by uuid references public.profiles(id),
 decision_reason text check(decision_reason is null or length(decision_reason)<=2000),
 created_at timestamptz not null default now(),
 decided_at timestamptz
);
create unique index if not exists change_requests_one_open_uidx on public.change_requests(work_order_id) where status='proposed';

-- Freelancer-visible application states used by Phase 07.
alter table public.project_applications drop constraint if exists project_applications_status_check;
alter table public.project_applications add constraint project_applications_status_check
 check(status in ('submitted','viewed','shortlisted','screening_invited','qualified','not_qualified','offer_pending','accepted','rejected','withdrawn','expired'));

-- 9. RLS -----------------------------------------------------------------------------------------------------------------
alter table public.commission_policies enable row level security;
alter table public.command_idempotency enable row level security;
alter table public.offers enable row level security;
alter table public.offer_versions enable row level security;
alter table public.offer_events enable row level security;
alter table public.recruitment_eligibility_checks enable row level security;
alter table public.fund_reservations enable row level security;
alter table public.structured_clarifications enable row level security;
alter table public.agreements enable row level security;
alter table public.work_orders enable row level security;
alter table public.work_order_term_versions enable row level security;
alter table public.work_order_milestones enable row level security;
alter table public.change_requests enable row level security;

create or replace function public.offer_party_role(p_offer_id uuid) returns text language sql stable security definer
set search_path=pg_catalog,public,auth as $$
  select case
    when o.freelancer_user_id=auth.uid() and o.status<>'draft' then 'freelancer'
    when public.has_permission('vendor.offer.manage',o.organization_id) or public.has_permission('vendor.work_order.read',o.organization_id) then 'recruiter'
    else null end
  from public.offers o where o.id=p_offer_id;
$$;
revoke all on function public.offer_party_role(uuid) from public,anon,authenticated;
grant execute on function public.offer_party_role(uuid) to egvox_api;

drop policy if exists commission_policies_read on public.commission_policies;
create policy commission_policies_read on public.commission_policies for select to egvox_api using (true);
drop policy if exists commission_policies_insert on public.commission_policies;
create policy commission_policies_insert on public.commission_policies for insert to egvox_api
 with check (created_by=auth.uid() and public.has_permission('commission.policy.manage',null));

drop policy if exists command_idempotency_own on public.command_idempotency;
create policy command_idempotency_own on public.command_idempotency for all to egvox_api
 using (actor_user_id=auth.uid()) with check (actor_user_id=auth.uid());

drop policy if exists offers_party_read on public.offers;
create policy offers_party_read on public.offers for select to egvox_api
 using ((freelancer_user_id=auth.uid() and status<>'draft') or public.has_permission('vendor.offer.manage',organization_id) or public.has_permission('vendor.work_order.read',organization_id));
drop policy if exists offers_recruiter_insert on public.offers;
create policy offers_recruiter_insert on public.offers for insert to egvox_api
 with check (created_by=auth.uid() and status='draft' and public.has_permission('vendor.offer.manage',organization_id));
drop policy if exists offers_party_update on public.offers;
create policy offers_party_update on public.offers for update to egvox_api
 using ((freelancer_user_id=auth.uid() and status<>'draft' and public.has_permission('freelancer.offer.respond',null)) or public.has_permission('vendor.offer.manage',organization_id))
 with check ((freelancer_user_id=auth.uid() and public.has_permission('freelancer.offer.respond',null)) or public.has_permission('vendor.offer.manage',organization_id));

drop policy if exists offer_versions_party_read on public.offer_versions;
create policy offer_versions_party_read on public.offer_versions for select to egvox_api using (public.offer_party_role(offer_id) is not null);
drop policy if exists offer_versions_party_insert on public.offer_versions;
create policy offer_versions_party_insert on public.offer_versions for insert to egvox_api
 with check (author_user_id=auth.uid() and public.offer_party_role(offer_id)=author_role);
drop policy if exists offer_events_party_read on public.offer_events;
create policy offer_events_party_read on public.offer_events for select to egvox_api using (public.offer_party_role(offer_id) is not null);
drop policy if exists offer_events_party_insert on public.offer_events;
create policy offer_events_party_insert on public.offer_events for insert to egvox_api
 with check (actor_user_id=auth.uid() and public.offer_party_role(offer_id) is not null);

drop policy if exists eligibility_checks_org on public.recruitment_eligibility_checks;
create policy eligibility_checks_org on public.recruitment_eligibility_checks for select to egvox_api
 using (public.has_permission('vendor.offer.manage',organization_id));
drop policy if exists eligibility_checks_insert on public.recruitment_eligibility_checks;
create policy eligibility_checks_insert on public.recruitment_eligibility_checks for insert to egvox_api
 with check (checked_by=auth.uid() and public.has_permission('vendor.offer.manage',organization_id));

drop policy if exists fund_reservations_org_read on public.fund_reservations;
create policy fund_reservations_org_read on public.fund_reservations for select to egvox_api
 using (public.has_permission('vendor.offer.manage',organization_id));
drop policy if exists fund_reservations_org_insert on public.fund_reservations;
create policy fund_reservations_org_insert on public.fund_reservations for insert to egvox_api
 with check (created_by=auth.uid() and public.has_permission('vendor.offer.send',organization_id));
drop policy if exists fund_reservations_org_update on public.fund_reservations;
create policy fund_reservations_org_update on public.fund_reservations for update to egvox_api
 using (public.has_permission('vendor.offer.send',organization_id)) with check (public.has_permission('vendor.offer.send',organization_id));

drop policy if exists clarifications_party_read on public.structured_clarifications;
create policy clarifications_party_read on public.structured_clarifications for select to egvox_api using (public.offer_party_role(offer_id) is not null);
drop policy if exists clarifications_party_insert on public.structured_clarifications;
create policy clarifications_party_insert on public.structured_clarifications for insert to egvox_api
 with check (asked_by=auth.uid() and public.offer_party_role(offer_id)=asked_role);
drop policy if exists clarifications_party_update on public.structured_clarifications;
create policy clarifications_party_update on public.structured_clarifications for update to egvox_api
 using (public.offer_party_role(offer_id) is not null) with check (public.offer_party_role(offer_id) is not null);

drop policy if exists agreements_party_read on public.agreements;
create policy agreements_party_read on public.agreements for select to egvox_api
 using (freelancer_user_id=auth.uid() or public.has_permission('vendor.work_order.read',organization_id));
drop policy if exists agreements_party_insert on public.agreements;
create policy agreements_party_insert on public.agreements for insert to egvox_api
 with check (public.offer_party_role(offer_id) is not null);
drop policy if exists agreements_party_update on public.agreements;
create policy agreements_party_update on public.agreements for update to egvox_api
 using (freelancer_user_id=auth.uid() or public.has_permission('vendor.work_order.manage',organization_id))
 with check (freelancer_user_id=auth.uid() or public.has_permission('vendor.work_order.manage',organization_id));

drop policy if exists work_orders_party_read on public.work_orders;
create policy work_orders_party_read on public.work_orders for select to egvox_api
 using (freelancer_user_id=auth.uid() or public.has_permission('vendor.work_order.read',organization_id));
drop policy if exists work_orders_party_insert on public.work_orders;
create policy work_orders_party_insert on public.work_orders for insert to egvox_api
 with check (freelancer_user_id=auth.uid() or public.has_permission('vendor.work_order.manage',organization_id));
drop policy if exists work_orders_party_update on public.work_orders;
create policy work_orders_party_update on public.work_orders for update to egvox_api
 using (freelancer_user_id=auth.uid() or public.has_permission('vendor.work_order.manage',organization_id))
 with check (freelancer_user_id=auth.uid() or public.has_permission('vendor.work_order.manage',organization_id));

drop policy if exists wo_terms_party on public.work_order_term_versions;
create policy wo_terms_party on public.work_order_term_versions for select to egvox_api
 using (exists(select 1 from public.work_orders w where w.id=work_order_id and (w.freelancer_user_id=auth.uid() or public.has_permission('vendor.work_order.read',w.organization_id))));
drop policy if exists wo_terms_insert on public.work_order_term_versions;
create policy wo_terms_insert on public.work_order_term_versions for insert to egvox_api
 with check (created_by=auth.uid() and exists(select 1 from public.work_orders w where w.id=work_order_id and (w.freelancer_user_id=auth.uid() or public.has_permission('vendor.work_order.manage',w.organization_id))));
drop policy if exists wo_milestones_party on public.work_order_milestones;
create policy wo_milestones_party on public.work_order_milestones for select to egvox_api
 using (exists(select 1 from public.work_orders w where w.id=work_order_id and (w.freelancer_user_id=auth.uid() or public.has_permission('vendor.work_order.read',w.organization_id))));
drop policy if exists wo_milestones_write on public.work_order_milestones;
create policy wo_milestones_write on public.work_order_milestones for all to egvox_api
 using (exists(select 1 from public.work_orders w where w.id=work_order_id and (w.freelancer_user_id=auth.uid() or public.has_permission('vendor.work_order.manage',w.organization_id))))
 with check (exists(select 1 from public.work_orders w where w.id=work_order_id and (w.freelancer_user_id=auth.uid() or public.has_permission('vendor.work_order.manage',w.organization_id))));
drop policy if exists change_requests_party on public.change_requests;
create policy change_requests_party on public.change_requests for all to egvox_api
 using (exists(select 1 from public.work_orders w where w.id=work_order_id and (w.freelancer_user_id=auth.uid() or public.has_permission('vendor.work_order.manage',w.organization_id))))
 with check (exists(select 1 from public.work_orders w where w.id=work_order_id and (w.freelancer_user_id=auth.uid() or public.has_permission('vendor.work_order.manage',w.organization_id))));

revoke all on public.commission_policies,public.command_idempotency,public.offers,public.offer_versions,public.offer_events,
 public.recruitment_eligibility_checks,public.fund_reservations,public.structured_clarifications,public.agreements,public.work_orders,
 public.work_order_term_versions,public.work_order_milestones,public.change_requests from public,anon,authenticated;
grant select,insert on public.commission_policies,public.command_idempotency,public.offer_versions,public.offer_events,
 public.recruitment_eligibility_checks,public.work_order_term_versions to egvox_api;
grant select,insert,update on public.offers,public.fund_reservations,public.structured_clarifications,public.agreements,public.work_orders,
 public.work_order_milestones,public.change_requests to egvox_api;
grant usage,select on sequence public.command_idempotency_id_seq,public.offer_events_id_seq to egvox_api;

-- 10. Audit writer for Phase 07 (allowlisted; validates actor party and target) -----------------------------------------
create or replace function public.write_phase07_audit_event(p_action text,p_target_type text,p_target_id uuid,p_metadata jsonb default '{}'::jsonb)
returns void language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare v_ok boolean:=false;
begin
  if auth.uid() is null or not exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active') then
    raise exception 'active actor required' using errcode='42501';
  end if;
  if p_target_type='recruitment_request' and p_action in ('recruitment.request_opened','recruitment.request_closed') then
    select public.has_permission('vendor.offer.manage',organization_id) into v_ok from public.recruitment_requests where id=p_target_id;
  elsif p_target_type='offer' and p_action like 'recruitment.offer_%' then
    v_ok:=public.offer_party_role(p_target_id) is not null;
  elsif p_target_type='agreement' and p_action in ('contract.agreement_confirmed','contract.agreement_signed') then
    select (freelancer_user_id=auth.uid() or public.has_permission('vendor.work_order.manage',organization_id)) into v_ok from public.agreements where id=p_target_id;
  elsif p_target_type in ('work_order','change_request') and p_action in ('contract.work_order_created','contract.change_request_proposed','contract.change_request_decided') then
    if p_target_type='work_order' then
      select (freelancer_user_id=auth.uid() or public.has_permission('vendor.work_order.read',organization_id)) into v_ok from public.work_orders where id=p_target_id;
    else
      select (w.freelancer_user_id=auth.uid() or public.has_permission('vendor.work_order.manage',w.organization_id)) into v_ok
        from public.change_requests c join public.work_orders w on w.id=c.work_order_id where c.id=p_target_id;
    end if;
  elsif p_target_type='project_application' and p_action='recruitment.application_withdrawn' then
    v_ok:=exists(select 1 from public.project_applications where id=p_target_id and freelancer_user_id=auth.uid());
  elsif p_target_type='commission_policy' and p_action='finance.commission_policy_published' then
    v_ok:=public.has_permission('commission.policy.manage',null);
  else
    raise exception 'unsupported Phase 07 audit action' using errcode='22023';
  end if;
  if not coalesce(v_ok,false) then raise exception 'audit target permission denied' using errcode='42501'; end if;
  insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
    values(auth.uid(),p_action,p_target_type,p_target_id,coalesce(p_metadata,'{}'::jsonb));
end; $$;
revoke all on function public.write_phase07_audit_event(text,text,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.write_phase07_audit_event(text,text,uuid,jsonb) to egvox_api;
commit;
