-- Phase 17 — Finance control plane: credit notes and refunds for paid enterprise invoices (compensating ledger entries),
-- and offline bank-transfer settlement with dual control (one finance operator records, a different one approves).
-- Master PRD v1.3 Phase 17 (finance), §2.2 audit, AGENTS.md §2 (append-only ledger, compensating entries, integer minor units,
-- no escrow/e-money language), §7 (idempotency, never trust client amounts). Plan: docs/engineering/PHASE_17_PLAN.md §2 items 4-5.
-- Replaced functions (impact reviewed): post_ledger_transaction (adds the debit-normal bank_clearing account),
-- enterprise_invoice_guard (paid by an approved bank settlement), payment_order_purpose_guard (no provider checkout while a bank
-- settlement is recorded), settle_enterprise_invoice (duplicate payment detection), official_funding_guard and
-- official_recognize_invoice (credited amounts), official_production_reconciliation (credit notes and bank settlements).
begin;

-- 1. Permissions --------------------------------------------------------------------------------------------------------------
insert into public.permissions(id,description) values
 ('finance.enterprise.credit_note','Issue credit notes and refunds for paid enterprise invoices'),
 ('finance.enterprise.settlement','Record, approve or reject offline bank-transfer settlements of enterprise invoices')
on conflict(id) do update set description=excluded.description;
insert into public.role_permissions(role_id,permission_id)
select r.id,p.id from public.roles r cross join public.permissions p
where r.id in ('super_admin','finance_operator') and p.id in ('finance.enterprise.credit_note','finance.enterprise.settlement')
on conflict do nothing;

-- 2. Ledger vocabulary: bank clearing account, credit note and bank settlement postings ----------------------------------------
alter table public.ledger_accounts drop constraint if exists ledger_accounts_account_type_check;
alter table public.ledger_accounts add constraint ledger_accounts_account_type_check check(account_type in ('recruiter_available','recruiter_reserved',
 'recruiter_committed','refund_pending','freelancer_payable','payout_pending','platform_service_fee','platform_admin_fee','platform_transaction_fee',
 'tax_withholding_payable','provider_clearing','enterprise_prepaid','platform_managed_service_revenue','bank_clearing'));
alter table public.ledger_accounts drop constraint if exists ledger_accounts_check1;
alter table public.ledger_accounts drop constraint if exists ledger_accounts_clearing_normal_side;
alter table public.ledger_accounts add constraint ledger_accounts_clearing_normal_side
 check((account_type in ('provider_clearing','bank_clearing'))=(normal_side='debit'));
alter table public.ledger_transactions drop constraint if exists ledger_transactions_kind_check;
alter table public.ledger_transactions add constraint ledger_transactions_kind_check check(kind in ('topup_settled','reservation','reservation_release',
 'commitment','refund_requested','refund_succeeded','refund_failed_reversal','payout_requested','payout_paid','payout_failed_reversal','milestone_acceptance',
 'compensation','enterprise_invoice_settled','official_production_funding','official_funding_release','managed_service_revenue',
 'credit_note_issued','credit_note_refunded','credit_note_reversal'));
alter table public.ledger_transactions drop constraint if exists ledger_transactions_reference_type_check;
alter table public.ledger_transactions add constraint ledger_transactions_reference_type_check check(reference_type in ('payment_order','fund_reservation',
 'offer','refund','payout','work_order','ledger_transaction','acceptance_record','annotation_acceptance','enterprise_invoice','official_funding',
 'credit_note','bank_settlement'));

-- Same posting function; clearing accounts (provider and bank) are debit-normal.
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
    v_normal:=case when v_entry->>'account_type' in ('provider_clearing','bank_clearing') then 'debit' else 'credit' end;
    insert into public.ledger_accounts(region,currency,owner_type,owner_id,account_type,normal_side)
      values(p_region,p_currency,v_owner_type,nullif(v_entry->>'owner_id','')::uuid,v_entry->>'account_type',v_normal)
      on conflict (region,currency,owner_type,owner_id,account_type) do nothing;
    select id into v_account from public.ledger_accounts where region=p_region and currency=p_currency and owner_type=v_owner_type
      and owner_id is not distinct from nullif(v_entry->>'owner_id','')::uuid and account_type=v_entry->>'account_type';
    insert into public.ledger_entries(transaction_id,account_id,direction,amount_minor)
      values(v_tx,v_account,v_entry->>'direction',(v_entry->>'amount_minor')::bigint);
  end loop;
  for v_account,v_balance in select b.account_id,b.balance_minor from public.ledger_account_balances b
      join public.ledger_entries e on e.account_id=b.account_id where e.transaction_id=v_tx and b.owner_type<>'platform' loop
    if v_balance<0 then raise exception 'insufficient settled funds for this posting' using errcode='23514'; end if;
  end loop;
  return v_tx;
end; $$;
revoke all on function public.post_ledger_transaction(text,text,text,text,uuid,text,text,jsonb) from public,anon,authenticated;
grant execute on function public.post_ledger_transaction(text,text,text,text,uuid,text,text,jsonb) to egvox_api,egvox_payments;

-- 3. Offline bank-transfer settlements (dual control) ----------------------------------------------------------------------------
create table if not exists public.enterprise_bank_settlements (
 id uuid primary key default gen_random_uuid(),
 invoice_id uuid not null references public.enterprise_invoices(id) on delete restrict,
 organization_id uuid not null references public.organizations(id) on delete restrict,
 region text not null references public.payment_regions(region),
 currency char(3) not null check(currency in ('USD','IDR')),
 amount_minor bigint not null check(amount_minor>0),
 bank_reference text not null check(bank_reference ~ '^[A-Za-z0-9][A-Za-z0-9 ./:_-]{3,79}$'),
 value_date date not null,
 evidence_sha256 text not null check(evidence_sha256 ~ '^[a-f0-9]{64}$'),
 notes text not null default '' check(length(notes)<=1000),
 status text not null default 'recorded' check(status in ('recorded','approved','rejected')),
 recorded_by uuid not null references public.profiles(id),
 recorded_at timestamptz not null default now(),
 decided_by uuid references public.profiles(id),
 decided_at timestamptz,
 decision_reason text check(decision_reason is null or length(trim(decision_reason)) between 5 and 1000),
 ledger_transaction_id uuid references public.ledger_transactions(id) on delete restrict,
 check(currency<>'IDR' or amount_minor % 100 = 0),
 check((status='recorded')=(decided_by is null and decided_at is null)),
 check(decided_by is null or decided_by<>recorded_by),
 check(status<>'rejected' or decision_reason is not null),
 check((status='approved')=(ledger_transaction_id is not null))
);
create unique index if not exists bank_settlements_open_uq on public.enterprise_bank_settlements(invoice_id) where status in ('recorded','approved');
create unique index if not exists bank_settlements_reference_uq on public.enterprise_bank_settlements(region,lower(bank_reference)) where status in ('recorded','approved');
create index if not exists bank_settlements_status_idx on public.enterprise_bank_settlements(status,recorded_at desc);

create or replace function public.bank_settlement_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if tg_op='DELETE' then raise exception 'bank settlements are kept for audit' using errcode='55000'; end if;
 if tg_op='UPDATE' then
   if old.status<>'recorded' then raise exception 'decided bank settlements are final' using errcode='55000'; end if;
   if row(new.id,new.invoice_id,new.organization_id,new.region,new.currency,new.amount_minor,new.bank_reference,new.value_date,new.evidence_sha256,
          new.notes,new.recorded_by,new.recorded_at)
      is distinct from row(old.id,old.invoice_id,old.organization_id,old.region,old.currency,old.amount_minor,old.bank_reference,old.value_date,
          old.evidence_sha256,old.notes,old.recorded_by,old.recorded_at) then
     raise exception 'recorded bank settlement details are immutable' using errcode='55000';
   end if;
 end if;
 return new;
end $$;
revoke all on function public.bank_settlement_guard() from public,anon,authenticated;
drop trigger if exists enterprise_bank_settlements_guard on public.enterprise_bank_settlements;
create trigger enterprise_bank_settlements_guard before update or delete on public.enterprise_bank_settlements for each row execute function public.bank_settlement_guard();

-- Invoices can be paid by a provider-settled payment order OR by an approved bank settlement (never both).
alter table public.enterprise_invoices add column if not exists bank_settlement_id uuid unique references public.enterprise_bank_settlements(id) on delete restrict;
alter table public.enterprise_invoices drop constraint if exists enterprise_invoices_check2;
alter table public.enterprise_invoices drop constraint if exists enterprise_invoices_paid_source;
alter table public.enterprise_invoices add constraint enterprise_invoices_paid_source
 check((status='paid')=(paid_at is not null and ((payment_order_id is not null)<>(bank_settlement_id is not null))));

create or replace function public.enterprise_invoice_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare p record; m record; c record; o record; b record; v_sum bigint;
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
   if new.status<>'issued' or new.bank_settlement_id is not null or new.payment_order_id is not null then
     raise exception 'invoices start issued' using errcode='23514';
   end if;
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
   if new.payment_order_id is not null then
     select * into o from public.payment_orders where id=new.payment_order_id;
     if o is null or o.purpose<>'enterprise_invoice' or o.enterprise_invoice_id<>new.id or o.status<>'settled'
        or o.amount_minor<>new.total_minor or o.currency<>new.currency then
       raise exception 'an invoice is paid only by a provider-settled payment of its exact amount' using errcode='23514';
     end if;
   else
     select * into b from public.enterprise_bank_settlements where id=new.bank_settlement_id;
     if b is null or b.invoice_id<>new.id or b.status<>'approved' or b.amount_minor<>new.total_minor or b.currency<>new.currency then
       raise exception 'an invoice is paid offline only by an approved bank settlement of its exact amount' using errcode='23514';
     end if;
   end if;
 end if;
 if new.status='void' and old.status='issued' and (exists(select 1 from public.payment_orders x where x.enterprise_invoice_id=new.id and x.status in ('pending_provider','settled'))
    or exists(select 1 from public.enterprise_bank_settlements s where s.invoice_id=new.id and s.status='recorded')) then
   raise exception 'an invoice with a payment in progress cannot be voided' using errcode='23514';
 end if;
 if new.status<>old.status and not (old.status='issued' and new.status in ('paid','void')) then
   raise exception 'invalid invoice transition % -> %',old.status,new.status using errcode='23514';
 end if;
 new.updated_at:=now();
 return new;
end $$;
revoke all on function public.enterprise_invoice_guard() from public,anon,authenticated;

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
   if exists(select 1 from public.enterprise_bank_settlements s where s.invoice_id=i.id and s.status in ('recorded','approved')) then
     raise exception 'a bank transfer for this invoice is being verified by EgvoX finance' using errcode='23514';
   end if;
 end if;
 return new;
end $$;
revoke all on function public.payment_order_purpose_guard() from public,anon,authenticated;

-- Record (finance operator A). Amount must equal the invoice; no provider payment may be in progress or settled.
create or replace function public.enterprise_bank_settlement_record(p_invoice_id uuid,p_amount_minor bigint,p_bank_reference text,p_value_date date,
  p_evidence_sha256 text,p_notes text) returns uuid language plpgsql security definer set search_path=pg_catalog,public as $$
declare i record; v_id uuid;
begin
 if auth.uid() is null or not public.has_permission('finance.enterprise.settlement',null) then raise exception 'finance settlement authority required' using errcode='42501'; end if;
 select * into i from public.enterprise_invoices where id=p_invoice_id for update;
 if i is null then raise exception 'invoice not found' using errcode='P0002'; end if;
 if i.status<>'issued' then raise exception 'only an unpaid issued invoice can be settled by bank transfer' using errcode='23514'; end if;
 if p_amount_minor<>i.total_minor then raise exception 'the bank transfer must equal the invoice total exactly' using errcode='23514'; end if;
 if p_value_date>current_date or p_value_date<i.created_at::date-1 then raise exception 'the value date must fall between invoice issue and today' using errcode='23514'; end if;
 if exists(select 1 from public.payment_orders o where o.enterprise_invoice_id=i.id and o.status in ('created','pending_provider','settled','partially_refunded','refunded')) then
   raise exception 'a provider payment for this invoice is open or settled' using errcode='23514';
 end if;
 insert into public.enterprise_bank_settlements(invoice_id,organization_id,region,currency,amount_minor,bank_reference,value_date,evidence_sha256,notes,recorded_by)
   values(i.id,i.organization_id,i.region,i.currency,p_amount_minor,trim(p_bank_reference),p_value_date,lower(p_evidence_sha256),coalesce(p_notes,''),auth.uid())
   returning id into v_id;
 insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
   values(auth.uid(),'finance.bank_settlement.recorded','enterprise_invoice',i.id,jsonb_build_object('settlement_id',v_id,'amount_minor',p_amount_minor));
 return v_id;
end $$;

-- Approve or reject (finance operator B, never the recorder). Approval posts bank clearing -> enterprise prepaid and pays the invoice.
create or replace function public.enterprise_bank_settlement_decide(p_settlement_id uuid,p_decision text,p_reason text) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public as $$
declare s record; i record; v_tx uuid;
begin
 if auth.uid() is null or not public.has_permission('finance.enterprise.settlement',null) then raise exception 'finance settlement authority required' using errcode='42501'; end if;
 select * into s from public.enterprise_bank_settlements where id=p_settlement_id for update;
 if s is null then raise exception 'bank settlement not found' using errcode='P0002'; end if;
 if s.status<>'recorded' then raise exception 'this bank settlement was already decided' using errcode='23514'; end if;
 if s.recorded_by=auth.uid() then raise exception 'dual control: a different finance operator must decide this settlement' using errcode='42501'; end if;
 if p_decision not in ('approved','rejected') then raise exception 'unsupported decision' using errcode='22023'; end if;
 if p_decision='rejected' then
   if p_reason is null or length(trim(p_reason))<5 then raise exception 'a rejection reason is required' using errcode='23514'; end if;
   update public.enterprise_bank_settlements set status='rejected',decided_by=auth.uid(),decided_at=now(),decision_reason=trim(p_reason) where id=s.id;
   insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
     values(auth.uid(),'finance.bank_settlement.rejected','enterprise_invoice',s.invoice_id,jsonb_build_object('settlement_id',s.id));
   return jsonb_build_object('id',s.id,'status','rejected','invoice_id',s.invoice_id);
 end if;
 select * into i from public.enterprise_invoices where id=s.invoice_id for update;
 if i.status<>'issued' or i.total_minor<>s.amount_minor then raise exception 'the invoice is no longer payable by this settlement' using errcode='23514'; end if;
 if exists(select 1 from public.payment_orders o where o.enterprise_invoice_id=i.id and o.status in ('created','pending_provider','settled','partially_refunded','refunded')) then
   raise exception 'a provider payment for this invoice is open or settled' using errcode='23514';
 end if;
 v_tx:=public.post_ledger_transaction(s.region,s.currency,'enterprise_invoice_settled','bank_settlement',s.id,'enterprise_invoice:'||i.id||':settled',
   'bank transfer '||s.bank_reference||' for '||i.number,
   jsonb_build_array(
     jsonb_build_object('owner_type','platform','owner_id','','account_type','bank_clearing','direction','debit','amount_minor',s.amount_minor),
     jsonb_build_object('owner_type','organization','owner_id',i.organization_id,'account_type','enterprise_prepaid','direction','credit','amount_minor',s.amount_minor)));
 update public.enterprise_bank_settlements set status='approved',decided_by=auth.uid(),decided_at=now(),decision_reason=nullif(trim(coalesce(p_reason,'')),''),
   ledger_transaction_id=v_tx where id=s.id;
 update public.enterprise_invoices set status='paid',paid_at=now(),bank_settlement_id=s.id where id=i.id;
 perform public.official_recognize_invoice(i.id);
 insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
   values(auth.uid(),'finance.bank_settlement.approved','enterprise_invoice',i.id,jsonb_build_object('settlement_id',s.id,'recorded_by',s.recorded_by,'amount_minor',s.amount_minor));
 return jsonb_build_object('id',s.id,'status','approved','invoice_id',i.id,'ledger_transaction_id',v_tx);
end $$;
revoke all on function public.enterprise_bank_settlement_record(uuid,bigint,text,date,text,text),public.enterprise_bank_settlement_decide(uuid,text,text)
 from public,anon,authenticated;
grant execute on function public.enterprise_bank_settlement_record(uuid,bigint,text,date,text,text),public.enterprise_bank_settlement_decide(uuid,text,text) to egvox_api;

-- A provider payment that settles for an invoice already paid another way is never posted to enterprise funds; the
-- settled order stays without a ledger posting so provider reconciliation flags it for a manual refund.
create or replace function public.settle_enterprise_invoice(p_payment_order_id uuid) returns text language plpgsql security definer set search_path=pg_catalog,public as $$
declare o record; i record;
begin
 select * into o from public.payment_orders where id=p_payment_order_id;
 if o is null or o.purpose<>'enterprise_invoice' or o.status<>'settled' then raise exception 'not a settled invoice payment' using errcode='23514'; end if;
 select * into i from public.enterprise_invoices where id=o.enterprise_invoice_id for update;
 if i.status='paid' and i.payment_order_id=o.id then return 'already_paid'; end if;
 if i.status='paid' then return 'duplicate_payment'; end if;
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

-- 4. Credit notes and refunds for paid invoices ---------------------------------------------------------------------------------
create table if not exists public.enterprise_credit_note_sequences (
 region text not null references public.payment_regions(region), year integer not null, last_number integer not null, primary key(region,year)
);
create table if not exists public.enterprise_credit_notes (
 id uuid primary key default gen_random_uuid(),
 number text not null unique check(number ~ '^CN-(INT|ID)-[0-9]{4}-[0-9]{6}$'),
 invoice_id uuid not null references public.enterprise_invoices(id) on delete restrict,
 project_id uuid not null references public.official_projects(id) on delete restrict,
 organization_id uuid not null references public.organizations(id) on delete restrict,
 region text not null references public.payment_regions(region),
 currency char(3) not null check(currency in ('USD','IDR')),
 amount_minor bigint not null check(amount_minor>0),
 revenue_reversed_minor bigint not null default 0 check(revenue_reversed_minor>=0 and revenue_reversed_minor<=amount_minor),
 reason text not null check(length(trim(reason)) between 10 and 1000),
 refund_method text not null check(refund_method in ('provider','bank_transfer')),
 refund_id uuid unique references public.refunds(id) on delete restrict,
 status text not null default 'refund_pending' check(status in ('refund_pending','refunded','failed')),
 bank_reference text check(bank_reference is null or bank_reference ~ '^[A-Za-z0-9][A-Za-z0-9 ./:_-]{3,79}$'),
 evidence_sha256 text check(evidence_sha256 is null or evidence_sha256 ~ '^[a-f0-9]{64}$'),
 failure_reason text check(failure_reason is null or length(failure_reason)<=500),
 idempotency_key_hash text not null unique check(idempotency_key_hash ~ '^[a-f0-9]{64}$'),
 issued_by uuid not null references public.profiles(id),
 confirmed_by uuid references public.profiles(id),
 issued_at timestamptz not null default now(),
 completed_at timestamptz,
 issue_transaction_id uuid not null references public.ledger_transactions(id) on delete restrict,
 completion_transaction_id uuid references public.ledger_transactions(id) on delete restrict,
 check(currency<>'IDR' or amount_minor % 100 = 0),
 check((refund_method='provider')=(refund_id is not null)),
 check((status='refund_pending')=(completed_at is null and completion_transaction_id is null)),
 check(status<>'failed' or failure_reason is not null),
 check(refund_method<>'bank_transfer' or status<>'refunded' or (bank_reference is not null and evidence_sha256 is not null and confirmed_by is not null and confirmed_by<>issued_by))
);
create index if not exists credit_notes_invoice_idx on public.enterprise_credit_notes(invoice_id);
create index if not exists credit_notes_org_idx on public.enterprise_credit_notes(organization_id,issued_at desc);
create index if not exists credit_notes_status_idx on public.enterprise_credit_notes(status,issued_at desc);
alter table public.refunds add column if not exists credit_note_id uuid unique;
alter table public.refunds drop constraint if exists refunds_credit_note_fk;
alter table public.refunds add constraint refunds_credit_note_fk foreign key(credit_note_id) references public.enterprise_credit_notes(id)
 on delete restrict deferrable initially deferred;

create or replace function public.credit_note_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if tg_op='DELETE' then raise exception 'credit notes are kept for audit' using errcode='55000'; end if;
 if old.status<>'refund_pending' then raise exception 'completed credit notes are final' using errcode='55000'; end if;
 if row(new.id,new.number,new.invoice_id,new.project_id,new.organization_id,new.region,new.currency,new.amount_minor,new.revenue_reversed_minor,new.reason,
        new.refund_method,new.refund_id,new.idempotency_key_hash,new.issued_by,new.issued_at,new.issue_transaction_id)
    is distinct from row(old.id,old.number,old.invoice_id,old.project_id,old.organization_id,old.region,old.currency,old.amount_minor,old.revenue_reversed_minor,
        old.reason,old.refund_method,old.refund_id,old.idempotency_key_hash,old.issued_by,old.issued_at,old.issue_transaction_id) then
   raise exception 'issued credit notes are immutable' using errcode='55000';
 end if;
 return new;
end $$;
revoke all on function public.credit_note_guard() from public,anon,authenticated;
drop trigger if exists enterprise_credit_notes_guard on public.enterprise_credit_notes;
create trigger enterprise_credit_notes_guard before update or delete on public.enterprise_credit_notes for each row execute function public.credit_note_guard();

-- Open or refunded credit notes of an invoice (failed credit notes were fully reversed).
create or replace function public.invoice_credited_minor(p_invoice_id uuid) returns bigint language sql stable security definer set search_path=pg_catalog,public as $$
 select coalesce(sum(amount_minor),0)::bigint from public.enterprise_credit_notes where invoice_id=p_invoice_id and status in ('refund_pending','refunded')
$$;
create or replace function public.invoice_revenue_reversed_minor(p_invoice_id uuid) returns bigint language sql stable security definer set search_path=pg_catalog,public as $$
 select coalesce(sum(revenue_reversed_minor),0)::bigint from public.enterprise_credit_notes where invoice_id=p_invoice_id and status in ('refund_pending','refunded')
$$;
revoke all on function public.invoice_credited_minor(uuid),public.invoice_revenue_reversed_minor(uuid) from public,anon,authenticated;
grant execute on function public.invoice_credited_minor(uuid),public.invoice_revenue_reversed_minor(uuid) to egvox_api,egvox_payments;

-- Creditable amount: settled total minus production funding still drawn and earlier credit notes. Recognised revenue is
-- reversed by a compensating entry when the credit reaches it; funding committed to production must be released first.
create or replace function public.invoice_credit_position(p_invoice_id uuid) returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public as $$
declare i record; v_funded bigint; v_revenue bigint; v_reversed bigint; v_credited bigint; v_unallocated bigint;
begin
 select * into i from public.enterprise_invoices where id=p_invoice_id;
 if i is null then return null; end if;
 select coalesce(sum(case when kind='funding' then amount_minor else -amount_minor end),0) into v_funded from public.official_production_fundings where invoice_id=i.id;
 select coalesce(revenue_minor,0) into v_revenue from public.official_revenue_recognitions where invoice_id=i.id;
 v_revenue:=coalesce(v_revenue,0);
 v_reversed:=public.invoice_revenue_reversed_minor(i.id);
 v_credited:=public.invoice_credited_minor(i.id);
 -- unallocated prepaid = total - funded - recognised revenue + reversed revenue - credited
 v_unallocated:=i.total_minor-v_funded-v_revenue-(v_credited-v_reversed);
 return jsonb_build_object('invoice_id',i.id,'status',i.status,'total_minor',i.total_minor,'funded_net_minor',v_funded,'revenue_recognized_minor',v_revenue,
   'revenue_reversed_minor',v_reversed,'credited_minor',v_credited,'prepaid_unallocated_minor',v_unallocated,
   'creditable_minor',case when i.status='paid' then greatest(i.total_minor-v_funded-v_credited,0) else 0 end,
   'refund_method',case when i.payment_order_id is not null then 'provider' when i.bank_settlement_id is not null then 'bank_transfer' end);
end $$;
revoke all on function public.invoice_credit_position(uuid) from public,anon,authenticated;
grant execute on function public.invoice_credit_position(uuid) to egvox_api;

create or replace function public.next_credit_note_number(p_region text) returns text language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_year int:=extract(year from now() at time zone 'utc')::int; v_n int;
begin
 insert into public.enterprise_credit_note_sequences(region,year,last_number) values(p_region,v_year,1)
   on conflict(region,year) do update set last_number=public.enterprise_credit_note_sequences.last_number+1 returning last_number into v_n;
 return 'CN-'||case when p_region='international' then 'INT' else 'ID' end||'-'||v_year||'-'||lpad(v_n::text,6,'0');
end $$;
revoke all on function public.next_credit_note_number(text) from public,anon,authenticated;

-- Issue: posts (revenue reversal if needed) + enterprise prepaid -> refund pending, creates the provider refund record when the
-- invoice was paid through the provider. Idempotent by key; the caller then submits the refund to the provider.
create or replace function public.enterprise_credit_note_issue(p_invoice_id uuid,p_amount_minor bigint,p_reason text,p_key_hash text) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public as $$
declare i record; o record; c record; pos jsonb; v_unalloc bigint; v_rev_avail bigint; v_rev bigint; v_id uuid:=gen_random_uuid(); v_number text;
  v_refund uuid; v_tx uuid; v_entries jsonb; v_method text; v_provider text; v_order_ref text; v_payment_ref text;
begin
 if auth.uid() is null or not public.has_permission('finance.enterprise.credit_note',null) then raise exception 'finance credit note authority required' using errcode='42501'; end if;
 select * into c from public.enterprise_credit_notes where idempotency_key_hash=p_key_hash;
 if found then
   if c.invoice_id<>p_invoice_id or c.amount_minor<>p_amount_minor then raise exception 'Idempotency-Key was already used for a different credit note' using errcode='23505'; end if;
   return jsonb_build_object('id',c.id,'number',c.number,'status',c.status,'refund_method',c.refund_method,'refund_id',c.refund_id,'replayed',true);
 end if;
 select * into i from public.enterprise_invoices where id=p_invoice_id for update;
 if i is null then raise exception 'invoice not found' using errcode='P0002'; end if;
 if i.status<>'paid' then raise exception 'credit notes are issued against paid invoices; void unpaid invoices instead' using errcode='23514'; end if;
 if p_reason is null or length(trim(p_reason))<10 then raise exception 'a credit note reason of at least 10 characters is required' using errcode='23514'; end if;
 if i.currency='IDR' and p_amount_minor % 100<>0 then raise exception 'IDR amounts must be whole rupiah' using errcode='23514'; end if;
 pos:=public.invoice_credit_position(i.id);
 if p_amount_minor>(pos->>'creditable_minor')::bigint then
   raise exception 'credit exceeds the creditable amount; release production funding still drawn from this invoice first' using errcode='23514';
 end if;
 v_unalloc:=greatest((pos->>'prepaid_unallocated_minor')::bigint,0);
 v_rev_avail:=(pos->>'revenue_recognized_minor')::bigint-(pos->>'revenue_reversed_minor')::bigint;
 v_rev:=greatest(p_amount_minor-v_unalloc,0);
 if v_rev>v_rev_avail then raise exception 'credit exceeds the creditable amount' using errcode='23514'; end if;
 v_method:=case when i.payment_order_id is not null then 'provider' else 'bank_transfer' end;
 v_entries:='[]'::jsonb;
 if v_rev>0 then
   v_entries:=v_entries||jsonb_build_array(
     jsonb_build_object('owner_type','platform','owner_id','','account_type','platform_managed_service_revenue','direction','debit','amount_minor',v_rev),
     jsonb_build_object('owner_type','organization','owner_id',i.organization_id,'account_type','enterprise_prepaid','direction','credit','amount_minor',v_rev));
 end if;
 v_entries:=v_entries||jsonb_build_array(
   jsonb_build_object('owner_type','organization','owner_id',i.organization_id,'account_type','enterprise_prepaid','direction','debit','amount_minor',p_amount_minor),
   jsonb_build_object('owner_type','organization','owner_id',i.organization_id,'account_type','refund_pending','direction','credit','amount_minor',p_amount_minor));
 v_number:=public.next_credit_note_number(i.region);
 v_tx:=public.post_ledger_transaction(i.region,i.currency,'credit_note_issued','credit_note',v_id,'credit_note:'||v_id||':issued',
   v_number||' against '||i.number,v_entries);
 if v_method='provider' then
   select * into o from public.payment_orders where id=i.payment_order_id for update;
   v_provider:=o.provider; v_order_ref:=o.provider_order_id; v_payment_ref:=o.provider_payment_ref;
   insert into public.refunds(organization_id,payment_order_id,region,provider,currency,amount_minor,reason,idempotency_key_hash,requested_by,credit_note_id)
     values(i.organization_id,o.id,o.region,o.provider,o.currency,p_amount_minor,left(trim(p_reason),500),p_key_hash,auth.uid(),v_id) returning id into v_refund;
 end if;
 insert into public.enterprise_credit_notes(id,number,invoice_id,project_id,organization_id,region,currency,amount_minor,revenue_reversed_minor,reason,refund_method,
   refund_id,idempotency_key_hash,issued_by,issue_transaction_id)
   values(v_id,v_number,i.id,i.project_id,i.organization_id,i.region,i.currency,p_amount_minor,v_rev,trim(p_reason),v_method,v_refund,p_key_hash,auth.uid(),v_tx);
 insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
   values(auth.uid(),'finance.credit_note.issued','enterprise_invoice',i.id,jsonb_build_object('credit_note_id',v_id,'number',v_number,'amount_minor',p_amount_minor,
     'revenue_reversed_minor',v_rev,'refund_method',v_method));
 return jsonb_build_object('id',v_id,'number',v_number,'status','refund_pending','refund_method',v_method,'refund_id',v_refund,'amount_minor',p_amount_minor,
   'revenue_reversed_minor',v_rev,'provider_order_id',v_order_ref,'provider_payment_ref',v_payment_ref,'provider',v_provider);
end $$;

-- Completion posting shared by provider results and bank confirmations.
create or replace function public.credit_note_complete(p_credit_note_id uuid,p_succeeded boolean,p_detail text) returns text
language plpgsql security definer set search_path=pg_catalog,public as $$
declare c record; v_tx uuid; v_entries jsonb;
begin
 select * into c from public.enterprise_credit_notes where id=p_credit_note_id for update;
 if c is null or c.status<>'refund_pending' then return 'ignored'; end if;
 if p_succeeded then
   v_tx:=public.post_ledger_transaction(c.region,c.currency,'credit_note_refunded','credit_note',c.id,'credit_note:'||c.id||':refunded',
     c.number||' refunded'||case when c.refund_method='bank_transfer' then ' by bank transfer' else ' by provider' end,
     jsonb_build_array(
       jsonb_build_object('owner_type','organization','owner_id',c.organization_id,'account_type','refund_pending','direction','debit','amount_minor',c.amount_minor),
       jsonb_build_object('owner_type','platform','owner_id','','account_type',case when c.refund_method='provider' then 'provider_clearing' else 'bank_clearing' end,
         'direction','credit','amount_minor',c.amount_minor)));
   update public.enterprise_credit_notes set status='refunded',completed_at=now(),completion_transaction_id=v_tx where id=c.id;
   return 'refunded';
 end if;
 -- Compensating reversal: refund pending -> enterprise prepaid, and recognised revenue restored.
 v_entries:=jsonb_build_array(
   jsonb_build_object('owner_type','organization','owner_id',c.organization_id,'account_type','refund_pending','direction','debit','amount_minor',c.amount_minor),
   jsonb_build_object('owner_type','organization','owner_id',c.organization_id,'account_type','enterprise_prepaid','direction','credit','amount_minor',c.amount_minor));
 if c.revenue_reversed_minor>0 then
   v_entries:=v_entries||jsonb_build_array(
     jsonb_build_object('owner_type','organization','owner_id',c.organization_id,'account_type','enterprise_prepaid','direction','debit','amount_minor',c.revenue_reversed_minor),
     jsonb_build_object('owner_type','platform','owner_id','','account_type','platform_managed_service_revenue','direction','credit','amount_minor',c.revenue_reversed_minor));
 end if;
 v_tx:=public.post_ledger_transaction(c.region,c.currency,'credit_note_reversal','credit_note',c.id,'credit_note:'||c.id||':reversal',c.number||' refund failed',v_entries);
 update public.enterprise_credit_notes set status='failed',completed_at=now(),completion_transaction_id=v_tx,
   failure_reason=left(coalesce(nullif(trim(p_detail),''),'refund failed'),500) where id=c.id;
 return 'failed';
end $$;
revoke all on function public.credit_note_complete(uuid,boolean,text) from public,anon,authenticated;

-- Provider path (signature-verified webhook under egvox_payments): refund result for a credit note refund.
create or replace function public.enterprise_credit_note_refund_result(p_refund_id uuid,p_succeeded boolean,p_provider_ref text,p_reason text) returns text
language plpgsql security definer set search_path=pg_catalog,public as $$
declare r record; v_out text; v_total bigint; v_refunded bigint;
begin
 select * into r from public.refunds where id=p_refund_id for update;
 if r is null or r.credit_note_id is null or r.status in ('succeeded','failed') then return 'ignored'; end if;
 update public.refunds set status=case when p_succeeded then 'succeeded' else 'failed' end,provider_refund_ref=coalesce(p_provider_ref,provider_refund_ref),
   failure_reason=case when p_succeeded then null else left(coalesce(p_reason,'provider_failed'),300) end,updated_at=now() where id=r.id;
 v_out:=public.credit_note_complete(r.credit_note_id,p_succeeded,p_reason);
 if p_succeeded then
   select o.amount_minor,(select coalesce(sum(x.amount_minor),0) from public.refunds x where x.payment_order_id=o.id and x.status='succeeded')
     into v_total,v_refunded from public.payment_orders o where o.id=r.payment_order_id;
   update public.payment_orders set status=case when v_refunded>=v_total then 'refunded' else 'partially_refunded' end,updated_at=now() where id=r.payment_order_id;
 end if;
 return 'credit_note_'||v_out;
end $$;

-- Provider submission accepted (API, same request that issued the credit note).
create or replace function public.enterprise_credit_note_submitted(p_credit_note_id uuid,p_provider_ref text) returns void
language plpgsql security definer set search_path=pg_catalog,public as $$
declare c record;
begin
 if auth.uid() is null or not public.has_permission('finance.enterprise.credit_note',null) then raise exception 'finance credit note authority required' using errcode='42501'; end if;
 select * into c from public.enterprise_credit_notes where id=p_credit_note_id;
 if c is null or c.refund_method<>'provider' or c.status<>'refund_pending' then raise exception 'not a pending provider refund' using errcode='23514'; end if;
 update public.refunds set status='pending_provider',provider_refund_ref=p_provider_ref,updated_at=now() where id=c.refund_id and status='requested';
end $$;

-- Bank transfer refund confirmation (dual control: a different finance operator than the issuer) or cancellation.
create or replace function public.enterprise_credit_note_bank_refund(p_credit_note_id uuid,p_action text,p_bank_reference text,p_evidence_sha256 text,p_reason text)
returns text language plpgsql security definer set search_path=pg_catalog,public as $$
declare c record; v_out text;
begin
 if auth.uid() is null or not public.has_permission('finance.enterprise.settlement',null) then raise exception 'finance settlement authority required' using errcode='42501'; end if;
 select * into c from public.enterprise_credit_notes where id=p_credit_note_id for update;
 if c is null then raise exception 'credit note not found' using errcode='P0002'; end if;
 if c.refund_method<>'bank_transfer' or c.status<>'refund_pending' then raise exception 'not a pending bank transfer refund' using errcode='23514'; end if;
 if p_action='confirm' then
   if c.issued_by=auth.uid() then raise exception 'dual control: a different finance operator must confirm the bank refund' using errcode='42501'; end if;
   if p_bank_reference is null or p_bank_reference !~ '^[A-Za-z0-9][A-Za-z0-9 ./:_-]{3,79}$' or p_evidence_sha256 is null or lower(p_evidence_sha256) !~ '^[a-f0-9]{64}$' then
     raise exception 'a bank reference and evidence fingerprint are required' using errcode='23514';
   end if;
   update public.enterprise_credit_notes set bank_reference=trim(p_bank_reference),evidence_sha256=lower(p_evidence_sha256),confirmed_by=auth.uid() where id=c.id;
   v_out:=public.credit_note_complete(c.id,true,null);
 elsif p_action='cancel' then
   if p_reason is null or length(trim(p_reason))<5 then raise exception 'a cancellation reason is required' using errcode='23514'; end if;
   v_out:=public.credit_note_complete(c.id,false,trim(p_reason));
 else
   raise exception 'unsupported action' using errcode='22023';
 end if;
 insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
   values(auth.uid(),case when p_action='confirm' then 'finance.credit_note.bank_refund_confirmed' else 'finance.credit_note.bank_refund_canceled' end,
     'enterprise_invoice',c.invoice_id,jsonb_build_object('credit_note_id',c.id,'issued_by',c.issued_by));
 return v_out;
end $$;
revoke all on function public.enterprise_credit_note_issue(uuid,bigint,text,text),public.enterprise_credit_note_refund_result(uuid,boolean,text,text),
 public.enterprise_credit_note_submitted(uuid,text),public.enterprise_credit_note_bank_refund(uuid,text,text,text,text) from public,anon,authenticated;
grant execute on function public.enterprise_credit_note_issue(uuid,bigint,text,text),public.enterprise_credit_note_submitted(uuid,text),
 public.enterprise_credit_note_bank_refund(uuid,text,text,text,text) to egvox_api;
grant execute on function public.enterprise_credit_note_refund_result(uuid,boolean,text,text) to egvox_payments;

-- 5. Funding and revenue recognition account for credited amounts -----------------------------------------------------------------
alter table public.official_revenue_recognitions add column if not exists credited_minor bigint not null default 0 check(credited_minor>=0);
alter table public.official_revenue_recognitions drop constraint if exists official_revenue_recognitions_check;
alter table public.official_revenue_recognitions drop constraint if exists official_revenue_recognitions_amounts;
alter table public.official_revenue_recognitions add constraint official_revenue_recognitions_amounts
 check(revenue_minor=invoice_total_minor-production_funded_minor-credited_minor);

create or replace function public.official_recognize_invoice(p_invoice_id uuid) returns uuid language plpgsql security definer set search_path=pg_catalog,public as $$
declare i record; d record; v_funded bigint; v_credited bigint; v_id uuid; v_tx uuid;
begin
 select * into i from public.enterprise_invoices where id=p_invoice_id for update;
 if i is null or i.status<>'paid' then return null; end if;
 select id into v_id from public.official_revenue_recognitions where invoice_id=i.id;
 if v_id is not null then return v_id; end if;
 select * into d from public.enterprise_deliveries where milestone_id=i.milestone_id and status='accepted' order by decided_at desc limit 1;
 if d is null then return null; end if;
 select coalesce(sum(case when kind='funding' then amount_minor else -amount_minor end),0) into v_funded from public.official_production_fundings where invoice_id=i.id;
 v_credited:=public.invoice_credited_minor(i.id);
 if i.total_minor-v_funded-v_credited>0 then
   v_tx:=public.post_ledger_transaction(i.region,i.currency,'managed_service_revenue','enterprise_invoice',i.id,'enterprise_invoice:'||i.id||':revenue',
     'managed service revenue on accepted milestone '||i.number,
     jsonb_build_array(
       jsonb_build_object('owner_type','organization','owner_id',i.organization_id,'account_type','enterprise_prepaid','direction','debit','amount_minor',i.total_minor-v_funded-v_credited),
       jsonb_build_object('owner_type','platform','owner_id','','account_type','platform_managed_service_revenue','direction','credit','amount_minor',i.total_minor-v_funded-v_credited)));
 end if;
 insert into public.official_revenue_recognitions(invoice_id,project_id,delivery_id,currency,invoice_total_minor,production_funded_minor,credited_minor,revenue_minor,ledger_transaction_id)
   values(i.id,i.project_id,d.id,i.currency,i.total_minor,v_funded,v_credited,i.total_minor-v_funded-v_credited,v_tx) returning id into v_id;
 return v_id;
end $$;
revoke all on function public.official_recognize_invoice(uuid) from public,anon,authenticated;
grant execute on function public.official_recognize_invoice(uuid) to egvox_api,egvox_payments;

create or replace function public.official_funding_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare p record; i record; v_invoice_net bigint;
begin
 if tg_op<>'INSERT' then raise exception 'production funding records are append-only' using errcode='55000'; end if;
 select * into p from public.official_projects where id=new.project_id for update;
 select * into i from public.enterprise_invoices where id=new.invoice_id for update;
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
   if v_invoice_net+new.amount_minor>i.total_minor-public.invoice_credited_minor(i.id) then
     raise exception 'funding exceeds the settled amount of the invoice' using errcode='23514';
   end if;
   if public.official_funded_net(p.id)+new.amount_minor>p.planned_cost_minor then
     raise exception 'production funding cannot exceed the project cost plan' using errcode='23514';
   end if;
 else
   if new.amount_minor>v_invoice_net then raise exception 'release exceeds the funding drawn from this invoice' using errcode='23514'; end if;
   if public.official_funded_net(p.id)-new.amount_minor<public.official_reserved_total(p.id) then
     raise exception 'release exceeds unreserved project funding' using errcode='23514';
   end if;
 end if;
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

-- 6. Reconciliation: settlement source, credit notes and duplicate payments ---------------------------------------------------------
create or replace function public.official_production_reconciliation(p_project_id uuid) returns jsonb language plpgsql stable security definer
set search_path=pg_catalog,public as $$
declare p record; v_invoices jsonb; v_inv bigint; v_paid bigint; v_ledger_paid bigint; v_funded bigint; v_released bigint; v_reserved bigint;
  v_committed bigint; v_revenue bigint; v_reversed bigint; v_credited bigint; v_refunded bigint; v_prepaid bigint; v_open_orders bigint;
  v_pending_bank bigint; v_dupes bigint; v_flags jsonb:='[]'::jsonb;
begin
 if not (public.has_permission('official_project.read',null) or public.has_permission('official_project.manage',null)
         or public.has_permission('finance.payments.read',null)) then return null; end if;
 select * into p from public.official_projects where id=p_project_id;
 if p is null then return null; end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',i.id,'number',i.number,'milestone_sequence',m.sequence,'total_minor',i.total_minor,'status',i.status,
     'due_date',i.due_date,'paid_at',i.paid_at,'payment_status',o.status,'provider',o.provider,'provider_payment_ref',o.provider_payment_ref,
     'settlement_method',case when i.payment_order_id is not null then 'provider' when i.bank_settlement_id is not null then 'bank_transfer' end,
     'bank_reference',b.bank_reference,
     'funded_minor',coalesce((select sum(case when f.kind='funding' then f.amount_minor else -f.amount_minor end) from public.official_production_fundings f where f.invoice_id=i.id),0),
     'revenue_minor',(select r.revenue_minor from public.official_revenue_recognitions r where r.invoice_id=i.id),
     'credited_minor',public.invoice_credited_minor(i.id),
     'overdue',(i.status='issued' and i.due_date<current_date)) order by m.sequence),'[]'::jsonb)
   into v_invoices from public.enterprise_invoices i join public.official_project_milestones m on m.id=i.milestone_id
   left join public.payment_orders o on o.id=i.payment_order_id left join public.enterprise_bank_settlements b on b.id=i.bank_settlement_id
   where i.project_id=p_project_id;
 select coalesce(sum(total_minor) filter(where status<>'void'),0),coalesce(sum(total_minor) filter(where status='paid'),0)
   into v_inv,v_paid from public.enterprise_invoices where project_id=p_project_id;
 select coalesce(sum(e.amount_minor),0) into v_ledger_paid from public.ledger_transactions t join public.ledger_entries e on e.transaction_id=t.id
   join public.ledger_accounts a on a.id=e.account_id
   where t.kind='enterprise_invoice_settled' and a.account_type='enterprise_prepaid' and e.direction='credit'
     and (exists(select 1 from public.payment_orders o join public.enterprise_invoices i on i.id=o.enterprise_invoice_id
                 where t.reference_type='payment_order' and o.id=t.reference_id and i.project_id=p_project_id)
       or exists(select 1 from public.enterprise_bank_settlements s join public.enterprise_invoices i on i.id=s.invoice_id
                 where t.reference_type='bank_settlement' and s.id=t.reference_id and i.project_id=p_project_id));
 select coalesce(sum(amount_minor) filter(where kind='funding'),0),coalesce(sum(amount_minor) filter(where kind='release'),0)
   into v_funded,v_released from public.official_production_fundings where project_id=p_project_id;
 select coalesce(sum(r.amount_minor) filter(where r.status in ('reserved','authorized')),0),coalesce(sum(r.amount_minor) filter(where r.status='committed'),0)
   into v_reserved,v_committed from public.fund_reservations r join public.offers o on o.id=r.offer_id join public.project_listings l on l.id=o.project_id
   where l.official_project_id=p_project_id;
 select coalesce(sum(revenue_minor),0) into v_revenue from public.official_revenue_recognitions where project_id=p_project_id;
 select coalesce(sum(amount_minor) filter(where status in ('refund_pending','refunded')),0),coalesce(sum(revenue_reversed_minor) filter(where status in ('refund_pending','refunded')),0),
        coalesce(sum(amount_minor) filter(where status='refunded'),0)
   into v_credited,v_reversed,v_refunded from public.enterprise_credit_notes where project_id=p_project_id;
 select count(*) into v_open_orders from public.payment_orders o join public.enterprise_invoices i on i.id=o.enterprise_invoice_id
   where i.project_id=p_project_id and o.status in ('created','pending_provider');
 select count(*) into v_pending_bank from public.enterprise_bank_settlements s join public.enterprise_invoices i on i.id=s.invoice_id
   where i.project_id=p_project_id and s.status='recorded';
 select count(*) into v_dupes from public.payment_orders o join public.enterprise_invoices i on i.id=o.enterprise_invoice_id
   where i.project_id=p_project_id and o.status in ('settled','partially_refunded','refunded') and i.payment_order_id is distinct from o.id;
 v_prepaid:=v_paid-(v_funded-v_released)-(v_revenue-v_reversed)-v_credited;
 if v_ledger_paid<>v_paid then v_flags:=v_flags||jsonb_build_array('ledger_settlement_mismatch'); end if;
 if v_funded-v_released>v_paid-v_credited then v_flags:=v_flags||jsonb_build_array('funding_exceeds_settled'); end if;
 if v_reserved+v_committed>v_funded-v_released then v_flags:=v_flags||jsonb_build_array('commitments_exceed_funding'); end if;
 if v_inv>p.budget_minor then v_flags:=v_flags||jsonb_build_array('invoiced_exceeds_contract'); end if;
 if v_prepaid<0 then v_flags:=v_flags||jsonb_build_array('negative_prepaid'); end if;
 if v_credited>v_paid then v_flags:=v_flags||jsonb_build_array('credit_exceeds_paid'); end if;
 if v_dupes>0 then v_flags:=v_flags||jsonb_build_array('duplicate_payment'); end if;
 return jsonb_build_object('project_id',p.id,'code',p.code,'currency',p.currency,'contract_total_minor',p.budget_minor,'planned_cost_minor',p.planned_cost_minor,
  'invoiced_minor',v_inv,'paid_minor',v_paid,'ledger_settled_minor',v_ledger_paid,'pending_payment_orders',v_open_orders,'pending_bank_settlements',v_pending_bank,
  'funded_minor',v_funded,'released_minor',v_released,'funded_net_minor',v_funded-v_released,'reserved_minor',v_reserved,'committed_minor',v_committed,
  'unreserved_funding_minor',(v_funded-v_released)-v_reserved-v_committed,'revenue_recognized_minor',v_revenue-v_reversed,'revenue_reversed_minor',v_reversed,
  'credited_minor',v_credited,'refunded_minor',v_refunded,'prepaid_unallocated_minor',v_prepaid,
  'uninvoiced_minor',p.budget_minor-v_inv,'invoices',v_invoices,'flags',v_flags,'balanced',jsonb_array_length(v_flags)=0);
end $$;
revoke all on function public.official_production_reconciliation(uuid) from public,anon,authenticated;
grant execute on function public.official_production_reconciliation(uuid) to egvox_api;

-- Operations log targets for finance actions on Official Projects.
alter table public.official_project_events drop constraint if exists official_project_events_target_type_check;
alter table public.official_project_events add constraint official_project_events_target_type_check check(target_type in
 ('official_project','work_package','milestone','allocation','invoice','funding','delivery','production_listing','operating_organization',
  'credit_note','bank_settlement'));

-- 7. Cross-organization finance reads (platform finance only; projects and organizations are otherwise scoped by RLS) -------------
create or replace function public.finance_reader() returns boolean language sql stable security definer set search_path=pg_catalog,public as $$
 select public.has_permission('finance.payments.read',null) or public.has_permission('finance.enterprise.credit_note',null)
     or public.has_permission('finance.enterprise.settlement',null) or public.has_permission('enterprise.invoice.manage',null)
$$;
create or replace function public.finance_invoice_list(p_status text,p_q text) returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public as $$
begin
 if not public.finance_reader() then return null; end if;
 return coalesce((select jsonb_agg(x order by x.created_at desc) from (
   select i.id,i.number,p.code project_code,o.legal_name organization_name,i.currency,i.total_minor,i.status,i.due_date,i.paid_at,i.created_at,
     (i.status='issued' and i.due_date<current_date) overdue,
     case when i.payment_order_id is not null then 'provider' when i.bank_settlement_id is not null then 'bank_transfer' end settlement_method,
     public.invoice_credited_minor(i.id) credited_minor,
     exists(select 1 from public.enterprise_bank_settlements s where s.invoice_id=i.id and s.status='recorded') bank_settlement_pending
   from public.enterprise_invoices i join public.official_projects p on p.id=i.project_id join public.organizations o on o.id=i.organization_id
   where (p_status is null or i.status=p_status)
     and (p_q is null or i.number ilike '%'||p_q||'%' or p.code ilike '%'||p_q||'%' or o.legal_name ilike '%'||p_q||'%')
   order by i.created_at desc limit 200) x),'[]'::jsonb);
end $$;
create or replace function public.finance_invoice_header(p_invoice_id uuid) returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public as $$
begin
 if not public.finance_reader() then return null; end if;
 return (select to_jsonb(x) from (select i.id,i.number,i.project_id,i.organization_id,o.legal_name organization_name,p.code project_code,i.region,i.currency,
   i.total_minor,i.status,i.due_date,i.paid_at,i.created_at,i.payment_order_id,i.bank_settlement_id
   from public.enterprise_invoices i join public.official_projects p on p.id=i.project_id join public.organizations o on o.id=i.organization_id
   where i.id=p_invoice_id) x);
end $$;
create or replace function public.finance_bank_settlement_list(p_status text) returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public as $$
begin
 if not public.finance_reader() then return null; end if;
 return coalesce((select jsonb_agg(x order by x.recorded_at desc) from (
   select s.id,s.invoice_id,i.number invoice_number,o.legal_name organization_name,s.currency,s.amount_minor,s.bank_reference,s.value_date,s.evidence_sha256,
     s.status,s.recorded_at,s.decided_at,s.decision_reason,s.recorded_by=auth.uid() recorded_by_me
   from public.enterprise_bank_settlements s join public.enterprise_invoices i on i.id=s.invoice_id join public.organizations o on o.id=s.organization_id
   where (p_status is null or s.status=p_status) order by s.recorded_at desc limit 200) x),'[]'::jsonb);
end $$;
create or replace function public.finance_credit_note_list(p_status text) returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public as $$
begin
 if not public.finance_reader() then return null; end if;
 return coalesce((select jsonb_agg(x order by x.issued_at desc) from (
   select c.id,c.number,c.invoice_id,i.number invoice_number,o.legal_name organization_name,c.currency,c.amount_minor,c.refund_method,c.status,
     c.issued_at,c.completed_at,c.issued_by=auth.uid() issued_by_me
   from public.enterprise_credit_notes c join public.enterprise_invoices i on i.id=c.invoice_id join public.organizations o on o.id=c.organization_id
   where (p_status is null or c.status=p_status) order by c.issued_at desc limit 200) x),'[]'::jsonb);
end $$;
create or replace function public.finance_invoice_owner_recipients(p_invoice_id uuid) returns jsonb language sql stable security definer set search_path=pg_catalog,public as $$
 select case when public.finance_reader() then coalesce((select jsonb_agg(m.user_id) from public.enterprise_invoices i join public.organization_members m
   on m.organization_id=i.organization_id where i.id=p_invoice_id and m.status='active' and m.role_id='enterprise_owner'),'[]'::jsonb) end
$$;
revoke all on function public.finance_invoice_owner_recipients(uuid) from public,anon,authenticated;
grant execute on function public.finance_invoice_owner_recipients(uuid) to egvox_api;
revoke all on function public.finance_reader(),public.finance_invoice_list(text,text),public.finance_invoice_header(uuid),public.finance_bank_settlement_list(text),
 public.finance_credit_note_list(text) from public,anon,authenticated;
grant execute on function public.finance_reader(),public.finance_invoice_list(text,text),public.finance_invoice_header(uuid),public.finance_bank_settlement_list(text),
 public.finance_credit_note_list(text) to egvox_api;

-- 8. Row level security and grants ------------------------------------------------------------------------------------------------
alter table public.enterprise_bank_settlements enable row level security;
alter table public.enterprise_credit_notes enable row level security;
alter table public.enterprise_credit_note_sequences enable row level security;

drop policy if exists bank_settlements_read on public.enterprise_bank_settlements;
create policy bank_settlements_read on public.enterprise_bank_settlements for select to egvox_api using (
 public.has_permission('finance.payments.read',null) or public.has_permission('finance.enterprise.settlement',null) or public.has_permission('enterprise.invoice.manage',null));
drop policy if exists bank_settlements_payments on public.enterprise_bank_settlements;
create policy bank_settlements_payments on public.enterprise_bank_settlements for select to egvox_payments using (true);
drop policy if exists credit_notes_read on public.enterprise_credit_notes;
create policy credit_notes_read on public.enterprise_credit_notes for select to egvox_api using (
 public.has_permission('finance.payments.read',null) or public.has_permission('finance.enterprise.credit_note',null)
 or public.has_permission('enterprise.invoice.manage',null) or public.has_permission('enterprise.project.read',organization_id));
drop policy if exists credit_notes_payments on public.enterprise_credit_notes;
create policy credit_notes_payments on public.enterprise_credit_notes for select to egvox_payments using (true);

revoke all on public.enterprise_bank_settlements,public.enterprise_credit_notes,public.enterprise_credit_note_sequences from anon,authenticated,egvox_api,egvox_payments;
grant select on public.enterprise_bank_settlements,public.enterprise_credit_notes to egvox_api,egvox_payments;

commit;
