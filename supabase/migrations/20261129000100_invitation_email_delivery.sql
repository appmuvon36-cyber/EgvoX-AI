begin;

create table if not exists public.organization_invitation_deliveries (
    id uuid primary key default gen_random_uuid(),
    invitation_id uuid not null unique references public.organization_invitations(id) on delete cascade,
    status text not null default 'pending'
        check (status in ('pending','sent','failed')),
    attempt_count smallint not null default 0 check (attempt_count between 0 and 5),
    last_error_code text check (last_error_code is null or last_error_code ~ '^[a-z0-9_]{1,64}$'),
    last_attempt_at timestamptz,
    sent_at timestamptz,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create index if not exists organization_invitation_deliveries_status_idx
    on public.organization_invitation_deliveries(status, updated_at)
    where status in ('pending','failed');

alter table public.organization_invitation_deliveries enable row level security;
create policy invitation_delivery_backend_all on public.organization_invitation_deliveries
    for all to egvox_api using (true) with check (true);
revoke all on public.organization_invitation_deliveries from public, anon, authenticated;
grant select, insert, update on public.organization_invitation_deliveries to egvox_api;

comment on table public.organization_invitation_deliveries is
    'Backend-only invitation delivery status. Never stores invitation tokens, URLs, message bodies, SMTP credentials or provider responses.';

commit;
