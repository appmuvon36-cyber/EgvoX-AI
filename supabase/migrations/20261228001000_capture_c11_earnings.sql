-- EgvoX Capture C11: earnings come from the existing acceptance records and ledger; no second ledger and no new table.
-- 1. Two postings at the same time could each pass the balance check and overdraw an account together. They now take turns.
-- 2. A recording submitted after the evidence deadline tells the reviewer that its automated evidence is missing (C10, FR-C-63).
begin;

-- The Phase 17 function; only the account lock is new.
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
  -- Postings that share an account wait here for each other, so the check below sees what the other one posted.
  perform 1 from public.ledger_accounts a where a.owner_type<>'platform'
    and a.id in (select e.account_id from public.ledger_entries e where e.transaction_id=v_tx) order by a.id for no key update;
  for v_account,v_balance in select b.account_id,b.balance_minor from public.ledger_account_balances b
      join public.ledger_entries e on e.account_id=b.account_id where e.transaction_id=v_tx and b.owner_type<>'platform' loop
    if v_balance<0 then raise exception 'insufficient settled funds for this posting' using errcode='23514'; end if;
  end loop;
  return v_tx;
end; $$;

-- The C10 function; an item without evidence is new. The first reader of the evidence is still never the contributor.
create or replace function public.capture_review_evaluations(p_review_id uuid) returns table(item_id uuid,evaluation jsonb)
language sql stable security definer set search_path=pg_catalog,public as $$
 select i.id,case when e.id is null then jsonb_build_object('id',null,'full_review',true,'hidden',false,'class','REVIEW_REQUIRED',
     'reason_codes',jsonb_build_array('evidence_unavailable'),'gates','[]'::jsonb,'policy_version_id',t.qa_policy_version_id,'created_at',null)
   when s.hidden then jsonb_build_object('id',e.id,'full_review',true,'hidden',true)
   else jsonb_build_object('id',e.id,'full_review',s.full_review,'hidden',false,'class',e.class,'reason_codes',e.result->'reason_codes','gates',e.result->'gates',
     'policy_version_id',e.policy_version_id,'created_at',e.created_at) end
  from public.qa_reviews r join public.qa_review_items i on i.review_id=r.id
  left join public.capture_recordings c on c.media_file_id=i.media_file_id
  left join public.capture_tasks t on t.id=c.task_id
  left join lateral (select x.* from public.capture_qa_evaluations x where x.version_id=i.version_id order by x.created_at desc,x.evaluator_version desc limit 1) e on true
  left join public.capture_qa_policies p on p.id=e.policy_version_id
  cross join lateral (select coalesce(case when jsonb_typeof(p.policy#>'{routing,full_review_permille}')='number'
    then mod(abs(hashtextextended(e.version_id::text||p.id::text,0)::numeric),1000)<(p.policy#>>'{routing,full_review_permille}')::int end,true) full_review) q
  cross join lateral (select q.full_review,q.full_review and i.status='pending' and e.class not in ('POLICY_BLOCKED','PROCESSING_FAILED') hidden) s
  where r.id=p_review_id and r.contributor_user_id<>auth.uid() and (e.id is not null or t.qa_policy_version_id is not null)
   and (public.has_permission('qa.review',null) or public.has_permission('qa.operations.manage',null) or public.has_permission('dispute.manage',null)
    or public.has_permission('vendor.qa.manage',r.organization_id)
    or exists(select 1 from public.qa_assignments a where a.review_id=r.id and a.reviewer_user_id=auth.uid() and a.status in ('assigned','reviewing')))
$$;

commit;
