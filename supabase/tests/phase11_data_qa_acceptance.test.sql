-- Phase 11 Data QA & Acceptance: RLS and privileges, reviewer independence, reason-coded decisions, revision limits,
-- finalization rules, immutable evidence, balanced acceptance records and the dispute lifecycle.
-- Synthetic fixtures inside this transaction only; rolled back.
begin;
create extension if not exists pgtap;
select plan(22);

select ok((select count(*)=10 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relrowsecurity
  and c.relname in ('qa_reason_codes','qa_reviews','qa_review_items','qa_assignments','qa_decisions','acceptance_records','disputes',
  'dispute_items','dispute_events','qa_audit_events')),'All Phase 11 tables have RLS enabled');
select ok(not has_table_privilege('authenticated','public.qa_reviews','SELECT') and not has_table_privilege('anon','public.acceptance_records','SELECT')
  and not has_table_privilege('authenticated','public.disputes','INSERT'),'Browser roles have no access to QA tables');
select ok(not has_function_privilege('authenticated','public.qa_review_visible(uuid)','EXECUTE')
  and not has_function_privilege('anon','public.qa_apply_dispute_outcome(uuid)','EXECUTE')
  and has_function_privilege('egvox_api','public.qa_dispute_visible(uuid)','EXECUTE'),'QA helpers are server-only');
select ok(not has_table_privilege('egvox_api','public.qa_decisions','UPDATE') and not has_table_privilege('egvox_api','public.qa_decisions','DELETE'),
  'The API role cannot rewrite decisions');
select ok((select count(*)>=20 from public.qa_reason_codes where status='active'),'Standard QA reason codes exist');
select throws_ok($$insert into public.qa_reason_codes(code,layer,label_en,label_id,decisions) values('p11_bad','content','Bad code','Kode buruk','{accepted}')$$,
  '23514',null,'Reason codes apply only to rework or rejection');

-- Fixture chain (FKs to the Phase 07–10 chain dropped inside this rolled-back transaction).
insert into auth.users(id,email) values('11000000-0000-0000-0000-00000000000c','c@p11.test'),('11000000-0000-0000-0000-00000000000e','r@p11.test'),
 ('11000000-0000-0000-0000-00000000000f','v@p11.test');
insert into public.user_role_assignments(user_id,role_id,organization_id,status) values('11000000-0000-0000-0000-00000000000e','qa_reviewer',null,'active');
alter table public.media_files drop constraint media_files_work_order_id_fkey;
alter table public.media_files drop constraint media_files_organization_id_fkey;
alter table public.media_file_versions drop constraint media_file_versions_upload_session_id_fkey;
alter table public.qa_reviews drop constraint qa_reviews_work_order_id_fkey;
alter table public.qa_reviews drop constraint qa_reviews_organization_id_fkey;
alter table public.qa_reviews drop constraint qa_reviews_milestone_id_fkey;
alter table public.qa_reviews drop constraint qa_reviews_spec_version_id_fkey;
alter table public.qa_reviews drop constraint qa_reviews_work_order_id_binding_version_fkey;
alter table public.qa_decisions drop constraint qa_decisions_spec_version_id_fkey;
insert into public.media_files(id,work_order_id,organization_id,freelancer_user_id,title,current_version) values
 ('11000000-0000-0000-0000-0000000000f1','11000000-0000-0000-0000-0000000000a1','11000000-0000-0000-0000-0000000000b1',
  '11000000-0000-0000-0000-00000000000c','clip-1',1);
insert into public.media_file_versions(id,media_file_id,version,upload_session_id,bucket,object_key,original_filename,size_bytes,declared_sha256,sha256,
  scan_result,status,uploaded_by) values
 ('11000000-0000-0000-0000-0000000000d1','11000000-0000-0000-0000-0000000000f1',1,'11000000-0000-0000-0000-0000000000e1','media-raw-private',
  'wo/p11/1.mp4','clip-1.mp4',100,repeat('a',64),repeat('a',64),'clean','human_review','11000000-0000-0000-0000-00000000000c');
insert into public.qa_reviews(id,work_order_id,work_order_code,organization_id,contributor_user_id,milestone_id,milestone_sequence,terms_version,binding_version,
  spec_version_id,revision_limit,review_due_at) values
 ('11000000-0000-0000-0000-0000000000c1','11000000-0000-0000-0000-0000000000a1','WO-20261201-AAAAAAAA','11000000-0000-0000-0000-0000000000b1',
  '11000000-0000-0000-0000-00000000000c','11000000-0000-0000-0000-000000000011',1,1,1,'11000000-0000-0000-0000-000000000021',1,now()+interval '2 days');
insert into public.qa_review_items(id,review_id,media_file_id,version_id,technical_outcome,technical_results) values
 ('11000000-0000-0000-0000-0000000000c2','11000000-0000-0000-0000-0000000000c1','11000000-0000-0000-0000-0000000000f1',
  '11000000-0000-0000-0000-0000000000d1','pass','[]');
select throws_ok($$insert into public.qa_review_items(review_id,media_file_id,version_id,technical_outcome,technical_results) values
 ('11000000-0000-0000-0000-0000000000c1','11000000-0000-0000-0000-0000000000f1','11000000-0000-0000-0000-0000000000d1','pass','[]')$$,
  '23505',null,'A file version is reviewed in only one active batch');

select throws_ok($$insert into public.qa_assignments(review_id,reviewer_user_id,reviewer_type,status,assigned_by) values
 ('11000000-0000-0000-0000-0000000000c1','11000000-0000-0000-0000-00000000000c','platform_qa','assigned','11000000-0000-0000-0000-00000000000c')$$,
  '42501',null,'Contributors cannot review their own submissions');
select throws_ok($$insert into public.qa_assignments(review_id,reviewer_user_id,reviewer_type,status,assigned_by) values
 ('11000000-0000-0000-0000-0000000000c1','11000000-0000-0000-0000-00000000000f','platform_qa','assigned','11000000-0000-0000-0000-00000000000f')$$,
  '42501',null,'Platform QA assignments need a QA review role');
select throws_ok($$insert into public.qa_assignments(review_id,reviewer_user_id,reviewer_type,status,assigned_by) values
 ('11000000-0000-0000-0000-0000000000c1','11000000-0000-0000-0000-00000000000f','vendor_reviewer','assigned','11000000-0000-0000-0000-00000000000f')$$,
  '42501',null,'Vendor reviewers must be members of the recruiting organization');
insert into public.qa_assignments(id,review_id,reviewer_user_id,reviewer_type,status,assigned_by) values
 ('11000000-0000-0000-0000-0000000000a9','11000000-0000-0000-0000-0000000000c1','11000000-0000-0000-0000-00000000000e','platform_qa','assigned',
  '11000000-0000-0000-0000-00000000000e');

select throws_ok($$update public.qa_reviews set status='in_review' where id='11000000-0000-0000-0000-0000000000c1';
  update public.qa_reviews set status='finalized',finalized_at=now(),finalized_by='11000000-0000-0000-0000-00000000000e'
  where id='11000000-0000-0000-0000-0000000000c1'$$,'23514',null,'A batch with pending items cannot be finalized');
select throws_ok($$insert into public.qa_decisions(review_id,item_id,assignment_id,reviewer_user_id,decision,criteria_results,spec_version_id,media_version_id)
 values('11000000-0000-0000-0000-0000000000c1','11000000-0000-0000-0000-0000000000c2','11000000-0000-0000-0000-0000000000a9',
  '11000000-0000-0000-0000-00000000000e','rejected','[]','11000000-0000-0000-0000-000000000021','11000000-0000-0000-0000-0000000000d1')$$,
  '23514',null,'Rejection without a reason code and evidence is refused');
select throws_ok($$insert into public.qa_decisions(review_id,item_id,assignment_id,reviewer_user_id,decision,reason_codes,notes,criteria_results,spec_version_id,media_version_id)
 values('11000000-0000-0000-0000-0000000000c1','11000000-0000-0000-0000-0000000000c2','11000000-0000-0000-0000-0000000000a9',
  '11000000-0000-0000-0000-00000000000e','rework','{duplicate_submission}','Duplicate of clip 3 at 00:12','[]','11000000-0000-0000-0000-000000000021',
  '11000000-0000-0000-0000-0000000000d1')$$,'23514',null,'Reason codes must be allowed for the decision');
insert into public.qa_decisions(review_id,item_id,assignment_id,reviewer_user_id,decision,reason_codes,notes,criteria_results,spec_version_id,media_version_id)
 values('11000000-0000-0000-0000-0000000000c1','11000000-0000-0000-0000-0000000000c2','11000000-0000-0000-0000-0000000000a9',
  '11000000-0000-0000-0000-00000000000e','rework','{activity_incomplete}','Shelf restock sequence stops at 00:41','[]',
  '11000000-0000-0000-0000-000000000021','11000000-0000-0000-0000-0000000000d1');
select ok((select status='rework' from public.qa_review_items where id='11000000-0000-0000-0000-0000000000c2')
  and (select status='rework_required' from public.media_file_versions where id='11000000-0000-0000-0000-0000000000d1')
  and (select revision_number=1 from public.qa_decisions where item_id='11000000-0000-0000-0000-0000000000c2'),
  'A decision updates the item, the media version and the revision count');
select throws_ok($$update public.qa_decisions set notes='changed'$$,'55000',null,'Decisions are immutable');
update public.qa_reviews set status='finalized',finalized_at=now(),finalized_by='11000000-0000-0000-0000-00000000000e' where id='11000000-0000-0000-0000-0000000000c1';
select throws_ok($$update public.qa_reviews set status='in_review',finalized_at=null,finalized_by=null where id='11000000-0000-0000-0000-0000000000c1'$$,
  '55000',null,'Finalized batches are immutable');

-- Replacement version re-enters QA; the revision limit (1) blocks a second rework request.
insert into public.media_file_versions(id,media_file_id,version,upload_session_id,bucket,object_key,original_filename,size_bytes,declared_sha256,sha256,
  scan_result,status,uploaded_by) values
 ('11000000-0000-0000-0000-0000000000d2','11000000-0000-0000-0000-0000000000f1',2,'11000000-0000-0000-0000-0000000000e2','media-raw-private',
  'wo/p11/2.mp4','clip-1.mp4',100,repeat('b',64),repeat('b',64),'clean','human_review','11000000-0000-0000-0000-00000000000c');
update public.media_files set current_version=2 where id='11000000-0000-0000-0000-0000000000f1';
insert into public.qa_reviews(id,work_order_id,work_order_code,organization_id,contributor_user_id,milestone_id,milestone_sequence,terms_version,binding_version,
  spec_version_id,revision_limit,review_due_at) values
 ('11000000-0000-0000-0000-0000000000c3','11000000-0000-0000-0000-0000000000a1','WO-20261201-AAAAAAAA','11000000-0000-0000-0000-0000000000b1',
  '11000000-0000-0000-0000-00000000000c','11000000-0000-0000-0000-000000000011',1,1,1,'11000000-0000-0000-0000-000000000021',1,now()+interval '2 days');
insert into public.qa_review_items(id,review_id,media_file_id,version_id,technical_outcome,technical_results) values
 ('11000000-0000-0000-0000-0000000000c4','11000000-0000-0000-0000-0000000000c3','11000000-0000-0000-0000-0000000000f1',
  '11000000-0000-0000-0000-0000000000d2','fail','[{"field":"fps","outcome":"fail"}]');
insert into public.qa_assignments(id,review_id,reviewer_user_id,reviewer_type,status,assigned_by) values
 ('11000000-0000-0000-0000-0000000000aa','11000000-0000-0000-0000-0000000000c3','11000000-0000-0000-0000-00000000000e','platform_qa','assigned',
  '11000000-0000-0000-0000-00000000000e');
select throws_ok($$insert into public.qa_decisions(review_id,item_id,assignment_id,reviewer_user_id,decision,reason_codes,notes,criteria_results,spec_version_id,media_version_id)
 values('11000000-0000-0000-0000-0000000000c3','11000000-0000-0000-0000-0000000000c4','11000000-0000-0000-0000-0000000000aa',
  '11000000-0000-0000-0000-00000000000e','rework','{activity_incomplete}','Still incomplete at 00:40','[]','11000000-0000-0000-0000-000000000021',
  '11000000-0000-0000-0000-0000000000d2')$$,'23514',null,'The Work Order revision limit stops unlimited rework');
select throws_ok($$insert into public.qa_decisions(review_id,item_id,assignment_id,reviewer_user_id,decision,criteria_results,spec_version_id,media_version_id)
 values('11000000-0000-0000-0000-0000000000c3','11000000-0000-0000-0000-0000000000c4','11000000-0000-0000-0000-0000000000aa',
  '11000000-0000-0000-0000-00000000000e','accepted','[]','11000000-0000-0000-0000-000000000021','11000000-0000-0000-0000-0000000000d2')$$,
  '23514',null,'Accepting a technically failed item needs a documented tolerance');

-- Acceptance records mirror the fee waterfall and are immutable.
alter table public.acceptance_records drop constraint acceptance_records_work_order_id_fkey;
alter table public.acceptance_records drop constraint acceptance_records_organization_id_fkey;
alter table public.acceptance_records drop constraint acceptance_records_milestone_id_fkey;
select throws_ok($$insert into public.acceptance_records(kind,review_id,work_order_id,organization_id,contributor_user_id,milestone_id,milestone_sequence,price_basis,direction,
  currency,gross_minor,platform_fee_minor,platform_fee_payer,recruiter_minor,net_minor,payment_status,evidence,evidence_sha256,created_by)
 values('batch_acceptance','11000000-0000-0000-0000-0000000000c1','11000000-0000-0000-0000-0000000000a1','11000000-0000-0000-0000-0000000000b1',
  '11000000-0000-0000-0000-00000000000c','11000000-0000-0000-0000-000000000011',1,'clip','release','USD',1000,100,'freelancer',1000,1000,
  'release_blocked','{}',repeat('c',64),'11000000-0000-0000-0000-00000000000e')$$,'23514',null,'Acceptance amounts must balance with the fee snapshot');
insert into public.acceptance_records(id,kind,review_id,work_order_id,organization_id,contributor_user_id,milestone_id,milestone_sequence,price_basis,direction,
  currency,gross_minor,platform_fee_minor,platform_fee_payer,recruiter_minor,net_minor,payment_status,evidence,evidence_sha256,created_by)
 values('11000000-0000-0000-0000-0000000000b9','batch_acceptance','11000000-0000-0000-0000-0000000000c1','11000000-0000-0000-0000-0000000000a1',
  '11000000-0000-0000-0000-0000000000b1','11000000-0000-0000-0000-00000000000c','11000000-0000-0000-0000-000000000011',1,'clip','release','USD',
  1000,100,'freelancer',1000,900,'release_blocked','{}',repeat('c',64),'11000000-0000-0000-0000-00000000000e');
select throws_ok($$update public.acceptance_records set gross_minor=2000,recruiter_minor=2000,net_minor=1900 where id='11000000-0000-0000-0000-0000000000b9'$$,
  '55000',null,'Acceptance evidence cannot be rewritten');

-- Disputes: one appeal only.
alter table public.disputes drop constraint disputes_work_order_id_fkey;
alter table public.disputes drop constraint disputes_organization_id_fkey;
insert into public.disputes(id,work_order_id,review_id,organization_id,contributor_user_id,opened_by,opener_role,category,claim) values
 ('11000000-0000-0000-0000-0000000000dd','11000000-0000-0000-0000-0000000000a1','11000000-0000-0000-0000-0000000000c1',
  '11000000-0000-0000-0000-0000000000b1','11000000-0000-0000-0000-00000000000c','11000000-0000-0000-0000-00000000000c','contributor','rework_request',
  'The activity sequence is complete; the restock ends at 00:58.');
select throws_ok($$update public.disputes set status='resolved',resolution='accepted_by_parties',resolved_at=now() where id='11000000-0000-0000-0000-0000000000dd'$$,
  '23514',null,'Disputes follow the PRD lifecycle');
update public.disputes set status='under_review',assigned_to='11000000-0000-0000-0000-00000000000e' where id='11000000-0000-0000-0000-0000000000dd';
update public.disputes set status='decision_proposed',decision_outcome='upheld',decision_rationale='Sequence incomplete per the SOP step 4 at 00:41.',
  decided_by='11000000-0000-0000-0000-00000000000e',decided_at=now() where id='11000000-0000-0000-0000-0000000000dd';
update public.disputes set status='appealed' where id='11000000-0000-0000-0000-0000000000dd';
update public.disputes set status='under_review' where id='11000000-0000-0000-0000-0000000000dd';
update public.disputes set status='decision_proposed' where id='11000000-0000-0000-0000-0000000000dd';
select throws_ok($$update public.disputes set status='appealed' where id='11000000-0000-0000-0000-0000000000dd'$$,'23514',null,
  'A dispute can be appealed only once');

select * from finish();
rollback;
