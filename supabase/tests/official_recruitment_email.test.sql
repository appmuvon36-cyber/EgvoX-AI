-- Official EgvoX recruitment email tracking: privileges, recipient context access (manager or the allocation's own
-- freelancer), who may record which email event, and RLS on the delivery log. Reuses the Phase 15 synthetic fixture
-- chain inside this transaction only.
begin;
create extension if not exists pgtap;
select plan(11);

create function pg_temp.as_user(u text, aal text default 'aal2') returns void language sql as $$
 select set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','aal',aal,
   'amr',jsonb_build_array(jsonb_build_object('method',case when aal='aal2' then 'totp' else 'password' end,'timestamp',extract(epoch from now())::bigint::text)))::text,true) $$;
create function pg_temp.try(q text) returns jsonb language plpgsql as $$
declare v jsonb; begin execute q into v; return coalesce(v,'"ok"'::jsonb); exception when others then return to_jsonb(sqlstate); end $$;
grant execute on function pg_temp.try(text) to egvox_api;

select ok((select relrowsecurity from pg_class where oid='public.official_recruitment_emails'::regclass)
  and not has_table_privilege('authenticated','public.official_recruitment_emails','SELECT')
  and not has_table_privilege('egvox_api','public.official_recruitment_emails','INSERT'),'Email log has RLS, no browser access and no direct API writes');
select ok(not has_function_privilege('authenticated','public.official_recruitment_email_context(uuid)','EXECUTE')
  and not has_function_privilege('anon','public.official_record_recruitment_email(uuid,uuid,text,text,text,text)','EXECUTE')
  and has_function_privilege('egvox_api','public.official_recruitment_email_context(uuid)','EXECUTE'),'Email helpers are server-only');

-- Signed contract chain (Phase 14 guards apply).
insert into auth.users(id,email) values('15000000-0000-0000-0000-00000000000a','sales@p15.test'),('15000000-0000-0000-0000-00000000000e','owner@p15.test'),
 ('15000000-0000-0000-0000-00000000000b','pm@p15.test'),('15000000-0000-0000-0000-00000000000c','free@p15.test'),('15000000-0000-0000-0000-00000000000d','nolisting@p15.test');
insert into public.user_role_assignments(user_id,role_id,organization_id,status) values('15000000-0000-0000-0000-00000000000a','platform_sales_partnership',null,'active'),
 ('15000000-0000-0000-0000-00000000000b','platform_project_manager',null,'active'),('15000000-0000-0000-0000-00000000000c','freelancer_contributor',null,'active'),
 ('15000000-0000-0000-0000-00000000000d','freelancer_contributor',null,'active');
insert into public.organizations(id,kind,legal_name,country_code,registration_identifier,business_email,industry,contact_person,authorized_representative,business_purpose,
  terms_accepted_at,terms_version,verification_status,created_by) values('15000000-0000-0000-0000-0000000000e1','enterprise','P15 Robotics','SG','R15-1','o@p15.test',
  'robotics','c','r','p',now(),'v1','approved','15000000-0000-0000-0000-00000000000e');
insert into public.organization_members(organization_id,user_id,role_id,status,created_by) values
 ('15000000-0000-0000-0000-0000000000e1','15000000-0000-0000-0000-00000000000e','enterprise_owner','active','15000000-0000-0000-0000-00000000000e');
insert into public.enterprise_requests(id,code,organization_id,source,company_legal_name,country_code,business_email,contact_person,use_case,created_by)
 values('15000000-0000-0000-0000-0000000000a1','ER-20261204-00000001','15000000-0000-0000-0000-0000000000e1','enterprise_workspace','P15 Robotics','SG','o@p15.test',
 'Owner','Egocentric kitchen footage for manipulation research.','15000000-0000-0000-0000-00000000000e');
update public.enterprise_requests set status='qualification' where id='15000000-0000-0000-0000-0000000000a1';
update public.enterprise_requests set status='discovery' where id='15000000-0000-0000-0000-0000000000a1';
insert into public.enterprise_requirement_versions(id,request_id,version,specification,specification_sha256,created_by,confirmed_by,confirmed_at) values
 ('15000000-0000-0000-0000-0000000000b1','15000000-0000-0000-0000-0000000000a1',1,'{"video_hours":100}',repeat('a',64),'15000000-0000-0000-0000-00000000000a',
  '15000000-0000-0000-0000-00000000000e',now());
update public.enterprise_requests set status='requirements_defined' where id='15000000-0000-0000-0000-0000000000a1';
insert into public.enterprise_proposals(id,request_id,version,requirement_version_id,title,scope,deliverables,currency,line_items,subtotal_minor,total_minor,
  payment_schedule,sla_terms,commercial_terms,valid_until,created_by) values('15000000-0000-0000-0000-0000000000c1','15000000-0000-0000-0000-0000000000a1',1,
  '15000000-0000-0000-0000-0000000000b1','Proposal','Collection of 100 hours of kitchen footage with QA.','["100h"]','USD',
  '[{"description":"Collection","quantity_milli":100000,"unit_price_minor":20000,"amount_minor":2000000}]',2000000,2000000,
  '[{"title":"Kick-off","amount_minor":1000000},{"title":"Delivery","amount_minor":1000000}]','{}','{}',current_date+30,'15000000-0000-0000-0000-00000000000a');
update public.enterprise_requests set status='proposal_draft' where id='15000000-0000-0000-0000-0000000000a1';
update public.enterprise_proposals set status='sent',sent_by='15000000-0000-0000-0000-00000000000a',sent_at=now() where id='15000000-0000-0000-0000-0000000000c1';
update public.enterprise_requests set status='proposal_sent' where id='15000000-0000-0000-0000-0000000000a1';
update public.enterprise_proposals set status='accepted',decided_by='15000000-0000-0000-0000-00000000000e',decided_at=now() where id='15000000-0000-0000-0000-0000000000c1';
update public.enterprise_requests set status='contract_pending' where id='15000000-0000-0000-0000-0000000000a1';
insert into public.enterprise_contracts(id,contract_number,request_id,organization_id,proposal_id,requirement_version_id,currency,total_minor,terms,sla_terms,commercial_terms,created_by)
 values('15000000-0000-0000-0000-0000000000d1','EC-20261204-00000001','15000000-0000-0000-0000-0000000000a1','15000000-0000-0000-0000-0000000000e1',
 '15000000-0000-0000-0000-0000000000c1','15000000-0000-0000-0000-0000000000b1','USD',2000000,'{"scope":"x"}','{}','{}','15000000-0000-0000-0000-00000000000a');
update public.enterprise_contracts set status='pending_signature',terms_sha256=repeat('f',64) where id='15000000-0000-0000-0000-0000000000d1';
update public.enterprise_contracts set enterprise_signed_by='15000000-0000-0000-0000-00000000000e',enterprise_signer_name='Owner',enterprise_signer_title='CEO',enterprise_signed_at=now(),
 platform_signed_by='15000000-0000-0000-0000-00000000000a',platform_signer_name='Sales Lead',platform_signer_title='Head of Partnerships',platform_signed_at=now(),status='signed'
 where id='15000000-0000-0000-0000-0000000000d1';
insert into public.official_projects(id,code,contract_id,request_id,organization_id,requirement_version_id,specification,specification_sha256,title,currency,
  budget_minor,project_manager_user_id,created_by) values('15000000-0000-0000-0000-0000000000f1','OP-20261204-00000001','15000000-0000-0000-0000-0000000000d1',
  '15000000-0000-0000-0000-0000000000a1','15000000-0000-0000-0000-0000000000e1','15000000-0000-0000-0000-0000000000b1','{"video_hours":100}',repeat('a',64),
  'Kitchen dataset','USD',2000000,'15000000-0000-0000-0000-00000000000b','15000000-0000-0000-0000-00000000000b');
insert into public.official_project_milestones(project_id,sequence,title,amount_minor) values('15000000-0000-0000-0000-0000000000f1',1,'Kick-off',1000000),
 ('15000000-0000-0000-0000-0000000000f1',2,'Delivery',1000000);
insert into public.official_project_work_packages(id,project_id,code,title,scope,role_id,target_quantity,quantity_unit,required_capacity,milestone_sequence,created_by)
 values('15000000-0000-0000-0000-000000000011','15000000-0000-0000-0000-0000000000f1','WP-01','Kitchen capture','Capture 100 hours of kitchen footage.',
 'freelancer_contributor',100,'video_hours',40,2,'15000000-0000-0000-0000-00000000000b');
insert into public.freelancer_profiles(user_id,public_handle,headline,biography,country_code,city,service_scope,profile_status)
 select u,h,'Phase 15 synthetic freelancer','Synthetic biography for isolated tests only.','ID','Jakarta','Synthetic scope','approved'
 from (values ('15000000-0000-0000-0000-00000000000c'::uuid,'p15-free'),('15000000-0000-0000-0000-00000000000d'::uuid,'p15-nolisting'),('15000000-0000-0000-0000-00000000000e'::uuid,'p15-owner')) v(u,h);
insert into public.freelancer_profile_roles(user_id,role_id,qualification_status) values('15000000-0000-0000-0000-00000000000c','freelancer_contributor','verified'),
 ('15000000-0000-0000-0000-00000000000d','freelancer_contributor','verified'),('15000000-0000-0000-0000-00000000000e','freelancer_contributor','verified');
insert into public.service_listings(id,freelancer_user_id,slug,role_id,title,summary,description,capacity_units,capacity_period,availability_status,sla_response_hours,service_scope,status,published_at)
 values('15000000-0000-0000-0000-000000000021','15000000-0000-0000-0000-00000000000c','p15-capture','freelancer_contributor','Synthetic capture listing',
 'Synthetic summary for tests only.','Synthetic description for isolated tests only.',20,'week','available',24,'Synthetic scope','published',now()),
 ('15000000-0000-0000-0000-000000000022','15000000-0000-0000-0000-00000000000d','p15-draft','freelancer_contributor','Synthetic draft listing',
 'Synthetic summary for tests only.','Synthetic description for isolated tests only.',20,'week','available',24,'Synthetic scope','draft',null),
 ('15000000-0000-0000-0000-000000000023','15000000-0000-0000-0000-00000000000e','p15-owner','freelancer_contributor','Synthetic owner listing',
 'Synthetic summary for tests only.','Synthetic description for isolated tests only.',20,'week','available',24,'Synthetic scope','published',now());
insert into public.workforce_allocations(id,project_id,work_package_id,freelancer_user_id,listing_id,role_id,capacity_units,capacity_period,invited_by,expires_at)
  values('15000000-0000-0000-0000-000000000031','15000000-0000-0000-0000-0000000000f1','15000000-0000-0000-0000-000000000011','15000000-0000-0000-0000-00000000000c',
  '15000000-0000-0000-0000-000000000021','freelancer_contributor',10,'week','15000000-0000-0000-0000-00000000000b',now()+interval '7 days');
update public.user_preferences set locale='id' where user_id='15000000-0000-0000-0000-00000000000c';
insert into public.user_preferences(user_id,locale) select '15000000-0000-0000-0000-00000000000c','id'
 where not exists(select 1 from public.user_preferences where user_id='15000000-0000-0000-0000-00000000000c');

create temp table r(k text primary key, v jsonb);
grant all on r to egvox_api;
select pg_temp.as_user('15000000-0000-0000-0000-00000000000b'); set local role egvox_api;
insert into r values('pm_ctx',pg_temp.try($$select public.official_recruitment_email_context('15000000-0000-0000-0000-000000000031')$$)),
 ('pm_rec',pg_temp.try($$select to_jsonb(public.official_record_recruitment_email('15000000-0000-0000-0000-000000000031','15000000-0000-0000-0000-00000000000c','invited','id','sent'))$$)),
 ('pm_bad',pg_temp.try($$select to_jsonb(public.official_record_recruitment_email('15000000-0000-0000-0000-000000000031','15000000-0000-0000-0000-00000000000b','invited','en','sent'))$$));
insert into r values('pm_log',pg_temp.try($$select to_jsonb(count(*)::int) from public.official_recruitment_emails$$));
reset role;
select pg_temp.as_user('15000000-0000-0000-0000-00000000000c'); set local role egvox_api;
insert into r values('fl_ctx',pg_temp.try($$select public.official_recruitment_email_context('15000000-0000-0000-0000-000000000031')$$)),
 ('fl_rec',pg_temp.try($$select to_jsonb(public.official_record_recruitment_email('15000000-0000-0000-0000-000000000031','15000000-0000-0000-0000-00000000000b','accepted','en','failed','provider_unreachable'))$$)),
 ('fl_bad',pg_temp.try($$select to_jsonb(public.official_record_recruitment_email('15000000-0000-0000-0000-000000000031','15000000-0000-0000-0000-00000000000c','invited','id','sent'))$$)),
 ('fl_log',pg_temp.try($$select to_jsonb(count(*)::int) from public.official_recruitment_emails$$));
reset role;
select pg_temp.as_user('15000000-0000-0000-0000-00000000000d'); set local role egvox_api;
insert into r values('other_ctx',pg_temp.try($$select public.official_recruitment_email_context('15000000-0000-0000-0000-000000000031')$$));
reset role;

select is((select v->'freelancer'->>'email' from r where k='pm_ctx'),'free@p15.test','The project manager gets the invited freelancer''s address');
select is((select v->'freelancer'->>'locale' from r where k='pm_ctx'),'id','The freelancer''s preferred language is resolved');
select ok((select jsonb_typeof(v)='string' and length(v#>>'{}')=36 from r where k='pm_rec'),'Managers record the invitation email outcome');
select is((select v from r where k='pm_bad'),'"42501"'::jsonb,'Invitation emails are recorded only for the allocation''s freelancer');
select is((select v from r where k='pm_log'),'1'::jsonb,'Managers read the email log');
select is((select v->'staff'->0->>'user_id' from r where k='fl_ctx'),'15000000-0000-0000-0000-00000000000b','The freelancer gets the project staff contact for its response notice');
select ok((select jsonb_typeof(v)='string' and length(v#>>'{}')=36 from r where k='fl_rec'),'The freelancer records its response email to the project manager');
select ok((select v from r where k='fl_bad')='"42501"'::jsonb and (select v from r where k='fl_log')='0'::jsonb,
  'Freelancers cannot record invitation emails or read the log');
select is((select v from r where k='other_ctx'),'"42501"'::jsonb,'Other users cannot read the recipient context');

select * from finish();
rollback;
