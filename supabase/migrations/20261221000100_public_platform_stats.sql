-- Public platform statistics for the landing page, and referral eligibility based on registered freelancers.
-- * Counts include ONLY registered records. Anything waiting for validation is excluded:
--   - freelancers: active account, confirmed email, onboarding completed, and an active freelancer role;
--   - vendors / enterprise: organizations with verification_status 'approved' that are not suspended or expired;
--   - projects: catalog listings that are publicly visible (published/active by an approved vendor), plus Official
--     projects that have started (active, paused or completed). Drafts and planned projects are excluded;
--   - approved video hours: media accepted by independent QA, minus reversed items.
-- * Only aggregate numbers leave the database: no names, ids or per-record data. Executed by the API role only.
-- * Referral codes previously required the optional capability profile (freelancer_profiles). A freelancer who has
--   completed onboarding is a registered freelancer and can now get and apply a referral code.
begin;

create or replace function public._is_registered_freelancer(p_user uuid) returns boolean language sql stable security definer
set search_path=pg_catalog,public as $$
 select exists(
   select 1 from public.profiles p
   join auth.users u on u.id=p.id
   where p.id=p_user and p.status='active' and p.onboarding_completed_at is not null and u.email_confirmed_at is not null
     and exists(select 1 from public.user_role_assignments a where a.user_id=p.id and a.status='active'
                and a.role_id in ('freelancer_contributor','freelancer_annotator','freelancer_qa_specialist')))
$$;

create or replace function public.public_platform_stats() returns jsonb language sql stable security definer
set search_path=pg_catalog,public as $$
 with reg as (
   select p.id, p.country_code from public.profiles p join auth.users u on u.id=p.id
   where p.status='active' and p.onboarding_completed_at is not null and u.email_confirmed_at is not null
 ), roles as (
   select a.user_id, a.role_id from public.user_role_assignments a join reg on reg.id=a.user_id
   where a.status='active' and a.role_id in ('freelancer_contributor','freelancer_annotator','freelancer_qa_specialist')
 ), orgs as (
   select kind from public.organizations
   where verification_status='approved' and verification_suspended_at is null and (verification_expires_at is null or verification_expires_at>now())
 ), acc as (
   select distinct unnest(accepted_item_ids) id from public.acceptance_records
 ), rev as (
   select distinct unnest(reversed_item_ids) id from public.acceptance_records
 )
 select jsonb_build_object(
   'freelancers',(select count(distinct user_id) from roles),
   'video_contributors',(select count(distinct user_id) from roles where role_id='freelancer_contributor'),
   'data_annotators',(select count(distinct user_id) from roles where role_id='freelancer_annotator'),
   'qa_specialists',(select count(distinct user_id) from roles where role_id='freelancer_qa_specialist'),
   'freelancer_countries',(select count(distinct reg.country_code) from reg where reg.country_code is not null and reg.id in (select user_id from roles)),
   'vendors',(select count(*) from orgs where kind='vendor'),
   'enterprises',(select count(*) from orgs where kind='enterprise'),
   'catalog_projects',(select count(*) from public.project_listings l where l.status in ('published','active') and l.published_version is not null
       and exists(select 1 from public.organizations o where o.id=l.organization_id and o.kind='vendor' and o.verification_status='approved'
                  and o.catalog_publishing_enabled and (o.verification_expires_at is null or o.verification_expires_at>now()))),
   'official_projects',(select count(*) from public.official_projects where status in ('active','paused','completed')),
   'approved_video_hours',(select round(coalesce(sum(i.duration_ms),0)/3600000.0,1) from public.qa_review_items i
       where i.id in (select id from acc) and i.id not in (select id from rev)),
   'generated_at',now())
$$;

create or replace function public.referral_region_of(p_user uuid) returns text language sql stable security definer set search_path=pg_catalog,public as $$
 select case when public._is_registered_freelancer(p_user) then 'international' end
$$;

create or replace function public.referral_my_code() returns text language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_code text; v_alpha text:='ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; i int;
begin
 if auth.uid() is null then raise exception 'authentication required' using errcode='42501'; end if;
 select code into v_code from public.referral_codes where user_id=auth.uid();
 if v_code is not null then return v_code; end if;
 if exists(select 1 from public.profiles where id=auth.uid() and status<>'active') then raise exception 'account is not active' using errcode='42501'; end if;
 if not public._is_registered_freelancer(auth.uid()) then
   raise exception 'complete your freelancer profile to get a referral code' using errcode='55000'; end if;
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

revoke all on function public._is_registered_freelancer(uuid),public.public_platform_stats(),public.referral_region_of(uuid),public.referral_my_code()
 from public,anon,authenticated;
grant execute on function public.public_platform_stats(),public.referral_my_code() to egvox_api;

commit;
