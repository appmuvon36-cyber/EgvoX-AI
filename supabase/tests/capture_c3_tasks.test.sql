-- Capture C3: profiles are frozen when signed, tasks need proven rights, slots cannot be oversold, consent is append-only
-- (SEC-DB-1, SEC-DB-2, SEC-OPS-1, FR-C-12, FR-C-16, FR-C-90, FR-C-91). Synthetic rows, rolled back.
begin;
create extension if not exists pgtap;
select plan(34);

-- Access ---------------------------------------------------------------------------------------------------------------
create temp table t(n text); insert into t values('public.capture_profile_versions'),('public.capture_tasks'),('public.capture_task_reservations'),('public.capture_consents');
select is((select count(*)::int from pg_class where relrowsecurity and oid in (select n::regclass from t)),4,'RLS is enabled on every table');
select is((select count(*)::int from t,(values('anon'),('authenticated'),('egvox_worker')) r(x) where has_any_column_privilege(r.x,t.n,'SELECT,INSERT,UPDATE')
  or has_table_privilege(r.x,t.n,'DELETE')),0,'Browser and worker roles hold no privilege');
select is((select count(*)::int from t where has_any_column_privilege('egvox_api',n,'INSERT,UPDATE') or has_table_privilege('egvox_api',n,'DELETE')),0,'The API role cannot write directly');
select is((select count(*)::int from pg_proc p join pg_namespace s on s.oid=p.pronamespace where s.nspname='public' and p.proname ~ 'capture'
  and (has_function_privilege('anon',p.oid,'EXECUTE') or has_function_privilege('authenticated',p.oid,'EXECUTE'))),0,'Browser roles execute no Capture function');
select ok(not has_function_privilege('egvox_api','public.capture_audit(text,text,uuid,jsonb)','EXECUTE')
  and not has_function_privilege('egvox_api','public.capture_current_binding(uuid)','EXECUTE'),'Unchecked helpers are internal');
select is((select array_agg(distinct role_id order by role_id) from public.role_permissions where permission_id in ('capture.task.manage','capture.profile.manage')),
  array['data_operations','super_admin'],'Only Data Operations and Super Admin manage tasks and profiles');
select is((select count(*)::int from public.country_configurations where capture_minimum_age is not null),0,'No minimum age is built in');
select is((select count(*)::int from public.country_legal_documents where document_kind like 'capture%'),0,'No legal text is built in');

-- Fixture chain without its commercial parents ---------------------------------------------------------------------------
create function pg_temp.u(p text) returns uuid language sql as $$ select ('c3000000-0000-0000-0000-'||lpad(p,12,'0'))::uuid $$;
insert into auth.users(id,email) values(pg_temp.u('a'),'a@c3.test'),(pg_temp.u('b'),'b@c3.test'),(pg_temp.u('c'),'c@c3.test');
insert into auth.sessions(id,user_id) values(pg_temp.u('5a'),pg_temp.u('a')),(pg_temp.u('5b'),pg_temp.u('b')),(pg_temp.u('5c'),pg_temp.u('c'));
insert into public.user_role_assignments(user_id,role_id,status) values(pg_temp.u('a'),'freelancer_contributor','active'),
  (pg_temp.u('b'),'freelancer_contributor','active'),(pg_temp.u('c'),'data_operations','active');
update public.profiles set country_code='QQ' where id in (pg_temp.u('a'),pg_temp.u('b'));
set local session_replication_role=replica;
select throws_ok($$insert into public.country_legal_documents(document_kind,country_code,locale,version,title,body,created_by,status,published_at)
  values('capture_consent','QQ','en','2026-12-02','Unfinished text','[[Undecided]] '||repeat('synthetic text ',5),pg_temp.u('c'),'published',now())$$,'23514',null,'A text with undecided points cannot be published');
insert into public.verification_cases(subject_type,subject_id,case_type,status,submitted_by) values('freelancer',pg_temp.u('a'),'identity','approved',pg_temp.u('a'));
insert into public.capture_specification_versions(id,specification_id,version,fields,fields_sha256,created_by) values(pg_temp.u('d1'),pg_temp.u('d0'),1,'{}',repeat('a',64),pg_temp.u('c'));
insert into public.capture_sop_versions(id,specification_id,version,title,body,body_sha256,created_by) values(pg_temp.u('d2'),pg_temp.u('d0'),1,'Test SOP','Synthetic text for this test',repeat('b',64),pg_temp.u('c'));
insert into public.work_orders(id,code,agreement_id,offer_id,organization_id,project_id,freelancer_user_id,status,currency)
  values(pg_temp.u('e1'),'WO-20261228-C3000001',pg_temp.u('e1'),pg_temp.u('e1'),pg_temp.u('e1'),pg_temp.u('e1'),pg_temp.u('a'),'active','USD');
insert into public.work_order_capture_bindings(work_order_id,binding_version,spec_version_id,sop_version_id,bound_by) values(pg_temp.u('e1'),1,pg_temp.u('d1'),pg_temp.u('d2'),pg_temp.u('c'));
set local session_replication_role=origin;

create function pg_temp.be(p text,p_aal text default 'aal1') returns void language sql as $$
 select set_config('request.jwt.claims',jsonb_build_object('sub',pg_temp.u(p),'session_id',pg_temp.u('5'||p),'role','authenticated','aal',p_aal,
  'amr',case when p_aal='aal2' then jsonb_build_array(jsonb_build_object('method','totp','timestamp',extract(epoch from now())::bigint)) else '[]'::jsonb end)::text,true),
  set_config('request.jwt.claim.sub',pg_temp.u(p)::text,true) $$;
create function pg_temp.doc(p_audio text) returns jsonb language sql as $$
 select jsonb_build_object('artifact_type','capture_profile','profile_version_id',pg_temp.u('f1'),'profile_key','c3-test','version',1,'video',jsonb_build_object('audio',p_audio)) $$;
create function pg_temp.env(p jsonb) returns jsonb language sql as $$
 select jsonb_build_object('artifact_type','capture_profile','key_id','cap-202612-01','signature','x','sha256',encode(sha256(convert_to(p::text,'UTF8')),'hex'),
  'payload',rtrim(translate(replace(encode(convert_to(p::text,'UTF8'),'base64'),E'\n',''),'+/','-_'),'=')) $$;
create function pg_temp.make() returns uuid language sql as $$
 select public.create_capture_task(pg_temp.u('e1'),1,null,pg_temp.u('d1'),pg_temp.u('f1'),'Test task','{"purpose":{"en":"Test","id":"Tes"}}',1,1,
  now()-interval '1 hour',now()+interval '1 day',array['QQ'],3600) $$;
create function pg_temp.gate() returns jsonb language sql as $$ select jsonb_object_agg(k,true) from unnest(array['purpose_recorded','contributor_consent_ready',
 'bystander_rules_ready','prohibited_scenes_ready','audio_policy_decided','retention_ready','training_permission_recorded','export_scope_recorded']) k $$;

-- Profiles ---------------------------------------------------------------------------------------------------------------
select pg_temp.be('c');
select throws_ok($$select public.save_capture_profile(pg_temp.u('f1'),pg_temp.doc('off'),true)$$,'42501',null,'Staff without a recent second factor cannot write a profile');
select pg_temp.be('c','aal2');
select is(public.save_capture_profile(pg_temp.u('f1'),pg_temp.doc('on'),true),'ok','Staff write a draft');
select throws_ok($$select pg_temp.make()$$,'55000',null,'A draft profile cannot carry a task');
select throws_ok($$select public.publish_capture_profile(pg_temp.u('f1'),pg_temp.env(pg_temp.doc('off')))$$,'22023',null,'A signature over other content is refused');
select is(public.publish_capture_profile(pg_temp.u('f1'),pg_temp.env(pg_temp.doc('on'))),'ok','The matching signature publishes it');
select is(public.save_capture_profile(pg_temp.u('f1'),pg_temp.doc('off'),false),'immutable','A published profile cannot be saved again');
select throws_ok($$update public.capture_profile_versions set profile='{}'$$,'55000',null,'not even by the table owner');
select throws_ok($$delete from public.capture_profile_versions$$,'55000',null,'and it cannot be deleted');

-- Release ----------------------------------------------------------------------------------------------------------------
create temp table made as select pg_temp.make() id;
select is((select missing from public.release_capture_task((select id from made),pg_temp.gate())),
  array['contributor_consent_ready','prohibited_scenes_ready','retention_ready'],'Staff confirmation does not replace missing records');
insert into public.country_configurations(country_code,name_en,name_id,default_locale,default_timezone,address_format,registration_label_en,registration_label_id,capture_minimum_age)
  values('QQ','Testland','Testland','en','UTC','{"fields":["line1"],"required":["line1"]}','No.','No.',21);
insert into public.country_legal_documents(document_kind,country_code,locale,version,title,body,created_by)
  select k,'QQ',l,'2026-12-01','Test document',repeat('Synthetic text. ',5),pg_temp.u('c') from (values('capture_consent'),('capture_prohibited_scenes')) k(k),(values('en'),('id')) l(l);
update public.country_legal_documents set status='published' where country_code='QQ' and not (document_kind='capture_consent' and locale='id');
update public.retention_policies set review_status='approved',approved_by=pg_temp.u('c'),approved_at=now();
select is((select missing from public.release_capture_task((select id from made),pg_temp.gate()-'export_scope_recorded')),
  array['contributor_consent_ready','export_scope_recorded'],'Both languages and every confirmation are needed');
update public.country_legal_documents set status='published' where country_code='QQ' and status='draft';
select is((select outcome from public.release_capture_task((select id from made),pg_temp.gate())),'ok','A complete gate releases the task');
select throws_ok($$update public.capture_tasks set slots_total=5$$,'55000',null,'A task cannot be edited');
select throws_ok($$update public.capture_tasks set state='draft'$$,'55000',null,'or withdrawn to a draft');

-- Reservation and consent ------------------------------------------------------------------------------------------------
create function pg_temp.dev(p text) returns uuid language sql as $$ select id from public.capture_devices where user_id=pg_temp.u(p) $$;
create function pg_temp.take(p text,k text) returns text language sql as $$ select outcome from public.reserve_capture_task((select id from made),pg_temp.dev(p),repeat(k,64)) $$;
select pg_temp.be('b'); select public.register_capture_device(pg_temp.u('9b'),'android','Test','16','0.1','{}');
select is(pg_temp.take('b','1'),'not_found','Another contributor does not learn that the task exists');
select pg_temp.be('a'); select public.register_capture_device(pg_temp.u('9a'),'android','Test','16','0.1','{}');
select throws_ok($$select pg_temp.take('b','2')$$,'42501',null,'Another account''s device is refused');
select is(pg_temp.take('a','3'),'ok','The assigned contributor holds a slot');
select is(pg_temp.take('a','4'),'ok','Asking again returns the open slot');
select is((select count(*)::int from public.capture_task_reservations),1,'and creates no second one');
select throws_ok($$insert into public.capture_task_reservations(task_id,work_order_id,contributor_user_id,device_id,expires_at)
  select task_id,work_order_id,contributor_user_id,device_id,expires_at from public.capture_task_reservations$$,'23505',null,'One open slot per contributor is a database rule');
create function pg_temp.agree() returns text language sql as $$ select outcome from public.record_capture_consent((select id from made),pg_temp.dev('a'),1,
  (select id from public.country_legal_documents where country_code='QQ' and document_kind='capture_consent' and locale='en'),
  (select id from public.country_legal_documents where country_code='QQ' and document_kind='capture_prohibited_scenes' and locale='en')) $$;
select throws_ok($$select pg_temp.agree()$$,'55000',null,'Consent needs the acknowledged specification first');
insert into public.capture_acknowledgements(work_order_id,binding_version,spec_version_id,sop_version_id,contributor_user_id,statement_sha256)
  values(pg_temp.u('e1'),1,pg_temp.u('d1'),pg_temp.u('d2'),pg_temp.u('a'),repeat('c',64));
select is(pg_temp.agree(),'ok','Consent to the current documents is recorded');
select ok(public.capture_consent_accepted((select id from made)),'and counts until the rules change');
select throws_ok($$update public.capture_consents set minimum_age_confirmed=1$$,'55000',null,'and cannot be rewritten');

create temp table seen(k text,v text); grant all on seen,made to egvox_api;
set local role egvox_api;
insert into seen select 'own',(select count(*) from public.capture_tasks)||'/'||(select count(*) from public.capture_task_reservations)||'/'||(select count(*) from public.capture_profile_versions);
select pg_temp.be('b');
insert into seen select 'other',(select count(*) from public.capture_tasks)||'/'||(select count(*) from public.capture_task_reservations)||'/'||(select count(*) from public.capture_profile_versions);
reset role;
select is((select jsonb_object_agg(k,v) from seen),'{"own":"1/1/1","other":"0/0/0"}'::jsonb,'Rows are visible only to the assigned contributor');

select pg_temp.be('c','aal2');
-- Stored, because pg_prove would read the returned 'ok' as a test line.
create temp table revoked as select public.revoke_capture_task((select id from made),'Test revocation');
select is((select state from public.capture_task_reservations),'REVOKED_BY_OPS','Revoking the task ends the held slot');
select * from finish();
rollback;
