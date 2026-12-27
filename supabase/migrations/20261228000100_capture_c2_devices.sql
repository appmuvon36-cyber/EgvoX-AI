-- EgvoX Capture C2: registered devices and attestation history (FR-C-03, FR-C-04, FR-C-95, FR-C-98; SEC-API-1, 2, 4, 5, 10).
-- A device row belongs to one account and is bound to the login session that registered it, so a device id alone proves
-- nothing. Clients reach these tables only through FastAPI (egvox_api), which writes only through the functions below.
-- An integrity result is a risk signal; no function here grants or refuses access because of it.
begin;

insert into public.permissions(id,description) values
 ('capture.device.manage','List registered Capture devices with their risk signals and revoke them')
on conflict(id) do update set description=excluded.description;
insert into public.role_permissions(role_id,permission_id)
select r.id,'capture.device.manage' from public.roles r where r.id='super_admin'
on conflict do nothing;

create table if not exists public.capture_devices (
 id uuid primary key default gen_random_uuid(),
 user_id uuid not null references public.profiles(id) on delete cascade,
 install_id uuid not null,
 session_id uuid,
 platform text not null check(platform in ('android','ios')),
 model text not null check(length(model) between 1 and 120),
 os_version text not null check(length(os_version) between 1 and 40),
 app_version text not null check(length(app_version) between 1 and 40),
 capabilities jsonb not null check(jsonb_typeof(capabilities)='object' and pg_column_size(capabilities)<=32768),
 integrity_status text not null default 'not_checked' check(integrity_status in ('not_checked','passed','failed','unavailable')),
 integrity_checked_at timestamptz,
 challenge_hash text check(challenge_hash is null or challenge_hash ~ '^[0-9a-f]{64}$'),
 challenge_expires_at timestamptz,
 -- True when staff had already revoked another device of the account: a new install id is easy to make (SEC-API-10).
 review_required boolean not null default false,
 registered_at timestamptz not null default now(),
 last_seen_at timestamptz not null default now(),
 revoked_at timestamptz,
 revoked_by uuid references public.profiles(id),
 revoked_source text check(revoked_source in ('user','staff','account_deleted')),
 revoke_reason text check(revoke_reason is null or length(revoke_reason) between 5 and 500),
 unique(user_id,install_id),
 check((integrity_status='not_checked')=(integrity_checked_at is null)),
 check((challenge_hash is null)=(challenge_expires_at is null)),
 check((revoked_at is null)=(revoked_source is null)),
 check(revoked_source is distinct from 'staff' or (revoke_reason is not null and revoked_by is not null))
);
create unique index if not exists capture_devices_session_idx on public.capture_devices(session_id) where session_id is not null;
create index if not exists capture_devices_registered_idx on public.capture_devices(registered_at desc,id desc);

create table if not exists public.capture_device_attestations (
 id bigint generated always as identity primary key,
 device_id uuid not null references public.capture_devices(id) on delete cascade,
 session_id uuid not null,
 provider text not null check(provider in ('play_integrity','app_attest')),
 status text not null check(status in ('passed','failed','unavailable')),
 reason text check(reason is null or reason ~ '^[a-z][a-z0-9_]{0,63}$'),
 -- Provider labels only (for example app and device recognition verdicts). The token itself is never stored.
 verdict jsonb not null default '{}'::jsonb check(jsonb_typeof(verdict)='object' and pg_column_size(verdict)<=4096),
 key_id text check(key_id is null or length(key_id) between 1 and 200),
 public_key bytea check(public_key is null or length(public_key)=65),
 created_at timestamptz not null default now(),
 check((status='passed')=(reason is null)),
 check((key_id is null)=(public_key is null)),
 check(key_id is null or (provider='app_attest' and status='passed'))
);
create index if not exists capture_device_attestations_device_idx on public.capture_device_attestations(device_id,created_at desc);
create index if not exists capture_device_attestations_key_idx on public.capture_device_attestations(key_id) where key_id is not null;

create or replace function public.capture_device_guard() returns trigger language plpgsql set search_path=pg_catalog,public as $$
begin
 if old.revoked_at is not null then raise exception 'a revoked capture device cannot be changed' using errcode='55000'; end if;
 if new.id<>old.id or new.user_id<>old.user_id or new.install_id<>old.install_id or new.registered_at<>old.registered_at then
   raise exception 'capture device identity is immutable' using errcode='55000';
 end if;
 return new;
end $$;
create or replace function public.capture_attestation_guard() returns trigger language plpgsql set search_path=pg_catalog,public as $$
begin raise exception 'capture_device_attestations rows are append-only' using errcode='55000'; end $$;
drop trigger if exists capture_devices_guard on public.capture_devices;
create trigger capture_devices_guard before update on public.capture_devices for each row execute function public.capture_device_guard();
drop trigger if exists capture_device_attestations_guard on public.capture_device_attestations;
create trigger capture_device_attestations_guard before update on public.capture_device_attestations
 for each row execute function public.capture_attestation_guard();

-- The verified token's session, for an active account. Every function below starts here.
create or replace function public.capture_session_id() returns uuid
language plpgsql stable security definer set search_path=pg_catalog,public as $$
declare v_session uuid := nullif(auth.jwt()->>'session_id','')::uuid;
begin
 if auth.uid() is null or v_session is null then raise exception 'authenticated session required' using errcode='42501'; end if;
 if not exists(select 1 from public.profiles where id=auth.uid() and status='active') then
   raise exception 'active user profile required' using errcode='42501';
 end if;
 return v_session;
end $$;

-- Register or refresh this installation and bind it to the current session. Outcome: 'ok' or 'revoked'.
create or replace function public.register_capture_device(
 p_install_id uuid,p_platform text,p_model text,p_os_version text,p_app_version text,p_capabilities jsonb,
 out device_id uuid,out outcome text
) language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_session uuid := public.capture_session_id(); v_uid uuid := auth.uid(); v_row public.capture_devices;
begin
 perform pg_advisory_xact_lock(hashtextextended('capture_device:'||v_uid::text,0));
 select * into v_row from public.capture_devices where user_id=v_uid and install_id=p_install_id for update;
 -- A revoked installation stays revoked, and a session whose device was revoked cannot enrol again under a new install id.
 if v_row.revoked_at is not null
    or exists(select 1 from public.capture_devices d where d.session_id=v_session and d.revoked_at is not null) then
   outcome := 'revoked'; return;
 end if;
 -- One session has one device: a reinstalled app takes the session over from its previous installation.
 update public.capture_devices d set session_id=null,challenge_hash=null,challenge_expires_at=null
   where d.session_id=v_session and d.install_id<>p_install_id;
 if v_row.id is null then
   insert into public.capture_devices(user_id,install_id,session_id,platform,model,os_version,app_version,capabilities,review_required)
     values(v_uid,p_install_id,v_session,p_platform,p_model,p_os_version,p_app_version,p_capabilities,
       exists(select 1 from public.capture_devices d where d.user_id=v_uid and d.revoked_source='staff'))
     returning id into device_id;
 elsif v_row.session_id is distinct from v_session or v_row.platform<>p_platform then
   -- An integrity result belongs to the session that proved it.
   update public.capture_devices d set session_id=v_session,platform=p_platform,model=p_model,os_version=p_os_version,
     app_version=p_app_version,capabilities=p_capabilities,last_seen_at=now(),integrity_status='not_checked',
     integrity_checked_at=null,challenge_hash=null,challenge_expires_at=null where d.id=v_row.id;
   device_id := v_row.id;
 else
   update public.capture_devices d set model=p_model,os_version=p_os_version,app_version=p_app_version,
     capabilities=p_capabilities,last_seen_at=now() where d.id=v_row.id;
   device_id := v_row.id;
 end if;
 outcome := 'ok';
end $$;

-- Gate for every Capture command: 'ok', 'revoked' or 'not_bound' (unknown, another account's, or another session's device).
create or replace function public.check_capture_device(p_device_id uuid) returns text
language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_session uuid := public.capture_session_id(); v_row public.capture_devices;
begin
 select * into v_row from public.capture_devices where id=p_device_id and user_id=auth.uid();
 if v_row.revoked_at is not null then return 'revoked'; end if;
 if v_row.id is null or v_row.session_id is distinct from v_session then return 'not_bound'; end if;
 if v_row.last_seen_at<now()-interval '1 minute' then
   update public.capture_devices set last_seen_at=now() where id=p_device_id and revoked_at is null;
 end if;
 return 'ok';
end $$;

-- Only the hash of the challenge is stored. A new challenge replaces the previous one.
create or replace function public.set_capture_attestation_challenge(p_device_id uuid,p_challenge_hash text) returns timestamptz
language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_expires timestamptz;
begin
 update public.capture_devices set challenge_hash=p_challenge_hash,challenge_expires_at=now()+interval '5 minutes'
   where id=p_device_id and user_id=auth.uid() and session_id=public.capture_session_id() and revoked_at is null
   returning challenge_expires_at into v_expires;
 if v_expires is null then raise exception 'active capture device required' using errcode='42501'; end if;
 return v_expires;
end $$;

create or replace function public.consume_capture_attestation_challenge(p_device_id uuid,p_challenge_hash text) returns boolean
language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_expires timestamptz;
begin
 select challenge_expires_at into v_expires from public.capture_devices
   where id=p_device_id and user_id=auth.uid() and session_id=public.capture_session_id() and revoked_at is null
     and challenge_hash=p_challenge_hash for update;
 if v_expires is null then return false; end if;
 update public.capture_devices set challenge_hash=null,challenge_expires_at=null where id=p_device_id;
 return v_expires>clock_timestamp();
end $$;

create or replace function public.record_capture_attestation(
 p_device_id uuid,p_provider text,p_status text,p_reason text,p_verdict jsonb,p_key_id text,p_public_key bytea
) returns text language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_session uuid := public.capture_session_id(); v_status text := p_status; v_reason text := p_reason;
 v_key text := p_key_id; v_public bytea := p_public_key;
begin
 perform 1 from public.capture_devices where id=p_device_id and user_id=auth.uid() and session_id=v_session and revoked_at is null for update;
 if not found then raise exception 'active capture device required' using errcode='42501'; end if;
 if v_key is not null then
   perform pg_advisory_xact_lock(hashtextextended('capture_attest_key:'||v_key,0));
   if exists(select 1 from public.capture_device_attestations a where a.key_id=v_key and a.device_id<>p_device_id) then
     v_status := 'failed'; v_reason := 'key_reused'; v_key := null; v_public := null;
   end if;
 end if;
 insert into public.capture_device_attestations(device_id,session_id,provider,status,reason,verdict,key_id,public_key)
   values(p_device_id,v_session,p_provider,v_status,v_reason,coalesce(p_verdict,'{}'::jsonb),v_key,v_public);
 update public.capture_devices set integrity_status=v_status,integrity_checked_at=now() where id=p_device_id;
 return v_status;
end $$;

-- Shared by both revocations; not executable by the API role. Ends the device's login session unless it is the caller's own.
create or replace function public.capture_device_revoke_internal(p_device_id uuid,p_source text,p_reason text) returns void
language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_row public.capture_devices; v_ended boolean := false;
begin
 select * into v_row from public.capture_devices where id=p_device_id for update;
 if v_row.revoked_at is not null then return; end if;
 update public.capture_devices set revoked_at=now(),revoked_by=auth.uid(),revoked_source=p_source,revoke_reason=p_reason,
   challenge_hash=null,challenge_expires_at=null where id=p_device_id;
 if v_row.session_id is not null and v_row.session_id is distinct from nullif(auth.jwt()->>'session_id','')::uuid then
   delete from auth.sessions where id=v_row.session_id and user_id=v_row.user_id;
   v_ended := found;
 end if;
 insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
   values(auth.uid(),'capture.device_revoked','capture_device',p_device_id,
     jsonb_strip_nulls(jsonb_build_object('source',p_source,'reason',p_reason,'device_user_id',v_row.user_id,'session_ended',v_ended)));
end $$;

-- 'ok' (also when it was already revoked), 'not_found', or 'revoked' when the caller's own device session was revoked.
create or replace function public.revoke_own_capture_device(p_device_id uuid) returns text
language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_session uuid := public.capture_session_id(); v_row public.capture_devices;
begin
 select * into v_row from public.capture_devices where id=p_device_id and user_id=auth.uid();
 if v_row.id is null then return 'not_found'; end if;
 if v_row.revoked_at is not null then return 'ok'; end if;
 if exists(select 1 from public.capture_devices d where d.session_id=v_session and d.revoked_at is not null) then return 'revoked'; end if;
 perform public.capture_device_revoke_internal(p_device_id,'user',null);
 return 'ok';
end $$;

-- has_permission also requires AAL2 with a recent TOTP for platform roles, so the database enforces the step-up too.
create or replace function public.admin_revoke_capture_device(p_device_id uuid,p_reason text) returns boolean
language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if not public.has_permission('capture.device.manage',null) then raise exception 'Insufficient permission' using errcode='42501'; end if;
 if p_reason is null or length(trim(p_reason)) not between 5 and 500 then raise exception 'a revocation reason is required' using errcode='22023'; end if;
 if not exists(select 1 from public.capture_devices where id=p_device_id) then return false; end if;
 perform public.capture_device_revoke_internal(p_device_id,'staff',trim(p_reason));
 return true;
end $$;

-- A deleted account keeps no usable device. Suspension needs nothing here: it already blocks every request and is reversible.
create or replace function public.capture_devices_follow_profile() returns trigger
language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if new.status='deleted' and old.status<>'deleted' then
   update public.capture_devices set revoked_at=now(),revoked_source='account_deleted',challenge_hash=null,challenge_expires_at=null
     where user_id=new.id and revoked_at is null;
 end if;
 return new;
end $$;
drop trigger if exists profiles_capture_devices on public.profiles;
create trigger profiles_capture_devices after update of status on public.profiles
 for each row execute function public.capture_devices_follow_profile();

alter table public.capture_devices enable row level security;
alter table public.capture_device_attestations enable row level security;
drop policy if exists capture_devices_read on public.capture_devices;
create policy capture_devices_read on public.capture_devices for select to egvox_api
 using (user_id=(select auth.uid()) or (select public.has_permission('capture.device.manage',null)));
drop policy if exists capture_device_attestations_read on public.capture_device_attestations;
create policy capture_device_attestations_read on public.capture_device_attestations for select to egvox_api
 using ((select public.has_permission('capture.device.manage',null)));

revoke all on public.capture_devices,public.capture_device_attestations from public,anon,authenticated,egvox_api,egvox_worker;
revoke all on sequence public.capture_device_attestations_id_seq from public,anon,authenticated;
-- session_id and the challenge hash are not readable by the API role.
grant select(id,user_id,install_id,platform,model,os_version,app_version,capabilities,integrity_status,integrity_checked_at,
 review_required,registered_at,last_seen_at,revoked_at,revoked_by,revoked_source,revoke_reason) on public.capture_devices to egvox_api;
grant select(id,device_id,provider,status,reason,verdict,created_at) on public.capture_device_attestations to egvox_api;

revoke all on function public.capture_device_guard(),public.capture_attestation_guard(),public.capture_session_id(),
 public.capture_devices_follow_profile(),public.capture_device_revoke_internal(uuid,text,text),
 public.register_capture_device(uuid,text,text,text,text,jsonb),public.check_capture_device(uuid),
 public.set_capture_attestation_challenge(uuid,text),public.consume_capture_attestation_challenge(uuid,text),
 public.record_capture_attestation(uuid,text,text,text,jsonb,text,bytea),public.revoke_own_capture_device(uuid),
 public.admin_revoke_capture_device(uuid,text) from public,anon,authenticated,egvox_api;
grant execute on function public.register_capture_device(uuid,text,text,text,text,jsonb),public.check_capture_device(uuid),
 public.set_capture_attestation_challenge(uuid,text),public.consume_capture_attestation_challenge(uuid,text),
 public.record_capture_attestation(uuid,text,text,text,jsonb,text,bytea),public.revoke_own_capture_device(uuid),
 public.admin_revoke_capture_device(uuid,text) to egvox_api;

commit;
