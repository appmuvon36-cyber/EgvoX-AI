-- One open verification case per subject and case type (owner-approved cleanup, 2026-12-04).
-- Before the onboarding form gave visible feedback, users pressed Submit several times and each press queued a new
-- `submitted` case for the same subject. This migration:
--  1. keeps the earliest open case of each (subject_type, subject_id, case_type) group, moves any documents of the
--     later duplicates onto it, records an audit event per removed duplicate, and deletes the duplicates;
--  2. adds a partial unique index so the database itself refuses a second open case (the API already returns the open
--     case; the index closes the concurrent-request race).
-- Only cases in `submitted`/`under_review` are touched. Decided cases (approved, rejected, changes_requested, ...) and
-- drafts are kept as history.

begin;

create temp table _dup_cases on commit drop as
with ranked as (
  select id, subject_type, subject_id, case_type,
         first_value(id) over w keep_id,
         row_number() over w rn
  from public.verification_cases
  where status in ('submitted','under_review')
  window w as (partition by subject_type, subject_id, case_type
               order by (status='under_review') desc, coalesce(submitted_at,created_at), created_at, id)
)
select id, keep_id, subject_type, subject_id, case_type from ranked where rn > 1;

update public.verification_documents d set case_id = x.keep_id
  from _dup_cases x where d.case_id = x.id;

insert into public.audit_events(actor_user_id, action, target_type, target_id, metadata)
select null, 'verification.duplicate_removed', 'verification_case', x.id,
       jsonb_build_object('kept_case_id', x.keep_id, 'subject_type', x.subject_type, 'case_type', x.case_type,
                          'reason', 'duplicate open case from repeated submit')
from _dup_cases x;

delete from public.verification_cases c using _dup_cases x where c.id = x.id;

create unique index if not exists verification_cases_one_open_uidx
  on public.verification_cases(subject_type, subject_id, case_type)
  where status in ('submitted','under_review');

commit;
