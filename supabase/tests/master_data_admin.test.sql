-- Master data: audited changes, delete only when unused, sensitive taxonomy never deleted, no client-side access.
begin;
create extension if not exists pgtap;
select plan(10);

insert into auth.users(id,email) values('22300000-0000-0000-0000-0000000000a3','sa@p223.test'),('22300000-0000-0000-0000-00000000000f','f@p223.test');
insert into public.profiles(id) values('22300000-0000-0000-0000-0000000000a3'),('22300000-0000-0000-0000-00000000000f') on conflict do nothing;
insert into public.user_role_assignments(user_id,role_id,organization_id,status) values
 ('22300000-0000-0000-0000-0000000000a3','super_admin',null,'active'),('22300000-0000-0000-0000-00000000000f','freelancer_contributor',null,'active');
insert into auth.mfa_factors(id,user_id,factor_type,status,created_at,updated_at) values(gen_random_uuid(),'22300000-0000-0000-0000-0000000000a3','totp','verified',now(),now());

create temp table r(k text primary key, v jsonb); grant all on r to egvox_api;
create function pg_temp.as_user(u text) returns void language sql as $$
 select set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','aal','aal2',
   'amr',jsonb_build_array(jsonb_build_object('method','totp','timestamp',extract(epoch from now())::bigint::text)))::text,true) $$;
create function pg_temp.try(q text) returns jsonb language plpgsql as $$
declare v jsonb; begin execute q into v; return coalesce(v,'"ok"'::jsonb); exception when others then return to_jsonb(sqlstate); end $$;
grant execute on function pg_temp.try(text) to egvox_api;

select ok(not has_function_privilege('authenticated','public.master_data_usage(text,text)','EXECUTE'),'clients cannot call master data usage directly');

select pg_temp.as_user('22300000-0000-0000-0000-0000000000a3'); set local role egvox_api;
insert into public.capture_taxonomy_nodes(id,slug,level,label_en,label_id,status) values('22300000-0000-0000-0000-0000000000c1','p223-parent',1,'P223 parent','Induk P223','active');
insert into public.capture_taxonomy_nodes(id,parent_id,slug,level,label_en,label_id,status) values('22300000-0000-0000-0000-0000000000c2','22300000-0000-0000-0000-0000000000c1','p223-child',2,'P223 child','Anak P223','active');
insert into public.capture_taxonomy_nodes(id,slug,level,label_en,label_id,sensitive,status) values('22300000-0000-0000-0000-0000000000c3','p223-sensitive',1,'P223 sensitive','Sensitif P223',true,'inactive');
insert into public.qa_reason_codes(code,layer,label_en,label_id,decisions) values('p223_unused','technical','Unused code','Kode tak terpakai',array['rework']);
insert into public.annotation_reason_codes(code,label_en,label_id,decisions,status) values('p223_ann','Annotation code','Kode anotasi',array['rejected'],'active');
insert into r select 'usage_parent',to_jsonb(public.master_data_usage('activity_taxonomy','22300000-0000-0000-0000-0000000000c1'));
insert into r select 'del_parent',pg_temp.try($$delete from public.capture_taxonomy_nodes where id='22300000-0000-0000-0000-0000000000c1' returning null::jsonb$$);
insert into r select 'del_sensitive',pg_temp.try($$delete from public.capture_taxonomy_nodes where id='22300000-0000-0000-0000-0000000000c3' returning null::jsonb$$);
delete from public.capture_taxonomy_nodes where id='22300000-0000-0000-0000-0000000000c2';
delete from public.qa_reason_codes where code='p223_unused';
update public.annotation_reason_codes set label_en='Annotation code (edited)' where code='p223_ann';
reset role;

select is((select (v#>>'{}')::int from r where k='usage_parent'),1,'a parent counts its child as a reference');
select is((select v#>>'{}' from r where k='del_parent'),'23514','a referenced taxonomy entry cannot be deleted');
select is((select v#>>'{}' from r where k='del_sensitive'),'23514','a sensitive taxonomy entry is never deleted');
select ok(not exists(select 1 from public.capture_taxonomy_nodes where id='22300000-0000-0000-0000-0000000000c2'),'an unused taxonomy entry can be deleted');
select ok(not exists(select 1 from public.qa_reason_codes where code='p223_unused'),'an unused QA reason code can be deleted');
select is((select label_en from public.annotation_reason_codes where code='p223_ann'),'Annotation code (edited)','super admin edits annotation reason codes');
select ok(exists(select 1 from public.audit_events where action='master_data.delete' and target_type='qa_reason_codes' and metadata->>'key'='p223_unused'),'deleting master data is audited');
select ok(exists(select 1 from public.audit_events where action='master_data.update' and target_type='annotation_reason_codes' and metadata#>>'{previous,label_en}'='Annotation code'),'updates keep the previous value in the audit trail');

select pg_temp.as_user('22300000-0000-0000-0000-00000000000f'); set local role egvox_api;
delete from public.annotation_reason_codes where code='p223_ann';
reset role;
select ok(exists(select 1 from public.annotation_reason_codes where code='p223_ann'),'a freelancer cannot delete master data');

select * from finish();
rollback;
