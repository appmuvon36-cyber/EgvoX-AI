-- Phase 07 Negotiation, Work Order & Contract Engine: fail-closed funding, fee integrity, immutability and isolation.
-- Synthetic fixtures inside this transaction only; rolled back. Never run against hosted data.
begin;
create extension if not exists pgtap;
select plan(30);

select has_table('public','offers','Private offers exist');
select has_table('public','offer_versions','Immutable offer versions exist');
select has_table('public','fund_reservations','Fund reservations exist');
select has_table('public','recruitment_eligibility_checks','Recruiter eligibility checks exist');
select has_table('public','structured_clarifications','Structured clarifications exist');
select has_table('public','agreements','Agreements exist');
select has_table('public','work_orders','Work Orders exist');
select has_table('public','change_requests','Change Requests exist');
select ok((select count(*)=13 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relrowsecurity
  and c.relname in ('commission_policies','command_idempotency','offers','offer_versions','offer_events','recruitment_eligibility_checks',
  'fund_reservations','structured_clarifications','agreements','work_orders','work_order_term_versions','work_order_milestones','change_requests')),
  'All Phase 07 tables have RLS enabled');
select ok(not has_table_privilege('authenticated','public.offers','SELECT') and not has_table_privilege('anon','public.offers','SELECT')
  and not has_table_privilege('authenticated','public.offer_versions','SELECT') and not has_table_privilege('authenticated','public.fund_reservations','SELECT')
  and not has_table_privilege('authenticated','public.work_orders','SELECT') and not has_table_privilege('anon','public.agreements','SELECT'),
  'Browser roles cannot read private offers, reservations, agreements or Work Orders');
select ok(not has_table_privilege('egvox_api','public.offer_versions','UPDATE,DELETE') and not has_table_privilege('egvox_api','public.work_order_term_versions','UPDATE,DELETE')
  and not has_table_privilege('egvox_api','public.recruitment_eligibility_checks','UPDATE,DELETE'),'Versions and eligibility evidence are append-only for the API');
select ok(not exists(select 1 from public.commission_policies),'No commission policy is seeded (open business decision)');
select ok(not exists(select 1 from information_schema.columns where table_schema='public' and table_name in ('offers','offer_versions','fund_reservations','work_order_milestones')
  and data_type in ('real','double precision','numeric') and column_name ~ '(minor|amount|fee|total|net)'),'Money columns use integer minor units, never floats or decimals');
select ok(not has_function_privilege('authenticated','public.write_phase07_audit_event(text,text,uuid,jsonb)','EXECUTE')
  and not has_function_privilege('authenticated','public.offer_party_role(uuid)','EXECUTE'),'Phase 07 definer functions are not browser executable');

-- Fixtures ---------------------------------------------------------------------------------------------------------
insert into auth.users(id,email) values ('07000000-0000-0000-0000-00000000000a','v@p07.test'),('07000000-0000-0000-0000-00000000000b','f@p07.test'),
 ('07000000-0000-0000-0000-00000000000e','x@p07.test');
insert into public.organizations(id,kind,legal_name,country_code,registration_identifier,business_email,industry,contact_person,authorized_representative,
  business_purpose,terms_accepted_at,terms_version,verification_status,catalog_publishing_enabled,created_by) values
 ('07000000-0000-0000-0000-0000000000a1','vendor','P07 Vendor A','ID','P07-A','a@p07.test','data','A','A','c',now(),'v1','approved',true,'07000000-0000-0000-0000-00000000000a'),
 ('07000000-0000-0000-0000-0000000000b1','vendor','P07 Vendor B','ID','P07-B','b@p07.test','data','B','B','c',now(),'v1','approved',true,'07000000-0000-0000-0000-00000000000e');
insert into public.organization_members(organization_id,user_id,role_id,status,created_by) values
 ('07000000-0000-0000-0000-0000000000a1','07000000-0000-0000-0000-00000000000a','vendor_owner','active','07000000-0000-0000-0000-00000000000a'),
 ('07000000-0000-0000-0000-0000000000b1','07000000-0000-0000-0000-00000000000e','vendor_owner','active','07000000-0000-0000-0000-00000000000e');
update public.user_preferences set active_organization_id='07000000-0000-0000-0000-0000000000a1' where user_id='07000000-0000-0000-0000-00000000000a';
update public.user_preferences set active_organization_id='07000000-0000-0000-0000-0000000000b1' where user_id='07000000-0000-0000-0000-00000000000e';
insert into public.user_role_assignments(user_id,role_id,organization_id,status) values('07000000-0000-0000-0000-00000000000b','freelancer_contributor',null,'active');
insert into public.freelancer_profiles(user_id,public_handle,headline,biography,country_code,city,service_scope,profile_status)
 values('07000000-0000-0000-0000-00000000000b','p07-contrib','Synthetic P07 freelancer','Synthetic biography for isolated tests only.','ID','Jakarta','Synthetic scope','approved');
insert into public.freelancer_profile_roles(user_id,role_id,qualification_status) values('07000000-0000-0000-0000-00000000000b','freelancer_contributor','verified');
insert into public.service_listings(id,freelancer_user_id,slug,role_id,title,summary,description,capacity_units,capacity_period,availability_status,sla_response_hours,service_scope,status,published_at)
 values('07000000-0000-0000-0000-0000000000c1','07000000-0000-0000-0000-00000000000b','p07-capture','freelancer_contributor','Synthetic capture listing',
  'Synthetic summary for isolated tests.','Synthetic description for isolated tests only.',20,'week','available',24,'Synthetic scope','published',now());
insert into public.project_listings(id,organization_id,created_by,slug,title,summary,description,activity_category,capture_specification,acceptance_criteria,status,published_version,published_at)
 values('07000000-0000-0000-0000-0000000000f1','07000000-0000-0000-0000-0000000000a1','07000000-0000-0000-0000-00000000000a','p07-project','Synthetic P07 project',
  'Synthetic project summary for tests.','Synthetic project description for isolated tests.','Retail & Store Operations','{"perspective":{"value":"egocentric","requirement":"required"}}','["ok"]','published',1,now());
insert into public.project_listing_versions(project_id,version_number,snapshot,created_by) values('07000000-0000-0000-0000-0000000000f1',1,'{}','07000000-0000-0000-0000-00000000000a');
insert into public.project_shortlist_entries(id,project_id,organization_id,freelancer_user_id,listing_id,role_id,source,match_score,match_snapshot,policy_version,created_by)
 values('07000000-0000-0000-0000-0000000000e1','07000000-0000-0000-0000-0000000000f1','07000000-0000-0000-0000-0000000000a1','07000000-0000-0000-0000-00000000000b',
  '07000000-0000-0000-0000-0000000000c1','freelancer_contributor','discovery',80,'{}',1,'07000000-0000-0000-0000-00000000000a');
insert into public.recruitment_requests(id,organization_id,project_id,project_version,role_id,title,scope_summary,status,created_by)
 values('07000000-0000-0000-0000-0000000000d1','07000000-0000-0000-0000-0000000000a1','07000000-0000-0000-0000-0000000000f1',1,'freelancer_contributor','Synthetic request',
  'Synthetic scope summary for a request.','open','07000000-0000-0000-0000-00000000000a');
insert into public.recruitment_request_candidates(request_id,shortlist_entry_id,freelancer_user_id,listing_id,match_score,match_snapshot,policy_version)
 values('07000000-0000-0000-0000-0000000000d1','07000000-0000-0000-0000-0000000000e1','07000000-0000-0000-0000-00000000000b','07000000-0000-0000-0000-0000000000c1',80,'{}',1);
insert into public.commission_policies(version,currency,platform_fee_bps,platform_fee_payer,processing_fee_bps,withholding_bps,description,created_by)
 values(1,'IDR',800,'recruiter',150,250,'synthetic test policy','07000000-0000-0000-0000-00000000000a');

create temp table p07_results(name text primary key, ok boolean not null, detail text) on commit drop;
grant select,insert on p07_results to egvox_api;
set local role egvox_api;
select set_config('request.jwt.claims','{"sub":"07000000-0000-0000-0000-00000000000a","role":"authenticated","aal":"aal1"}',true);
select set_config('request.jwt.claim.sub','07000000-0000-0000-0000-00000000000a',true);
insert into public.offers(id,request_id,organization_id,project_id,freelancer_user_id,listing_id,currency,commission_policy_version,created_by)
 values('07000000-0000-0000-0000-000000000011','07000000-0000-0000-0000-0000000000d1','07000000-0000-0000-0000-0000000000a1','07000000-0000-0000-0000-0000000000f1',
  '07000000-0000-0000-0000-00000000000b','07000000-0000-0000-0000-0000000000c1','IDR',1,'07000000-0000-0000-0000-00000000000a');
insert into public.offer_versions(offer_id,version_number,author_user_id,author_role,action,terms,currency,commission_policy_version,freelancer_gross_minor,
  platform_fee_minor,platform_fee_payer,processing_fee_minor,withholding_minor,recruiter_total_minor,freelancer_net_minor)
 values('07000000-0000-0000-0000-000000000011',1,'07000000-0000-0000-0000-00000000000a','recruiter','created','{}','IDR',1,1000000,80000,'recruiter',15000,25000,1095000,975000);
insert into p07_results select 'valid_waterfall',true,null;
do $t$ begin
  begin insert into public.offer_versions(offer_id,version_number,author_user_id,author_role,action,terms,currency,commission_policy_version,freelancer_gross_minor,
     platform_fee_minor,platform_fee_payer,processing_fee_minor,withholding_minor,recruiter_total_minor,freelancer_net_minor)
   values('07000000-0000-0000-0000-000000000011',2,'07000000-0000-0000-0000-00000000000a','recruiter','revised','{}','IDR',1,1000000,80000,'recruiter',15000,25000,1000000,975000);
   insert into p07_results values('unbalanced_waterfall',false,'accepted');
  exception when check_violation then insert into p07_results values('unbalanced_waterfall',true,sqlerrm); end;
  begin update public.offer_versions set freelancer_gross_minor=1 where offer_id='07000000-0000-0000-0000-000000000011';
   insert into p07_results values('version_immutable',false,'updated');
  exception when others then insert into p07_results values('version_immutable',true,sqlerrm); end;
  begin insert into public.fund_reservations(organization_id,offer_id,offer_version,currency,amount_minor,status,provider,idempotency_key_hash,created_by)
   values('07000000-0000-0000-0000-0000000000a1','07000000-0000-0000-0000-000000000011',1,'IDR',1095000,'reserved','none',repeat('a',64),'07000000-0000-0000-0000-00000000000a');
   insert into p07_results values('no_reserved_without_provider',false,'accepted');
  exception when check_violation then insert into p07_results values('no_reserved_without_provider',true,sqlerrm); end;
  begin insert into public.fund_reservations(organization_id,offer_id,offer_version,currency,amount_minor,status,provider,idempotency_key_hash,created_by)
   values('07000000-0000-0000-0000-0000000000a1','07000000-0000-0000-0000-000000000011',1,'IDR',1095000,'authorized','stripe',repeat('b',64),'07000000-0000-0000-0000-00000000000a');
   insert into p07_results values('no_authorized_without_reference',false,'accepted');
  exception when check_violation then insert into p07_results values('no_authorized_without_reference',true,sqlerrm); end;
  begin insert into public.fund_reservations(organization_id,offer_id,offer_version,currency,amount_minor,status,provider,idempotency_key_hash,failure_reason,created_by)
   values('07000000-0000-0000-0000-0000000000a1','07000000-0000-0000-0000-000000000011',1,'IDR',1095000,'failed','none',repeat('c',64),'provider_not_configured','07000000-0000-0000-0000-00000000000a');
   insert into p07_results values('failed_reservation_recorded',true,null);
  exception when others then insert into p07_results values('failed_reservation_recorded',false,sqlerrm); end;
  begin update public.offers set status='sent' where id='07000000-0000-0000-0000-000000000011';
   insert into p07_results values('sent_requires_sent_at',false,'accepted');
  exception when check_violation then insert into p07_results values('sent_requires_sent_at',true,sqlerrm); end;
  begin insert into public.offers(request_id,organization_id,project_id,freelancer_user_id,listing_id,currency,commission_policy_version,created_by)
   values('07000000-0000-0000-0000-0000000000d1','07000000-0000-0000-0000-0000000000a1','07000000-0000-0000-0000-0000000000f1','07000000-0000-0000-0000-00000000000b',
    '07000000-0000-0000-0000-0000000000c1','IDR',1,'07000000-0000-0000-0000-00000000000a');
   insert into p07_results values('one_open_offer',false,'accepted');
  exception when unique_violation then insert into p07_results values('one_open_offer',true,sqlerrm); end;
  begin insert into public.commission_policies(version,currency,platform_fee_bps,platform_fee_payer,processing_fee_bps,withholding_bps,description,created_by)
   values(2,'IDR',100,'recruiter',0,0,'vendor cannot publish policy','07000000-0000-0000-0000-00000000000a');
   insert into p07_results values('vendor_cannot_publish_policy',false,'accepted');
  exception when insufficient_privilege then insert into p07_results values('vendor_cannot_publish_policy',true,sqlerrm); end;
  begin perform public.write_phase07_audit_event('payment.captured','offer','07000000-0000-0000-0000-000000000011','{}'::jsonb);
   insert into p07_results values('audit_allowlist',false,'accepted');
  exception when sqlstate '22023' then insert into p07_results values('audit_allowlist',true,sqlerrm); end;
end $t$;
insert into p07_results select 'recruiter_reads_draft',(select count(*)=1 from public.offers);
select set_config('request.jwt.claims','{"sub":"07000000-0000-0000-0000-00000000000b","role":"authenticated","aal":"aal1"}',true);
select set_config('request.jwt.claim.sub','07000000-0000-0000-0000-00000000000b',true);
insert into p07_results select 'freelancer_no_draft',(select count(*)=0 from public.offers);
insert into p07_results select 'freelancer_no_draft_versions',(select count(*)=0 from public.offer_versions);
insert into p07_results select 'freelancer_no_reservations',(select count(*)=0 from public.fund_reservations);
select set_config('request.jwt.claims','{"sub":"07000000-0000-0000-0000-00000000000e","role":"authenticated","aal":"aal1"}',true);
select set_config('request.jwt.claim.sub','07000000-0000-0000-0000-00000000000e',true);
insert into p07_results select 'other_vendor_isolated',(select count(*)=0 from public.offers)
  and (select count(*)=0 from public.offer_versions) and (select count(*)=0 from public.fund_reservations);
reset role;

select ok(coalesce((select ok from p07_results where name='valid_waterfall'),false),'A balanced fee waterfall is accepted');
select ok(coalesce((select ok from p07_results where name='unbalanced_waterfall'),false),'An unbalanced fee waterfall is rejected by the database');
select ok(coalesce((select ok from p07_results where name='version_immutable'),false),'Offer versions are immutable');
select ok(coalesce((select ok from p07_results where name='no_reserved_without_provider'),false),'FAIL-CLOSED: a reservation cannot be reserved without a payment provider');
select ok(coalesce((select ok from p07_results where name='no_authorized_without_reference'),false),'FAIL-CLOSED: an authorization requires a provider reference');
select ok(coalesce((select ok from p07_results where name='failed_reservation_recorded'),false),'A failed reservation is recorded with its reason');
select ok(coalesce((select ok from p07_results where name='sent_requires_sent_at'),false),'An offer cannot be marked sent without a send timestamp');
select ok(coalesce((select ok from p07_results where name='one_open_offer'),false),'Only one open offer per candidate and request');
select ok(coalesce((select ok from p07_results where name='vendor_cannot_publish_policy'),false),'Vendors cannot publish commission policies');
select ok(coalesce((select ok from p07_results where name='audit_allowlist'),false),'Phase 07 audit writer rejects out-of-phase actions');
select ok(coalesce((select ok from p07_results where name='recruiter_reads_draft'),false),'The recruiter can read its own draft offer');
select ok(coalesce((select ok from p07_results where name='freelancer_no_draft'),false),'A freelancer cannot see an unsent draft offer');
select ok(coalesce((select ok from p07_results where name='freelancer_no_draft_versions'),false),'A freelancer cannot read draft offer terms');
select ok(coalesce((select ok from p07_results where name='freelancer_no_reservations'),false),'A freelancer cannot read recruiter reservations');
select ok(coalesce((select ok from p07_results where name='other_vendor_isolated'),false),'Another Vendor cannot read offers, versions or reservations');
select ok((select count(*)=0 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public'
  and c.relname in ('data_subject_requests','retention_policies','platform_control_cases')),'Phase 17+ control-plane domains (data subject requests, retention, control cases) are not introduced');

select * from finish();
rollback;
