begin;

alter table public.verification_cases
    add column if not exists idempotency_key_hash text,
    add column if not exists request_hash text;

do $$
begin
    if not exists (
        select 1 from pg_constraint
        where conrelid='public.verification_cases'::regclass
          and conname='verification_cases_idempotency_hash_check'
    ) then
        alter table public.verification_cases
            add constraint verification_cases_idempotency_hash_check
            check (
                (idempotency_key_hash is null or idempotency_key_hash ~ '^[0-9a-f]{64}$')
                and (request_hash is null or request_hash ~ '^[0-9a-f]{64}$')
                and ((idempotency_key_hash is null) = (request_hash is null))
            );
    end if;
end $$;

create unique index if not exists verification_cases_idempotency_actor_key_uidx
    on public.verification_cases(submitted_by,idempotency_key_hash)
    where idempotency_key_hash is not null;

comment on column public.verification_cases.idempotency_key_hash is
    'SHA-256 digest of the client Idempotency-Key; raw key is never persisted.';
comment on column public.verification_cases.request_hash is
    'SHA-256 digest of canonical request fields used to reject key reuse with a different payload.';

commit;
