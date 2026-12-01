-- Phase 17 compliance block: RLS and privileges, versioned retention policies with a statutory floor and owner approval,
-- legal holds (immutable, auditable release) protecting evidence and blocking erasure, data subject request lifecycle,
-- personal data export and erasure with documented retained records. Synthetic fixtures inside this transaction only.
begin;
create extension if not exists pgtap;
select plan(32);

select ok((select count(*)=8 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relrowsecurity
  and c.relname in ('retention_policies','retention_policy_versions','legal_holds','retention_runs','privacy_jurisdictions','data_subject_requests','dsr_events','dsr_exports')),
  'All Phase 17 compliance tables have RLS enabled');
select ok(not has_table_privilege('authenticated','public.data_subject_requests','SELECT') and not has_table_privilege('anon','public.legal_holds','SELECT')
  and not has_table_privilege('authenticated','public.dsr_exports','SELECT'),'Browser roles have no access to compliance tables');
select ok(not has_table_privilege('egvox_api','public.retention_policies','UPDATE') and not has_table_privilege('egvox_api','public.dsr_events','UPDATE')
  and not has_table_privilege('egvox_api','public.legal_holds','DELETE'),'Policies change only through the audited function; events and holds are not rewritten');
select ok(not has_function_privilege('authenticated','public.dsr_build_export(uuid)','EXECUTE') and not has_function_privilege('anon','public.compliance_run_retention(text)','EXECUTE')
  and has_function_privilege('egvox_worker','public.media_version_on_hold(uuid)','EXECUTE'),'Compliance helpers are server-only');
select is((select count(*)::int from public.retention_policies where review_status='owner_review_required'),8,'Seeded retention periods await owner/legal review');
select ok((select bool_and(retention_days>=minimum_days) from public.retention_policies) and (select action from public.retention_policies where category='financial_records')='retain',
  'Defaults respect statutory floors; financial records are retained');

insert into auth.users(id,email) values('17000000-0000-0000-0000-00000000000c','compliance@p17.test'),('17000000-0000-0000-0000-00000000000a','admin@p17.test'),
 ('17000000-0000-0000-0000-00000000000f','free@p17.test');
insert into public.user_role_assignments(user_id,role_id,organization_id,status) values('17000000-0000-0000-0000-00000000000c','compliance_officer',null,'active'),
 ('17000000-0000-0000-0000-00000000000a','super_admin',null,'active'),('17000000-0000-0000-0000-00000000000f','freelancer_contributor',null,'active');
create temp table p17(k text primary key, v text);
grant all on p17 to egvox_api;
create function pg_temp.as_user(u text) returns void language sql as $$
 select set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','aal','aal2',
   'amr',jsonb_build_array(jsonb_build_object('method','totp','timestamp',extract(epoch from now())::bigint::text)))::text,true) $$;

select pg_temp.as_user('17000000-0000-0000-0000-00000000000f');
select throws_ok($$select public.compliance_run_retention('dsr_exports')$$,'42501',null,'Retention sweeps need compliance authority');
select pg_temp.as_user('17000000-0000-0000-0000-00000000000c');
select throws_ok($$select public.compliance_set_retention('financial_records',30,'retain','Too short',false,'Shorten records')$$,'23514',null,
  'Retention cannot go below the statutory minimum');
select throws_ok($$select public.compliance_set_retention('rejected_media',60,'purge','Dispute window',true,'')$$,'23514',null,'Policy changes need a reason');
select lives_ok($$select public.compliance_set_retention('rejected_media',60,'purge','Extended dispute window',true,'Align with dispute timeline')$$,
  'Compliance changes a retention period with a reason');
select ok((select version=2 and review_status='owner_review_required' from public.retention_policies where category='rejected_media')
  and exists(select 1 from public.retention_policy_versions where category='rejected_media' and version=2 and event='changed'),'Changes are versioned and need re-approval');
select throws_ok($$select public.compliance_approve_retention('rejected_media','ok')$$,'42501',null,'Compliance officers cannot approve their own policy changes');
select pg_temp.as_user('17000000-0000-0000-0000-00000000000a');
select lives_ok($$select public.compliance_approve_retention('rejected_media','Owner approved after legal review')$$,'Super Admin records owner approval');
select throws_ok($$select public.compliance_run_retention('financial_records')$$,'23514',null,'Retained categories have no automated purge');
select ok((public.compliance_run_retention('dsr_exports')->>'evaluated') is not null,'A retention sweep runs for an automated category');
select ok(exists(select 1 from public.retention_runs where category='dsr_exports') and exists(select 1 from public.audit_events where action='compliance.retention.run'),
  'A retention sweep is logged and audited');
select throws_ok($$update public.retention_runs set scheduled=99$$,'55000',null,'Retention runs are append-only');

-- Legal holds
insert into public.legal_holds(id,subject_type,subject_id,reason,placed_by) values('17000000-0000-0000-0000-0000000000a1','user','17000000-0000-0000-0000-00000000000f',
 'Pending regulatory inquiry about footage','17000000-0000-0000-0000-00000000000c');
select ok(public.legal_hold_active('user','17000000-0000-0000-0000-00000000000f'),'Holds are active once placed');
select throws_ok($$update public.legal_holds set reason='Changed reason for the hold' where id='17000000-0000-0000-0000-0000000000a1'$$,'55000',null,'Hold terms are immutable');
select throws_ok($$delete from public.legal_holds$$,'55000',null,'Holds are kept for audit');

-- Evidence protection
insert into public.freelancer_profiles(user_id,public_handle,headline,biography,country_code,city,service_scope,profile_status)
 values('17000000-0000-0000-0000-00000000000f','p17-free','Phase 17 synthetic freelancer','Synthetic biography for isolated tests only.','ID','Jakarta','Synthetic scope','approved');
insert into public.rights_evidence_documents(id,freelancer_user_id,evidence_type,document_version,storage_path,original_filename,mime_type,size_bytes,checksum_sha256,
  document_status,revoked_at,uploaded_by) values('17000000-0000-0000-0000-0000000000d1','17000000-0000-0000-0000-00000000000f','consent',1,
  'evidence/17000000-0000-0000-0000-00000000000f/doc/v1/document.pdf','consent.pdf','application/pdf',100,repeat('a',64),'revoked',now(),'17000000-0000-0000-0000-00000000000f');
select throws_ok($$update public.rights_evidence_documents set purged_at=now() where id='17000000-0000-0000-0000-0000000000d1'$$,'55000',null,
  'Evidence of a held subject cannot be purged');

-- Data subject requests
insert into public.data_subject_requests(id,code,subject_user_id,request_type,jurisdiction,received_via,description,due_at,created_by)
 values('17000000-0000-0000-0000-0000000000e1','DSR-20261206-00000A','17000000-0000-0000-0000-00000000000f','deletion','ID_PDP','self_service',
 'Please delete my account and personal data.',now()+interval '3 days','17000000-0000-0000-0000-00000000000f');
select throws_ok($$update public.data_subject_requests set status='in_progress' where id='17000000-0000-0000-0000-0000000000e1'$$,'23514',null,
  'Identity is verified before processing');
update public.data_subject_requests set identity_verified_at=now(),identity_verified_by='17000000-0000-0000-0000-00000000000c',identity_method='authenticated_session',
 status='in_progress' where id='17000000-0000-0000-0000-0000000000e1';
select throws_ok($$update public.data_subject_requests set description='Changed description of the request' where id='17000000-0000-0000-0000-0000000000e1'$$,'55000',null,
  'The request record is immutable');
select pg_temp.as_user('17000000-0000-0000-0000-00000000000c');
select ok((public.dsr_build_export('17000000-0000-0000-0000-0000000000e1')->'profile') is not null
  and position('storage_path' in public.dsr_build_export('17000000-0000-0000-0000-0000000000e1')::text)=0,'Exports contain the subject''s data without storage keys');
select ok(jsonb_array_length(public.dsr_erasure_assessment('17000000-0000-0000-0000-0000000000e1')->'blocking')=1,'An active legal hold blocks erasure');
select throws_ok($$select public.dsr_apply_erasure('17000000-0000-0000-0000-0000000000e1')$$,'23514',null,'Erasure refuses while a hold is active');
update public.legal_holds set status='released',released_by='17000000-0000-0000-0000-00000000000c',released_at=now(),release_reason='Inquiry closed without findings'
 where id='17000000-0000-0000-0000-0000000000a1';
select lives_ok($$select public.dsr_apply_erasure('17000000-0000-0000-0000-0000000000e1')$$,'Erasure applies once obligations are cleared');
select ok((select display_name='Deleted user' and status='deleted' from public.profiles where id='17000000-0000-0000-0000-00000000000f')
  and (select profile_status='archived' from public.freelancer_profiles where user_id='17000000-0000-0000-0000-00000000000f'),'The profile and public presence are de-identified');
select throws_ok($$update public.data_subject_requests set status='fulfilled',closed_at=now() where id='17000000-0000-0000-0000-0000000000e1'$$,'23514',null,
  'Closing needs an outcome summary');
select throws_ok($$update public.data_subject_requests set status='partially_fulfilled',closed_at=now(),
  outcome_summary='Account de-identified; nothing retained.' where id='17000000-0000-0000-0000-0000000000e1'$$,'23514',null,
  'Partial fulfilment must document the retained-record exceptions');
select lives_ok($$update public.data_subject_requests set status='fulfilled',closed_at=now(),
  outcome_summary='Account de-identified; no records needed to be retained.' where id='17000000-0000-0000-0000-0000000000e1'$$,'The request is fulfilled');
select throws_ok($$update public.data_subject_requests set assigned_to='17000000-0000-0000-0000-00000000000c' where id='17000000-0000-0000-0000-0000000000e1'$$,'55000',null,
  'Closed requests are final');
select * from finish();
rollback;
