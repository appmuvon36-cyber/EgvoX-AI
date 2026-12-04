-- Automatic onboarding reminders: who is reminded, when, how often, and who may run them.
begin;
select plan(11);

select ok(not has_function_privilege('anon','public.onboarding_reminders_claim(integer)','EXECUTE')
  and not has_function_privilege('authenticated','public.onboarding_reminders_claim(integer)','EXECUTE')
  and not has_function_privilege('egvox_api','public.onboarding_reminders_claim(integer)','EXECUTE')
  and has_function_privilege('egvox_worker','public.onboarding_reminders_claim(integer)','EXECUTE')
  and has_function_privilege('egvox_worker','public.onboarding_reminder_record(uuid,text,text)','EXECUTE'),'Only the worker role can claim and record reminders');

-- Fixtures (isolated test users):
--  r1 unconfirmed, 30 h old  -> confirm_email step 1
--  r2 confirmed, 30 h old    -> complete_onboarding step 1 (Indonesian)
--  r3 confirmed, 80 h old    -> complete_onboarding step 2 only
--  r4 confirmed, 2 h old     -> too early
--  r5 onboarded, 30 h old    -> nothing to do
--  r6 suspended, 30 h old    -> skipped
--  r7 staff, 30 h old        -> skipped
--  r8 confirmed, 40 days old -> outside the 30-day window
insert into auth.users(id,email,email_confirmed_at,created_at) values
 ('26000000-0000-0000-0000-000000000001','r1@remind.test',null,now()-interval '30 hours'),
 ('26000000-0000-0000-0000-000000000002','r2@remind.test',now(),now()-interval '30 hours'),
 ('26000000-0000-0000-0000-000000000003','r3@remind.test',now(),now()-interval '80 hours'),
 ('26000000-0000-0000-0000-000000000004','r4@remind.test',now(),now()-interval '2 hours'),
 ('26000000-0000-0000-0000-000000000005','r5@remind.test',now(),now()-interval '30 hours'),
 ('26000000-0000-0000-0000-000000000006','r6@remind.test',now(),now()-interval '30 hours'),
 ('26000000-0000-0000-0000-000000000007','r7@remind.test',now(),now()-interval '30 hours'),
 ('26000000-0000-0000-0000-000000000008','r8@remind.test',now(),now()-interval '40 days');
update public.profiles set onboarding_completed_at=now() where id='26000000-0000-0000-0000-000000000005';
update public.profiles set status='suspended' where id='26000000-0000-0000-0000-000000000006';
insert into public.user_role_assignments(user_id,role_id,organization_id,status) values ('26000000-0000-0000-0000-000000000007','data_operations',null,'active');
insert into public.user_preferences(user_id,locale) values ('26000000-0000-0000-0000-000000000002','id')
  on conflict (user_id) do update set locale=excluded.locale;

create temp table claimed as
  select x from jsonb_array_elements(public.onboarding_reminders_claim(100)) x
  where x->>'email' like '%@remind.test';

select is((select count(*)::int from claimed),3,'Exactly the three due accounts are reminded');
select ok(exists(select 1 from claimed where x->>'email'='r1@remind.test' and x->>'kind'='confirm_email' and (x->>'step')::int=1 and x->>'title' is null),
  'An unconfirmed account gets a confirmation resend, without an in-app notification');
select ok(exists(select 1 from claimed where x->>'email'='r2@remind.test' and x->>'kind'='complete_onboarding' and x->>'locale'='id'
  and x->>'title'='Lengkapi onboarding EgvoX Anda'),'A confirmed account gets the localized onboarding reminder');
select ok(exists(select 1 from claimed where x->>'email'='r3@remind.test' and (x->>'step')::int=2)
  and not exists(select 1 from public.onboarding_auto_reminders where user_id='26000000-0000-0000-0000-000000000003' and step=1),
  'After 72 hours only the second reminder is recorded');
select is((select count(*)::int from public.notifications where recipient_user_id in ('26000000-0000-0000-0000-000000000002','26000000-0000-0000-0000-000000000003')
  and event_type='system.reminder.complete_onboarding'),2,'Onboarding reminders create one in-app notification each');

select is((select count(*)::int from jsonb_array_elements(public.onboarding_reminders_claim(100)) x where x->>'email' like '%@remind.test'),0,
  'A second run in the same window sends nothing (idempotent)');

update auth.users set created_at=now()-interval '80 hours' where id='26000000-0000-0000-0000-000000000002';
select is((select count(*)::int from jsonb_array_elements(public.onboarding_reminders_claim(100)) x where x->>'email'='r2@remind.test'),0,
  'The second reminder waits at least 48 hours after the first');
update public.onboarding_auto_reminders set created_at=now()-interval '49 hours' where user_id='26000000-0000-0000-0000-000000000002';
select is((select count(*)::int from jsonb_array_elements(public.onboarding_reminders_claim(100)) x where x->>'email'='r2@remind.test' and (x->>'step')::int=2),1,
  'The second reminder follows after 72 hours');
select is((select count(*)::int from jsonb_array_elements(public.onboarding_reminders_claim(100)) x where x->>'email' like '%@remind.test'),0,
  'No more than two reminders per kind');

select public.onboarding_reminder_record((select (x->>'id')::uuid from claimed where x->>'email'='r1@remind.test'),'sent');
select is((select delivery_status from public.onboarding_auto_reminders where user_id='26000000-0000-0000-0000-000000000001'),'sent','Delivery outcome is recorded');

select * from finish();
rollback;
