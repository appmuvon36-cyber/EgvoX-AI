-- Phase 09 private media: privacy of the bucket, RLS, immutability, lifecycle guard and privileges.
-- Synthetic fixtures inside this transaction only; rolled back. Never run against hosted data.
begin;
create extension if not exists pgtap;
select plan(16);

select ok(exists(select 1 from storage.buckets where id='media-raw-private' and not public and file_size_limit=5368709120),
  'Raw media bucket exists and is private');
select ok((select count(*)=7 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relrowsecurity
  and c.relname in ('media_upload_sessions','media_files','media_file_versions','media_validation_results','media_access_grants',
  'media_access_events','media_processing_jobs')),'All Phase 09 tables have RLS enabled');
select ok(not has_table_privilege('authenticated','public.media_file_versions','SELECT') and not has_table_privilege('anon','public.media_files','SELECT')
  and not has_table_privilege('authenticated','public.media_upload_sessions','INSERT') and not has_table_privilege('anon','public.media_access_events','SELECT'),
  'Browser roles have no access to media tables');
select ok(not has_table_privilege('egvox_api','public.media_file_versions','DELETE') and not has_table_privilege('egvox_api','public.media_access_events','UPDATE')
  and not has_table_privilege('egvox_worker','public.media_file_versions','DELETE'),'No role can delete media versions or rewrite access events');
select ok(not has_function_privilege('authenticated','public.media_file_visible(uuid)','EXECUTE'),'Visibility helper is not executable by browser roles');
select ok(exists(select 1 from pg_constraint where conrelid='public.media_file_versions'::regclass and pg_get_constraintdef(oid) like '%scan_result%clean%'),
  'Review and acceptance require a verified checksum and clean scan');
select ok(exists(select 1 from pg_policies where tablename='media_upload_sessions' and policyname='media_sessions_insert'
  and with_check like '%funding_confirmed%'),'Upload sessions open only for funded Work Orders');

-- Fixture: a version row inserted directly (no Work Order chain is needed for the guard checks).
insert into auth.users(id,email) values('09000000-0000-0000-0000-00000000000a','f@p09.test');
insert into public.organizations(id,kind,legal_name,country_code,registration_identifier,business_email,industry,contact_person,authorized_representative,
  business_purpose,terms_accepted_at,terms_version,verification_status,catalog_publishing_enabled,created_by) values
 ('09000000-0000-0000-0000-0000000000a1','vendor','P09 Vendor','ID','P09-A','a@p09.test','data','A','A','c',now(),'v1','approved',true,'09000000-0000-0000-0000-00000000000a');
-- Isolated fixture: drop the Work Order FKs inside this rolled-back transaction instead of building the Phase 07 chain.
alter table public.media_upload_sessions drop constraint media_upload_sessions_work_order_id_fkey;
alter table public.media_files drop constraint media_files_work_order_id_fkey;
insert into public.media_upload_sessions(id,work_order_id,uploader_user_id,original_filename,declared_mime,declared_size_bytes,declared_sha256,object_key,
  idempotency_key_hash,expires_at) values('09000000-0000-0000-0000-0000000000c1','09000000-0000-0000-0000-0000000000d1','09000000-0000-0000-0000-00000000000a',
  'clip.mp4','video/mp4',100,repeat('a',64),'wo/09000000-0000-0000-0000-0000000000d1/09000000-0000-0000-0000-00000000000a/09000000-0000-0000-0000-0000000000c1.mp4',
  repeat('b',64),now()+interval '1 hour');
insert into public.media_files(id,work_order_id,organization_id,freelancer_user_id,title) values('09000000-0000-0000-0000-0000000000f1',
  '09000000-0000-0000-0000-0000000000d1','09000000-0000-0000-0000-0000000000a1','09000000-0000-0000-0000-00000000000a','clip');
insert into public.media_file_versions(id,media_file_id,version,upload_session_id,bucket,object_key,original_filename,size_bytes,declared_sha256,uploaded_by,status)
 values('09000000-0000-0000-0000-0000000000e1','09000000-0000-0000-0000-0000000000f1',1,'09000000-0000-0000-0000-0000000000c1','media-raw-private',
  'wo/09000000-0000-0000-0000-0000000000d1/09000000-0000-0000-0000-00000000000a/09000000-0000-0000-0000-0000000000c1.mp4','clip.mp4',100,repeat('a',64),
  '09000000-0000-0000-0000-00000000000a','quarantined');

select throws_ok($$update public.media_file_versions set object_key='other' where id='09000000-0000-0000-0000-0000000000e1'$$,'55000',null,'Object key is immutable');
select throws_ok($$delete from public.media_file_versions where id='09000000-0000-0000-0000-0000000000e1'$$,'55000',null,'Media versions cannot be deleted');
select throws_ok($$update public.media_file_versions set status='accepted' where id='09000000-0000-0000-0000-0000000000e1'$$,'23514',null,
  'Quarantined media cannot jump to accepted');
select throws_ok($$update public.media_file_versions set status='technical_validation' where id='09000000-0000-0000-0000-0000000000e1';
  update public.media_file_versions set status='human_review' where id='09000000-0000-0000-0000-0000000000e1'$$,'23514',null,
  'Human review requires verified checksum and clean scan');
select lives_ok($$update public.media_file_versions set status='technical_validation' where id='09000000-0000-0000-0000-0000000000e1';
  update public.media_file_versions set status='human_review',sha256=repeat('a',64),scan_result='clean' where id='09000000-0000-0000-0000-0000000000e1'$$,
  'Validated media enters human review');
select throws_ok($$update public.media_file_versions set sha256=repeat('c',64) where id='09000000-0000-0000-0000-0000000000e1'$$,'55000',null,
  'Recorded checksum cannot be rewritten');
insert into public.media_access_events(version_id,actor_user_id,action) values('09000000-0000-0000-0000-0000000000e1','09000000-0000-0000-0000-00000000000a','download_authorized');
select throws_ok($$update public.media_access_events set action='purged'$$,'55000',null,'Access events are append-only');
select throws_ok($$insert into public.media_access_grants(version_id,grantee_user_id,purpose,reason,granted_by,expires_at)
  values('09000000-0000-0000-0000-0000000000e1','09000000-0000-0000-0000-00000000000a','vendor_review','too long grant','09000000-0000-0000-0000-00000000000a',now()+interval '60 days')$$,
  '23514',null,'Access grants expire within 30 days');
select throws_ok($$insert into public.media_upload_sessions(work_order_id,uploader_user_id,original_filename,declared_mime,declared_size_bytes,declared_sha256,object_key,
  idempotency_key_hash,expires_at) values('09000000-0000-0000-0000-0000000000d1','09000000-0000-0000-0000-00000000000a','evil.exe','application/x-msdownload',10,
  repeat('a',64),'x',repeat('d',64),now()+interval '1 hour')$$,'23514',null,'Only allowlisted video MIME types and safe object keys are accepted');

select * from finish();
rollback;
