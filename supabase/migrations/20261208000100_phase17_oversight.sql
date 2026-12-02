-- Phase 17 — Operations oversight: cross-organization Work Order and project oversight (read-only), searchable audit log
-- viewer, and operational reports computed from real records. Master PRD v1.3 Phase 17 (order oversight, project oversight,
-- audit, reports; exit: platform operations administer the business without direct database editing), §2.1-2.2, AGENTS.md §4
-- (no fabricated metrics; empty results stay empty), §6 (no user-editable metadata for authorization).
-- No new tables. Read paths are restricted SECURITY DEFINER functions callable by the API role only; each checks a platform
-- permission (platform roles require recent MFA through has_permission). Identities shown to operations are public handles,
-- organization legal names and platform staff display names; no contact details, storage keys or documents.
begin;

-- 1. Permissions ---------------------------------------------------------------------------------------------------------------
insert into public.permissions(id,description) values
 ('platform.oversight.read','Read cross-organization Work Orders, offers, funding and projects for platform oversight'),
 ('platform.reports.read','Read operational reports computed from platform records')
on conflict(id) do update set description=excluded.description;
insert into public.role_permissions(role_id,permission_id)
select r,p from (values
 ('super_admin','platform.oversight.read'),('platform_project_manager','platform.oversight.read'),('data_operations','platform.oversight.read'),
 ('finance_operator','platform.oversight.read'),('trust_safety','platform.oversight.read'),('compliance_officer','platform.oversight.read'),
 ('super_admin','platform.reports.read'),('platform_project_manager','platform.reports.read'),('data_operations','platform.reports.read'),
 ('finance_operator','platform.reports.read'),('compliance_officer','platform.reports.read'),
 ('compliance_officer','platform.audit.read'),('trust_safety','platform.audit.read')) v(r,p)
on conflict do nothing;

-- 2. Work Order oversight ---------------------------------------------------------------------------------------------------------
create or replace function public.oversight_work_orders(p_status text,p_q text,p_before timestamptz,p_limit int) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public as $$
declare v_limit int:=least(greatest(coalesce(p_limit,50),1),100);
begin
 if not public.has_permission('platform.oversight.read',null) then return null; end if;
 return coalesce((select jsonb_agg(x order by x.created_at desc) from (
   select w.id,w.code,w.status,w.currency,w.created_at,w.updated_at,o.id organization_id,o.legal_name organization_name,
     fp.public_handle freelancer_handle,l.title project_title,l.official_project_id is not null official_production,
     (select coalesce(sum(m.amount_minor),0) from public.work_order_milestones m where m.work_order_id=w.id and m.terms_version=w.current_terms_version and m.status='pending') value_minor,
     (select r.status from public.fund_reservations r where r.offer_id=w.offer_id order by r.created_at desc limit 1) funding_status,
     (select count(*) from public.disputes d where d.work_order_id=w.id and d.status not in ('resolved','withdrawn')) open_disputes
   from public.work_orders w join public.organizations o on o.id=w.organization_id
   left join public.freelancer_profiles fp on fp.user_id=w.freelancer_user_id left join public.project_listings l on l.id=w.project_id
   where (p_status is null or w.status=p_status) and (p_before is null or w.created_at<p_before)
     and (p_q is null or w.code ilike '%'||p_q||'%' or o.legal_name ilike '%'||p_q||'%' or fp.public_handle ilike '%'||p_q||'%' or l.title ilike '%'||p_q||'%')
   order by w.created_at desc limit v_limit) x),'[]'::jsonb);
end $$;

create or replace function public.oversight_work_order(p_work_order_id uuid) returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public as $$
declare w record;
begin
 if not public.has_permission('platform.oversight.read',null) then return null; end if;
 select * into w from public.work_orders where id=p_work_order_id;
 if w is null then return null; end if;
 return jsonb_build_object(
  'work_order',(select to_jsonb(x) from (select w.id,w.code,w.status,w.currency,w.current_terms_version,w.created_at,w.updated_at,o.legal_name organization_name,
     o.id organization_id,fp.public_handle freelancer_handle,l.title project_title,l.slug project_slug,l.official_project_id
     from public.organizations o left join public.freelancer_profiles fp on fp.user_id=w.freelancer_user_id left join public.project_listings l on l.id=w.project_id
     where o.id=w.organization_id) x),
  'offer',(select to_jsonb(x) from (select f.id,f.offer_type,f.status,f.current_version,f.currency,f.commission_policy_version,f.sent_at,f.decided_at,f.expires_at
     from public.offers f where f.id=w.offer_id) x),
  'milestones',coalesce((select jsonb_agg(jsonb_build_object('sequence',m.sequence,'title',m.title,'due_at',m.due_at,'amount_minor',m.amount_minor,'status',m.status,
     'terms_version',m.terms_version) order by m.terms_version desc,m.sequence) from public.work_order_milestones m where m.work_order_id=w.id),'[]'::jsonb),
  'funding',coalesce((select jsonb_agg(jsonb_build_object('status',r.status,'amount_minor',r.amount_minor,'currency',r.currency,'provider',r.provider,
     'offer_version',r.offer_version,'created_at',r.created_at,'updated_at',r.updated_at) order by r.created_at) from public.fund_reservations r where r.offer_id=w.offer_id),'[]'::jsonb),
  'qa',(select jsonb_build_object('reviews',count(*),'finalized',count(*) filter(where q.status='finalized'),'open',count(*) filter(where q.status in ('submitted','in_review')))
     from public.qa_reviews q where q.work_order_id=w.id),
  'disputes',coalesce((select jsonb_agg(jsonb_build_object('id',d.id,'category',d.category,'status',d.status,'opener_role',d.opener_role,'created_at',d.created_at,
     'resolved_at',d.resolved_at) order by d.created_at) from public.disputes d where d.work_order_id=w.id),'[]'::jsonb),
  'audit',coalesce((select jsonb_agg(jsonb_build_object('id',a.id,'action',a.action,'created_at',a.created_at,'request_id',a.request_id) order by a.id desc)
     from (select * from public.audit_events a where a.target_id=w.id order by a.id desc limit 50) a),'[]'::jsonb));
end $$;

-- 3. Project oversight (vendor catalog projects and Official Projects) ------------------------------------------------------------
create or replace function public.oversight_projects(p_kind text,p_status text,p_q text,p_limit int) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public as $$
declare v_limit int:=least(greatest(coalesce(p_limit,50),1),100);
begin
 if not public.has_permission('platform.oversight.read',null) then return null; end if;
 if p_kind='official' then
   return coalesce((select jsonb_agg(x order by x.created_at desc) from (
     select p.id,p.code,p.title,p.status,p.currency,p.budget_minor,p.created_at,o.legal_name organization_name,op.legal_name operating_organization_name,
       (select count(*) from public.official_project_milestones m where m.project_id=p.id) milestones,
       (select count(*) from public.official_project_milestones m where m.project_id=p.id and m.status='accepted') milestones_accepted,
       (select count(*) from public.official_engagements e where e.project_id=p.id) engagements,
       (select count(*) from public.enterprise_invoices i where i.project_id=p.id and i.status='issued' and i.due_date<current_date) overdue_invoices
     from public.official_projects p join public.organizations o on o.id=p.organization_id left join public.organizations op on op.id=p.operating_organization_id
     where (p_status is null or p.status=p_status) and (p_q is null or p.code ilike '%'||p_q||'%' or p.title ilike '%'||p_q||'%' or o.legal_name ilike '%'||p_q||'%')
     order by p.created_at desc limit v_limit) x),'[]'::jsonb);
 end if;
 return coalesce((select jsonb_agg(x order by x.created_at desc) from (
   select l.id,l.slug,l.title,l.status,l.activity_category,l.created_at,l.published_at,l.deadline,o.legal_name organization_name,l.official_project_id is not null official_production,
     (select count(*) from public.project_applications a where a.project_id=l.id) applications,
     (select count(*) from public.offers f where f.project_id=l.id) offers,
     (select count(*) from public.work_orders w where w.project_id=l.id) work_orders,
     (select count(*) from public.work_orders w where w.project_id=l.id and w.status='active') active_work_orders
   from public.project_listings l join public.organizations o on o.id=l.organization_id
   where (p_status is null or l.status=p_status) and (p_q is null or l.title ilike '%'||p_q||'%' or l.slug ilike '%'||p_q||'%' or o.legal_name ilike '%'||p_q||'%')
   order by l.created_at desc limit v_limit) x),'[]'::jsonb);
end $$;

-- 4. Audit log viewer (keyset pagination by id) ----------------------------------------------------------------------------------
create or replace function public.audit_search(p_actor uuid,p_action text,p_target_type text,p_target_id uuid,p_request_id text,p_from timestamptz,p_to timestamptz,
  p_before_id bigint,p_limit int) returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public as $$
declare v_limit int:=least(greatest(coalesce(p_limit,50),1),200); v_items jsonb;
begin
 if not public.has_permission('platform.audit.read',null) then return null; end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',a.id,'action',a.action,'target_type',a.target_type,'target_id',a.target_id,'actor_user_id',a.actor_user_id,
     'actor_name',pr.display_name,'request_id',a.request_id,'metadata',a.metadata,'created_at',a.created_at) order by a.id desc),'[]'::jsonb)
   into v_items
   from (select * from public.audit_events e
         where (p_actor is null or e.actor_user_id=p_actor) and (p_action is null or e.action like replace(replace(p_action,'%',''),'_','\_')||'%')
           and (p_target_type is null or e.target_type=p_target_type) and (p_target_id is null or e.target_id=p_target_id)
           and (p_request_id is null or e.request_id=p_request_id) and (p_from is null or e.created_at>=p_from) and (p_to is null or e.created_at<p_to)
           and (p_before_id is null or e.id<p_before_id)
         order by e.id desc limit v_limit) a left join public.profiles pr on pr.id=a.actor_user_id;
 return jsonb_build_object('items',v_items,'next_before_id',case when jsonb_array_length(v_items)=v_limit then (v_items->(v_limit-1)->>'id')::bigint end);
end $$;

create or replace function public.audit_facets() returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public as $$
begin
 if not public.has_permission('platform.audit.read',null) then return null; end if;
 return jsonb_build_object(
  'target_types',coalesce((select jsonb_agg(t order by t) from (select distinct target_type t from public.audit_events) x),'[]'::jsonb),
  'action_prefixes',coalesce((select jsonb_agg(p order by p) from (select distinct split_part(action,'.',1) p from public.audit_events) y),'[]'::jsonb));
end $$;

-- 5. Operational reports (real records only; a window applies to throughput figures, backlogs are current) -----------------------
create or replace function public.ops_report(p_from timestamptz,p_to timestamptz) returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public as $$
declare v_from timestamptz:=coalesce(p_from,now()-interval '30 days'); v_to timestamptz:=coalesce(p_to,now());
begin
 if not public.has_permission('platform.reports.read',null) then return null; end if;
 if v_to<=v_from or v_to-v_from>interval '366 days' then raise exception 'the report window must be positive and at most one year' using errcode='22023'; end if;
 return jsonb_build_object('from',v_from,'to',v_to,'generated_at',now(),
  'verification',jsonb_build_object(
    'backlog',(select count(*) from public.verification_cases where status in ('submitted','under_review')),
    'oldest_waiting_hours',(select round(extract(epoch from now()-min(submitted_at))/3600) from public.verification_cases where status in ('submitted','under_review')),
    'decided_in_window',(select count(*) from public.verification_cases where reviewed_at>=v_from and reviewed_at<v_to and status in ('approved','rejected','changes_requested')),
    'median_decision_hours',(select round((percentile_cont(0.5) within group (order by extract(epoch from reviewed_at-submitted_at)/3600))::numeric,1)
       from public.verification_cases where reviewed_at>=v_from and reviewed_at<v_to and submitted_at is not null)),
  'moderation',jsonb_build_object(
    'freelancer_profiles_waiting',(select count(*) from public.freelancer_profiles where profile_status in ('submitted','under_review')),
    'service_listings_waiting',(select count(*) from public.service_listings where status in ('submitted','under_review')),
    'project_listings_waiting',(select count(*) from public.project_listings where status in ('submitted','under_review')),
    'project_median_decision_hours',(select round((percentile_cont(0.5) within group (order by extract(epoch from reviewed_at-created_at)/3600))::numeric,1)
       from public.project_listings where reviewed_at>=v_from and reviewed_at<v_to),
    'listing_median_decision_hours',(select round((percentile_cont(0.5) within group (order by extract(epoch from reviewed_at-created_at)/3600))::numeric,1)
       from public.service_listings where reviewed_at>=v_from and reviewed_at<v_to)),
  'qa',jsonb_build_object(
    'reviews_open',(select count(*) from public.qa_reviews where status in ('submitted','in_review')),
    'decisions_in_window',(select coalesce(jsonb_object_agg(decision,n),'{}'::jsonb) from (select decision,count(*) n from public.qa_decisions
       where created_at>=v_from and created_at<v_to group by decision) x),
    'reviews_finalized_in_window',(select count(*) from public.qa_reviews where finalized_at>=v_from and finalized_at<v_to)),
  'work_orders',jsonb_build_object(
    'by_status',(select coalesce(jsonb_object_agg(status,n),'{}'::jsonb) from (select status,count(*) n from public.work_orders group by status) x),
    'created_in_window',(select count(*) from public.work_orders where created_at>=v_from and created_at<v_to),
    'disputes_open',(select count(*) from public.disputes where status not in ('resolved','withdrawn')),
    'disputes_resolved_in_window',(select count(*) from public.disputes where resolved_at>=v_from and resolved_at<v_to)),
  'payouts',(select coalesce(jsonb_object_agg(currency,v),'{}'::jsonb) from (select currency,jsonb_build_object(
       'paid_minor',coalesce(sum(amount_minor) filter(where status='paid' and updated_at>=v_from and updated_at<v_to),0),
       'pending_minor',coalesce(sum(amount_minor) filter(where status in ('requested','pending_provider')),0),
       'failed_in_window',count(*) filter(where status='failed' and updated_at>=v_from and updated_at<v_to)) v
     from public.payouts group by currency) x),
  'enterprise_invoices',(select coalesce(jsonb_object_agg(currency,v),'{}'::jsonb) from (select i.currency,jsonb_build_object(
       'issued_in_window_minor',coalesce(sum(i.total_minor) filter(where i.created_at>=v_from and i.created_at<v_to and i.status<>'void'),0),
       'paid_in_window_minor',coalesce(sum(i.total_minor) filter(where i.paid_at>=v_from and i.paid_at<v_to),0),
       'outstanding_minor',coalesce(sum(i.total_minor) filter(where i.status='issued'),0),
       'overdue_count',count(*) filter(where i.status='issued' and i.due_date<current_date),
       'credited_in_window_minor',coalesce((select sum(c.amount_minor) from public.enterprise_credit_notes c where c.currency=i.currency and c.status in ('refund_pending','refunded')
          and c.issued_at>=v_from and c.issued_at<v_to),0),
       'bank_settlements_awaiting_approval',(select count(*) from public.enterprise_bank_settlements s where s.currency=i.currency and s.status='recorded')) v
     from public.enterprise_invoices i group by i.currency) x),
  'rights_privacy',jsonb_build_object(
    'rights_declarations_awaiting_review',(select count(*) from public.media_rights_declarations where status='declared'),
    'rights_reviewed_in_window',(select count(*) from public.media_rights_declarations where reviewed_at>=v_from and reviewed_at<v_to),
    'dsr_open',(select count(*) from public.data_subject_requests where closed_at is null),
    'dsr_overdue',(select count(*) from public.data_subject_requests where closed_at is null and coalesce(extended_due_at,due_at)<now()),
    'dsr_closed_in_window',(select count(*) from public.data_subject_requests where closed_at>=v_from and closed_at<v_to),
    'legal_holds_active',(select count(*) from public.legal_holds where status='active')));
end $$;

revoke all on function public.oversight_work_orders(text,text,timestamptz,int),public.oversight_work_order(uuid),public.oversight_projects(text,text,text,int),
 public.audit_search(uuid,text,text,uuid,text,timestamptz,timestamptz,bigint,int),public.audit_facets(),public.ops_report(timestamptz,timestamptz) from public,anon,authenticated;
grant execute on function public.oversight_work_orders(text,text,timestamptz,int),public.oversight_work_order(uuid),public.oversight_projects(text,text,text,int),
 public.audit_search(uuid,text,text,uuid,text,timestamptz,timestamptz,bigint,int),public.audit_facets(),public.ops_report(timestamptz,timestamptz) to egvox_api;

-- The audit trail itself stays readable only by its existing policy; browser roles keep no direct access.
revoke all on public.audit_events from anon,authenticated;

commit;
