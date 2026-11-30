-- EgvoX Phase 08: regional payment services (International = Stripe/USD, Indonesia = Midtrans/IDR), provider events,
-- append-only double-entry ledger, invoices, refunds, payout accounts/payouts, reconciliation and the freelancer-borne
-- fee model (ADR-0003). Ordered and idempotent. Settlement happens only from signature-verified provider webhooks.
begin;

-- 0. Dedicated NOLOGIN role for provider webhook processing (no JWT context). Subject to RLS like egvox_worker.
do $$
begin
  if not exists(select 1 from pg_roles where rolname='egvox_payments') then
    create role egvox_payments nologin nosuperuser nocreatedb nocreaterole noinherit noreplication;
  end if;
  if exists(select 1 from pg_roles where rolname='egvox_payments' and (rolcanlogin or rolsuper or rolbypassrls)) then
    raise exception 'egvox_payments must remain NOLOGIN, non-superuser and subject to RLS';
  end if;
end $$;
grant egvox_payments to postgres;
grant usage on schema public to egvox_payments;

-- 1. Permissions ---------------------------------------------------------------------------------------------------
insert into public.permissions(id,description) values
 ('vendor.billing.read','Read own organization recruitment balance, top-ups, invoices and refunds'),
 ('vendor.billing.manage','Create top-ups and refund requests for own organization'),
 ('freelancer.payout.manage','Manage own payout accounts and payout requests'),
 ('finance.payments.read','Read regional payments, provider events, ledgers and reconciliation'),
 ('finance.payments.manage','Run reconciliation and manage refunds and payouts')
on conflict(id) do update set description=excluded.description;
insert into public.role_permissions(role_id,permission_id)
select r.id,p.id from public.roles r cross join public.permissions p
where (r.id in ('vendor_owner','vendor_admin') and p.id in ('vendor.billing.read','vendor.billing.manage'))
   or (r.id='vendor_project_manager' and p.id='vendor.billing.read')
   or (r.id in ('freelancer_contributor','freelancer_annotator','freelancer_qa_specialist') and p.id='freelancer.payout.manage')
   or (r.id in ('super_admin','finance_operator') and p.id in ('finance.payments.read','finance.payments.manage'))
   or (r.id='compliance_officer' and p.id='finance.payments.read')
on conflict do nothing;

-- 2. Region reference (configuration) --------------------------------------------------------------------------------
create table if not exists public.payment_regions (
 region text primary key check(region in ('international','indonesia')),
 provider text not null unique check(provider in ('stripe','midtrans')),
 currency char(3) not null unique check(currency ~ '^[A-Z]{3}$'),
 locale text not null check(locale in ('en','id')),
 invoice_prefix text not null unique check(invoice_prefix ~ '^INV-[A-Z]{2,3}$'),
 min_topup_minor bigint not null check(min_topup_minor > 0),
 max_topup_minor bigint not null check(max_topup_minor > min_topup_minor),
 check((region='international' and provider='stripe' and currency='USD' and locale='en')
    or (region='indonesia' and provider='midtrans' and currency='IDR' and locale='id'))
);
insert into public.payment_regions(region,provider,currency,locale,invoice_prefix,min_topup_minor,max_topup_minor) values
 ('international','stripe','USD','en','INV-INT',1000,100000000),
 ('indonesia','midtrans','IDR','id','INV-ID',5000000,100000000000)
on conflict(region) do nothing;
create or replace function public.reject_phase08_mutation() returns trigger language plpgsql set search_path=pg_catalog,public as $$
begin raise exception '% rows are append-only/immutable; post a compensating record',tg_table_name using errcode='55000'; end; $$;
drop trigger if exists payment_regions_immutable on public.payment_regions;
create trigger payment_regions_immutable before update or delete on public.payment_regions for each row execute function public.reject_phase08_mutation();

-- 3. Billing profiles (server-side region binding) -------------------------------------------------------------------
create table if not exists public.billing_profiles (
 organization_id uuid primary key references public.organizations(id) on delete restrict,
 region text not null references public.payment_regions(region),
 country_code char(2) not null check(country_code ~ '^[A-Z]{2}$'),
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 check((region='indonesia')=(country_code='ID'))
);
create or replace function public.guard_billing_profile_update() returns trigger language plpgsql set search_path=pg_catalog,public as $$
begin
  if new.region<>old.region or new.country_code<>old.country_code or new.organization_id<>old.organization_id then
    raise exception 'billing region is immutable once created' using errcode='55000';
  end if;
  return new;
end; $$;
drop trigger if exists billing_profiles_guard on public.billing_profiles;
create trigger billing_profiles_guard before update on public.billing_profiles for each row execute function public.guard_billing_profile_update();

-- 4. Freelancer-borne fee model on commission policies and offer versions ---------------------------------------------
alter table public.commission_policies
 add column if not exists region text references public.payment_regions(region),
 add column if not exists fee_model text not null default 'legacy_v1' check(fee_model in ('legacy_v1','freelancer_borne_v2')),
 add column if not exists admin_fee_bps integer not null default 0 check(admin_fee_bps between 0 and 2000),
 add column if not exists admin_fee_fixed_minor bigint not null default 0 check(admin_fee_fixed_minor >= 0),
 add column if not exists transaction_fee_bps integer not null default 0 check(transaction_fee_bps between 0 and 2000),
 add column if not exists transaction_fee_fixed_minor bigint not null default 0 check(transaction_fee_fixed_minor >= 0);
alter table public.commission_policies drop constraint if exists commission_policies_v2_rules;
alter table public.commission_policies add constraint commission_policies_v2_rules check(fee_model<>'freelancer_borne_v2' or (
  platform_fee_payer='freelancer' and processing_fee_bps=0 and region is not null
  and ((region='international' and currency='USD') or (region='indonesia' and currency='IDR'))));

alter table public.offer_versions
 add column if not exists admin_fee_minor bigint not null default 0 check(admin_fee_minor >= 0),
 add column if not exists transaction_fee_minor bigint not null default 0 check(transaction_fee_minor >= 0);
alter table public.offer_versions drop constraint if exists offer_versions_check1;
alter table public.offer_versions drop constraint if exists offer_versions_net_balance;
alter table public.offer_versions add constraint offer_versions_net_balance
 check(freelancer_net_minor = freelancer_gross_minor - withholding_minor - admin_fee_minor - transaction_fee_minor
   - case when platform_fee_payer='freelancer' then platform_fee_minor else 0 end);

alter table public.recruitment_eligibility_checks drop constraint if exists recruitment_eligibility_checks_funds_status_check;
alter table public.recruitment_eligibility_checks add constraint recruitment_eligibility_checks_funds_status_check
 check(funds_status in ('not_checked','provider_not_configured','insufficient','sufficient','billing_profile_missing','currency_region_mismatch'));

-- 5. Payment orders (top-ups), provider events, invoices, refunds --------------------------------------------------------
create table if not exists public.payment_orders (
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null references public.billing_profiles(organization_id) on delete restrict,
 region text not null references public.payment_regions(region),
 provider text not null check(provider in ('stripe','midtrans')),
 currency char(3) not null check(currency ~ '^[A-Z]{3}$'),
 amount_minor bigint not null check(amount_minor > 0),
 purpose text not null default 'recruitment_topup' check(purpose='recruitment_topup'),
 status text not null default 'created' check(status in ('created','pending_provider','settled','failed','expired','partially_refunded','refunded')),
 provider_order_id text not null unique check(length(provider_order_id) between 8 and 80),
 provider_session_id text,
 provider_payment_ref text,
 idempotency_key_hash text not null check(idempotency_key_hash ~ '^[a-f0-9]{64}$'),
 failure_reason text check(failure_reason is null or length(failure_reason)<=500),
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 settled_at timestamptz,
 unique(organization_id,idempotency_key_hash),
 check((region='international' and provider='stripe' and currency='USD') or (region='indonesia' and provider='midtrans' and currency='IDR')),
 check(currency<>'IDR' or amount_minor % 100 = 0),
 check((status in ('settled','partially_refunded','refunded'))=(settled_at is not null))
);
create index if not exists payment_orders_org_idx on public.payment_orders(organization_id,created_at desc);

create table if not exists public.provider_events (
 id bigint generated always as identity primary key,
 provider text not null check(provider in ('stripe','midtrans')),
 event_id text not null check(length(event_id) between 3 and 200),
 event_type text not null check(length(event_type) between 2 and 120),
 payload_sha256 text not null check(payload_sha256 ~ '^[a-f0-9]{64}$'),
 summary jsonb not null default '{}'::jsonb check(jsonb_typeof(summary)='object'),
 processing_result text not null check(processing_result in ('processed','ignored','rejected')),
 detail text check(detail is null or length(detail)<=500),
 received_at timestamptz not null default now(),
 unique(provider,event_id)
);
drop trigger if exists provider_events_immutable on public.provider_events;
create trigger provider_events_immutable before update or delete on public.provider_events for each row execute function public.reject_phase08_mutation();

create table if not exists public.invoice_sequences (
 region text not null references public.payment_regions(region),
 year integer not null check(year between 2026 and 2200),
 last_number integer not null default 0 check(last_number >= 0),
 primary key(region,year)
);
create table if not exists public.invoices (
 id uuid primary key default gen_random_uuid(),
 number text not null unique check(number ~ '^INV-(INT|ID)-[0-9]{4}-[0-9]{6}$'),
 region text not null references public.payment_regions(region),
 organization_id uuid not null references public.billing_profiles(organization_id) on delete restrict,
 payment_order_id uuid not null unique references public.payment_orders(id) on delete restrict,
 kind text not null default 'topup_receipt' check(kind='topup_receipt'),
 currency char(3) not null,
 subtotal_minor bigint not null check(subtotal_minor > 0),
 tax_minor bigint not null default 0 check(tax_minor >= 0),
 total_minor bigint not null check(total_minor = subtotal_minor + tax_minor),
 lines jsonb not null check(jsonb_typeof(lines)='array'),
 issued_at timestamptz not null default now()
);
drop trigger if exists invoices_immutable on public.invoices;
create trigger invoices_immutable before update or delete on public.invoices for each row execute function public.reject_phase08_mutation();

create table if not exists public.refunds (
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null references public.billing_profiles(organization_id) on delete restrict,
 payment_order_id uuid not null references public.payment_orders(id) on delete restrict,
 region text not null references public.payment_regions(region),
 provider text not null check(provider in ('stripe','midtrans')),
 currency char(3) not null,
 amount_minor bigint not null check(amount_minor > 0),
 status text not null default 'requested' check(status in ('requested','pending_provider','succeeded','failed')),
 provider_refund_ref text,
 reason text not null check(length(trim(reason)) between 3 and 500),
 failure_reason text,
 idempotency_key_hash text not null unique check(idempotency_key_hash ~ '^[a-f0-9]{64}$'),
 requested_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 check(currency<>'IDR' or amount_minor % 100 = 0)
);

-- 6. Payout accounts and payouts -------------------------------------------------------------------------------------
create table if not exists public.payout_accounts (
 id uuid primary key default gen_random_uuid(),
 freelancer_user_id uuid not null references public.freelancer_profiles(user_id) on delete restrict,
 region text not null references public.payment_regions(region),
 provider text not null check(provider in ('stripe','midtrans')),
 provider_account_ref text not null check(length(provider_account_ref) between 3 and 200),
 status text not null default 'pending' check(status in ('pending','active','disabled')),
 display_hint text not null default '' check(length(display_hint)<=80),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 unique(freelancer_user_id,region),
 check((region='international' and provider='stripe') or (region='indonesia' and provider='midtrans'))
);
create table if not exists public.payouts (
 id uuid primary key default gen_random_uuid(),
 freelancer_user_id uuid not null references public.freelancer_profiles(user_id) on delete restrict,
 payout_account_id uuid not null references public.payout_accounts(id) on delete restrict,
 region text not null references public.payment_regions(region),
 currency char(3) not null,
 amount_minor bigint not null check(amount_minor > 0),
 status text not null default 'requested' check(status in ('requested','pending_provider','paid','failed')),
 provider_payout_ref text,
 failure_reason text,
 idempotency_key_hash text not null unique check(idempotency_key_hash ~ '^[a-f0-9]{64}$'),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now()
);

-- 7. Append-only double-entry ledger --------------------------------------------------------------------------------
create table if not exists public.ledger_accounts (
 id uuid primary key default gen_random_uuid(),
 region text not null references public.payment_regions(region),
 currency char(3) not null check(currency ~ '^[A-Z]{3}$'),
 owner_type text not null check(owner_type in ('organization','freelancer','platform')),
 owner_id uuid,
 account_type text not null check(account_type in ('recruiter_available','recruiter_reserved','recruiter_committed','refund_pending',
   'freelancer_payable','payout_pending','platform_service_fee','platform_admin_fee','platform_transaction_fee','tax_withholding_payable','provider_clearing')),
 normal_side text not null check(normal_side in ('debit','credit')),
 created_at timestamptz not null default now(),
 unique nulls not distinct (region,currency,owner_type,owner_id,account_type),
 check((owner_type='platform')=(owner_id is null)),
 check((account_type='provider_clearing')=(normal_side='debit'))
);
create table if not exists public.ledger_transactions (
 id uuid primary key default gen_random_uuid(),
 region text not null references public.payment_regions(region),
 currency char(3) not null,
 kind text not null check(kind in ('topup_settled','reservation','reservation_release','commitment','refund_requested','refund_succeeded',
   'refund_failed_reversal','payout_requested','payout_paid','payout_failed_reversal','milestone_acceptance','compensation')),
 reference_type text not null check(reference_type in ('payment_order','fund_reservation','offer','refund','payout','work_order','ledger_transaction')),
 reference_id uuid not null,
 idempotency_key text not null unique check(length(idempotency_key) between 8 and 200),
 memo text not null default '' check(length(memo)<=500),
 created_at timestamptz not null default now()
);
create table if not exists public.ledger_entries (
 id bigint generated always as identity primary key,
 transaction_id uuid not null references public.ledger_transactions(id) on delete restrict,
 account_id uuid not null references public.ledger_accounts(id) on delete restrict,
 direction text not null check(direction in ('debit','credit')),
 amount_minor bigint not null check(amount_minor > 0),
 created_at timestamptz not null default now()
);
create index if not exists ledger_entries_account_idx on public.ledger_entries(account_id);
create index if not exists ledger_entries_tx_idx on public.ledger_entries(transaction_id);
drop trigger if exists ledger_transactions_immutable on public.ledger_transactions;
create trigger ledger_transactions_immutable before update or delete on public.ledger_transactions for each row execute function public.reject_phase08_mutation();
drop trigger if exists ledger_entries_immutable on public.ledger_entries;
create trigger ledger_entries_immutable before update or delete on public.ledger_entries for each row execute function public.reject_phase08_mutation();

-- Balanced-transaction check at commit (deferred constraint trigger).
create or replace function public.assert_ledger_balanced() returns trigger language plpgsql set search_path=pg_catalog,public as $$
declare v_debits bigint; v_credits bigint; v_bad int;
begin
  select coalesce(sum(amount_minor) filter(where direction='debit'),0), coalesce(sum(amount_minor) filter(where direction='credit'),0)
    into v_debits,v_credits from public.ledger_entries where transaction_id=new.transaction_id;
  if v_debits<>v_credits or v_debits=0 then raise exception 'ledger transaction % is not balanced',new.transaction_id using errcode='23514'; end if;
  select count(*) into v_bad from public.ledger_entries e join public.ledger_accounts a on a.id=e.account_id
    join public.ledger_transactions t on t.id=e.transaction_id
    where e.transaction_id=new.transaction_id and (a.region<>t.region or a.currency<>t.currency);
  if v_bad>0 then raise exception 'ledger transaction % mixes regions or currencies',new.transaction_id using errcode='23514'; end if;
  return null;
end; $$;
drop trigger if exists ledger_entries_balanced on public.ledger_entries;
create constraint trigger ledger_entries_balanced after insert on public.ledger_entries deferrable initially deferred
 for each row execute function public.assert_ledger_balanced();

create or replace view public.ledger_account_balances with (security_invoker=true) as
select a.id account_id,a.region,a.currency,a.owner_type,a.owner_id,a.account_type,
  coalesce(sum(case when e.direction=a.normal_side then e.amount_minor else -e.amount_minor end),0)::bigint balance_minor
from public.ledger_accounts a left join public.ledger_entries e on e.account_id=a.id
group by a.id;

-- Posting function: the only write path into the ledger. Structural integrity only; business authorization is done by
-- the API before calling. Idempotent by key. Forbids overdrawing credit-normal recruiter/freelancer accounts.
create or replace function public.post_ledger_transaction(p_region text,p_currency text,p_kind text,p_reference_type text,
  p_reference_id uuid,p_idempotency_key text,p_memo text,p_entries jsonb)
returns uuid language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_tx uuid; v_entry jsonb; v_account uuid; v_normal text; v_owner_type text; v_balance bigint;
begin
  select id into v_tx from public.ledger_transactions where idempotency_key=p_idempotency_key;
  if v_tx is not null then return v_tx; end if;
  if not exists(select 1 from public.payment_regions where region=p_region and currency=p_currency) then
    raise exception 'region/currency mismatch' using errcode='22023';
  end if;
  if jsonb_typeof(p_entries)<>'array' or jsonb_array_length(p_entries)<2 then raise exception 'entries required' using errcode='22023'; end if;
  insert into public.ledger_transactions(region,currency,kind,reference_type,reference_id,idempotency_key,memo)
    values(p_region,p_currency,p_kind,p_reference_type,p_reference_id,p_idempotency_key,coalesce(p_memo,'')) returning id into v_tx;
  for v_entry in select * from jsonb_array_elements(p_entries) loop
    v_owner_type:=v_entry->>'owner_type';
    v_normal:=case when v_entry->>'account_type'='provider_clearing' then 'debit' else 'credit' end;
    insert into public.ledger_accounts(region,currency,owner_type,owner_id,account_type,normal_side)
      values(p_region,p_currency,v_owner_type,nullif(v_entry->>'owner_id','')::uuid,v_entry->>'account_type',v_normal)
      on conflict (region,currency,owner_type,owner_id,account_type) do nothing;
    select id into v_account from public.ledger_accounts where region=p_region and currency=p_currency and owner_type=v_owner_type
      and owner_id is not distinct from nullif(v_entry->>'owner_id','')::uuid and account_type=v_entry->>'account_type';
    insert into public.ledger_entries(transaction_id,account_id,direction,amount_minor)
      values(v_tx,v_account,v_entry->>'direction',(v_entry->>'amount_minor')::bigint);
  end loop;
  -- No negative balances on customer-owned credit-normal accounts.
  for v_account,v_balance in select b.account_id,b.balance_minor from public.ledger_account_balances b
      join public.ledger_entries e on e.account_id=b.account_id where e.transaction_id=v_tx and b.owner_type<>'platform' loop
    if v_balance<0 then raise exception 'insufficient settled funds for this posting' using errcode='23514'; end if;
  end loop;
  return v_tx;
end; $$;
revoke all on function public.post_ledger_transaction(text,text,text,text,uuid,text,text,jsonb) from public,anon,authenticated;
grant execute on function public.post_ledger_transaction(text,text,text,text,uuid,text,text,jsonb) to egvox_api,egvox_payments;

-- Reservation lifecycle (Phase 07 integration): commit on agreement signature, release on withdraw/reject/expiry.
create or replace function public.transition_offer_reservations(p_offer_id uuid,p_action text)
returns integer language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_offer record; v_res record; v_region text; v_count int:=0; v_target text; v_kind text; v_from text; v_to text;
begin
  select o.* into v_offer from public.offers o where o.id=p_offer_id for update;
  if not found then raise exception 'offer not found' using errcode='P0002'; end if;
  if p_action='commit' then
    if not exists(select 1 from public.agreements a where a.offer_id=p_offer_id and a.status='agreement_signed') then
      raise exception 'agreement must be signed before commitment' using errcode='55000'; end if;
    v_target:='committed'; v_kind:='commitment'; v_from:='recruiter_reserved'; v_to:='recruiter_committed';
  elsif p_action='release' then
    if v_offer.status not in ('withdrawn','rejected','expired') then raise exception 'offer is still open' using errcode='55000'; end if;
    v_target:='released'; v_kind:='reservation_release'; v_from:='recruiter_reserved'; v_to:='recruiter_available';
  else raise exception 'unsupported reservation action' using errcode='22023'; end if;
  select region into v_region from public.billing_profiles where organization_id=v_offer.organization_id;
  for v_res in select * from public.fund_reservations where offer_id=p_offer_id and status in ('reserved','authorized') and provider='egvox_ledger' for update loop
    perform public.post_ledger_transaction(v_region,v_res.currency,v_kind,'fund_reservation',v_res.id,'reservation:'||v_res.id||':'||p_action,
      p_action||' reservation for offer '||p_offer_id,
      jsonb_build_array(
        jsonb_build_object('owner_type','organization','owner_id',v_offer.organization_id,'account_type',v_from,'direction','debit','amount_minor',v_res.amount_minor),
        jsonb_build_object('owner_type','organization','owner_id',v_offer.organization_id,'account_type',v_to,'direction','credit','amount_minor',v_res.amount_minor)));
    update public.fund_reservations set status=v_target,updated_at=now() where id=v_res.id;
    v_count:=v_count+1;
  end loop;
  return v_count;
end; $$;
revoke all on function public.transition_offer_reservations(uuid,text) from public,anon,authenticated;
grant execute on function public.transition_offer_reservations(uuid,text) to egvox_api;

-- Reserved total for an offer, visible to either party of that offer (freelancers cannot read reservation rows).
create or replace function public.offer_reserved_minor(p_offer_id uuid) returns bigint language sql stable security definer
set search_path=pg_catalog,public,auth as $$
  select case when public.offer_party_role(p_offer_id) is null then null else
    (select coalesce(sum(amount_minor),0)::bigint from public.fund_reservations
      where offer_id=p_offer_id and status in ('reserved','authorized','committed') and provider<>'none' and provider_reference is not null) end;
$$;
revoke all on function public.offer_reserved_minor(uuid) from public,anon,authenticated;
grant execute on function public.offer_reserved_minor(uuid) to egvox_api;

-- Invoice numbering (gap-free per region/year).
create or replace function public.next_invoice_number(p_region text) returns text language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_year int:=extract(year from now() at time zone 'utc')::int; v_n int; v_prefix text;
begin
  select invoice_prefix into v_prefix from public.payment_regions where region=p_region;
  insert into public.invoice_sequences(region,year,last_number) values(p_region,v_year,1)
    on conflict(region,year) do update set last_number=public.invoice_sequences.last_number+1 returning last_number into v_n;
  return v_prefix||'-'||v_year||'-'||lpad(v_n::text,6,'0');
end; $$;
revoke all on function public.next_invoice_number(text) from public,anon,authenticated;
grant execute on function public.next_invoice_number(text) to egvox_payments;

create table if not exists public.reconciliation_runs (
 id uuid primary key default gen_random_uuid(),
 region text not null references public.payment_regions(region),
 started_by uuid not null references public.profiles(id),
 result jsonb not null check(jsonb_typeof(result)='object'),
 mismatches integer not null check(mismatches >= 0),
 created_at timestamptz not null default now()
);

-- 8. RLS ---------------------------------------------------------------------------------------------------------------
alter table public.payment_regions enable row level security;
alter table public.billing_profiles enable row level security;
alter table public.payment_orders enable row level security;
alter table public.provider_events enable row level security;
alter table public.invoice_sequences enable row level security;
alter table public.invoices enable row level security;
alter table public.refunds enable row level security;
alter table public.payout_accounts enable row level security;
alter table public.payouts enable row level security;
alter table public.ledger_accounts enable row level security;
alter table public.ledger_transactions enable row level security;
alter table public.ledger_entries enable row level security;
alter table public.reconciliation_runs enable row level security;

drop policy if exists payment_regions_read on public.payment_regions;
create policy payment_regions_read on public.payment_regions for select to egvox_api,egvox_payments using (true);

drop policy if exists billing_profiles_org on public.billing_profiles;
create policy billing_profiles_org on public.billing_profiles for select to egvox_api
 using (public.has_permission('vendor.billing.read',organization_id) or public.has_permission('vendor.offer.manage',organization_id) or public.has_permission('finance.payments.read',null));
drop policy if exists billing_profiles_insert on public.billing_profiles;
create policy billing_profiles_insert on public.billing_profiles for insert to egvox_api
 with check (created_by=auth.uid() and (public.has_permission('vendor.billing.manage',organization_id) or public.has_permission('vendor.offer.manage',organization_id)));
drop policy if exists billing_profiles_payments on public.billing_profiles;
create policy billing_profiles_payments on public.billing_profiles for select to egvox_payments using (true);

drop policy if exists payment_orders_org_read on public.payment_orders;
create policy payment_orders_org_read on public.payment_orders for select to egvox_api
 using (public.has_permission('vendor.billing.read',organization_id) or public.has_permission('finance.payments.read',null));
drop policy if exists payment_orders_org_insert on public.payment_orders;
create policy payment_orders_org_insert on public.payment_orders for insert to egvox_api
 with check (created_by=auth.uid() and status='created' and public.has_permission('vendor.billing.manage',organization_id));
drop policy if exists payment_orders_org_update on public.payment_orders;
create policy payment_orders_org_update on public.payment_orders for update to egvox_api
 using (public.has_permission('vendor.billing.manage',organization_id)) with check (status in ('created','pending_provider','failed') and public.has_permission('vendor.billing.manage',organization_id));
drop policy if exists payment_orders_payments on public.payment_orders;
create policy payment_orders_payments on public.payment_orders for all to egvox_payments using (true) with check (true);

drop policy if exists provider_events_finance on public.provider_events;
create policy provider_events_finance on public.provider_events for select to egvox_api using (public.has_permission('finance.payments.read',null));
drop policy if exists provider_events_payments on public.provider_events;
create policy provider_events_payments on public.provider_events for all to egvox_payments using (true) with check (true);

drop policy if exists invoice_sequences_payments on public.invoice_sequences;
create policy invoice_sequences_payments on public.invoice_sequences for all to egvox_payments using (true) with check (true);
drop policy if exists invoices_org on public.invoices;
create policy invoices_org on public.invoices for select to egvox_api
 using (public.has_permission('vendor.billing.read',organization_id) or public.has_permission('finance.payments.read',null));
drop policy if exists invoices_payments on public.invoices;
create policy invoices_payments on public.invoices for all to egvox_payments using (true) with check (true);

drop policy if exists refunds_org_read on public.refunds;
create policy refunds_org_read on public.refunds for select to egvox_api
 using (public.has_permission('vendor.billing.read',organization_id) or public.has_permission('finance.payments.read',null));
drop policy if exists refunds_org_insert on public.refunds;
create policy refunds_org_insert on public.refunds for insert to egvox_api
 with check (requested_by=auth.uid() and status='requested' and public.has_permission('vendor.billing.manage',organization_id));
drop policy if exists refunds_org_update on public.refunds;
create policy refunds_org_update on public.refunds for update to egvox_api
 using (public.has_permission('vendor.billing.manage',organization_id) or public.has_permission('finance.payments.manage',null))
 with check (public.has_permission('vendor.billing.manage',organization_id) or public.has_permission('finance.payments.manage',null));
drop policy if exists refunds_payments on public.refunds;
create policy refunds_payments on public.refunds for all to egvox_payments using (true) with check (true);

drop policy if exists payout_accounts_owner on public.payout_accounts;
create policy payout_accounts_owner on public.payout_accounts for all to egvox_api
 using (freelancer_user_id=auth.uid() or public.has_permission('finance.payments.read',null))
 with check (freelancer_user_id=auth.uid() and public.has_permission('freelancer.payout.manage',null));
drop policy if exists payout_accounts_payments on public.payout_accounts;
create policy payout_accounts_payments on public.payout_accounts for all to egvox_payments using (true) with check (true);
drop policy if exists payouts_owner on public.payouts;
create policy payouts_owner on public.payouts for all to egvox_api
 using (freelancer_user_id=auth.uid() or public.has_permission('finance.payments.read',null))
 with check (freelancer_user_id=auth.uid() and public.has_permission('freelancer.payout.manage',null));
drop policy if exists payouts_payments on public.payouts;
create policy payouts_payments on public.payouts for all to egvox_payments using (true) with check (true);

drop policy if exists ledger_accounts_read on public.ledger_accounts;
create policy ledger_accounts_read on public.ledger_accounts for select to egvox_api
 using ((owner_type='organization' and (public.has_permission('vendor.billing.read',owner_id) or public.has_permission('vendor.offer.manage',owner_id)))
   or (owner_type='freelancer' and owner_id=auth.uid()) or public.has_permission('finance.payments.read',null));
drop policy if exists ledger_tx_read on public.ledger_transactions;
create policy ledger_tx_read on public.ledger_transactions for select to egvox_api
 using (public.has_permission('finance.payments.read',null) or exists(select 1 from public.ledger_entries e join public.ledger_accounts a on a.id=e.account_id
   where e.transaction_id=ledger_transactions.id and ((a.owner_type='organization' and public.has_permission('vendor.billing.read',a.owner_id)) or (a.owner_type='freelancer' and a.owner_id=auth.uid()))));
drop policy if exists ledger_entries_read on public.ledger_entries;
create policy ledger_entries_read on public.ledger_entries for select to egvox_api
 using (exists(select 1 from public.ledger_accounts a where a.id=account_id and ((a.owner_type='organization' and (public.has_permission('vendor.billing.read',a.owner_id) or public.has_permission('vendor.offer.manage',a.owner_id)))
   or (a.owner_type='freelancer' and a.owner_id=auth.uid()) or public.has_permission('finance.payments.read',null))));
drop policy if exists ledger_payments_read on public.ledger_accounts;
create policy ledger_payments_read on public.ledger_accounts for select to egvox_payments using (true);
drop policy if exists ledger_payments_tx_read on public.ledger_transactions;
create policy ledger_payments_tx_read on public.ledger_transactions for select to egvox_payments using (true);
drop policy if exists ledger_payments_entries_read on public.ledger_entries;
create policy ledger_payments_entries_read on public.ledger_entries for select to egvox_payments using (true);

drop policy if exists reconciliation_finance on public.reconciliation_runs;
create policy reconciliation_finance on public.reconciliation_runs for all to egvox_api
 using (public.has_permission('finance.payments.read',null)) with check (started_by=auth.uid() and public.has_permission('finance.payments.manage',null));

revoke all on public.payment_regions,public.billing_profiles,public.payment_orders,public.provider_events,public.invoice_sequences,public.invoices,
 public.refunds,public.payout_accounts,public.payouts,public.ledger_accounts,public.ledger_transactions,public.ledger_entries,public.reconciliation_runs
 from public,anon,authenticated;
revoke all on public.ledger_account_balances from public,anon,authenticated;
grant select on public.payment_regions,public.provider_events,public.invoices,public.ledger_accounts,public.ledger_transactions,public.ledger_entries,
 public.ledger_account_balances to egvox_api;
grant select,insert on public.billing_profiles,public.reconciliation_runs to egvox_api;
grant select,insert,update on public.payment_orders,public.refunds,public.payout_accounts,public.payouts to egvox_api;
grant select on public.payment_regions,public.billing_profiles,public.ledger_accounts,public.ledger_transactions,public.ledger_entries,public.ledger_account_balances,
 public.offers to egvox_payments;
grant select,insert,update on public.payment_orders,public.refunds,public.payout_accounts,public.payouts,public.invoice_sequences to egvox_payments;
grant select,insert on public.provider_events,public.invoices to egvox_payments;
grant usage,select on sequence public.provider_events_id_seq to egvox_payments;
-- Ledger tables are written only through post_ledger_transaction (definer); no direct insert grants.

-- Ledger-backed reservations use provider='egvox_ledger' and provider_reference = ledger transaction id, so the Phase 07
-- fail-closed check (no reserved/authorized without provider + reference) stays in force unchanged.
commit;
