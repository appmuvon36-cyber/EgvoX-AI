-- EgvoX Capture C7: signed catalogs of approved EN/ID guidance texts (FR-C-50, 93, 98). Publishing is the staff approval of the texts,
-- so no catalog is seeded here. Cooldowns and the choice of a catalog live in the Capture Profile. Voice stays off (OD-C6).
begin;

create table if not exists public.capture_prompt_catalogs (
 id uuid primary key,
 version integer not null unique check(version>=1),
 catalog jsonb not null check(jsonb_typeof(catalog)='object' and pg_column_size(catalog)<=262144),
 status text not null default 'draft' check(status in ('draft','published')),
 -- The signed envelope exactly as devices receive it.
 envelope jsonb check(envelope is null or jsonb_typeof(envelope)='object'),
 sha256 text check(sha256 ~ '^[0-9a-f]{64}$'),
 key_id text check(key_id ~ '^cap-[0-9]{6}-[0-9]{2}$'),
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 published_by uuid references public.profiles(id),
 published_at timestamptz,
 check((status='published')=(envelope is not null and sha256 is not null and key_id is not null and published_by is not null and published_at is not null))
);
create index if not exists capture_prompt_catalogs_created_idx on public.capture_prompt_catalogs(created_at desc,id desc);

create or replace function public.capture_prompt_catalog_guard() returns trigger language plpgsql set search_path=pg_catalog,public as $$
begin
 if tg_op='DELETE' then raise exception 'a capture prompt catalog cannot be deleted' using errcode='55000'; end if;
 if old.status='published' then raise exception 'a published capture prompt catalog is immutable' using errcode='55000'; end if;
 if new.id<>old.id or new.created_by<>old.created_by or new.created_at<>old.created_at then
   raise exception 'capture prompt catalog identity is immutable' using errcode='55000';
 end if;
 new.updated_at := now();
 return new;
end $$;
drop trigger if exists capture_prompt_catalogs_guard on public.capture_prompt_catalogs;
create trigger capture_prompt_catalogs_guard before update or delete on public.capture_prompt_catalogs
 for each row execute function public.capture_prompt_catalog_guard();

-- Outcome: ok, exists, not_found or immutable. FastAPI has checked the document against its schema.
create or replace function public.save_capture_prompt_catalog(p_id uuid,p_catalog jsonb,p_create boolean) returns text
language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_status text; v_version integer := (p_catalog->>'version')::int;
begin
 perform public.capture_require_staff('capture.profile.manage');
 if p_catalog->>'catalog_version_id' is distinct from p_id::text then
   raise exception 'the catalog must carry its own id' using errcode='22023';
 end if;
 perform pg_advisory_xact_lock(hashtextextended('capture_prompt_catalogs',0));
 select c.status into v_status from public.capture_prompt_catalogs c where c.id=p_id for update;
 if p_create and v_status is not null then return 'exists'; end if;
 if not p_create and v_status is null then return 'not_found'; end if;
 if v_status='published' then return 'immutable'; end if;
 if exists(select 1 from public.capture_prompt_catalogs c where c.version=v_version and c.id<>p_id) then return 'exists'; end if;
 if p_create then
   insert into public.capture_prompt_catalogs(id,version,catalog,created_by) values(p_id,v_version,p_catalog,auth.uid());
 else
   update public.capture_prompt_catalogs c set version=v_version,catalog=p_catalog where c.id=p_id;
 end if;
 perform public.capture_audit(case when p_create then 'capture.prompt_catalog_created' else 'capture.prompt_catalog_updated' end,'capture_prompt_catalog',p_id,
   jsonb_build_object('version',v_version));
 return 'ok';
end $$;

-- Outcome: ok, not_found or immutable. The signed payload must be exactly the stored draft.
create or replace function public.publish_capture_prompt_catalog(p_id uuid,p_envelope jsonb) returns text
language plpgsql security definer set search_path=pg_catalog,public as $$
declare c public.capture_prompt_catalogs; v_payload bytea; v_text text := translate(p_envelope->>'payload','-_','+/');
begin
 perform public.capture_require_staff('capture.profile.manage');
 select * into c from public.capture_prompt_catalogs x where x.id=p_id for update;
 if c.id is null then return 'not_found'; end if;
 if c.status='published' then return 'immutable'; end if;
 v_payload := decode(v_text||repeat('=',(4-length(v_text)%4)%4),'base64');
 if p_envelope->>'artifact_type' is distinct from 'prompt_catalog' or p_envelope->>'signature' is null
    or encode(sha256(v_payload),'hex') is distinct from p_envelope->>'sha256'
    or convert_from(v_payload,'UTF8')::jsonb is distinct from c.catalog then
   raise exception 'the signed payload does not match the stored catalog' using errcode='22023';
 end if;
 update public.capture_prompt_catalogs x set status='published',envelope=p_envelope,sha256=p_envelope->>'sha256',key_id=p_envelope->>'key_id',
   published_by=auth.uid(),published_at=now() where x.id=p_id;
 perform public.capture_audit('capture.prompt_catalog_published','capture_prompt_catalog',p_id,
   jsonb_build_object('version',c.version,'sha256',p_envelope->>'sha256','key_id',p_envelope->>'key_id'));
 return 'ok';
end $$;

-- The catalog that the profile of a task names, for a contributor who holds or held a slot of it.
create or replace function public.capture_task_prompt_catalog(p_task_id uuid) returns table(catalog_id uuid,envelope jsonb,key_id text)
language sql stable security definer set search_path=pg_catalog,public as $$
 select c.id,c.envelope,c.key_id from public.capture_tasks t join public.capture_profile_versions p on p.id=t.profile_version_id
  join public.capture_prompt_catalogs c on c.id::text=p.profile#>>'{guidance,prompt_catalog_version_id}' and c.status='published'
  where t.id=p_task_id and exists(select 1 from public.capture_task_reservations r where r.task_id=t.id and r.contributor_user_id=auth.uid())
$$;

alter table public.capture_prompt_catalogs enable row level security;
drop policy if exists capture_prompt_catalogs_read on public.capture_prompt_catalogs;
create policy capture_prompt_catalogs_read on public.capture_prompt_catalogs for select to egvox_api
 using ((select public.has_permission('capture.profile.manage',null)));

revoke all on public.capture_prompt_catalogs from public,anon,authenticated,egvox_api,egvox_worker;
grant select on public.capture_prompt_catalogs to egvox_api;
revoke all on function public.capture_prompt_catalog_guard(),public.save_capture_prompt_catalog(uuid,jsonb,boolean),
 public.publish_capture_prompt_catalog(uuid,jsonb),public.capture_task_prompt_catalog(uuid) from public,anon,authenticated,egvox_api,egvox_worker;
grant execute on function public.save_capture_prompt_catalog(uuid,jsonb,boolean),public.publish_capture_prompt_catalog(uuid,jsonb),
 public.capture_task_prompt_catalog(uuid) to egvox_api;

commit;
