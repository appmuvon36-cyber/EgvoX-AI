-- Phase 16 Enterprise Dataset Production: RLS and privileges, operating organization designation, restricted production
-- listings, milestone invoices bound to the payment schedule, provider-settled invoice payments, atomic production funding
-- within settled amounts and the cost plan, enterprise-only package acceptance, milestone acceptance through deliveries,
-- revenue recognition and reconciliation. Synthetic fixtures inside this transaction only.
begin;
create extension if not exists pgtap;
select plan(34);

select ok((select count(*)=7 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relrowsecurity
  and c.relname in ('official_operating_organizations','enterprise_invoices','enterprise_invoice_sequences','official_production_fundings','official_engagements',
  'enterprise_deliveries','official_revenue_recognitions')),'All Phase 16 tables have RLS enabled');
select ok(not has_table_privilege('authenticated','public.enterprise_invoices','SELECT') and not has_table_privilege('anon','public.enterprise_deliveries','SELECT')
  and not has_table_privilege('authenticated','public.official_production_fundings','INSERT'),'Browser roles have no access to production tables');
select ok(not has_table_privilege('egvox_api','public.official_production_fundings','UPDATE') and not has_table_privilege('egvox_api','public.official_revenue_recognitions','INSERT')
  and not has_table_privilege('egvox_api','public.enterprise_invoices','DELETE'),'The API role cannot rewrite funding, revenue or delete invoices');
select ok(has_function_privilege('egvox_payments','public.settle_enterprise_invoice(uuid)','EXECUTE')
  and not has_function_privilege('egvox_api','public.settle_enterprise_invoice(uuid)','EXECUTE')
  and not has_function_privilege('authenticated','public.official_decide_delivery(uuid,text,jsonb,text)','EXECUTE')
  and not has_function_privilege('anon','public.official_production_reconciliation(uuid)','EXECUTE'),'Settlement is webhook-only and helpers are server-only');

-- Signed contract chain (Phase 14 guards apply).
insert into auth.users(id,email) values('16000000-0000-0000-0000-00000000000a','sales@p16.test'),('16000000-0000-0000-0000-00000000000e','owner@p16.test'),
 ('16000000-0000-0000-0000-00000000000b','pm@p16.test'),('16000000-0000-0000-0000-00000000000c','free@p16.test'),('16000000-0000-0000-0000-00000000000d','nolisting@p16.test');
insert into public.user_role_assignments(user_id,role_id,organization_id,status) values('16000000-0000-0000-0000-00000000000a','platform_sales_partnership',null,'active'),
 ('16000000-0000-0000-0000-00000000000b','platform_project_manager',null,'active'),('16000000-0000-0000-0000-00000000000c','freelancer_contributor',null,'active'),
 ('16000000-0000-0000-0000-00000000000d','freelancer_contributor',null,'active');
insert into public.organizations(id,kind,legal_name,country_code,registration_identifier,business_email,industry,contact_person,authorized_representative,business_purpose,
  terms_accepted_at,terms_version,verification_status,created_by) values('16000000-0000-0000-0000-0000000000e1','enterprise','P15 Robotics','SG','R16-1','o@p16.test',
  'robotics','c','r','p',now(),'v1','approved','16000000-0000-0000-0000-00000000000e');
insert into public.organization_members(organization_id,user_id,role_id,status,created_by) values
 ('16000000-0000-0000-0000-0000000000e1','16000000-0000-0000-0000-00000000000e','enterprise_owner','active','16000000-0000-0000-0000-00000000000e');
insert into public.enterprise_requests(id,code,organization_id,source,company_legal_name,country_code,business_email,contact_person,use_case,created_by)
 values('16000000-0000-0000-0000-0000000000a1','ER-20261205-00000001','16000000-0000-0000-0000-0000000000e1','enterprise_workspace','P15 Robotics','SG','o@p16.test',
 'Owner','Egocentric kitchen footage for manipulation research.','16000000-0000-0000-0000-00000000000e');
update public.enterprise_requests set status='qualification' where id='16000000-0000-0000-0000-0000000000a1';
update public.enterprise_requests set status='discovery' where id='16000000-0000-0000-0000-0000000000a1';
insert into public.enterprise_requirement_versions(id,request_id,version,specification,specification_sha256,created_by,confirmed_by,confirmed_at) values
 ('16000000-0000-0000-0000-0000000000b1','16000000-0000-0000-0000-0000000000a1',1,'{"video_hours":100}',repeat('a',64),'16000000-0000-0000-0000-00000000000a',
  '16000000-0000-0000-0000-00000000000e',now());
update public.enterprise_requests set status='requirements_defined' where id='16000000-0000-0000-0000-0000000000a1';
insert into public.enterprise_proposals(id,request_id,version,requirement_version_id,title,scope,deliverables,currency,line_items,subtotal_minor,total_minor,
  payment_schedule,sla_terms,commercial_terms,valid_until,created_by) values('16000000-0000-0000-0000-0000000000c1','16000000-0000-0000-0000-0000000000a1',1,
  '16000000-0000-0000-0000-0000000000b1','Proposal','Collection of 100 hours of kitchen footage with QA.','["100h"]','USD',
  '[{"description":"Collection","quantity_milli":100000,"unit_price_minor":20000,"amount_minor":2000000}]',2000000,2000000,
  '[{"title":"Kick-off","amount_minor":1000000},{"title":"Delivery","amount_minor":1000000}]','{}','{}',current_date+30,'16000000-0000-0000-0000-00000000000a');
update public.enterprise_requests set status='proposal_draft' where id='16000000-0000-0000-0000-0000000000a1';
update public.enterprise_proposals set status='sent',sent_by='16000000-0000-0000-0000-00000000000a',sent_at=now() where id='16000000-0000-0000-0000-0000000000c1';
update public.enterprise_requests set status='proposal_sent' where id='16000000-0000-0000-0000-0000000000a1';
update public.enterprise_proposals set status='accepted',decided_by='16000000-0000-0000-0000-00000000000e',decided_at=now() where id='16000000-0000-0000-0000-0000000000c1';
update public.enterprise_requests set status='contract_pending' where id='16000000-0000-0000-0000-0000000000a1';
insert into public.enterprise_contracts(id,contract_number,request_id,organization_id,proposal_id,requirement_version_id,currency,total_minor,terms,sla_terms,commercial_terms,created_by)
 values('16000000-0000-0000-0000-0000000000d1','EC-20261205-00000001','16000000-0000-0000-0000-0000000000a1','16000000-0000-0000-0000-0000000000e1',
 '16000000-0000-0000-0000-0000000000c1','16000000-0000-0000-0000-0000000000b1','USD',2000000,'{"scope":"x"}','{}','{}','16000000-0000-0000-0000-00000000000a');
update public.enterprise_contracts set status='pending_signature',terms_sha256=repeat('f',64) where id='16000000-0000-0000-0000-0000000000d1';
update public.enterprise_contracts set enterprise_signed_by='16000000-0000-0000-0000-00000000000e',enterprise_signer_name='Owner',enterprise_signer_title='CEO',enterprise_signed_at=now(),
 platform_signed_by='16000000-0000-0000-0000-00000000000a',platform_signer_name='Sales Lead',platform_signer_title='Head of Partnerships',platform_signed_at=now(),status='signed'
 where id='16000000-0000-0000-0000-0000000000d1';
insert into public.official_projects(id,code,contract_id,request_id,organization_id,requirement_version_id,specification,specification_sha256,title,currency,
  budget_minor,project_manager_user_id,created_by) values('16000000-0000-0000-0000-0000000000f1','OP-20261205-00000001','16000000-0000-0000-0000-0000000000d1',
  '16000000-0000-0000-0000-0000000000a1','16000000-0000-0000-0000-0000000000e1','16000000-0000-0000-0000-0000000000b1','{"video_hours":100}',repeat('a',64),
  'Kitchen dataset','USD',2000000,'16000000-0000-0000-0000-00000000000b','16000000-0000-0000-0000-00000000000b');

-- Milestones, work package, eligible freelancer with an accepted allocation.
insert into public.official_project_milestones(id,project_id,sequence,title,amount_minor) values('16000000-0000-0000-0000-000000000041','16000000-0000-0000-0000-0000000000f1',1,'Kick-off',1000000),('16000000-0000-0000-0000-000000000042','16000000-0000-0000-0000-0000000000f1',2,'Delivery',1000000);
insert into public.official_project_work_packages(id,project_id,code,title,scope,role_id,target_quantity,quantity_unit,required_capacity,milestone_sequence,created_by)
 values('16000000-0000-0000-0000-000000000011','16000000-0000-0000-0000-0000000000f1','WP-01','Kitchen capture','Capture 100 hours of kitchen footage.','freelancer_contributor',100,'video_hours',40,1,'16000000-0000-0000-0000-00000000000b');
insert into public.freelancer_profiles(user_id,public_handle,headline,biography,country_code,city,service_scope,profile_status)
 values('16000000-0000-0000-0000-00000000000c','p16-free','Phase 16 synthetic freelancer','Synthetic biography for isolated tests only.','ID','Jakarta','Synthetic scope','approved');
insert into public.freelancer_profile_roles(user_id,role_id,qualification_status) values('16000000-0000-0000-0000-00000000000c','freelancer_contributor','verified');
insert into public.service_listings(id,freelancer_user_id,slug,role_id,title,summary,description,capacity_units,capacity_period,availability_status,sla_response_hours,service_scope,status,published_at)
 values('16000000-0000-0000-0000-000000000021','16000000-0000-0000-0000-00000000000c','p16-capture','freelancer_contributor','Synthetic capture listing','Synthetic summary for tests only.','Synthetic description for isolated tests only.',
 20,'week','available',24,'Synthetic scope','published',now());
insert into public.workforce_allocations(id,project_id,work_package_id,freelancer_user_id,listing_id,role_id,capacity_units,capacity_period,invited_by,expires_at)
 values('16000000-0000-0000-0000-000000000031','16000000-0000-0000-0000-0000000000f1','16000000-0000-0000-0000-000000000011','16000000-0000-0000-0000-00000000000c','16000000-0000-0000-0000-000000000021','freelancer_contributor',10,'week','16000000-0000-0000-0000-00000000000b',now()+interval '7 days');
update public.workforce_allocations set status='accepted' where id='16000000-0000-0000-0000-000000000031';

-- Operating organization (the platform's own approved vendor organization).
insert into auth.users(id,email) values('16000000-0000-0000-0000-000000000091','ops-owner@p16.test'),('16000000-0000-0000-0000-000000000092','finance@p16.test');
insert into public.user_role_assignments(user_id,role_id,organization_id,status) values('16000000-0000-0000-0000-000000000092','finance_operator',null,'active');
insert into public.organizations(id,kind,legal_name,country_code,registration_identifier,business_email,industry,contact_person,authorized_representative,business_purpose,
  terms_accepted_at,terms_version,verification_status,catalog_publishing_enabled,created_by) values
 ('16000000-0000-0000-0000-000000000081','vendor','EgvoX Operations P16','SG','R16-OPS','ops@p16.test','data','c','r','p',now(),'v1','approved',true,'16000000-0000-0000-0000-000000000091'),
 ('16000000-0000-0000-0000-000000000082','vendor','Unverified Vendor P16','SG','R16-UNV','unv@p16.test','data','c','r','p',now(),'v1','submitted',false,'16000000-0000-0000-0000-000000000091');
insert into public.organization_members(organization_id,user_id,role_id,status,created_by) values('16000000-0000-0000-0000-000000000081','16000000-0000-0000-0000-000000000091','vendor_owner','active','16000000-0000-0000-0000-000000000091');
select throws_ok($$insert into public.official_operating_organizations(organization_id,currency,reason,designated_by) values('16000000-0000-0000-0000-000000000081','USD','EgvoX operating entity','16000000-0000-0000-0000-000000000091')$$,
  '23514',null,'The operating organization needs a billing profile in the settlement region');
select throws_ok($$insert into public.official_operating_organizations(organization_id,currency,reason,designated_by) values('16000000-0000-0000-0000-000000000082','USD','Unverified entity','16000000-0000-0000-0000-000000000091')$$,
  '23514',null,'Only approved vendor organizations can operate production');
insert into public.billing_profiles(organization_id,region,country_code,created_by) values('16000000-0000-0000-0000-000000000081','international','SG','16000000-0000-0000-0000-000000000091'),('16000000-0000-0000-0000-0000000000e1','international','SG','16000000-0000-0000-0000-00000000000e');
select lives_ok($$insert into public.official_operating_organizations(organization_id,currency,reason,designated_by) values('16000000-0000-0000-0000-000000000081','USD','EgvoX operating entity','16000000-0000-0000-0000-000000000091')$$,
  'An approved vendor with a USD billing profile is designated');
select throws_ok($$update public.official_projects set operating_organization_id='16000000-0000-0000-0000-000000000082' where id='16000000-0000-0000-0000-0000000000f1'$$,'23514',null,'Only the designated operating organization runs projects');
update public.official_projects set operating_organization_id='16000000-0000-0000-0000-000000000081',cost_plan='[{"label":"Contributors","amount_minor":1500000}]',planned_cost_minor=1500000 where id='16000000-0000-0000-0000-0000000000f1';
select throws_ok($$update public.official_projects set operating_organization_id=null where id='16000000-0000-0000-0000-0000000000f1'$$,'55000',null,'The operating organization is fixed once assigned');
select throws_ok($$insert into public.payment_orders(organization_id,region,provider,currency,amount_minor,provider_order_id,idempotency_key_hash,created_by)
  values('16000000-0000-0000-0000-000000000081','international','stripe','USD',5000,'EGX-INT-P16TOPUP01',repeat('1',64),'16000000-0000-0000-0000-000000000091')$$,'42501',null,'Operating organizations cannot be topped up directly');

-- Restricted production listing.
select throws_ok($$insert into public.project_listings(organization_id,created_by,slug,title,summary,description,activity_category,official_project_id)
  values('16000000-0000-0000-0000-000000000082','16000000-0000-0000-0000-000000000091','p16-wrong-org','Kitchen production','Restricted production listing for tests.','Restricted production listing description for isolated tests.','kitchen','16000000-0000-0000-0000-0000000000f1')$$,
  '23514',null,'Production listings belong to the operating organization');
insert into public.project_listings(id,organization_id,created_by,slug,title,summary,description,activity_category,official_project_id,status,published_version,published_at)
 values('16000000-0000-0000-0000-000000000051','16000000-0000-0000-0000-000000000081','16000000-0000-0000-0000-000000000091','p16-production','Kitchen production','Restricted production listing for tests.','Restricted production listing description for isolated tests.','kitchen','16000000-0000-0000-0000-0000000000f1',
 'published',1,now());
select throws_ok($$update public.project_listings set official_project_id=null where id='16000000-0000-0000-0000-000000000051'$$,'55000',null,'The Official Project link of a listing is fixed');
select throws_ok($$insert into public.project_applications(project_id,freelancer_user_id,capability_summary) values('16000000-0000-0000-0000-000000000051','16000000-0000-0000-0000-00000000000c','Synthetic capability summary')$$,'42501',null,
  'Production listings do not accept public applications');
create temp table p16_vis(name text primary key, n bigint);
grant all on p16_vis to egvox_api;
set local role egvox_api;
select set_config('request.jwt.claims','{"sub":"16000000-0000-0000-0000-000000000099","role":"authenticated"}',true);
insert into p16_vis select 'outsider',count(*) from public.project_listings where id='16000000-0000-0000-0000-000000000051';
select set_config('request.jwt.claims','{"sub":"16000000-0000-0000-0000-00000000000c","role":"authenticated"}',true);
insert into p16_vis select 'allocated',count(*) from public.project_listings where id='16000000-0000-0000-0000-000000000051';
reset role;
select is((select n from p16_vis where name='outsider'),0::bigint,'Restricted production listings are invisible to the public catalog');
select is((select n from p16_vis where name='allocated'),1::bigint,'Allocated freelancers can read the production listing');

-- Milestone invoices.
select throws_ok($$insert into public.enterprise_invoices(number,project_id,milestone_id,organization_id,region,currency,subtotal_minor,total_minor,lines,due_date,issued_by)
  values('EI-INT-2026-900001','16000000-0000-0000-0000-0000000000f1','16000000-0000-0000-0000-000000000041','16000000-0000-0000-0000-0000000000e1','international','USD',900000,900000,'[{"description":"Kick-off","amount_minor":900000}]',current_date+14,'16000000-0000-0000-0000-00000000000b')$$,
  '23514',null,'Invoices equal the payment schedule amount of the milestone');
select lives_ok($$insert into public.enterprise_invoices(id,number,project_id,milestone_id,organization_id,region,currency,subtotal_minor,total_minor,lines,due_date,issued_by)
  values('16000000-0000-0000-0000-000000000061','EI-INT-2026-900001','16000000-0000-0000-0000-0000000000f1','16000000-0000-0000-0000-000000000041','16000000-0000-0000-0000-0000000000e1','international','USD',1000000,1000000,'[{"description":"Kick-off","amount_minor":1000000}]',current_date+14,'16000000-0000-0000-0000-00000000000b')$$,
  'A milestone invoice is issued to the contracting enterprise');
select throws_ok($$insert into public.enterprise_invoices(number,project_id,milestone_id,organization_id,region,currency,subtotal_minor,total_minor,lines,due_date,issued_by)
  values('EI-INT-2026-900002','16000000-0000-0000-0000-0000000000f1','16000000-0000-0000-0000-000000000041','16000000-0000-0000-0000-0000000000e1','international','USD',1000000,1000000,'[{"description":"Kick-off","amount_minor":1000000}]',current_date+14,'16000000-0000-0000-0000-00000000000b')$$,
  '23505',null,'One open invoice per milestone');
insert into public.enterprise_invoices(id,number,project_id,milestone_id,organization_id,region,currency,subtotal_minor,total_minor,lines,due_date,issued_by)
  values('16000000-0000-0000-0000-000000000062','EI-INT-2026-900003','16000000-0000-0000-0000-0000000000f1','16000000-0000-0000-0000-000000000042','16000000-0000-0000-0000-0000000000e1','international','USD',1000000,1000000,'[{"description":"Delivery","amount_minor":1000000}]',current_date+30,'16000000-0000-0000-0000-00000000000b');
select throws_ok($$update public.enterprise_invoices set total_minor=1 where id='16000000-0000-0000-0000-000000000061'$$,'55000',null,'Issued invoices are immutable');
select throws_ok($$update public.enterprise_invoices set status='paid',paid_at=now() where id='16000000-0000-0000-0000-000000000061'$$,'23514',null,'Invoices are paid only by a settled provider payment');
select throws_ok($$insert into public.payment_orders(organization_id,region,provider,currency,amount_minor,purpose,enterprise_invoice_id,provider_order_id,idempotency_key_hash,created_by)
  values('16000000-0000-0000-0000-0000000000e1','international','stripe','USD',999900,'enterprise_invoice','16000000-0000-0000-0000-000000000061','EGX-INT-P16INV00001',repeat('2',64),'16000000-0000-0000-0000-00000000000e')$$,'23514',null,
  'Invoice payments must match the invoice exactly');
insert into public.payment_orders(id,organization_id,region,provider,currency,amount_minor,purpose,enterprise_invoice_id,provider_order_id,idempotency_key_hash,created_by)
  values('16000000-0000-0000-0000-000000000071','16000000-0000-0000-0000-0000000000e1','international','stripe','USD',1000000,'enterprise_invoice','16000000-0000-0000-0000-000000000061','EGX-INT-P16INV00002',repeat('3',64),'16000000-0000-0000-0000-00000000000e');
select throws_ok($$select public.settle_enterprise_invoice('16000000-0000-0000-0000-000000000071')$$,'23514',null,'A pending payment is not a settled payment');
update public.payment_orders set status='settled',settled_at=now(),provider_payment_ref='pi_p16' where id='16000000-0000-0000-0000-000000000071';
select is(public.settle_enterprise_invoice('16000000-0000-0000-0000-000000000071'),'paid','A provider-settled payment pays the invoice');
select is(public.settle_enterprise_invoice('16000000-0000-0000-0000-000000000071'),'already_paid','Settlement is idempotent');
select is((select balance_minor from public.ledger_account_balances where owner_id='16000000-0000-0000-0000-0000000000e1' and account_type='enterprise_prepaid'),1000000::bigint,
  'Settled invoice money is held as enterprise prepaid funds');

-- Production funding (atomic ledger movement).
select throws_ok($$insert into public.official_production_fundings(project_id,invoice_id,operating_organization_id,kind,currency,amount_minor,idempotency_key_hash,created_by)
  values('16000000-0000-0000-0000-0000000000f1','16000000-0000-0000-0000-000000000062','16000000-0000-0000-0000-000000000081','funding','USD',100000,repeat('4',64),'16000000-0000-0000-0000-000000000092')$$,'23514',null,'Unpaid invoices cannot fund production');
select throws_ok($$insert into public.official_production_fundings(project_id,invoice_id,operating_organization_id,kind,currency,amount_minor,idempotency_key_hash,created_by)
  values('16000000-0000-0000-0000-0000000000f1','16000000-0000-0000-0000-000000000061','16000000-0000-0000-0000-000000000081','funding','USD',1000001,repeat('5',64),'16000000-0000-0000-0000-000000000092')$$,'23514',null,'Funding cannot exceed the settled invoice amount');
select lives_ok($$insert into public.official_production_fundings(project_id,invoice_id,operating_organization_id,kind,currency,amount_minor,idempotency_key_hash,created_by)
  values('16000000-0000-0000-0000-0000000000f1','16000000-0000-0000-0000-000000000061','16000000-0000-0000-0000-000000000081','funding','USD',600000,repeat('6',64),'16000000-0000-0000-0000-000000000092')$$,'Settled money funds production');
select is((select balance_minor from public.ledger_account_balances where owner_id='16000000-0000-0000-0000-000000000081' and account_type='recruiter_available'),600000::bigint,
  'Funding credits the operating organization Recruitment Balance in the same statement');
select throws_ok($$insert into public.official_production_fundings(project_id,invoice_id,operating_organization_id,kind,currency,amount_minor,reason,idempotency_key_hash,created_by)
  values('16000000-0000-0000-0000-0000000000f1','16000000-0000-0000-0000-000000000061','16000000-0000-0000-0000-000000000081','release','USD',600001,'Return unused funding',repeat('7',64),'16000000-0000-0000-0000-000000000092')$$,'23514',null,'Releases cannot exceed drawn funding');
insert into public.official_production_fundings(project_id,invoice_id,operating_organization_id,kind,currency,amount_minor,reason,idempotency_key_hash,created_by)
  values('16000000-0000-0000-0000-0000000000f1','16000000-0000-0000-0000-000000000061','16000000-0000-0000-0000-000000000081','release','USD',100000,'Return unused funding',repeat('8',64),'16000000-0000-0000-0000-000000000092');

-- Deliveries and milestone acceptance.
select throws_ok($$update public.official_project_milestones set status='accepted' where id='16000000-0000-0000-0000-000000000041'$$,'23514',null,'Gates are accepted only through a delivery');
insert into public.dataset_packages(id,organization_id,project_id,version,title,license_terms,created_by)
 values('16000000-0000-0000-0000-000000000055','16000000-0000-0000-0000-000000000081','16000000-0000-0000-0000-000000000051',1,'Kitchen package','{"license":"exclusive","territory":"worldwide","duration":"perpetual","permitted_use":"research"}','16000000-0000-0000-0000-000000000091');
select throws_ok($$insert into public.enterprise_deliveries(project_id,milestone_id,package_id,organization_id,manifest_sha256,review_due_at,submitted_by)
  values('16000000-0000-0000-0000-0000000000f1','16000000-0000-0000-0000-000000000041','16000000-0000-0000-0000-000000000055','16000000-0000-0000-0000-0000000000e1',repeat('c',64),now()+interval '10 days','16000000-0000-0000-0000-00000000000b')$$,'23514',null,'Only delivered packages can be submitted');
select ok((public.official_production_reconciliation('16000000-0000-0000-0000-0000000000f1') is null),'Reconciliation is restricted to platform finance and operations');
select set_config('request.jwt.claims',jsonb_build_object('sub','16000000-0000-0000-0000-000000000092','role','authenticated','aal','aal2',
  'amr',jsonb_build_array(jsonb_build_object('method','totp','timestamp',extract(epoch from now())::bigint::text)))::text,true);
select ok((public.official_production_reconciliation('16000000-0000-0000-0000-0000000000f1')->>'balanced')::boolean
  and (public.official_production_reconciliation('16000000-0000-0000-0000-0000000000f1')->>'funded_net_minor')::bigint=500000
  and (public.official_production_reconciliation('16000000-0000-0000-0000-0000000000f1')->>'prepaid_unallocated_minor')::bigint=500000,'Reconciliation balances settled, funded and prepaid amounts');

select * from finish();
rollback;
