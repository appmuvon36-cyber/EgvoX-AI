-- Freelancer referral program (ADR-0004), modelled on the Atlas Capture "Bring a friend. You both get paid." mechanism:
-- a freelancer shares a personal referral code; when the referred freelancer's APPROVED video hours reach each milestone
-- of the program, BOTH the referrer and the referred freelancer receive that milestone's fixed bonus.
-- * "Approved hours" = total duration of media items accepted by independent QA (Phase 11 acceptance records, including
--   dispute adjustments), minus items later reversed. Uploads, pending or rejected items never count.
-- * Programs (milestone thresholds in approved minutes, bonus amounts per side, attribution window) are business
--   decisions configured by the platform owner: NOTHING is seeded. A referral binds to the program active in its payment
--   region when the code is claimed; later program changes do not alter existing referrals (grandfathering).
-- * Bonuses are posted to the append-only ledger (platform referral expense -> freelancer payable) and are withdrawn
--   through the existing payout workflow. Voiding a bonus posts a compensating entry; nothing is updated in place.
-- * Abuse controls: no self-referral, one referrer per freelancer, no mutual referral, same payment region, code must be
--   claimed within the attribution window and before any approved work, and suspended accounts earn nothing.
begin;

-- 1. Ledger vocabulary (additive) ----------------------------------------------------------------------------------
alter table public.ledger_accounts drop constraint if exists ledger_accounts_account_type_check;
alter table public.ledger_accounts add constraint ledger_accounts_account_type_check check(account_type in ('recruiter_available','recruiter_reserved',
 'recruiter_committed','refund_pending','freelancer_payable','payout_pending','platform_service_fee','platform_admin_fee','platform_transaction_fee',
 'tax_withholding_payable','provider_clearing','enterprise_prepaid','platform_managed_service_revenue','bank_clearing','platform_referral_expense'));
alter table public.ledger_transactions drop constraint if exists ledger_transactions_kind_check;
alter table public.ledger_transactions add constraint ledger_transactions_kind_check check(kind in ('topup_settled','reservation','reservation_release',
 'commitment','refund_requested','refund_succeeded','refund_failed_reversal','payout_requested','payout_paid','payout_failed_reversal','milestone_acceptance',
 'compensation','enterprise_invoice_settled','official_production_funding','official_funding_release','managed_service_revenue',
 'credit_note_issued','credit_note_refunded','credit_note_reversal','referral_reward','referral_reward_reversal'));
alter table public.ledger_transactions drop constraint if exists ledger_transactions_reference_type_check;
alter table public.ledger_transactions add constraint ledger_transactions_reference_type_check check(reference_type in ('payment_order','fund_reservation',
 'offer','refund','payout','work_order','ledger_transaction','acceptance_record','annotation_acceptance','enterprise_invoice','official_funding',
 'credit_note','bank_settlement','referral_reward'));

-- 2. Programs and milestones (owner-configured master data) -------------------------------------------------------
create table if not exists public.referral_programs (
 id uuid primary key default gen_random_uuid(),
 region text not null references public.payment_regions(region),
 currency char(3) not null check(currency ~ '^[A-Z]{3}$'),
 status text not null default 'draft' check(status in ('draft','active','retired')),
 attribution_window_days integer not null check(attribution_window_days between 1 and 365),
 terms_summary text not null default '' check(length(terms_summary)<=2000),
 created_by uuid not null references public.profiles(id),
 activated_by uuid references public.profiles(id),
 activated_at timestamptz,
 retired_at timestamptz,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 check((status='draft')=(activated_at is null)),
 check((status='retired')=(retired_at is not null))
);
create unique index if not exists referral_programs_one_active_uidx on public.referral_programs(region) where status='active';
create index if not exists referral_programs_created_by_idx on public.referral_programs(created_by);
create index if not exists referral_programs_activated_by_idx on public.referral_programs(activated_by);

create table if not exists public.referral_program_milestones (
 program_id uuid not null references public.referral_programs(id) on delete cascade,
 sequence integer not null check(sequence between 1 and 10),
 approved_minutes integer not null check(approved_minutes between 1 and 600000),
 referrer_reward_minor bigint not null check(referrer_reward_minor>=0),
 referee_reward_minor bigint not null check(referee_reward_minor>=0),
 primary key(program_id,sequence),
 check(referrer_reward_minor+referee_reward_minor>0)
);

-- Region currency, and immutability once a program left draft.
create or replace function public.referral_program_guard() returns trigger language plpgsql set search_path=pg_catalog,public as $$
begin
 if tg_op='DELETE' then
   if old.status<>'draft' then raise exception 'only draft referral programs can be deleted' using errcode='55000'; end if;
   return old;
 end if;
 if not exists(select 1 from public.payment_regions where region=new.region and currency=new.currency) then
   raise exception 'currency does not match the payment region' using errcode='23514';
 end if;
 if tg_op='UPDATE' and old.status<>'draft' then
   if row(new.region,new.currency,new.attribution_window_days,new.terms_summary,new.created_by,new.activated_at,new.activated_by)
      is distinct from row(old.region,old.currency,old.attribution_window_days,old.terms_summary,old.created_by,old.activated_at,old.activated_by)
      or not (old.status='active' and new.status='retired') then
     raise exception 'an activated referral program is immutable; retire it and create a new version' using errcode='55000';
   end if;
 end if;
 new.updated_at:=now();
 return new;
end $$;
drop trigger if exists referral_programs_guard on public.referral_programs;
create trigger referral_programs_guard before insert or update or delete on public.referral_programs for each row execute function public.referral_program_guard();

create or replace function public.referral_milestone_guard() returns trigger language plpgsql set search_path=pg_catalog,public as $$
declare v_status text; v_region text;
begin
 select status,region into v_status,v_region from public.referral_programs where id=coalesce(new.program_id,old.program_id);
 if v_status is distinct from 'draft' then raise exception 'milestones of an activated referral program are immutable' using errcode='55000'; end if;
 if tg_op<>'DELETE' and v_region='indonesia' and (new.referrer_reward_minor % 100<>0 or new.referee_reward_minor % 100<>0) then
   raise exception 'IDR amounts must be whole rupiah' using errcode='23514';
 end if;
 return coalesce(new,old);
end $$;
drop trigger if exists referral_program_milestones_guard on public.referral_program_milestones;
create trigger referral_program_milestones_guard before insert or update or delete on public.referral_program_milestones for each row execute function public.referral_milestone_guard();

-- 3. Codes, referrals and rewards ---------------------------------------------------------------------------------
create table if not exists public.referral_codes (
 user_id uuid primary key references public.profiles(id) on delete cascade,
 code text not null unique check(code ~ '^[A-HJ-NP-Z2-9]{8}$'),
 status text not null default 'active' check(status in ('active','disabled')),
 created_at timestamptz not null default now()
);

create table if not exists public.referrals (
 id uuid primary key default gen_random_uuid(),
 program_id uuid not null references public.referral_programs(id) on delete restrict,
 referrer_user_id uuid not null references public.profiles(id) on delete restrict,
 referee_user_id uuid not null unique references public.profiles(id) on delete restrict,
 code text not null,
 region text not null references public.payment_regions(region),
 currency char(3) not null,
 status text not null default 'active' check(status in ('active','void')),
 void_reason text check(void_reason is null or length(void_reason) between 3 and 500),
 voided_by uuid references public.profiles(id),
 voided_at timestamptz,
 created_at timestamptz not null default now(),
 check(referrer_user_id<>referee_user_id),
 check((status='void')=(voided_at is not null and void_reason is not null))
);
create index if not exists referrals_referrer_idx on public.referrals(referrer_user_id,created_at desc);
create index if not exists referrals_program_idx on public.referrals(program_id);
create index if not exists referrals_voided_by_idx on public.referrals(voided_by);

create table if not exists public.referral_rewards (
 id uuid primary key default gen_random_uuid(),
 referral_id uuid not null references public.referrals(id) on delete restrict,
 milestone_sequence integer not null,
 approved_minutes integer not null,
 beneficiary_role text not null check(beneficiary_role in ('referrer','referee')),
 beneficiary_user_id uuid not null references public.profiles(id) on delete restrict,
 region text not null references public.payment_regions(region),
 currency char(3) not null,
 amount_minor bigint not null check(amount_minor>0),
 approved_ms_at_award bigint not null check(approved_ms_at_award>=0),
 status text not null default 'earned' check(status in ('earned','voided')),
 ledger_transaction_id uuid not null references public.ledger_transactions(id) on delete restrict,
 void_ledger_transaction_id uuid references public.ledger_transactions(id) on delete restrict,
 void_reason text check(void_reason is null or length(void_reason) between 3 and 500),
 voided_by uuid references public.profiles(id),
 voided_at timestamptz,
 created_at timestamptz not null default now(),
 unique(referral_id,milestone_sequence,beneficiary_role),
 check((status='voided')=(void_ledger_transaction_id is not null and voided_at is not null and void_reason is not null))
);
create index if not exists referral_rewards_beneficiary_idx on public.referral_rewards(beneficiary_user_id,created_at desc);
create index if not exists referral_rewards_ledger_idx on public.referral_rewards(ledger_transaction_id);
create index if not exists referral_rewards_void_ledger_idx on public.referral_rewards(void_ledger_transaction_id);
create index if not exists referral_rewards_voided_by_idx on public.referral_rewards(voided_by);

-- Evaluation issues (e.g. a ledger posting failure) are recorded instead of blocking QA acceptance.
create table if not exists public.referral_evaluation_issues (
 id uuid primary key default gen_random_uuid(),
 referee_user_id uuid not null references public.profiles(id) on delete cascade,
 detail text not null check(length(detail) between 1 and 500),
 created_at timestamptz not null default now()
);
create index if not exists referral_evaluation_issues_referee_idx on public.referral_evaluation_issues(referee_user_id,created_at desc);

create or replace function public.referral_record_guard() returns trigger language plpgsql set search_path=pg_catalog,public as $$
begin
 if tg_op='DELETE' then raise exception '% rows are append-only',tg_table_name using errcode='55000'; end if;
 if tg_table_name='referrals' then
   if old.status='active' and new.status='void' and row(new.program_id,new.referrer_user_id,new.referee_user_id,new.code,new.region,new.currency,new.created_at)
      = row(old.program_id,old.referrer_user_id,old.referee_user_id,old.code,old.region,old.currency,old.created_at) then return new; end if;
 elsif tg_table_name='referral_rewards' then
   if old.status='earned' and new.status='voided' and row(new.referral_id,new.milestone_sequence,new.beneficiary_role,new.beneficiary_user_id,new.amount_minor,
        new.currency,new.ledger_transaction_id,new.created_at)
      = row(old.referral_id,old.milestone_sequence,old.beneficiary_role,old.beneficiary_user_id,old.amount_minor,old.currency,old.ledger_transaction_id,old.created_at) then return new; end if;
 elsif tg_table_name='referral_codes' then
   if new.code=old.code and new.user_id=old.user_id then return new; end if;
 end if;
 raise exception '% rows are immutable except for the allowed status change',tg_table_name using errcode='55000';
end $$;
drop trigger if exists referrals_guard on public.referrals;
create trigger referrals_guard before update or delete on public.referrals for each row execute function public.referral_record_guard();
drop trigger if exists referral_rewards_guard on public.referral_rewards;
create trigger referral_rewards_guard before update or delete on public.referral_rewards for each row execute function public.referral_record_guard();
drop trigger if exists referral_codes_guard on public.referral_codes;
create trigger referral_codes_guard before update or delete on public.referral_codes for each row execute function public.referral_record_guard();

-- RLS: API reads go through the functions below; direct reads are limited to the row owner or referral administrators.
alter table public.referral_programs enable row level security;
alter table public.referral_program_milestones enable row level security;
alter table public.referral_codes enable row level security;
alter table public.referrals enable row level security;
alter table public.referral_rewards enable row level security;
alter table public.referral_evaluation_issues enable row level security;
revoke all on public.referral_programs,public.referral_program_milestones,public.referral_codes,public.referrals,public.referral_rewards,
  public.referral_evaluation_issues from public,anon,authenticated;
grant select on public.referral_programs,public.referral_program_milestones,public.referral_codes,public.referrals,public.referral_rewards,
  public.referral_evaluation_issues to egvox_api;
create policy referral_programs_read on public.referral_programs for select to egvox_api
 using (status<>'draft' or public.has_permission('platform.global.manage',null));
create policy referral_program_milestones_read on public.referral_program_milestones for select to egvox_api
 using (exists(select 1 from public.referral_programs p where p.id=program_id and (p.status<>'draft' or public.has_permission('platform.global.manage',null))));
create policy referral_codes_read on public.referral_codes for select to egvox_api
 using (user_id=auth.uid() or public.has_permission('platform.global.manage',null));
create policy referrals_read on public.referrals for select to egvox_api
 using (referrer_user_id=auth.uid() or referee_user_id=auth.uid() or public.has_permission('platform.global.manage',null)
        or public.has_permission('finance.payments.manage',null));
create policy referral_rewards_read on public.referral_rewards for select to egvox_api
 using (beneficiary_user_id=auth.uid() or public.has_permission('platform.global.manage',null) or public.has_permission('finance.payments.manage',null));
create policy referral_evaluation_issues_read on public.referral_evaluation_issues for select to egvox_api
 using (public.has_permission('platform.global.manage',null) or public.has_permission('finance.payments.manage',null));

-- 4. Helpers ------------------------------------------------------------------------------------------------------
create or replace function public.referral_region_of(p_user uuid) returns text language sql stable security definer set search_path=pg_catalog,public as $$
 select case when fp.country_code='ID' then 'indonesia' else 'international' end from public.freelancer_profiles fp where fp.user_id=p_user
$$;

-- Approved (QA-accepted, not reversed) media duration of one contributor, in milliseconds.
create or replace function public.referral_approved_ms(p_user uuid) returns bigint language sql stable security definer set search_path=pg_catalog,public as $$
 with acc as (select distinct unnest(accepted_item_ids) id from public.acceptance_records where contributor_user_id=p_user),
      rev as (select distinct unnest(reversed_item_ids) id from public.acceptance_records where contributor_user_id=p_user)
 select coalesce(sum(i.duration_ms),0)::bigint from public.qa_review_items i
  where i.id in (select id from acc) and i.id not in (select id from rev)
$$;

create or replace function public._referral_notify(p_user uuid,p_amount bigint,p_currency text,p_role text,p_reward uuid) returns void
language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_id boolean; v_amt text;
begin
 select coalesce((select up.locale like 'id%' from public.user_preferences up where up.user_id=p_user),true) into v_id;
 v_amt:=p_currency||' '||case when p_currency='IDR' then to_char(p_amount/100,'FM999G999G999G990') else to_char(p_amount/100.0,'FM999G999G990D00') end;
 insert into public.notifications(recipient_user_id,event_type,title,body,resource_type,resource_id)
 values(p_user,'referral.reward.earned',
   case when v_id then 'Bonus referral diterima' else 'Referral bonus earned' end,
   case when v_id then 'Bonus referral '||v_amt||' ditambahkan ke saldo pendapatan Anda ('||case when p_role='referrer' then 'teman yang Anda ajak mencapai milestone' else 'Anda mencapai milestone' end||').'
        else 'A referral bonus of '||v_amt||' was added to your earnings balance ('||case when p_role='referrer' then 'a friend you referred reached a milestone' else 'you reached a milestone' end||').' end,
   'referral_reward',p_reward);
end $$;

-- Core evaluation: awards every milestone the referred freelancer has reached and that is not yet awarded. Idempotent.
create or replace function public._referral_evaluate(p_referee uuid) returns integer language plpgsql security definer set search_path=pg_catalog,public as $$
declare r record; m record; v_ms bigint; v_n int:=0; v_reward uuid; v_tx uuid; v_role text; v_user uuid; v_amount bigint;
begin
 select * into r from public.referrals where referee_user_id=p_referee and status='active' for update;
 if r.id is null then return 0; end if;
 if exists(select 1 from public.profiles where id in (r.referrer_user_id,r.referee_user_id) and status<>'active') then return 0; end if;
 v_ms:=public.referral_approved_ms(p_referee);
 for m in select * from public.referral_program_milestones where program_id=r.program_id and approved_minutes::bigint*60000<=v_ms order by sequence loop
   foreach v_role in array array['referrer','referee'] loop
     v_amount:=case when v_role='referrer' then m.referrer_reward_minor else m.referee_reward_minor end;
     v_user:=case when v_role='referrer' then r.referrer_user_id else r.referee_user_id end;
     continue when v_amount<=0;
     continue when exists(select 1 from public.referral_rewards where referral_id=r.id and milestone_sequence=m.sequence and beneficiary_role=v_role);
     v_reward:=gen_random_uuid();
     v_tx:=public.post_ledger_transaction(r.region,r.currency,'referral_reward','referral_reward',v_reward,'referral_reward:'||r.id||':'||m.sequence||':'||v_role,
       'Referral milestone '||m.sequence||' ('||v_role||')',
       jsonb_build_array(
         jsonb_build_object('owner_type','platform','owner_id','','account_type','platform_referral_expense','direction','debit','amount_minor',v_amount),
         jsonb_build_object('owner_type','freelancer','owner_id',v_user,'account_type','freelancer_payable','direction','credit','amount_minor',v_amount)));
     insert into public.referral_rewards(id,referral_id,milestone_sequence,approved_minutes,beneficiary_role,beneficiary_user_id,region,currency,amount_minor,
       approved_ms_at_award,ledger_transaction_id)
       values(v_reward,r.id,m.sequence,m.approved_minutes,v_role,v_user,r.region,r.currency,v_amount,v_ms,v_tx);
     perform public._referral_notify(v_user,v_amount,r.currency,v_role,v_reward);
     v_n:=v_n+1;
   end loop;
 end loop;
 return v_n;
end $$;

-- Every acceptance (or dispute adjustment) re-evaluates the contributor's referral. Failures never block QA acceptance:
-- they are recorded and can be retried by an administrator or by the freelancer refreshing the referral page.
create or replace function public.referral_on_acceptance() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if not exists(select 1 from public.referrals where referee_user_id=new.contributor_user_id and status='active') then return null; end if;
 begin
   perform public._referral_evaluate(new.contributor_user_id);
 exception when others then
   insert into public.referral_evaluation_issues(referee_user_id,detail) values(new.contributor_user_id,left(sqlstate||': '||sqlerrm,500));
 end;
 return null;
end $$;
drop trigger if exists acceptance_records_referral on public.acceptance_records;
create trigger acceptance_records_referral after insert on public.acceptance_records for each row execute function public.referral_on_acceptance();

-- 5. Freelancer operations ----------------------------------------------------------------------------------------
create or replace function public.referral_my_code() returns text language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_code text; v_alpha text:='ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; i int;
begin
 if auth.uid() is null then raise exception 'authentication required' using errcode='42501'; end if;
 select code into v_code from public.referral_codes where user_id=auth.uid();
 if v_code is not null then return v_code; end if;
 if not exists(select 1 from public.freelancer_profiles where user_id=auth.uid()) then
   raise exception 'complete your freelancer profile to get a referral code' using errcode='55000'; end if;
 if exists(select 1 from public.profiles where id=auth.uid() and status<>'active') then raise exception 'account is not active' using errcode='42501'; end if;
 for attempt in 1..20 loop
   v_code:='';
   for i in 1..8 loop v_code:=v_code||substr(v_alpha,1+floor(random()*32)::int,1); end loop;
   begin
     insert into public.referral_codes(user_id,code) values(auth.uid(),v_code);
     return v_code;
   exception when unique_violation then
     select code into v_code from public.referral_codes where user_id=auth.uid();
     if v_code is not null then return v_code; end if;
   end;
 end loop;
 raise exception 'could not allocate a referral code' using errcode='55000';
end $$;

create or replace function public.referral_claim(p_code text) returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_me uuid:=auth.uid(); c record; v_region text; v_ref_region text; p record; v_created timestamptz; v_id uuid;
begin
 if v_me is null then raise exception 'authentication required' using errcode='42501'; end if;
 if exists(select 1 from public.referrals where referee_user_id=v_me) then raise exception 'a referral code was already applied to this account' using errcode='23505'; end if;
 select * into c from public.referral_codes where code=upper(btrim(p_code)) and status='active';
 if c.user_id is null then raise exception 'referral code not found' using errcode='P0002'; end if;
 if c.user_id=v_me then raise exception 'you cannot use your own referral code' using errcode='23514'; end if;
 if exists(select 1 from public.referrals where referrer_user_id=v_me and referee_user_id=c.user_id) then
   raise exception 'mutual referrals are not allowed' using errcode='23514'; end if;
 v_region:=public.referral_region_of(v_me);
 if v_region is null then raise exception 'complete your freelancer profile before applying a referral code' using errcode='55000'; end if;
 v_ref_region:=public.referral_region_of(c.user_id);
 if v_ref_region is distinct from v_region then raise exception 'referral codes apply only within the same payment region' using errcode='23514'; end if;
 if exists(select 1 from public.profiles where id in (v_me,c.user_id) and status<>'active') then raise exception 'account is not active' using errcode='42501'; end if;
 select * into p from public.referral_programs where region=v_region and status='active';
 if p.id is null then raise exception 'no referral program is active in your region' using errcode='55000'; end if;
 select created_at into v_created from public.profiles where id=v_me;
 if v_created < now()-make_interval(days=>p.attribution_window_days) then
   raise exception 'the period to apply a referral code has ended for this account' using errcode='23514'; end if;
 if public.referral_approved_ms(v_me)>0 then raise exception 'a referral code must be applied before your first approved work' using errcode='23514'; end if;
 insert into public.referrals(program_id,referrer_user_id,referee_user_id,code,region,currency)
   values(p.id,c.user_id,v_me,c.code,v_region,p.currency) returning id into v_id;
 insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
   values(v_me,'referral.claimed','referral',v_id,jsonb_build_object('program_id',p.id,'region',v_region));
 return jsonb_build_object('id',v_id,'program_id',p.id,'region',v_region,'currency',p.currency);
end $$;

-- Re-checks the referrals the caller takes part in (catch-up after an earlier evaluation issue). Idempotent.
create or replace function public.referral_refresh_mine() returns integer language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_n int:=0; v_referee uuid;
begin
 if auth.uid() is null then raise exception 'authentication required' using errcode='42501'; end if;
 for v_referee in select referee_user_id from public.referrals where status='active' and (referrer_user_id=auth.uid() or referee_user_id=auth.uid()) loop
   v_n:=v_n+public._referral_evaluate(v_referee);
 end loop;
 return v_n;
end $$;

create or replace function public._referral_milestones_json(p_program uuid) returns jsonb language sql stable security definer set search_path=pg_catalog,public as $$
 select coalesce(jsonb_agg(jsonb_build_object('sequence',sequence,'approved_minutes',approved_minutes,'referrer_reward_minor',referrer_reward_minor,
   'referee_reward_minor',referee_reward_minor) order by sequence),'[]'::jsonb) from public.referral_program_milestones where program_id=p_program
$$;

-- Freelancer dashboard data. Friends are shown by first name only, with their approved-hour progress (no earnings).
create or replace function public.referral_overview() returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public as $$
declare v_me uuid:=auth.uid(); v_region text; v_prog record; v_mine record; v_window_open boolean:=false;
begin
 if v_me is null then raise exception 'authentication required' using errcode='42501'; end if;
 v_region:=public.referral_region_of(v_me);
 select * into v_prog from public.referral_programs where region=v_region and status='active';
 select r.*,split_part(coalesce(pr.display_name,''),' ',1) referrer_name into v_mine from public.referrals r join public.profiles pr on pr.id=r.referrer_user_id where r.referee_user_id=v_me;
 if v_prog.id is not null and v_mine.id is null then
   v_window_open:=(select created_at>=now()-make_interval(days=>v_prog.attribution_window_days) from public.profiles where id=v_me)
     and public.referral_approved_ms(v_me)=0;
 end if;
 return jsonb_build_object(
  'region',v_region,
  'code',(select code from public.referral_codes where user_id=v_me and status='active'),
  'program',case when v_prog.id is null then null else jsonb_build_object('id',v_prog.id,'currency',v_prog.currency,'attribution_window_days',v_prog.attribution_window_days,
     'terms_summary',v_prog.terms_summary,'activated_at',v_prog.activated_at,'milestones',public._referral_milestones_json(v_prog.id)) end,
  'can_apply_code',v_window_open,
  'referred_by',case when v_mine.id is null then null else jsonb_build_object('id',v_mine.id,'referrer_first_name',v_mine.referrer_name,'status',v_mine.status,
     'currency',v_mine.currency,'approved_ms',public.referral_approved_ms(v_me),'created_at',v_mine.created_at,
     'milestones',public._referral_milestones_json(v_mine.program_id)) end,
  'friends',coalesce((select jsonb_agg(jsonb_build_object('id',r.id,'first_name',split_part(coalesce(pr.display_name,''),' ',1),'status',r.status,'currency',r.currency,
       'approved_ms',public.referral_approved_ms(r.referee_user_id),'created_at',r.created_at,'milestones',public._referral_milestones_json(r.program_id),
       'earned_minor',coalesce((select sum(w.amount_minor) from public.referral_rewards w where w.referral_id=r.id and w.beneficiary_user_id=v_me and w.status='earned'),0))
       order by r.created_at desc) from public.referrals r join public.profiles pr on pr.id=r.referee_user_id where r.referrer_user_id=v_me),'[]'::jsonb),
  'rewards',coalesce((select jsonb_agg(jsonb_build_object('id',w.id,'milestone_sequence',w.milestone_sequence,'approved_minutes',w.approved_minutes,
       'role',w.beneficiary_role,'amount_minor',w.amount_minor,'currency',w.currency,'status',w.status,'created_at',w.created_at) order by w.created_at desc)
       from public.referral_rewards w where w.beneficiary_user_id=v_me),'[]'::jsonb),
  'totals',coalesce((select jsonb_agg(jsonb_build_object('currency',currency,'earned_minor',earned,'voided_minor',voided))
       from (select currency,sum(amount_minor) filter(where status='earned') earned,coalesce(sum(amount_minor) filter(where status='voided'),0) voided
             from public.referral_rewards where beneficiary_user_id=v_me group by currency) t),'[]'::jsonb));
end $$;

-- 6. Administration ------------------------------------------------------------------------------------------------
create or replace function public.referral_program_save(p_program_id uuid,p_region text,p_window integer,p_terms text,p_milestones jsonb) returns uuid
language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_id uuid; v_currency text; m jsonb; v_seq int:=0;
begin
 if auth.uid() is null or not public.has_permission('platform.global.manage',null) then raise exception 'platform configuration authority required' using errcode='42501'; end if;
 select currency into v_currency from public.payment_regions where region=p_region;
 if v_currency is null then raise exception 'unknown payment region' using errcode='22023'; end if;
 if jsonb_typeof(p_milestones)<>'array' or jsonb_array_length(p_milestones) not between 1 and 10 then
   raise exception 'between 1 and 10 milestones are required' using errcode='22023'; end if;
 if p_program_id is null then
   insert into public.referral_programs(region,currency,attribution_window_days,terms_summary,created_by)
     values(p_region,v_currency,p_window,coalesce(p_terms,''),auth.uid()) returning id into v_id;
 else
   update public.referral_programs set region=p_region,currency=v_currency,attribution_window_days=p_window,terms_summary=coalesce(p_terms,'')
     where id=p_program_id and status='draft' returning id into v_id;
   if v_id is null then raise exception 'only draft referral programs can be edited' using errcode='55000'; end if;
   delete from public.referral_program_milestones where program_id=v_id;
 end if;
 for m in select * from jsonb_array_elements(p_milestones) loop
   v_seq:=v_seq+1;
   insert into public.referral_program_milestones(program_id,sequence,approved_minutes,referrer_reward_minor,referee_reward_minor)
     values(v_id,v_seq,(m->>'approved_minutes')::int,(m->>'referrer_reward_minor')::bigint,(m->>'referee_reward_minor')::bigint);
 end loop;
 insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
   values(auth.uid(),'referral.program.saved','referral_program',v_id,jsonb_build_object('region',p_region,'window_days',p_window,'milestones',p_milestones));
 return v_id;
end $$;

create or replace function public.referral_program_activate(p_program_id uuid) returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare p record; v_bad int;
begin
 if auth.uid() is null or not public.has_permission('platform.global.manage',null) then raise exception 'platform configuration authority required' using errcode='42501'; end if;
 select * into p from public.referral_programs where id=p_program_id for update;
 if p.id is null then raise exception 'referral program not found' using errcode='P0002'; end if;
 if p.status<>'draft' then raise exception 'only a draft referral program can be activated' using errcode='55000'; end if;
 if not exists(select 1 from public.referral_program_milestones where program_id=p.id) then raise exception 'add at least one milestone' using errcode='23514'; end if;
 select count(*) into v_bad from (select approved_minutes,lag(approved_minutes) over(order by sequence) prev from public.referral_program_milestones where program_id=p.id) x
   where prev is not null and approved_minutes<=prev;
 if v_bad>0 then raise exception 'milestone thresholds must increase' using errcode='23514'; end if;
 update public.referral_programs set status='retired',retired_at=now() where region=p.region and status='active';
 update public.referral_programs set status='active',activated_at=now(),activated_by=auth.uid() where id=p.id;
 insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
   values(auth.uid(),'referral.program.activated','referral_program',p.id,jsonb_build_object('region',p.region));
 return jsonb_build_object('id',p.id,'status','active');
end $$;

create or replace function public.referral_program_retire(p_program_id uuid) returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if auth.uid() is null or not public.has_permission('platform.global.manage',null) then raise exception 'platform configuration authority required' using errcode='42501'; end if;
 update public.referral_programs set status='retired',retired_at=now() where id=p_program_id and status='active';
 if not found then raise exception 'only an active referral program can be retired' using errcode='55000'; end if;
 insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata) values(auth.uid(),'referral.program.retired','referral_program',p_program_id,'{}');
 return jsonb_build_object('id',p_program_id,'status','retired');
end $$;

create or replace function public.referral_program_delete_draft(p_program_id uuid) returns void language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if auth.uid() is null or not public.has_permission('platform.global.manage',null) then raise exception 'platform configuration authority required' using errcode='42501'; end if;
 delete from public.referral_programs where id=p_program_id and status='draft';
 if not found then raise exception 'only draft referral programs can be deleted' using errcode='55000'; end if;
end $$;

create or replace function public.referral_admin_overview(p_limit integer,p_offset integer) returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public as $$
begin
 if auth.uid() is null or not (public.has_permission('platform.global.manage',null) or public.has_permission('finance.payments.manage',null)) then
   raise exception 'referral administration authority required' using errcode='42501'; end if;
 return jsonb_build_object(
  'programs',coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'region',p.region,'currency',p.currency,'status',p.status,'attribution_window_days',p.attribution_window_days,
     'terms_summary',p.terms_summary,'activated_at',p.activated_at,'retired_at',p.retired_at,'created_at',p.created_at,'milestones',public._referral_milestones_json(p.id),
     'referrals',(select count(*) from public.referrals r where r.program_id=p.id)) order by p.created_at desc) from public.referral_programs p),'[]'::jsonb),
  'totals',coalesce((select jsonb_agg(jsonb_build_object('currency',currency,'earned_minor',earned,'voided_minor',voided,'rewards',n)) from
     (select currency,coalesce(sum(amount_minor) filter(where status='earned'),0) earned,coalesce(sum(amount_minor) filter(where status='voided'),0) voided,count(*) n
      from public.referral_rewards group by currency) t),'[]'::jsonb),
  'referral_count',(select count(*) from public.referrals),
  'open_issues',(select count(*) from public.referral_evaluation_issues where created_at>now()-interval '30 days'),
  'referrals',coalesce((select jsonb_agg(x order by x->>'created_at' desc) from (
     select jsonb_build_object('id',r.id,'status',r.status,'region',r.region,'currency',r.currency,'created_at',r.created_at,'void_reason',r.void_reason,
       'referrer',jsonb_build_object('user_id',a.id,'display_name',a.display_name),'referee',jsonb_build_object('user_id',b.id,'display_name',b.display_name),
       'approved_ms',public.referral_approved_ms(r.referee_user_id),
       'rewards',coalesce((select jsonb_agg(jsonb_build_object('id',w.id,'milestone_sequence',w.milestone_sequence,'role',w.beneficiary_role,'amount_minor',w.amount_minor,
          'status',w.status,'created_at',w.created_at) order by w.milestone_sequence,w.beneficiary_role) from public.referral_rewards w where w.referral_id=r.id),'[]'::jsonb)) x
     from public.referrals r join public.profiles a on a.id=r.referrer_user_id join public.profiles b on b.id=r.referee_user_id
     order by r.created_at desc limit least(greatest(p_limit,1),200) offset greatest(p_offset,0)) s),'[]'::jsonb));
end $$;

-- Stops future bonuses for a referral (e.g. abuse). Bonuses already paid are voided separately.
create or replace function public.referral_void(p_referral_id uuid,p_reason text) returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if auth.uid() is null or not (public.has_permission('platform.global.manage',null) or public.has_permission('finance.payments.manage',null)) then
   raise exception 'referral administration authority required' using errcode='42501'; end if;
 update public.referrals set status='void',void_reason=btrim(p_reason),voided_by=auth.uid(),voided_at=now() where id=p_referral_id and status='active';
 if not found then raise exception 'only an active referral can be voided' using errcode='55000'; end if;
 insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata) values(auth.uid(),'referral.voided','referral',p_referral_id,jsonb_build_object('reason',p_reason));
 return jsonb_build_object('id',p_referral_id,'status','void');
end $$;

-- Reverses one paid bonus with a compensating ledger entry. Fails when the freelancer's payable no longer covers it.
create or replace function public.referral_reward_void(p_reward_id uuid,p_reason text) returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare w record; v_tx uuid;
begin
 if auth.uid() is null or not public.has_permission('finance.payments.manage',null) then raise exception 'finance authority required' using errcode='42501'; end if;
 select * into w from public.referral_rewards where id=p_reward_id for update;
 if w.id is null then raise exception 'referral bonus not found' using errcode='P0002'; end if;
 if w.status<>'earned' then raise exception 'this referral bonus was already voided' using errcode='55000'; end if;
 if w.beneficiary_user_id=auth.uid() then raise exception 'you cannot void your own referral bonus' using errcode='42501'; end if;
 v_tx:=public.post_ledger_transaction(w.region,w.currency,'referral_reward_reversal','referral_reward',w.id,'referral_reward:'||w.id||':void',
   'Referral bonus voided',jsonb_build_array(
     jsonb_build_object('owner_type','freelancer','owner_id',w.beneficiary_user_id,'account_type','freelancer_payable','direction','debit','amount_minor',w.amount_minor),
     jsonb_build_object('owner_type','platform','owner_id','','account_type','platform_referral_expense','direction','credit','amount_minor',w.amount_minor)));
 update public.referral_rewards set status='voided',void_ledger_transaction_id=v_tx,void_reason=btrim(p_reason),voided_by=auth.uid(),voided_at=now() where id=w.id;
 insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
   values(auth.uid(),'referral.reward.voided','referral_reward',w.id,jsonb_build_object('reason',p_reason,'amount_minor',w.amount_minor,'currency',w.currency));
 return jsonb_build_object('id',w.id,'status','voided');
end $$;

create or replace function public.referral_admin_reevaluate(p_referral_id uuid) returns integer language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_referee uuid;
begin
 if auth.uid() is null or not (public.has_permission('platform.global.manage',null) or public.has_permission('finance.payments.manage',null)) then
   raise exception 'referral administration authority required' using errcode='42501'; end if;
 select referee_user_id into v_referee from public.referrals where id=p_referral_id;
 if v_referee is null then raise exception 'referral not found' using errcode='P0002'; end if;
 return public._referral_evaluate(v_referee);
end $$;

-- 7. Privileges ------------------------------------------------------------------------------------------------------
revoke all on function public.referral_program_guard(),public.referral_milestone_guard(),public.referral_record_guard(),public.referral_on_acceptance(),
  public.referral_region_of(uuid),public.referral_approved_ms(uuid),public._referral_notify(uuid,bigint,text,text,uuid),public._referral_evaluate(uuid),
  public._referral_milestones_json(uuid),public.referral_my_code(),public.referral_claim(text),public.referral_refresh_mine(),public.referral_overview(),
  public.referral_program_save(uuid,text,integer,text,jsonb),public.referral_program_activate(uuid),public.referral_program_retire(uuid),
  public.referral_program_delete_draft(uuid),public.referral_admin_overview(integer,integer),public.referral_void(uuid,text),
  public.referral_reward_void(uuid,text),public.referral_admin_reevaluate(uuid)
 from public,anon,authenticated;
grant execute on function public.referral_my_code(),public.referral_claim(text),public.referral_refresh_mine(),public.referral_overview(),
  public.referral_program_save(uuid,text,integer,text,jsonb),public.referral_program_activate(uuid),public.referral_program_retire(uuid),
  public.referral_program_delete_draft(uuid),public.referral_admin_overview(integer,integer),public.referral_void(uuid,text),
  public.referral_reward_void(uuid,text),public.referral_admin_reevaluate(uuid)
 to egvox_api;

commit;
