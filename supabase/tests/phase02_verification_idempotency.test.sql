create extension if not exists pgtap with schema extensions;
begin;
select plan(4);
select has_column('public','verification_cases','idempotency_key_hash','verification idempotency key digest exists');
select has_column('public','verification_cases','request_hash','verification request digest exists');
select ok(exists(select 1 from pg_indexes where schemaname='public' and indexname='verification_cases_idempotency_actor_key_uidx' and indexdef ilike 'create unique index%'),'idempotency key is unique per submitter');
select ok(exists(select 1 from pg_constraint where conrelid='public.verification_cases'::regclass and conname='verification_cases_idempotency_hash_check'),'idempotency digests are constrained to SHA-256 hex');
select * from finish();
rollback;
