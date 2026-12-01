-- Phase 12 annotation workspace: RLS and privileges, service type activation rule, immutable schema versions, source media
-- rule, task lifecycle and workforce guard, balanced annotator acceptances. Synthetic fixtures inside this transaction only.
begin;
create extension if not exists pgtap;
select plan(13);

select ok((select count(*)=12 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relrowsecurity
  and c.relname in ('annotation_service_types','annotation_reason_codes','annotation_schemas','annotation_schema_versions','annotation_projects',
  'annotation_tasks','annotation_drafts','annotation_submissions','annotation_reviews','annotation_acceptances','annotation_exports','annotation_events')),
  'All Phase 12 tables have RLS enabled');
select ok(not has_table_privilege('authenticated','public.annotation_tasks','SELECT') and not has_table_privilege('anon','public.annotation_submissions','SELECT')
  and not has_table_privilege('authenticated','public.annotation_acceptances','INSERT'),'Browser roles have no access to annotation tables');
select ok(not has_function_privilege('authenticated','public.annotation_task_visible(uuid)','EXECUTE')
  and not has_function_privilege('anon','public.annotation_work_order_context(uuid)','EXECUTE')
  and has_function_privilege('egvox_api','public.annotation_project_visible(uuid)','EXECUTE'),'Annotation helpers are server-only');
select ok(not has_table_privilege('egvox_api','public.annotation_submissions','UPDATE') and not has_table_privilege('egvox_api','public.annotation_reviews','UPDATE'),
  'The API role cannot rewrite submissions or reviews');
select ok((select count(*)=9 from public.annotation_service_types where active) and not (select active from public.annotation_service_types where code='human_hand_pose'),
  'PRD 8.1 types are seeded; only types with workspace tools are active');
select throws_ok($$update public.annotation_service_types set active=true where code='human_hand_pose'$$,'23514',null,
  'Types without a workspace tool cannot be activated');

insert into auth.users(id,email) values('12000000-0000-0000-0000-00000000000a','v@p12.test'),('12000000-0000-0000-0000-00000000000c','c@p12.test');
alter table public.annotation_schemas drop constraint annotation_schemas_project_id_organization_id_fkey;
alter table public.annotation_projects drop constraint annotation_projects_project_id_organization_id_fkey;
insert into public.annotation_schemas(id,organization_id,project_id,name,service_type,created_by) values
 ('12000000-0000-0000-0000-0000000000a1','12000000-0000-0000-0000-0000000000b1','12000000-0000-0000-0000-0000000000b2','P12 schema',
  'action_recognition','12000000-0000-0000-0000-00000000000a');
insert into public.annotation_schema_versions(id,schema_id,version,definition,definition_sha256,created_by) values
 ('12000000-0000-0000-0000-0000000000a2','12000000-0000-0000-0000-0000000000a1',1,'{"labels":[{"key":"pick"}]}',repeat('a',64),'12000000-0000-0000-0000-00000000000a');
select throws_ok($$update public.annotation_schema_versions set definition='{}'$$,'55000',null,'Schema versions are immutable');
insert into public.annotation_projects(id,organization_id,project_id,title,service_type,schema_id,revision_limit,review_sla_hours,created_by) values
 ('12000000-0000-0000-0000-0000000000a3','12000000-0000-0000-0000-0000000000b1','12000000-0000-0000-0000-0000000000b2','P12 project','action_recognition',
  '12000000-0000-0000-0000-0000000000a1',1,48,'12000000-0000-0000-0000-00000000000a');

-- Source media chain (Phase 07/09 foreign keys dropped inside this rolled-back transaction).
alter table public.work_orders drop constraint work_orders_agreement_id_fkey;
alter table public.work_orders drop constraint work_orders_offer_id_fkey;
alter table public.work_orders drop constraint work_orders_organization_id_fkey;
alter table public.work_orders drop constraint work_orders_project_id_fkey;
alter table public.media_files drop constraint media_files_organization_id_fkey;
alter table public.media_file_versions drop constraint media_file_versions_upload_session_id_fkey;
insert into public.work_orders(id,code,agreement_id,offer_id,organization_id,project_id,freelancer_user_id,status,currency) values
 ('12000000-0000-0000-0000-0000000000c1','WO-20261201-12121212','12000000-0000-0000-0000-0000000000c2','12000000-0000-0000-0000-0000000000c3',
  '12000000-0000-0000-0000-0000000000b1','12000000-0000-0000-0000-0000000000b2','12000000-0000-0000-0000-00000000000c','active','USD');
insert into public.media_files(id,work_order_id,organization_id,freelancer_user_id,title,current_version) values
 ('12000000-0000-0000-0000-0000000000d1','12000000-0000-0000-0000-0000000000c1','12000000-0000-0000-0000-0000000000b1','12000000-0000-0000-0000-00000000000c','clip',1);
insert into public.media_file_versions(id,media_file_id,version,upload_session_id,bucket,object_key,original_filename,size_bytes,declared_sha256,sha256,
  scan_result,status,uploaded_by,duration_ms) values
 ('12000000-0000-0000-0000-0000000000d2','12000000-0000-0000-0000-0000000000d1',1,'12000000-0000-0000-0000-0000000000d3','media-raw-private','wo/p12/1.mp4',
  'clip.mp4',100,repeat('b',64),repeat('b',64),'clean','human_review','12000000-0000-0000-0000-00000000000c',60000);
select throws_ok($$insert into public.annotation_tasks(annotation_project_id,organization_id,project_id,schema_version_id,media_file_id,media_version_id,
  start_ms,end_ms,status,revision_limit,created_by) values('12000000-0000-0000-0000-0000000000a3','12000000-0000-0000-0000-0000000000b1',
  '12000000-0000-0000-0000-0000000000b2','12000000-0000-0000-0000-0000000000a2','12000000-0000-0000-0000-0000000000d1','12000000-0000-0000-0000-0000000000d2',
  0,30000,'ready',1,'12000000-0000-0000-0000-00000000000a')$$,'23514',null,'Only QA-accepted media can be annotated');
update public.media_file_versions set status='accepted' where id='12000000-0000-0000-0000-0000000000d2';
select throws_ok($$insert into public.annotation_tasks(annotation_project_id,organization_id,project_id,schema_version_id,media_file_id,media_version_id,
  start_ms,end_ms,status,revision_limit,created_by) values('12000000-0000-0000-0000-0000000000a3','12000000-0000-0000-0000-0000000000b1',
  '12000000-0000-0000-0000-0000000000b2','12000000-0000-0000-0000-0000000000a2','12000000-0000-0000-0000-0000000000d1','12000000-0000-0000-0000-0000000000d2',
  0,90000,'ready',1,'12000000-0000-0000-0000-00000000000a')$$,'23514',null,'Task ranges cannot exceed the media duration');
insert into public.annotation_tasks(id,annotation_project_id,organization_id,project_id,schema_version_id,media_file_id,media_version_id,
  start_ms,end_ms,status,revision_limit,created_by) values('12000000-0000-0000-0000-0000000000e1','12000000-0000-0000-0000-0000000000a3',
  '12000000-0000-0000-0000-0000000000b1','12000000-0000-0000-0000-0000000000b2','12000000-0000-0000-0000-0000000000a2','12000000-0000-0000-0000-0000000000d1',
  '12000000-0000-0000-0000-0000000000d2',0,30000,'ready',1,'12000000-0000-0000-0000-00000000000a');
select throws_ok($$update public.annotation_tasks set status='finalized' where id='12000000-0000-0000-0000-0000000000e1'$$,'23514',null,
  'Tasks follow the PRD 8.3 lifecycle');
select throws_ok($$update public.annotation_tasks set status='assigned',annotator_user_id='12000000-0000-0000-0000-00000000000c',
  annotator_work_order_id='12000000-0000-0000-0000-0000000000c1',milestone_sequence=1 where id='12000000-0000-0000-0000-0000000000e1'$$,'42501',null,
  'Annotators need a funded annotator Work Order');
select throws_ok($$update public.annotation_tasks set start_ms=1000 where id='12000000-0000-0000-0000-0000000000e1'$$,'55000',null,
  'Task source media and time range are immutable');

alter table public.annotation_acceptances drop constraint annotation_acceptances_annotator_work_order_id_fkey;
alter table public.annotation_acceptances drop constraint annotation_acceptances_organization_id_fkey;
alter table public.annotation_acceptances drop constraint annotation_acceptances_submission_id_fkey;
select throws_ok($$insert into public.annotation_acceptances(task_id,submission_id,annotator_work_order_id,organization_id,annotator_user_id,milestone_sequence,
  price_basis,direction,currency,gross_minor,platform_fee_minor,platform_fee_payer,recruiter_minor,net_minor,payment_status,evidence,evidence_sha256,created_by)
  values('12000000-0000-0000-0000-0000000000e1','12000000-0000-0000-0000-0000000000f1','12000000-0000-0000-0000-0000000000c1','12000000-0000-0000-0000-0000000000b1',
  '12000000-0000-0000-0000-00000000000c',1,'task','release','USD',1000,100,'freelancer',1000,1000,'release_blocked','{}',repeat('c',64),
  '12000000-0000-0000-0000-00000000000a')$$,'23514',null,'Annotator payouts must balance with the fee snapshot');

select * from finish();
rollback;
