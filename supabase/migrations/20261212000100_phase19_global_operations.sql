-- Phase 19 — Internationalization & Global Operations (Master PRD v1.3 §13, roadmap Phase 19).
-- Country, locale, legal, provider-capability and international delivery behavior becomes configuration that the backend reads
-- and enforces, so supported countries and locales change without changing core business logic:
--   * supported_locales             — languages (direction, fallback, translation status); replaces the hard-coded id/en checks.
--   * country_configurations        — per-country onboarding (open/closed), billing region, default locale/timezone, address format,
--                                     registration identifier label/pattern. Row 'ZZ' is the default for countries without a row.
--   * provider_country_capabilities — which payment provider may collect / pay out, in which currency, for which country, with limits.
--   * country_legal_documents       — versioned, localized legal terms per country (published by platform administrators).
--   * international_delivery_rules  — whether dataset downloads may go to a destination country (allowed / basis required / blocked).
--   * project timezone              — Vendor project listings and Official Projects carry an optional IANA timezone.
-- Seeded values reproduce the behavior before this migration exactly (Indonesia → Midtrans/IDR, every other country →
-- Stripe/USD, the same top-up limits, deliveries allowed). No legal text is seeded: legal documents are authored by the owner.
begin;

-- 0. Permission and helpers -----------------------------------------------------------------------------------------
insert into public.permissions(id,description) values
 ('platform.global.manage','Manage country, locale, legal document, payment-provider capability and international delivery configuration')
on conflict(id) do nothing;
insert into public.role_permissions(role_id,permission_id) values('super_admin','platform.global.manage') on conflict do nothing;

create or replace function public.is_valid_timezone(p_name text) returns boolean
language sql stable set search_path=pg_catalog as $$
  select p_name is not null and length(p_name) between 1 and 64 and exists(select 1 from pg_catalog.pg_timezone_names where name=p_name)
$$;
grant execute on function public.is_valid_timezone(text) to egvox_api,egvox_payments,egvox_worker;

-- Audit trail for every configuration change (target_id is not a uuid for country rows, so the key goes into metadata).
create or replace function public.global_config_audit() returns trigger
language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_key jsonb;
begin
 v_key := jsonb_strip_nulls(jsonb_build_object('locale',to_jsonb(new)->'code','country_code',to_jsonb(new)->'country_code','id',to_jsonb(new)->'id'));
 insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
 values(auth.uid(),'global.'||tg_table_name||'.'||lower(tg_op),tg_table_name,null,
        v_key||jsonb_build_object('after',to_jsonb(new)-'body')||case when tg_op='UPDATE' then jsonb_build_object('before',to_jsonb(old)-'body') else '{}'::jsonb end);
 return new;
end $$;
revoke all on function public.global_config_audit() from public,anon,authenticated;

create or replace function public.global_config_no_delete() returns trigger language plpgsql set search_path=pg_catalog,public as $$
begin raise exception '% rows are not deleted; disable or retire them instead',tg_table_name using errcode='55000'; end $$;

-- 1. Supported locales ----------------------------------------------------------------------------------------------
create table if not exists public.supported_locales (
 code text primary key check(code ~ '^[a-z]{2}(-[A-Z]{2})?$'),
 english_name text not null check(length(trim(english_name)) between 2 and 60),
 native_name text not null check(length(trim(native_name)) between 2 and 60),
 direction text not null default 'ltr' check(direction in ('ltr','rtl')),
 fallback_locale text references public.supported_locales(code),
 status text not null default 'inactive' check(status in ('active','inactive')),
 translation_status text not null default 'not_started' check(translation_status in ('complete','partial','not_started')),
 updated_by uuid references public.profiles(id),
 updated_at timestamptz not null default now(),
 check(fallback_locale is null or fallback_locale<>code),
 check(code='en' or fallback_locale is not null),
 check(status='inactive' or translation_status<>'not_started')
);
insert into public.supported_locales(code,english_name,native_name,direction,fallback_locale,status,translation_status) values
 ('en','English','English','ltr',null,'active','complete'),
 ('id','Indonesian','Bahasa Indonesia','ltr','en','active','complete')
on conflict(code) do nothing;
create or replace function public.supported_locale_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if tg_op='UPDATE' and new.code<>old.code then raise exception 'locale codes are immutable' using errcode='55000'; end if;
 if new.code='en' and new.status<>'active' then raise exception 'English is the platform fallback locale and stays active' using errcode='23514'; end if;
 new.updated_by := coalesce(auth.uid(),new.updated_by); new.updated_at := now();
 return new;
end $$;
drop trigger if exists supported_locales_guard on public.supported_locales;
revoke all on function public.supported_locale_guard() from public,anon,authenticated;
create trigger supported_locales_guard before insert or update on public.supported_locales for each row execute function public.supported_locale_guard();

alter table public.user_preferences drop constraint if exists user_preferences_locale_check;
alter table public.user_preferences drop constraint if exists user_preferences_locale_fk;
alter table public.user_preferences add constraint user_preferences_locale_fk foreign key(locale) references public.supported_locales(code);
alter table public.public_content drop constraint if exists public_content_locale_check;
alter table public.public_content drop constraint if exists public_content_locale_fk;
alter table public.public_content add constraint public_content_locale_fk foreign key(locale) references public.supported_locales(code);

-- Users choose only active locales and real IANA timezones.
create or replace function public.user_preferences_global_guard() returns trigger language plpgsql set search_path=pg_catalog,public as $$
begin
 if (tg_op='INSERT' or new.locale is distinct from old.locale)
    and not exists(select 1 from public.supported_locales where code=new.locale and status='active') then
   raise exception 'locale is not available' using errcode='23514';
 end if;
 if (tg_op='INSERT' or new.timezone is distinct from old.timezone) and not public.is_valid_timezone(new.timezone) then
   raise exception 'Unknown IANA timezone' using errcode='23514';
 end if;
 return new;
end $$;
drop trigger if exists user_preferences_global_guard on public.user_preferences;
create trigger user_preferences_global_guard before insert or update of locale,timezone on public.user_preferences
 for each row execute function public.user_preferences_global_guard();

-- 2. Country configuration ------------------------------------------------------------------------------------------
create table if not exists public.country_configurations (
 country_code char(2) primary key check(country_code ~ '^[A-Z]{2}$'),
 name_en text not null check(length(trim(name_en)) between 2 and 100),
 name_id text not null check(length(trim(name_id)) between 2 and 100),
 onboarding_status text not null default 'open' check(onboarding_status in ('open','closed')),
 payment_region text references public.payment_regions(region),
 default_locale text not null references public.supported_locales(code),
 default_timezone text not null,
 address_format jsonb not null check(jsonb_typeof(address_format)='object'),
 registration_label_en text not null check(length(trim(registration_label_en)) between 2 and 80),
 registration_label_id text not null check(length(trim(registration_label_id)) between 2 and 80),
 registration_pattern text check(registration_pattern is null or length(registration_pattern) between 2 and 200),
 config_version integer not null default 1 check(config_version>=1),
 updated_by uuid references public.profiles(id),
 updated_at timestamptz not null default now()
);
create or replace function public.country_configuration_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_allowed text[] := array['line1','line2','district','city','region','postal_code']; v_fields text[]; v_required text[]; v_probe boolean;
begin
 if tg_op='UPDATE' and new.country_code<>old.country_code then raise exception 'country codes are immutable' using errcode='55000'; end if;
 if not public.is_valid_timezone(new.default_timezone) then raise exception 'Unknown IANA timezone' using errcode='23514'; end if;
 if jsonb_typeof(new.address_format->'fields')<>'array' or jsonb_typeof(new.address_format->'required')<>'array' then
   raise exception 'address_format needs fields and required arrays' using errcode='23514';
 end if;
 select array_agg(x) into v_fields from jsonb_array_elements_text(new.address_format->'fields') x;
 select coalesce(array_agg(x),'{}') into v_required from jsonb_array_elements_text(new.address_format->'required') x;
 if v_fields is null or not (v_fields <@ v_allowed) or not (v_required <@ v_fields) or not ('line1'=any(v_fields)) then
   raise exception 'address_format fields must be a subset of line1, line2, district, city, region, postal_code and include line1' using errcode='23514';
 end if;
 if new.address_format ? 'postal_code_pattern' and new.address_format->>'postal_code_pattern' is not null then
   begin v_probe := '' ~ (new.address_format->>'postal_code_pattern');
   exception when others then raise exception 'postal_code_pattern is not a valid regular expression' using errcode='23514'; end;
 end if;
 if new.registration_pattern is not null then
   begin v_probe := '' ~ new.registration_pattern;
   exception when others then raise exception 'registration_pattern is not a valid regular expression' using errcode='23514'; end;
 end if;
 if tg_op='UPDATE' then new.config_version := old.config_version+1; end if;
 new.updated_by := coalesce(auth.uid(),new.updated_by); new.updated_at := now();
 return new;
end $$;
drop trigger if exists country_configurations_guard on public.country_configurations;
revoke all on function public.country_configuration_guard() from public,anon,authenticated;
create trigger country_configurations_guard before insert or update on public.country_configurations for each row execute function public.country_configuration_guard();
drop trigger if exists country_configurations_no_delete on public.country_configurations;
create trigger country_configurations_no_delete before delete on public.country_configurations for each row execute function public.global_config_no_delete();

insert into public.country_configurations(country_code,name_en,name_id,onboarding_status,payment_region,default_locale,default_timezone,address_format,
  registration_label_en,registration_label_id,registration_pattern) values
 ('ZZ','All other countries','Negara lainnya','open','international','en','UTC',
  '{"fields":["line1","line2","city","region","postal_code"],"required":["line1","city"],"postal_code_pattern":null}',
  'Company registration number','Nomor registrasi perusahaan',null),
 ('ID','Indonesia','Indonesia','open','indonesia','id','Asia/Jakarta',
  '{"fields":["line1","line2","district","city","region","postal_code"],"required":["line1","city","region","postal_code"],"postal_code_pattern":"^[0-9]{5}$",
    "labels":{"district":{"en":"District (Kecamatan)","id":"Kecamatan"},"city":{"en":"City / Regency","id":"Kota / Kabupaten"},"region":{"en":"Province","id":"Provinsi"}}}',
  'NIB or NPWP','NIB atau NPWP','^[0-9][0-9. -]{12,21}$')
on conflict(country_code) do nothing;

-- Effective configuration for a country: its own row, otherwise the 'ZZ' default.
create or replace function public.country_configuration(p_country text) returns public.country_configurations
language sql stable set search_path=pg_catalog,public as $$
  select c.* from public.country_configurations c
   where c.country_code in (upper(coalesce(p_country,'')),'ZZ')
   order by (c.country_code='ZZ') limit 1
$$;
grant execute on function public.country_configuration(text) to egvox_api,egvox_payments,egvox_worker;

-- Billing region follows the country configuration at creation (profiles stay immutable afterwards).
alter table public.billing_profiles drop constraint if exists billing_profiles_check;
create or replace function public.billing_profile_region_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_region text;
begin
 v_region := (public.country_configuration(new.country_code)).payment_region;
 if v_region is null then raise exception 'billing is not available for this country' using errcode='23514'; end if;
 if new.region<>v_region then raise exception 'billing region must follow the country configuration' using errcode='23514'; end if;
 return new;
end $$;
revoke all on function public.billing_profile_region_guard() from public,anon,authenticated;
drop trigger if exists billing_profiles_region_guard on public.billing_profiles;
create trigger billing_profiles_region_guard before insert on public.billing_profiles for each row execute function public.billing_profile_region_guard();

-- Organizations are not created for countries whose onboarding is closed.
create or replace function public.organization_country_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if (public.country_configuration(new.country_code)).onboarding_status<>'open' then
   raise exception 'onboarding is not available for this country' using errcode='23514';
 end if;
 return new;
end $$;
revoke all on function public.organization_country_guard() from public,anon,authenticated;
drop trigger if exists organizations_country_guard on public.organizations;
create trigger organizations_country_guard before insert on public.organizations for each row execute function public.organization_country_guard();

-- 3. Payment provider country capability matrix ---------------------------------------------------------------------
create table if not exists public.provider_country_capabilities (
 id uuid primary key default gen_random_uuid(),
 provider text not null check(provider in ('stripe','midtrans')),
 country_code char(2) not null check(country_code ~ '^[A-Z]{2}$'),
 currency char(3) not null check(currency ~ '^[A-Z]{3}$'),
 capability text not null check(capability in ('collect','payout')),
 status text not null default 'enabled' check(status in ('enabled','disabled')),
 min_minor bigint check(min_minor is null or min_minor>0),
 max_minor bigint check(max_minor is null or max_minor>0),
 note text check(note is null or length(note)<=500),
 updated_by uuid references public.profiles(id),
 updated_at timestamptz not null default now(),
 unique(provider,country_code,currency,capability),
 check(min_minor is null or max_minor is null or max_minor>min_minor)
);
create or replace function public.provider_capability_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if tg_op='UPDATE' and row(new.provider,new.country_code,new.currency,new.capability) is distinct from row(old.provider,old.country_code,old.currency,old.capability) then
   raise exception 'capability keys are immutable; add a new row instead' using errcode='55000';
 end if;
 if not exists(select 1 from public.payment_regions where provider=new.provider and currency=new.currency) then
   raise exception 'provider and currency must match a configured payment region' using errcode='23514';
 end if;
 new.updated_by := coalesce(auth.uid(),new.updated_by); new.updated_at := now();
 return new;
end $$;
drop trigger if exists provider_country_capabilities_guard on public.provider_country_capabilities;
revoke all on function public.provider_capability_guard() from public,anon,authenticated;
create trigger provider_country_capabilities_guard before insert or update on public.provider_country_capabilities for each row execute function public.provider_capability_guard();
drop trigger if exists provider_country_capabilities_no_delete on public.provider_country_capabilities;
create trigger provider_country_capabilities_no_delete before delete on public.provider_country_capabilities for each row execute function public.global_config_no_delete();

insert into public.provider_country_capabilities(provider,country_code,currency,capability,status,min_minor,max_minor,note) values
 ('stripe','ZZ','USD','collect','enabled',1000,100000000,'Recruitment Balance top-ups (international region)'),
 ('midtrans','ID','IDR','collect','enabled',5000000,100000000000,'Recruitment Balance top-ups (Indonesia region)'),
 ('stripe','ZZ','USD','payout','enabled',null,null,'Stripe Express payouts'),
 ('midtrans','ZZ','IDR','payout','enabled',null,null,'Midtrans Iris payouts to Indonesian bank accounts')
on conflict(provider,country_code,currency,capability) do nothing;

-- Effective capability: the country's own row for this provider/currency/capability, otherwise the 'ZZ' row; null = not offered.
create or replace function public.provider_capability(p_provider text,p_country text,p_currency text,p_capability text)
returns public.provider_country_capabilities language sql stable set search_path=pg_catalog,public as $$
  select c.* from public.provider_country_capabilities c
   where c.provider=p_provider and c.currency=upper(p_currency) and c.capability=p_capability and c.country_code in (upper(coalesce(p_country,'')),'ZZ')
   order by (c.country_code='ZZ') limit 1
$$;
grant execute on function public.provider_capability(text,text,text,text) to egvox_api,egvox_payments,egvox_worker;

-- Top-ups are enforced against the matrix in the database as well as in the API.
create or replace function public.payment_order_capability_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_country text; c public.provider_country_capabilities;
begin
 if new.purpose<>'recruitment_topup' then return new; end if;
 select country_code into v_country from public.billing_profiles where organization_id=new.organization_id;
 c := public.provider_capability(new.provider,v_country,new.currency,'collect');
 if c.id is null or c.status<>'enabled' then raise exception 'this payment provider is not available for the organization country' using errcode='23514'; end if;
 if (c.min_minor is not null and new.amount_minor<c.min_minor) or (c.max_minor is not null and new.amount_minor>c.max_minor) then
   raise exception 'amount is outside the provider limits for this country' using errcode='23514';
 end if;
 return new;
end $$;
revoke all on function public.payment_order_capability_guard() from public,anon,authenticated;
drop trigger if exists payment_orders_capability_guard on public.payment_orders;
create trigger payment_orders_capability_guard before insert on public.payment_orders for each row execute function public.payment_order_capability_guard();

create or replace function public.payout_account_capability_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_country text; v_currency text; c public.provider_country_capabilities;
begin
 if tg_op='UPDATE' and not (new.status='active' and old.status<>'active') then return new; end if;
 select country_code into v_country from public.profiles where id=new.freelancer_user_id;
 select currency into v_currency from public.payment_regions where region=new.region;
 c := public.provider_capability(new.provider,v_country,v_currency,'payout');
 if c.id is null or c.status<>'enabled' then raise exception 'payouts with this provider are not available for your country' using errcode='23514'; end if;
 return new;
end $$;
revoke all on function public.payout_account_capability_guard() from public,anon,authenticated;
drop trigger if exists payout_accounts_capability_guard on public.payout_accounts;
create trigger payout_accounts_capability_guard before insert or update of status on public.payout_accounts for each row execute function public.payout_account_capability_guard();

-- 4. Localized legal documents per country --------------------------------------------------------------------------
create table if not exists public.country_legal_documents (
 id uuid primary key default gen_random_uuid(),
 document_kind text not null check(document_kind in ('organization_terms','freelancer_terms','recruiter_terms','privacy_notice')),
 country_code char(2) not null check(country_code ~ '^[A-Z]{2}$'),
 locale text not null references public.supported_locales(code),
 version text not null check(version ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}(\.[0-9]{1,3})?$'),
 title text not null check(length(trim(title)) between 3 and 200),
 body text not null check(length(trim(body)) between 50 and 200000),
 status text not null default 'draft' check(status in ('draft','published','retired')),
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 published_by uuid references public.profiles(id),
 published_at timestamptz,
 retired_at timestamptz,
 unique(document_kind,country_code,locale,version),
 check((status='draft')=(published_at is null)),
 check((status='retired')=(retired_at is not null))
);
create unique index if not exists country_legal_documents_published_key on public.country_legal_documents(document_kind,country_code,locale) where status='published';
create or replace function public.country_legal_document_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if tg_op='INSERT' then
   if new.status<>'draft' then raise exception 'legal documents start as drafts' using errcode='23514'; end if;
   new.created_by := coalesce(auth.uid(),new.created_by); new.published_by := null; new.published_at := null; new.retired_at := null;
   return new;
 end if;
 if row(new.id,new.document_kind,new.country_code,new.locale,new.version,new.created_by,new.created_at)
    is distinct from row(old.id,old.document_kind,old.country_code,old.locale,old.version,old.created_by,old.created_at) then
   raise exception 'legal document identity is immutable' using errcode='55000';
 end if;
 if old.status='retired' then raise exception 'retired legal documents are final' using errcode='55000'; end if;
 if old.status='published' then
   if new.status<>'retired' or new.title<>old.title or new.body<>old.body then
     raise exception 'published legal documents are immutable; publish a new version' using errcode='55000';
   end if;
   new.retired_at := now(); new.updated_at := now();
   return new;
 end if;
 -- draft
 if new.status='retired' then raise exception 'drafts are published or edited, not retired' using errcode='23514'; end if;
 if new.status='published' then
   update public.country_legal_documents set status='retired'
    where document_kind=new.document_kind and country_code=new.country_code and locale=new.locale and status='published' and id<>new.id;
   new.published_by := auth.uid(); new.published_at := now();
 end if;
 new.updated_at := now();
 return new;
end $$;
revoke all on function public.country_legal_document_guard() from public,anon,authenticated;
drop trigger if exists country_legal_documents_guard on public.country_legal_documents;
create trigger country_legal_documents_guard before insert or update on public.country_legal_documents for each row execute function public.country_legal_document_guard();
drop trigger if exists country_legal_documents_no_delete on public.country_legal_documents;
create trigger country_legal_documents_no_delete before delete on public.country_legal_documents for each row execute function public.global_config_no_delete();

-- Resolution: the country's own documents first (requested locale, its fallback, English, then any locale), otherwise the 'ZZ'
-- default in the same order. This matches the scope organizations_terms_guard enforces (country documents win over the default).
create or replace function public.resolve_legal_document(p_kind text,p_country text,p_locale text) returns public.country_legal_documents
language sql stable set search_path=pg_catalog,public as $$
  with prefs as (
    select l.code locale, 0 rank from public.supported_locales l where l.code=p_locale
    union all select l.fallback_locale, 1 from public.supported_locales l where l.code=p_locale and l.fallback_locale is not null
    union all select 'en', 2)
  select d.* from public.country_legal_documents d left join (select locale,min(rank) rank from prefs group by locale) p on p.locale=d.locale
   where d.document_kind=p_kind and d.status='published' and d.country_code in (upper(coalesce(p_country,'')),'ZZ')
   order by (d.country_code='ZZ'), coalesce(p.rank,9), d.locale limit 1
$$;
grant execute on function public.resolve_legal_document(text,text,text) to egvox_api,egvox_worker;

-- Once organization terms are published for a country (or the default), new organizations must accept a published version.
create or replace function public.organization_terms_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_scope text;
begin
 select case when exists(select 1 from public.country_legal_documents where document_kind='organization_terms' and status='published' and country_code=upper(new.country_code))
             then upper(new.country_code)
             when exists(select 1 from public.country_legal_documents where document_kind='organization_terms' and status='published' and country_code='ZZ')
             then 'ZZ' end into v_scope;
 if v_scope is not null and not exists(select 1 from public.country_legal_documents where document_kind='organization_terms' and status='published'
      and country_code=v_scope and version=new.terms_version) then
   raise exception 'the current published organization terms must be accepted' using errcode='23514';
 end if;
 return new;
end $$;
revoke all on function public.organization_terms_guard() from public,anon,authenticated;
drop trigger if exists organizations_terms_guard on public.organizations;
create trigger organizations_terms_guard before insert on public.organizations for each row execute function public.organization_terms_guard();

-- 5. International delivery rules -----------------------------------------------------------------------------------
create table if not exists public.international_delivery_rules (
 country_code char(2) primary key check(country_code ~ '^[A-Z]{2}$'),
 status text not null check(status in ('allowed','basis_required','blocked')),
 note text check(note is null or length(note)<=1000),
 updated_by uuid references public.profiles(id),
 updated_at timestamptz not null default now()
);
create or replace function public.delivery_rule_touch() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if tg_op='UPDATE' and new.country_code<>old.country_code then raise exception 'country codes are immutable' using errcode='55000'; end if;
 new.updated_by := coalesce(auth.uid(),new.updated_by); new.updated_at := now(); return new;
end $$;
drop trigger if exists international_delivery_rules_touch on public.international_delivery_rules;
revoke all on function public.delivery_rule_touch() from public,anon,authenticated;
create trigger international_delivery_rules_touch before insert or update on public.international_delivery_rules for each row execute function public.delivery_rule_touch();
drop trigger if exists international_delivery_rules_no_delete on public.international_delivery_rules;
create trigger international_delivery_rules_no_delete before delete on public.international_delivery_rules for each row execute function public.global_config_no_delete();
insert into public.international_delivery_rules(country_code,status,note) values('ZZ','allowed','Default for countries without a specific rule')
on conflict(country_code) do nothing;

create or replace function public.delivery_rule_for(p_country text) returns text language sql stable set search_path=pg_catalog,public as $$
  select r.status from public.international_delivery_rules r where r.country_code in (upper(coalesce(p_country,'')),'ZZ')
   order by (r.country_code='ZZ') limit 1
$$;
grant execute on function public.delivery_rule_for(text) to egvox_api,egvox_worker;

alter table public.delivery_grants add column if not exists transfer_basis text check(transfer_basis is null or length(trim(transfer_basis)) between 10 and 500);
alter table public.delivery_grants add column if not exists destination_countries text[] not null default '{}';

-- Destination = the grantee's profile country and the countries of the receiving organizations the grantee belongs to.
create or replace function public.delivery_grant_international_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_countries text[]; v_status text; v_country text; v_basis_needed boolean := false;
begin
 if tg_op='UPDATE' then
   if new.transfer_basis is distinct from old.transfer_basis or new.destination_countries is distinct from old.destination_countries then
     raise exception 'grant terms are immutable' using errcode='55000';
   end if;
   return new;
 end if;
 select coalesce(array_agg(distinct c) filter (where c is not null),'{}') into v_countries from (
   select upper(trim(pr.country_code)) c from public.profiles pr where pr.id=new.grantee_user_id
   union all
   select o.country_code::text from public.dataset_packages p join public.organizations o on o.id=p.organization_id
     join public.organization_members m on m.organization_id=o.id and m.user_id=new.grantee_user_id and m.status='active' where p.id=new.package_id
   union all
   select o.country_code::text from public.enterprise_deliveries d join public.organizations o on o.id=d.organization_id
     join public.organization_members m on m.organization_id=o.id and m.user_id=new.grantee_user_id and m.status='active'
     where d.package_id=new.package_id and d.status in ('submitted','accepted')) s;
 if cardinality(v_countries)=0 then v_countries := array['ZZ']; end if;
 foreach v_country in array v_countries loop
   v_status := public.delivery_rule_for(v_country);
   if v_status='blocked' then raise exception 'dataset delivery to this destination country is blocked' using errcode='42501'; end if;
   if v_status='basis_required' then v_basis_needed := true; end if;
 end loop;
 if v_basis_needed and new.transfer_basis is null then
   raise exception 'a cross-border transfer basis is required for this destination country' using errcode='23514';
 end if;
 new.destination_countries := v_countries;
 return new;
end $$;
revoke all on function public.delivery_grant_international_guard() from public,anon,authenticated;
drop trigger if exists delivery_grants_international_guard on public.delivery_grants;
create trigger delivery_grants_international_guard before insert or update on public.delivery_grants for each row execute function public.delivery_grant_international_guard();

-- 6. Project timezone -----------------------------------------------------------------------------------------------
alter table public.project_listings add column if not exists timezone text;
alter table public.official_projects add column if not exists timezone text;
create or replace function public.project_timezone_guard() returns trigger language plpgsql set search_path=pg_catalog,public as $$
begin
 if new.timezone is not null and (tg_op='INSERT' or new.timezone is distinct from old.timezone) and not public.is_valid_timezone(new.timezone) then
   raise exception 'Unknown IANA timezone' using errcode='23514';
 end if;
 return new;
end $$;
drop trigger if exists project_listings_timezone_guard on public.project_listings;
create trigger project_listings_timezone_guard before insert or update of timezone on public.project_listings for each row execute function public.project_timezone_guard();
drop trigger if exists official_projects_timezone_guard on public.official_projects;
create trigger official_projects_timezone_guard before insert or update of timezone on public.official_projects for each row execute function public.project_timezone_guard();

-- 7. Audit, RLS and grants ------------------------------------------------------------------------------------------
drop trigger if exists supported_locales_audit on public.supported_locales;
create trigger supported_locales_audit after insert or update on public.supported_locales for each row execute function public.global_config_audit();
drop trigger if exists country_configurations_audit on public.country_configurations;
create trigger country_configurations_audit after insert or update on public.country_configurations for each row execute function public.global_config_audit();
drop trigger if exists provider_country_capabilities_audit on public.provider_country_capabilities;
create trigger provider_country_capabilities_audit after insert or update on public.provider_country_capabilities for each row execute function public.global_config_audit();
drop trigger if exists international_delivery_rules_audit on public.international_delivery_rules;
create trigger international_delivery_rules_audit after insert or update on public.international_delivery_rules for each row execute function public.global_config_audit();
drop trigger if exists country_legal_documents_audit on public.country_legal_documents;
create trigger country_legal_documents_audit after insert or update on public.country_legal_documents for each row execute function public.global_config_audit();

alter table public.supported_locales enable row level security;
alter table public.country_configurations enable row level security;
alter table public.provider_country_capabilities enable row level security;
alter table public.country_legal_documents enable row level security;
alter table public.international_delivery_rules enable row level security;

drop policy if exists supported_locales_read on public.supported_locales;
create policy supported_locales_read on public.supported_locales for select to egvox_api,egvox_payments,egvox_worker using (true);
drop policy if exists supported_locales_manage on public.supported_locales;
create policy supported_locales_manage on public.supported_locales for all to egvox_api
 using (public.has_permission('platform.global.manage',null)) with check (public.has_permission('platform.global.manage',null));

drop policy if exists country_configurations_read on public.country_configurations;
create policy country_configurations_read on public.country_configurations for select to egvox_api,egvox_payments,egvox_worker using (true);
drop policy if exists country_configurations_manage on public.country_configurations;
create policy country_configurations_manage on public.country_configurations for all to egvox_api
 using (public.has_permission('platform.global.manage',null)) with check (public.has_permission('platform.global.manage',null));

drop policy if exists provider_country_capabilities_read on public.provider_country_capabilities;
create policy provider_country_capabilities_read on public.provider_country_capabilities for select to egvox_api,egvox_payments using (true);
drop policy if exists provider_country_capabilities_manage on public.provider_country_capabilities;
create policy provider_country_capabilities_manage on public.provider_country_capabilities for all to egvox_api
 using (public.has_permission('platform.global.manage',null)) with check (public.has_permission('platform.global.manage',null));

-- Published legal documents are public; drafts and retired versions are visible to configuration managers only.
drop policy if exists country_legal_documents_read on public.country_legal_documents;
create policy country_legal_documents_read on public.country_legal_documents for select to egvox_api,egvox_worker
 using (status='published' or public.has_permission('platform.global.manage',null));
drop policy if exists country_legal_documents_manage on public.country_legal_documents;
create policy country_legal_documents_manage on public.country_legal_documents for all to egvox_api
 using (public.has_permission('platform.global.manage',null)) with check (public.has_permission('platform.global.manage',null));

drop policy if exists international_delivery_rules_read on public.international_delivery_rules;
create policy international_delivery_rules_read on public.international_delivery_rules for select to egvox_api,egvox_worker using (true);
drop policy if exists international_delivery_rules_manage on public.international_delivery_rules;
create policy international_delivery_rules_manage on public.international_delivery_rules for all to egvox_api
 using (public.has_permission('platform.global.manage',null)) with check (public.has_permission('platform.global.manage',null));

revoke all on public.supported_locales,public.country_configurations,public.provider_country_capabilities,public.country_legal_documents,
  public.international_delivery_rules from public,anon,authenticated;
grant select,insert,update on public.supported_locales,public.country_configurations,public.provider_country_capabilities,
  public.country_legal_documents,public.international_delivery_rules to egvox_api;
grant select on public.supported_locales,public.country_configurations,public.provider_country_capabilities to egvox_payments;
grant select on public.supported_locales,public.country_configurations,public.country_legal_documents,public.international_delivery_rules to egvox_worker;
revoke all on function public.country_configuration(text),public.provider_capability(text,text,text,text),public.resolve_legal_document(text,text,text),
  public.delivery_rule_for(text),public.is_valid_timezone(text) from public,anon,authenticated;
grant execute on function public.country_configuration(text),public.provider_capability(text,text,text,text),public.is_valid_timezone(text) to egvox_api,egvox_payments,egvox_worker;
grant execute on function public.resolve_legal_document(text,text,text),public.delivery_rule_for(text) to egvox_api,egvox_worker;

-- 8. Organization onboarding fix (found by the Phase 19 onboarding tests) ------------------------------------------
-- members_create_owner read public.profiles, whose SELECT policy reads organization_members, so inserting the owner
-- membership failed with "infinite recursion detected in policy for relation organization_members". The active-profile
-- check moves into the existing SECURITY DEFINER helper (no RLS evaluation), and the policy no longer reads profiles.
create or replace function public.organization_owner_role_valid(p_org_id uuid,p_role_id text)
returns boolean language sql stable security definer
set search_path=pg_catalog,public,auth as $$
  select exists (
    select 1 from public.organizations o
    where o.id=p_org_id and o.created_by=auth.uid()
      and ((o.kind='vendor' and p_role_id='vendor_owner')
        or (o.kind='enterprise' and p_role_id='enterprise_owner'))
  ) and exists (select 1 from public.profiles p where p.id=auth.uid() and p.status='active');
$$;
revoke all on function public.organization_owner_role_valid(uuid,text) from public,anon,authenticated;
grant execute on function public.organization_owner_role_valid(uuid,text) to egvox_api;
drop policy if exists members_create_owner on public.organization_members;
create policy members_create_owner on public.organization_members for insert to authenticated,egvox_api
  with check (user_id=auth.uid() and created_by=auth.uid() and status='active' and public.organization_owner_role_valid(organization_id,role_id));

commit;
