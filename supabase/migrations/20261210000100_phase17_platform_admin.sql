-- Phase 17 closure — Platform administration without direct database editing (Master PRD v1.3 Phase 17 exit criterion; §2.2
-- audit of role and permission changes; AGENTS.md §6 authorization on the server, no user-editable metadata).
-- 1. Access management: Super Admins (recent MFA) find accounts, grant/revoke platform roles and suspend/reactivate accounts,
--    with reasons and audit events. Guards: no self-revocation of Super Admin, the last active Super Admin cannot be removed
--    or suspended, no self-suspension. Previously these changes required service-role SQL.
-- 2. Unified verification & moderation queue across existing review domains (read-only; decisions stay in their modules).
-- 3. Governance summary for the system configuration page (configuration rows awaiting review, designations, role coverage).
-- No new tables.
begin;

insert into public.permissions(id,description) values
 ('platform.identity.manage','Manage platform role assignments and account status')
on conflict(id) do update set description=excluded.description;
insert into public.role_permissions(role_id,permission_id) values('super_admin','platform.identity.manage') on conflict do nothing;

-- 1. Access management ---------------------------------------------------------------------------------------------------------
create or replace function public.admin_find_users(p_q text) returns jsonb language plpgsql stable security definer
set search_path=pg_catalog,public,auth as $$
declare v_q text:=lower(trim(coalesce(p_q,'')));
begin
 if not public.has_permission('platform.identity.manage',null) then return null; end if;
 if length(v_q)<3 then return '[]'::jsonb; end if;
 return coalesce((select jsonb_agg(x order by x.display_name nulls last) from (
   select p.id,p.display_name,u.email,p.status,p.created_at,
     coalesce((select jsonb_agg(a.role_id order by a.role_id) from public.user_role_assignments a join public.roles r on r.id=a.role_id
       where a.user_id=p.id and a.status='active' and a.organization_id is null and r.scope='platform'),'[]'::jsonb) platform_roles
   from public.profiles p join auth.users u on u.id=p.id
   where lower(u.email)=v_q or lower(u.email) like replace(replace(v_q,'%',''),'_','\_')||'%' or lower(coalesce(p.display_name,'')) like '%'||replace(replace(v_q,'%',''),'_','\_')||'%'
   order by p.display_name limit 20) x),'[]'::jsonb);
end $$;

create or replace function public.admin_user_access(p_user_id uuid) returns jsonb language plpgsql stable security definer
set search_path=pg_catalog,public,auth as $$
begin
 if not public.has_permission('platform.identity.manage',null) then return null; end if;
 return (select jsonb_build_object('id',p.id,'display_name',p.display_name,'email',u.email,'status',p.status,'created_at',p.created_at,
   'mfa_factors',(select count(*) from auth.mfa_factors f where f.user_id=p.id and f.status='verified'),
   'platform_roles',coalesce((select jsonb_agg(jsonb_build_object('role_id',a.role_id,'display_name',r.display_name,'status',a.status,'since',a.created_at) order by a.role_id)
      from public.user_role_assignments a join public.roles r on r.id=a.role_id where a.user_id=p.id and a.organization_id is null and r.scope='platform'),'[]'::jsonb),
   'persona_roles',coalesce((select jsonb_agg(a.role_id order by a.role_id) from public.user_role_assignments a join public.roles r on r.id=a.role_id
      where a.user_id=p.id and a.status='active' and r.scope='persona'),'[]'::jsonb),
   'memberships',coalesce((select jsonb_agg(jsonb_build_object('organization_id',o.id,'organization_name',o.legal_name,'kind',o.kind,'role_id',m.role_id,'status',m.status) order by o.legal_name)
      from public.organization_members m join public.organizations o on o.id=m.organization_id where m.user_id=p.id),'[]'::jsonb),
   'recent_changes',coalesce((select jsonb_agg(jsonb_build_object('action',e.action,'metadata',e.metadata,'created_at',e.created_at,'actor_user_id',e.actor_user_id) order by e.id desc)
      from (select * from public.audit_events e where e.target_type='profile' and e.target_id=p.id order by e.id desc limit 20) e),'[]'::jsonb))
  from public.profiles p join auth.users u on u.id=p.id where p.id=p_user_id);
end $$;

create or replace function public.admin_active_super_admins() returns int language sql stable security definer set search_path=pg_catalog,public as $$
 select count(distinct a.user_id)::int from public.user_role_assignments a join public.profiles p on p.id=a.user_id
 where a.role_id='super_admin' and a.status='active' and a.organization_id is null and p.status='active'
$$;
revoke all on function public.admin_active_super_admins() from public,anon,authenticated;

create or replace function public.admin_set_platform_role(p_user_id uuid,p_role_id text,p_grant boolean,p_reason text) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare v_existing record;
begin
 if auth.uid() is null or not public.has_permission('platform.identity.manage',null) then raise exception 'platform identity authority required' using errcode='42501'; end if;
 if p_reason is null or length(trim(p_reason))<10 then raise exception 'a reason of at least 10 characters is required' using errcode='23514'; end if;
 if not exists(select 1 from public.roles where id=p_role_id and scope='platform') then raise exception 'invalid platform role' using errcode='22023'; end if;
 if not exists(select 1 from public.profiles where id=p_user_id and status='active') then raise exception 'active user profile required' using errcode='23514'; end if;
 select * into v_existing from public.user_role_assignments where user_id=p_user_id and role_id=p_role_id and organization_id is null for update;
 if p_grant then
   if found and v_existing.status='active' then return jsonb_build_object('user_id',p_user_id,'role_id',p_role_id,'status','active','changed',false); end if;
   if found then
     update public.user_role_assignments set status='active' where id=v_existing.id;
   else
     insert into public.user_role_assignments(user_id,role_id,organization_id,status,created_by) values(p_user_id,p_role_id,null,'active',auth.uid());
   end if;
 else
   if not found or v_existing.status<>'active' then return jsonb_build_object('user_id',p_user_id,'role_id',p_role_id,'status','revoked','changed',false); end if;
   if p_role_id='super_admin' and p_user_id=auth.uid() then raise exception 'you cannot revoke your own Super Admin role' using errcode='42501'; end if;
   if p_role_id='super_admin' and public.admin_active_super_admins()<=1 then raise exception 'the last active Super Admin cannot be removed' using errcode='23514'; end if;
   update public.user_role_assignments set status='revoked' where id=v_existing.id;
 end if;
 insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
   values(auth.uid(),case when p_grant then 'platform.role_granted' else 'platform.role_revoked' end,'profile',p_user_id,
     jsonb_build_object('role_id',p_role_id,'reason',trim(p_reason)));
 return jsonb_build_object('user_id',p_user_id,'role_id',p_role_id,'status',case when p_grant then 'active' else 'revoked' end,'changed',true);
end $$;

create or replace function public.admin_set_account_status(p_user_id uuid,p_status text,p_reason text) returns jsonb
language plpgsql security definer set search_path=pg_catalog,public,auth as $$
declare v_old text;
begin
 if auth.uid() is null or not public.has_permission('platform.identity.manage',null) then raise exception 'platform identity authority required' using errcode='42501'; end if;
 if p_status not in ('active','suspended') then raise exception 'unsupported account status' using errcode='22023'; end if;
 if p_reason is null or length(trim(p_reason))<10 then raise exception 'a reason of at least 10 characters is required' using errcode='23514'; end if;
 if p_user_id=auth.uid() then raise exception 'you cannot change your own account status' using errcode='42501'; end if;
 select status into v_old from public.profiles where id=p_user_id for update;
 if v_old is null then raise exception 'profile not found' using errcode='P0002'; end if;
 if v_old='deleted' then raise exception 'erased accounts cannot be reactivated' using errcode='23514'; end if;
 if v_old=p_status then return jsonb_build_object('user_id',p_user_id,'status',p_status,'changed',false); end if;
 if p_status='suspended' and exists(select 1 from public.user_role_assignments where user_id=p_user_id and role_id='super_admin' and status='active' and organization_id is null)
    and public.admin_active_super_admins()<=1 then
   raise exception 'the last active Super Admin cannot be suspended' using errcode='23514';
 end if;
 update public.profiles set status=p_status,updated_at=now() where id=p_user_id;
 insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
   values(auth.uid(),'identity.profile_status_changed','profile',p_user_id,jsonb_build_object('from',v_old,'status',p_status,'reason',trim(p_reason)));
 return jsonb_build_object('user_id',p_user_id,'status',p_status,'changed',true);
end $$;

create or replace function public.admin_platform_roster() returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public,auth as $$
begin
 if not public.has_permission('platform.identity.manage',null) then return null; end if;
 return coalesce((select jsonb_agg(jsonb_build_object('role_id',r.id,'display_name',r.display_name,
   'holders',coalesce((select jsonb_agg(jsonb_build_object('user_id',p.id,'display_name',p.display_name,'email',u.email,'account_status',p.status) order by p.display_name)
      from public.user_role_assignments a join public.profiles p on p.id=a.user_id join auth.users u on u.id=p.id
      where a.role_id=r.id and a.status='active' and a.organization_id is null),'[]'::jsonb)) order by r.id)
   from public.roles r where r.scope='platform'),'[]'::jsonb);
end $$;

revoke all on function public.admin_find_users(text),public.admin_user_access(uuid),public.admin_set_platform_role(uuid,text,boolean,text),
 public.admin_set_account_status(uuid,text,text),public.admin_platform_roster() from public,anon,authenticated;
grant execute on function public.admin_find_users(text),public.admin_user_access(uuid),public.admin_set_platform_role(uuid,text,boolean,text),
 public.admin_set_account_status(uuid,text,text),public.admin_platform_roster() to egvox_api;

-- 2. Unified verification & moderation queue ---------------------------------------------------------------------------------------
create or replace function public.admin_review_queue() returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public as $$
begin
 if not public.has_permission('platform.oversight.read',null) then return null; end if;
 return coalesce((select jsonb_agg(x order by x.waiting_since) from (
   (select 'verification' kind,v.id,coalesce(o.legal_name,fp.public_handle,pr.display_name,'—') title,v.case_type detail,v.status,coalesce(v.submitted_at,v.created_at) waiting_since,case when v.subject_type='organization' then 'vendor_projects' else 'freelancer_network' end module
     from public.verification_cases v left join public.organizations o on v.subject_type='organization' and o.id=v.subject_id
     left join public.freelancer_profiles fp on v.subject_type='freelancer' and fp.user_id=v.subject_id left join public.profiles pr on v.subject_type='freelancer' and pr.id=v.subject_id
     where v.status in ('submitted','under_review') order by coalesce(v.submitted_at,v.created_at) limit 100)
   union all
   (select 'freelancer_profile',null::uuid,fp.public_handle,'profile',fp.profile_status,fp.updated_at,'freelancer_network'
     from public.freelancer_profiles fp where fp.profile_status in ('submitted','under_review') order by fp.updated_at limit 100)
   union all
   (select 'service_listing',s.id,s.title,s.role_id,s.status,s.updated_at,'freelancer_network'
     from public.service_listings s where s.status in ('submitted','under_review') order by s.updated_at limit 100)
   union all
   (select 'project_listing',l.id,l.title,o.legal_name,l.status,l.updated_at,'vendor_projects'
     from public.project_listings l join public.organizations o on o.id=l.organization_id where l.status in ('submitted','under_review') order by l.updated_at limit 100)
   union all
   (select 'rights_declaration',d.id,w.code,d.ownership_basis,d.status,d.created_at,'rights'
     from public.media_rights_declarations d join public.work_orders w on w.id=d.work_order_id where d.status='declared' order by d.created_at limit 100)
   union all
   (select 'media_review',v.id,f.title,v.status,v.status,v.updated_at,'media_qa'
     from public.media_file_versions v join public.media_files f on f.id=v.media_file_id where v.status in ('quarantined','technical_validation','human_review') order by v.updated_at limit 100)
   union all
   (select 'dispute',d.id,w.code,d.category,d.status,d.created_at,'disputes'
     from public.disputes d join public.work_orders w on w.id=d.work_order_id where d.status in ('opened','evidence_requested','under_review','appealed') order by d.created_at limit 100)
   union all
   (select 'privacy_request',q.id,q.code,q.request_type,q.status,q.created_at,'rights'
     from public.data_subject_requests q where q.closed_at is null order by q.created_at limit 100)
   union all
   (select 'bank_settlement',s.id,i.number,s.bank_reference,s.status,s.recorded_at,'finance'
     from public.enterprise_bank_settlements s join public.enterprise_invoices i on i.id=s.invoice_id where s.status='recorded' order by s.recorded_at limit 100)
 ) x),'[]'::jsonb);
end $$;
revoke all on function public.admin_review_queue() from public,anon,authenticated;
grant execute on function public.admin_review_queue() to egvox_api;

-- 3. Governance summary for the system configuration page ---------------------------------------------------------------------------
create or replace function public.admin_governance_summary() returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public as $$
begin
 if not (public.has_permission('platform.identity.manage',null) or public.has_permission('platform.oversight.read',null)) then return null; end if;
 return jsonb_build_object(
  'retention_policies',(select jsonb_build_object('total',count(*),'awaiting_owner_review',count(*) filter(where review_status='owner_review_required')) from public.retention_policies),
  'privacy_jurisdictions',(select jsonb_build_object('total',count(*),'awaiting_owner_review',count(*) filter(where review_status='owner_review_required')) from public.privacy_jurisdictions),
  'operating_organizations',coalesce((select jsonb_object_agg(currency,n) from (select currency,count(*) n from public.official_operating_organizations where status='active' group by currency) x),'{}'::jsonb),
  'commission_policies',coalesce((select jsonb_object_agg(currency,v) from (select currency,max(version) v from public.commission_policies group by currency) y),'{}'::jsonb),
  'platform_roles',coalesce((select jsonb_object_agg(r.id,(select count(*) from public.user_role_assignments a join public.profiles p on p.id=a.user_id
      where a.role_id=r.id and a.status='active' and a.organization_id is null and p.status='active')) from public.roles r where r.scope='platform'),'{}'::jsonb));
end $$;
revoke all on function public.admin_governance_summary() from public,anon,authenticated;
grant execute on function public.admin_governance_summary() to egvox_api;

commit;
