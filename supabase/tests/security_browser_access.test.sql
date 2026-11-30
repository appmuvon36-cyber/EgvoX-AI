-- Cross-phase invariant: browser roles have no direct access to public business tables, sequences or SECURITY DEFINER
-- functions; FastAPI (egvox_api) keeps the RLS helpers it needs.
begin;
create extension if not exists pgtap;
select plan(5);
select is((select count(*)::int from information_schema.role_table_grants where table_schema='public' and grantee in ('anon','authenticated')),
  0,'anon/authenticated hold no privileges on public tables or views');
select is((select count(*)::int from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind='S'
  and (has_sequence_privilege('anon',c.oid,'USAGE') or has_sequence_privilege('authenticated',c.oid,'USAGE'))),0,'browser roles cannot use public sequences');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.prosecdef
  and (has_function_privilege('anon',p.oid,'EXECUTE') or has_function_privilege('authenticated',p.oid,'EXECUTE'))),0,
  'browser roles cannot execute SECURITY DEFINER functions');
select ok(has_function_privilege('egvox_api','public.has_permission(text,uuid)','EXECUTE'),'FastAPI role keeps the RLS permission helper');
select ok(not exists(select 1 from pg_tables where schemaname='public' and not rowsecurity),'every public table has RLS enabled');
select * from finish();
rollback;
