-- Automatic reminders for accounts that have not finished registering (owner request 2026-12-04).
-- * Two kinds:
--   - confirm_email: the email address is not confirmed. The worker asks Supabase Auth to resend its own confirmation email
--     (a fresh link). No in-app notification is created, because the user cannot sign in yet.
--   - complete_onboarding: the email is confirmed but onboarding is not finished. The worker creates the fixed, localized
--     in-app notification (the same template as the Super Admin reminder) and sends a best-effort email.
-- * Schedule: at most two reminders per kind, the first 24 hours after sign-up and the second 72 hours after sign-up. Only
--   accounts created in the last 30 days are reminded. Suspended or deleted accounts are skipped, as are platform staff and
--   organization members (complete_onboarding only). A user who got a manual reminder of the same kind in the last 24 hours
--   is not reminded again.
-- * Structured system messages only (no free-form messaging, AGENTS.md §2). Rows are claimed by the worker role
--   (egvox_worker) through SECURITY DEFINER functions. Clients have no access.

begin;

create table if not exists public.onboarding_auto_reminders (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  kind text not null check (kind in ('confirm_email','complete_onboarding')),
  step smallint not null check (step in (1,2)),
  locale text not null default 'en' check (locale in ('en','id')),
  notification_id uuid references public.notifications(id) on delete set null,
  delivery_status text not null default 'pending' check (delivery_status in ('pending','sent','failed','skipped')),
  delivery_error_code text,
  created_at timestamptz not null default now(),
  delivered_at timestamptz,
  unique (user_id, kind, step)
);
create index if not exists onboarding_auto_reminders_pending_idx on public.onboarding_auto_reminders(created_at) where delivery_status='pending';
create index if not exists onboarding_auto_reminders_notification_idx on public.onboarding_auto_reminders(notification_id);
alter table public.onboarding_auto_reminders enable row level security;
revoke all on public.onboarding_auto_reminders from public, anon, authenticated;
-- Writes happen only inside the SECURITY DEFINER functions below; the API role may read rows only with identity authority.
grant select on public.onboarding_auto_reminders to egvox_api;
create policy onboarding_auto_reminders_identity_read on public.onboarding_auto_reminders for select to egvox_api
 using (public.has_permission('platform.identity.manage',null));

-- Claims due reminders: records one row per (user, kind, step) and returns what the worker needs to deliver it.
create or replace function public.onboarding_reminders_claim(p_limit int default 25) returns jsonb language plpgsql security definer
set search_path=pg_catalog,public,auth as $$
declare v_out jsonb := '[]'::jsonb; r record; v_copy jsonb; v_notification uuid; v_id uuid;
begin
 for r in
   with cand as (
     select p.id, u.email, coalesce(case when up.locale like 'id%' then 'id' end,'en') locale, u.created_at signed_up,
            case when u.email_confirmed_at is null then 'confirm_email' else 'complete_onboarding' end kind
     from public.profiles p join auth.users u on u.id=p.id left join public.user_preferences up on up.user_id=p.id
     where p.status='active' and p.onboarding_completed_at is null and u.email is not null
       and u.created_at > now()-interval '30 days' and u.created_at <= now()-interval '24 hours'
       and not exists(select 1 from public.user_role_assignments a join public.roles ro on ro.id=a.role_id
                      where a.user_id=p.id and a.status='active' and ro.scope='platform')
   ), due as (
     select c.*, case when c.signed_up <= now()-interval '72 hours' then 2 else 1 end step from cand c
     where (c.kind='confirm_email'
            or not exists(select 1 from public.organization_members m where m.user_id=c.id and m.status in ('invited','active')))
   )
   select d.* from due d
   where not exists(select 1 from public.onboarding_auto_reminders x where x.user_id=d.id and x.kind=d.kind and x.step>=d.step)
     and not exists(select 1 from public.admin_reminders a where a.recipient_user_id=d.id and a.kind='complete_onboarding'
                    and d.kind='complete_onboarding' and a.created_at>now()-interval '24 hours')
   order by d.signed_up limit greatest(1,least(p_limit,100))
 loop
   v_notification := null; v_copy := null; v_id := null;
   if r.kind='complete_onboarding' then
     v_copy := public._admin_reminder_copy('complete_onboarding', r.locale);
     insert into public.notifications(recipient_user_id,event_type,title,body)
       values(r.id,'system.reminder.complete_onboarding',v_copy->>'title',v_copy->>'body') returning id into v_notification;
   end if;
   -- A missed first step is not sent late: when the second step is due, only the second step is recorded.
   insert into public.onboarding_auto_reminders(user_id,kind,step,locale,notification_id)
     values(r.id,r.kind,r.step,r.locale,v_notification) on conflict (user_id,kind,step) do nothing returning id into v_id;
   if v_id is not null then
     v_out := v_out || jsonb_build_array(jsonb_build_object('id',v_id,'kind',r.kind,'step',r.step,'locale',r.locale,'email',r.email,
       'title',v_copy->>'title','body',v_copy->>'body'));
   end if;
 end loop;
 return v_out;
end $$;

create or replace function public.onboarding_reminder_record(p_id uuid, p_status text, p_error_code text default null) returns void
language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if p_status not in ('sent','failed','skipped') then raise exception 'unsupported delivery status' using errcode='22023'; end if;
 update public.onboarding_auto_reminders set delivery_status=p_status, delivery_error_code=left(p_error_code,60), delivered_at=now()
  where id=p_id and delivery_status='pending';
end $$;

revoke all on function public.onboarding_reminders_claim(int), public.onboarding_reminder_record(uuid,text,text) from public, anon, authenticated;
grant execute on function public.onboarding_reminders_claim(int), public.onboarding_reminder_record(uuid,text,text) to egvox_worker;

commit;
