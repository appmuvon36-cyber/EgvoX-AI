-- Onboarding reminders: space the two reminders at least 48 hours apart.
-- An account first reminded close to the 72-hour mark (for example 71 hours after sign-up) would otherwise get the second
-- reminder within minutes of the first. The claim function now skips a user who got a reminder of the same kind in the last
-- 48 hours. Everything else in 20261223000100 is unchanged.

begin;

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
     -- The second reminder never follows the first one by less than 48 hours.
     and not exists(select 1 from public.onboarding_auto_reminders x where x.user_id=d.id and x.kind=d.kind and x.created_at>now()-interval '48 hours')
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

revoke all on function public.onboarding_reminders_claim(int) from public, anon, authenticated;
grant execute on function public.onboarding_reminders_claim(int) to egvox_worker;

commit;
