-- Phase 19 global operations: country, locale, legal, provider-capability and delivery configuration is data that only
-- Super Admins (MFA) change, every change is audited, and the database enforces it (onboarding, billing region, top-up
-- limits, organization terms, delivery destinations, locales and timezones).
begin;
create extension if not exists pgtap;
select plan(28);

select ok((select count(*)=5 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relrowsecurity
  and c.relname in ('supported_locales','country_configurations','provider_country_capabilities','country_legal_documents','international_delivery_rules')),
  'Global configuration tables have RLS enabled');
select ok(not has_table_privilege('authenticated','public.country_configurations','SELECT') and not has_table_privilege('anon','public.country_legal_documents','SELECT')
  and not has_table_privilege('authenticated','public.provider_country_capabilities','UPDATE')
  and not has_function_privilege('anon','public.resolve_legal_document(text,text,text)','EXECUTE'),'Browser roles have no access to configuration');
select is((public.country_configuration('fr')).country_code::text,'ZZ','Countries without a row use the ZZ default');
select is((public.country_configuration('id')).payment_region,'indonesia','Indonesia bills in the Indonesia region');
select is((public.provider_capability('stripe','FR','USD','collect')).min_minor,1000::bigint,'Stripe collection limits fall back to the default row');
select ok((public.provider_capability('midtrans','FR','IDR','collect')).id is null,'Midtrans collection is not offered outside Indonesia');

insert into auth.users(id,email) values('19000000-0000-0000-0000-00000000000a','root@p19.test'),('19000000-0000-0000-0000-00000000000b','user@p19.test');
insert into public.user_role_assignments(user_id,role_id,organization_id,status) values('19000000-0000-0000-0000-00000000000a','super_admin',null,'active');
create function pg_temp.as_user(u text) returns void language sql as $$
 select set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','aal','aal2',
   'amr',jsonb_build_array(jsonb_build_object('method','totp','timestamp',extract(epoch from now())::bigint::text)))::text,true) $$;
create temp table p19(k text primary key, n bigint); grant all on p19 to egvox_api;
create temp table p19s(k text primary key, state text); grant all on p19s to egvox_api;
create function pg_temp.try(k text, q text) returns void language plpgsql as $$
begin
 begin execute q; insert into p19s values(k,'ok');
 exception when others then insert into p19s values(k,sqlstate); end;
end $$;

-- Only configuration managers write.
select pg_temp.as_user('19000000-0000-0000-0000-00000000000b');
set local role egvox_api;
select pg_temp.try('nonadmin_insert',$q$insert into public.country_configurations(country_code,name_en,name_id,default_locale,default_timezone,address_format,registration_label_en,registration_label_id)
  values('SG','Singapore','Singapura','en','Asia/Singapore','{"fields":["line1","postal_code"],"required":["line1"]}','UEN','UEN')$q$);
update public.provider_country_capabilities set status='disabled' where provider='stripe';
insert into p19 select 'stripe_enabled',count(*) from public.provider_country_capabilities where provider='stripe' and status='enabled';
select pg_temp.as_user('19000000-0000-0000-0000-00000000000a');
select pg_temp.try('admin_insert',$q$insert into public.country_configurations(country_code,name_en,name_id,onboarding_status,payment_region,default_locale,default_timezone,address_format,
  registration_label_en,registration_label_id) values('SG','Singapore','Singapura','closed','international','en','Asia/Singapore',
  '{"fields":["line1","postal_code"],"required":["line1"],"postal_code_pattern":"^[0-9]{6}$"}','UEN','UEN')$q$);
select pg_temp.try('bad_tz',$q$insert into public.country_configurations(country_code,name_en,name_id,default_locale,default_timezone,address_format,registration_label_en,registration_label_id)
  values('MY','Malaysia','Malaysia','en','Mars/Olympus','{"fields":["line1"],"required":["line1"]}','SSM','SSM')$q$);
select pg_temp.try('bad_addr',$q$insert into public.country_configurations(country_code,name_en,name_id,default_locale,default_timezone,address_format,registration_label_en,registration_label_id)
  values('MY','Malaysia','Malaysia','en','Asia/Kuala_Lumpur','{"fields":["street"],"required":[]}','SSM','SSM')$q$);
insert into public.country_configurations(country_code,name_en,name_id,payment_region,default_locale,default_timezone,address_format,registration_label_en,registration_label_id)
  values('MY','Malaysia','Malaysia',null,'en','Asia/Kuala_Lumpur','{"fields":["line1","city"],"required":["line1"]}','SSM number','Nomor SSM');
update public.provider_country_capabilities set status='disabled',note='Suspended for review' where provider='midtrans' and country_code='ID' and capability='collect';
select pg_temp.try('delete',$q$delete from public.international_delivery_rules where country_code='ZZ'$q$);
insert into public.international_delivery_rules(country_code,status,note) values('KP','blocked','Not permitted'),('BR','basis_required','Transfer basis needed');
reset role;
select is((select n from p19 where k='stripe_enabled'),2::bigint,'Updates by non-managers change nothing');
select is((select state from p19s where k='nonadmin_insert'),'42501','Users without platform.global.manage cannot add countries');
select is((select state from p19s where k='admin_insert'),'ok','Super Admin adds a country');
select is((select state from p19s where k='bad_tz'),'23514','Unknown timezones are rejected');
select is((select state from p19s where k='bad_addr'),'23514','Unknown address fields are rejected');
select is((select state from p19s where k='delete'),'42501','The API cannot delete configuration rows');
select throws_ok($$delete from public.international_delivery_rules where country_code='ZZ'$$,'55000',null,'Configuration rows are disabled, not deleted');
select ok(exists(select 1 from public.audit_events where action='global.country_configurations.insert' and metadata->>'country_code'='SG'
  and actor_user_id='19000000-0000-0000-0000-00000000000a'),'Configuration changes are audited with the actor');

-- Enforcement.
select throws_ok($$insert into public.organizations(kind,legal_name,country_code,registration_identifier,business_email,industry,contact_person,authorized_representative,
  business_purpose,terms_accepted_at,terms_version,created_by) values('vendor','P19 SG','SG','201912345K','sg@p19.test','data','A','A','purpose text',now(),'2026-11-26',
  '19000000-0000-0000-0000-00000000000b')$$,'23514',null,'Organizations are not created where onboarding is closed');
insert into public.organizations(id,kind,legal_name,country_code,registration_identifier,business_email,industry,contact_person,authorized_representative,
  business_purpose,terms_accepted_at,terms_version,verification_status,created_by) values
 ('19000000-0000-0000-0000-0000000000a1','vendor','P19 MY','MY','P19-MY','my@p19.test','data','A','A','purpose text',now(),'2026-11-26','approved','19000000-0000-0000-0000-00000000000b'),
 ('19000000-0000-0000-0000-0000000000a2','vendor','P19 ID','ID','P19-ID','id@p19.test','data','A','A','purpose text',now(),'2026-11-26','approved','19000000-0000-0000-0000-00000000000b');
select throws_ok($$insert into public.billing_profiles(organization_id,region,country_code,created_by)
  values('19000000-0000-0000-0000-0000000000a1','international','MY','19000000-0000-0000-0000-00000000000b')$$,'23514',null,
  'Billing is unavailable where the country has no payment region');
select throws_ok($$insert into public.billing_profiles(organization_id,region,country_code,created_by)
  values('19000000-0000-0000-0000-0000000000a2','international','ID','19000000-0000-0000-0000-00000000000b')$$,'23514',null,
  'The billing region follows the country configuration');
insert into public.billing_profiles(organization_id,region,country_code,created_by) values('19000000-0000-0000-0000-0000000000a2','indonesia','ID','19000000-0000-0000-0000-00000000000b');
select throws_ok($$insert into public.payment_orders(organization_id,region,provider,currency,amount_minor,provider_order_id,idempotency_key_hash,created_by)
  values('19000000-0000-0000-0000-0000000000a2','indonesia','midtrans','IDR',10000000,'EGX-ID-P19TEST01',repeat('a',64),'19000000-0000-0000-0000-00000000000b')$$,
  '23514',null,'Top-ups stop when the provider capability for the country is disabled');
select is(public.delivery_rule_for('kp'),'blocked','Blocked destinations resolve per country');
select is(public.delivery_rule_for('FR'),'allowed','Other destinations use the default rule');

-- Legal documents: draft → publish → immutable; organizations must accept the published version.
select pg_temp.as_user('19000000-0000-0000-0000-00000000000a');
set local role egvox_api;
insert into public.country_legal_documents(document_kind,country_code,locale,version,title,body,created_by)
  values('organization_terms','ZZ','en','2026-12-01','EgvoX Organization Terms',repeat('Organization terms clause. ',5),'19000000-0000-0000-0000-00000000000a');
update public.country_legal_documents set status='published' where document_kind='organization_terms' and version='2026-12-01';
select pg_temp.try('legal_immutable',$q$update public.country_legal_documents set body=repeat('Changed clause text here. ',5) where version='2026-12-01'$q$);
reset role;
select is((select state from p19s where k='legal_immutable'),'55000','Published legal documents are immutable');
select is((public.resolve_legal_document('organization_terms','ID','id')).version,'2026-12-01','Indonesian users fall back to the default English terms');
select throws_ok($$insert into public.organizations(kind,legal_name,country_code,registration_identifier,business_email,industry,contact_person,authorized_representative,
  business_purpose,terms_accepted_at,terms_version,created_by) values('vendor','P19 FR','FR','P19-FR','fr@p19.test','data','A','A','purpose text',now(),'2026-11-26',
  '19000000-0000-0000-0000-00000000000b')$$,'23514',null,'An outdated terms version is refused once terms are published');
select lives_ok($$insert into public.organizations(kind,legal_name,country_code,registration_identifier,business_email,industry,contact_person,authorized_representative,
  business_purpose,terms_accepted_at,terms_version,created_by) values('vendor','P19 FR','FR','P19-FR','fr@p19.test','data','A','A','purpose text',now(),'2026-12-01',
  '19000000-0000-0000-0000-00000000000b')$$,'The published terms version is accepted');

-- Locales and timezones.
select throws_ok($$update public.user_preferences set locale='fr' where user_id='19000000-0000-0000-0000-00000000000b'$$,'23514',null,'Unknown locales are rejected');
select throws_ok($$insert into public.user_preferences(user_id,locale,timezone) values('19000000-0000-0000-0000-00000000000b','en','Mars/Olympus')
  on conflict(user_id) do update set timezone=excluded.timezone$$,'23514',null,'Unknown timezones are rejected');

-- Owner membership after self-service onboarding (recursion fix).
select pg_temp.as_user('19000000-0000-0000-0000-00000000000b');
set local role egvox_api;
select pg_temp.try('owner_onboard',$q$insert into public.organizations(id,kind,legal_name,country_code,registration_identifier,business_email,industry,contact_person,
  authorized_representative,business_purpose,terms_accepted_at,terms_version,verification_status,catalog_publishing_enabled,created_by)
  values('19000000-0000-0000-0000-0000000000c1','enterprise','P19 DE','DE','P19-DE','de@p19.test','data','A','A','purpose text',now(),'2026-12-01','submitted',false,
  '19000000-0000-0000-0000-00000000000b')$q$);
select pg_temp.try('owner_member',$q$insert into public.organization_members(organization_id,user_id,role_id,status,created_by)
  values('19000000-0000-0000-0000-0000000000c1','19000000-0000-0000-0000-00000000000b','enterprise_owner','active','19000000-0000-0000-0000-00000000000b')$q$);
select pg_temp.try('owner_wrong_role',$q$insert into public.organization_members(organization_id,user_id,role_id,status,created_by)
  values('19000000-0000-0000-0000-0000000000a1','19000000-0000-0000-0000-00000000000b','enterprise_owner','active','19000000-0000-0000-0000-00000000000b')$q$);
reset role;
select ok((select state from p19s where k='owner_onboard')='ok' and (select state from p19s where k='owner_member')='ok',
  'Self-service onboarding adds the owner membership without RLS recursion');
select is((select state from p19s where k='owner_wrong_role'),'42501','Owner roles must match the organization kind and creator');

select * from finish();
rollback;
