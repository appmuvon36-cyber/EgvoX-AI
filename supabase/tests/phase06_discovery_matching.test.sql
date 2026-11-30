-- Phase 06 Discovery, Matching & Screening: structure, privilege boundary and behavioural RLS/trigger checks.
-- All fixtures are synthetic, created inside this transaction and rolled back. Never run against hosted data.
begin;
create extension if not exists pgtap;
select plan(39);

-- Structure -------------------------------------------------------------------------------------------------
select has_table('public','discovery_ranking_policies','Versioned ranking policy table exists');
select has_table('public','freelancer_conflict_declarations','Conflict-of-interest declarations exist');
select has_table('public','project_shortlist_entries','Project candidate shortlist exists');
select has_table('public','screening_invitations','Non-binding screening invitations exist');
select has_table('public','recruitment_requests','Draft recruitment requests exist');
select has_table('public','recruitment_request_candidates','Recruitment request candidates exist');
select ok((select count(*)=6 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public'
  and c.relname in ('discovery_ranking_policies','freelancer_conflict_declarations','project_shortlist_entries','screening_invitations',
  'recruitment_requests','recruitment_request_candidates') and c.relrowsecurity),'All Phase 06 tables have RLS enabled');
select ok(not exists(select 1 from information_schema.columns where table_schema='public'
  and table_name in ('project_shortlist_entries','screening_invitations','recruitment_requests','recruitment_request_candidates','discovery_ranking_policies')
  and column_name ~ '(price|rate|fee|budget|cost|currency|amount|commission)'),'Phase 06 tables contain no commercial columns');
select ok(not exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public'
  and c.relname in ('private_offers','offers','offer_versions','counteroffers','fund_reservations','work_orders','agreements','ledger_entries')),
  'Phase 07+ offer, funding, agreement and Work Order domains are not introduced');
select ok(exists(select 1 from public.discovery_ranking_policies where version=1 and excluded_signals @> array['price','rate','budget','fee']),
  'Ranking policy v1 explicitly excludes price signals');
select throws_ok($$update public.discovery_ranking_policies set description='mutated policy description' where version=1$$,'55000',null,
  'Ranking policies are immutable');
select throws_ok($$insert into public.discovery_ranking_policies(version,weights,fairness,excluded_signals,description)
  values(999,'{"price_fit":50}'::jsonb,'{}'::jsonb,array['price','rate','budget','fee'],'attempt to rank by price')$$,'23514',null,
  'A ranking policy cannot use a price signal');

-- Privilege boundary -------------------------------------------------------------------------------------------
select ok(not has_table_privilege('anon','public.project_shortlist_entries','SELECT') and not has_table_privilege('authenticated','public.project_shortlist_entries','SELECT')
  and not has_table_privilege('anon','public.screening_invitations','SELECT') and not has_table_privilege('authenticated','public.screening_invitations','SELECT')
  and not has_table_privilege('anon','public.recruitment_requests','SELECT') and not has_table_privilege('authenticated','public.recruitment_requests','SELECT')
  and not has_table_privilege('authenticated','public.freelancer_conflict_declarations','SELECT'),'Browser roles have no direct access to Phase 06 tables');
select ok(not has_table_privilege('egvox_api','public.discovery_ranking_policies','INSERT,UPDATE,DELETE'),'API cannot write ranking policies');
select ok(not has_table_privilege('egvox_api','public.recruitment_request_candidates','UPDATE,DELETE'),'Recruitment request candidates are append-only for the API');
select ok(not has_function_privilege('authenticated','public.discovery_candidate_signals(uuid,uuid[])','EXECUTE')
  and not has_function_privilege('anon','public.discovery_candidate_signals(uuid,uuid[])','EXECUTE')
  and has_function_privilege('egvox_api','public.discovery_candidate_signals(uuid,uuid[])','EXECUTE'),'Candidate signals RPC is executable only by the API role');
select ok(not has_function_privilege('authenticated','public.write_discovery_audit_event(text,text,uuid,jsonb)','EXECUTE')
  and not has_function_privilege('authenticated','public.guard_screening_invitation_update()','EXECUTE')
  and not has_function_privilege('authenticated','public.sync_shortlist_from_screening()','EXECUTE'),'Discovery audit writer and screening trigger functions are not browser executable');
select ok(exists(select 1 from public.role_permissions where role_id='vendor_project_manager' and permission_id='vendor.discovery.read')
  and exists(select 1 from public.role_permissions where role_id='freelancer_qa_specialist' and permission_id='freelancer.conflict.manage')
  and not exists(select 1 from public.role_permissions where role_id like 'enterprise%' and permission_id like 'vendor.%'),
  'Vendor roles discover; freelancers declare conflicts; Enterprise roles receive no marketplace recruitment permission');

-- Synthetic fixtures (rolled back) ----------------------------------------------------------------------------
insert into auth.users(id,email) values
 ('06000000-0000-0000-0000-00000000000a','vendor-owner@phase06.test'),
 ('06000000-0000-0000-0000-00000000000b','contributor@phase06.test'),
 ('06000000-0000-0000-0000-00000000000c','qa@phase06.test'),
 ('06000000-0000-0000-0000-00000000000d','member-freelancer@phase06.test'),
 ('06000000-0000-0000-0000-00000000000e','other-vendor@phase06.test');
insert into public.organizations(id,kind,legal_name,country_code,registration_identifier,business_email,industry,contact_person,
  authorized_representative,business_purpose,terms_accepted_at,terms_version,verification_status,catalog_publishing_enabled,created_by) values
 ('06000000-0000-0000-0000-0000000000a1','vendor','Phase06 Vendor A','ID','P06-A','a@phase06.test','data','A','A','collection',now(),'v1','approved',true,'06000000-0000-0000-0000-00000000000a'),
 ('06000000-0000-0000-0000-0000000000b1','vendor','Phase06 Vendor B','ID','P06-B','b@phase06.test','data','B','B','collection',now(),'v1','approved',true,'06000000-0000-0000-0000-00000000000e');
insert into public.organization_members(organization_id,user_id,role_id,status,created_by) values
 ('06000000-0000-0000-0000-0000000000a1','06000000-0000-0000-0000-00000000000a','vendor_owner','active','06000000-0000-0000-0000-00000000000a'),
 ('06000000-0000-0000-0000-0000000000a1','06000000-0000-0000-0000-00000000000d','vendor_project_manager','active','06000000-0000-0000-0000-00000000000a'),
 ('06000000-0000-0000-0000-0000000000b1','06000000-0000-0000-0000-00000000000e','vendor_owner','active','06000000-0000-0000-0000-00000000000e');
update public.user_preferences set active_organization_id='06000000-0000-0000-0000-0000000000a1' where user_id='06000000-0000-0000-0000-00000000000a';
update public.user_preferences set active_organization_id='06000000-0000-0000-0000-0000000000b1' where user_id='06000000-0000-0000-0000-00000000000e';
insert into public.user_role_assignments(user_id,role_id,organization_id,status) values
 ('06000000-0000-0000-0000-00000000000b','freelancer_contributor',null,'active'),
 ('06000000-0000-0000-0000-00000000000c','freelancer_qa_specialist',null,'active'),
 ('06000000-0000-0000-0000-00000000000d','freelancer_contributor',null,'active');
insert into public.freelancer_profiles(user_id,public_handle,headline,biography,country_code,city,service_scope,profile_status)
select u.id,h,'Phase 06 synthetic freelancer','Synthetic biography for isolated discovery tests only.','ID','Jakarta','Synthetic scope for tests','approved'
from (values ('06000000-0000-0000-0000-00000000000b'::uuid,'p06-contributor'),('06000000-0000-0000-0000-00000000000c'::uuid,'p06-qa'),
             ('06000000-0000-0000-0000-00000000000d'::uuid,'p06-member')) as u(id,h);
insert into public.freelancer_profile_roles(user_id,role_id,qualification_status) values
 ('06000000-0000-0000-0000-00000000000b','freelancer_contributor','verified'),
 ('06000000-0000-0000-0000-00000000000c','freelancer_qa_specialist','verified'),
 ('06000000-0000-0000-0000-00000000000d','freelancer_contributor','unverified');
insert into public.service_listings(id,freelancer_user_id,slug,role_id,title,summary,description,capacity_units,capacity_period,availability_status,
  sla_response_hours,service_scope,status,published_at) values
 ('06000000-0000-0000-0000-0000000000c1','06000000-0000-0000-0000-00000000000b','p06-capture','freelancer_contributor','Synthetic capture listing',
  'Synthetic summary for discovery tests only.','Synthetic description for isolated discovery tests only.',20,'week','available',24,'Synthetic scope','published',now()),
 ('06000000-0000-0000-0000-0000000000c2','06000000-0000-0000-0000-00000000000c','p06-qa-review','freelancer_qa_specialist','Synthetic QA listing',
  'Synthetic summary for discovery tests only.','Synthetic description for isolated discovery tests only.',20,'week','available',24,'Synthetic scope','published',now());
insert into public.project_listings(id,organization_id,created_by,slug,title,summary,description,activity_category,capture_specification,
  acceptance_criteria,status,published_version,published_at) values
 ('06000000-0000-0000-0000-0000000000f1','06000000-0000-0000-0000-0000000000a1','06000000-0000-0000-0000-00000000000a','p06-project',
  'Synthetic Phase 06 project','Synthetic project summary for discovery tests.','Synthetic project description for isolated discovery tests.',
  'Retail & Store Operations','{"perspective":{"value":"egocentric","requirement":"required"}}'::jsonb,'["meets spec"]'::jsonb,'published',1,now());
insert into public.project_listing_versions(project_id,version_number,snapshot,created_by)
 values('06000000-0000-0000-0000-0000000000f1',1,'{}'::jsonb,'06000000-0000-0000-0000-00000000000a');

-- Behaviour runs as the FastAPI database role; outcomes are recorded and asserted after reset role, because pgTAP
-- functions are not granted to egvox_api.
create temp table p06_results(name text primary key, ok boolean not null, detail text) on commit drop;
grant select,insert on p06_results to egvox_api;

set local role egvox_api;
select set_config('request.jwt.claims','{"sub":"06000000-0000-0000-0000-00000000000a","role":"authenticated","aal":"aal1"}',true);
select set_config('request.jwt.claim.sub','06000000-0000-0000-0000-00000000000a',true);
insert into p06_results select 'signals_persona',coalesce((select persona_roles=array['freelancer_contributor'] and cardinality(conflict_reasons)=0 from public.discovery_candidate_signals('06000000-0000-0000-0000-0000000000f1',array['06000000-0000-0000-0000-00000000000b'::uuid])),false),null;
insert into p06_results select 'signals_member',coalesce((select 'vendor_organization_member'=any(conflict_reasons) from public.discovery_candidate_signals('06000000-0000-0000-0000-0000000000f1',array['06000000-0000-0000-0000-00000000000d'::uuid])),false),null;
insert into p06_results select 'signals_creator',coalesce((select 'project_creator'=any(conflict_reasons) from public.discovery_candidate_signals('06000000-0000-0000-0000-0000000000f1',array['06000000-0000-0000-0000-00000000000a'::uuid])),false),null;
insert into p06_results select 'ura_hidden',coalesce((select count(*)=0 from public.user_role_assignments where user_id='06000000-0000-0000-0000-00000000000b'),false),null;
insert into public.project_shortlist_entries(id,project_id,organization_id,freelancer_user_id,listing_id,role_id,source,match_score,match_snapshot,policy_version,created_by)
 values('06000000-0000-0000-0000-0000000000e1','06000000-0000-0000-0000-0000000000f1','06000000-0000-0000-0000-0000000000a1',
  '06000000-0000-0000-0000-00000000000b','06000000-0000-0000-0000-0000000000c1','freelancer_contributor','discovery',80,'{}'::jsonb,1,'06000000-0000-0000-0000-00000000000a');
insert into p06_results select 'shortlist_own',coalesce((select count(*)=1 from public.project_shortlist_entries where project_id='06000000-0000-0000-0000-0000000000f1'),false),null;
insert into p06_results select 'qa_conflict_signal',coalesce((select active_non_qa_entry from public.discovery_candidate_signals('06000000-0000-0000-0000-0000000000f1',array['06000000-0000-0000-0000-00000000000b'::uuid])),false),null;
do $p06$ begin
  begin insert into public.project_shortlist_entries(project_id,organization_id,freelancer_user_id,listing_id,role_id,source,match_score,match_snapshot,policy_version,created_by)
 values('06000000-0000-0000-0000-0000000000f1','06000000-0000-0000-0000-0000000000a1','06000000-0000-0000-0000-00000000000c',
  '06000000-0000-0000-0000-0000000000c1','freelancer_qa_specialist','discovery',50,'{}'::jsonb,1,'06000000-0000-0000-0000-00000000000a');
    insert into p06_results values('foreign_listing',false,'no error raised');
  exception when sqlstate '23503' then insert into p06_results values('foreign_listing',true,sqlerrm);
  end;
end $p06$;
do $p06$ begin
  begin insert into public.screening_invitations(shortlist_entry_id,project_id,freelancer_user_id,invited_by,questions,non_binding,disclaimer,expires_at)
 values('06000000-0000-0000-0000-0000000000e1','06000000-0000-0000-0000-0000000000f1','06000000-0000-0000-0000-00000000000b','06000000-0000-0000-0000-00000000000a','["Describe your mounting setup"]'::jsonb,false,repeat('x',60),now()+interval '7 days');
    insert into p06_results values('binding_screening',false,'no error raised');
  exception when sqlstate '23514' then insert into p06_results values('binding_screening',true,sqlerrm);
  end;
end $p06$;
insert into public.screening_invitations(id,shortlist_entry_id,project_id,freelancer_user_id,invited_by,questions,disclaimer,expires_at)
 values('06000000-0000-0000-0000-0000000000d1','06000000-0000-0000-0000-0000000000e1','06000000-0000-0000-0000-0000000000f1',
  '06000000-0000-0000-0000-00000000000b','06000000-0000-0000-0000-00000000000a','["Describe your mounting setup"]'::jsonb,'This is a non-binding screening invitation and not a job offer.',now()+interval '7 days');
update public.project_shortlist_entries set status='screening_invited' where id='06000000-0000-0000-0000-0000000000e1';
do $p06$ begin
  begin insert into public.recruitment_requests(organization_id,project_id,project_version,role_id,title,scope_summary,status,created_by)
 values('06000000-0000-0000-0000-0000000000a1','06000000-0000-0000-0000-0000000000f1',1,'freelancer_contributor','Synthetic request','Synthetic scope summary for a request.','open','06000000-0000-0000-0000-00000000000a');
    insert into p06_results values('request_open_rejected',false,'no error raised');
  exception when others then insert into p06_results values('request_open_rejected',true,sqlerrm);
  end;
end $p06$;
insert into public.recruitment_requests(organization_id,project_id,project_version,role_id,title,scope_summary,created_by)
 values('06000000-0000-0000-0000-0000000000a1','06000000-0000-0000-0000-0000000000f1',1,'freelancer_contributor','Synthetic request','Synthetic scope summary for a request.','06000000-0000-0000-0000-00000000000a');
insert into p06_results select 'request_draft',coalesce((select count(*)=1 from public.recruitment_requests where status='draft'),false),null;
do $p06$ begin
  begin perform public.write_discovery_audit_event('offer.sent','project','06000000-0000-0000-0000-0000000000f1','{}'::jsonb);
    insert into p06_results values('audit_out_of_phase',false,'no error raised');
  exception when sqlstate '22023' then insert into p06_results values('audit_out_of_phase',true,sqlerrm);
  end;
end $p06$;
select set_config('request.jwt.claims','{"sub":"06000000-0000-0000-0000-00000000000e","role":"authenticated","aal":"aal1"}',true);
select set_config('request.jwt.claim.sub','06000000-0000-0000-0000-00000000000e',true);
do $p06$ begin
  begin perform * from public.discovery_candidate_signals('06000000-0000-0000-0000-0000000000f1',array['06000000-0000-0000-0000-00000000000b'::uuid]);
    insert into p06_results values('other_vendor_signals',false,'no error raised');
  exception when sqlstate '42501' then insert into p06_results values('other_vendor_signals',true,sqlerrm);
  end;
end $p06$;
insert into p06_results select 'other_vendor_shortlist',coalesce((select count(*)=0 from public.project_shortlist_entries),false),null;
insert into p06_results select 'other_vendor_screening',coalesce((select count(*)=0 from public.screening_invitations),false),null;
insert into p06_results select 'other_vendor_requests',coalesce((select count(*)=0 from public.recruitment_requests),false),null;
select set_config('request.jwt.claims','{"sub":"06000000-0000-0000-0000-00000000000b","role":"authenticated","aal":"aal1"}',true);
select set_config('request.jwt.claim.sub','06000000-0000-0000-0000-00000000000b',true);
insert into p06_results select 'freelancer_no_shortlist',coalesce((select count(*)=0 from public.project_shortlist_entries),false),null;
insert into p06_results select 'freelancer_own_screening',coalesce((select count(*)=1 from public.screening_invitations),false),null;
do $p06$ begin
  begin update public.screening_invitations set questions='["changed question text"]'::jsonb where id='06000000-0000-0000-0000-0000000000d1';
    insert into p06_results values('freelancer_terms_immutable',false,'no error raised');
  exception when sqlstate '55000' then insert into p06_results values('freelancer_terms_immutable',true,sqlerrm);
  end;
end $p06$;
update public.screening_invitations set status='responded',answers='{"0":"Chest mount with stabilisation"}'::jsonb,responded_at=now()
 where id='06000000-0000-0000-0000-0000000000d1';
do $p06$ begin
  begin update public.screening_invitations set status='pending' where id='06000000-0000-0000-0000-0000000000d1';
    insert into p06_results values('no_reopen',false,'no error raised');
  exception when sqlstate '55000' then insert into p06_results values('no_reopen',true,sqlerrm);
  end;
end $p06$;
insert into public.freelancer_conflict_declarations(user_id,subject_type,organization_id,relationship)
 values('06000000-0000-0000-0000-00000000000b','organization','06000000-0000-0000-0000-0000000000b1','prior_contribution');
insert into p06_results select 'conflict_declared',coalesce((select count(*)=1 from public.freelancer_conflict_declarations),false),null;
reset role;

select ok(coalesce((select ok from p06_results where name='signals_persona'),false),'Signals expose the active persona of an eligible freelancer without exposing role assignment rows');
select ok(coalesce((select ok from p06_results where name='signals_member'),false),'A member of the recruiting Vendor organization is flagged as conflicted');
select ok(coalesce((select ok from p06_results where name='signals_creator'),false),'The project creator is flagged as conflicted');
select ok(coalesce((select ok from p06_results where name='ura_hidden'),false),'The Vendor cannot read another user''s role assignments directly');
select ok(coalesce((select ok from p06_results where name='shortlist_own'),false),'The Vendor can shortlist and read its own project shortlist');
select ok(coalesce((select ok from p06_results where name='qa_conflict_signal'),false),'A contributor shortlisted on the project is visible to the QA conflict check');
select ok(coalesce((select ok from p06_results where name='foreign_listing'),false),'A shortlist entry cannot reference another freelancer''s listing');
select ok(coalesce((select ok from p06_results where name='binding_screening'),false),'A screening invitation can never be binding');
select ok(coalesce((select ok from p06_results where name='request_open_rejected'),false),'Phase 06 recruitment requests cannot leave draft (open/offer states belong to Phase 07)');
select ok(coalesce((select ok from p06_results where name='request_draft'),false),'An authorized Vendor can create a draft recruitment request');
select ok(coalesce((select ok from p06_results where name='audit_out_of_phase'),false),'The discovery audit writer rejects actions outside Phase 06');
select ok(coalesce((select ok from p06_results where name='other_vendor_signals'),false),'Another Vendor cannot run discovery signals on a project it does not own');
select ok(coalesce((select ok from p06_results where name='other_vendor_shortlist'),false),'Another Vendor cannot read the shortlist');
select ok(coalesce((select ok from p06_results where name='other_vendor_screening'),false),'Another Vendor cannot read screening invitations');
select ok(coalesce((select ok from p06_results where name='other_vendor_requests'),false),'Another Vendor cannot read recruitment requests');
select ok(coalesce((select ok from p06_results where name='freelancer_no_shortlist'),false),'A freelancer cannot read Vendor shortlist scores or notes');
select ok(coalesce((select ok from p06_results where name='freelancer_own_screening'),false),'A freelancer can read their own screening invitation');
select ok(coalesce((select ok from p06_results where name='freelancer_terms_immutable'),false),'A freelancer cannot change screening invitation terms');
select ok(coalesce((select ok from p06_results where name='no_reopen'),false),'A responded screening invitation cannot be reopened');
select ok(coalesce((select ok from p06_results where name='conflict_declared'),false),'A freelancer can declare an organization conflict');
select is((select status from public.project_shortlist_entries where id='06000000-0000-0000-0000-0000000000e1'),'screening_responded',
  'A freelancer response advances the shortlist entry through the definer trigger only');

select * from finish();
rollback;
