-- Phase 13 dataset packaging & delivery: RLS and privileges, rights gate (QA-accepted media, evidence, independent review,
-- immutable facts), package inventory and license consistency, manifests before validation, immutable validated
-- packages, delivery marks media delivered, grants for members only, acceptance blocked after rights revocation.
-- Synthetic fixtures inside this transaction only.
begin;
create extension if not exists pgtap;
select plan(21);

select ok((select count(*)=7 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relrowsecurity
  and c.relname in ('media_rights_declarations','dataset_packages','dataset_package_files','dataset_manifests','package_acceptances','delivery_grants','delivery_events')),
  'All Phase 13 tables have RLS enabled');
select ok(not has_table_privilege('authenticated','public.dataset_packages','SELECT') and not has_table_privilege('anon','public.media_rights_declarations','SELECT')
  and not has_table_privilege('authenticated','public.delivery_grants','INSERT'),'Browser roles have no access to delivery tables');
select ok(not has_function_privilege('authenticated','public.dataset_package_visible(uuid)','EXECUTE')
  and not has_function_privilege('anon','public.rights_declaration_context(uuid)','EXECUTE')
  and not has_function_privilege('authenticated','public.rights_revocation_impact(uuid)','EXECUTE')
  and has_function_privilege('egvox_api','public.dataset_package_visible(uuid)','EXECUTE'),'Delivery helpers are server-only');
select ok(not has_table_privilege('egvox_api','public.dataset_manifests','UPDATE') and not has_table_privilege('egvox_api','public.package_acceptances','UPDATE')
  and not has_table_privilege('egvox_api','public.dataset_packages','DELETE'),'The API role cannot rewrite manifests, acceptances or packages');

insert into auth.users(id,email) values('13000000-0000-0000-0000-00000000000a','v@p13.test'),('13000000-0000-0000-0000-00000000000c','c@p13.test'),
 ('13000000-0000-0000-0000-00000000000e','r@p13.test');
insert into public.user_role_assignments(user_id,role_id,organization_id,status) values('13000000-0000-0000-0000-00000000000e','compliance_officer',null,'active');

alter table public.work_orders drop constraint work_orders_agreement_id_fkey;
alter table public.work_orders drop constraint work_orders_offer_id_fkey;
alter table public.work_orders drop constraint work_orders_organization_id_fkey;
alter table public.work_orders drop constraint work_orders_project_id_fkey;
alter table public.media_files drop constraint media_files_organization_id_fkey;
alter table public.media_file_versions drop constraint media_file_versions_upload_session_id_fkey;
alter table public.media_rights_declarations drop constraint media_rights_declarations_organization_id_fkey;
alter table public.dataset_packages drop constraint dataset_packages_project_id_organization_id_fkey;
alter table public.package_acceptances drop constraint package_acceptances_organization_id_fkey;
insert into public.work_orders(id,code,agreement_id,offer_id,organization_id,project_id,freelancer_user_id,status,currency) values
 ('13000000-0000-0000-0000-0000000000c1','WO-20261202-13131313','13000000-0000-0000-0000-0000000000c2','13000000-0000-0000-0000-0000000000c3',
  '13000000-0000-0000-0000-0000000000b1','13000000-0000-0000-0000-0000000000b2','13000000-0000-0000-0000-00000000000c','active','USD');
insert into public.media_files(id,work_order_id,organization_id,freelancer_user_id,title,current_version) values
 ('13000000-0000-0000-0000-0000000000d1','13000000-0000-0000-0000-0000000000c1','13000000-0000-0000-0000-0000000000b1','13000000-0000-0000-0000-00000000000c','clip',1);
insert into public.media_file_versions(id,media_file_id,version,upload_session_id,bucket,object_key,original_filename,size_bytes,declared_sha256,sha256,
  scan_result,status,uploaded_by,duration_ms) values
 ('13000000-0000-0000-0000-0000000000d2','13000000-0000-0000-0000-0000000000d1',1,'13000000-0000-0000-0000-0000000000d3','media-raw-private','wo/p13/1.mp4',
  'clip.mp4',100,repeat('b',64),repeat('b',64),'clean','human_review','13000000-0000-0000-0000-00000000000c',60000);

select throws_ok($$insert into public.media_rights_declarations(id,media_version_id,media_file_id,work_order_id,organization_id,contributor_user_id,ownership_basis,
  contributor_grant,participant_consent,bystander_handling,location_data,site_permission,statement) values('13000000-0000-0000-0000-0000000000e1',
  '13000000-0000-0000-0000-0000000000d2','13000000-0000-0000-0000-0000000000d1','13000000-0000-0000-0000-0000000000c1','13000000-0000-0000-0000-0000000000b1',
  '13000000-0000-0000-0000-00000000000c','created_by_contributor',true,'no_identifiable_participants','none_identifiable','none','not_required',
  'I recorded this footage myself for this Work Order.')$$,'23514',null,'Rights are declared only for QA-accepted media');
update public.media_file_versions set status='accepted' where id='13000000-0000-0000-0000-0000000000d2';
select throws_ok($$insert into public.media_rights_declarations(media_version_id,media_file_id,work_order_id,organization_id,contributor_user_id,ownership_basis,
  contributor_grant,participant_consent,bystander_handling,location_data,site_permission,statement) values('13000000-0000-0000-0000-0000000000d2',
  '13000000-0000-0000-0000-0000000000d1','13000000-0000-0000-0000-0000000000c1','13000000-0000-0000-0000-0000000000b1','13000000-0000-0000-0000-00000000000c',
  'created_by_contributor',true,'obtained','none_identifiable','none','not_required','Participants consented in writing before recording.')$$,'23514',null,
  'Consent claims need at least one evidence reference');
insert into public.media_rights_declarations(id,media_version_id,media_file_id,work_order_id,organization_id,contributor_user_id,ownership_basis,
  contributor_grant,participant_consent,bystander_handling,location_data,site_permission,statement) values('13000000-0000-0000-0000-0000000000e1',
  '13000000-0000-0000-0000-0000000000d2','13000000-0000-0000-0000-0000000000d1','13000000-0000-0000-0000-0000000000c1','13000000-0000-0000-0000-0000000000b1',
  '13000000-0000-0000-0000-00000000000c','created_by_contributor',true,'no_identifiable_participants','none_identifiable','none','not_required',
  'I recorded this footage myself for this Work Order.');
select throws_ok($$update public.media_rights_declarations set ownership_basis='licensed_from_rights_holder' where id='13000000-0000-0000-0000-0000000000e1'$$,
  '55000',null,'Declared rights facts are immutable');
select throws_ok($$update public.media_rights_declarations set status='verified',reviewer_user_id='13000000-0000-0000-0000-00000000000c',reviewed_at=now()
  where id='13000000-0000-0000-0000-0000000000e1'$$,'42501',null,'Contributors cannot verify their own rights');
select throws_ok($$update public.media_rights_declarations set status='verified',reviewer_user_id='13000000-0000-0000-0000-00000000000a',reviewed_at=now()
  where id='13000000-0000-0000-0000-0000000000e1'$$,'42501',null,'Rights reviewers need a platform rights review role');

insert into public.dataset_packages(id,organization_id,project_id,version,title,license_terms,created_by) values
 ('13000000-0000-0000-0000-0000000000f1','13000000-0000-0000-0000-0000000000b1','13000000-0000-0000-0000-0000000000b2',1,'P13 package',
  '{"license":"Exclusive","territory":"Worldwide","duration":"Perpetual","permitted_use":"Training"}','13000000-0000-0000-0000-00000000000a');
select throws_ok($$insert into public.dataset_package_files(package_id,media_version_id,media_file_id,work_order_id,contributor_user_id,rights_declaration_id,sha256,size_bytes,
  file_name,license_terms) values('13000000-0000-0000-0000-0000000000f1','13000000-0000-0000-0000-0000000000d2','13000000-0000-0000-0000-0000000000d1',
  '13000000-0000-0000-0000-0000000000c1','13000000-0000-0000-0000-00000000000c','13000000-0000-0000-0000-0000000000e1',repeat('b',64),100,'clip.mp4',
  '{"license":"Exclusive","territory":"Worldwide","duration":"Perpetual","permitted_use":"Training"}')$$,'23514',null,'Rights gate: unverified rights block packaging');
select lives_ok($$update public.media_rights_declarations set status='verified',reviewer_user_id='13000000-0000-0000-0000-00000000000e',reviewed_at=now()
  where id='13000000-0000-0000-0000-0000000000e1'$$,'An independent compliance reviewer verifies the declaration');
select throws_ok($$insert into public.dataset_package_files(package_id,media_version_id,media_file_id,work_order_id,contributor_user_id,rights_declaration_id,sha256,size_bytes,
  file_name,license_terms) values('13000000-0000-0000-0000-0000000000f1','13000000-0000-0000-0000-0000000000d2','13000000-0000-0000-0000-0000000000d1',
  '13000000-0000-0000-0000-0000000000c1','13000000-0000-0000-0000-00000000000c','13000000-0000-0000-0000-0000000000e1',repeat('b',64),100,'clip.mp4',
  '{"license":"Non-exclusive","territory":"Worldwide","duration":"Perpetual","permitted_use":"Training"}')$$,'23514',null,'Rights gate: inconsistent license terms block packaging');
insert into public.dataset_package_files(package_id,media_version_id,media_file_id,work_order_id,contributor_user_id,rights_declaration_id,sha256,size_bytes,
  file_name,license_terms) values('13000000-0000-0000-0000-0000000000f1','13000000-0000-0000-0000-0000000000d2','13000000-0000-0000-0000-0000000000d1',
  '13000000-0000-0000-0000-0000000000c1','13000000-0000-0000-0000-00000000000c','13000000-0000-0000-0000-0000000000e1',repeat('b',64),100,'clip.mp4',
  '{"license":"Exclusive","territory":"Worldwide","duration":"Perpetual","permitted_use":"Training"}');
select throws_ok($$update public.dataset_packages set status='validated',manifest_sha256=repeat('d',64),file_count=1,total_bytes=100,validated_at=now(),
  validated_by='13000000-0000-0000-0000-00000000000a' where id='13000000-0000-0000-0000-0000000000f1'$$,'23514',null,'Validation requires all five manifests');
insert into public.dataset_manifests(package_id,kind,content,sha256,created_by)
 select '13000000-0000-0000-0000-0000000000f1',k,'{}',repeat('e',64),'13000000-0000-0000-0000-00000000000a' from unnest(array['dataset','inventory','metadata','annotation','rights']) k;
select lives_ok($$update public.dataset_packages set status='validated',manifest_sha256=repeat('d',64),file_count=1,total_bytes=100,validated_at=now(),
  validated_by='13000000-0000-0000-0000-00000000000a' where id='13000000-0000-0000-0000-0000000000f1'$$,'A complete draft validates');
select throws_ok($$delete from public.dataset_package_files where package_id='13000000-0000-0000-0000-0000000000f1'$$,'55000',null,
  'Validated inventories are immutable');
select throws_ok($$update public.dataset_packages set title='Changed' where id='13000000-0000-0000-0000-0000000000f1'$$,'55000',null,
  'Validated packages are immutable (changes need a new version)');
update public.dataset_packages set status='delivered',delivered_at=now(),delivered_by='13000000-0000-0000-0000-00000000000a' where id='13000000-0000-0000-0000-0000000000f1';
select is((select status from public.media_file_versions where id='13000000-0000-0000-0000-0000000000d2'),'delivered','Delivery marks packaged media delivered');
select throws_ok($$insert into public.delivery_grants(package_id,grantee_user_id,granted_by,expires_at,max_downloads) values('13000000-0000-0000-0000-0000000000f1',
  '13000000-0000-0000-0000-00000000000c','13000000-0000-0000-0000-00000000000a',now()+interval '7 days',10)$$,'42501',null,
  'Download grants go only to members of the receiving organization');
select throws_ok($$update public.dataset_packages set status='accepted' where id='13000000-0000-0000-0000-0000000000f1'$$,'23514',null,
  'Package acceptance needs an acceptance record');
update public.media_rights_declarations set status='revoked',revoked_by='13000000-0000-0000-0000-00000000000c',revoked_at=now(),
  revocation_reason='Participant withdrew consent after delivery.' where id='13000000-0000-0000-0000-0000000000e1';
insert into public.package_acceptances(package_id,organization_id,decision,criteria_results,manifest_sha256,decided_by) values('13000000-0000-0000-0000-0000000000f1',
  '13000000-0000-0000-0000-0000000000b1','accepted','[{"criterion":"complete","met":true}]',repeat('d',64),'13000000-0000-0000-0000-00000000000a');
select throws_ok($$update public.dataset_packages set status='accepted' where id='13000000-0000-0000-0000-0000000000f1'$$,'23514',null,
  'Rights revoked after packaging block acceptance');
select throws_ok($$update public.package_acceptances set notes='x'$$,'55000',null,'Acceptance records are immutable');

select * from finish();
rollback;
