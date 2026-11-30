-- EgvoX security hardening: browser roles (anon, authenticated) get no direct access to business tables or
-- privileged functions. All business reads/writes go through FastAPI as egvox_api (AGENTS.md §4–5); browsers use
-- Supabase only for Auth. Found on the hosted project by the Supabase security advisor after Phase 03–09 were
-- applied: Phase 01 tables still carried SELECT for authenticated, identity_rate_limits carried Supabase's default
-- full privileges for anon/authenticated (including TRUNCATE), and four SECURITY DEFINER RLS helpers were callable
-- through /rest/v1/rpc. Ordered and idempotent.
begin;

-- 1. Tables, views and sequences in public: revoke everything from browser roles.
do $$
declare r record;
begin
  for r in select c.relname, c.relkind from pg_class c join pg_namespace n on n.oid=c.relnamespace
           where n.nspname='public' and c.relkind in ('r','p','v','m','S') loop
    if r.relkind='S' then
      execute format('revoke all on sequence public.%I from anon, authenticated', r.relname);
    else
      execute format('revoke all on table public.%I from anon, authenticated', r.relname);
    end if;
  end loop;
end $$;

-- 2. Functions in public: browser roles cannot execute SECURITY DEFINER functions. RLS helpers stay executable by the
-- server roles whose policies call them.
do $$
declare r record;
begin
  for r in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid=p.pronamespace
           where n.nspname='public' and p.prosecdef loop
    execute format('revoke execute on function %s from public, anon, authenticated', r.sig);
  end loop;
end $$;
grant execute on function public.has_permission(text,uuid), public.is_active_org_member(uuid),
  public.organization_owner_role_valid(uuid,text), public.has_resource_permission(text,text,uuid,uuid)
  to egvox_api;

-- 3. Prevent regressions: objects created later by the migration owner are not granted to browser roles by default.
alter default privileges in schema public revoke all on tables from anon, authenticated;
alter default privileges in schema public revoke all on sequences from anon, authenticated;
alter default privileges in schema public revoke execute on functions from public, anon, authenticated;

commit;
