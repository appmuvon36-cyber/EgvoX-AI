-- Browser roles (anon, authenticated) cannot execute any public-schema function; business access goes through FastAPI.
begin;
create extension if not exists pgtap;
select plan(2);
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public' and has_function_privilege('anon',p.oid,'EXECUTE')),0,'anon cannot execute public functions');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='public' and has_function_privilege('authenticated',p.oid,'EXECUTE')),0,'authenticated cannot execute public functions');
select * from finish();
rollback;
