-- Phase 21 release readiness: a read-only summary of operational prerequisites that live in the database
-- (privileged accounts with verified MFA, dual-control finance staffing, published legal documents).
-- No secrets are stored or returned; provider credentials stay in the hosting environment.
begin;
create or replace function public.admin_release_readiness() returns jsonb language plpgsql stable security definer
set search_path=pg_catalog,public,auth as $$
begin
 if not (public.has_permission('platform.identity.manage',null) or public.has_permission('platform.oversight.read',null)) then return null; end if;
 return jsonb_build_object(
  'super_admins',(select count(*) from public.user_role_assignments a join public.profiles p on p.id=a.user_id
     where a.role_id='super_admin' and a.status='active' and a.organization_id is null and p.status='active'),
  'super_admins_with_mfa',(select count(*) from public.user_role_assignments a join public.profiles p on p.id=a.user_id
     where a.role_id='super_admin' and a.status='active' and a.organization_id is null and p.status='active'
       and exists(select 1 from auth.mfa_factors f where f.user_id=a.user_id and f.status='verified')),
  'finance_operators',(select count(*) from public.user_role_assignments a join public.profiles p on p.id=a.user_id
     where a.role_id='finance_operator' and a.status='active' and a.organization_id is null and p.status='active'),
  'finance_operators_with_mfa',(select count(*) from public.user_role_assignments a join public.profiles p on p.id=a.user_id
     where a.role_id='finance_operator' and a.status='active' and a.organization_id is null and p.status='active'
       and exists(select 1 from auth.mfa_factors f where f.user_id=a.user_id and f.status='verified')),
  'legal_documents',(select jsonb_object_agg(k.kind,jsonb_build_object(
       'published',(select count(*) from public.country_legal_documents d where d.document_kind=k.kind and d.status='published'),
       'drafts',(select count(*) from public.country_legal_documents d where d.document_kind=k.kind and d.status='draft'),
       'locales',coalesce((select jsonb_agg(distinct d.locale) from public.country_legal_documents d where d.document_kind=k.kind and d.status='published'),'[]'::jsonb)))
     from unnest(array['organization_terms','freelancer_terms','recruiter_terms','privacy_notice']) as k(kind)),
  'active_payment_capabilities',(select count(*) from public.provider_country_capabilities where status='enabled'));
end $$;
revoke all on function public.admin_release_readiness() from public,anon,authenticated;
grant execute on function public.admin_release_readiness() to egvox_api;

-- Audit of a read-only provider credential check (region and outcome only; never a secret).
create or replace function public.record_payment_credential_check(p_region text,p_result jsonb) returns void language plpgsql security definer
set search_path=pg_catalog,public,auth as $$
begin
 if not public.has_permission('platform.identity.manage',null) then raise exception 'privileged session required' using errcode='42501'; end if;
 if p_region not in ('international','indonesia') then raise exception 'unknown region' using errcode='22023'; end if;
 insert into public.audit_events(actor_user_id,action,target_type,metadata)
 values(auth.uid(),'platform.payment_credentials.verified','payment_provider',
  jsonb_build_object('region',p_region,'status',p_result->>'status','mode',p_result->>'mode','http_status',p_result->>'http_status'));
end $$;
revoke all on function public.record_payment_credential_check(text,jsonb) from public,anon,authenticated;
grant execute on function public.record_payment_credential_check(text,jsonb) to egvox_api;
commit;
