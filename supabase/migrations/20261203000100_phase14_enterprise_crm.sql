-- EgvoX Phase 14: Enterprise Partnership & CRM (Master PRD §11.1–11.2, Phase 14).
-- Enterprise request intake (workspace or converted public inquiry), lead pipeline with an enforced lifecycle, internal
-- structured discovery notes (no chat), immutable requirement versions confirmed by the enterprise, versioned proposals /
-- quotations in integer minor units, and contracts with SLA, commercial and procurement/PO terms signed by the platform
-- and the enterprise owner of a verified enterprise organization. Official Projects, workforce allocation, invoicing and
-- funding are Phases 15-16. Enterprises never recruit marketplace freelancers directly. Ordered and idempotent.
begin;

-- 1. Permissions ---------------------------------------------------------------------------------------------------
insert into public.permissions(id,description) values
 ('enterprise.request.submit','Submit and withdraw enterprise data requests for own organization'),
 ('enterprise.request.read','Read own organization enterprise requests, requirements, sent proposals and contracts'),
 ('enterprise.proposal.decide','Accept or decline proposals and confirm requirements for own organization'),
 ('enterprise.contract.sign','Sign enterprise contracts on behalf of own verified organization'),
 ('crm.manage','Manage the enterprise lead pipeline, discovery notes, requirements, proposals and contract drafts'),
 ('crm.contract.approve','Approve and sign enterprise contracts on behalf of EgvoX')
on conflict(id) do update set description=excluded.description;
insert into public.role_permissions(role_id,permission_id)
select r.id,p.id from public.roles r cross join public.permissions p
where (r.id in ('enterprise_owner','enterprise_member') and p.id in ('enterprise.request.submit','enterprise.request.read'))
   or (r.id='enterprise_owner' and p.id in ('enterprise.proposal.decide','enterprise.contract.sign'))
   or (r.id in ('platform_sales_partnership','platform_project_manager','super_admin') and p.id='crm.manage')
   or (r.id in ('platform_sales_partnership','super_admin') and p.id='crm.contract.approve')
   -- Sales triage the Phase 03 public inquiries they convert into leads.
   or (r.id='platform_sales_partnership' and p.id in ('enterprise.inquiry.read','enterprise.inquiry.update'))
on conflict do nothing;

create or replace function public.crm_reject_mutation() returns trigger language plpgsql set search_path=pg_catalog,public as $$
begin raise exception '% rows are immutable/append-only',tg_table_name using errcode='55000'; end $$;
revoke all on function public.crm_reject_mutation() from public,anon,authenticated;

alter table public.enterprise_inquiries add column if not exists converted_request_id uuid;

-- 2. Enterprise requests (PRD §11.1) and the lead lifecycle (PRD §11.2, up to contract_signed) -----------------------
create table if not exists public.enterprise_requests (
 id uuid primary key default gen_random_uuid(),
 code text not null unique check(code ~ '^ER-[0-9]{8}-[0-9a-f]{8}$'),
 organization_id uuid references public.organizations(id) on delete restrict,
 inquiry_id uuid unique references public.enterprise_inquiries(id) on delete restrict,
 source text not null check(source in ('enterprise_workspace','public_inquiry')),
 company_legal_name text not null check(length(trim(company_legal_name)) between 2 and 200),
 country_code text not null check(country_code ~ '^[A-Z]{2}$'),
 website text check(website is null or length(website)<=500),
 business_email text not null check(length(business_email) between 3 and 254),
 contact_person text not null check(length(trim(contact_person)) between 2 and 160),
 contact_role text not null default '' check(length(contact_role)<=120),
 use_case text not null check(length(trim(use_case)) between 20 and 5000),
 activity_categories text[] not null default '{}' check(cardinality(activity_categories)<=20),
 estimated_quantity numeric(14,2) check(estimated_quantity is null or estimated_quantity>0),
 quantity_unit text not null default 'video_hours' check(quantity_unit in ('video_hours','clips','sessions','tasks','frames')),
 target_locations jsonb not null default '[]'::jsonb check(jsonb_typeof(target_locations)='array'),
 capture_requirements jsonb not null default '{}'::jsonb check(jsonb_typeof(capture_requirements)='object'),
 annotation_requirements jsonb not null default '{}'::jsonb check(jsonb_typeof(annotation_requirements)='object'),
 metadata_requirements jsonb not null default '{}'::jsonb check(jsonb_typeof(metadata_requirements)='object'),
 delivery_format text not null default '' check(length(delivery_format)<=300),
 security_requirements text not null default '' check(length(security_requirements)<=3000),
 deadline date,
 budget_currency char(3) check(budget_currency is null or budget_currency in ('USD','IDR')),
 budget_min_minor bigint check(budget_min_minor is null or budget_min_minor>=0),
 budget_max_minor bigint check(budget_max_minor is null or budget_max_minor>=0),
 procurement_requirements text not null default '' check(length(procurement_requirements)<=3000),
 legal_compliance_needs text not null default '' check(length(legal_compliance_needs)<=3000),
 documents jsonb not null default '[]'::jsonb check(jsonb_typeof(documents)='array' and jsonb_array_length(documents)<=20),
 status text not null default 'lead_submitted' check(status in ('lead_submitted','qualification','discovery','requirements_defined','proposal_draft',
   'proposal_sent','negotiation','contract_pending','contract_signed','disqualified','withdrawn')),
 status_reason text check(status_reason is null or length(status_reason)<=1000),
 owner_user_id uuid references public.profiles(id),
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 check(source='public_inquiry' or organization_id is not null),
 check((source='public_inquiry')=(inquiry_id is not null)),
 check(budget_min_minor is null or budget_max_minor is null or budget_min_minor<=budget_max_minor),
 check((budget_min_minor is null and budget_max_minor is null) or budget_currency is not null)
);
create index if not exists enterprise_requests_org_idx on public.enterprise_requests(organization_id,created_at desc);
create index if not exists enterprise_requests_status_idx on public.enterprise_requests(status,updated_at desc);

create or replace function public.enterprise_request_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if tg_op='DELETE' then raise exception 'enterprise requests are kept for audit' using errcode='55000'; end if;
 if tg_op='INSERT' then
   if new.status<>'lead_submitted' then raise exception 'requests start as lead_submitted' using errcode='23514'; end if;
   if new.organization_id is not null and not exists(select 1 from public.organizations o where o.id=new.organization_id and o.kind='enterprise') then
     raise exception 'enterprise requests belong to enterprise organizations' using errcode='23514';
   end if;
   return new;
 end if;
 if new.code<>old.code or new.source<>old.source or new.inquiry_id is distinct from old.inquiry_id or new.created_by<>old.created_by or new.created_at<>old.created_at then
   raise exception 'request identity is immutable' using errcode='55000';
 end if;
 if old.organization_id is not null and new.organization_id is distinct from old.organization_id then
   raise exception 'the enterprise organization of a request cannot change' using errcode='55000';
 end if;
 if new.organization_id is not null and old.organization_id is null
    and not exists(select 1 from public.organizations o where o.id=new.organization_id and o.kind='enterprise') then
   raise exception 'enterprise requests belong to enterprise organizations' using errcode='23514';
 end if;
 if old.status in ('contract_signed','disqualified','withdrawn') and row(new.*) is distinct from row(old.*) then
   raise exception 'closed requests are immutable' using errcode='55000';
 end if;
 if new.status<>old.status and not (
   (old.status='lead_submitted' and new.status in ('qualification','disqualified','withdrawn')) or
   (old.status='qualification' and new.status in ('discovery','disqualified','withdrawn')) or
   (old.status='discovery' and new.status in ('requirements_defined','disqualified','withdrawn')) or
   (old.status='requirements_defined' and new.status in ('proposal_draft','discovery','withdrawn')) or
   (old.status='proposal_draft' and new.status in ('proposal_sent','requirements_defined','withdrawn')) or
   (old.status='proposal_sent' and new.status in ('negotiation','contract_pending','withdrawn','disqualified')) or
   (old.status='negotiation' and new.status in ('proposal_draft','requirements_defined','withdrawn','disqualified')) or
   (old.status='contract_pending' and new.status in ('contract_signed','negotiation','withdrawn'))) then
   raise exception 'invalid enterprise request transition % -> %',old.status,new.status using errcode='23514';
 end if;
 if new.status in ('requirements_defined') and old.status<>new.status
    and not exists(select 1 from public.enterprise_requirement_versions v where v.request_id=new.id and v.confirmed_at is not null) then
   raise exception 'requirements are defined when the enterprise confirms a requirement version' using errcode='23514';
 end if;
 if new.status='proposal_sent' and old.status<>new.status and new.organization_id is null then
   raise exception 'link the enterprise organization before sending a proposal' using errcode='23514';
 end if;
 if new.status='contract_signed' and old.status<>new.status
    and not exists(select 1 from public.enterprise_contracts c where c.request_id=new.id and c.status='signed') then
   raise exception 'a request is contract_signed only when its contract is signed by both parties' using errcode='23514';
 end if;
 new.updated_at:=now();
 return new;
end $$;
revoke all on function public.enterprise_request_guard() from public,anon,authenticated;

-- 3. Internal discovery notes (structured, platform-only; not a conversation) ---------------------------------------
create table if not exists public.enterprise_discovery_notes (
 id uuid primary key default gen_random_uuid(),
 request_id uuid not null references public.enterprise_requests(id) on delete restrict,
 topic text not null check(topic in ('use_case','data_scope','capture','annotation','quality','security','legal','procurement','timeline','budget','risk','other')),
 body text not null check(length(trim(body)) between 5 and 5000),
 source text not null default 'meeting' check(source in ('meeting','call','email','document','internal')),
 occurred_on date,
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now()
);
create index if not exists enterprise_discovery_notes_req_idx on public.enterprise_discovery_notes(request_id,created_at);
drop trigger if exists enterprise_discovery_notes_immutable on public.enterprise_discovery_notes;
create trigger enterprise_discovery_notes_immutable before update or delete on public.enterprise_discovery_notes for each row execute function public.crm_reject_mutation();

-- 4. Requirement versions (immutable; enterprise confirmation is the only later change) ---------------------------
create table if not exists public.enterprise_requirement_versions (
 id uuid primary key default gen_random_uuid(),
 request_id uuid not null references public.enterprise_requests(id) on delete restrict,
 version integer not null check(version between 1 and 200),
 specification jsonb not null check(jsonb_typeof(specification)='object'),
 specification_sha256 text not null check(specification_sha256 ~ '^[0-9a-f]{64}$'),
 change_note text not null default '' check(length(change_note)<=2000),
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 confirmed_by uuid references public.profiles(id),
 confirmed_at timestamptz,
 unique(request_id,version),
 check((confirmed_by is null)=(confirmed_at is null))
);
create or replace function public.enterprise_requirement_guard() returns trigger language plpgsql set search_path=pg_catalog,public as $$
begin
 if tg_op='DELETE' then raise exception 'requirement versions are immutable' using errcode='55000'; end if;
 if row(new.id,new.request_id,new.version,new.specification,new.specification_sha256,new.change_note,new.created_by,new.created_at)
    is distinct from row(old.id,old.request_id,old.version,old.specification,old.specification_sha256,old.change_note,old.created_by,old.created_at)
    or old.confirmed_at is not null then
   raise exception 'requirement versions are immutable; create a new version' using errcode='55000';
 end if;
 return new;
end $$;
revoke all on function public.enterprise_requirement_guard() from public,anon,authenticated;
drop trigger if exists enterprise_requirement_versions_guard on public.enterprise_requirement_versions;
create trigger enterprise_requirement_versions_guard before update or delete on public.enterprise_requirement_versions
 for each row execute function public.enterprise_requirement_guard();

-- 5. Proposals / quotations (integer minor units; immutable once sent) -----------------------------------------------
create table if not exists public.enterprise_proposals (
 id uuid primary key default gen_random_uuid(),
 request_id uuid not null references public.enterprise_requests(id) on delete restrict,
 version integer not null check(version between 1 and 200),
 requirement_version_id uuid not null references public.enterprise_requirement_versions(id) on delete restrict,
 title text not null check(length(trim(title)) between 3 and 200),
 scope text not null check(length(trim(scope)) between 20 and 10000),
 deliverables jsonb not null check(jsonb_typeof(deliverables)='array' and jsonb_array_length(deliverables) between 1 and 50),
 currency char(3) not null check(currency in ('USD','IDR')),
 line_items jsonb not null check(jsonb_typeof(line_items)='array' and jsonb_array_length(line_items) between 1 and 100),
 subtotal_minor bigint not null check(subtotal_minor>0),
 tax_minor bigint not null default 0 check(tax_minor>=0),
 total_minor bigint not null check(total_minor>0),
 payment_schedule jsonb not null check(jsonb_typeof(payment_schedule)='array' and jsonb_array_length(payment_schedule) between 1 and 24),
 sla_terms jsonb not null check(jsonb_typeof(sla_terms)='object'),
 commercial_terms jsonb not null check(jsonb_typeof(commercial_terms)='object'),
 valid_until date not null,
 status text not null default 'draft' check(status in ('draft','sent','accepted','declined','superseded','expired','withdrawn')),
 sent_by uuid references public.profiles(id), sent_at timestamptz,
 decided_by uuid references public.profiles(id), decided_at timestamptz,
 decision_reason text check(decision_reason is null or length(decision_reason)<=2000),
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 unique(request_id,version),
 check(total_minor=subtotal_minor+tax_minor),
 check(status='draft' or (sent_at is not null and sent_by is not null)),
 check(status not in ('accepted','declined') or (decided_at is not null and decided_by is not null)),
 check(status<>'declined' or length(trim(coalesce(decision_reason,'')))>=5)
);
create or replace function public.enterprise_proposal_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_sum bigint; v_sched bigint; v_bad int; r record;
begin
 if tg_op='DELETE' then raise exception 'proposals are kept for audit' using errcode='55000'; end if;
 if tg_op='UPDATE' and old.status<>'draft' then
   if row(new.request_id,new.version,new.requirement_version_id,new.title,new.scope,new.deliverables,new.currency,new.line_items,new.subtotal_minor,
          new.tax_minor,new.total_minor,new.payment_schedule,new.sla_terms,new.commercial_terms,new.valid_until,new.sent_by,new.sent_at,new.created_at)
      is distinct from row(old.request_id,old.version,old.requirement_version_id,old.title,old.scope,old.deliverables,old.currency,old.line_items,old.subtotal_minor,
          old.tax_minor,old.total_minor,old.payment_schedule,old.sla_terms,old.commercial_terms,old.valid_until,old.sent_by,old.sent_at,old.created_at) then
     raise exception 'sent proposals are immutable; create a new version' using errcode='55000';
   end if;
   if new.status<>old.status and not ((old.status='sent' and new.status in ('accepted','declined','superseded','expired','withdrawn'))) then
     raise exception 'invalid proposal transition % -> %',old.status,new.status using errcode='23514';
   end if;
   if old.status<>'sent' and row(new.decided_by,new.decided_at,new.decision_reason) is distinct from row(old.decided_by,old.decided_at,old.decision_reason) then
     raise exception 'proposal decisions are final' using errcode='55000';
   end if;
   if new.status='accepted' and old.status='sent' and new.valid_until<current_date then
     raise exception 'the proposal validity has expired' using errcode='23514';
   end if;
   new.updated_at:=now(); return new;
 end if;
 if tg_op='UPDATE' and new.status not in ('draft','sent','withdrawn') then raise exception 'draft proposals are sent before a decision' using errcode='23514'; end if;
 if tg_op='INSERT' and new.status<>'draft' then raise exception 'proposals start as drafts' using errcode='23514'; end if;
 -- Money invariants: integer minor line items, quantity in thousandths, amount = quantity x unit price; schedule sums to total.
 select count(*) into v_bad from jsonb_array_elements(new.line_items) li
   where jsonb_typeof(li->'unit_price_minor')<>'number' or jsonb_typeof(li->'quantity_milli')<>'number' or jsonb_typeof(li->'amount_minor')<>'number'
     or (li->>'unit_price_minor')::numeric<>trunc((li->>'unit_price_minor')::numeric) or (li->>'quantity_milli')::numeric<>trunc((li->>'quantity_milli')::numeric)
     or (li->>'amount_minor')::numeric<>trunc((li->>'amount_minor')::numeric) or (li->>'unit_price_minor')::numeric<0 or (li->>'quantity_milli')::numeric<=0
     or (li->>'amount_minor')::numeric<>round((li->>'quantity_milli')::numeric*(li->>'unit_price_minor')::numeric/1000) or length(coalesce(li->>'description',''))<3;
 if v_bad>0 then raise exception 'line items need integer minor unit prices and amount = quantity x unit price' using errcode='23514'; end if;
 select coalesce(sum((li->>'amount_minor')::bigint),0) into v_sum from jsonb_array_elements(new.line_items) li;
 if v_sum<>new.subtotal_minor then raise exception 'subtotal must equal the sum of line items' using errcode='23514'; end if;
 select count(*) into v_bad from jsonb_array_elements(new.payment_schedule) ps where jsonb_typeof(ps->'amount_minor')<>'number'
   or (ps->>'amount_minor')::numeric<>trunc((ps->>'amount_minor')::numeric) or (ps->>'amount_minor')::numeric<=0 or length(coalesce(ps->>'title',''))<2;
 if v_bad>0 then raise exception 'payment schedule entries need a title and an integer minor amount' using errcode='23514'; end if;
 select coalesce(sum((ps->>'amount_minor')::bigint),0) into v_sched from jsonb_array_elements(new.payment_schedule) ps;
 if v_sched<>new.total_minor then raise exception 'payment schedule must add up exactly to the total' using errcode='23514'; end if;
 if not exists(select 1 from public.enterprise_requirement_versions v where v.id=new.requirement_version_id and v.request_id=new.request_id and v.confirmed_at is not null) then
   raise exception 'proposals quote a requirement version confirmed by the enterprise' using errcode='23514';
 end if;
 if tg_op='UPDATE' and new.status='sent' then
   select * into r from public.enterprise_requests where id=new.request_id;
   if r.organization_id is null then raise exception 'link the enterprise organization before sending a proposal' using errcode='23514'; end if;
   if new.valid_until<current_date then raise exception 'the proposal validity date is in the past' using errcode='23514'; end if;
 end if;
 new.updated_at:=now();
 return new;
end $$;
revoke all on function public.enterprise_proposal_guard() from public,anon,authenticated;
drop trigger if exists enterprise_proposals_guard on public.enterprise_proposals;
create trigger enterprise_proposals_guard before insert or update or delete on public.enterprise_proposals for each row execute function public.enterprise_proposal_guard();
create unique index if not exists enterprise_proposals_open_uq on public.enterprise_proposals(request_id) where status in ('draft','sent');

-- 6. Contracts (SLA, commercial and procurement/PO terms; dual signature) --------------------------------------------
create table if not exists public.enterprise_contracts (
 id uuid primary key default gen_random_uuid(),
 contract_number text not null unique check(contract_number ~ '^EC-[0-9]{8}-[0-9a-f]{8}$'),
 request_id uuid not null references public.enterprise_requests(id) on delete restrict,
 organization_id uuid not null references public.organizations(id) on delete restrict,
 proposal_id uuid not null unique references public.enterprise_proposals(id) on delete restrict,
 requirement_version_id uuid not null references public.enterprise_requirement_versions(id) on delete restrict,
 currency char(3) not null check(currency in ('USD','IDR')),
 total_minor bigint not null check(total_minor>0),
 terms jsonb not null check(jsonb_typeof(terms)='object'),
 sla_terms jsonb not null check(jsonb_typeof(sla_terms)='object'),
 commercial_terms jsonb not null check(jsonb_typeof(commercial_terms)='object'),
 effective_date date,
 end_date date,
 po_required boolean not null default false,
 po_number text check(po_number is null or length(trim(po_number)) between 1 and 120),
 po_amount_minor bigint check(po_amount_minor is null or po_amount_minor>0),
 po_received_at timestamptz,
 billing_entity text not null default '' check(length(billing_entity)<=300),
 billing_address text not null default '' check(length(billing_address)<=1000),
 tax_id text not null default '' check(length(tax_id)<=80),
 procurement_contact_name text not null default '' check(length(procurement_contact_name)<=160),
 procurement_contact_email text not null default '' check(length(procurement_contact_email)<=254),
 supplier_registration_ref text not null default '' check(length(supplier_registration_ref)<=200),
 payment_terms_days integer not null default 30 check(payment_terms_days between 0 and 180),
 status text not null default 'draft' check(status in ('draft','pending_signature','signed','canceled')),
 terms_sha256 text check(terms_sha256 is null or terms_sha256 ~ '^[0-9a-f]{64}$'),
 platform_signed_by uuid references public.profiles(id), platform_signer_name text, platform_signer_title text, platform_signed_at timestamptz,
 enterprise_signed_by uuid references public.profiles(id), enterprise_signer_name text, enterprise_signer_title text, enterprise_signed_at timestamptz,
 cancel_reason text check(cancel_reason is null or length(cancel_reason)<=1000),
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 check(end_date is null or effective_date is null or end_date>=effective_date),
 check(status='draft' or status='canceled' or terms_sha256 is not null),
 check(status<>'signed' or (platform_signed_at is not null and enterprise_signed_at is not null)),
 check((platform_signed_at is null)=(platform_signed_by is null)),
 check((enterprise_signed_at is null)=(enterprise_signed_by is null)),
 check(po_amount_minor is null or po_amount_minor<=total_minor)
);
create or replace function public.enterprise_contract_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare p record; o record;
begin
 if tg_op='DELETE' then raise exception 'contracts are kept for audit' using errcode='55000'; end if;
 if tg_op='INSERT' then
   select * into p from public.enterprise_proposals where id=new.proposal_id;
   if p is null or p.status<>'accepted' or p.request_id<>new.request_id or p.requirement_version_id<>new.requirement_version_id
      or p.currency<>new.currency or p.total_minor<>new.total_minor then
     raise exception 'contracts are created from the accepted proposal with identical commercial totals' using errcode='23514';
   end if;
   if new.status<>'draft' or new.platform_signed_at is not null or new.enterprise_signed_at is not null then
     raise exception 'contracts start as unsigned drafts' using errcode='23514';
   end if;
   if not exists(select 1 from public.enterprise_requests r where r.id=new.request_id and r.organization_id=new.organization_id) then
     raise exception 'contract organization must match the request' using errcode='23514';
   end if;
   return new;
 end if;
 if row(new.id,new.contract_number,new.request_id,new.organization_id,new.proposal_id,new.requirement_version_id,new.currency,new.total_minor,new.created_by,new.created_at)
    is distinct from row(old.id,old.contract_number,old.request_id,old.organization_id,old.proposal_id,old.requirement_version_id,old.currency,old.total_minor,old.created_by,old.created_at) then
   raise exception 'contract identity and totals are immutable' using errcode='55000';
 end if;
 if old.status in ('pending_signature','signed','canceled') and row(new.terms,new.sla_terms,new.commercial_terms,new.effective_date,new.end_date,new.po_required,
      new.billing_entity,new.billing_address,new.tax_id,new.procurement_contact_name,new.procurement_contact_email,new.supplier_registration_ref,new.payment_terms_days,new.terms_sha256)
    is distinct from row(old.terms,old.sla_terms,old.commercial_terms,old.effective_date,old.end_date,old.po_required,
      old.billing_entity,old.billing_address,old.tax_id,old.procurement_contact_name,old.procurement_contact_email,old.supplier_registration_ref,old.payment_terms_days,old.terms_sha256) then
   raise exception 'contract terms are frozen once sent for signature' using errcode='55000';
 end if;
 if old.status='canceled' and row(new.*) is distinct from row(old.*) then raise exception 'canceled contracts are final' using errcode='55000'; end if;
 -- PO details may be recorded once while pending or after signature (procurement often issues the PO after signing).
 if old.po_number is not null and row(new.po_number,new.po_amount_minor,new.po_received_at) is distinct from row(old.po_number,old.po_amount_minor,old.po_received_at) then
   raise exception 'recorded purchase order details are immutable' using errcode='55000';
 end if;
 if new.status<>old.status and not (
   (old.status='draft' and new.status in ('pending_signature','canceled')) or
   (old.status='pending_signature' and new.status in ('signed','canceled'))) then
   raise exception 'invalid contract transition % -> %',old.status,new.status using errcode='23514';
 end if;
 if (old.platform_signed_at is not null and row(new.platform_signed_by,new.platform_signer_name,new.platform_signer_title,new.platform_signed_at)
       is distinct from row(old.platform_signed_by,old.platform_signer_name,old.platform_signer_title,old.platform_signed_at))
    or (old.enterprise_signed_at is not null and row(new.enterprise_signed_by,new.enterprise_signer_name,new.enterprise_signer_title,new.enterprise_signed_at)
       is distinct from row(old.enterprise_signed_by,old.enterprise_signer_name,old.enterprise_signer_title,old.enterprise_signed_at)) then
   raise exception 'signatures are final' using errcode='55000';
 end if;
 if (new.platform_signed_at is not null and old.platform_signed_at is null) or (new.enterprise_signed_at is not null and old.enterprise_signed_at is null) then
   if old.status<>'pending_signature' then raise exception 'contracts are signed while pending signature' using errcode='23514'; end if;
 end if;
 if new.platform_signed_at is not null and old.platform_signed_at is null then
   if length(trim(coalesce(new.platform_signer_name,'')))<2 or length(trim(coalesce(new.platform_signer_title,'')))<2 then
     raise exception 'signatures record the signer name and title' using errcode='23514';
   end if;
   if not exists(select 1 from public.user_role_assignments u join public.role_permissions rp on rp.role_id=u.role_id
       where u.user_id=new.platform_signed_by and u.organization_id is null and u.status='active' and rp.permission_id='crm.contract.approve') then
     raise exception 'the EgvoX signatory needs contract approval authority' using errcode='42501';
   end if;
 end if;
 if new.enterprise_signed_at is not null and old.enterprise_signed_at is null then
   if length(trim(coalesce(new.enterprise_signer_name,'')))<2 or length(trim(coalesce(new.enterprise_signer_title,'')))<2 then
     raise exception 'signatures record the signer name and title' using errcode='23514';
   end if;
   if not exists(select 1 from public.organization_members m where m.user_id=new.enterprise_signed_by and m.organization_id=new.organization_id
       and m.status='active' and m.role_id='enterprise_owner') then
     raise exception 'the enterprise signatory must be an active owner of the enterprise organization' using errcode='42501';
   end if;
   select * into o from public.organizations where id=new.organization_id;
   if o.verification_status<>'approved' then raise exception 'the enterprise organization must be verified before signing' using errcode='42501'; end if;
 end if;
 if new.status='signed' and (new.platform_signed_at is null or new.enterprise_signed_at is null) then
   raise exception 'both parties must sign' using errcode='23514';
 end if;
 if new.status='canceled' and length(trim(coalesce(new.cancel_reason,'')))<5 then raise exception 'cancellations need a reason' using errcode='23514'; end if;
 new.updated_at:=now();
 return new;
end $$;
revoke all on function public.enterprise_contract_guard() from public,anon,authenticated;
create unique index if not exists enterprise_contracts_open_uq on public.enterprise_contracts(request_id) where status<>'canceled';
drop trigger if exists enterprise_contracts_guard on public.enterprise_contracts;
create trigger enterprise_contracts_guard before insert or update or delete on public.enterprise_contracts for each row execute function public.enterprise_contract_guard();

drop trigger if exists enterprise_requests_guard on public.enterprise_requests;
create trigger enterprise_requests_guard before insert or update or delete on public.enterprise_requests for each row execute function public.enterprise_request_guard();

-- 7. Append-only pipeline events -------------------------------------------------------------------------------------
create table if not exists public.crm_events (
 id bigint generated always as identity primary key,
 request_id uuid not null references public.enterprise_requests(id) on delete restrict,
 actor_user_id uuid not null references public.profiles(id) on delete restrict,
 action text not null check(action ~ '^crm\.[a-z_.]{3,80}$'),
 from_status text, to_status text,
 metadata jsonb not null default '{}'::jsonb check(jsonb_typeof(metadata)='object'),
 created_at timestamptz not null default now()
);
create index if not exists crm_events_req_idx on public.crm_events(request_id,created_at);
drop trigger if exists crm_events_append_only on public.crm_events;
create trigger crm_events_append_only before update or delete on public.crm_events for each row execute function public.crm_reject_mutation();

-- 8. Visibility helper (SECURITY DEFINER; server role only) ------------------------------------------------------------
create or replace function public.enterprise_request_visible(p_request_id uuid) returns boolean language sql stable security definer
set search_path=pg_catalog,public as $$
 select exists(select 1 from public.enterprise_requests r where r.id=p_request_id and (
   public.has_permission('crm.manage',null) or public.has_permission('crm.contract.approve',null)
   or (r.organization_id is not null and public.has_permission('enterprise.request.read',r.organization_id))))
$$;
-- Notification recipients for a visible request (identifiers only): enterprise owners of the linked organization and
-- active platform sales staff. Each side cannot read the other's memberships or role assignments directly.
create or replace function public.crm_notification_recipients(p_request_id uuid) returns jsonb language plpgsql stable security definer
set search_path=pg_catalog,public as $$
declare v_org uuid;
begin
 if not public.enterprise_request_visible(p_request_id) then return null; end if;
 select organization_id into v_org from public.enterprise_requests where id=p_request_id;
 return jsonb_build_object(
  'enterprise_owners',coalesce((select jsonb_agg(m.user_id) from public.organization_members m where v_org is not null and m.organization_id=v_org
     and m.status='active' and m.role_id='enterprise_owner'),'[]'::jsonb),
  'sales',coalesce((select jsonb_agg(distinct u.user_id) from public.user_role_assignments u where u.organization_id is null and u.status='active'
     and u.role_id='platform_sales_partnership'),'[]'::jsonb));
end $$;
revoke all on function public.enterprise_request_visible(uuid),public.crm_notification_recipients(uuid) from public,anon,authenticated;
grant execute on function public.enterprise_request_visible(uuid),public.crm_notification_recipients(uuid) to egvox_api;

-- 9. Row level security ----------------------------------------------------------------------------------------------
alter table public.enterprise_requests enable row level security;
alter table public.enterprise_discovery_notes enable row level security;
alter table public.enterprise_requirement_versions enable row level security;
alter table public.enterprise_proposals enable row level security;
alter table public.enterprise_contracts enable row level security;
alter table public.crm_events enable row level security;

drop policy if exists enterprise_requests_read on public.enterprise_requests;
create policy enterprise_requests_read on public.enterprise_requests for select to egvox_api using (
 public.has_permission('crm.manage',null) or public.has_permission('crm.contract.approve',null)
 or (organization_id is not null and public.has_permission('enterprise.request.read',organization_id)));
drop policy if exists enterprise_requests_insert on public.enterprise_requests;
create policy enterprise_requests_insert on public.enterprise_requests for insert to egvox_api with check (created_by=auth.uid() and (
 (source='enterprise_workspace' and public.has_permission('enterprise.request.submit',organization_id))
 or (source='public_inquiry' and public.has_permission('crm.manage',null))));
drop policy if exists enterprise_requests_update on public.enterprise_requests;
create policy enterprise_requests_update on public.enterprise_requests for update to egvox_api
 using (public.has_permission('crm.manage',null) or public.has_permission('crm.contract.approve',null)
   or (organization_id is not null and public.has_permission('enterprise.request.submit',organization_id)))
 with check (public.has_permission('crm.manage',null) or public.has_permission('crm.contract.approve',null)
   or (organization_id is not null and public.has_permission('enterprise.request.submit',organization_id)));

drop policy if exists enterprise_discovery_notes_rw on public.enterprise_discovery_notes;
create policy enterprise_discovery_notes_rw on public.enterprise_discovery_notes for all to egvox_api
 using (public.has_permission('crm.manage',null)) with check (created_by=auth.uid() and public.has_permission('crm.manage',null));

drop policy if exists enterprise_requirements_read on public.enterprise_requirement_versions;
create policy enterprise_requirements_read on public.enterprise_requirement_versions for select to egvox_api using (public.enterprise_request_visible(request_id));
drop policy if exists enterprise_requirements_insert on public.enterprise_requirement_versions;
create policy enterprise_requirements_insert on public.enterprise_requirement_versions for insert to egvox_api
 with check (created_by=auth.uid() and public.has_permission('crm.manage',null));
drop policy if exists enterprise_requirements_confirm on public.enterprise_requirement_versions;
create policy enterprise_requirements_confirm on public.enterprise_requirement_versions for update to egvox_api
 using (exists(select 1 from public.enterprise_requests r where r.id=request_id and r.organization_id is not null
   and public.has_permission('enterprise.proposal.decide',r.organization_id)))
 with check (confirmed_by=auth.uid());

drop policy if exists enterprise_proposals_read on public.enterprise_proposals;
create policy enterprise_proposals_read on public.enterprise_proposals for select to egvox_api using (
 public.has_permission('crm.manage',null) or public.has_permission('crm.contract.approve',null)
 or (status<>'draft' and exists(select 1 from public.enterprise_requests r where r.id=request_id and r.organization_id is not null
   and public.has_permission('enterprise.request.read',r.organization_id))));
drop policy if exists enterprise_proposals_insert on public.enterprise_proposals;
create policy enterprise_proposals_insert on public.enterprise_proposals for insert to egvox_api
 with check (created_by=auth.uid() and public.has_permission('crm.manage',null));
drop policy if exists enterprise_proposals_update on public.enterprise_proposals;
create policy enterprise_proposals_update on public.enterprise_proposals for update to egvox_api
 using (public.has_permission('crm.manage',null) or (status='sent' and exists(select 1 from public.enterprise_requests r where r.id=request_id
   and r.organization_id is not null and public.has_permission('enterprise.proposal.decide',r.organization_id))))
 with check (public.has_permission('crm.manage',null) or (decided_by=auth.uid() and exists(select 1 from public.enterprise_requests r where r.id=request_id
   and r.organization_id is not null and public.has_permission('enterprise.proposal.decide',r.organization_id))));

drop policy if exists enterprise_contracts_read on public.enterprise_contracts;
create policy enterprise_contracts_read on public.enterprise_contracts for select to egvox_api using (
 public.has_permission('crm.manage',null) or public.has_permission('crm.contract.approve',null)
 or public.has_permission('enterprise.request.read',organization_id));
drop policy if exists enterprise_contracts_insert on public.enterprise_contracts;
create policy enterprise_contracts_insert on public.enterprise_contracts for insert to egvox_api
 with check (created_by=auth.uid() and public.has_permission('crm.manage',null));
drop policy if exists enterprise_contracts_update on public.enterprise_contracts;
create policy enterprise_contracts_update on public.enterprise_contracts for update to egvox_api
 using (public.has_permission('crm.manage',null) or public.has_permission('crm.contract.approve',null)
   or (status in ('draft','pending_signature','signed') and public.has_permission('enterprise.contract.sign',organization_id)))
 with check (public.has_permission('crm.manage',null) or public.has_permission('crm.contract.approve',null)
   or public.has_permission('enterprise.contract.sign',organization_id));

drop policy if exists crm_events_read on public.crm_events;
create policy crm_events_read on public.crm_events for select to egvox_api using (
 public.has_permission('crm.manage',null) or (actor_user_id=auth.uid()));
drop policy if exists crm_events_insert on public.crm_events;
create policy crm_events_insert on public.crm_events for insert to egvox_api with check (actor_user_id=auth.uid() and public.enterprise_request_visible(request_id));

-- 10. Grants (no browser roles) --------------------------------------------------------------------------------------
revoke all on public.enterprise_requests,public.enterprise_discovery_notes,public.enterprise_requirement_versions,public.enterprise_proposals,
 public.enterprise_contracts,public.crm_events from public,anon,authenticated;
revoke all on sequence public.crm_events_id_seq from public,anon,authenticated;
grant select,insert,update on public.enterprise_requests,public.enterprise_requirement_versions,public.enterprise_proposals,public.enterprise_contracts to egvox_api;
grant select,insert on public.enterprise_discovery_notes,public.crm_events to egvox_api;
grant usage on sequence public.crm_events_id_seq to egvox_api;

commit;
