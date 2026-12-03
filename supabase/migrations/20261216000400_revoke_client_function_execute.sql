-- Security hardening: no public-schema function is executable by browser roles.
-- PostgreSQL grants EXECUTE to PUBLIC on every new function. These eight trigger functions kept that default, so anon and
-- authenticated could name them (they cannot be called outside a trigger, but the grant is unnecessary surface).
-- Triggers keep working: EXECUTE is checked when a trigger is created, not when it fires.
begin;
do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid=p.pronamespace
           where n.nspname='public' and p.prokind='f'
             and (has_function_privilege('anon',p.oid,'EXECUTE') or has_function_privilege('authenticated',p.oid,'EXECUTE'))
  loop
    execute format('revoke execute on function %s from public, anon, authenticated', f.sig);
  end loop;
end $$;
commit;
