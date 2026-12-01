begin;
select plan(25);

select has_table('public','vendor_profiles','Vendor profile extension exists');
select has_table('public','project_listings','Vendor project catalog exists');
select has_table('public','project_listing_versions','Immutable project versions exist');
select has_table('public','project_moderation_events','Project moderation audit exists');
select has_table('public','project_applications','Basic project applications exist');
select has_table('public','project_invitations','Basic project invitations exist');
select has_table('public','notifications','Recipient notification records exist');
select has_column('public','organizations','verification_expires_at','Vendor verification expiry is represented on canonical organization');
select has_column('public','verification_cases','expires_at','Shared verification case has expiry metadata');
select has_column('public','verification_documents','document_type','Shared private evidence vault records KYB evidence purpose');
select ok(exists(select 1 from pg_constraint where conname='verification_documents_document_type_check'),'KYB evidence purpose is constrained to approved document types');

select ok((
  select count(*)=7 from pg_class c join pg_namespace n on n.oid=c.relnamespace
  where n.nspname='public' and c.relname in (
    'vendor_profiles','project_listings','project_listing_versions','project_moderation_events',
    'project_applications','project_invitations','notifications') and c.relrowsecurity
),'All Phase 05 tables have RLS enabled');

select ok(exists(select 1 from pg_trigger t join pg_class c on c.oid=t.tgrelid
  where c.relname='project_listing_versions' and t.tgname='project_listing_versions_immutable' and not t.tgisinternal),
'Project version snapshots are protected by immutable trigger');

select ok(exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public' and p.proname='suspend_vendor_verification'),
'Vendor KYB suspension uses a dedicated guarded RPC');

select ok(exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public' and p.proname='write_vendor_audit_event'),
'Phase 05 audit events use a scoped audit writer');

select ok(exists(select 1 from pg_policies where schemaname='public' and tablename='project_listings'
  and policyname='project_listings_public_read'),
'Public project reads are governed by an explicit RLS policy');

select ok(
  not has_table_privilege('anon','public.vendor_profiles','SELECT') and
  not has_table_privilege('authenticated','public.vendor_profiles','SELECT') and
  not has_table_privilege('anon','public.project_listings','SELECT') and
  not has_table_privilege('authenticated','public.project_listings','SELECT') and
  not has_table_privilege('anon','public.project_listing_versions','SELECT') and
  not has_table_privilege('authenticated','public.project_listing_versions','SELECT') and
  not has_table_privilege('anon','public.project_moderation_events','SELECT') and
  not has_table_privilege('authenticated','public.project_moderation_events','SELECT') and
  not has_table_privilege('anon','public.project_applications','SELECT') and
  not has_table_privilege('authenticated','public.project_applications','SELECT') and
  not has_table_privilege('anon','public.project_invitations','SELECT') and
  not has_table_privilege('authenticated','public.project_invitations','SELECT') and
  not has_table_privilege('anon','public.notifications','SELECT') and
  not has_table_privilege('authenticated','public.notifications','SELECT'),
'Browser roles cannot access Phase 05 business tables directly');

select ok(has_table_privilege('egvox_api','public.project_listings','SELECT,INSERT,UPDATE'),
'FastAPI role has project CRUD privileges');

select ok(not has_table_privilege('egvox_api','public.project_listing_versions','UPDATE,DELETE'),
'Project version snapshots are append-only for the API role');

select ok(not has_table_privilege('egvox_api','public.project_moderation_events','UPDATE,DELETE'),
'Project moderation audit events are append-only for the API role');

select ok(exists(select 1 from public.permissions where id='vendor.project.write'),'Vendor project permission is registered');
select ok(exists(select 1 from public.role_permissions where role_id='vendor_owner' and permission_id='vendor.project.write'),'Vendor owner receives project write permission');
select ok(exists(select 1 from public.role_permissions where role_id='super_admin' and permission_id='project.moderation.decide'),'Super Admin receives project moderation permission');
select ok(exists(select 1 from public.role_permissions where role_id='freelancer_contributor' and permission_id='project.application.apply'),'Freelancer contributor can apply to published projects');

select ok(not exists(select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace
  where n.nspname='public' and c.relname in ('data_subject_requests','retention_policies','platform_control_cases')),
'Phase 17+ control-plane domains (data subject requests, retention, control cases) are not introduced (recruitment, contracts and payments belong to Phases 06-08)');

select * from finish();
rollback;
