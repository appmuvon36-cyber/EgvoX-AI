-- Super Admin user & organization directory: authorization (recent MFA), completeness gaps, structured reminders, audited edits.
begin;
create extension if not exists pgtap;
select plan(19);

insert into auth.users(id,email,email_confirmed_at) values
 ('23300000-0000-0000-0000-0000000000a3','sa@p233.test',now()),
 ('23300000-0000-0000-0000-00000000000f','free@p233.test',now()),
 ('23300000-0000-0000-0000-00000000000a','vendor@p233.test',null),
 ('23300000-0000-0000-0000-000000000005','susp@p233.test',now());
insert into public.profiles(id,display_name) values('23300000-0000-0000-0000-0000000000a3','P233 Admin'),('23300000-0000-0000-0000-00000000000f','P233 Freelancer'),
 ('23300000-0000-0000-0000-00000000000a','P233 Vendor'),('23300000-0000-0000-0000-000000000005','P233 Suspended') on conflict(id) do update set display_name=excluded.display_name;
update public.profiles set status='suspended' where id='23300000-0000-0000-0000-000000000005';
insert into public.user_role_assignments(user_id,role_id,organization_id,status) values
 ('23300000-0000-0000-0000-0000000000a3','super_admin',null,'active'),('23300000-0000-0000-0000-00000000000f','freelancer_contributor',null,'active'),
 ('23300000-0000-0000-0000-000000000005','freelancer_annotator',null,'active');
insert into auth.mfa_factors(id,user_id,factor_type,status,created_at,updated_at) values(gen_random_uuid(),'23300000-0000-0000-0000-0000000000a3','totp','verified',now(),now());
insert into public.organizations(id,kind,legal_name,country_code,registration_identifier,business_email,industry,contact_person,authorized_representative,
  business_purpose,terms_accepted_at,terms_version,verification_status,catalog_publishing_enabled,created_by) values
 ('23300000-0000-0000-0000-0000000000b1','vendor','P233 Vendor Org','ID','P233-A','org@p233.test','data','A','A','c',now(),'v1','submitted',false,'23300000-0000-0000-0000-00000000000a');
insert into public.organization_members(organization_id,user_id,role_id,status,created_by) values
 ('23300000-0000-0000-0000-0000000000b1','23300000-0000-0000-0000-00000000000a','vendor_owner','active','23300000-0000-0000-0000-00000000000a');

create temp table r(k text primary key, v jsonb); grant all on r to egvox_api;
create function pg_temp.as_user(u text, aal text default 'aal2') returns void language sql as $$
 select set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','aal',aal,
   'amr',jsonb_build_array(jsonb_build_object('method',case when aal='aal2' then 'totp' else 'password' end,'timestamp',extract(epoch from now())::bigint::text)))::text,true) $$;
create function pg_temp.try(q text) returns jsonb language plpgsql as $$
declare v jsonb; begin execute q into v; return coalesce(v,'"ok"'::jsonb); exception when others then return to_jsonb(sqlstate); end $$;
grant execute on function pg_temp.try(text) to egvox_api;

select ok(not has_function_privilege('authenticated','public.admin_user_directory(text,text,text,text,integer,integer)','EXECUTE')
  and not has_function_privilege('authenticated','public.admin_send_reminder(uuid,text,uuid)','EXECUTE'),'clients cannot call the directory or reminder functions');
select ok(not has_table_privilege('authenticated','public.admin_reminders','SELECT'),'clients cannot read reminder records');

select pg_temp.as_user('23300000-0000-0000-0000-00000000000a'); set local role egvox_api;
insert into r select 'vendor_dir',pg_temp.try($$select public.admin_user_directory()$$);
reset role;
select pg_temp.as_user('23300000-0000-0000-0000-0000000000a3','aal1'); set local role egvox_api;
insert into r select 'sa_aal1',pg_temp.try($$select public.admin_user_directory()$$);
reset role;
select is((select v#>>'{}' from r where k='vendor_dir'),'42501','a non-admin cannot read the user directory');
select is((select v#>>'{}' from r where k='sa_aal1'),'42501','the user directory requires a recent MFA session');

select pg_temp.as_user('23300000-0000-0000-0000-0000000000a3'); set local role egvox_api;
insert into r select 'dir',public.admin_user_directory('p233.test',null,null,null,100,0);
insert into r select 'missing_listing',public.admin_user_directory('p233.test',null,'create_service_listing',null,100,0);
insert into r select 'vendors',public.admin_user_directory('p233.test','vendor',null,null,100,0);
insert into r select 'unconfirmed',public.admin_user_directory('p233.test',null,'confirm_email',null,100,0);
insert into r select 'remind',public.admin_send_reminder('23300000-0000-0000-0000-00000000000f','create_service_listing',null);
insert into r select 'remind_again',pg_temp.try($$select public.admin_send_reminder('23300000-0000-0000-0000-00000000000f','create_service_listing',null)$$);
insert into r select 'remind_suspended',pg_temp.try($$select public.admin_send_reminder('23300000-0000-0000-0000-000000000005','complete_onboarding',null)$$);
insert into r select 'remind_wrong_org',pg_temp.try($$select public.admin_send_reminder('23300000-0000-0000-0000-00000000000f','complete_organization_verification','23300000-0000-0000-0000-0000000000b1')$$);
select public.admin_record_reminder_email(((select v from r where k='remind')->>'reminder_id')::uuid,'failed','provider_not_configured');
insert into r select 'edit_email',pg_temp.try($$select public.admin_update_user_profile('23300000-0000-0000-0000-00000000000f','{"email":"x@y.z"}','Correcting the account data on request')$$);
insert into r select 'edit_ok',public.admin_update_user_profile('23300000-0000-0000-0000-00000000000f','{"display_name":"P233 Freelancer Renamed","city":"Bandung"}','Correcting the display name on request');
insert into r select 'orgs',public.admin_org_directory('p233',null,null,100,0);
insert into r select 'org_detail',public.admin_org_detail('23300000-0000-0000-0000-0000000000b1');
insert into r select 'org_legal',pg_temp.try($$select public.admin_update_organization('23300000-0000-0000-0000-0000000000b1','{"legal_name":"Other"}','Updating the organization record')$$);
insert into r select 'org_ok',public.admin_update_organization('23300000-0000-0000-0000-0000000000b1','{"contact_person":"New Contact"}','Updating the contact person on request');
reset role;

select ok((select v->'items' from r where k='dir') @> '[{"email":"free@p233.test"}]','the directory lists email addresses for Super Admin');
select ok((select (x->'missing') ?& array['complete_freelancer_profile','create_service_listing','complete_onboarding'] from r, jsonb_array_elements(v->'items') x
   where k='dir' and x->>'email'='free@p233.test'),'a freelancer without profile or listing shows the profile and catalog gaps');
select ok((select v->'items' from r where k='missing_listing') @> '[{"email":"free@p233.test"}]'
   and not ((select v->'items' from r where k='missing_listing') @> '[{"email":"vendor@p233.test"}]'),'the completeness filter selects users missing a catalog listing');
select ok((select (x->'missing') ?& array['complete_organization_verification','create_project_listing'] from r, jsonb_array_elements(v->'items') x
   where k='vendors' and x->>'email'='vendor@p233.test'),'a vendor owner shows organization verification and project gaps');
select ok((select v->'items' from r where k='unconfirmed') @> '[{"email":"vendor@p233.test","email_confirmed":false}]','unconfirmed email addresses can be filtered');
select is((select title from public.notifications where recipient_user_id='23300000-0000-0000-0000-00000000000f' and event_type='admin.reminder.create_service_listing'),
  'Buat listing katalog rekrutmen Anda','a reminder creates a templated system notification in the user''s preferred language');
select is((select v#>>'{}' from r where k='remind_again'),'23514','the same reminder cannot be repeated within 24 hours');
select is((select v#>>'{}' from r where k='remind_suspended'),'23514','suspended accounts do not receive reminders');
select is((select v#>>'{}' from r where k='remind_wrong_org'),'23514','organization reminders go only to active members of that organization');
select is((select email_status||':'||email_error_code from public.admin_reminders where id=((select v from r where k='remind')->>'reminder_id')::uuid),
  'failed:provider_not_configured','email delivery outcome is recorded honestly');
select is((select v#>>'{}' from r where k='edit_email'),'22023','email and other identity fields cannot be edited from the directory');
select is((select display_name||'|'||city from public.profiles where id='23300000-0000-0000-0000-00000000000f'),'P233 Freelancer Renamed|Bandung','profile edits are applied');
select ok(exists(select 1 from public.audit_events where action='identity.profile_edited_by_admin' and target_id='23300000-0000-0000-0000-00000000000f'
   and metadata->'changed' @> '["display_name","city"]'),'profile edits are audited with the changed fields');
select ok((select v->'members' from r where k='org_detail') @> '[{"email":"vendor@p233.test","role_id":"vendor_owner"}]'
   and (select v->>'total' from r where k='orgs')::int>=1,'organization directory and detail show members with email');
select is((select v#>>'{}' from r where k='org_legal'),'22023','organization legal identity stays under KYB and cannot be edited here');

select * from finish();
rollback;
