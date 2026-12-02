-- Phase 18 push notifications: device tokens are the user's own, registered through audited functions, move with account
-- sign-in, stop on suspension, and are invisible to browser roles; deliveries are worker-only.
begin;
create extension if not exists pgtap;
select plan(10);

select ok((select count(*)=2 from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relrowsecurity
  and c.relname in ('device_push_tokens','push_deliveries')),'Push tables have RLS enabled');
select ok(not has_table_privilege('authenticated','public.device_push_tokens','SELECT') and not has_table_privilege('egvox_api','public.device_push_tokens','INSERT')
  and not has_table_privilege('egvox_api','public.push_deliveries','SELECT') and not has_function_privilege('authenticated','public.register_push_token(text,text,text)','EXECUTE'),
  'Tokens are written only through functions; deliveries are worker-only');

insert into auth.users(id,email) values('18000000-0000-0000-0000-00000000000a','a@p18.test'),('18000000-0000-0000-0000-00000000000b','b@p18.test');
create function pg_temp.as_user(u text) returns void language sql as $$ select set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated')::text,true) $$;
select pg_temp.as_user('18000000-0000-0000-0000-00000000000a');
select throws_ok($$select public.register_push_token('not-a-token','android',null)$$,'23514',null,'Only Expo push tokens are accepted');
select lives_ok($$select public.register_push_token('ExponentPushToken[AAAAAAAAAAAAAAAAAAAA]','android','Pixel')$$,'A user registers a device');
select is((select user_id::text from public.device_push_tokens where token='ExponentPushToken[AAAAAAAAAAAAAAAAAAAA]'),'18000000-0000-0000-0000-00000000000a','The token belongs to the user');
create temp table p18(k text primary key, n bigint); grant all on p18 to egvox_api;
set local role egvox_api;
insert into p18 select 'own',count(*) from public.device_push_tokens;
select pg_temp.as_user('18000000-0000-0000-0000-00000000000b');
insert into p18 select 'other',count(*) from public.device_push_tokens;
reset role;
select ok((select n from p18 where k='own')=1 and (select n from p18 where k='other')=0,'Users read only their own devices');
select pg_temp.as_user('18000000-0000-0000-0000-00000000000b');
select public.register_push_token('ExponentPushToken[AAAAAAAAAAAAAAAAAAAA]','android','Pixel');
select is((select user_id::text from public.device_push_tokens where token='ExponentPushToken[AAAAAAAAAAAAAAAAAAAA]'),'18000000-0000-0000-0000-00000000000b',
  'Signing in with another account moves the device to that account');
select ok(not public.revoke_push_token('ExponentPushToken[BBBBBBBBBBBBBBBBBBBB]'),'Revoking an unknown token changes nothing');
update public.profiles set status='suspended' where id='18000000-0000-0000-0000-00000000000b';
select is((select status from public.device_push_tokens where token='ExponentPushToken[AAAAAAAAAAAAAAAAAAAA]'),'revoked','Suspended accounts stop receiving pushes');
select throws_ok($$select public.register_push_token('ExponentPushToken[CCCCCCCCCCCCCCCCCCCC]','ios',null)$$,'42501',null,'Suspended accounts cannot register devices');

select * from finish();
rollback;
