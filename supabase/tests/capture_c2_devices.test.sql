-- Capture C2: devices are session-bound, written only through functions, revoked for good, and attestation history is
-- append-only (SEC-DB-1, SEC-DB-2, SEC-API-1, SEC-API-4, SEC-API-10).
begin;
create extension if not exists pgtap;
select plan(28);

-- Access ---------------------------------------------------------------------------------------------------------------
select is((select count(*)::int from pg_class where relrowsecurity and oid in ('public.capture_devices'::regclass,'public.capture_device_attestations'::regclass)),2,
  'RLS is enabled on both tables');
select is((select count(*)::int from (values('anon'),('authenticated')) r(n),(values('public.capture_devices'),('public.capture_device_attestations')) t(n),
  (values('SELECT'),('INSERT'),('UPDATE'),('DELETE')) p(n) where has_any_column_privilege(r.n,t.n,case p.n when 'DELETE' then 'SELECT' else p.n end) or has_table_privilege(r.n,t.n,p.n)),0,
  'Browser roles hold no privilege');
select ok(not has_table_privilege('egvox_api',t,'INSERT') and not has_table_privilege('egvox_api',t,'UPDATE') and not has_table_privilege('egvox_api',t,'DELETE')
  and not has_table_privilege('egvox_worker',t,'SELECT'),'The API role cannot write and the worker cannot read '||t)
  from (values('public.capture_devices'),('public.capture_device_attestations')) x(t);
select ok(not has_column_privilege('egvox_api','public.capture_devices','session_id','SELECT') and not has_column_privilege('egvox_api','public.capture_devices','challenge_hash','SELECT')
  and not has_column_privilege('egvox_api','public.capture_device_attestations','public_key','SELECT'),'Session ids, challenge hashes and keys are not readable');
select ok(not has_function_privilege('egvox_api','public.capture_device_revoke_internal(uuid,text,text)','EXECUTE'),'The unchecked revocation is internal');
select is((select array_agg(role_id order by role_id) from public.role_permissions where permission_id='capture.device.manage'),array['super_admin'],
  'Only Super Admin manages devices');

-- Data -----------------------------------------------------------------------------------------------------------------
insert into auth.users(id,email) values('c2000000-0000-0000-0000-00000000000a','a@c2.test'),('c2000000-0000-0000-0000-00000000000b','b@c2.test'),
 ('c2000000-0000-0000-0000-00000000000c','c@c2.test');
insert into public.user_role_assignments(user_id,role_id,status) values('c2000000-0000-0000-0000-00000000000c','super_admin','active');
insert into auth.sessions(id,user_id) values('c2000000-0000-0000-0001-00000000000a','c2000000-0000-0000-0000-00000000000a');
create function pg_temp.as_user(u text,s text,aal text default 'aal1') returns void language sql as $$
 select set_config('request.jwt.claims',jsonb_build_object('sub','c2000000-0000-0000-0000-00000000000'||u,'session_id','c2000000-0000-0000-0001-00000000000'||s,
  'role','authenticated','aal',aal,'amr',case when aal='aal2' then jsonb_build_array(jsonb_build_object('method','totp','timestamp',extract(epoch from now())::bigint)) else '[]'::jsonb end)::text,true),
  set_config('request.jwt.claim.sub','c2000000-0000-0000-0000-00000000000'||u,true) $$;
create function pg_temp.reg(i text) returns text language sql as $$
 select outcome from public.register_capture_device(('c2000000-0000-0000-0002-00000000000'||i)::uuid,'android','Test','16','0.1','{"imu":true}') $$;
create function pg_temp.dev(u text,i text) returns uuid language sql as $$
 select id from public.capture_devices where user_id=('c2000000-0000-0000-0000-00000000000'||u)::uuid and install_id=('c2000000-0000-0000-0002-00000000000'||i)::uuid $$;

select set_config('request.jwt.claims','{"sub":"c2000000-0000-0000-0000-00000000000a"}',true);
select throws_ok($$select pg_temp.reg('1')$$,'42501',null,'A token without a session cannot register');
select pg_temp.as_user('a','a');
select is(pg_temp.reg('1'),'ok','A session registers its device');
select is(pg_temp.reg('1'),'ok','Registration is idempotent');
select is((select count(*)::int from public.capture_devices where user_id='c2000000-0000-0000-0000-00000000000a'),1,'One row per installation');
select is(public.check_capture_device(pg_temp.dev('a','1')),'ok','The bound session may use the device');
select pg_temp.as_user('a','d');
select is(public.check_capture_device(pg_temp.dev('a','1')),'not_bound','Another session of the same account may not');
select pg_temp.as_user('b','b');
select is(public.check_capture_device(pg_temp.dev('a','1')),'not_bound','Another account may not');
select is(public.revoke_own_capture_device(pg_temp.dev('a','1')),'not_found','Another account cannot revoke it');

create temp table seen(k text,n bigint); grant all on seen to egvox_api;
set local role egvox_api;
insert into seen select 'other',count(*) from public.capture_devices;
select pg_temp.as_user('a','a');
insert into seen select 'own',count(*) from public.capture_devices;
select pg_temp.as_user('c','c');
insert into seen select 'staff_no_mfa',count(*) from public.capture_devices;
select pg_temp.as_user('c','c','aal2');
insert into seen select 'staff',count(*) from public.capture_devices where user_id='c2000000-0000-0000-0000-00000000000a';
reset role;
select is((select jsonb_object_agg(k,n) from seen),'{"other":0,"own":1,"staff":1,"staff_no_mfa":0}'::jsonb,'Rows are visible to their owner and to staff with recent MFA');

-- Challenge and history --------------------------------------------------------------------------------------------------
select pg_temp.as_user('a','a');
select ok(public.set_capture_attestation_challenge(pg_temp.dev('a','1'),repeat('a',64)) between now()+interval '1 minute' and now()+interval '10 minutes','A challenge is short-lived');
select ok(not public.consume_capture_attestation_challenge(pg_temp.dev('a','1'),repeat('b',64)),'A wrong challenge is refused');
select ok(public.consume_capture_attestation_challenge(pg_temp.dev('a','1'),repeat('a',64)),'The right one is accepted once');
select ok(not public.consume_capture_attestation_challenge(pg_temp.dev('a','1'),repeat('a',64)),'and not twice');
select public.record_capture_attestation(pg_temp.dev('a','1'),'play_integrity','failed','app_not_recognized','{}',null,null);
select is((select integrity_status from public.capture_devices where id=pg_temp.dev('a','1')),'failed','The latest result is on the device');
select throws_ok($$update public.capture_device_attestations set status='passed',reason=null$$,'55000',null,'Attestation history cannot be rewritten');

-- Revocation -------------------------------------------------------------------------------------------------------------
select pg_temp.as_user('c','c');
select throws_ok($$select public.admin_revoke_capture_device(pg_temp.dev('a','1'),'Reported as stolen')$$,'42501',null,'Staff need recent MFA in the database too');
select pg_temp.as_user('c','c','aal2');
select ok(public.admin_revoke_capture_device(pg_temp.dev('a','1'),'Reported as stolen'),'Staff revoke with a reason');
select ok(not exists(select 1 from auth.sessions where id='c2000000-0000-0000-0001-00000000000a'),'Staff revocation ends the login session');
select is((select count(*)::int from public.audit_events where action='capture.device_revoked' and target_id=pg_temp.dev('a','1')),1,'Revocation is audited');
select throws_ok($$update public.capture_devices set revoked_at=null,revoked_source=null,revoke_reason=null where id=pg_temp.dev('a','1')$$,'55000',null,'A revocation cannot be undone');
select pg_temp.as_user('a','a');
select is(pg_temp.reg('2'),'revoked','The revoked session cannot enrol under a new install id');

select * from finish();
rollback;
