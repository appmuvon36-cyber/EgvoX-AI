-- Phase 02 RLS recursion fix: keep membership policy independent of profiles RLS.
-- profiles_select_self reads organization_members; members_read must not read profiles.
begin;

drop policy if exists members_read on public.organization_members;
create policy members_read on public.organization_members
for select to authenticated, egvox_api
using (
  auth.uid() is not null
  and (
    user_id = auth.uid()
    or (
      exists (
        select 1
        from public.user_preferences up
        where up.user_id = auth.uid()
          and up.active_organization_id = organization_id
      )
      and public.has_permission('organization.members.read', organization_id)
    )
  )
);

commit;
