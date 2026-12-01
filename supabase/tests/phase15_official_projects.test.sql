-- Phase 15 Official Projects & workforce: RLS and privileges, generation only from a dual-signed contract with frozen
-- scope and budget, project manager authority, cost plan within budget, activation prerequisites, eligibility and
-- conflict checks for restricted allocations, immutable allocation terms, milestone gate control (enterprise acceptance is
-- Phase 16). Synthetic fixtures inside this transaction only.
begin;
create extension if not exists pgtap;
select plan(18);

select ok((select count(*)=5 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relrowsecurity
  and c.relname in ('official_projects','official_project_work_packages','official_project_milestones','workforce_allocations','official_project_events')),
  'All Phase 15 tables have RLS enabled');
select ok(not has_table_privilege('authenticated','public.official_projects','SELECT') and not has_table_privilege('anon','public.workforce_allocations','SELECT'),
  'Browser roles have no access to Official Project tables');
select ok(not has_function_privilege('authenticated','public.official_project_visible(uuid)','EXECUTE')
  and not has_function_privilege('anon','public.official_eligible_freelancers(uuid)','EXECUTE')
  and not has_function_privilege('authenticated','public.official_capacity_summary(uuid)','EXECUTE')
  and has_function_privilege('egvox_api','public.official_eligible_freelancers(uuid)','EXECUTE'),'Official Project helpers are server-only');
select ok(not has_table_privilege('egvox_api','public.official_project_events','UPDATE') and not has_table_privilege('egvox_api','public.official_projects','DELETE'),
  'The API role cannot rewrite events or delete projects');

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

select throws_ok($$insert into public.official_projects(code,contract_id,request_id,organization_id,requirement_version_id,specification,specification_sha256,title,currency,
  budget_minor,project_manager_user_id,created_by) values('OP-20261204-00000001','15000000-0000-0000-0000-0000000000d1','15000000-0000-0000-0000-0000000000a1',
  '15000000-0000-0000-0000-0000000000e1','15000000-0000-0000-0000-0000000000b1','{"video_hours":100}',repeat('a',64),'Kitchen dataset','USD',2000000,
  '15000000-0000-0000-0000-00000000000b','15000000-0000-0000-0000-00000000000b')$$,'23514',null,'Official Projects need a contract signed by both parties');
update public.enterprise_contracts set enterprise_signed_by='15000000-0000-0000-0000-00000000000e',enterprise_signer_name='Owner',enterprise_signer_title='CEO',enterprise_signed_at=now(),
 platform_signed_by='15000000-0000-0000-0000-00000000000a',platform_signer_name='Sales Lead',platform_signer_title='Head of Partnerships',platform_signed_at=now(),status='signed'
 where id='15000000-0000-0000-0000-0000000000d1';
select throws_ok($$insert into public.official_projects(code,contract_id,request_id,organization_id,requirement_version_id,specification,specification_sha256,title,currency,
  budget_minor,project_manager_user_id,created_by) values('OP-20261204-00000001','15000000-0000-0000-0000-0000000000d1','15000000-0000-0000-0000-0000000000a1',
  '15000000-0000-0000-0000-0000000000e1','15000000-0000-0000-0000-0000000000b1','{"video_hours":100}',repeat('a',64),'Kitchen dataset','USD',1999999,
  '15000000-0000-0000-0000-00000000000b','15000000-0000-0000-0000-00000000000b')$$,'23514',null,'The budget must equal the signed contract total');
select throws_ok($$insert into public.official_projects(code,contract_id,request_id,organization_id,requirement_version_id,specification,specification_sha256,title,currency,
  budget_minor,project_manager_user_id,created_by) values('OP-20261204-00000001','15000000-0000-0000-0000-0000000000d1','15000000-0000-0000-0000-0000000000a1',
  '15000000-0000-0000-0000-0000000000e1','15000000-0000-0000-0000-0000000000b1','{"video_hours":100}',repeat('a',64),'Kitchen dataset','USD',2000000,
  '15000000-0000-0000-0000-00000000000a','15000000-0000-0000-0000-00000000000b')$$,'42501',null,'The project manager needs management authority');
select lives_ok($$insert into public.official_projects(id,code,contract_id,request_id,organization_id,requirement_version_id,specification,specification_sha256,title,currency,
  budget_minor,project_manager_user_id,created_by) values('15000000-0000-0000-0000-0000000000f1','OP-20261204-00000001','15000000-0000-0000-0000-0000000000d1',
  '15000000-0000-0000-0000-0000000000a1','15000000-0000-0000-0000-0000000000e1','15000000-0000-0000-0000-0000000000b1','{"video_hours":100}',repeat('a',64),
  'Kitchen dataset','USD',2000000,'15000000-0000-0000-0000-00000000000b','15000000-0000-0000-0000-00000000000b')$$,'A signed contract generates the Official Project');
select throws_ok($$update public.official_projects set specification='{"video_hours":1}' where id='15000000-0000-0000-0000-0000000000f1'$$,'55000',null,
  'The frozen specification cannot change');
select throws_ok($$update public.official_projects set cost_plan='[{"label":"Contributors","amount_minor":2500000}]',planned_cost_minor=2500000
  where id='15000000-0000-0000-0000-0000000000f1'$$,'23514',null,'The cost plan cannot exceed the contract budget');
select throws_ok($$update public.official_projects set status='active' where id='15000000-0000-0000-0000-0000000000f1'$$,'23514',null,
  'Activation needs work packages and milestone gates');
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
select throws_ok($$insert into public.workforce_allocations(project_id,work_package_id,freelancer_user_id,listing_id,role_id,capacity_units,capacity_period,invited_by,expires_at)
  values('15000000-0000-0000-0000-0000000000f1','15000000-0000-0000-0000-000000000011','15000000-0000-0000-0000-00000000000d','15000000-0000-0000-0000-000000000022',
  'freelancer_contributor',10,'week','15000000-0000-0000-0000-00000000000b',now()+interval '7 days')$$,'23514',null,'Allocations need a published listing');
select throws_ok($$insert into public.workforce_allocations(project_id,work_package_id,freelancer_user_id,listing_id,role_id,capacity_units,capacity_period,invited_by,expires_at)
  values('15000000-0000-0000-0000-0000000000f1','15000000-0000-0000-0000-000000000011','15000000-0000-0000-0000-00000000000e','15000000-0000-0000-0000-000000000023',
  'freelancer_contributor',10,'week','15000000-0000-0000-0000-00000000000b',now()+interval '7 days')$$,'42501',null,'Enterprise members cannot be allocated to its project');
select lives_ok($$insert into public.workforce_allocations(id,project_id,work_package_id,freelancer_user_id,listing_id,role_id,capacity_units,capacity_period,invited_by,expires_at)
  values('15000000-0000-0000-0000-000000000031','15000000-0000-0000-0000-0000000000f1','15000000-0000-0000-0000-000000000011','15000000-0000-0000-0000-00000000000c',
  '15000000-0000-0000-0000-000000000021','freelancer_contributor',10,'week','15000000-0000-0000-0000-00000000000b',now()+interval '7 days')$$,
  'Eligible freelancers receive restricted capacity invitations');
select throws_ok($$update public.workforce_allocations set capacity_units=99 where id='15000000-0000-0000-0000-000000000031'$$,'55000',null,'Allocation terms are immutable');
select throws_ok($$update public.workforce_allocations set status='active' where id='15000000-0000-0000-0000-000000000031'$$,'23514',null,
  'Invitations are accepted before activation');
update public.official_projects set status='active' where id='15000000-0000-0000-0000-0000000000f1';
update public.official_project_milestones set status='in_progress' where project_id='15000000-0000-0000-0000-0000000000f1' and sequence=2;
select throws_ok($$update public.official_project_milestones set status='ready_for_review' where project_id='15000000-0000-0000-0000-0000000000f1' and sequence=2$$,'23514',null,
  'Gates are ready only when linked work packages are completed');
select throws_ok($$update public.official_project_milestones set status='accepted' where project_id='15000000-0000-0000-0000-0000000000f1' and sequence=2$$,'23514',null,
  'Enterprise acceptance of gates is not available before Phase 16');

select * from finish();
rollback;
