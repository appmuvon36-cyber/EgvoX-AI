-- Phase 10 capture specification and collection: taxonomy, immutable versions, binding rules, acknowledgements,
-- session lifecycle and privileges. Synthetic fixtures inside this transaction only; rolled back.
begin;
create extension if not exists pgtap;
select plan(15);

select ok((select count(*)=10 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relrowsecurity
  and c.relname in ('capture_taxonomy_nodes','capture_spec_templates','capture_spec_template_versions','capture_specifications',
  'capture_specification_versions','capture_sop_versions','work_order_capture_bindings','capture_acknowledgements','capture_sessions',
  'capture_session_media')),'All Phase 10 tables have RLS enabled');
select ok((select count(*)>=9 from public.capture_taxonomy_nodes where level=1 and status='active'),'PRD §5.1 top-level capture categories exist');
select ok(not has_table_privilege('authenticated','public.capture_specifications','SELECT') and not has_table_privilege('anon','public.capture_sessions','SELECT'),
  'Browser roles have no access to capture tables');
select ok(not has_function_privilege('authenticated','public.capture_spec_visible(uuid)','EXECUTE')
  and has_function_privilege('egvox_api','public.capture_work_order_party(uuid)','EXECUTE'),'Capture visibility helpers are server-only');
select ok(exists(select 1 from pg_attribute where attrelid='public.media_upload_sessions'::regclass and attname='capture_session_id'),
  'Upload sessions can reference a capture session');

insert into public.capture_taxonomy_nodes(slug,level,label_en,label_id,sensitive,status) values('p10-health',1,'Healthcare','Kesehatan',true,'inactive');
select throws_ok($$update public.capture_taxonomy_nodes set status='active' where slug='p10-health'$$,'23514',null,
  'Sensitive categories cannot be activated without a policy review');
select throws_ok($$insert into public.capture_taxonomy_nodes(slug,level,label_en,label_id) values('p10-orphan',2,'Orphan','Yatim')$$,'23514',null,
  'Subcategories need a parent');

-- Fixture chain (FKs to the Phase 07 chain dropped inside this rolled-back transaction).
insert into auth.users(id,email) values('10000000-0000-0000-0000-00000000000a','v@p10.test');
alter table public.capture_specifications drop constraint capture_specifications_project_id_organization_id_fkey;
alter table public.work_order_capture_bindings drop constraint work_order_capture_bindings_work_order_id_fkey;
alter table public.work_order_capture_bindings drop constraint work_order_capture_bindings_change_request_id_fkey;
insert into public.capture_specifications(id,organization_id,project_id,title,draft_fields,created_by) values
 ('10000000-0000-0000-0000-0000000000c1','10000000-0000-0000-0000-0000000000a1','10000000-0000-0000-0000-0000000000b1','P10 spec',
  '{"perspective":{"requirement":"required","value":"egocentric"}}','10000000-0000-0000-0000-00000000000a');
select throws_ok($$update public.capture_specifications set status='published' where id='10000000-0000-0000-0000-0000000000c1'$$,'23514',null,
  'A specification cannot be published without a version');
insert into public.capture_specification_versions(id,specification_id,version,fields,fields_sha256,created_by) values
 ('10000000-0000-0000-0000-0000000000d1','10000000-0000-0000-0000-0000000000c1',1,'{"perspective":{"requirement":"required","value":"egocentric"}}',
  repeat('a',64),'10000000-0000-0000-0000-00000000000a');
select throws_ok($$update public.capture_specification_versions set fields='{}' where id='10000000-0000-0000-0000-0000000000d1'$$,'55000',null,
  'Published specification versions are immutable');
select throws_ok($$delete from public.capture_specification_versions where id='10000000-0000-0000-0000-0000000000d1'$$,'55000',null,
  'Specification versions cannot be deleted');
insert into public.work_order_capture_bindings(work_order_id,binding_version,spec_version_id,bound_by) values
 ('10000000-0000-0000-0000-0000000000e1',1,'10000000-0000-0000-0000-0000000000d1','10000000-0000-0000-0000-00000000000a');
select throws_ok($$insert into public.work_order_capture_bindings(work_order_id,binding_version,spec_version_id,bound_by) values
 ('10000000-0000-0000-0000-0000000000e1',2,'10000000-0000-0000-0000-0000000000d1','10000000-0000-0000-0000-00000000000a')$$,'23514',null,
  'Re-binding a Work Order requires a Change Request');
select throws_ok($$update public.work_order_capture_bindings set spec_version_id=spec_version_id$$,'55000',null,'Bindings are immutable');
insert into public.capture_acknowledgements(work_order_id,binding_version,spec_version_id,contributor_user_id,statement_sha256) values
 ('10000000-0000-0000-0000-0000000000e1',1,'10000000-0000-0000-0000-0000000000d1','10000000-0000-0000-0000-00000000000a',repeat('b',64));
select throws_ok($$delete from public.capture_acknowledgements$$,'55000',null,'Acknowledgements are immutable');
insert into public.capture_sessions(id,work_order_id,binding_version,contributor_user_id,title) values
 ('10000000-0000-0000-0000-0000000000f1','10000000-0000-0000-0000-0000000000e1',1,'10000000-0000-0000-0000-00000000000a','Morning shift');
select throws_ok($$update public.capture_sessions set status='completed',completed_at=now() where id='10000000-0000-0000-0000-0000000000f1'$$,'23514',null,
  'A planned session cannot jump to completed');
update public.capture_sessions set status='in_progress',started_at=now() where id='10000000-0000-0000-0000-0000000000f1';
update public.capture_sessions set status='completed',completed_at=now() where id='10000000-0000-0000-0000-0000000000f1';
select throws_ok($$update public.capture_sessions set notes='edited' where id='10000000-0000-0000-0000-0000000000f1'$$,'55000',null,
  'Completed sessions are immutable');

select * from finish();
rollback;
