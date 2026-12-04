-- Public landing statistics count registered records only (pending validation is excluded) and expose aggregates only.
begin;
select plan(9);

select ok(not has_function_privilege('anon','public.public_platform_stats()','EXECUTE')
  and not has_function_privilege('authenticated','public.public_platform_stats()','EXECUTE')
  and has_function_privilege('egvox_api','public.public_platform_stats()','EXECUTE')
  and not has_function_privilege('egvox_api','public._is_registered_freelancer(uuid)','EXECUTE'),'Statistics are served by the API role only');

create temp table base as select public.public_platform_stats() s;

-- Fixtures: registered contributor (ID), registered annotator+QA (US), and pending users that must not count.
insert into auth.users(id,email,email_confirmed_at) values
 ('25000000-0000-0000-0000-000000000001','s1@stats.test',now()),('25000000-0000-0000-0000-000000000002','s2@stats.test',now()),
 ('25000000-0000-0000-0000-000000000003','s3@stats.test',null),('25000000-0000-0000-0000-000000000004','s4@stats.test',now()),
 ('25000000-0000-0000-0000-000000000005','s5@stats.test',now());
update public.profiles set onboarding_completed_at=now(),country_code=case id when '25000000-0000-0000-0000-000000000001' then 'ID' else 'US' end
 where id in ('25000000-0000-0000-0000-000000000001','25000000-0000-0000-0000-000000000002','25000000-0000-0000-0000-000000000003','25000000-0000-0000-0000-000000000005');
update public.profiles set status='suspended' where id='25000000-0000-0000-0000-000000000005';
insert into public.user_role_assignments(user_id,role_id,organization_id,status) values
 ('25000000-0000-0000-0000-000000000001','freelancer_contributor',null,'active'),
 ('25000000-0000-0000-0000-000000000002','freelancer_annotator',null,'active'),('25000000-0000-0000-0000-000000000002','freelancer_qa_specialist',null,'active'),
 ('25000000-0000-0000-0000-000000000003','freelancer_contributor',null,'active'),   -- email not confirmed
 ('25000000-0000-0000-0000-000000000004','freelancer_contributor',null,'active'),   -- onboarding not completed
 ('25000000-0000-0000-0000-000000000005','freelancer_contributor',null,'active');   -- suspended account
insert into public.organizations(id,kind,legal_name,country_code,registration_identifier,business_email,industry,contact_person,
  authorized_representative,business_purpose,terms_accepted_at,terms_version,verification_status,created_by)
 select v.id,v.kind,v.name,v.cc,v.reg,'ops@stats.test','Synthetic','Synthetic','Synthetic','Isolated test only',now(),'test',v.st,
   '25000000-0000-0000-0000-000000000001'
 from (values ('25000000-0000-0000-0000-0000000000a1'::uuid,'vendor','Stats Vendor Approved','ID','STATS-V1','approved'),
  ('25000000-0000-0000-0000-0000000000a2'::uuid,'vendor','Stats Vendor Pending','ID','STATS-V2','under_review'),
  ('25000000-0000-0000-0000-0000000000a3'::uuid,'enterprise','Stats Enterprise Approved','US','STATS-E1','approved'),
  ('25000000-0000-0000-0000-0000000000a4'::uuid,'enterprise','Stats Enterprise Submitted','US','STATS-E2','submitted')) v(id,kind,name,cc,reg,st);

create temp table after as select public.public_platform_stats() s;
create function pg_temp.d(k text) returns numeric language sql as $$ select (a.s->>k)::numeric-(b.s->>k)::numeric from after a, base b $$;

select is(pg_temp.d('freelancers'),2::numeric,'Only registered freelancers count (unconfirmed, not onboarded and suspended are excluded)');
select is(pg_temp.d('video_contributors'),1::numeric,'Video contributors are counted by active role');
select is(pg_temp.d('data_annotators'),1::numeric,'Data annotators are counted by active role');
select is(pg_temp.d('qa_specialists'),1::numeric,'QA specialists are counted by active role');
select is(pg_temp.d('vendors'),1::numeric,'Only approved vendors count');
select is(pg_temp.d('enterprises'),1::numeric,'Only approved enterprise organizations count');
select ok((select (s->>'freelancer_countries')::int>=2 from after),'Countries of registered freelancers are counted');
select ok((select not (s ?| array['ids','names','emails','items']) from after),'Only aggregate numbers are exposed');

select * from finish();
rollback;
