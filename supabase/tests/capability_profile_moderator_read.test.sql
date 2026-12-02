-- Freelancer moderators (trust & safety) read onboarding capability profiles only with a privileged (AAL2 + recent TOTP) session.
begin;
create extension if not exists pgtap;
select plan(3);

insert into auth.users(id,email) values('21400000-0000-0000-0000-00000000000a','f@p214.test'),('21400000-0000-0000-0000-00000000000b','m@p214.test');
insert into public.profiles(id) values('21400000-0000-0000-0000-00000000000a'),('21400000-0000-0000-0000-00000000000b') on conflict do nothing;
insert into public.user_role_assignments(user_id,role_id,organization_id,status) values('21400000-0000-0000-0000-00000000000b','trust_safety',null,'active');
insert into public.freelancer_onboarding_profiles(user_id,activity_slugs,languages) values('21400000-0000-0000-0000-00000000000a',array['agriculture'],array['en']);

create temp table r(k text primary key, n int); grant all on r to egvox_api;
select set_config('request.jwt.claims',jsonb_build_object('sub','21400000-0000-0000-0000-00000000000b','role','authenticated','aal','aal2',
  'amr',jsonb_build_array(jsonb_build_object('method','totp','timestamp',extract(epoch from now())::bigint::text)))::text,true);
set local role egvox_api;
insert into r select 'mod_aal2',count(*) from public.freelancer_onboarding_profiles where user_id='21400000-0000-0000-0000-00000000000a';
reset role;
select set_config('request.jwt.claims',jsonb_build_object('sub','21400000-0000-0000-0000-00000000000b','role','authenticated','aal','aal1')::text,true);
set local role egvox_api;
insert into r select 'mod_aal1',count(*) from public.freelancer_onboarding_profiles where user_id='21400000-0000-0000-0000-00000000000a';
reset role;

select is((select n from r where k='mod_aal2'),1,'a freelancer moderator with a privileged session reads the capability profile');
select is((select n from r where k='mod_aal1'),0,'without MFA the moderator cannot read it');
select ok(exists(select 1 from pg_policies where tablename='freelancer_onboarding_profiles' and policyname='freelancer_onboarding_profiles_review' and qual like '%freelancer.moderation.read%'),'review policy includes freelancer moderation');

select * from finish();
rollback;
