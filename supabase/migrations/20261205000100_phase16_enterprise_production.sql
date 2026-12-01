-- EgvoX Phase 16: Enterprise Dataset Production (Master PRD Phase 16, Scenario E steps 7-13, §11.3).
-- Production of an Official Project runs inside a platform-designated OPERATING ORGANIZATION (EgvoX's own approved vendor
-- organization) through the existing marketplace pipeline: a restricted production listing that never reaches the public
-- catalog, recruitment limited to freelancers who accepted a Phase 15 allocation, binding offers funded only from
-- provider-settled enterprise invoice payments, then collection, QA, annotation, review and packaging as before.
-- Enterprises pay per-milestone invoices through the regional provider checkout (pending payments are not settled funds),
-- receive dataset packages against milestone gates, accept or request changes within the contract review window, and
-- platform finance reconciles invoices, payments, production funding, commitments and recognised managed-service revenue.
-- Enterprises still never recruit freelancers or see their identities. Ordered and idempotent.
begin;

-- 1. Permissions ---------------------------------------------------------------------------------------------------
insert into public.permissions(id,description) values
 ('official.operating_org.manage','Designate or retire the platform operating organization that runs Official Project production'),
 ('enterprise.invoice.manage','Issue and void enterprise milestone invoices for Official Projects'),
 ('enterprise.invoice.pay','Pay own organization enterprise invoices through the regional payment provider'),
 ('enterprise.delivery.accept','Accept or request changes on Official Project deliveries for own organization'),
 ('official.production.fund','Move settled enterprise payments into Official Project production funding and release unused funding')
on conflict(id) do update set description=excluded.description;
insert into public.role_permissions(role_id,permission_id)
select r.id,p.id from public.roles r cross join public.permissions p
where (r.id='super_admin' and p.id in ('official.operating_org.manage','enterprise.invoice.manage','official.production.fund'))
   or (r.id in ('platform_project_manager','finance_operator') and p.id='enterprise.invoice.manage')
   or (r.id='finance_operator' and p.id in ('official.production.fund','official_project.read'))
   or (r.id='enterprise_owner' and p.id in ('enterprise.invoice.pay','enterprise.delivery.accept'))
on conflict do nothing;

create or replace function public.production_reject_mutation() returns trigger language plpgsql set search_path=pg_catalog,public as $$
begin raise exception '% rows are immutable/append-only',tg_table_name using errcode='55000'; end $$;
revoke all on function public.production_reject_mutation() from public,anon,authenticated;

-- 2. Operating organizations (one active per settlement currency) ---------------------------------------------------
create table if not exists public.official_operating_organizations (
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null references public.organizations(id) on delete restrict,
 currency char(3) not null check(currency in ('USD','IDR')),
 status text not null default 'active' check(status in ('active','retired')),
 reason text not null check(length(trim(reason)) between 5 and 1000),
 designated_by uuid not null references public.profiles(id),
 retired_by uuid references public.profiles(id),
 retired_at timestamptz,
 created_at timestamptz not null default now(),
 check((status='retired')=(retired_at is not null))
);
create unique index if not exists official_operating_orgs_active_uq on public.official_operating_organizations(currency) where status='active';
create unique index if not exists official_operating_orgs_org_active_uq on public.official_operating_organizations(organization_id) where status='active';
create or replace function public.official_operating_org_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare o record; v_region text;
begin
 if tg_op='DELETE' then raise exception 'operating organization designations are kept for audit' using errcode='55000'; end if;
 if tg_op='INSERT' then
   select * into o from public.organizations where id=new.organization_id;
   if o is null or o.kind<>'vendor' or o.verification_status<>'approved' then
     raise exception 'the operating organization must be an approved vendor organization' using errcode='23514';
   end if;
   select region into v_region from public.billing_profiles where organization_id=new.organization_id;
   if v_region is null or (select currency from public.payment_regions where region=v_region)<>new.currency then
     raise exception 'the operating organization needs a billing profile in the % settlement region',new.currency using errcode='23514';
   end if;
   if new.status<>'active' then raise exception 'designations start active' using errcode='23514'; end if;
   return new;
 end if;
 if row(new.id,new.organization_id,new.currency,new.reason,new.designated_by,new.created_at)
    is distinct from row(old.id,old.organization_id,old.currency,old.reason,old.designated_by,old.created_at) then
   raise exception 'designations are immutable; retire and designate again' using errcode='55000';
 end if;
 if old.status='retired' then raise exception 'retired designations are final' using errcode='55000'; end if;
 return new;
end $$;
revoke all on function public.official_operating_org_guard() from public,anon,authenticated;
drop trigger if exists official_operating_orgs_guard on public.official_operating_organizations;
create trigger official_operating_orgs_guard before insert or update or delete on public.official_operating_organizations
 for each row execute function public.official_operating_org_guard();

-- Audit trail for operating organization designations (privileged platform action).
create or replace function public.write_production_audit_event(p_action text,p_target_id uuid,p_metadata jsonb default '{}'::jsonb)
returns void language plpgsql security definer set search_path=pg_catalog,public,auth as $$
begin
  if auth.uid() is null or not exists(select 1 from public.profiles p where p.id=auth.uid() and p.status='active') then
    raise exception 'active actor required' using errcode='42501';
  end if;
  if p_action not in ('official.operating_org.designated','official.operating_org.retired') or not public.has_permission('official.operating_org.manage',null)
     or not exists(select 1 from public.official_operating_organizations d where d.id=p_target_id) then
    raise exception 'audit target permission denied' using errcode='42501';
  end if;
  insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
    values(auth.uid(),p_action,'official_operating_organization',p_target_id,coalesce(p_metadata,'{}'::jsonb));
end $$;
revoke all on function public.write_production_audit_event(text,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.write_production_audit_event(text,uuid,jsonb) to egvox_api;

create or replace function public.is_official_operating_org(p_org uuid) returns boolean language sql stable security definer
set search_path=pg_catalog,public as $$ select exists(select 1 from public.official_operating_organizations where organization_id=p_org) $$;
revoke all on function public.is_official_operating_org(uuid) from public,anon,authenticated;
grant execute on function public.is_official_operating_org(uuid) to egvox_api,egvox_payments;

-- 3. Official project -> operating organization; production listings linked to the official project ------------------
alter table public.official_projects add column if not exists operating_organization_id uuid references public.organizations(id) on delete restrict;
create or replace function public.official_project_operating_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if tg_op='UPDATE' and old.operating_organization_id is not null and new.operating_organization_id is distinct from old.operating_organization_id then
   raise exception 'the operating organization of an Official Project is fixed once assigned' using errcode='55000';
 end if;
 if new.operating_organization_id is not null and (tg_op='INSERT' or old.operating_organization_id is null) then
   if not exists(select 1 from public.official_operating_organizations d where d.organization_id=new.operating_organization_id
       and d.status='active' and d.currency=new.currency) then
     raise exception 'assign the active operating organization designated for %',new.currency using errcode='23514';
   end if;
   if new.operating_organization_id=new.organization_id then raise exception 'the enterprise cannot operate its own project' using errcode='23514'; end if;
 end if;
 return new;
end $$;
revoke all on function public.official_project_operating_guard() from public,anon,authenticated;
drop trigger if exists official_projects_operating_guard on public.official_projects;
create trigger official_projects_operating_guard before insert or update on public.official_projects
 for each row execute function public.official_project_operating_guard();

alter table public.project_listings add column if not exists official_project_id uuid references public.official_projects(id) on delete restrict;
create index if not exists project_listings_official_idx on public.project_listings(official_project_id) where official_project_id is not null;
create or replace function public.project_listing_official_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare p record;
begin
 if tg_op='UPDATE' and new.official_project_id is distinct from old.official_project_id then
   raise exception 'the Official Project link of a production listing is fixed' using errcode='55000';
 end if;
 if tg_op='INSERT' and new.official_project_id is not null then
   select * into p from public.official_projects where id=new.official_project_id;
   if p.operating_organization_id is null or p.operating_organization_id<>new.organization_id then
     raise exception 'production listings belong to the Official Project operating organization' using errcode='23514';
   end if;
   if p.status not in ('planning','active') then raise exception 'production listings are created for planning or active Official Projects' using errcode='23514'; end if;
 end if;
 return new;
end $$;
revoke all on function public.project_listing_official_guard() from public,anon,authenticated;
drop trigger if exists project_listings_official_guard on public.project_listings;
create trigger project_listings_official_guard before insert or update on public.project_listings for each row execute function public.project_listing_official_guard();

create or replace function public.official_allocated(p_project_id uuid,p_user uuid) returns boolean language sql stable security definer
set search_path=pg_catalog,public as $$
 select p_user is not null and exists(select 1 from public.workforce_allocations a where a.project_id=p_project_id and a.freelancer_user_id=p_user
   and a.status in ('accepted','active'))
$$;
revoke all on function public.official_allocated(uuid,uuid) from public,anon,authenticated;
grant execute on function public.official_allocated(uuid,uuid) to egvox_api;

-- Official Project visibility now includes the operating organization's production team (replaces the Phase 15 helper).
create or replace function public.official_project_visible(p_project_id uuid) returns boolean language sql stable security definer
set search_path=pg_catalog,public as $$
 select exists(select 1 from public.official_projects p where p.id=p_project_id and (
   public.has_permission('official_project.manage',null) or public.has_permission('official_project.read',null)
   or public.has_permission('enterprise.project.read',p.organization_id)
   or (p.operating_organization_id is not null and (public.has_permission('vendor.project.read',p.operating_organization_id)
       or public.has_permission('vendor.delivery.manage',p.operating_organization_id)))
   or exists(select 1 from public.workforce_allocations a where a.project_id=p.id and a.freelancer_user_id=auth.uid())))
$$;
-- Contract SLA terms (acceptance review window) for viewers of the project.
create or replace function public.official_contract_sla(p_project_id uuid) returns jsonb language sql stable security definer
set search_path=pg_catalog,public as $$
 select c.sla_terms from public.official_projects p join public.enterprise_contracts c on c.id=p.contract_id
 where p.id=p_project_id and public.official_project_visible(p_project_id)
$$;
revoke all on function public.official_contract_sla(uuid) from public,anon,authenticated;
grant execute on function public.official_contract_sla(uuid) to egvox_api;

-- Restricted production listings never appear in the public catalog; allocated freelancers can read them.
drop policy if exists project_listings_public_read on public.project_listings;
create policy project_listings_public_read on public.project_listings for select to egvox_api using(status in ('published','active') and published_version is not null
 and exists(select 1 from public.organizations o where o.id=organization_id and o.kind='vendor' and o.verification_status='approved' and o.catalog_publishing_enabled=true
   and (o.verification_expires_at is null or o.verification_expires_at>now()))
 and (official_project_id is null or public.official_allocated(official_project_id,auth.uid())));


-- Listings of freelancers with an accepted/active allocation, for the production listing's own recruiters (discovery filter).
create or replace function public.official_allocated_listing_ids(p_listing_project_id uuid) returns uuid[] language sql stable security definer
set search_path=pg_catalog,public as $$
 select coalesce(array_agg(distinct a.listing_id),'{}'::uuid[]) from public.project_listings l join public.workforce_allocations a on a.project_id=l.official_project_id
 where l.id=p_listing_project_id and a.status in ('accepted','active')
   and (public.has_permission('vendor.discovery.read',l.organization_id) or public.has_permission('vendor.shortlist.manage',l.organization_id))
$$;
revoke all on function public.official_allocated_listing_ids(uuid) from public,anon,authenticated;
grant execute on function public.official_allocated_listing_ids(uuid) to egvox_api;

-- Applications, shortlists and recruitment candidates on production listings: allocated freelancers only.
create or replace function public.official_listing_supply_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_official uuid; v_project uuid;
begin
 if tg_table_name='project_applications' then
   select official_project_id into v_official from public.project_listings where id=new.project_id;
   if v_official is not null then raise exception 'restricted production listings do not accept public applications' using errcode='42501'; end if;
   return new;
 end if;
 if tg_table_name='recruitment_request_candidates' then
   select project_id into v_project from public.recruitment_requests where id=new.request_id;
 else
   v_project:=new.project_id;
 end if;
 select official_project_id into v_official from public.project_listings where id=v_project;
 if v_official is not null and not exists(select 1 from public.workforce_allocations a where a.project_id=v_official
     and a.freelancer_user_id=new.freelancer_user_id and a.listing_id=new.listing_id and a.status in ('accepted','active')) then
   raise exception 'only freelancers who accepted an allocation on this Official Project can be recruited for its production' using errcode='42501';
 end if;
 return new;
end $$;
revoke all on function public.official_listing_supply_guard() from public,anon,authenticated;
drop trigger if exists project_applications_official_guard on public.project_applications;
create trigger project_applications_official_guard before insert on public.project_applications for each row execute function public.official_listing_supply_guard();
drop trigger if exists shortlist_entries_official_guard on public.project_shortlist_entries;
create trigger shortlist_entries_official_guard before insert on public.project_shortlist_entries for each row execute function public.official_listing_supply_guard();
drop trigger if exists recruitment_candidates_official_guard on public.recruitment_request_candidates;
create trigger recruitment_candidates_official_guard before insert on public.recruitment_request_candidates for each row execute function public.official_listing_supply_guard();

-- 4. Enterprise milestone invoices -------------------------------------------------------------------------------------
create table if not exists public.enterprise_invoices (
 id uuid primary key default gen_random_uuid(),
 number text not null unique check(number ~ '^EI-(INT|ID)-[0-9]{4}-[0-9]{6}$'),
 project_id uuid not null references public.official_projects(id) on delete restrict,
 milestone_id uuid not null references public.official_project_milestones(id) on delete restrict,
 organization_id uuid not null references public.organizations(id) on delete restrict,
 region text not null references public.payment_regions(region),
 currency char(3) not null check(currency in ('USD','IDR')),
 subtotal_minor bigint not null check(subtotal_minor>0),
 tax_minor bigint not null default 0 check(tax_minor=0),
 total_minor bigint not null check(total_minor>0),
 lines jsonb not null check(jsonb_typeof(lines)='array' and jsonb_array_length(lines) between 1 and 20),
 purchase_order_number text,
 due_date date not null,
 status text not null default 'issued' check(status in ('issued','paid','void')),
 payment_order_id uuid unique,
 paid_at timestamptz,
 void_reason text check(void_reason is null or length(trim(void_reason)) between 5 and 1000),
 issued_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 check(total_minor=subtotal_minor+tax_minor),
 check(currency<>'IDR' or total_minor % 100 = 0),
 check((status='paid')=(paid_at is not null and payment_order_id is not null)),
 check((status='void')=(void_reason is not null))
);
create unique index if not exists enterprise_invoices_milestone_uq on public.enterprise_invoices(milestone_id) where status<>'void';
create index if not exists enterprise_invoices_org_idx on public.enterprise_invoices(organization_id,created_at desc);
create index if not exists enterprise_invoices_project_idx on public.enterprise_invoices(project_id,created_at);

create table if not exists public.enterprise_invoice_sequences (
 region text not null references public.payment_regions(region), year integer not null, last_number integer not null,
 primary key(region,year)
);
create or replace function public.next_enterprise_invoice_number(p_region text) returns text language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_year int:=extract(year from now() at time zone 'utc')::int; v_n int;
begin
 insert into public.enterprise_invoice_sequences(region,year,last_number) values(p_region,v_year,1)
   on conflict(region,year) do update set last_number=public.enterprise_invoice_sequences.last_number+1 returning last_number into v_n;
 return 'EI-'||case when p_region='international' then 'INT' else 'ID' end||'-'||v_year||'-'||lpad(v_n::text,6,'0');
end $$;
revoke all on function public.next_enterprise_invoice_number(text) from public,anon,authenticated;
grant execute on function public.next_enterprise_invoice_number(text) to egvox_api;

create or replace function public.enterprise_invoice_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare p record; m record; c record; o record; v_sum bigint;
begin
 if tg_op='DELETE' then raise exception 'enterprise invoices are kept for audit; void instead' using errcode='55000'; end if;
 if tg_op='INSERT' then
   select * into p from public.official_projects where id=new.project_id;
   select * into m from public.official_project_milestones where id=new.milestone_id;
   if p is null or m is null or m.project_id<>p.id then raise exception 'invoices reference a milestone gate of the project' using errcode='23514'; end if;
   if p.status not in ('planning','active','paused') then raise exception 'invoices are issued for open Official Projects' using errcode='23514'; end if;
   if new.organization_id<>p.organization_id or new.currency<>p.currency then
     raise exception 'the invoice must bill the contracting enterprise in the contract currency' using errcode='23514';
   end if;
   if new.subtotal_minor<>m.amount_minor then raise exception 'the invoice amount must equal the milestone payment schedule amount' using errcode='23514'; end if;
   select coalesce(sum((l->>'amount_minor')::bigint),0) into v_sum from jsonb_array_elements(new.lines) l;
   if v_sum<>new.subtotal_minor then raise exception 'invoice lines must add up to the subtotal' using errcode='23514'; end if;
   if (select currency from public.payment_regions where region=new.region)<>new.currency then
     raise exception 'invoice region and currency mismatch' using errcode='23514';
   end if;
   select * into c from public.enterprise_contracts where id=p.contract_id;
   if c.po_number is not null and new.purchase_order_number is distinct from c.po_number then
     raise exception 'the invoice must carry the contract purchase order number' using errcode='23514';
   end if;
   if new.status<>'issued' then raise exception 'invoices start issued' using errcode='23514'; end if;
   return new;
 end if;
 if row(new.id,new.number,new.project_id,new.milestone_id,new.organization_id,new.region,new.currency,new.subtotal_minor,new.tax_minor,new.total_minor,
        new.lines,new.purchase_order_number,new.due_date,new.issued_by,new.created_at)
    is distinct from row(old.id,old.number,old.project_id,old.milestone_id,old.organization_id,old.region,old.currency,old.subtotal_minor,old.tax_minor,old.total_minor,
        old.lines,old.purchase_order_number,old.due_date,old.issued_by,old.created_at) then
   raise exception 'issued invoices are immutable' using errcode='55000';
 end if;
 if old.status in ('paid','void') and row(new.*) is distinct from row(old.*) then raise exception 'paid or void invoices are final' using errcode='55000'; end if;
 if new.status='paid' and old.status='issued' then
   select * into o from public.payment_orders where id=new.payment_order_id;
   if o is null or o.purpose<>'enterprise_invoice' or o.enterprise_invoice_id<>new.id or o.status<>'settled'
      or o.amount_minor<>new.total_minor or o.currency<>new.currency then
     raise exception 'an invoice is paid only by a provider-settled payment of its exact amount' using errcode='23514';
   end if;
 end if;
 if new.status='void' and old.status='issued' and exists(select 1 from public.payment_orders x where x.enterprise_invoice_id=new.id and x.status in ('pending_provider','settled')) then
   raise exception 'an invoice with a payment in progress cannot be voided' using errcode='23514';
 end if;
 if new.status<>old.status and not (old.status='issued' and new.status in ('paid','void')) then
   raise exception 'invalid invoice transition % -> %',old.status,new.status using errcode='23514';
 end if;
 new.updated_at:=now();
 return new;
end $$;
revoke all on function public.enterprise_invoice_guard() from public,anon,authenticated;
drop trigger if exists enterprise_invoices_guard on public.enterprise_invoices;
create trigger enterprise_invoices_guard before insert or update or delete on public.enterprise_invoices for each row execute function public.enterprise_invoice_guard();

-- 5. Payment orders for enterprise invoices; operating organizations are never topped up or refunded directly ----------
alter table public.payment_orders add column if not exists enterprise_invoice_id uuid references public.enterprise_invoices(id) on delete restrict;
alter table public.payment_orders drop constraint if exists payment_orders_purpose_check;
alter table public.payment_orders add constraint payment_orders_purpose_check check(purpose in ('recruitment_topup','enterprise_invoice'));
alter table public.payment_orders drop constraint if exists payment_orders_invoice_link;
alter table public.payment_orders add constraint payment_orders_invoice_link check((purpose='enterprise_invoice')=(enterprise_invoice_id is not null));
alter table public.enterprise_invoices drop constraint if exists enterprise_invoices_payment_order_fk;
alter table public.enterprise_invoices add constraint enterprise_invoices_payment_order_fk foreign key(payment_order_id) references public.payment_orders(id) on delete restrict;
create unique index if not exists payment_orders_invoice_open_uq on public.payment_orders(enterprise_invoice_id) where enterprise_invoice_id is not null
 and status in ('created','pending_provider','settled','partially_refunded','refunded');

create or replace function public.payment_order_purpose_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare i record;
begin
 if new.purpose='recruitment_topup' and public.is_official_operating_org(new.organization_id) then
   raise exception 'operating organizations are funded only from settled enterprise invoice payments' using errcode='42501';
 end if;
 if new.purpose='enterprise_invoice' then
   select * into i from public.enterprise_invoices where id=new.enterprise_invoice_id;
   if i is null or i.status<>'issued' or i.organization_id<>new.organization_id or i.total_minor<>new.amount_minor or i.currency<>new.currency or i.region<>new.region then
     raise exception 'invoice payments must match an issued invoice of the organization exactly' using errcode='23514';
   end if;
 end if;
 return new;
end $$;
revoke all on function public.payment_order_purpose_guard() from public,anon,authenticated;
drop trigger if exists payment_orders_purpose_guard on public.payment_orders;
create trigger payment_orders_purpose_guard before insert on public.payment_orders for each row execute function public.payment_order_purpose_guard();

create or replace function public.refund_operating_org_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if public.is_official_operating_org(new.organization_id) then
   raise exception 'operating organization funds belong to Official Projects; release unused funding instead of refunding' using errcode='42501';
 end if;
 return new;
end $$;
revoke all on function public.refund_operating_org_guard() from public,anon,authenticated;
drop trigger if exists refunds_operating_org_guard on public.refunds;
create trigger refunds_operating_org_guard before insert on public.refunds for each row execute function public.refund_operating_org_guard();

-- 6. Ledger: enterprise prepaid funds, production funding and recognised managed-service revenue ----------------------
alter table public.ledger_accounts drop constraint if exists ledger_accounts_account_type_check;
alter table public.ledger_accounts add constraint ledger_accounts_account_type_check check(account_type in ('recruiter_available','recruiter_reserved',
 'recruiter_committed','refund_pending','freelancer_payable','payout_pending','platform_service_fee','platform_admin_fee','platform_transaction_fee',
 'tax_withholding_payable','provider_clearing','enterprise_prepaid','platform_managed_service_revenue'));
alter table public.ledger_transactions drop constraint if exists ledger_transactions_kind_check;
alter table public.ledger_transactions add constraint ledger_transactions_kind_check check(kind in ('topup_settled','reservation','reservation_release',
 'commitment','refund_requested','refund_succeeded','refund_failed_reversal','payout_requested','payout_paid','payout_failed_reversal','milestone_acceptance',
 'compensation','enterprise_invoice_settled','official_production_funding','official_funding_release','managed_service_revenue'));
alter table public.ledger_transactions drop constraint if exists ledger_transactions_reference_type_check;
alter table public.ledger_transactions add constraint ledger_transactions_reference_type_check check(reference_type in ('payment_order','fund_reservation',
 'offer','refund','payout','work_order','ledger_transaction','acceptance_record','annotation_acceptance','enterprise_invoice','official_funding'));

-- 7. Production funding: settled invoice money -> operating organization Recruitment Balance (and back when unused) ------
create table if not exists public.official_production_fundings (
 id uuid primary key default gen_random_uuid(),
 project_id uuid not null references public.official_projects(id) on delete restrict,
 invoice_id uuid not null references public.enterprise_invoices(id) on delete restrict,
 operating_organization_id uuid not null references public.organizations(id) on delete restrict,
 kind text not null check(kind in ('funding','release')),
 currency char(3) not null check(currency in ('USD','IDR')),
 amount_minor bigint not null check(amount_minor>0),
 reason text not null default '' check(length(reason)<=1000),
 idempotency_key_hash text not null unique check(idempotency_key_hash ~ '^[a-f0-9]{64}$'),
 ledger_transaction_id uuid references public.ledger_transactions(id) on delete restrict,
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 check(kind='funding' or length(trim(reason))>=5)
);
create index if not exists official_fundings_project_idx on public.official_production_fundings(project_id,created_at);
create index if not exists official_fundings_invoice_idx on public.official_production_fundings(invoice_id);

create or replace function public.official_funded_net(p_project_id uuid) returns bigint language sql stable security definer set search_path=pg_catalog,public as $$
 select coalesce(sum(case when kind='funding' then amount_minor else -amount_minor end),0)::bigint from public.official_production_fundings where project_id=p_project_id
$$;
create or replace function public.official_reserved_total(p_project_id uuid) returns bigint language sql stable security definer set search_path=pg_catalog,public as $$
 select coalesce(sum(r.amount_minor),0)::bigint from public.fund_reservations r join public.offers o on o.id=r.offer_id
   join public.project_listings l on l.id=o.project_id
   where l.official_project_id=p_project_id and r.status in ('reserved','authorized','committed')
$$;
revoke all on function public.official_funded_net(uuid),public.official_reserved_total(uuid) from public,anon,authenticated;
grant execute on function public.official_funded_net(uuid),public.official_reserved_total(uuid) to egvox_api;

-- Funding headroom of a production offer, for the operating organization's own recruiters (server API only).
create or replace function public.official_offer_funding(p_offer_id uuid) returns jsonb language sql stable security definer
set search_path=pg_catalog,public as $$
 select jsonb_build_object('official_project_id',p.id,'status',p.status,
   'headroom_minor',public.official_funded_net(p.id)-public.official_reserved_total(p.id))
 from public.offers o join public.project_listings l on l.id=o.project_id join public.official_projects p on p.id=l.official_project_id
 where o.id=p_offer_id and (public.has_permission('vendor.offer.send',o.organization_id) or public.has_permission('vendor.offer.manage',o.organization_id))
$$;
revoke all on function public.official_offer_funding(uuid) from public,anon,authenticated;
grant execute on function public.official_offer_funding(uuid) to egvox_api;

create or replace function public.official_funding_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare p record; i record; v_invoice_net bigint;
begin
 if tg_op<>'INSERT' then raise exception 'production funding records are append-only' using errcode='55000'; end if;
 select * into p from public.official_projects where id=new.project_id for update;
 select * into i from public.enterprise_invoices where id=new.invoice_id;
 if i is null or i.project_id<>new.project_id then raise exception 'funding draws on an invoice of the same project' using errcode='23514'; end if;
 if p.operating_organization_id is null or p.operating_organization_id<>new.operating_organization_id or new.currency<>p.currency then
   raise exception 'funding goes to the project operating organization in the contract currency' using errcode='23514';
 end if;
 select coalesce(sum(case when kind='funding' then amount_minor else -amount_minor end),0) into v_invoice_net
   from public.official_production_fundings where invoice_id=new.invoice_id;
 if new.kind='funding' then
   if i.status<>'paid' then raise exception 'production is funded only from provider-settled invoice payments' using errcode='23514'; end if;
   if p.status not in ('planning','active') then raise exception 'funding is moved for planning or active projects' using errcode='23514'; end if;
   if exists(select 1 from public.official_revenue_recognitions r where r.invoice_id=new.invoice_id) then
     raise exception 'this invoice milestone was accepted and recognised; it can no longer fund production' using errcode='23514';
   end if;
   if v_invoice_net+new.amount_minor>i.total_minor then raise exception 'funding exceeds the settled amount of the invoice' using errcode='23514'; end if;
   if public.official_funded_net(p.id)+new.amount_minor>p.planned_cost_minor then
     raise exception 'production funding cannot exceed the project cost plan' using errcode='23514';
   end if;
 else
   if new.amount_minor>v_invoice_net then raise exception 'release exceeds the funding drawn from this invoice' using errcode='23514'; end if;
   if public.official_funded_net(p.id)-new.amount_minor<public.official_reserved_total(p.id) then
     raise exception 'release exceeds unreserved project funding' using errcode='23514';
   end if;
 end if;
 -- The ledger movement is posted in the same statement: enterprise prepaid funds <-> operating organization balance.
 new.ledger_transaction_id:=public.post_ledger_transaction(i.region,i.currency,
   case when new.kind='funding' then 'official_production_funding' else 'official_funding_release' end,'official_funding',new.id,
   'official_funding:'||new.id,new.kind||' for '||p.code||' from '||i.number,
   jsonb_build_array(
     jsonb_build_object('owner_type','organization','owner_id',case when new.kind='funding' then i.organization_id else new.operating_organization_id end,
       'account_type',case when new.kind='funding' then 'enterprise_prepaid' else 'recruiter_available' end,'direction','debit','amount_minor',new.amount_minor),
     jsonb_build_object('owner_type','organization','owner_id',case when new.kind='funding' then new.operating_organization_id else i.organization_id end,
       'account_type',case when new.kind='funding' then 'recruiter_available' else 'enterprise_prepaid' end,'direction','credit','amount_minor',new.amount_minor)));
 return new;
end $$;
revoke all on function public.official_funding_guard() from public,anon,authenticated;
drop trigger if exists official_fundings_guard on public.official_production_fundings;
create trigger official_fundings_guard before insert or update or delete on public.official_production_fundings for each row execute function public.official_funding_guard();

-- Binding offers of an operating organization are always production offers and stay within the project's funding.
create or replace function public.official_reservation_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_official uuid; v_status text;
begin
 if new.status not in ('reserved','authorized','committed') then return new; end if;
 if tg_op='UPDATE' and old.status in ('reserved','authorized','committed') then return new; end if;
 if not public.is_official_operating_org(new.organization_id) then return new; end if;
 select l.official_project_id into v_official from public.offers o join public.project_listings l on l.id=o.project_id where o.id=new.offer_id;
 if v_official is null then raise exception 'operating organization funds only reserve production offers of Official Projects' using errcode='42501'; end if;
 select status into v_status from public.official_projects where id=v_official;
 if v_status<>'active' then raise exception 'binding production offers need an active Official Project' using errcode='23514'; end if;
 if public.official_reserved_total(v_official)+new.amount_minor>public.official_funded_net(v_official) then
   raise exception 'insufficient Official Project production funding for this offer' using errcode='23514';
 end if;
 return new;
end $$;
revoke all on function public.official_reservation_guard() from public,anon,authenticated;
drop trigger if exists fund_reservations_official_guard on public.fund_reservations;
create trigger fund_reservations_official_guard before insert or update on public.fund_reservations for each row execute function public.official_reservation_guard();

-- 8. Binding engagements: a Work Order on a production listing activates the freelancer's allocation ---------------------
create table if not exists public.official_engagements (
 id uuid primary key default gen_random_uuid(),
 project_id uuid not null references public.official_projects(id) on delete restrict,
 allocation_id uuid not null references public.workforce_allocations(id) on delete restrict,
 work_order_id uuid not null unique references public.work_orders(id) on delete restrict,
 created_at timestamptz not null default now()
);
create index if not exists official_engagements_project_idx on public.official_engagements(project_id);
drop trigger if exists official_engagements_immutable on public.official_engagements;
create trigger official_engagements_immutable before update or delete on public.official_engagements for each row execute function public.production_reject_mutation();

create or replace function public.official_work_order_link() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_official uuid; a record; v_pstatus text;
begin
 select official_project_id into v_official from public.project_listings where id=new.project_id;
 if v_official is null then return new; end if;
 select wa.* into a from public.workforce_allocations wa join public.offers o on o.id=new.offer_id
   where wa.project_id=v_official and wa.freelancer_user_id=new.freelancer_user_id and wa.listing_id=o.listing_id and wa.status in ('accepted','active')
   order by wa.created_at limit 1;
 if a is null then raise exception 'production Work Orders need the freelancer''s accepted allocation' using errcode='42501'; end if;
 insert into public.official_engagements(project_id,allocation_id,work_order_id) values(v_official,a.id,new.id);
 select status into v_pstatus from public.official_projects where id=v_official;
 if a.status='accepted' and v_pstatus='active' then
   update public.workforce_allocations set status='active' where id=a.id;
 end if;
 return new;
end $$;
revoke all on function public.official_work_order_link() from public,anon,authenticated;
drop trigger if exists work_orders_official_link on public.work_orders;
create trigger work_orders_official_link after insert on public.work_orders for each row execute function public.official_work_order_link();

-- 9. Enterprise deliveries and acceptance -------------------------------------------------------------------------------
create table if not exists public.enterprise_deliveries (
 id uuid primary key default gen_random_uuid(),
 project_id uuid not null references public.official_projects(id) on delete restrict,
 milestone_id uuid not null references public.official_project_milestones(id) on delete restrict,
 package_id uuid not null unique references public.dataset_packages(id) on delete restrict,
 organization_id uuid not null references public.organizations(id) on delete restrict,
 manifest_sha256 text not null check(manifest_sha256 ~ '^[0-9a-f]{64}$'),
 status text not null default 'submitted' check(status in ('submitted','accepted','changes_requested','withdrawn')),
 review_due_at timestamptz not null,
 note text not null default '' check(length(note)<=2000),
 submitted_by uuid not null references public.profiles(id),
 submitted_at timestamptz not null default now(),
 decided_by uuid references public.profiles(id),
 decided_at timestamptz,
 decision_notes text check(decision_notes is null or length(decision_notes)<=4000),
 criteria_results jsonb check(criteria_results is null or jsonb_typeof(criteria_results)='array'),
 withdraw_reason text check(withdraw_reason is null or length(trim(withdraw_reason)) between 5 and 1000),
 updated_at timestamptz not null default now(),
 check(review_due_at>submitted_at),
 check((status in ('accepted','changes_requested'))=(decided_at is not null and decided_by is not null)),
 check(status<>'changes_requested' or length(trim(coalesce(decision_notes,'')))>=10),
 check((status='withdrawn')=(withdraw_reason is not null))
);
create unique index if not exists enterprise_deliveries_open_uq on public.enterprise_deliveries(milestone_id) where status='submitted';
create index if not exists enterprise_deliveries_project_idx on public.enterprise_deliveries(project_id,submitted_at desc);

create or replace function public.enterprise_delivery_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare p record; m record; k record;
begin
 if tg_op='DELETE' then raise exception 'enterprise deliveries are kept for audit' using errcode='55000'; end if;
 if tg_op='INSERT' then
   select * into p from public.official_projects where id=new.project_id;
   select * into m from public.official_project_milestones where id=new.milestone_id;
   select dp.*,l.official_project_id into k from public.dataset_packages dp join public.project_listings l on l.id=dp.project_id where dp.id=new.package_id;
   if m is null or m.project_id<>p.id then raise exception 'deliveries target a milestone gate of the project' using errcode='23514'; end if;
   if k is null or k.official_project_id is distinct from p.id or k.organization_id<>p.operating_organization_id then
     raise exception 'deliveries contain a dataset package produced for this Official Project' using errcode='23514';
   end if;
   if k.status<>'delivered' or k.manifest_sha256 is distinct from new.manifest_sha256 then
     raise exception 'only a validated, delivered package with an unchanged manifest can be submitted' using errcode='23514';
   end if;
   if m.status<>'ready_for_review' then raise exception 'submit a delivery when the milestone gate is ready for review' using errcode='23514'; end if;
   if new.organization_id<>p.organization_id then raise exception 'deliveries go to the contracting enterprise' using errcode='23514'; end if;
   if new.status<>'submitted' then raise exception 'deliveries start submitted' using errcode='23514'; end if;
   return new;
 end if;
 if row(new.id,new.project_id,new.milestone_id,new.package_id,new.organization_id,new.manifest_sha256,new.review_due_at,new.note,new.submitted_by,new.submitted_at)
    is distinct from row(old.id,old.project_id,old.milestone_id,old.package_id,old.organization_id,old.manifest_sha256,old.review_due_at,old.note,old.submitted_by,old.submitted_at) then
   raise exception 'submitted deliveries are immutable' using errcode='55000';
 end if;
 if old.status<>'submitted' and row(new.*) is distinct from row(old.*) then raise exception 'decided deliveries are final' using errcode='55000'; end if;
 if new.status<>old.status and not (old.status='submitted' and new.status in ('accepted','changes_requested','withdrawn')) then
   raise exception 'invalid delivery transition % -> %',old.status,new.status using errcode='23514';
 end if;
 new.updated_at:=now();
 return new;
end $$;
revoke all on function public.enterprise_delivery_guard() from public,anon,authenticated;
drop trigger if exists enterprise_deliveries_guard on public.enterprise_deliveries;
create trigger enterprise_deliveries_guard before insert or update or delete on public.enterprise_deliveries for each row execute function public.enterprise_delivery_guard();

-- Packages of production listings are accepted by the enterprise only (through the delivery decision), never internally.
create or replace function public.package_acceptance_official_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_official uuid; v_ent uuid;
begin
 select l.official_project_id into v_official from public.dataset_packages dp join public.project_listings l on l.id=dp.project_id where dp.id=new.package_id;
 if v_official is null then return new; end if;
 select organization_id into v_ent from public.official_projects where id=v_official;
 if new.organization_id<>v_ent or not exists(select 1 from public.enterprise_deliveries d where d.package_id=new.package_id and d.status='submitted') then
   raise exception 'Official Project packages are accepted by the enterprise through a submitted delivery' using errcode='42501';
 end if;
 return new;
end $$;
revoke all on function public.package_acceptance_official_guard() from public,anon,authenticated;
drop trigger if exists package_acceptances_official_guard on public.package_acceptances;
create trigger package_acceptances_official_guard before insert on public.package_acceptances for each row execute function public.package_acceptance_official_guard();

-- Milestone gates: 'accepted' only through an accepted enterprise delivery (replaces the Phase 15 guard).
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
 if old.status='accepted' and row(new.*) is distinct from row(old.*) then raise exception 'accepted milestone gates are final' using errcode='55000'; end if;
 if new.status<>old.status and not (
   (old.status='planned' and new.status in ('in_progress','blocked')) or
   (old.status='in_progress' and new.status in ('ready_for_review','blocked')) or
   (old.status='blocked' and new.status in ('in_progress')) or
   (old.status='ready_for_review' and new.status in ('in_progress','blocked','accepted'))) then
   raise exception 'invalid milestone gate transition % -> %',old.status,new.status using errcode='23514';
 end if;
 if new.status='accepted' and not exists(select 1 from public.enterprise_deliveries d where d.milestone_id=new.id and d.status='accepted') then
   raise exception 'milestone gates are accepted by the enterprise through an accepted delivery' using errcode='23514';
 end if;
 if new.status in ('in_progress','blocked') and old.status='ready_for_review'
    and exists(select 1 from public.enterprise_deliveries d where d.milestone_id=new.id and d.status='submitted') then
   raise exception 'withdraw the submitted delivery before reopening the gate' using errcode='23514';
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

-- 10. Recognised managed-service revenue (invoice settled amount not drawn into production, on enterprise acceptance) -----
create table if not exists public.official_revenue_recognitions (
 id uuid primary key default gen_random_uuid(),
 invoice_id uuid not null unique references public.enterprise_invoices(id) on delete restrict,
 project_id uuid not null references public.official_projects(id) on delete restrict,
 delivery_id uuid not null references public.enterprise_deliveries(id) on delete restrict,
 currency char(3) not null check(currency in ('USD','IDR')),
 invoice_total_minor bigint not null check(invoice_total_minor>0),
 production_funded_minor bigint not null check(production_funded_minor>=0),
 revenue_minor bigint not null check(revenue_minor>=0),
 ledger_transaction_id uuid references public.ledger_transactions(id) on delete restrict,
 created_at timestamptz not null default now(),
 check(revenue_minor=invoice_total_minor-production_funded_minor)
);
drop trigger if exists official_revenue_immutable on public.official_revenue_recognitions;
create trigger official_revenue_immutable before update or delete on public.official_revenue_recognitions for each row execute function public.production_reject_mutation();

-- Idempotent: recognises an invoice once it is paid AND its milestone is accepted (whichever happens last).
create or replace function public.official_recognize_invoice(p_invoice_id uuid) returns uuid language plpgsql security definer set search_path=pg_catalog,public as $$
declare i record; d record; v_funded bigint; v_id uuid; v_tx uuid;
begin
 select * into i from public.enterprise_invoices where id=p_invoice_id for update;
 if i is null or i.status<>'paid' then return null; end if;
 select id into v_id from public.official_revenue_recognitions where invoice_id=i.id;
 if v_id is not null then return v_id; end if;
 select * into d from public.enterprise_deliveries where milestone_id=i.milestone_id and status='accepted' order by decided_at desc limit 1;
 if d is null then return null; end if;
 select coalesce(sum(case when kind='funding' then amount_minor else -amount_minor end),0) into v_funded from public.official_production_fundings where invoice_id=i.id;
 if i.total_minor-v_funded>0 then
   v_tx:=public.post_ledger_transaction(i.region,i.currency,'managed_service_revenue','enterprise_invoice',i.id,'enterprise_invoice:'||i.id||':revenue',
     'managed service revenue on accepted milestone '||i.number,
     jsonb_build_array(
       jsonb_build_object('owner_type','organization','owner_id',i.organization_id,'account_type','enterprise_prepaid','direction','debit','amount_minor',i.total_minor-v_funded),
       jsonb_build_object('owner_type','platform','owner_id','','account_type','platform_managed_service_revenue','direction','credit','amount_minor',i.total_minor-v_funded)));
 end if;
 insert into public.official_revenue_recognitions(invoice_id,project_id,delivery_id,currency,invoice_total_minor,production_funded_minor,revenue_minor,ledger_transaction_id)
   values(i.id,i.project_id,d.id,i.currency,i.total_minor,v_funded,i.total_minor-v_funded,v_tx) returning id into v_id;
 return v_id;
end $$;
revoke all on function public.official_recognize_invoice(uuid) from public,anon,authenticated;
grant execute on function public.official_recognize_invoice(uuid) to egvox_api,egvox_payments;

-- Settlement of an enterprise invoice payment (provider webhook path, egvox_payments role). Idempotent.
create or replace function public.settle_enterprise_invoice(p_payment_order_id uuid) returns text language plpgsql security definer set search_path=pg_catalog,public as $$
declare o record; i record;
begin
 select * into o from public.payment_orders where id=p_payment_order_id;
 if o is null or o.purpose<>'enterprise_invoice' or o.status<>'settled' then raise exception 'not a settled invoice payment' using errcode='23514'; end if;
 select * into i from public.enterprise_invoices where id=o.enterprise_invoice_id for update;
 if i.status='paid' then return 'already_paid'; end if;
 if i.status<>'issued' then return 'invoice_not_payable'; end if;
 perform public.post_ledger_transaction(o.region,o.currency,'enterprise_invoice_settled','payment_order',o.id,'enterprise_invoice:'||i.id||':settled',
   o.provider||' settlement '||o.provider_order_id||' for '||i.number,
   jsonb_build_array(
     jsonb_build_object('owner_type','platform','owner_id','','account_type','provider_clearing','direction','debit','amount_minor',o.amount_minor),
     jsonb_build_object('owner_type','organization','owner_id',i.organization_id,'account_type','enterprise_prepaid','direction','credit','amount_minor',o.amount_minor)));
 update public.enterprise_invoices set status='paid',paid_at=now(),payment_order_id=o.id where id=i.id;
 perform public.official_recognize_invoice(i.id);
 return 'paid';
end $$;
revoke all on function public.settle_enterprise_invoice(uuid) from public,anon,authenticated;
grant execute on function public.settle_enterprise_invoice(uuid) to egvox_payments;

-- Enterprise delivery decision (enterprise owner): records the package acceptance, moves the package and milestone gate,
-- and recognises revenue for a paid invoice. Atomic; authorization checked inside.
create or replace function public.official_decide_delivery(p_delivery_id uuid,p_decision text,p_criteria jsonb,p_notes text) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public as $$
declare d record; k record; v_acc uuid; v_inv uuid; v_rec uuid;
begin
 select * into d from public.enterprise_deliveries where id=p_delivery_id for update;
 if d is null then raise exception 'delivery not found' using errcode='P0002'; end if;
 if auth.uid() is null or not public.has_permission('enterprise.delivery.accept',d.organization_id) then
   raise exception 'only an enterprise owner of the contracting organization decides deliveries' using errcode='42501';
 end if;
 if d.status<>'submitted' then raise exception 'this delivery was already decided or withdrawn' using errcode='23514'; end if;
 if p_decision not in ('accepted','changes_requested') then raise exception 'unsupported decision' using errcode='22023'; end if;
 select * into k from public.dataset_packages where id=d.package_id for update;
 if k.status<>'delivered' or k.manifest_sha256<>d.manifest_sha256 then raise exception 'the package changed after submission' using errcode='23514'; end if;
 insert into public.package_acceptances(package_id,organization_id,decision,criteria_results,notes,manifest_sha256,decided_by)
   values(d.package_id,d.organization_id,p_decision,p_criteria,coalesce(p_notes,''),d.manifest_sha256,auth.uid()) returning id into v_acc;
 update public.dataset_packages set status=p_decision where id=d.package_id;
 update public.enterprise_deliveries set status=p_decision,decided_by=auth.uid(),decided_at=now(),decision_notes=nullif(trim(coalesce(p_notes,'')),''),
   criteria_results=p_criteria where id=d.id;
 if p_decision='accepted' then
   update public.official_project_milestones set status='accepted',status_reason=null where id=d.milestone_id;
   select id into v_inv from public.enterprise_invoices where milestone_id=d.milestone_id and status<>'void';
   if v_inv is not null then v_rec:=public.official_recognize_invoice(v_inv); end if;
 else
   update public.official_project_milestones set status='in_progress',status_reason=left('Enterprise requested changes: '||trim(p_notes),1000) where id=d.milestone_id;
 end if;
 insert into public.official_project_events(project_id,actor_user_id,action,target_type,target_id,metadata)
   values(d.project_id,auth.uid(),'official.delivery.'||p_decision,'delivery',d.id::text,jsonb_build_object('package_id',d.package_id,'manifest_sha256',d.manifest_sha256));
 return jsonb_build_object('delivery_id',d.id,'status',p_decision,'acceptance_id',v_acc,'invoice_id',v_inv,'revenue_recognition_id',v_rec);
end $$;
revoke all on function public.official_decide_delivery(uuid,text,jsonb,text) from public,anon,authenticated;
grant execute on function public.official_decide_delivery(uuid,text,jsonb,text) to egvox_api;

-- 11. Delivered packages: enterprise visibility and enterprise-issued download grants (replaces Phase 13 helpers) --------
create or replace function public.dataset_package_visible(p_package_id uuid) returns boolean language sql stable security definer
set search_path=pg_catalog,public as $$
 select exists(select 1 from public.dataset_packages p where p.id=p_package_id and (
   public.has_permission('vendor.delivery.manage',p.organization_id) or public.has_permission('vendor.delivery.accept',p.organization_id)
   or public.has_permission('vendor.work_order.read',p.organization_id) or public.has_permission('delivery.operations.manage',null)
   or exists(select 1 from public.delivery_grants g where g.package_id=p.id and g.grantee_user_id=auth.uid())
   or exists(select 1 from public.enterprise_deliveries d where d.package_id=p.id and d.status in ('submitted','accepted','changes_requested')
      and public.has_permission('enterprise.project.read',d.organization_id))))
$$;
-- Package file inventory for any package viewer; Work Order codes only for the producing organization and operations.
create or replace function public.dataset_package_files_view(p_package_id uuid) returns jsonb language plpgsql stable security definer
set search_path=pg_catalog,public as $$
declare v_org uuid; v_internal boolean;
begin
 if not public.dataset_package_visible(p_package_id) then return null; end if;
 select organization_id into v_org from public.dataset_packages where id=p_package_id;
 v_internal:=public.has_permission('vendor.delivery.manage',v_org) or public.has_permission('vendor.delivery.accept',v_org)
   or public.has_permission('vendor.work_order.read',v_org) or public.has_permission('delivery.operations.manage',null);
 return coalesce((select jsonb_agg(jsonb_build_object('id',f.id,'media_version_id',f.media_version_id,'file_name',f.file_name,'sha256',f.sha256,
     'size_bytes',f.size_bytes,'mime_type',f.mime_type,'duration_ms',f.duration_ms,'width',f.width,'height',f.height,
     'annotation_task_count',f.annotation_task_count,'work_order_code',case when v_internal then w.code end,'rights_status',d.status) order by f.file_name)
   from public.dataset_package_files f join public.work_orders w on w.id=f.work_order_id join public.media_rights_declarations d on d.id=f.rights_declaration_id
   where f.package_id=p_package_id),'[]'::jsonb);
end $$;
-- Server-side download check inputs (storage key never leaves the API).
create or replace function public.dataset_package_file_access(p_package_id uuid,p_file_id uuid) returns jsonb language sql stable security definer
set search_path=pg_catalog,public as $$
 select jsonb_build_object('media_version_id',f.media_version_id,'file_name',f.file_name,'rights_status',d.status,'object_key',v.object_key,'media_status',v.status)
 from public.dataset_package_files f join public.media_rights_declarations d on d.id=f.rights_declaration_id join public.media_file_versions v on v.id=f.media_version_id
 where f.id=p_file_id and f.package_id=p_package_id and public.dataset_package_visible(p_package_id)
$$;
revoke all on function public.dataset_package_files_view(uuid),public.dataset_package_file_access(uuid,uuid) from public,anon,authenticated;
grant execute on function public.dataset_package_files_view(uuid),public.dataset_package_file_access(uuid,uuid) to egvox_api;

create or replace function public.enterprise_delivery_grantable(p_package_id uuid) returns boolean language sql stable security definer
set search_path=pg_catalog,public as $$
 select exists(select 1 from public.enterprise_deliveries d where d.package_id=p_package_id and d.status in ('submitted','accepted')
   and public.has_permission('enterprise.delivery.accept',d.organization_id))
$$;
revoke all on function public.enterprise_delivery_grantable(uuid) from public,anon,authenticated;
grant execute on function public.enterprise_delivery_grantable(uuid) to egvox_api;

create or replace function public.delivery_grant_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare p record;
begin
 if tg_op='DELETE' then raise exception 'delivery grants are immutable' using errcode='55000'; end if;
 select * into p from public.dataset_packages where id=new.package_id;
 if tg_op='INSERT' then
   if p.status not in ('delivered','accepted','changes_requested') then raise exception 'grants are issued for delivered packages' using errcode='23514'; end if;
   if not exists(select 1 from public.organization_members m where m.user_id=new.grantee_user_id and m.organization_id=p.organization_id and m.status='active')
      and not exists(select 1 from public.enterprise_deliveries d join public.organization_members m on m.organization_id=d.organization_id
        where d.package_id=new.package_id and d.status in ('submitted','accepted') and m.user_id=new.grantee_user_id and m.status='active') then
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

drop policy if exists delivery_grants_enterprise_read on public.delivery_grants;
create policy delivery_grants_enterprise_read on public.delivery_grants for select to egvox_api using (public.enterprise_delivery_grantable(package_id));
drop policy if exists delivery_grants_enterprise_insert on public.delivery_grants;
create policy delivery_grants_enterprise_insert on public.delivery_grants for insert to egvox_api
 with check (granted_by=auth.uid() and public.enterprise_delivery_grantable(package_id));
drop policy if exists delivery_grants_enterprise_update on public.delivery_grants;
create policy delivery_grants_enterprise_update on public.delivery_grants for update to egvox_api
 using (public.enterprise_delivery_grantable(package_id)) with check (public.enterprise_delivery_grantable(package_id));

-- Packages under an open or accepted enterprise delivery cannot be canceled or superseded.
create or replace function public.dataset_package_official_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if new.status<>old.status and new.status in ('canceled','superseded')
    and exists(select 1 from public.enterprise_deliveries d where d.package_id=new.id and d.status in ('submitted','accepted')) then
   raise exception 'this package is under enterprise review or accepted' using errcode='23514';
 end if;
 return new;
end $$;
revoke all on function public.dataset_package_official_guard() from public,anon,authenticated;
drop trigger if exists dataset_packages_official_guard on public.dataset_packages;
create trigger dataset_packages_official_guard before update on public.dataset_packages for each row execute function public.dataset_package_official_guard();

-- 12. Operations log targets ----------------------------------------------------------------------------------------------
alter table public.official_project_events drop constraint if exists official_project_events_target_type_check;
alter table public.official_project_events add constraint official_project_events_target_type_check check(target_type in
 ('official_project','work_package','milestone','allocation','invoice','funding','delivery','production_listing','operating_organization'));

-- 13. Progress (enterprise-safe aggregates) and reconciliation helpers ----------------------------------------------------
create or replace function public.official_production_progress(p_project_id uuid) returns jsonb language plpgsql stable security definer
set search_path=pg_catalog,public as $$
begin
 if not public.official_project_visible(p_project_id) then return null; end if;
 return jsonb_build_object(
  'production_listings',(select count(*) from public.project_listings l where l.official_project_id=p_project_id),
  'engagements',(select jsonb_build_object('total',count(*),'active',count(*) filter(where w.status='active'))
     from public.official_engagements e join public.work_orders w on w.id=e.work_order_id where e.project_id=p_project_id),
  'collection',(select jsonb_build_object('accepted_items',coalesce(sum(a.accepted_count) filter(where a.direction<>'reversal'),0)
       -coalesce(sum(cardinality(a.reversed_item_ids)),0),'rework_items',coalesce(sum(a.rework_count),0),'rejected_items',coalesce(sum(a.rejected_count),0))
     from public.acceptance_records a join public.official_engagements e on e.work_order_id=a.work_order_id where e.project_id=p_project_id),
  'qa_reviews',(select jsonb_build_object('open',count(*) filter(where q.status in ('submitted','in_review')),'finalized',count(*) filter(where q.status='finalized'))
     from public.qa_reviews q join public.official_engagements e on e.work_order_id=q.work_order_id where e.project_id=p_project_id),
  'annotation',(select jsonb_build_object('tasks',count(t.*),'accepted',count(aa.*))
     from public.annotation_tasks t join public.project_listings l on l.id=t.project_id left join public.annotation_acceptances aa on aa.task_id=t.id
     where l.official_project_id=p_project_id),
  'packages',(select coalesce(jsonb_object_agg(s,n),'{}'::jsonb) from (select dp.status s,count(*) n from public.dataset_packages dp
     join public.project_listings l on l.id=dp.project_id where l.official_project_id=p_project_id group by dp.status) x),
  'deliveries',(select coalesce(jsonb_object_agg(s,n),'{}'::jsonb) from (select status s,count(*) n from public.enterprise_deliveries
     where project_id=p_project_id group by status) y));
end $$;

create or replace function public.official_production_reconciliation(p_project_id uuid) returns jsonb language plpgsql stable security definer
set search_path=pg_catalog,public as $$
declare p record; v_invoices jsonb; v_inv bigint; v_paid bigint; v_ledger_paid bigint; v_funded bigint; v_released bigint; v_reserved bigint;
  v_committed bigint; v_revenue bigint; v_prepaid bigint; v_open_orders bigint; v_flags jsonb:='[]'::jsonb;
begin
 if not (public.has_permission('official_project.read',null) or public.has_permission('official_project.manage',null)
         or public.has_permission('finance.payments.read',null)) then return null; end if;
 select * into p from public.official_projects where id=p_project_id;
 if p is null then return null; end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',i.id,'number',i.number,'milestone_sequence',m.sequence,'total_minor',i.total_minor,'status',i.status,
     'due_date',i.due_date,'paid_at',i.paid_at,'payment_status',o.status,'provider',o.provider,'provider_payment_ref',o.provider_payment_ref,
     'funded_minor',coalesce((select sum(case when f.kind='funding' then f.amount_minor else -f.amount_minor end) from public.official_production_fundings f where f.invoice_id=i.id),0),
     'revenue_minor',(select r.revenue_minor from public.official_revenue_recognitions r where r.invoice_id=i.id),
     'overdue',(i.status='issued' and i.due_date<current_date)) order by m.sequence),'[]'::jsonb)
   into v_invoices from public.enterprise_invoices i join public.official_project_milestones m on m.id=i.milestone_id
   left join public.payment_orders o on o.id=i.payment_order_id where i.project_id=p_project_id;
 select coalesce(sum(total_minor) filter(where status<>'void'),0),coalesce(sum(total_minor) filter(where status='paid'),0)
   into v_inv,v_paid from public.enterprise_invoices where project_id=p_project_id;
 select coalesce(sum(e.amount_minor),0) into v_ledger_paid from public.ledger_transactions t join public.ledger_entries e on e.transaction_id=t.id
   join public.ledger_accounts a on a.id=e.account_id join public.payment_orders o on o.id=t.reference_id
   join public.enterprise_invoices i on i.id=o.enterprise_invoice_id
   where t.kind='enterprise_invoice_settled' and a.account_type='enterprise_prepaid' and e.direction='credit' and i.project_id=p_project_id;
 select coalesce(sum(amount_minor) filter(where kind='funding'),0),coalesce(sum(amount_minor) filter(where kind='release'),0)
   into v_funded,v_released from public.official_production_fundings where project_id=p_project_id;
 select coalesce(sum(r.amount_minor) filter(where r.status in ('reserved','authorized')),0),coalesce(sum(r.amount_minor) filter(where r.status='committed'),0)
   into v_reserved,v_committed from public.fund_reservations r join public.offers o on o.id=r.offer_id join public.project_listings l on l.id=o.project_id
   where l.official_project_id=p_project_id;
 select coalesce(sum(revenue_minor),0) into v_revenue from public.official_revenue_recognitions where project_id=p_project_id;
 select count(*) into v_open_orders from public.payment_orders o join public.enterprise_invoices i on i.id=o.enterprise_invoice_id
   where i.project_id=p_project_id and o.status in ('created','pending_provider');
 v_prepaid:=v_paid-(v_funded-v_released)-v_revenue;
 if v_ledger_paid<>v_paid then v_flags:=v_flags||jsonb_build_array('ledger_settlement_mismatch'); end if;
 if v_funded-v_released>v_paid then v_flags:=v_flags||jsonb_build_array('funding_exceeds_settled'); end if;
 if v_reserved+v_committed>v_funded-v_released then v_flags:=v_flags||jsonb_build_array('commitments_exceed_funding'); end if;
 if v_inv>p.budget_minor then v_flags:=v_flags||jsonb_build_array('invoiced_exceeds_contract'); end if;
 if v_prepaid<0 then v_flags:=v_flags||jsonb_build_array('negative_prepaid'); end if;
 return jsonb_build_object('project_id',p.id,'code',p.code,'currency',p.currency,'contract_total_minor',p.budget_minor,'planned_cost_minor',p.planned_cost_minor,
  'invoiced_minor',v_inv,'paid_minor',v_paid,'ledger_settled_minor',v_ledger_paid,'pending_payment_orders',v_open_orders,
  'funded_minor',v_funded,'released_minor',v_released,'funded_net_minor',v_funded-v_released,'reserved_minor',v_reserved,'committed_minor',v_committed,
  'unreserved_funding_minor',(v_funded-v_released)-v_reserved-v_committed,'revenue_recognized_minor',v_revenue,'prepaid_unallocated_minor',v_prepaid,
  'uninvoiced_minor',p.budget_minor-v_inv,'invoices',v_invoices,'flags',v_flags,'balanced',jsonb_array_length(v_flags)=0);
end $$;
-- Production listings and engagements of a project for platform operations (work order codes, roles and public handles).
create or replace function public.official_production_links(p_project_id uuid) returns jsonb language plpgsql stable security definer
set search_path=pg_catalog,public as $$
begin
 if not (public.has_permission('official_project.read',null) or public.has_permission('official_project.manage',null)) then return null; end if;
 return jsonb_build_object(
  'listings',coalesce((select jsonb_agg(jsonb_build_object('id',l.id,'slug',l.slug,'title',l.title,'status',l.status,'published_at',l.published_at) order by l.created_at)
     from public.project_listings l where l.official_project_id=p_project_id),'[]'::jsonb),
  'engagements',coalesce((select jsonb_agg(jsonb_build_object('id',e.id,'work_order_code',w.code,'work_order_status',w.status,'role_id',a.role_id,
       'public_handle',fp.public_handle,'work_package_code',wp.code,'created_at',e.created_at) order by e.created_at)
     from public.official_engagements e join public.work_orders w on w.id=e.work_order_id join public.workforce_allocations a on a.id=e.allocation_id
     join public.official_project_work_packages wp on wp.id=a.work_package_id left join public.freelancer_profiles fp on fp.user_id=a.freelancer_user_id
     where e.project_id=p_project_id),'[]'::jsonb));
end $$;
revoke all on function public.official_production_links(uuid) from public,anon,authenticated;
grant execute on function public.official_production_links(uuid) to egvox_api;

create or replace function public.official_production_recipients(p_project_id uuid) returns jsonb language plpgsql stable security definer
set search_path=pg_catalog,public as $$
declare p record;
begin
 if not public.official_project_visible(p_project_id) then return null; end if;
 select * into p from public.official_projects where id=p_project_id;
 return jsonb_build_object(
  'enterprise_owners',coalesce((select jsonb_agg(m.user_id) from public.organization_members m where m.organization_id=p.organization_id
     and m.status='active' and m.role_id='enterprise_owner'),'[]'::jsonb),
  'project_team',jsonb_build_array(p.project_manager_user_id,p.data_operations_user_id),
  'operating_delivery',coalesce((select jsonb_agg(m.user_id) from public.organization_members m where m.organization_id=p.operating_organization_id
     and m.status='active' and m.role_id in ('vendor_owner','vendor_admin','vendor_project_manager')),'[]'::jsonb),
  'finance',coalesce((select jsonb_agg(distinct u.user_id) from public.user_role_assignments u where u.organization_id is null and u.status='active'
     and u.role_id='finance_operator'),'[]'::jsonb));
end $$;
revoke all on function public.official_production_progress(uuid),public.official_production_reconciliation(uuid),public.official_production_recipients(uuid)
 from public,anon,authenticated;
grant execute on function public.official_production_progress(uuid),public.official_production_reconciliation(uuid),public.official_production_recipients(uuid)
 to egvox_api;

-- 14. Row level security ----------------------------------------------------------------------------------------------------
alter table public.official_operating_organizations enable row level security;
alter table public.enterprise_invoices enable row level security;
alter table public.enterprise_invoice_sequences enable row level security;
alter table public.official_production_fundings enable row level security;
alter table public.official_engagements enable row level security;
alter table public.enterprise_deliveries enable row level security;
alter table public.official_revenue_recognitions enable row level security;

drop policy if exists official_operating_orgs_read on public.official_operating_organizations;
create policy official_operating_orgs_read on public.official_operating_organizations for select to egvox_api using (
 public.has_permission('official.operating_org.manage',null) or public.has_permission('official_project.manage',null)
 or public.has_permission('official_project.read',null) or public.has_permission('finance.payments.read',null));
drop policy if exists official_operating_orgs_insert on public.official_operating_organizations;
create policy official_operating_orgs_insert on public.official_operating_organizations for insert to egvox_api
 with check (designated_by=auth.uid() and public.has_permission('official.operating_org.manage',null));
drop policy if exists official_operating_orgs_update on public.official_operating_organizations;
create policy official_operating_orgs_update on public.official_operating_organizations for update to egvox_api
 using (public.has_permission('official.operating_org.manage',null)) with check (public.has_permission('official.operating_org.manage',null));

drop policy if exists enterprise_invoices_read on public.enterprise_invoices;
create policy enterprise_invoices_read on public.enterprise_invoices for select to egvox_api using (
 public.has_permission('enterprise.invoice.manage',null) or public.has_permission('official_project.read',null)
 or public.has_permission('finance.payments.read',null) or public.has_permission('enterprise.project.read',organization_id));
drop policy if exists enterprise_invoices_insert on public.enterprise_invoices;
create policy enterprise_invoices_insert on public.enterprise_invoices for insert to egvox_api
 with check (issued_by=auth.uid() and public.has_permission('enterprise.invoice.manage',null));
drop policy if exists enterprise_invoices_update on public.enterprise_invoices;
create policy enterprise_invoices_update on public.enterprise_invoices for update to egvox_api
 using (public.has_permission('enterprise.invoice.manage',null)) with check (public.has_permission('enterprise.invoice.manage',null) and status in ('issued','void'));
drop policy if exists enterprise_invoices_payments on public.enterprise_invoices;
create policy enterprise_invoices_payments on public.enterprise_invoices for select to egvox_payments using (true);

drop policy if exists official_fundings_read on public.official_production_fundings;
create policy official_fundings_read on public.official_production_fundings for select to egvox_api using (
 public.has_permission('official.production.fund',null) or public.has_permission('official_project.read',null)
 or public.has_permission('official_project.manage',null) or public.has_permission('finance.payments.read',null));
drop policy if exists official_fundings_insert on public.official_production_fundings;
create policy official_fundings_insert on public.official_production_fundings for insert to egvox_api
 with check (created_by=auth.uid() and public.has_permission('official.production.fund',null));

drop policy if exists official_engagements_read on public.official_engagements;
create policy official_engagements_read on public.official_engagements for select to egvox_api using (
 public.has_permission('official_project.read',null) or public.has_permission('official_project.manage',null)
 or exists(select 1 from public.work_orders w where w.id=work_order_id and w.freelancer_user_id=auth.uid()));

drop policy if exists enterprise_deliveries_read on public.enterprise_deliveries;
create policy enterprise_deliveries_read on public.enterprise_deliveries for select to egvox_api using (
 public.has_permission('official_project.manage',null) or public.has_permission('official_project.read',null)
 or public.has_permission('enterprise.project.read',organization_id)
 or exists(select 1 from public.official_projects p where p.id=project_id and public.has_permission('vendor.delivery.manage',p.operating_organization_id)));
-- The operating organization's delivery team submits; it or the platform project manager can withdraw an open submission.
drop policy if exists enterprise_deliveries_insert on public.enterprise_deliveries;
create policy enterprise_deliveries_insert on public.enterprise_deliveries for insert to egvox_api with check (submitted_by=auth.uid()
 and exists(select 1 from public.official_projects p where p.id=project_id and public.has_permission('vendor.delivery.manage',p.operating_organization_id)));
drop policy if exists enterprise_deliveries_update on public.enterprise_deliveries;
create policy enterprise_deliveries_update on public.enterprise_deliveries for update to egvox_api
 using (public.has_permission('official_project.manage',null)
   or exists(select 1 from public.official_projects p where p.id=project_id and public.has_permission('vendor.delivery.manage',p.operating_organization_id)))
 with check (status in ('submitted','withdrawn') and (public.has_permission('official_project.manage',null)
   or exists(select 1 from public.official_projects p where p.id=project_id and public.has_permission('vendor.delivery.manage',p.operating_organization_id))));

-- Enterprise invoice payments: enterprise owners create their billing profile and invoice payment orders; members read them.
drop policy if exists billing_profiles_enterprise_read on public.billing_profiles;
create policy billing_profiles_enterprise_read on public.billing_profiles for select to egvox_api using (public.has_permission('enterprise.invoice.pay',organization_id));
drop policy if exists billing_profiles_enterprise_insert on public.billing_profiles;
create policy billing_profiles_enterprise_insert on public.billing_profiles for insert to egvox_api
 with check (created_by=auth.uid() and public.has_permission('enterprise.invoice.pay',organization_id));
drop policy if exists payment_orders_enterprise_read on public.payment_orders;
create policy payment_orders_enterprise_read on public.payment_orders for select to egvox_api
 using (purpose='enterprise_invoice' and (public.has_permission('enterprise.project.read',organization_id) or public.has_permission('enterprise.invoice.manage',null)));
drop policy if exists payment_orders_enterprise_insert on public.payment_orders;
create policy payment_orders_enterprise_insert on public.payment_orders for insert to egvox_api
 with check (created_by=auth.uid() and status='created' and purpose='enterprise_invoice' and public.has_permission('enterprise.invoice.pay',organization_id));
drop policy if exists payment_orders_enterprise_update on public.payment_orders;
create policy payment_orders_enterprise_update on public.payment_orders for update to egvox_api
 using (purpose='enterprise_invoice' and public.has_permission('enterprise.invoice.pay',organization_id))
 with check (purpose='enterprise_invoice' and status in ('created','pending_provider','failed') and public.has_permission('enterprise.invoice.pay',organization_id));

drop policy if exists official_revenue_read on public.official_revenue_recognitions;
create policy official_revenue_read on public.official_revenue_recognitions for select to egvox_api using (
 public.has_permission('official_project.read',null) or public.has_permission('official_project.manage',null) or public.has_permission('finance.payments.read',null));

-- The server roles keep table privileges through the default grants of earlier phases; browser roles have none.
revoke all on public.official_operating_organizations,public.enterprise_invoices,public.enterprise_invoice_sequences,public.official_production_fundings,
 public.official_engagements,public.enterprise_deliveries,public.official_revenue_recognitions from anon,authenticated;
revoke all on public.official_operating_organizations,public.enterprise_invoices,public.enterprise_invoice_sequences,public.official_production_fundings,
 public.official_engagements,public.enterprise_deliveries,public.official_revenue_recognitions from egvox_api;
grant select,insert,update on public.official_operating_organizations,public.enterprise_invoices,public.enterprise_deliveries to egvox_api;
grant select,insert on public.official_production_fundings to egvox_api;
grant select on public.official_engagements,public.official_revenue_recognitions to egvox_api;
grant select on public.enterprise_invoices to egvox_payments;

commit;
