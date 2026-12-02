-- Onboarding capability profile, expanded activity taxonomy and enterprise inquiry specification.
begin;
create extension if not exists pgtap;
select plan(12);

select ok(has_column_privilege('egvox_api','public.profiles','onboarding_completed_at','UPDATE'),'API role may record onboarding completion');
select ok(not has_column_privilege('egvox_api','public.profiles','id','UPDATE'),'API role still cannot update profile ids');
select ok((select count(*) from public.capture_taxonomy_nodes where level=1 and status='active')>=20,'at least 20 active activity domains');
select ok((select count(*) from public.capture_taxonomy_nodes where level=2 and status='active')>=100,'at least 100 active sub-activities');
select is((select count(*)::int from public.capture_taxonomy_nodes where sensitive and status='active'),0,'sensitive domains stay inactive');
select is((select count(*)::int from public.capture_taxonomy_nodes where coalesce(label_en,'')='' or coalesce(label_id,'')=''),0,'every taxonomy node has EN and ID labels');

insert into auth.users(id,email) values('21000000-0000-0000-0000-00000000000a','a@p21.test'),('21000000-0000-0000-0000-00000000000b','b@p21.test');
insert into public.profiles(id) values('21000000-0000-0000-0000-00000000000a'),('21000000-0000-0000-0000-00000000000b') on conflict do nothing;
create function pg_temp.as_user(u text) returns void language sql as $$
 select set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','aal','aal1')::text,true) $$;
create temp table r(k text primary key, state text); grant all on r to egvox_api;
create function pg_temp.try(k text, q text) returns void language plpgsql as $$
begin
 begin execute q; insert into r values(k,'ok');
 exception when others then insert into r values(k,sqlstate); end;
end $$;

select pg_temp.as_user('21000000-0000-0000-0000-00000000000a');
set local role egvox_api;
select pg_temp.try('own',$q$insert into public.freelancer_onboarding_profiles(user_id,activity_slugs,languages,capture)
  values('21000000-0000-0000-0000-00000000000a',array['agriculture'],array['id','en'],'{"device_types":["smartphone"]}')$q$);
select pg_temp.try('other',$q$insert into public.freelancer_onboarding_profiles(user_id) values('21000000-0000-0000-0000-00000000000b')$q$);
select pg_temp.try('bad_slug',$q$update public.freelancer_onboarding_profiles set activity_slugs=array['not-a-category'] where user_id='21000000-0000-0000-0000-00000000000a'$q$);
select pg_temp.try('sensitive',$q$update public.freelancer_onboarding_profiles set activity_slugs=array['childcare'] where user_id='21000000-0000-0000-0000-00000000000a'$q$);
select pg_temp.try('bad_lang',$q$update public.freelancer_onboarding_profiles set languages=array['Indonesian'] where user_id='21000000-0000-0000-0000-00000000000a'$q$);
select pg_temp.as_user('21000000-0000-0000-0000-00000000000b');
insert into r select 'b_sees',count(*)::text from public.freelancer_onboarding_profiles;
reset role;

select is((select state from r where k='own'),'ok','a freelancer saves their own capability profile');
select is((select state from r where k='other'),'42501','a freelancer cannot write another user''s profile');
select is((select state from r where k='bad_slug'),'23514','unknown activity categories are rejected');
select is((select state from r where k='sensitive'),'23514','inactive (sensitive) categories are rejected');
select is((select state from r where k='bad_lang'),'23514','languages must be ISO 639 codes');
select is((select state from r where k='b_sees'),'0','profiles are not visible to other users');

select * from finish();
rollback;
