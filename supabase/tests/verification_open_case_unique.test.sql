-- One open verification case per subject and case type (migration 20261224000100).
begin;
select plan(5);

select ok(exists(select 1 from pg_indexes where schemaname='public' and indexname='verification_cases_one_open_uidx'
  and indexdef ilike 'create unique index%' and indexdef ilike '%submitted%under_review%'),'Open cases are unique per subject and case type');

insert into auth.users(id,email) values ('27000000-0000-0000-0000-000000000001','dup@verify.test');
insert into public.verification_cases(subject_type,subject_id,case_type,status,submitted_by,submitted_at)
  values ('freelancer','27000000-0000-0000-0000-000000000001','identity_and_capability','submitted','27000000-0000-0000-0000-000000000001',now());

select throws_ok($$insert into public.verification_cases(subject_type,subject_id,case_type,status,submitted_by,submitted_at)
  values ('freelancer','27000000-0000-0000-0000-000000000001','identity_and_capability','submitted','27000000-0000-0000-0000-000000000001',now())$$,
  '23505',null,'A second open case for the same subject is refused');

select lives_ok($$insert into public.verification_cases(subject_type,subject_id,case_type,status,submitted_by)
  values ('freelancer','27000000-0000-0000-0000-000000000001','identity_and_capability','draft','27000000-0000-0000-0000-000000000001')$$,
  'Drafts are not limited');

select lives_ok($$insert into public.verification_cases(subject_type,subject_id,case_type,status,submitted_by,submitted_at)
  values ('freelancer','27000000-0000-0000-0000-000000000001','other_case','submitted','27000000-0000-0000-0000-000000000001',now())$$,
  'Another case type may be open at the same time');

update public.verification_cases set status='rejected' where subject_id='27000000-0000-0000-0000-000000000001' and case_type='identity_and_capability' and status='submitted';
select lives_ok($$insert into public.verification_cases(subject_type,subject_id,case_type,status,submitted_by,submitted_at)
  values ('freelancer','27000000-0000-0000-0000-000000000001','identity_and_capability','submitted','27000000-0000-0000-0000-000000000001',now())$$,
  'After a decision the subject can submit again');

select * from finish();
rollback;
