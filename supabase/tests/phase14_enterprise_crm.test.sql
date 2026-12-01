-- Phase 14 enterprise partnership & CRM: RLS and privileges, lifecycle guard, immutable discovery notes and requirement
-- versions, proposal money invariants, sent-proposal immutability, contract creation from the accepted proposal, frozen
-- terms, dual signature with authority and verified organization. Synthetic fixtures inside this transaction only.
begin;
create extension if not exists pgtap;
select plan(23);

select ok((select count(*)=6 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relrowsecurity
  and c.relname in ('enterprise_requests','enterprise_discovery_notes','enterprise_requirement_versions','enterprise_proposals','enterprise_contracts','crm_events')),
  'All Phase 14 tables have RLS enabled');
select ok(not has_table_privilege('authenticated','public.enterprise_requests','SELECT') and not has_table_privilege('anon','public.enterprise_proposals','SELECT')
  and not has_table_privilege('authenticated','public.enterprise_contracts','UPDATE'),'Browser roles have no access to CRM tables');
select ok(not has_function_privilege('authenticated','public.enterprise_request_visible(uuid)','EXECUTE')
  and not has_function_privilege('anon','public.crm_notification_recipients(uuid)','EXECUTE')
  and has_function_privilege('egvox_api','public.enterprise_request_visible(uuid)','EXECUTE'),'CRM helpers are server-only');
select ok(not has_table_privilege('egvox_api','public.enterprise_discovery_notes','UPDATE') and not has_table_privilege('egvox_api','public.enterprise_contracts','DELETE'),
  'The API role cannot rewrite discovery notes or delete contracts');

insert into auth.users(id,email) values('14000000-0000-0000-0000-00000000000a','sales@p14.test'),('14000000-0000-0000-0000-00000000000e','owner@p14.test'),
 ('14000000-0000-0000-0000-00000000000b','member@p14.test');
insert into public.user_role_assignments(user_id,role_id,organization_id,status) values('14000000-0000-0000-0000-00000000000a','platform_sales_partnership',null,'active');
insert into public.organizations(id,kind,legal_name,country_code,registration_identifier,business_email,industry,contact_person,authorized_representative,business_purpose,
  terms_accepted_at,terms_version,verification_status,created_by) values('14000000-0000-0000-0000-0000000000e1','enterprise','P14 Robotics Ltd','SG','R14-1','o@p14.test',
  'robotics','c','r','p',now(),'v1','submitted','14000000-0000-0000-0000-00000000000e'),
 ('14000000-0000-0000-0000-0000000000f1','vendor','P14 Vendor','ID','R14-2','v@p14.test','data','c','r','p',now(),'v1','approved','14000000-0000-0000-0000-00000000000e');
insert into public.organization_members(organization_id,user_id,role_id,status,created_by) values
 ('14000000-0000-0000-0000-0000000000e1','14000000-0000-0000-0000-00000000000e','enterprise_owner','active','14000000-0000-0000-0000-00000000000e'),
 ('14000000-0000-0000-0000-0000000000e1','14000000-0000-0000-0000-00000000000b','enterprise_member','active','14000000-0000-0000-0000-00000000000e');

select throws_ok($$insert into public.enterprise_requests(code,organization_id,source,company_legal_name,country_code,business_email,contact_person,use_case,created_by)
  values('ER-20261203-00000001','14000000-0000-0000-0000-0000000000f1','enterprise_workspace','Vendor Co','ID','x@p14.test','Contact',
  'Egocentric kitchen footage for manipulation research.','14000000-0000-0000-0000-00000000000e')$$,'23514',null,'Requests belong to enterprise organizations');
insert into public.enterprise_requests(id,code,organization_id,source,company_legal_name,country_code,business_email,contact_person,use_case,budget_currency,
  budget_min_minor,budget_max_minor,created_by) values('14000000-0000-0000-0000-0000000000a1','ER-20261203-00000002','14000000-0000-0000-0000-0000000000e1',
  'enterprise_workspace','P14 Robotics Ltd','SG','o@p14.test','Owner','Egocentric kitchen footage for manipulation research.','USD',1000000,5000000,
  '14000000-0000-0000-0000-00000000000e');
select throws_ok($$update public.enterprise_requests set status='proposal_sent' where id='14000000-0000-0000-0000-0000000000a1'$$,'23514',null,
  'The lead lifecycle cannot skip stages');
update public.enterprise_requests set status='qualification' where id='14000000-0000-0000-0000-0000000000a1';
update public.enterprise_requests set status='discovery' where id='14000000-0000-0000-0000-0000000000a1';
select throws_ok($$update public.enterprise_requests set status='requirements_defined' where id='14000000-0000-0000-0000-0000000000a1'$$,'23514',null,
  'Requirements are defined only after enterprise confirmation');
insert into public.enterprise_discovery_notes(request_id,topic,body,created_by) values('14000000-0000-0000-0000-0000000000a1','capture','Needs head-mounted 1080p30.',
  '14000000-0000-0000-0000-00000000000a');
select throws_ok($$update public.enterprise_discovery_notes set body='rewritten'$$,'55000',null,'Discovery notes are append-only');
insert into public.enterprise_requirement_versions(id,request_id,version,specification,specification_sha256,created_by) values
 ('14000000-0000-0000-0000-0000000000b1','14000000-0000-0000-0000-0000000000a1',1,'{"video_hours":100}',repeat('a',64),'14000000-0000-0000-0000-00000000000a');
select throws_ok($$insert into public.enterprise_proposals(request_id,version,requirement_version_id,title,scope,deliverables,currency,line_items,subtotal_minor,total_minor,
  payment_schedule,sla_terms,commercial_terms,valid_until,created_by) values('14000000-0000-0000-0000-0000000000a1',1,'14000000-0000-0000-0000-0000000000b1','Proposal',
  'Collection and annotation of 100 hours of kitchen footage.','["100h"]','USD','[{"description":"Collection","quantity_milli":100000,"unit_price_minor":20000,"amount_minor":2000000}]',
  2000000,2000000,'[{"title":"All","amount_minor":2000000}]','{}','{}',current_date+30,'14000000-0000-0000-0000-00000000000a')$$,'23514',null,
  'Proposals quote a confirmed requirement version');
update public.enterprise_requirement_versions set confirmed_by='14000000-0000-0000-0000-00000000000e',confirmed_at=now() where id='14000000-0000-0000-0000-0000000000b1';
select throws_ok($$update public.enterprise_requirement_versions set specification='{}' where id='14000000-0000-0000-0000-0000000000b1'$$,'55000',null,
  'Confirmed requirement versions are immutable');
select lives_ok($$update public.enterprise_requests set status='requirements_defined' where id='14000000-0000-0000-0000-0000000000a1'$$,
  'Confirmed requirements move the lead to requirements_defined');
select throws_ok($$insert into public.enterprise_proposals(request_id,version,requirement_version_id,title,scope,deliverables,currency,line_items,subtotal_minor,total_minor,
  payment_schedule,sla_terms,commercial_terms,valid_until,created_by) values('14000000-0000-0000-0000-0000000000a1',1,'14000000-0000-0000-0000-0000000000b1','Proposal',
  'Collection and annotation of 100 hours of kitchen footage.','["100h"]','USD','[{"description":"Collection","quantity_milli":100000,"unit_price_minor":20000,"amount_minor":1999999}]',
  1999999,1999999,'[{"title":"All","amount_minor":1999999}]','{}','{}',current_date+30,'14000000-0000-0000-0000-00000000000a')$$,'23514',null,
  'Line item amounts must equal quantity x unit price');
select throws_ok($$insert into public.enterprise_proposals(request_id,version,requirement_version_id,title,scope,deliverables,currency,line_items,subtotal_minor,total_minor,
  payment_schedule,sla_terms,commercial_terms,valid_until,created_by) values('14000000-0000-0000-0000-0000000000a1',1,'14000000-0000-0000-0000-0000000000b1','Proposal',
  'Collection and annotation of 100 hours of kitchen footage.','["100h"]','USD','[{"description":"Collection","quantity_milli":100000,"unit_price_minor":20000,"amount_minor":2000000}]',
  2000000,2000000,'[{"title":"Deposit","amount_minor":500000}]','{}','{}',current_date+30,'14000000-0000-0000-0000-00000000000a')$$,'23514',null,
  'The payment schedule must add up to the total');
insert into public.enterprise_proposals(id,request_id,version,requirement_version_id,title,scope,deliverables,currency,line_items,subtotal_minor,tax_minor,total_minor,
  payment_schedule,sla_terms,commercial_terms,valid_until,created_by) values('14000000-0000-0000-0000-0000000000c1','14000000-0000-0000-0000-0000000000a1',1,
  '14000000-0000-0000-0000-0000000000b1','Proposal','Collection and annotation of 100 hours of kitchen footage.','["100h"]','USD',
  '[{"description":"Collection","quantity_milli":100000,"unit_price_minor":20000,"amount_minor":2000000}]',2000000,200000,2200000,
  '[{"title":"Deposit","amount_minor":1100000},{"title":"Delivery","amount_minor":1100000}]','{"response_hours":24}','{"payment_terms_days":30}',current_date+30,
  '14000000-0000-0000-0000-00000000000a');
update public.enterprise_requests set status='proposal_draft' where id='14000000-0000-0000-0000-0000000000a1';
update public.enterprise_proposals set status='sent',sent_by='14000000-0000-0000-0000-00000000000a',sent_at=now() where id='14000000-0000-0000-0000-0000000000c1';
select throws_ok($$update public.enterprise_proposals set total_minor=1 where id='14000000-0000-0000-0000-0000000000c1'$$,'55000',null,'Sent proposals are immutable');
update public.enterprise_requests set status='proposal_sent' where id='14000000-0000-0000-0000-0000000000a1';
select throws_ok($$insert into public.enterprise_contracts(contract_number,request_id,organization_id,proposal_id,requirement_version_id,currency,total_minor,terms,sla_terms,
  commercial_terms,created_by) values('EC-20261203-00000001','14000000-0000-0000-0000-0000000000a1','14000000-0000-0000-0000-0000000000e1','14000000-0000-0000-0000-0000000000c1',
  '14000000-0000-0000-0000-0000000000b1','USD',2200000,'{}','{}','{}','14000000-0000-0000-0000-00000000000a')$$,'23514',null,'Contracts need an accepted proposal');
update public.enterprise_proposals set status='accepted',decided_by='14000000-0000-0000-0000-00000000000e',decided_at=now() where id='14000000-0000-0000-0000-0000000000c1';
select throws_ok($$insert into public.enterprise_contracts(contract_number,request_id,organization_id,proposal_id,requirement_version_id,currency,total_minor,terms,sla_terms,
  commercial_terms,created_by) values('EC-20261203-00000001','14000000-0000-0000-0000-0000000000a1','14000000-0000-0000-0000-0000000000e1','14000000-0000-0000-0000-0000000000c1',
  '14000000-0000-0000-0000-0000000000b1','USD',9999,'{}','{}','{}','14000000-0000-0000-0000-00000000000a')$$,'23514',null,'Contract totals must equal the accepted proposal');
insert into public.enterprise_contracts(id,contract_number,request_id,organization_id,proposal_id,requirement_version_id,currency,total_minor,terms,sla_terms,commercial_terms,
  po_required,created_by) values('14000000-0000-0000-0000-0000000000d1','EC-20261203-00000001','14000000-0000-0000-0000-0000000000a1','14000000-0000-0000-0000-0000000000e1',
  '14000000-0000-0000-0000-0000000000c1','14000000-0000-0000-0000-0000000000b1','USD',2200000,'{"scope":"x"}','{"response_hours":24}','{}',true,'14000000-0000-0000-0000-00000000000a');
update public.enterprise_requests set status='contract_pending' where id='14000000-0000-0000-0000-0000000000a1';
update public.enterprise_contracts set status='pending_signature',terms_sha256=repeat('f',64) where id='14000000-0000-0000-0000-0000000000d1';
select throws_ok($$update public.enterprise_contracts set payment_terms_days=60 where id='14000000-0000-0000-0000-0000000000d1'$$,'55000',null,
  'Contract terms are frozen once sent for signature');
select throws_ok($$update public.enterprise_contracts set enterprise_signed_by='14000000-0000-0000-0000-00000000000b',enterprise_signer_name='Member',
  enterprise_signer_title='Analyst',enterprise_signed_at=now() where id='14000000-0000-0000-0000-0000000000d1'$$,'42501',null,'Only an enterprise owner can sign');
select throws_ok($$update public.enterprise_contracts set enterprise_signed_by='14000000-0000-0000-0000-00000000000e',enterprise_signer_name='Owner',
  enterprise_signer_title='CEO',enterprise_signed_at=now() where id='14000000-0000-0000-0000-0000000000d1'$$,'42501',null,'Unverified enterprise organizations cannot sign');
update public.organizations set verification_status='approved' where id='14000000-0000-0000-0000-0000000000e1';
update public.enterprise_contracts set enterprise_signed_by='14000000-0000-0000-0000-00000000000e',enterprise_signer_name='Owner',enterprise_signer_title='CEO',
  enterprise_signed_at=now() where id='14000000-0000-0000-0000-0000000000d1';
select throws_ok($$update public.enterprise_contracts set status='signed' where id='14000000-0000-0000-0000-0000000000d1'$$,'23514',null,'Both parties must sign');
select throws_ok($$update public.enterprise_contracts set platform_signed_by='14000000-0000-0000-0000-00000000000b',platform_signer_name='Member',platform_signer_title='x y',
  platform_signed_at=now() where id='14000000-0000-0000-0000-0000000000d1'$$,'42501',null,'The EgvoX signatory needs contract approval authority');
update public.enterprise_contracts set platform_signed_by='14000000-0000-0000-0000-00000000000a',platform_signer_name='Sales Lead',platform_signer_title='Head of Partnerships',
  platform_signed_at=now(),status='signed' where id='14000000-0000-0000-0000-0000000000d1';
select lives_ok($$update public.enterprise_requests set status='contract_signed' where id='14000000-0000-0000-0000-0000000000a1'$$,'A dual-signed contract converts the request');
select throws_ok($$update public.enterprise_requests set use_case='changed after signature, not allowed at all' where id='14000000-0000-0000-0000-0000000000a1'$$,'55000',null,
  'Converted requests are immutable');

select * from finish();
rollback;
