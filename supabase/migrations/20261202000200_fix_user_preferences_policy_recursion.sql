-- Defect fix (Phase 02 identity, found while building Phase 14): switching the active organization failed with
-- "infinite recursion detected in policy for relation user_preferences". The preferences_self WITH CHECK queried
-- resource_assignments, whose policy reads profiles, whose policy reads user_preferences again. The assignment check now
-- runs in a SECURITY DEFINER helper restricted to the server role, so the policy chain no longer re-enters
-- user_preferences. Authorization is unchanged: the caller must be an active member, hold organization.read for that
-- organization, or have an active resource assignment in it. Ordered and idempotent.
begin;

create or replace function public.has_active_resource_assignment(p_organization_id uuid) returns boolean
language sql stable security definer set search_path=pg_catalog,public as $$
 select exists(select 1 from public.resource_assignments ra join public.profiles p on p.id=ra.user_id
   where ra.user_id=auth.uid() and ra.organization_id=p_organization_id and ra.status='active' and p.status='active')
$$;
revoke all on function public.has_active_resource_assignment(uuid) from public,anon,authenticated;
grant execute on function public.has_active_resource_assignment(uuid) to egvox_api;

drop policy if exists preferences_self on public.user_preferences;
create policy preferences_self on public.user_preferences for all to authenticated,egvox_api
  using (user_id=auth.uid())
  with check (user_id=auth.uid() and (active_organization_id is null or public.is_active_org_member(active_organization_id)
    or public.has_permission('organization.read',active_organization_id) or public.has_active_resource_assignment(active_organization_id)));

commit;
