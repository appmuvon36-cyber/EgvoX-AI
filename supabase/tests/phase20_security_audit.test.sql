-- Phase 20 permission / RLS audit: invariants that must hold for every current and future migration.
begin;
create extension if not exists pgtap;
select plan(9);

select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.prosecdef
  and not exists(select 1 from unnest(coalesce(p.proconfig,'{}')) c where c like 'search_path=%')),0,
  'every SECURITY DEFINER function pins its search_path (no search-path hijacking)');
select is((select count(*)::int from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.prosecdef
  and has_function_privilege('public',p.oid,'EXECUTE')),0,'no SECURITY DEFINER function is executable by PUBLIC');
select is((select count(*)::int from pg_tables where schemaname='public' and rowsecurity
  and not exists(select 1 from pg_policies pp where pp.schemaname='public' and pp.tablename=pg_tables.tablename)
  and tablename not in ('identity_rate_limits','enterprise_invoice_sequences','enterprise_credit_note_sequences')),0,
  'every RLS table has explicit policies (deny-by-default tables are the documented sequence/rate-limit tables)');
select is((select count(*)::int from pg_policies where schemaname='public' and 'public'=any(roles)),0,'no policy targets the PUBLIC pseudo-role');
select is((select count(*)::int from pg_policies where schemaname='public' and ('anon'=any(roles))
  and coalesce(qual,'') in ('true','') and cmd<>'SELECT'),0,'anonymous role has no unconditional write policy');
select is((select count(*)::int from information_schema.role_table_grants where table_schema='public' and grantee='PUBLIC'),0,
  'PUBLIC holds no table privileges');
select ok(not has_schema_privilege('anon','public','CREATE') and not has_schema_privilege('authenticated','public','CREATE'),
  'browser roles cannot create objects in public');
select is((select count(*)::int from pg_roles where rolname in ('egvox_api','egvox_payments','egvox_worker') and (rolsuper or rolbypassrls or rolcreaterole)),0,
  'application roles are not superuser, cannot bypass RLS and cannot create roles');
select is((select count(*)::int from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind='v'
  and (has_table_privilege('anon',c.oid,'SELECT') or has_table_privilege('authenticated',c.oid,'SELECT'))),0,'browser roles cannot read public views');

select * from finish();
rollback;
