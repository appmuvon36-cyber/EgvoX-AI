-- Landing statistics: count every registered account and organization, including those still in validation.
-- Owner decision (2026-12-04), superseding 20261221000100's narrower definition. In detail:
--  * A freelancer is any signed-up account that is not suspended or deleted, holds no platform (staff) role and is not a
--    vendor or enterprise organization member. Email confirmation and onboarding are not required.
--  * Role counts use active freelancer role assignments of those accounts.
--  * Vendors and enterprises: every organization except rejected or suspended ones (draft and in-review included).
--  * Catalog projects: every listing except rejected, suspended or archived ones. Official projects: every project except
--    canceled ones.
--  * QA-approved video hours are unchanged.
-- Only aggregate numbers are returned. Referral eligibility (_is_registered_freelancer) is unchanged.

begin;

create or replace function public.public_platform_stats() returns jsonb language sql stable security definer
set search_path=pg_catalog,public as $$
 with acct as (
   select p.id, p.country_code from public.profiles p
   where p.status='active'
     and not exists(select 1 from public.user_role_assignments a join public.roles r on r.id=a.role_id
                    where a.user_id=p.id and a.status='active' and r.scope='platform')
     and not exists(select 1 from public.organization_members m where m.user_id=p.id and m.status in ('invited','active'))
 ), roles as (
   select a.user_id, a.role_id from public.user_role_assignments a join acct on acct.id=a.user_id
   where a.status='active' and a.role_id in ('freelancer_contributor','freelancer_annotator','freelancer_qa_specialist')
 ), orgs as (
   select kind from public.organizations
   where verification_status not in ('rejected','suspended') and verification_suspended_at is null
 ), acc as (
   select distinct unnest(accepted_item_ids) id from public.acceptance_records
 ), rev as (
   select distinct unnest(reversed_item_ids) id from public.acceptance_records
 )
 select jsonb_build_object(
   'freelancers',(select count(*) from acct),
   'video_contributors',(select count(distinct user_id) from roles where role_id='freelancer_contributor'),
   'data_annotators',(select count(distinct user_id) from roles where role_id='freelancer_annotator'),
   'qa_specialists',(select count(distinct user_id) from roles where role_id='freelancer_qa_specialist'),
   'freelancer_countries',(select count(distinct country_code) from acct where country_code is not null),
   'vendors',(select count(*) from orgs where kind='vendor'),
   'enterprises',(select count(*) from orgs where kind='enterprise'),
   'catalog_projects',(select count(*) from public.project_listings where status not in ('rejected','suspended','archived')),
   'official_projects',(select count(*) from public.official_projects where status<>'canceled'),
   'approved_video_hours',(select round(coalesce(sum(i.duration_ms),0)/3600000.0,1) from public.qa_review_items i
       where i.id in (select id from acc) and i.id not in (select id from rev)),
   'generated_at',now())
$$;

revoke all on function public.public_platform_stats() from public, anon, authenticated;
grant execute on function public.public_platform_stats() to egvox_api;

commit;
