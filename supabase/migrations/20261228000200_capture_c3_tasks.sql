-- EgvoX Capture C3: signed Capture Profiles, released tasks, slot reservations and contributor consent (FR-C-10 to 13, 16, 17,
-- 90, 91, 98). A task points at an existing Work Order binding or official work package; money stays in the Work Order terms.
-- FastAPI (egvox_api) reads these tables under RLS and writes only through the functions below. No legal text, minimum age,
-- country or limit is set here: those are owner decisions (OD-C5) and stay empty until configured.
begin;

insert into public.permissions(id,description) values
 ('capture.profile.manage','Write and publish signed Capture Profiles'),
 ('capture.task.manage','Create, release and revoke Capture tasks')
on conflict(id) do update set description=excluded.description;
insert into public.role_permissions(role_id,permission_id)
select r.id,p.id from public.roles r cross join (values('capture.profile.manage'),('capture.task.manage')) p(id)
 where r.id in ('super_admin','data_operations')
on conflict do nothing;

-- Country configuration ----------------------------------------------------------------------------------------------------
alter table public.country_legal_documents drop constraint if exists country_legal_documents_document_kind_check;
alter table public.country_legal_documents add constraint country_legal_documents_document_kind_check
 check (document_kind in ('organization_terms','freelancer_terms','recruiter_terms','privacy_notice','referral_terms',
  'capture_consent','capture_prohibited_scenes'));
-- Drafts mark undecided points with [[...]]. Such a Capture text cannot be published by mistake.
alter table public.country_legal_documents drop constraint if exists country_legal_documents_capture_complete_check;
alter table public.country_legal_documents add constraint country_legal_documents_capture_complete_check
 check (status='draft' or document_kind not like 'capture%' or position('[[' in title||body)=0);
-- Null means not decided, which blocks the release of a task for that country.
alter table public.country_configurations add column if not exists capture_minimum_age smallint;
alter table public.country_configurations drop constraint if exists country_configurations_capture_minimum_age_check;
alter table public.country_configurations add constraint country_configurations_capture_minimum_age_check
 check (capture_minimum_age between 1 and 120);

-- Tables -------------------------------------------------------------------------------------------------------------------
create table if not exists public.capture_profile_versions (
 id uuid primary key,
 profile_key text not null check(profile_key ~ '^[a-z0-9]+(-[a-z0-9]+)*$' and length(profile_key)<=120),
 version integer not null check(version>=1),
 profile jsonb not null check(jsonb_typeof(profile)='object' and pg_column_size(profile)<=262144),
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
 unique(profile_key,version),
 check((status='published')=(envelope is not null and sha256 is not null and key_id is not null and published_by is not null and published_at is not null))
);
create index if not exists capture_profile_versions_created_idx on public.capture_profile_versions(created_at desc,id desc);

create table if not exists public.capture_tasks (
 id uuid primary key default gen_random_uuid(),
 work_order_id uuid,
 binding_version integer,
 work_package_id uuid references public.official_project_work_packages(id) on delete restrict,
 spec_version_id uuid not null references public.capture_specification_versions(id) on delete restrict,
 sop_version_id uuid references public.capture_sop_versions(id) on delete restrict,
 profile_version_id uuid not null references public.capture_profile_versions(id) on delete restrict,
 title text not null check(length(trim(title)) between 3 and 180),
 content jsonb not null check(jsonb_typeof(content)='object' and pg_column_size(content)<=524288),
 slots_total integer not null check(slots_total between 1 and 100000),
 slots_per_contributor integer not null,
 window_start timestamptz not null,
 window_end timestamptz not null,
 allowed_countries text[] not null check(array_to_string(allowed_countries,',') ~ '^[A-Z]{2}(,[A-Z]{2})*$' and not 'ZZ'=any(allowed_countries)),
 reservation_ttl_seconds integer not null check(reservation_ttl_seconds>=1),
 state text not null default 'draft' check(state in ('draft','released','revoked','closed')),
 rights_gate_passed_at timestamptz,
 rights_confirmed_by uuid references public.profiles(id),
 revoked_at timestamptz,
 revoked_by uuid references public.profiles(id),
 revoke_reason text check(length(revoke_reason) between 5 and 500),
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 foreign key(work_order_id,binding_version) references public.work_order_capture_bindings(work_order_id,binding_version) on delete restrict,
 check((work_order_id is null)=(binding_version is null) and (work_order_id is null)<>(work_package_id is null)),
 check(slots_per_contributor between 1 and slots_total and (work_order_id is null or slots_per_contributor=slots_total)),
 check(window_end>window_start),
 check((rights_gate_passed_at is null)=(rights_confirmed_by is null) and (state not in ('released','closed') or rights_gate_passed_at is not null)),
 check((state='revoked')=(revoked_at is not null and revoked_by is not null and revoke_reason is not null))
);
create index if not exists capture_tasks_created_idx on public.capture_tasks(created_at desc,id desc);
create index if not exists capture_tasks_work_order_idx on public.capture_tasks(work_order_id) where work_order_id is not null;
create index if not exists capture_tasks_work_package_idx on public.capture_tasks(work_package_id) where work_package_id is not null;

create table if not exists public.capture_task_reservations (
 id uuid primary key default gen_random_uuid(),
 task_id uuid not null references public.capture_tasks(id) on delete restrict,
 work_order_id uuid not null references public.work_orders(id) on delete restrict,
 contributor_user_id uuid not null references public.profiles(id) on delete restrict,
 device_id uuid not null references public.capture_devices(id) on delete restrict,
 state text not null default 'HELD' check(state in ('HELD','ACTIVE','SUBMITTED','CLOSED','EXPIRED','RELEASED_BY_USER','REVOKED_BY_OPS')),
 expires_at timestamptz not null,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 check(expires_at>created_at)
);
-- One open recording slot at a time per contributor and task.
create unique index if not exists capture_task_reservations_open_idx on public.capture_task_reservations(task_id,contributor_user_id)
 where state in ('HELD','ACTIVE');
create index if not exists capture_task_reservations_task_idx on public.capture_task_reservations(task_id,state);
create index if not exists capture_task_reservations_contributor_idx on public.capture_task_reservations(contributor_user_id,created_at desc);

-- capture_acknowledgements keeps the specification and SOP; this keeps the legal documents and the age statement (FR-C-16).
create table if not exists public.capture_consents (
 id uuid primary key default gen_random_uuid(),
 task_id uuid not null references public.capture_tasks(id) on delete restrict,
 contributor_user_id uuid not null references public.profiles(id) on delete restrict,
 work_order_id uuid not null,
 binding_version integer not null,
 consent_document_id uuid not null references public.country_legal_documents(id) on delete restrict,
 prohibited_scenes_document_id uuid not null references public.country_legal_documents(id) on delete restrict,
 country_code text not null check(country_code ~ '^[A-Z]{2}$'),
 minimum_age_confirmed smallint not null check(minimum_age_confirmed between 1 and 120),
 accepted_at timestamptz not null default now(),
 foreign key(work_order_id,binding_version) references public.work_order_capture_bindings(work_order_id,binding_version) on delete restrict,
 unique(task_id,contributor_user_id,binding_version,consent_document_id,prohibited_scenes_document_id,minimum_age_confirmed)
);

-- Guards -------------------------------------------------------------------------------------------------------------------
create or replace function public.capture_profile_version_guard() returns trigger language plpgsql set search_path=pg_catalog,public as $$
begin
 if old.status='published' then raise exception 'a published capture profile is immutable' using errcode='55000'; end if;
 if tg_op='DELETE' then return old; end if;
 if new.id<>old.id or new.created_by<>old.created_by or new.created_at<>old.created_at then
   raise exception 'capture profile identity is immutable' using errcode='55000';
 end if;
 new.updated_at := now();
 return new;
end $$;
create or replace function public.capture_task_guard() returns trigger language plpgsql set search_path=pg_catalog,public as $$
begin
 if (to_jsonb(new)-array['state','rights_gate_passed_at','rights_confirmed_by','revoked_at','revoked_by','revoke_reason'])
    is distinct from (to_jsonb(old)-array['state','rights_gate_passed_at','rights_confirmed_by','revoked_at','revoked_by','revoke_reason'])
    or (old.rights_gate_passed_at is not null and row(new.rights_gate_passed_at,new.rights_confirmed_by)
      is distinct from row(old.rights_gate_passed_at,old.rights_confirmed_by)) then
   raise exception 'a capture task cannot be edited; revoke it and create a new one' using errcode='55000';
 end if;
 if (old.state,new.state) not in (('draft','released'),('draft','revoked'),('released','revoked'),('released','closed')) then
   raise exception 'invalid capture task transition from % to %',old.state,new.state using errcode='55000';
 end if;
 return new;
end $$;
create or replace function public.capture_reservation_guard() returns trigger language plpgsql set search_path=pg_catalog,public as $$
begin
 if row(new.id,new.task_id,new.work_order_id,new.contributor_user_id,new.device_id,new.created_at)
    is distinct from row(old.id,old.task_id,old.work_order_id,old.contributor_user_id,old.device_id,old.created_at) then
   raise exception 'capture reservation identity is immutable' using errcode='55000';
 end if;
 if new.state<>old.state and (old.state,new.state) not in (('HELD','ACTIVE'),('HELD','EXPIRED'),('HELD','RELEASED_BY_USER'),
    ('HELD','REVOKED_BY_OPS'),('ACTIVE','SUBMITTED'),('ACTIVE','EXPIRED'),('ACTIVE','REVOKED_BY_OPS'),('SUBMITTED','CLOSED')) then
   raise exception 'invalid capture reservation transition from % to %',old.state,new.state using errcode='55000';
 end if;
 new.updated_at := now();
 return new;
end $$;
drop trigger if exists capture_profile_versions_guard on public.capture_profile_versions;
create trigger capture_profile_versions_guard before update or delete on public.capture_profile_versions
 for each row execute function public.capture_profile_version_guard();
drop trigger if exists capture_tasks_guard on public.capture_tasks;
create trigger capture_tasks_guard before update on public.capture_tasks for each row execute function public.capture_task_guard();
drop trigger if exists capture_task_reservations_guard on public.capture_task_reservations;
create trigger capture_task_reservations_guard before update on public.capture_task_reservations
 for each row execute function public.capture_reservation_guard();
drop trigger if exists capture_consents_immutable on public.capture_consents;
create trigger capture_consents_immutable before update or delete on public.capture_consents
 for each row execute function public.capture_reject_mutation();

-- Shared rules (not executable by the API role) ----------------------------------------------------------------------------
create or replace function public.capture_audit(p_action text,p_type text,p_id uuid,p_metadata jsonb) returns void
language sql security definer set search_path=pg_catalog,public as $$
 insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata) values(auth.uid(),p_action,p_type,p_id,p_metadata)
$$;

create or replace function public.capture_require_staff(p_permission text) returns void
language plpgsql stable security definer set search_path=pg_catalog,public as $$
begin
 -- has_permission also requires AAL2 with a recent TOTP for platform roles.
 if not public.has_permission(p_permission,null) then raise exception 'Insufficient permission' using errcode='42501'; end if;
end $$;

-- The newest binding of a Work Order.
create or replace function public.capture_current_binding(p_work_order_id uuid) returns public.work_order_capture_bindings
language sql stable security definer set search_path=pg_catalog,public as $$
 select b.* from public.work_order_capture_bindings b where b.work_order_id=p_work_order_id order by b.binding_version desc limit 1
$$;

-- Documents and age for a country's own configuration, in both app languages. The ZZ fallback never counts.
create or replace function public.capture_country_ready(p_country text,p_kind text) returns boolean
language sql stable security definer set search_path=pg_catalog,public as $$
 select (select count(distinct d.locale)=2 from public.country_legal_documents d
    where d.document_kind=p_kind and d.country_code=p_country and d.status='published' and d.locale in ('en','id'))
  and (p_kind<>'capture_prohibited_scenes' or exists(select 1 from public.country_configurations c
    where c.country_code=p_country and c.capture_minimum_age is not null))
$$;

-- Contributor view ---------------------------------------------------------------------------------------------------------
-- The caller's Work Order for each task: the bound Work Order, or the engagement of an accepted allocation in the work package.
create or replace function public.my_capture_task_work_orders() returns table(task_id uuid,work_order_id uuid)
language sql stable security definer set search_path=pg_catalog,public as $$
 select t.id,w.id from public.work_orders w join public.capture_tasks t on t.work_order_id=w.id
  where w.freelancer_user_id=auth.uid() and t.state<>'draft'
 union all
 (select distinct on (t.id) t.id,w.id from public.work_orders w join public.official_engagements e on e.work_order_id=w.id
  join public.workforce_allocations a on a.id=e.allocation_id and a.status in ('accepted','active')
  join public.capture_tasks t on t.work_package_id=a.work_package_id
  where w.freelancer_user_id=auth.uid() and w.status<>'canceled' and t.state<>'draft'
  order by t.id,w.created_at desc,w.id)
$$;

-- Why the caller cannot reserve now. Empty when nothing stands in the way except slots.
create or replace function public.capture_task_ineligible_reasons(p_task_id uuid) returns text[]
language plpgsql stable security definer set search_path=pg_catalog,public as $$
declare t public.capture_tasks; w public.work_orders; b public.work_order_capture_bindings; v_country text; r text[] := '{}';
begin
 select * into t from public.capture_tasks where id=p_task_id;
 select o.* into w from public.my_capture_task_work_orders() m join public.work_orders o on o.id=m.work_order_id where m.task_id=p_task_id;
 if w.id is null or w.status not in ('funding_confirmed','active') or (t.work_package_id is not null and not exists(
     select 1 from public.official_project_work_packages p join public.official_projects o on o.id=p.project_id
      where p.id=t.work_package_id and p.status in ('open','in_progress') and o.status='active')) then
   r := r||'work_order_not_active'::text;
 end if;
 if not exists(select 1 from public.verification_cases c where c.subject_type='freelancer' and c.subject_id=auth.uid()
     and c.status='approved' and (c.expires_at is null or c.expires_at>now())) then
   r := r||'identity_not_verified'::text;
 end if;
 select p.country_code::text into v_country from public.profiles p where p.id=auth.uid();
 if v_country is null then r := r||'country_not_set'::text;
 elsif not v_country=any(t.allowed_countries) then r := r||'country_not_allowed'::text; end if;
 b := public.capture_current_binding(w.id);
 if w.id is not null and (b.spec_version_id is distinct from t.spec_version_id or b.sop_version_id is distinct from t.sop_version_id) then
   r := r||'specification_changed'::text;
 end if;
 if t.state is distinct from 'released' or now()<t.window_start or now()>=t.window_end then r := r||'window_not_open'::text; end if;
 return r;
end $$;

-- Slots in use. A held slot counts only until it expires; every submitted recording keeps its slot.
create or replace function public.capture_task_slots(p_task_id uuid,out held integer,out mine integer)
language sql stable security definer set search_path=pg_catalog,public as $$
 select count(*)::int,(count(*) filter(where r.contributor_user_id=auth.uid()))::int from public.capture_task_reservations r
  where r.task_id=p_task_id and (r.state in ('ACTIVE','SUBMITTED','CLOSED') or (r.state='HELD' and r.expires_at>now()))
$$;

-- True when the caller acknowledged the current binding and accepted both documents as they are published now, in either language.
create or replace function public.capture_consent_accepted(p_task_id uuid) returns boolean
language sql stable security definer set search_path=pg_catalog,public as $$
 select exists(select 1 from public.capture_consents c
  join public.my_capture_task_work_orders() m on m.task_id=c.task_id and m.work_order_id=c.work_order_id
  join public.profiles p on p.id=c.contributor_user_id and p.country_code::text=c.country_code
  join public.country_configurations g on g.country_code=c.country_code and g.capture_minimum_age=c.minimum_age_confirmed
  join public.country_legal_documents d on d.id=c.consent_document_id and d.status='published'
  join public.country_legal_documents s on s.id=c.prohibited_scenes_document_id and s.status='published'
  join public.capture_acknowledgements a on a.work_order_id=c.work_order_id and a.binding_version=c.binding_version
   and a.contributor_user_id=c.contributor_user_id
  where c.task_id=p_task_id and c.contributor_user_id=auth.uid()
   and c.binding_version=(public.capture_current_binding(c.work_order_id)).binding_version)
$$;

-- Outcome: ok, not_found, expired, not_eligible, slots_exhausted or key_conflict. The task row lock makes slot counting serial.
create or replace function public.reserve_capture_task(
 p_task_id uuid,p_device_id uuid,p_key_hash text,out reservation_id uuid,out outcome text,out reasons text[]
) language plpgsql security definer set search_path=pg_catalog,public as $$
declare t public.capture_tasks; v_uid uuid := auth.uid(); v_wo uuid; v_seen public.command_idempotency; v_slots record;
 v_request text := encode(sha256(convert_to(p_task_id::text||':'||p_device_id::text,'UTF8')),'hex');
begin
 if not public.has_permission('freelancer.capture.manage',null) or public.check_capture_device(p_device_id)<>'ok' then
   raise exception 'Insufficient permission' using errcode='42501';
 end if;
 perform pg_advisory_xact_lock(hashtextextended('capture_reserve:'||v_uid::text,0));
 select * into v_seen from public.command_idempotency c where c.actor_user_id=v_uid and c.command='capture.task.reserve' and c.key_hash=p_key_hash;
 if v_seen.id is not null then
   if v_seen.request_hash<>v_request then outcome := 'key_conflict'; return; end if;
   reservation_id := (v_seen.response->>'reservation_id')::uuid; outcome := 'ok'; return;
 end if;
 select * into t from public.capture_tasks where id=p_task_id for update;
 select m.work_order_id into v_wo from public.my_capture_task_work_orders() m where m.task_id=p_task_id;
 if v_wo is null then outcome := 'not_found'; return; end if;
 if t.state<>'released' or t.window_end<=now() then outcome := 'expired'; return; end if;
 update public.capture_task_reservations r set state='EXPIRED' where r.task_id=p_task_id and r.state='HELD' and r.expires_at<=now();
 select r.id into reservation_id from public.capture_task_reservations r
   where r.task_id=p_task_id and r.contributor_user_id=v_uid and r.state in ('HELD','ACTIVE');
 if reservation_id is null then
   reasons := public.capture_task_ineligible_reasons(p_task_id);
   if cardinality(reasons)>0 then outcome := 'not_eligible'; return; end if;
   select * into v_slots from public.capture_task_slots(p_task_id);
   if v_slots.held>=t.slots_total or v_slots.mine>=t.slots_per_contributor then outcome := 'slots_exhausted'; return; end if;
   insert into public.capture_task_reservations(task_id,work_order_id,contributor_user_id,device_id,expires_at)
     values(p_task_id,v_wo,v_uid,p_device_id,least(now()+make_interval(secs=>t.reservation_ttl_seconds),t.window_end)) returning id into reservation_id;
 end if;
 insert into public.command_idempotency(actor_user_id,command,resource_id,key_hash,request_hash,response)
   values(v_uid,'capture.task.reserve',p_task_id,p_key_hash,v_request,jsonb_build_object('reservation_id',reservation_id));
 outcome := 'ok';
end $$;

-- Outcome: ok (also when repeated), not_found or expired. Any device of the contributor may release a held slot.
create or replace function public.release_capture_reservation(p_reservation_id uuid) returns text
language plpgsql security definer set search_path=pg_catalog,public as $$
declare r public.capture_task_reservations;
begin
 perform public.capture_session_id();
 select * into r from public.capture_task_reservations where id=p_reservation_id and contributor_user_id=auth.uid() for update;
 if r.id is null then return 'not_found'; end if;
 if r.state='RELEASED_BY_USER' then return 'ok'; end if;
 if r.state<>'HELD' or r.expires_at<=now() then return 'expired'; end if;
 update public.capture_task_reservations set state='RELEASED_BY_USER' where id=r.id;
 return 'ok';
end $$;

-- Call after recording the acknowledgement. Outcome: ok, not_found, expired, not_eligible, reservation_expired or outdated.
create or replace function public.record_capture_consent(
 p_task_id uuid,p_device_id uuid,p_binding_version integer,p_consent_document_id uuid,p_prohibited_scenes_document_id uuid,
 out outcome text,out reasons text[]
) language plpgsql security definer set search_path=pg_catalog,public as $$
declare t public.capture_tasks; v_uid uuid := auth.uid(); v_wo uuid; v_country text; v_age smallint;
begin
 if not public.has_permission('freelancer.capture.manage',null) or public.check_capture_device(p_device_id)<>'ok' then
   raise exception 'Insufficient permission' using errcode='42501';
 end if;
 select * into t from public.capture_tasks where id=p_task_id for share;
 select m.work_order_id into v_wo from public.my_capture_task_work_orders() m where m.task_id=p_task_id;
 if v_wo is null then outcome := 'not_found'; return; end if;
 if t.state<>'released' or t.window_end<=now() then outcome := 'expired'; return; end if;
 if not exists(select 1 from public.capture_task_reservations r where r.task_id=p_task_id and r.contributor_user_id=v_uid
     and r.device_id=p_device_id and (r.state='ACTIVE' or (r.state='HELD' and r.expires_at>now()))) then
   outcome := 'reservation_expired'; return;
 end if;
 reasons := public.capture_task_ineligible_reasons(p_task_id);
 if cardinality(reasons)>0 then outcome := 'not_eligible'; return; end if;
 select p.country_code::text,c.capture_minimum_age into v_country,v_age from public.profiles p
   left join public.country_configurations c on c.country_code=p.country_code where p.id=v_uid;
 if v_age is null or p_binding_version is distinct from (public.capture_current_binding(v_wo)).binding_version
    or not exists(select 1 from public.country_legal_documents d where d.id=p_consent_document_id
      and d.document_kind='capture_consent' and d.country_code=v_country and d.status='published')
    or not exists(select 1 from public.country_legal_documents d where d.id=p_prohibited_scenes_document_id
      and d.document_kind='capture_prohibited_scenes' and d.country_code=v_country and d.status='published') then
   outcome := 'outdated'; return;
 end if;
 if not exists(select 1 from public.capture_acknowledgements a where a.work_order_id=v_wo and a.binding_version=p_binding_version
     and a.contributor_user_id=v_uid) then
   raise exception 'acknowledge the capture specification first' using errcode='55000';
 end if;
 insert into public.capture_consents(task_id,contributor_user_id,work_order_id,binding_version,consent_document_id,
   prohibited_scenes_document_id,country_code,minimum_age_confirmed)
   values(p_task_id,v_uid,v_wo,p_binding_version,p_consent_document_id,p_prohibited_scenes_document_id,v_country,v_age)
   on conflict do nothing;
 outcome := 'ok';
end $$;

-- Operations: profiles -----------------------------------------------------------------------------------------------------
-- Outcome: ok, not_found, exists or immutable. FastAPI validates the document against the published JSON Schema first.
create or replace function public.save_capture_profile(p_id uuid,p_profile jsonb,p_create boolean) returns text
language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_status text; v_key text := p_profile->>'profile_key'; v_version integer := (p_profile->>'version')::int;
begin
 perform public.capture_require_staff('capture.profile.manage');
 if p_profile->>'profile_version_id' is distinct from p_id::text then
   raise exception 'the profile document must carry its own id' using errcode='22023';
 end if;
 perform pg_advisory_xact_lock(hashtextextended('capture_profile:'||v_key,0));
 select status into v_status from public.capture_profile_versions where id=p_id for update;
 if p_create and v_status is not null then return 'exists'; end if;
 if not p_create and v_status is null then return 'not_found'; end if;
 if v_status='published' then return 'immutable'; end if;
 if exists(select 1 from public.capture_profile_versions where profile_key=v_key and version=v_version and id<>p_id) then return 'exists'; end if;
 if p_create then
   insert into public.capture_profile_versions(id,profile_key,version,profile,created_by) values(p_id,v_key,v_version,p_profile,auth.uid());
 else
   update public.capture_profile_versions set profile_key=v_key,version=v_version,profile=p_profile where id=p_id;
 end if;
 perform public.capture_audit(case when p_create then 'capture.profile_created' else 'capture.profile_updated' end,'capture_profile_version',p_id,
   jsonb_build_object('profile_key',v_key,'version',v_version));
 return 'ok';
end $$;

-- Outcome: ok, not_found or immutable. The signed payload must be the stored draft, so a concurrent edit cannot slip in.
create or replace function public.publish_capture_profile(p_id uuid,p_envelope jsonb) returns text
language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_row public.capture_profile_versions; v_payload bytea; v_text text := translate(p_envelope->>'payload','-_','+/');
begin
 perform public.capture_require_staff('capture.profile.manage');
 select * into v_row from public.capture_profile_versions where id=p_id for update;
 if v_row.id is null then return 'not_found'; end if;
 if v_row.status='published' then return 'immutable'; end if;
 v_payload := decode(v_text||repeat('=',(4-length(v_text)%4)%4),'base64');
 if p_envelope->>'artifact_type' is distinct from 'capture_profile' or p_envelope->>'signature' is null
    or encode(sha256(v_payload),'hex') is distinct from p_envelope->>'sha256'
    or convert_from(v_payload,'UTF8')::jsonb is distinct from v_row.profile then
   raise exception 'the signed payload does not match the stored profile' using errcode='22023';
 end if;
 update public.capture_profile_versions set status='published',envelope=p_envelope,sha256=p_envelope->>'sha256',key_id=p_envelope->>'key_id',
   published_by=auth.uid(),published_at=now() where id=p_id;
 perform public.capture_audit('capture.profile_published','capture_profile_version',p_id,jsonb_build_object('profile_key',v_row.profile_key,
   'version',v_row.version,'sha256',p_envelope->>'sha256','key_id',p_envelope->>'key_id'));
 return 'ok';
end $$;

-- Operations: tasks --------------------------------------------------------------------------------------------------------
-- The specification a task would use. Outcome: ok, not_found, not_active, binding_not_current, not_contribution,
-- specification_missing or specification_ambiguous (Work Orders of one package are bound to different versions).
create or replace function public.capture_task_source(
 p_work_order_id uuid,p_binding_version integer,p_work_package_id uuid,out outcome text,out spec_version_id uuid,out sop_version_id uuid
) language plpgsql stable security definer set search_path=pg_catalog,public as $$
declare w public.work_orders; b public.work_order_capture_bindings; p public.official_project_work_packages; v_count integer;
begin
 perform public.capture_require_staff('capture.task.manage');
 if p_work_order_id is not null then
   select * into w from public.work_orders where id=p_work_order_id;
   if w.id is null then outcome := 'not_found'; return; end if;
   if w.status='canceled' then outcome := 'not_active'; return; end if;
   b := public.capture_current_binding(w.id);
   if b.work_order_id is null then outcome := 'specification_missing'; return; end if;
   if b.binding_version is distinct from p_binding_version then outcome := 'binding_not_current'; return; end if;
   spec_version_id := b.spec_version_id; sop_version_id := b.sop_version_id; outcome := 'ok'; return;
 end if;
 select * into p from public.official_project_work_packages where id=p_work_package_id;
 if p.id is null then outcome := 'not_found'; return; end if;
 if p.status in ('completed','canceled') then outcome := 'not_active'; return; end if;
 if p.role_id<>'freelancer_contributor' then outcome := 'not_contribution'; return; end if;
 select count(*) over(),x.spec,x.sop into v_count,spec_version_id,sop_version_id from (
   select distinct (public.capture_current_binding(e.work_order_id)).spec_version_id spec,(public.capture_current_binding(e.work_order_id)).sop_version_id sop
   from public.official_engagements e join public.workforce_allocations a on a.id=e.allocation_id and a.status in ('accepted','active')
   join public.work_orders o on o.id=e.work_order_id and o.status<>'canceled' where a.work_package_id=p.id) x where x.spec is not null limit 1;
 outcome := case when spec_version_id is null then 'specification_missing' when v_count>1 then 'specification_ambiguous' else 'ok' end;
end $$;

-- What staff can choose from when they create a task. No amounts and no freelancer identity.
create or replace function public.capture_task_source_options(p_kind text,p_query text,p_limit integer) returns table(
 id uuid,code text,title text,organization_name text,status text,binding_version integer,outcome text,spec_title text,spec_version integer,
 spec_fields jsonb,has_sop boolean
) language plpgsql stable security definer set search_path=pg_catalog,public as $$
begin
 perform public.capture_require_staff('capture.task.manage');
 return query with found as (
  select w.id,w.code,coalesce(l.title,w.code) title,o.legal_name organization_name,w.status,w.created_at,
    (public.capture_current_binding(w.id)).binding_version binding,w.id work_order_id,null::uuid work_package_id
   from public.work_orders w left join public.project_listings l on l.id=w.project_id left join public.organizations o on o.id=w.organization_id
   where p_kind='work_order_binding' and w.status<>'canceled'
  union all
  select k.id,j.code||' / '||k.code,k.title,o.legal_name,k.status,k.created_at,null,null,k.id
   from public.official_project_work_packages k join public.official_projects j on j.id=k.project_id
   left join public.organizations o on o.id=j.organization_id
   where p_kind='official_work_package' and k.role_id='freelancer_contributor' and k.status not in ('completed','canceled')
 ), page as (
  select f.* from found f where p_query is null or position(lower(p_query) in lower(concat_ws(' ',f.code,f.title,f.organization_name)))>0
   order by f.created_at desc,f.id limit least(p_limit,100)
 )
 select f.id,f.code,f.title,f.organization_name,f.status,f.binding,s.outcome,c.title,v.version,v.fields,
   s.outcome='ok' and s.sop_version_id is not null
  from page f cross join lateral public.capture_task_source(f.work_order_id,f.binding,f.work_package_id) s
  left join public.capture_specification_versions v on v.id=s.spec_version_id and s.outcome='ok'
  left join public.capture_specifications c on c.id=v.specification_id
  order by f.created_at desc,f.id;
end $$;

-- Names for the source of an existing task, for staff lists.
create or replace function public.capture_task_source_summary(p_task_id uuid) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public as $$
begin
 perform public.capture_require_staff('capture.task.manage');
 return (select case when t.work_order_id is not null then jsonb_build_object('code',w.code,'title',coalesce(l.title,w.code),'organization_name',a.legal_name)
   else jsonb_build_object('code',j.code||' / '||k.code,'title',k.title,'organization_name',b.legal_name) end
  from public.capture_tasks t left join public.work_orders w on w.id=t.work_order_id left join public.project_listings l on l.id=w.project_id
  left join public.organizations a on a.id=w.organization_id left join public.official_project_work_packages k on k.id=t.work_package_id
  left join public.official_projects j on j.id=k.project_id left join public.organizations b on b.id=j.organization_id where t.id=p_task_id);
end $$;

create or replace function public.create_capture_task(
 p_work_order_id uuid,p_binding_version integer,p_work_package_id uuid,p_spec_version_id uuid,p_profile_version_id uuid,p_title text,
 p_content jsonb,p_slots_total integer,p_slots_per_contributor integer,p_window_start timestamptz,p_window_end timestamptz,
 p_allowed_countries text[],p_reservation_ttl_seconds integer
) returns uuid language plpgsql security definer set search_path=pg_catalog,public as $$
declare s record; v_id uuid;
begin
 select * into s from public.capture_task_source(p_work_order_id,p_binding_version,p_work_package_id);
 if s.outcome<>'ok' or s.spec_version_id<>p_spec_version_id
    or not exists(select 1 from public.capture_profile_versions where id=p_profile_version_id and status='published') then
   raise exception 'the task source or profile changed' using errcode='55000';
 end if;
 insert into public.capture_tasks(work_order_id,binding_version,work_package_id,spec_version_id,sop_version_id,profile_version_id,title,content,
   slots_total,slots_per_contributor,window_start,window_end,allowed_countries,reservation_ttl_seconds,created_by)
   values(p_work_order_id,p_binding_version,p_work_package_id,s.spec_version_id,s.sop_version_id,p_profile_version_id,trim(p_title),p_content,
   p_slots_total,p_slots_per_contributor,p_window_start,p_window_end,p_allowed_countries,p_reservation_ttl_seconds,auth.uid()) returning id into v_id;
 perform public.capture_audit('capture.task_created','capture_task',v_id,jsonb_strip_nulls(jsonb_build_object('work_order_id',p_work_order_id,
   'work_package_id',p_work_package_id,'profile_version_id',p_profile_version_id)));
 return v_id;
end $$;

-- The rights items that the server can prove from its own records (CAPTURE_RIGHTS_CHECKLIST.md). Staff confirm the others.
create or replace function public.capture_task_rights_evidence(p_task_id uuid) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public as $$
declare t public.capture_tasks;
begin
 perform public.capture_require_staff('capture.task.manage');
 select * into t from public.capture_tasks where id=p_task_id;
 return jsonb_build_object(
  'purpose_recorded',coalesce(length(trim(t.content#>>'{purpose,en}'))>0 and length(trim(t.content#>>'{purpose,id}'))>0,false),
  'contributor_consent_ready',coalesce((select bool_and(public.capture_country_ready(c,'capture_consent')) from unnest(t.allowed_countries) c),false),
  'bystander_rules_ready',t.sop_version_id is not null,
  'prohibited_scenes_ready',coalesce((select bool_and(public.capture_country_ready(c,'capture_prohibited_scenes')) from unnest(t.allowed_countries) c),false),
  'audio_policy_decided',exists(select 1 from public.capture_profile_versions p where p.id=t.profile_version_id and p.status='published'
    and p.profile#>>'{video,audio}' in ('on','off')),
  'retention_ready',(select count(*)=3 and bool_and(r.review_status='approved') from public.retention_policies r
    where r.category in ('rejected_media','superseded_media','rights_evidence')));
end $$;

-- Outcome: ok, not_found, not_draft, window_ended, source_changed or rights_gate_incomplete (missing lists the items).
create or replace function public.release_capture_task(p_task_id uuid,p_gate jsonb,out outcome text,out missing text[])
language plpgsql security definer set search_path=pg_catalog,public as $$
declare t public.capture_tasks; s record; v_evidence jsonb;
begin
 perform public.capture_require_staff('capture.task.manage');
 select * into t from public.capture_tasks where id=p_task_id for update;
 if t.id is null then outcome := 'not_found'; return; end if;
 if t.state<>'draft' then outcome := 'not_draft'; return; end if;
 if t.window_end<=now() then outcome := 'window_ended'; return; end if;
 select * into s from public.capture_task_source(t.work_order_id,t.binding_version,t.work_package_id);
 if s.outcome<>'ok' or s.spec_version_id<>t.spec_version_id or s.sop_version_id is distinct from t.sop_version_id then
   outcome := 'source_changed'; return;
 end if;
 v_evidence := public.capture_task_rights_evidence(p_task_id);
 select array_agg(i.name order by i.pos) into missing from unnest(array['purpose_recorded','contributor_consent_ready','bystander_rules_ready',
   'prohibited_scenes_ready','audio_policy_decided','retention_ready','training_permission_recorded','export_scope_recorded'])
   with ordinality i(name,pos)
   where (p_gate->i.name) is distinct from 'true'::jsonb or coalesce(v_evidence->i.name,'true'::jsonb)<>'true'::jsonb;
 if missing is not null then outcome := 'rights_gate_incomplete'; return; end if;
 update public.capture_tasks set state='released',rights_gate_passed_at=now(),rights_confirmed_by=auth.uid() where id=p_task_id;
 perform public.capture_audit('capture.task_released','capture_task',p_task_id,jsonb_build_object('rights_gate',p_gate,'evidence',v_evidence));
 outcome := 'ok';
end $$;

-- Outcome: ok (also when repeated), not_found or closed. Open reservations end at once; submitted recordings are untouched.
create or replace function public.revoke_capture_task(p_task_id uuid,p_reason text) returns text
language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_state text; v_count integer;
begin
 perform public.capture_require_staff('capture.task.manage');
 if p_reason is null or length(trim(p_reason)) not between 5 and 500 then raise exception 'a revocation reason is required' using errcode='22023'; end if;
 select state into v_state from public.capture_tasks where id=p_task_id for update;
 if v_state is null then return 'not_found'; end if;
 if v_state='revoked' then return 'ok'; end if;
 if v_state='closed' then return 'closed'; end if;
 update public.capture_tasks set state='revoked',revoked_at=now(),revoked_by=auth.uid(),revoke_reason=trim(p_reason) where id=p_task_id;
 update public.capture_task_reservations set state=case when state='HELD' and expires_at<=now() then 'EXPIRED' else 'REVOKED_BY_OPS' end
   where task_id=p_task_id and state in ('HELD','ACTIVE');
 get diagnostics v_count = row_count;
 perform public.capture_audit('capture.task_revoked','capture_task',p_task_id,jsonb_build_object('reason',trim(p_reason),'reservations_ended',v_count));
 return 'ok';
end $$;

-- Access -------------------------------------------------------------------------------------------------------------------
alter table public.capture_profile_versions enable row level security;
alter table public.capture_tasks enable row level security;
alter table public.capture_task_reservations enable row level security;
alter table public.capture_consents enable row level security;
drop policy if exists capture_task_reservations_read on public.capture_task_reservations;
create policy capture_task_reservations_read on public.capture_task_reservations for select to egvox_api
 using (contributor_user_id=(select auth.uid()) or (select public.has_permission('capture.task.manage',null)));
-- A contributor keeps sight of a task they reserved, so the app can explain an expired or revoked reservation.
drop policy if exists capture_tasks_read on public.capture_tasks;
create policy capture_tasks_read on public.capture_tasks for select to egvox_api
 using (id in (select m.task_id from public.my_capture_task_work_orders() m)
  or id in (select r.task_id from public.capture_task_reservations r where r.contributor_user_id=(select auth.uid()))
  or (select public.has_permission('capture.task.manage',null)));
drop policy if exists capture_profile_versions_read on public.capture_profile_versions;
create policy capture_profile_versions_read on public.capture_profile_versions for select to egvox_api
 using ((select public.has_permission('capture.profile.manage',null)) or (select public.has_permission('capture.task.manage',null))
  or (status='published' and id in (select t.profile_version_id from public.capture_tasks t)));
drop policy if exists capture_consents_read on public.capture_consents;
create policy capture_consents_read on public.capture_consents for select to egvox_api
 using (contributor_user_id=(select auth.uid()) or (select public.has_permission('capture.task.manage',null)));

revoke all on public.capture_profile_versions,public.capture_tasks,public.capture_task_reservations,public.capture_consents
 from public,anon,authenticated,egvox_api,egvox_worker;
grant select on public.capture_profile_versions,public.capture_tasks,public.capture_task_reservations,public.capture_consents to egvox_api;

revoke all on function public.capture_profile_version_guard(),public.capture_task_guard(),public.capture_reservation_guard(),
 public.capture_audit(text,text,uuid,jsonb),public.capture_require_staff(text),public.capture_current_binding(uuid),
 public.capture_country_ready(text,text),public.my_capture_task_work_orders(),public.capture_task_ineligible_reasons(uuid),
 public.capture_task_slots(uuid),public.capture_consent_accepted(uuid),public.reserve_capture_task(uuid,uuid,text),
 public.release_capture_reservation(uuid),public.record_capture_consent(uuid,uuid,integer,uuid,uuid),
 public.save_capture_profile(uuid,jsonb,boolean),public.publish_capture_profile(uuid,jsonb),
 public.capture_task_source(uuid,integer,uuid),public.capture_task_source_options(text,text,integer),
 public.capture_task_source_summary(uuid),
 public.create_capture_task(uuid,integer,uuid,uuid,uuid,text,jsonb,integer,integer,timestamptz,timestamptz,text[],integer),
 public.capture_task_rights_evidence(uuid),public.release_capture_task(uuid,jsonb),public.revoke_capture_task(uuid,text)
 from public,anon,authenticated,egvox_api;
grant execute on function public.my_capture_task_work_orders(),public.capture_task_ineligible_reasons(uuid),public.capture_task_slots(uuid),
 public.capture_consent_accepted(uuid),public.reserve_capture_task(uuid,uuid,text),public.release_capture_reservation(uuid),
 public.record_capture_consent(uuid,uuid,integer,uuid,uuid),public.save_capture_profile(uuid,jsonb,boolean),
 public.publish_capture_profile(uuid,jsonb),public.capture_task_source(uuid,integer,uuid),public.capture_task_source_options(text,text,integer),
 public.capture_task_source_summary(uuid),
 public.create_capture_task(uuid,integer,uuid,uuid,uuid,text,jsonb,integer,integer,timestamptz,timestamptz,text[],integer),
 public.capture_task_rights_evidence(uuid),public.release_capture_task(uuid,jsonb),public.revoke_capture_task(uuid,text) to egvox_api;

commit;
