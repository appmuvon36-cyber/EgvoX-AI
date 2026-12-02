-- Freelancer moderators review the onboarding capability profile together with the freelancer profile
-- (the moderation queue shows it); previously only verification reviewers could read it.
begin;
drop policy if exists freelancer_onboarding_profiles_review on public.freelancer_onboarding_profiles;
create policy freelancer_onboarding_profiles_review on public.freelancer_onboarding_profiles for select to egvox_api
 using (public.has_permission('verification.review',null) or public.has_permission('freelancer.moderation.read',null));
commit;
