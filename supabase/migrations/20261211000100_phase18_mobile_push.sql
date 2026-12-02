-- Phase 18 — Native Android & iOS: push notifications for the Expo app (Master PRD v1.3 Phase 18 "Notifications").
-- Devices register Expo push tokens for the signed-in user through FastAPI; the push worker (egvox_worker) delivers new in-app
-- notifications to the recipient's active devices once, records each delivery, and revokes tokens the push service reports as
-- no longer registered. Push content is the same notification the user already sees in the app (no extra personal data).
begin;

create table if not exists public.device_push_tokens (
 id uuid primary key default gen_random_uuid(),
 user_id uuid not null references public.profiles(id) on delete cascade,
 token text not null unique check(token ~ '^(ExponentPushToken|ExpoPushToken)\[[A-Za-z0-9_-]{10,200}\]$'),
 platform text not null check(platform in ('ios','android')),
 device_name text check(device_name is null or length(device_name)<=120),
 status text not null default 'active' check(status in ('active','revoked')),
 created_at timestamptz not null default now(),
 last_seen_at timestamptz not null default now(),
 revoked_at timestamptz,
 revoked_reason text check(revoked_reason is null or revoked_reason in ('user_signed_out','user_disabled','device_not_registered','reassigned')),
 check((status='revoked')=(revoked_at is not null))
);
create index if not exists device_push_tokens_user_idx on public.device_push_tokens(user_id) where status='active';

create table if not exists public.push_deliveries (
 id bigint generated always as identity primary key,
 notification_id uuid not null references public.notifications(id) on delete cascade,
 token_id uuid not null references public.device_push_tokens(id) on delete cascade,
 status text not null default 'queued' check(status in ('queued','sent','failed')),
 attempts int not null default 0 check(attempts between 0 and 10),
 provider_ticket text check(provider_ticket is null or length(provider_ticket)<=200),
 last_error text check(last_error is null or length(last_error)<=300),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 unique(notification_id,token_id)
);
create index if not exists push_deliveries_status_idx on public.push_deliveries(status,updated_at) where status='queued';

-- Register / refresh a device for the current user. A token moves to the new user when another account signs in on the device.
create or replace function public.register_push_token(p_token text,p_platform text,p_device_name text) returns uuid
language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_id uuid; v_owner uuid;
begin
 if auth.uid() is null then raise exception 'authentication required' using errcode='42501'; end if;
 if not exists(select 1 from public.profiles where id=auth.uid() and status='active') then raise exception 'active user profile required' using errcode='42501'; end if;
 select id,user_id into v_id,v_owner from public.device_push_tokens where token=p_token for update;
 if v_id is null then
   insert into public.device_push_tokens(user_id,token,platform,device_name) values(auth.uid(),p_token,p_platform,nullif(trim(coalesce(p_device_name,'')),''))
     returning id into v_id;
 else
   update public.device_push_tokens set user_id=auth.uid(),platform=p_platform,device_name=nullif(trim(coalesce(p_device_name,'')),''),status='active',
     revoked_at=null,revoked_reason=null,last_seen_at=now(),created_at=case when v_owner<>auth.uid() then now() else created_at end where id=v_id;
 end if;
 return v_id;
end $$;

create or replace function public.revoke_push_token(p_token text) returns boolean
language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if auth.uid() is null then raise exception 'authentication required' using errcode='42501'; end if;
 update public.device_push_tokens set status='revoked',revoked_at=now(),revoked_reason='user_signed_out'
   where token=p_token and user_id=auth.uid() and status='active';
 return found;
end $$;
revoke all on function public.register_push_token(text,text,text),public.revoke_push_token(text) from public,anon,authenticated;
grant execute on function public.register_push_token(text,text,text),public.revoke_push_token(text) to egvox_api;

-- Suspended or erased accounts stop receiving pushes.
create or replace function public.push_tokens_follow_profile() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if new.status<>'active' and old.status='active' then
   update public.device_push_tokens set status='revoked',revoked_at=now(),revoked_reason='user_disabled' where user_id=new.id and status='active';
 end if;
 return new;
end $$;
revoke all on function public.push_tokens_follow_profile() from public,anon,authenticated;
drop trigger if exists profiles_push_tokens on public.profiles;
create trigger profiles_push_tokens after update of status on public.profiles for each row execute function public.push_tokens_follow_profile();

alter table public.device_push_tokens enable row level security;
alter table public.push_deliveries enable row level security;
drop policy if exists device_push_tokens_own on public.device_push_tokens;
create policy device_push_tokens_own on public.device_push_tokens for select to egvox_api using (user_id=auth.uid());
drop policy if exists device_push_tokens_worker on public.device_push_tokens;
create policy device_push_tokens_worker on public.device_push_tokens for all to egvox_worker using (true) with check (true);
drop policy if exists push_deliveries_worker on public.push_deliveries;
create policy push_deliveries_worker on public.push_deliveries for all to egvox_worker using (true) with check (true);
drop policy if exists notifications_push_worker on public.notifications;
create policy notifications_push_worker on public.notifications for select to egvox_worker using (true);
drop policy if exists user_preferences_push_worker on public.user_preferences;
create policy user_preferences_push_worker on public.user_preferences for select to egvox_worker using (true);

revoke all on public.device_push_tokens,public.push_deliveries from anon,authenticated,egvox_api;
grant select on public.device_push_tokens to egvox_api;
grant select,update on public.device_push_tokens to egvox_worker;
grant select,insert,update on public.push_deliveries to egvox_worker;
grant usage on sequence public.push_deliveries_id_seq to egvox_worker;
grant select(id,recipient_user_id,title,body,resource_type,resource_id,created_at) on public.notifications to egvox_worker;
grant select(user_id,locale) on public.user_preferences to egvox_worker;

commit;
