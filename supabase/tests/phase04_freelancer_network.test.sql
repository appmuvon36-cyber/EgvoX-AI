begin;
create extension if not exists pgtap;
select plan(31);

select has_table('public','freelancer_profiles','freelancer profiles table exists');
select has_table('public','freelancer_profile_roles','freelancer role profiles exist');
select has_table('public','freelancer_skills','freelancer skills exist');
select has_table('public','service_listings','service capability listings exist');
select has_table('public','service_listing_skills','listing skill associations exist');
select has_table('public','portfolio_assets','portfolio rights assets exist');
select has_table('public','freelancer_moderation_events','moderation audit events exist');

select ok((select relrowsecurity from pg_class where oid='public.freelancer_profiles'::regclass),'profile RLS enabled');
select ok((select relrowsecurity from pg_class where oid='public.freelancer_profile_roles'::regclass),'role profile RLS enabled');
select ok((select relrowsecurity from pg_class where oid='public.freelancer_skills'::regclass),'skills RLS enabled');
select ok((select relrowsecurity from pg_class where oid='public.service_listings'::regclass),'listing RLS enabled');
select ok((select relrowsecurity from pg_class where oid='public.service_listing_skills'::regclass),'listing skill RLS enabled');
select ok((select relrowsecurity from pg_class where oid='public.portfolio_assets'::regclass),'portfolio RLS enabled');
select ok((select relrowsecurity from pg_class where oid='public.freelancer_moderation_events'::regclass),'moderation event RLS enabled');

select ok(has_table_privilege('egvox_api','public.freelancer_profiles','SELECT,INSERT,UPDATE'),'API role has profile CRUD grants');
select ok(has_table_privilege('egvox_api','public.service_listings','SELECT,INSERT,UPDATE'),'API role has listing CRUD grants');
select ok(not has_table_privilege('authenticated','public.service_listings','SELECT'),'authenticated clients cannot query business listings directly');
select ok(not has_table_privilege('anon','public.portfolio_assets','SELECT'),'anonymous clients cannot query private portfolio metadata');
select ok(not has_table_privilege('authenticated','public.portfolio_assets','SELECT'),'authenticated clients cannot query private portfolio metadata');

select ok((select not public from storage.buckets where id='egvox-freelancer-portfolio'),'portfolio storage bucket is private');
select ok((select file_size_limit=104857600 from storage.buckets where id='egvox-freelancer-portfolio'),'portfolio media object size is capped at 100 MiB');
select ok((select count(*)=3 from public.permissions where id in ('freelancer.profile.write','freelancer.listing.write','freelancer.moderation.decide')),'freelancer permissions registered');
select ok((select count(*)=0 from information_schema.columns where table_schema='public' and table_name='service_listings' and column_name in ('price','public_price','hourly_rate','unit_rate','price_range')),'public service listings contain no commercial columns');
select ok((select count(*)=0 from pg_policies where schemaname='storage' and tablename='objects' and policyname ilike '%freelancer%'),'portfolio Storage has no direct client object policies');

select ok(has_table_privilege('egvox_api','public.freelancer_moderation_events','INSERT'),'API can append moderation audit events');
select ok(not has_table_privilege('egvox_api','public.freelancer_moderation_events','UPDATE,DELETE'),'API cannot mutate or delete moderation audit events');
select has_column('public','portfolio_assets','storage_purge_pending','portfolio storage purge retry state is durable');
select ok(exists(select 1 from pg_constraint where conname='service_listing_persona_fk'),'listing role must be present on freelancer profile');
select ok(exists(select 1 from pg_constraint where conname='portfolio_listing_owner_fk'),'portfolio listing must belong to the same freelancer');
select ok(exists(select 1 from pg_policies where schemaname='public' and tablename='freelancer_skills' and policyname='freelancer_skills_api_all' and qual like '%verification_status%'),'only verified listing-linked skills can be read publicly');
select ok(exists(select 1 from pg_policies where schemaname='public' and tablename='freelancer_profile_roles' and policyname='freelancer_profile_roles_api_all' and qual like '%published%'),'only published approved role qualification status is public');

select * from finish();
rollback;
