-- Payout / withdrawal workflow (Master PRD v1.3 §12.3, §12.5, §20.5).
-- Payout state machine: eligible -> queued -> (approved) -> processing (pending_provider) -> paid / failed / reversed,
-- with freelancer cancellation and finance rejection while queued. A request reserves the payable amount immediately
-- (freelancer_payable -> payout_pending). Cancel, rejection and provider failure post compensating reversals; a provider
-- reversal after payment posts a compensation. Ledger rows stay append-only.
-- Finance review: every payout needs one finance approver who is not the payee. A second, different approver is required
-- when the amount reaches the region's dual-control threshold, or for every payout when no policy is configured (fail-safe).
-- Thresholds, minimums and the cooling-off period are business decisions: the policy table is NOT seeded.
-- Payout destination changes start a cooling-off hold (when configured) and are flagged to the finance reviewer.
begin;

-- 1. Region payout policy (master data, owner-configured) -----------------------------------------------------------
create table if not exists public.payout_policies (
 region text primary key references public.payment_regions(region),
 min_amount_minor bigint not null check(min_amount_minor > 0),
 dual_control_threshold_minor bigint not null check(dual_control_threshold_minor > 0),
 destination_cooling_off_hours integer not null check(destination_cooling_off_hours between 0 and 720),
 updated_by uuid not null references public.profiles(id),
 updated_at timestamptz not null default now()
);
alter table public.payout_policies enable row level security;
drop policy if exists payout_policies_read on public.payout_policies;
create policy payout_policies_read on public.payout_policies for select to egvox_api using (true);
revoke all on public.payout_policies from public,anon,authenticated;
grant select on public.payout_policies to egvox_api;

create or replace function public.payout_policy_upsert(p_region text,p_min bigint,p_threshold bigint,p_cooling integer) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_old jsonb;
begin
 if auth.uid() is null or not public.has_permission('platform.global.manage',null) then raise exception 'platform configuration authority required' using errcode='42501'; end if;
 if p_region='indonesia' and (p_min % 100<>0 or p_threshold % 100<>0) then raise exception 'IDR amounts must be whole rupiah' using errcode='23514'; end if;
 if p_threshold < p_min then raise exception 'the dual-control threshold cannot be below the minimum payout' using errcode='23514'; end if;
 select to_jsonb(x) into v_old from public.payout_policies x where region=p_region;
 insert into public.payout_policies(region,min_amount_minor,dual_control_threshold_minor,destination_cooling_off_hours,updated_by)
   values(p_region,p_min,p_threshold,p_cooling,auth.uid())
   on conflict(region) do update set min_amount_minor=excluded.min_amount_minor,dual_control_threshold_minor=excluded.dual_control_threshold_minor,
     destination_cooling_off_hours=excluded.destination_cooling_off_hours,updated_by=excluded.updated_by,updated_at=now();
 insert into public.audit_events(actor_user_id,action,target_type,metadata)
   values(auth.uid(),'finance.payout_policy.updated','payout_policy',jsonb_build_object('region',p_region,'previous',v_old,
     'min_amount_minor',p_min,'dual_control_threshold_minor',p_threshold,'destination_cooling_off_hours',p_cooling));
 return jsonb_build_object('region',p_region,'min_amount_minor',p_min,'dual_control_threshold_minor',p_threshold,'destination_cooling_off_hours',p_cooling);
end $$;

-- 2. Payout destination cooling-off ---------------------------------------------------------------------------------
alter table public.payout_accounts add column if not exists destination_changed_at timestamptz;
alter table public.payout_accounts add column if not exists payout_hold_until timestamptz;

create or replace function public.payout_account_destination_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_hours integer;
begin
 if tg_op='UPDATE' and new.provider_account_ref is not distinct from old.provider_account_ref then return new; end if;
 if tg_op='UPDATE' or exists(select 1 from public.payouts p where p.freelancer_user_id=new.freelancer_user_id and p.region=new.region) then
   if exists(select 1 from public.payouts p where p.freelancer_user_id=new.freelancer_user_id and p.region=new.region
             and p.status in ('requested','queued','approved','pending_provider')) then
     raise exception 'the payout destination cannot change while a payout is open' using errcode='23514';
   end if;
   select destination_cooling_off_hours into v_hours from public.payout_policies where region=new.region;
   new.destination_changed_at := now();
   new.payout_hold_until := case when coalesce(v_hours,0)>0 then now()+make_interval(hours=>v_hours) else null end;
   insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
     values(auth.uid(),'finance.payout_destination.changed','payout_account',new.id,
       jsonb_build_object('region',new.region,'display_hint',new.display_hint,'hold_until',new.payout_hold_until));
   insert into public.notifications(recipient_user_id,event_type,title,body,resource_type,resource_id,actor_user_id)
     values(new.freelancer_user_id,'payout.destination_changed','Payout destination changed',
       'Your payout destination was changed. If you did not make this change, contact support immediately.','payout_account',new.id,auth.uid());
 end if;
 return new;
end $$;
revoke all on function public.payout_account_destination_guard() from public,anon,authenticated;
drop trigger if exists payout_accounts_destination_guard on public.payout_accounts;
create trigger payout_accounts_destination_guard before insert or update of provider_account_ref on public.payout_accounts
 for each row execute function public.payout_account_destination_guard();

-- 3. Payout states, approvals and transition guard -----------------------------------------------------------------
alter table public.payouts drop constraint if exists payouts_status_check;
alter table public.payouts add constraint payouts_status_check check(status in
 ('requested','queued','approved','pending_provider','paid','failed','cancelled','rejected','reversed'));
alter table public.payouts alter column status set default 'queued';
alter table public.payouts add column if not exists requires_second_approval boolean not null default true;
alter table public.payouts add column if not exists first_approved_by uuid references public.profiles(id);
alter table public.payouts add column if not exists first_approved_at timestamptz;
alter table public.payouts add column if not exists approved_by uuid references public.profiles(id);
alter table public.payouts add column if not exists approved_at timestamptz;
alter table public.payouts add column if not exists decided_reason text check(decided_reason is null or length(decided_reason)<=500);
alter table public.payouts add column if not exists dispatched_by uuid references public.profiles(id);
alter table public.payouts add column if not exists dispatched_at timestamptz;
alter table public.payouts add column if not exists paid_at timestamptz;
alter table public.payouts add column if not exists closed_at timestamptz;
create index if not exists payouts_status_idx on public.payouts(region,status,created_at);

create or replace function public.payout_transition_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_ok boolean;
begin
 if new.freelancer_user_id<>old.freelancer_user_id or new.payout_account_id<>old.payout_account_id or new.region<>old.region
    or new.currency<>old.currency or new.amount_minor<>old.amount_minor or new.idempotency_key_hash<>old.idempotency_key_hash
    or new.created_at<>old.created_at then
   raise exception 'payout amount, payee, destination and currency are immutable' using errcode='23514';
 end if;
 if new.status=old.status then
   -- only the first finance approval (queued) may be recorded without a status change
   if new.status='queued' and old.first_approved_by is null and new.first_approved_by is not null then return new; end if;
   if row(new.*) is not distinct from row(old.*) then return new; end if;
   if new.status='pending_provider' and new.provider_payout_ref is not null and old.provider_payout_ref is null then return new; end if;
   raise exception 'payout fields cannot change without a valid state transition' using errcode='23514';
 end if;
 v_ok := (old.status,new.status) in (
   ('requested','pending_provider'),('requested','paid'),('requested','failed'),
   ('queued','approved'),('queued','rejected'),('queued','cancelled'),
   ('approved','pending_provider'),('approved','paid'),('approved','failed'),
   ('pending_provider','paid'),('pending_provider','failed'),('paid','reversed'));
 if not v_ok then raise exception 'invalid payout transition % -> %',old.status,new.status using errcode='23514'; end if;
 if new.status in ('approved','rejected') and (auth.uid() is null or auth.uid()=new.freelancer_user_id) then
   raise exception 'a finance operator other than the payee must decide this payout' using errcode='42501';
 end if;
 if new.status='cancelled' and auth.uid() is distinct from new.freelancer_user_id then
   raise exception 'only the payee can cancel a queued payout' using errcode='42501';
 end if;
 if old.status='approved' and auth.uid() is not null and auth.uid()=new.freelancer_user_id then
   raise exception 'the payee cannot dispatch their own payout' using errcode='42501';
 end if;
 return new;
end $$;
revoke all on function public.payout_transition_guard() from public,anon,authenticated;
drop trigger if exists payouts_transition_guard on public.payouts;
create trigger payouts_transition_guard before update on public.payouts for each row execute function public.payout_transition_guard();

-- Finance operators update payouts only through guarded transitions (dispatch, provider sync).
drop policy if exists payouts_finance_update on public.payouts;
create policy payouts_finance_update on public.payouts for update to egvox_api
 using (public.has_permission('finance.payments.manage',null)) with check (public.has_permission('finance.payments.manage',null));

-- 4. Freelancer request (reserve), cancel; finance review ----------------------------------------------------------
create or replace function public.payout_request(p_region text,p_amount_minor bigint,p_idempotency_hash text) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public as $$
declare a record; pol record; v_currency text; v_payable bigint; v_id uuid; v_existing record; v_dual boolean;
begin
 if auth.uid() is null or not public.has_permission('freelancer.payout.manage',null) then raise exception 'payout authority required' using errcode='42501'; end if;
 select id,status into v_existing from public.payouts where idempotency_key_hash=p_idempotency_hash;
 if v_existing.id is not null then return jsonb_build_object('id',v_existing.id,'status',v_existing.status,'replayed',true); end if;
 select currency into v_currency from public.payment_regions where region=p_region;
 if v_currency is null then raise exception 'unknown payment region' using errcode='22023'; end if;
 if p_region='indonesia' and p_amount_minor % 100<>0 then raise exception 'IDR amounts must be whole rupiah' using errcode='23514'; end if;
 select * into a from public.payout_accounts where freelancer_user_id=auth.uid() and region=p_region for update;
 if a.id is null or a.status<>'active' then raise exception 'an active payout account for this region is required' using errcode='23514'; end if;
 if a.payout_hold_until is not null and a.payout_hold_until>now() then
   raise exception 'payout destination changed recently; payouts resume after the cooling-off period' using errcode='23514';
 end if;
 if exists(select 1 from public.payouts where freelancer_user_id=auth.uid() and region=p_region and status in ('requested','queued','approved','pending_provider')) then
   raise exception 'another payout for this region is still open' using errcode='23514';
 end if;
 select * into pol from public.payout_policies where region=p_region;
 if pol.region is not null and p_amount_minor<pol.min_amount_minor then raise exception 'amount is below the minimum payout for this region' using errcode='23514'; end if;
 select coalesce(sum(balance_minor),0) into v_payable from public.ledger_account_balances
  where region=p_region and owner_type='freelancer' and owner_id=auth.uid() and account_type='freelancer_payable';
 if p_amount_minor>v_payable then raise exception 'requested amount exceeds payable accepted work' using errcode='23514'; end if;
 v_dual := pol.region is null or p_amount_minor>=pol.dual_control_threshold_minor;
 insert into public.payouts(freelancer_user_id,payout_account_id,region,currency,amount_minor,status,idempotency_key_hash,requires_second_approval)
   values(auth.uid(),a.id,p_region,v_currency,p_amount_minor,'queued',p_idempotency_hash,v_dual) returning id into v_id;
 perform public.post_ledger_transaction(p_region,v_currency,'payout_requested','payout',v_id,'payout:'||v_id||':requested','Payout requested',
   jsonb_build_array(
     jsonb_build_object('owner_type','freelancer','owner_id',auth.uid(),'account_type','freelancer_payable','direction','debit','amount_minor',p_amount_minor),
     jsonb_build_object('owner_type','freelancer','owner_id',auth.uid(),'account_type','payout_pending','direction','credit','amount_minor',p_amount_minor)));
 insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
   values(auth.uid(),'finance.payout.requested','payout',v_id,jsonb_build_object('region',p_region,'amount_minor',p_amount_minor,'second_approval',v_dual));
 return jsonb_build_object('id',v_id,'status','queued','requires_second_approval',v_dual);
end $$;

create or replace function public._payout_release(p public.payouts,p_key text,p_memo text) returns void
language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 perform public.post_ledger_transaction(p.region,p.currency,'payout_failed_reversal','payout',p.id,'payout:'||p.id||':'||p_key,p_memo,
   jsonb_build_array(
     jsonb_build_object('owner_type','freelancer','owner_id',p.freelancer_user_id,'account_type','payout_pending','direction','debit','amount_minor',p.amount_minor),
     jsonb_build_object('owner_type','freelancer','owner_id',p.freelancer_user_id,'account_type','freelancer_payable','direction','credit','amount_minor',p.amount_minor)));
end $$;

create or replace function public.payout_cancel(p_payout_id uuid) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public as $$
declare p public.payouts;
begin
 select * into p from public.payouts where id=p_payout_id for update;
 if p.id is null or p.freelancer_user_id is distinct from auth.uid() then raise exception 'payout not found' using errcode='P0002'; end if;
 if p.status<>'queued' then raise exception 'only a queued payout can be cancelled' using errcode='23514'; end if;
 update public.payouts set status='cancelled',closed_at=now(),updated_at=now() where id=p.id;
 perform public._payout_release(p,'cancelled','Payout cancelled by payee');
 insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
   values(auth.uid(),'finance.payout.cancelled','payout',p.id,jsonb_build_object('amount_minor',p.amount_minor));
 return jsonb_build_object('id',p.id,'status','cancelled');
end $$;

create or replace function public.payout_review(p_payout_id uuid,p_decision text,p_reason text) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public as $$
declare p public.payouts;
begin
 if auth.uid() is null or not public.has_permission('finance.payments.manage',null) then raise exception 'finance payout authority required' using errcode='42501'; end if;
 select * into p from public.payouts where id=p_payout_id for update;
 if p.id is null then raise exception 'payout not found' using errcode='P0002'; end if;
 if p.status<>'queued' then raise exception 'this payout is not awaiting review' using errcode='23514'; end if;
 if p.freelancer_user_id=auth.uid() then raise exception 'you cannot review your own payout' using errcode='42501'; end if;
 if p_decision='rejected' then
   if p_reason is null or length(trim(p_reason))<5 then raise exception 'a rejection reason is required' using errcode='23514'; end if;
   update public.payouts set status='rejected',decided_reason=trim(p_reason),approved_by=auth.uid(),approved_at=now(),closed_at=now(),updated_at=now() where id=p.id;
   perform public._payout_release(p,'rejected','Payout rejected by finance');
   insert into public.notifications(recipient_user_id,event_type,title,body,resource_type,resource_id,actor_user_id)
     values(p.freelancer_user_id,'payout.rejected','Payout request rejected',left('The amount was returned to your payable balance. Reason: '||trim(p_reason),1000),'payout',p.id,auth.uid());
   insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
     values(auth.uid(),'finance.payout.rejected','payout',p.id,jsonb_build_object('amount_minor',p.amount_minor));
   return jsonb_build_object('id',p.id,'status','rejected');
 elsif p_decision<>'approved' then
   raise exception 'unsupported decision' using errcode='22023';
 end if;
 if p.requires_second_approval and p.first_approved_by is null then
   update public.payouts set first_approved_by=auth.uid(),first_approved_at=now(),updated_at=now() where id=p.id;
   insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
     values(auth.uid(),'finance.payout.first_approval','payout',p.id,jsonb_build_object('amount_minor',p.amount_minor));
   return jsonb_build_object('id',p.id,'status','queued','awaiting','second_approval');
 end if;
 if p.first_approved_by=auth.uid() then raise exception 'dual control: a different finance operator must give the second approval' using errcode='42501'; end if;
 update public.payouts set status='approved',approved_by=auth.uid(),approved_at=now(),decided_reason=nullif(trim(coalesce(p_reason,'')),''),updated_at=now() where id=p.id;
 insert into public.notifications(recipient_user_id,event_type,title,body,resource_type,resource_id,actor_user_id)
   values(p.freelancer_user_id,'payout.approved','Payout approved','Your payout was approved and will be sent to your payout account.','payout',p.id,auth.uid());
 insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
   values(auth.uid(),'finance.payout.approved','payout',p.id,jsonb_build_object('amount_minor',p.amount_minor,'first_approved_by',p.first_approved_by));
 return jsonb_build_object('id',p.id,'status','approved');
end $$;

-- Provider outcome notifications to the payee (called by the API after a guarded status change).
create or replace function public.payout_notify(p_payout_id uuid,p_event text) returns void
language plpgsql security definer set search_path=pg_catalog,public as $$
declare p record;
begin
 if auth.uid() is null or not public.has_permission('finance.payments.manage',null) then raise exception 'finance payout authority required' using errcode='42501'; end if;
 select * into p from public.payouts where id=p_payout_id;
 if p.id is null then raise exception 'payout not found' using errcode='P0002'; end if;
 if p_event not in ('payout.processing','payout.paid','payout.failed') then raise exception 'unsupported event' using errcode='22023'; end if;
 insert into public.notifications(recipient_user_id,event_type,title,body,resource_type,resource_id,actor_user_id)
   values(p.freelancer_user_id,p_event,
     case p_event when 'payout.paid' then 'Payout sent' when 'payout.failed' then 'Payout failed' else 'Payout processing' end,
     case p_event when 'payout.paid' then 'The payment provider confirmed your payout.'
       when 'payout.failed' then 'The payment provider did not complete your payout. The amount was returned to your payable balance.'
       else 'Your payout was submitted to the payment provider.' end,'payout',p.id,auth.uid());
 insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
   values(auth.uid(),'finance.'||p_event,'payout',p.id,jsonb_build_object('status',p.status,'amount_minor',p.amount_minor));
end $$;

revoke all on function public.payout_policy_upsert(text,bigint,bigint,integer),public.payout_request(text,bigint,text),public._payout_release(public.payouts,text,text),
  public.payout_cancel(uuid),public.payout_review(uuid,text,text),public.payout_notify(uuid,text) from public,anon,authenticated;
grant execute on function public.payout_policy_upsert(text,bigint,bigint,integer),public.payout_request(text,bigint,text),
  public.payout_cancel(uuid),public.payout_review(uuid,text,text),public.payout_notify(uuid,text) to egvox_api;

-- Provider-reported reversal after payment (Stripe transfer.reversed webhook, payments role only): compensating posting.
create or replace function public.payout_provider_reversed(p_payout_id uuid,p_transfer_id text) returns text
language plpgsql security definer set search_path=pg_catalog,public as $$
declare p public.payouts;
begin
 select * into p from public.payouts where id=p_payout_id for update;
 if p.id is null or p.status<>'paid' or (coalesce(p_transfer_id,'')<>'' and p.provider_payout_ref is not null and p.provider_payout_ref<>p_transfer_id) then
   return 'ignored';
 end if;
 update public.payouts set status='reversed',failure_reason='provider_reversed',updated_at=now() where id=p.id;
 perform public.post_ledger_transaction(p.region,p.currency,'compensation','payout',p.id,'payout:'||p.id||':reversed','Provider reversed payout',
   jsonb_build_array(
     jsonb_build_object('owner_type','platform','owner_id','','account_type','provider_clearing','direction','debit','amount_minor',p.amount_minor),
     jsonb_build_object('owner_type','freelancer','owner_id',p.freelancer_user_id,'account_type','freelancer_payable','direction','credit','amount_minor',p.amount_minor)));
 insert into public.notifications(recipient_user_id,event_type,title,body,resource_type,resource_id)
   values(p.freelancer_user_id,'payout.reversed','Payout reversed','The payment provider reversed this payout. The amount was returned to your payable balance.','payout',p.id);
 insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
   values(null,'finance.payout.reversed','payout',p.id,jsonb_build_object('amount_minor',p.amount_minor));
 return 'payout_reversed';
end $$;
revoke all on function public.payout_provider_reversed(uuid,text) from public,anon,authenticated;
grant execute on function public.payout_provider_reversed(uuid,text) to egvox_payments;

commit;
