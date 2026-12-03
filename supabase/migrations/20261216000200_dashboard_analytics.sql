-- Persona dashboards (KPIs, monthly series, status breakdowns, recent transactions) computed from real records only.
-- One SECURITY DEFINER entry point per scope with an explicit authority check; nothing is estimated or synthesized.
-- Money is reported per currency in integer minor units. Months are calendar months in UTC.
begin;

create or replace function public._dash_months(p_months integer) returns table(m date)
language sql stable set search_path=pg_catalog,public as $$
 select (date_trunc('month',now() at time zone 'utc') - make_interval(months=>g))::date
 from generate_series(greatest(least(coalesce(p_months,6),24),1)-1,0,-1) g $$;

-- Monthly money series: rows (month, currency, value) -> [{month,currency,value}] with zero-filled months per currency.
create or replace function public._dash_series(p_rows jsonb,p_months integer) returns jsonb
language sql stable set search_path=pg_catalog,public as $$
 with r as (select (x->>'month')::date m,x->>'currency' c,(x->>'value')::bigint v from jsonb_array_elements(coalesce(p_rows,'[]'::jsonb)) x),
 cur as (select distinct c from r where c is not null),
 grid as (select mm.m,cur.c from public._dash_months(p_months) mm cross join cur)
 select coalesce(jsonb_agg(jsonb_build_object('month',to_char(g.m,'YYYY-MM'),'currency',g.c,'value',coalesce((select sum(v) from r where r.m=g.m and r.c is not distinct from g.c),0))
   order by g.c,g.m),'[]'::jsonb) from grid g $$;

-- Monthly count series (no currency).
create or replace function public._dash_counts(p_dates timestamptz[],p_months integer) returns jsonb
language sql stable set search_path=pg_catalog,public as $$
 select coalesce(jsonb_agg(jsonb_build_object('month',to_char(mm.m,'YYYY-MM'),'value',
   (select count(*) from unnest(coalesce(p_dates,'{}')) d where date_trunc('month',d at time zone 'utc')::date=mm.m)) order by mm.m),'[]'::jsonb)
 from public._dash_months(p_months) mm $$;

create or replace function public.dashboard_analytics(p_scope text,p_org uuid default null,p_months integer default 6) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public as $$
declare u uuid := auth.uid(); v_from timestamptz; out jsonb; v_money boolean;
begin
 if u is null then raise exception 'authentication required' using errcode='42501'; end if;
 p_months := greatest(least(coalesce(p_months,6),24),1);
 v_from := (date_trunc('month',now() at time zone 'utc') - make_interval(months=>p_months-1)) at time zone 'utc';

 if p_scope='freelancer' then
   if not exists(select 1 from public.freelancer_profiles where user_id=u) then raise exception 'freelancer profile required' using errcode='42501'; end if;
   with fa as (select a.id,a.account_type,a.currency,a.normal_side from public.ledger_accounts a where a.owner_type='freelancer' and a.owner_id=u),
   fe as (select e.*,t.kind,t.reference_type,t.created_at tx_at,fa.account_type,fa.currency from public.ledger_entries e join fa on fa.id=e.account_id
          join public.ledger_transactions t on t.id=e.transaction_id)
   select jsonb_build_object(
     'money',(select coalesce(jsonb_agg(jsonb_build_object('currency',c,
        'payable_minor',(select coalesce(sum(case when direction='credit' then amount_minor else -amount_minor end),0) from fe where currency=c and account_type='freelancer_payable'),
        'in_progress_minor',(select coalesce(sum(case when direction='credit' then amount_minor else -amount_minor end),0) from fe where currency=c and account_type='payout_pending'),
        'earned_minor',(select coalesce(sum(amount_minor),0) from fe where currency=c and account_type='freelancer_payable' and direction='credit' and reference_type<>'payout'),
        'paid_out_minor',(select coalesce(sum(amount_minor),0) from public.payouts where freelancer_user_id=u and currency=c and status='paid'))),'[]'::jsonb)
        from (select distinct currency::text c from fa) cc),
     'series',jsonb_build_object(
        'earnings',public._dash_series((select jsonb_agg(jsonb_build_object('month',date_trunc('month',tx_at at time zone 'utc')::date,'currency',currency,'value',amount_minor))
            from fe where account_type='freelancer_payable' and direction='credit' and reference_type<>'payout' and tx_at>=v_from),p_months),
        'payouts',public._dash_series((select jsonb_agg(jsonb_build_object('month',date_trunc('month',coalesce(paid_at,updated_at) at time zone 'utc')::date,'currency',currency,'value',amount_minor))
            from public.payouts where freelancer_user_id=u and status='paid' and coalesce(paid_at,updated_at)>=v_from),p_months),
        'accepted_units',(select public._dash_counts(array_agg(created_at),p_months) from public.acceptance_records where contributor_user_id=u and created_at>=v_from)),
     'breakdowns',jsonb_build_object(
        'work_orders',(select coalesce(jsonb_object_agg(status,n),'{}'::jsonb) from (select status,count(*) n from public.work_orders where freelancer_user_id=u group by status) x),
        'qa_reviews',(select coalesce(jsonb_object_agg(status,n),'{}'::jsonb) from (select status,count(*) n from public.qa_reviews where contributor_user_id=u group by status) x),
        'annotation_tasks',(select coalesce(jsonb_object_agg(status,n),'{}'::jsonb) from (select status,count(*) n from public.annotation_tasks where annotator_user_id=u group by status) x),
        'payouts',(select coalesce(jsonb_object_agg(status,n),'{}'::jsonb) from (select status,count(*) n from public.payouts where freelancer_user_id=u group by status) x)),
     'totals',jsonb_build_object(
        'accepted_units',(select coalesce(sum(units_milli),0)/1000.0 from public.acceptance_records where contributor_user_id=u),
        'accepted_annotation_tasks',(select count(*) from public.annotation_acceptances where annotator_user_id=u)),
     'transactions',(select coalesce(jsonb_agg(x order by x->>'at' desc),'[]'::jsonb) from (select jsonb_build_object('at',tx_at,'kind',kind,'account',account_type,
        'direction',direction,'currency',currency,'amount_minor',amount_minor) x from fe order by tx_at desc,id desc limit 12) y)) into out;

 elsif p_scope='vendor' then
   if p_org is null or not public.has_permission('vendor.project.read',p_org) then raise exception 'vendor organization access required' using errcode='42501'; end if;
   v_money := public.has_permission('vendor.billing.read',p_org);
   with oa as (select a.id,a.account_type,a.currency from public.ledger_accounts a where a.owner_type='organization' and a.owner_id=p_org),
   oe as (select e.*,t.kind,t.created_at tx_at,oa.account_type,oa.currency from public.ledger_entries e join oa on oa.id=e.account_id
          join public.ledger_transactions t on t.id=e.transaction_id where v_money)
   select jsonb_build_object(
     'money_visible',v_money,
     'money',(select coalesce(jsonb_agg(jsonb_build_object('currency',c,
        'available_minor',(select coalesce(sum(case when direction='credit' then amount_minor else -amount_minor end),0) from oe where currency=c and account_type='recruiter_available'),
        'reserved_minor',(select coalesce(sum(case when direction='credit' then amount_minor else -amount_minor end),0) from oe where currency=c and account_type='recruiter_reserved'),
        'committed_minor',(select coalesce(sum(case when direction='credit' then amount_minor else -amount_minor end),0) from oe where currency=c and account_type='recruiter_committed'),
        'topups_minor',(select coalesce(sum(amount_minor),0) from oe where currency=c and kind='topup_settled' and direction='credit'),
        'spent_minor',(select coalesce(sum(amount_minor),0) from oe where currency=c and account_type='recruiter_committed' and direction='debit'),
        'refunded_minor',(select coalesce(sum(amount_minor),0) from oe where currency=c and kind='refund_succeeded' and direction='debit'))),'[]'::jsonb)
        from (select distinct currency::text c from oa where v_money) cc),
     'series',jsonb_build_object(
        'topups',public._dash_series((select jsonb_agg(jsonb_build_object('month',date_trunc('month',tx_at at time zone 'utc')::date,'currency',currency,'value',amount_minor))
            from oe where kind='topup_settled' and direction='credit' and tx_at>=v_from),p_months),
        'spend',public._dash_series((select jsonb_agg(jsonb_build_object('month',date_trunc('month',tx_at at time zone 'utc')::date,'currency',currency,'value',amount_minor))
            from oe where account_type='recruiter_committed' and direction='debit' and tx_at>=v_from),p_months),
        'accepted_units',(select public._dash_counts(array_agg(created_at),p_months) from public.acceptance_records where organization_id=p_org and created_at>=v_from)),
     'breakdowns',jsonb_build_object(
        'work_orders',(select coalesce(jsonb_object_agg(status,n),'{}'::jsonb) from (select status,count(*) n from public.work_orders where organization_id=p_org group by status) x),
        'projects',(select coalesce(jsonb_object_agg(status,n),'{}'::jsonb) from (select status,count(*) n from public.project_listings where organization_id=p_org group by status) x),
        'qa_reviews',(select coalesce(jsonb_object_agg(status,n),'{}'::jsonb) from (select status,count(*) n from public.qa_reviews where organization_id=p_org group by status) x),
        'annotation_tasks',(select coalesce(jsonb_object_agg(status,n),'{}'::jsonb) from (select status,count(*) n from public.annotation_tasks where organization_id=p_org group by status) x),
        'dataset_packages',(select coalesce(jsonb_object_agg(status,n),'{}'::jsonb) from (select status,count(*) n from public.dataset_packages where organization_id=p_org group by status) x)),
     'totals',jsonb_build_object('accepted_units',(select coalesce(sum(units_milli),0)/1000.0 from public.acceptance_records where organization_id=p_org)),
     'transactions',(select coalesce(jsonb_agg(x order by x->>'at' desc),'[]'::jsonb) from (select jsonb_build_object('at',tx_at,'kind',kind,'account',account_type,
        'direction',direction,'currency',currency,'amount_minor',amount_minor) x from oe order by tx_at desc,id desc limit 12) y)) into out;

 elsif p_scope='enterprise' then
   if p_org is null or not public.has_permission('enterprise.project.read',p_org) then raise exception 'enterprise organization access required' using errcode='42501'; end if;
   select jsonb_build_object(
     'money',(select coalesce(jsonb_agg(jsonb_build_object('currency',c,
        'invoiced_minor',(select coalesce(sum(total_minor),0) from public.enterprise_invoices where organization_id=p_org and currency=c and status<>'void'),
        'paid_minor',(select coalesce(sum(total_minor),0) from public.enterprise_invoices where organization_id=p_org and currency=c and status='paid'),
        'outstanding_minor',(select coalesce(sum(total_minor),0) from public.enterprise_invoices where organization_id=p_org and currency=c and status='issued'))),'[]'::jsonb)
        from (select distinct currency::text c from public.enterprise_invoices where organization_id=p_org) cc),
     'series',jsonb_build_object(
        'paid',public._dash_series((select jsonb_agg(jsonb_build_object('month',date_trunc('month',paid_at at time zone 'utc')::date,'currency',currency::text,'value',total_minor))
            from public.enterprise_invoices where organization_id=p_org and status='paid' and paid_at>=v_from),p_months),
        'invoiced',public._dash_series((select jsonb_agg(jsonb_build_object('month',date_trunc('month',created_at at time zone 'utc')::date,'currency',currency::text,'value',total_minor))
            from public.enterprise_invoices where organization_id=p_org and status<>'void' and created_at>=v_from),p_months),
        'deliveries',(select public._dash_counts(array_agg(created_at),p_months) from public.enterprise_deliveries where organization_id=p_org and created_at>=v_from)),
     'breakdowns',jsonb_build_object(
        'projects',(select coalesce(jsonb_object_agg(status,n),'{}'::jsonb) from (select status,count(*) n from public.official_projects where organization_id=p_org group by status) x),
        'milestones',(select coalesce(jsonb_object_agg(m.status,n),'{}'::jsonb) from (select m.status,count(*) n from public.official_project_milestones m join public.official_projects p on p.id=m.project_id
            where p.organization_id=p_org group by m.status) m),
        'deliveries',(select coalesce(jsonb_object_agg(status,n),'{}'::jsonb) from (select status,count(*) n from public.enterprise_deliveries where organization_id=p_org group by status) x),
        'invoices',(select coalesce(jsonb_object_agg(status,n),'{}'::jsonb) from (select status,count(*) n from public.enterprise_invoices where organization_id=p_org group by status) x)),
     'totals',jsonb_build_object(),
     'transactions',(select coalesce(jsonb_agg(x order by x->>'at' desc),'[]'::jsonb) from (select jsonb_build_object('at',coalesce(paid_at,created_at),'kind','enterprise_invoice_'||status,
        'reference',number,'direction',case when status='paid' then 'debit' else 'none' end,'currency',currency,'amount_minor',total_minor) x
        from public.enterprise_invoices where organization_id=p_org order by coalesce(paid_at,created_at) desc limit 12) y)) into out;

 elsif p_scope='platform' then
   if not public.has_permission('platform.reports.read',null) then raise exception 'platform reporting authority required' using errcode='42501'; end if;
   with fee as (select e.amount_minor,e.direction,t.created_at tx_at,a.currency::text currency from public.ledger_entries e join public.ledger_accounts a on a.id=e.account_id
           join public.ledger_transactions t on t.id=e.transaction_id
           where a.owner_type='platform' and a.account_type in ('platform_service_fee','platform_admin_fee','platform_transaction_fee','platform_managed_service_revenue')),
   gmv as (select coalesce(settled_at,updated_at) at_,currency::text currency,amount_minor from public.payment_orders where status in ('settled','partially_refunded','refunded')
           union all select decided_at,currency::text,amount_minor from public.enterprise_bank_settlements where status='approved'),
   outflow as (select coalesce(paid_at,updated_at) at_,currency::text currency,amount_minor from public.payouts where status='paid'
           union all select updated_at,currency::text,amount_minor from public.refunds where status='succeeded'),
   cur as (select currency from gmv union select currency from fee union select currency from outflow)
   select jsonb_build_object(
     'money',(select coalesce(jsonb_agg(jsonb_build_object('currency',c.currency,
        'gmv_minor',(select coalesce(sum(amount_minor),0) from gmv where currency=c.currency),
        'revenue_minor',(select coalesce(sum(case when direction='credit' then amount_minor else -amount_minor end),0) from fee where currency=c.currency),
        'outflow_minor',(select coalesce(sum(amount_minor),0) from outflow where currency=c.currency),
        'open_payouts_minor',(select coalesce(sum(amount_minor),0) from public.payouts where currency=c.currency and status in ('requested','queued','approved','pending_provider')))),'[]'::jsonb)
        from (select distinct currency from cur) c),
     'series',jsonb_build_object(
        'gmv',public._dash_series((select jsonb_agg(jsonb_build_object('month',date_trunc('month',at_ at time zone 'utc')::date,'currency',currency,'value',amount_minor)) from gmv where at_>=v_from),p_months),
        'revenue',public._dash_series((select jsonb_agg(jsonb_build_object('month',date_trunc('month',tx_at at time zone 'utc')::date,'currency',currency,
            'value',case when direction='credit' then amount_minor else -amount_minor end)) from fee where tx_at>=v_from),p_months),
        'outflow',public._dash_series((select jsonb_agg(jsonb_build_object('month',date_trunc('month',at_ at time zone 'utc')::date,'currency',currency,'value',amount_minor)) from outflow where at_>=v_from),p_months),
        'signups',(select public._dash_counts(array_agg(created_at),p_months) from public.profiles where created_at>=v_from)),
     'breakdowns',jsonb_build_object(
        'work_orders',(select coalesce(jsonb_object_agg(status,n),'{}'::jsonb) from (select status,count(*) n from public.work_orders group by status) x),
        'projects',(select coalesce(jsonb_object_agg(status,n),'{}'::jsonb) from (select status,count(*) n from public.project_listings group by status) x),
        'official_projects',(select coalesce(jsonb_object_agg(status,n),'{}'::jsonb) from (select status,count(*) n from public.official_projects group by status) x),
        'payouts',(select coalesce(jsonb_object_agg(status,n),'{}'::jsonb) from (select status,count(*) n from public.payouts group by status) x),
        'organizations',(select coalesce(jsonb_object_agg(kind,n),'{}'::jsonb) from (select kind,count(*) n from public.organizations group by kind) x)),
     'totals',jsonb_build_object('users',(select count(*) from public.profiles),'freelancers',(select count(*) from public.freelancer_profiles),
        'organizations',(select count(*) from public.organizations),'accepted_units',(select coalesce(sum(units_milli),0)/1000.0 from public.acceptance_records)),
     'transactions',(select coalesce(jsonb_agg(x order by x->>'at' desc),'[]'::jsonb) from (select jsonb_build_object('at',t.created_at,'kind',t.kind,'currency',t.currency,'region',t.region,
        'amount_minor',(select coalesce(sum(amount_minor),0) from public.ledger_entries e where e.transaction_id=t.id and e.direction='debit')) x
        from public.ledger_transactions t order by t.created_at desc limit 15) y)) into out;

 elsif p_scope='dataops' then
   if not (public.has_permission('platform.reports.read',null) or public.has_permission('platform.oversight.read',null)) then
     raise exception 'operations reporting authority required' using errcode='42501'; end if;
   select jsonb_build_object(
     'money',jsonb_build_array(),
     'series',jsonb_build_object(
        'uploads',(select public._dash_counts(array_agg(created_at),p_months) from public.media_file_versions where created_at>=v_from),
        'qa_decisions',(select public._dash_counts(array_agg(created_at),p_months) from public.qa_decisions where created_at>=v_from),
        'annotation_accepted',(select public._dash_counts(array_agg(created_at),p_months) from public.annotation_acceptances where created_at>=v_from),
        'packages_delivered',(select public._dash_counts(array_agg(delivered_at),p_months) from public.dataset_packages where delivered_at>=v_from)),
     'breakdowns',jsonb_build_object(
        'media',(select coalesce(jsonb_object_agg(status,n),'{}'::jsonb) from (select status,count(*) n from public.media_file_versions where deleted_at is null group by status) x),
        'qa_reviews',(select coalesce(jsonb_object_agg(status,n),'{}'::jsonb) from (select status,count(*) n from public.qa_reviews group by status) x),
        'annotation_tasks',(select coalesce(jsonb_object_agg(status,n),'{}'::jsonb) from (select status,count(*) n from public.annotation_tasks group by status) x),
        'dataset_packages',(select coalesce(jsonb_object_agg(status,n),'{}'::jsonb) from (select status,count(*) n from public.dataset_packages group by status) x),
        'official_projects',(select coalesce(jsonb_object_agg(status,n),'{}'::jsonb) from (select status,count(*) n from public.official_projects group by status) x)),
     'totals',jsonb_build_object('accepted_units',(select coalesce(sum(units_milli),0)/1000.0 from public.acceptance_records),
        'media_bytes',(select coalesce(sum(size_bytes),0) from public.media_file_versions where deleted_at is null)),
     'transactions',jsonb_build_array()) into out;
 else
   raise exception 'unknown dashboard scope' using errcode='22023';
 end if;
 return out || jsonb_build_object('scope',p_scope,'months',p_months,'generated_at',now());
end $$;

revoke all on function public._dash_months(integer),public._dash_series(jsonb,integer),public._dash_counts(timestamptz[],integer),
  public.dashboard_analytics(text,uuid,integer) from public,anon,authenticated;
grant execute on function public.dashboard_analytics(text,uuid,integer) to egvox_api;

commit;
