-- EgvoX Capture C6: the registry of on-device model files and signed model bundles, and their revocation (FR-C-41, 45, 94, 98).
-- It holds which files exist and which bundle was signed. It selects no model and turns no detection on (OD-C1). FastAPI reads under
-- RLS and writes only through the functions below. The files are private and phones get short-lived addresses from FastAPI.
begin;

insert into public.permissions(id,description) values
 ('capture.model.manage','Register, publish and revoke on-device detection models')
on conflict(id) do update set description=excluded.description;
insert into public.role_permissions(role_id,permission_id)
select r.id,'capture.model.manage' from public.roles r where r.id in ('data_operations','super_admin')
on conflict do nothing;

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
 values('capture-models-private','capture-models-private',false,268435456,array['application/octet-stream'])
on conflict(id) do nothing;
do $$ begin
 if exists(select 1 from storage.buckets where id='capture-models-private' and public) then
   raise exception 'capture-models-private must be private';
 end if;
end $$;

-- Tables -------------------------------------------------------------------------------------------------------------------
-- The object key is models/<sha256>. A file counts only after the server has read it and verified its hash.
create table if not exists public.capture_model_files (
 sha256 text primary key check(sha256 ~ '^[0-9a-f]{64}$'),
 id uuid not null unique default gen_random_uuid(),
 size_bytes bigint not null check(size_bytes between 1 and 268435456),
 format text not null check(format in ('tflite','task','mlmodel','mlpackage_aar')),
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 verified_by uuid references public.profiles(id),
 verified_at timestamptz,
 check((verified_by is null)=(verified_at is null))
);
create index if not exists capture_model_files_created_idx on public.capture_model_files(created_at desc,id desc);

create table if not exists public.capture_model_bundles (
 id uuid primary key,
 bundle_key text not null check(bundle_key ~ '^[a-z0-9]+(-[a-z0-9]+)*$' and length(bundle_key)<=120),
 version integer not null check(version>=1),
 manifest jsonb not null check(jsonb_typeof(manifest)='object' and pg_column_size(manifest)<=262144),
 -- Internal record of source, licence and rights per model version. It never reaches a phone.
 provenance jsonb not null check(jsonb_typeof(provenance)='array' and pg_column_size(provenance)<=65536),
 status text not null default 'draft' check(status in ('draft','published')),
 envelope jsonb check(envelope is null or jsonb_typeof(envelope)='object'),
 sha256 text check(sha256 ~ '^[0-9a-f]{64}$'),
 key_id text check(key_id ~ '^cap-[0-9]{6}-[0-9]{2}$'),
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 published_by uuid references public.profiles(id),
 published_at timestamptz,
 unique(bundle_key,version),
 check((status='published')=(envelope is not null and sha256 is not null and key_id is not null and published_by is not null and published_at is not null))
);
create index if not exists capture_model_bundles_created_idx on public.capture_model_bundles(created_at desc,id desc);

-- A bundle_version_id or model_version_id that must never be used again.
create table if not exists public.capture_model_revocations (
 version_id uuid primary key,
 kind text not null check(kind in ('bundle','model')),
 reason text not null check(length(reason) between 3 and 500),
 revoked_by uuid not null references public.profiles(id),
 revoked_at timestamptz not null default now()
);
create index if not exists capture_model_revocations_revoked_idx on public.capture_model_revocations(revoked_at desc,version_id desc);

-- Guards -------------------------------------------------------------------------------------------------------------------
create or replace function public.capture_model_file_guard() returns trigger language plpgsql set search_path=pg_catalog,public as $$
begin
 if tg_op='DELETE' or old.verified_at is not null
    or (to_jsonb(new)-array['verified_by','verified_at']) is distinct from (to_jsonb(old)-array['verified_by','verified_at']) then
   raise exception 'a capture model file cannot be changed' using errcode='55000';
 end if;
 return new;
end $$;
create or replace function public.capture_model_bundle_guard() returns trigger language plpgsql set search_path=pg_catalog,public as $$
begin
 if tg_op='DELETE' then raise exception 'a capture model bundle cannot be deleted' using errcode='55000'; end if;
 if old.status='published' then raise exception 'a published capture model bundle is immutable' using errcode='55000'; end if;
 if new.id<>old.id or new.created_by<>old.created_by or new.created_at<>old.created_at then
   raise exception 'capture model bundle identity is immutable' using errcode='55000';
 end if;
 new.updated_at := now();
 return new;
end $$;
drop trigger if exists capture_model_files_guard on public.capture_model_files;
create trigger capture_model_files_guard before update or delete on public.capture_model_files
 for each row execute function public.capture_model_file_guard();
drop trigger if exists capture_model_bundles_guard on public.capture_model_bundles;
create trigger capture_model_bundles_guard before update or delete on public.capture_model_bundles
 for each row execute function public.capture_model_bundle_guard();
drop trigger if exists capture_model_revocations_immutable on public.capture_model_revocations;
create trigger capture_model_revocations_immutable before update or delete on public.capture_model_revocations
 for each row execute function public.capture_reject_mutation();

-- Files --------------------------------------------------------------------------------------------------------------------
-- Outcome: ok (also when repeated) or conflict (registered with another size or format).
create or replace function public.register_capture_model_file(p_sha256 text,p_size bigint,p_format text) returns text
language plpgsql security definer set search_path=pg_catalog,public as $$
declare f public.capture_model_files;
begin
 perform public.capture_require_staff('capture.model.manage');
 insert into public.capture_model_files(sha256,size_bytes,format,created_by) values(p_sha256,p_size,p_format,auth.uid())
   on conflict(sha256) do nothing returning * into f;
 if f.id is not null then
   perform public.capture_audit('capture.model_file_registered','capture_model_file',f.id,
     jsonb_build_object('sha256',p_sha256,'size_bytes',p_size,'format',p_format));
   return 'ok';
 end if;
 select * into f from public.capture_model_files x where x.sha256=p_sha256;
 return case when f.size_bytes=p_size and f.format=p_format then 'ok' else 'conflict' end;
end $$;

-- FastAPI calls this after it has read the whole object. Outcome: ok (also when repeated), not_found or mismatch.
create or replace function public.verify_capture_model_file(p_sha256 text,p_size bigint) returns text
language plpgsql security definer set search_path=pg_catalog,public as $$
declare f public.capture_model_files;
begin
 perform public.capture_require_staff('capture.model.manage');
 select * into f from public.capture_model_files x where x.sha256=p_sha256 for update;
 if f.id is null then return 'not_found'; end if;
 if f.size_bytes is distinct from p_size then return 'mismatch'; end if;
 if f.verified_at is null then
   update public.capture_model_files x set verified_at=now(),verified_by=auth.uid() where x.sha256=p_sha256;
   perform public.capture_audit('capture.model_file_verified','capture_model_file',f.id,jsonb_build_object('sha256',p_sha256,'size_bytes',p_size));
 end if;
 return 'ok';
end $$;

-- Bundles ------------------------------------------------------------------------------------------------------------------
-- Outcome: ok, exists, not_found or immutable. FastAPI has checked the document against its schema.
create or replace function public.save_capture_model_bundle(p_id uuid,p_manifest jsonb,p_provenance jsonb,p_create boolean) returns text
language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_status text; v_key text := p_manifest->>'bundle_key'; v_version integer := (p_manifest->>'version')::int;
begin
 perform public.capture_require_staff('capture.model.manage');
 if p_manifest->>'bundle_version_id' is distinct from p_id::text then
   raise exception 'the manifest must carry its own id' using errcode='22023';
 end if;
 perform pg_advisory_xact_lock(hashtextextended('capture_models',0));
 select b.status into v_status from public.capture_model_bundles b where b.id=p_id for update;
 if p_create and v_status is not null then return 'exists'; end if;
 if not p_create and v_status is null then return 'not_found'; end if;
 if v_status='published' then return 'immutable'; end if;
 if exists(select 1 from public.capture_model_bundles b where b.bundle_key=v_key and b.version=v_version and b.id<>p_id) then return 'exists'; end if;
 if p_create then
   insert into public.capture_model_bundles(id,bundle_key,version,manifest,provenance,created_by) values(p_id,v_key,v_version,p_manifest,p_provenance,auth.uid());
 else
   update public.capture_model_bundles b set bundle_key=v_key,version=v_version,manifest=p_manifest,provenance=p_provenance where b.id=p_id;
 end if;
 perform public.capture_audit(case when p_create then 'capture.model_bundle_created' else 'capture.model_bundle_updated' end,'capture_model_bundle',p_id,
   jsonb_build_object('bundle_key',v_key,'version',v_version));
 return 'ok';
end $$;

-- What stands in the way of publishing, as [{path, rule}]. FastAPI adds the schema and semantic rules.
create or replace function public.capture_model_bundle_issues(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public as $$
declare b public.capture_model_bundles;
begin
 perform public.capture_require_staff('capture.model.manage');
 select * into b from public.capture_model_bundles x where x.id=p_id;
 return (with m as (select o.model,'/models/'||(o.n-1) path,o.model->>'model_version_id' version_id
     from jsonb_array_elements(b.manifest->'models') with ordinality o(model,n)),
   f as (select m.path||'/files/'||(o.n-1) path,o.file from m,jsonb_array_elements(m.model->'files') with ordinality o(file,n)),
   i(path,rule) as (
    select '/bundle_version_id','version_revoked' from public.capture_model_revocations r where r.version_id=p_id
    union all select m.path||'/model_version_id','version_revoked' from m join public.capture_model_revocations r on r.version_id::text=m.version_id
    union all select m.path,'model_version_changed' from m where exists(select 1 from public.capture_model_bundles x,jsonb_array_elements(x.manifest->'models') y
      where x.status='published' and x.id<>p_id and y->>'model_version_id'=m.version_id and y<>m.model)
    union all select m.path||'/model_version_id','provenance_missing' from m where not exists(select 1 from jsonb_array_elements(b.provenance) p
      where p->>'model_version_id'=m.version_id)
    union all select f.path,case when k.verified_at is null then 'file_not_verified' else 'file_mismatch' end
      from f left join public.capture_model_files k on k.sha256=f.file->>'sha256'
      where k.verified_at is null or k.size_bytes<>(f.file->>'size_bytes')::bigint or k.format<>f.file->>'format')
  select coalesce(jsonb_agg(jsonb_build_object('path',i.path,'rule',i.rule) order by i.path collate "C",i.rule collate "C"),'[]') from i);
end $$;

-- Outcome: ok, not_found, immutable or invalid. The signed payload must be exactly the stored draft.
create or replace function public.publish_capture_model_bundle(p_id uuid,p_envelope jsonb) returns text
language plpgsql security definer set search_path=pg_catalog,public as $$
declare b public.capture_model_bundles; v_payload bytea; v_text text := translate(p_envelope->>'payload','-_','+/');
begin
 perform public.capture_require_staff('capture.model.manage');
 perform pg_advisory_xact_lock(hashtextextended('capture_models',0));
 select * into b from public.capture_model_bundles x where x.id=p_id for update;
 if b.id is null then return 'not_found'; end if;
 if b.status='published' then return 'immutable'; end if;
 if public.capture_model_bundle_issues(p_id)<>'[]' then return 'invalid'; end if;
 v_payload := decode(v_text||repeat('=',(4-length(v_text)%4)%4),'base64');
 if p_envelope->>'artifact_type' is distinct from 'model_bundle_manifest' or p_envelope->>'signature' is null
    or encode(sha256(v_payload),'hex') is distinct from p_envelope->>'sha256'
    or convert_from(v_payload,'UTF8')::jsonb is distinct from b.manifest then
   raise exception 'the signed payload does not match the stored manifest' using errcode='22023';
 end if;
 update public.capture_model_bundles x set status='published',envelope=p_envelope,sha256=p_envelope->>'sha256',key_id=p_envelope->>'key_id',
   published_by=auth.uid(),published_at=now() where x.id=p_id;
 perform public.capture_audit('capture.model_bundle_published','capture_model_bundle',p_id,jsonb_build_object('bundle_key',b.bundle_key,
   'version',b.version,'sha256',p_envelope->>'sha256','key_id',p_envelope->>'key_id'));
 return 'ok';
end $$;

-- Outcome: ok (also when repeated, the first reason stays) or not_found. There is no way back.
create or replace function public.revoke_capture_model(p_version_id uuid,p_reason text) returns text
language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_kind text;
begin
 perform public.capture_require_staff('capture.model.manage');
 perform pg_advisory_xact_lock(hashtextextended('capture_models',0));
 if exists(select 1 from public.capture_model_revocations r where r.version_id=p_version_id) then return 'ok'; end if;
 v_kind := case when exists(select 1 from public.capture_model_bundles b where b.id=p_version_id) then 'bundle'
   when exists(select 1 from public.capture_model_bundles b,jsonb_array_elements(b.manifest->'models') m where m->>'model_version_id'=p_version_id::text) then 'model' end;
 if v_kind is null then return 'not_found'; end if;
 insert into public.capture_model_revocations(version_id,kind,reason,revoked_by) values(p_version_id,v_kind,p_reason,auth.uid());
 perform public.capture_audit('capture.model_revoked','capture_model_version',p_version_id,jsonb_build_object('kind',v_kind,'reason',p_reason));
 return 'ok';
end $$;

-- Contributor view ---------------------------------------------------------------------------------------------------------
-- Published bundles of the released tasks that the caller holds a slot of on this device, only where the signed profile enables detection.
create or replace function public.my_capture_model_bundles(p_device_id uuid) returns table(task_id uuid,bundle_id uuid,revoked boolean)
language sql stable security definer set search_path=pg_catalog,public as $$
 select t.id,b.id,exists(select 1 from public.capture_model_revocations v where v.version_id=b.id)
  from public.capture_task_reservations r join public.capture_tasks t on t.id=r.task_id
  join public.capture_profile_versions p on p.id=t.profile_version_id
  join public.capture_model_bundles b on b.id::text=p.profile#>>'{detection,model_version_id}' and b.status='published'
  where r.contributor_user_id=auth.uid() and r.device_id=p_device_id and (r.state='ACTIVE' or (r.state='HELD' and r.expires_at>now()))
   and t.state='released' and t.window_end>now() and p.profile#>'{detection,enabled}'='true'::jsonb
$$;

-- The signed bundle for one task. No row when the task has none or it is revoked.
create or replace function public.capture_task_model_bundle(p_task_id uuid,p_device_id uuid) returns table(bundle_id uuid,envelope jsonb,key_id text)
language sql stable security definer set search_path=pg_catalog,public as $$
 select b.id,b.envelope,b.key_id from public.my_capture_model_bundles(p_device_id) m join public.capture_model_bundles b on b.id=m.bundle_id
  where m.task_id=p_task_id and not m.revoked limit 1
$$;

-- Outcome: ok, not_found or revoked. A file stays available while one version that is not revoked needs it.
create or replace function public.capture_model_file_access(p_device_id uuid,p_sha256 text,out outcome text,out size_bytes bigint)
language plpgsql stable security definer set search_path=pg_catalog,public as $$
declare v_usable boolean;
begin
 if not public.has_permission('freelancer.capture.manage',null) or public.check_capture_device(p_device_id)<>'ok' then
   raise exception 'Insufficient permission' using errcode='42501';
 end if;
 select bool_or(not m.revoked and not exists(select 1 from public.capture_model_revocations v where v.version_id::text=e->>'model_version_id'))
   into v_usable from public.my_capture_model_bundles(p_device_id) m join public.capture_model_bundles b on b.id=m.bundle_id,
   jsonb_array_elements(b.manifest->'models') e where exists(select 1 from jsonb_array_elements(e->'files') f where f->>'sha256'=p_sha256);
 outcome := case when v_usable is null then 'not_found' when v_usable then 'ok' else 'revoked' end;
 if outcome='ok' then select k.size_bytes into size_bytes from public.capture_model_files k where k.sha256=p_sha256; end if;
end $$;

-- The full list, ids only. Reasons are for staff.
create or replace function public.capture_revoked_model_versions() returns uuid[]
language plpgsql stable security definer set search_path=pg_catalog,public as $$
begin
 if not public.has_permission('freelancer.capture.manage',null) then raise exception 'Insufficient permission' using errcode='42501'; end if;
 return (select coalesce(array_agg(r.version_id order by r.revoked_at,r.version_id),'{}') from public.capture_model_revocations r);
end $$;

-- Access -------------------------------------------------------------------------------------------------------------------
alter table public.capture_model_files enable row level security;
alter table public.capture_model_bundles enable row level security;
alter table public.capture_model_revocations enable row level security;
drop policy if exists capture_model_files_read on public.capture_model_files;
create policy capture_model_files_read on public.capture_model_files for select to egvox_api
 using ((select public.has_permission('capture.model.manage',null)));
drop policy if exists capture_model_bundles_read on public.capture_model_bundles;
create policy capture_model_bundles_read on public.capture_model_bundles for select to egvox_api
 using ((select public.has_permission('capture.model.manage',null)));
drop policy if exists capture_model_revocations_read on public.capture_model_revocations;
create policy capture_model_revocations_read on public.capture_model_revocations for select to egvox_api
 using ((select public.has_permission('capture.model.manage',null)));

revoke all on public.capture_model_files,public.capture_model_bundles,public.capture_model_revocations from public,anon,authenticated,egvox_api,egvox_worker;
grant select on public.capture_model_files,public.capture_model_bundles,public.capture_model_revocations to egvox_api;
revoke all on function public.capture_model_file_guard(),public.capture_model_bundle_guard(),public.my_capture_model_bundles(uuid),
 public.register_capture_model_file(text,bigint,text),public.verify_capture_model_file(text,bigint),
 public.save_capture_model_bundle(uuid,jsonb,jsonb,boolean),public.capture_model_bundle_issues(uuid),public.publish_capture_model_bundle(uuid,jsonb),
 public.revoke_capture_model(uuid,text),public.capture_task_model_bundle(uuid,uuid),public.capture_model_file_access(uuid,text),
 public.capture_revoked_model_versions() from public,anon,authenticated,egvox_api,egvox_worker;
grant execute on function public.register_capture_model_file(text,bigint,text),public.verify_capture_model_file(text,bigint),
 public.save_capture_model_bundle(uuid,jsonb,jsonb,boolean),public.capture_model_bundle_issues(uuid),public.publish_capture_model_bundle(uuid,jsonb),
 public.revoke_capture_model(uuid,text),public.capture_task_model_bundle(uuid,uuid),public.capture_model_file_access(uuid,text),
 public.capture_revoked_model_versions() to egvox_api;

commit;
