-- EgvoX Phase 17 (compliance block): rights evidence storage for media rights declarations, configurable retention
-- policies with legal holds, and data subject requests (Master PRD Phase 17 "Rights/compliance", §10.1–10.3, §7.4, §18.3
-- `retention_policies`/`data_subject_requests`, §20.7 audit, §32 item 9 "retention schedule per data category").
-- Retention periods and statutory response windows seeded here are CONFIGURATION awaiting owner/legal review
-- (review_status='owner_review_required'); they are not legal conclusions (PRD §10.2 "not legal advice").
-- Ordered and idempotent.
begin;

-- 1. Permissions ---------------------------------------------------------------------------------------------------
insert into public.permissions(id,description) values
 ('compliance.read','Read compliance queues: data subject requests, retention policies, retention runs and legal holds'),
 ('compliance.dsr.manage','Verify, process, export and fulfil data subject requests'),
 ('compliance.retention.manage','Change retention policies and run retention sweeps'),
 ('compliance.retention.approve','Record owner/legal approval of a retention policy version'),
 ('compliance.legal_hold.manage','Place and release legal holds that suspend retention purges and erasure')
on conflict(id) do update set description=excluded.description;
insert into public.role_permissions(role_id,permission_id)
select r.id,p.id from public.roles r cross join public.permissions p
where (r.id in ('compliance_officer','super_admin') and p.id in ('compliance.read','compliance.dsr.manage','compliance.retention.manage','compliance.legal_hold.manage'))
   or (r.id='super_admin' and p.id='compliance.retention.approve')
   or (r.id='trust_safety' and p.id in ('compliance.read','compliance.legal_hold.manage'))
on conflict do nothing;

create or replace function public.compliance_reject_mutation() returns trigger language plpgsql set search_path=pg_catalog,public as $$
begin raise exception '% rows are immutable/append-only',tg_table_name using errcode='55000'; end $$;
revoke all on function public.compliance_reject_mutation() from public,anon,authenticated;

-- 2. Retention policies (configuration per data category; versioned) --------------------------------------------------
create table if not exists public.retention_policies (
 category text primary key check(category in ('rejected_media','superseded_media','rights_evidence','portfolio_media',
   'verification_documents','dsr_exports','financial_records','audit_logs')),
 description text not null check(length(trim(description)) between 10 and 500),
 retention_days integer not null check(retention_days between 1 and 36500),
 minimum_days integer not null default 1 check(minimum_days between 1 and 36500),
 action text not null check(action in ('purge','retain')),
 legal_basis text not null check(length(trim(legal_basis)) between 5 and 1000),
 automated boolean not null,
 review_status text not null default 'owner_review_required' check(review_status in ('owner_review_required','approved')),
 version integer not null default 1 check(version between 1 and 100000),
 approved_by uuid references public.profiles(id),
 approved_at timestamptz,
 updated_by uuid references public.profiles(id),
 updated_at timestamptz not null default now(),
 check(retention_days>=minimum_days),
 check(action='purge' or not automated),
 check((review_status='approved')=(approved_by is not null and approved_at is not null))
);
create table if not exists public.retention_policy_versions (
 id bigint generated always as identity primary key,
 category text not null references public.retention_policies(category) on delete restrict,
 version integer not null,
 retention_days integer not null,
 action text not null,
 legal_basis text not null,
 automated boolean not null,
 event text not null check(event in ('seeded','changed','approved')),
 reason text not null check(length(trim(reason)) between 5 and 1000),
 changed_by uuid references public.profiles(id),
 created_at timestamptz not null default now(),
 unique(category,version,event)
);
drop trigger if exists retention_policy_versions_append_only on public.retention_policy_versions;
create trigger retention_policy_versions_append_only before update or delete on public.retention_policy_versions
 for each row execute function public.compliance_reject_mutation();

insert into public.retention_policies(category,description,retention_days,minimum_days,action,legal_basis,automated) values
 ('rejected_media','Raw media versions rejected by QA or replaced during rework, kept for dispute windows before deletion',30,7,'purge',
   'Data minimisation; dispute window for QA decisions (owner review)',true),
 ('superseded_media','Accepted raw media no longer licensed or delivered, reviewed before deletion',365,30,'retain',
   'Contractual delivery and licence terms (owner review)',false),
 ('rights_evidence','Rights and consent evidence after revocation or expiry, kept to defend granted rights',1825,365,'purge',
   'Defence of legal claims over granted rights (owner review)',true),
 ('portfolio_media','Portfolio previews after revocation, expiry or takedown',30,1,'purge','Consent withdrawal and takedown (owner review)',true),
 ('verification_documents','Organization and identity verification documents after the account relationship ends',1825,365,'retain',
   'KYB/KYC and anti-fraud obligations (owner review)',false),
 ('dsr_exports','Personal data export packages generated for access and portability requests',7,1,'purge',
   'Minimise exposure of export copies',true),
 ('financial_records','Payments, invoices, ledger, payouts and refunds',3650,3650,'retain',
   'Statutory bookkeeping and tax record keeping (owner review)',false),
 ('audit_logs','Security and privileged-action audit trail',2555,365,'retain','Security accountability (owner review)',false)
on conflict(category) do nothing;
insert into public.retention_policy_versions(category,version,retention_days,action,legal_basis,automated,event,reason)
select category,version,retention_days,action,legal_basis,automated,'seeded','Default configuration awaiting owner/legal review'
from public.retention_policies on conflict do nothing;

-- Current retention days for workers (rejected media) with a safe fallback.
create or replace function public.retention_days_for(p_category text,p_default integer) returns integer language sql stable security definer
set search_path=pg_catalog,public as $$ select coalesce((select retention_days from public.retention_policies where category=p_category),p_default) $$;
revoke all on function public.retention_days_for(text,integer) from public,anon,authenticated;
grant execute on function public.retention_days_for(text,integer) to egvox_api,egvox_worker;

-- 3. Legal holds (suspend purges and erasure for a subject) -------------------------------------------------------------
create table if not exists public.legal_holds (
 id uuid primary key default gen_random_uuid(),
 subject_type text not null check(subject_type in ('user','organization','work_order','media_file','dispute','official_project')),
 subject_id uuid not null,
 reason text not null check(length(trim(reason)) between 10 and 2000),
 case_reference text check(case_reference is null or length(trim(case_reference)) between 2 and 120),
 status text not null default 'active' check(status in ('active','released')),
 placed_by uuid not null references public.profiles(id),
 placed_at timestamptz not null default now(),
 released_by uuid references public.profiles(id),
 released_at timestamptz,
 release_reason text check(release_reason is null or length(trim(release_reason)) between 10 and 2000),
 check((status='released')=(released_at is not null and released_by is not null and release_reason is not null))
);
create index if not exists legal_holds_subject_idx on public.legal_holds(subject_type,subject_id) where status='active';
create or replace function public.legal_hold_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if tg_op='DELETE' then raise exception 'legal holds are kept for audit' using errcode='55000'; end if;
 if tg_op='INSERT' then
   if new.status<>'active' then raise exception 'legal holds start active' using errcode='23514'; end if;
   return new;
 end if;
 if row(new.id,new.subject_type,new.subject_id,new.reason,new.case_reference,new.placed_by,new.placed_at)
    is distinct from row(old.id,old.subject_type,old.subject_id,old.reason,old.case_reference,old.placed_by,old.placed_at) then
   raise exception 'legal hold terms are immutable; release and place a new hold' using errcode='55000';
 end if;
 if old.status='released' then raise exception 'released legal holds are final' using errcode='55000'; end if;
 return new;
end $$;
revoke all on function public.legal_hold_guard() from public,anon,authenticated;
drop trigger if exists legal_holds_guard on public.legal_holds;
create trigger legal_holds_guard before insert or update or delete on public.legal_holds for each row execute function public.legal_hold_guard();

create or replace function public.legal_hold_active(p_subject_type text,p_subject_id uuid) returns boolean language sql stable security definer
set search_path=pg_catalog,public as $$
 select exists(select 1 from public.legal_holds h where h.status='active' and h.subject_type=p_subject_type and h.subject_id=p_subject_id)
$$;
-- A media version is held when its file, Work Order, contributor or organization is held.
create or replace function public.media_version_on_hold(p_version_id uuid) returns boolean language sql stable security definer
set search_path=pg_catalog,public as $$
 select exists(select 1 from public.media_file_versions v join public.media_files f on f.id=v.media_file_id
   join public.legal_holds h on h.status='active' and (
     (h.subject_type='media_file' and h.subject_id=f.id) or (h.subject_type='work_order' and h.subject_id=f.work_order_id)
     or (h.subject_type='user' and h.subject_id=f.freelancer_user_id) or (h.subject_type='organization' and h.subject_id=f.organization_id))
   where v.id=p_version_id)
$$;
-- Evidence is protected while held, or while it supports a declared/verified media rights declaration.
create or replace function public.rights_evidence_protected(p_document_id uuid) returns boolean language sql stable security definer
set search_path=pg_catalog,public as $$
 select exists(select 1 from public.rights_evidence_documents d where d.id=p_document_id and (d.legal_hold
     or public.legal_hold_active('user',d.freelancer_user_id)
     or exists(select 1 from public.media_rights_declarations r, jsonb_array_elements(r.evidence) e
        where r.status in ('declared','verified') and e->>'document_id'=d.id::text)))
$$;
revoke all on function public.legal_hold_active(text,uuid),public.media_version_on_hold(uuid),public.rights_evidence_protected(uuid) from public,anon,authenticated;
grant execute on function public.legal_hold_active(text,uuid),public.media_version_on_hold(uuid),public.rights_evidence_protected(uuid) to egvox_api,egvox_worker;

-- Database backstops: purges cannot proceed against a hold or against evidence that supports granted rights.
create or replace function public.media_version_purge_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if new.status='deleted' and old.status<>'deleted' and public.media_version_on_hold(new.id) then
   raise exception 'legal hold blocks deletion of this media version' using errcode='55000';
 end if;
 return new;
end $$;
revoke all on function public.media_version_purge_guard() from public,anon,authenticated;
drop trigger if exists media_file_versions_purge_guard on public.media_file_versions;
create trigger media_file_versions_purge_guard before update on public.media_file_versions for each row execute function public.media_version_purge_guard();

create or replace function public.rights_evidence_purge_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if new.purged_at is not null and old.purged_at is null and public.rights_evidence_protected(new.id) then
   raise exception 'rights evidence under legal hold or supporting an active rights declaration cannot be purged' using errcode='55000';
 end if;
 return new;
end $$;
revoke all on function public.rights_evidence_purge_guard() from public,anon,authenticated;
drop trigger if exists rights_evidence_purge_guard on public.rights_evidence_documents;
create trigger rights_evidence_purge_guard before update on public.rights_evidence_documents for each row execute function public.rights_evidence_purge_guard();

-- 4. Rights evidence storage for media rights declarations -------------------------------------------------------------
-- Evidence uploads are malware scanned; references in declarations must point to the contributor's own, clean, unrevoked
-- stored documents with a matching SHA-256 (storage of the file is still not proof of rights: an independent reviewer decides).
alter table public.rights_evidence_documents add column if not exists scan_result text not null default 'pending'
 check(scan_result in ('pending','clean','infected','unavailable'));
alter table public.rights_evidence_documents add column if not exists scanned_at timestamptz;

create or replace function public.media_rights_evidence_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare e jsonb; d record;
begin
 if tg_op='UPDATE' and new.evidence is not distinct from old.evidence then return new; end if;
 for e in select * from jsonb_array_elements(new.evidence) loop
   if coalesce(e->>'document_id','')='' then
     raise exception 'rights evidence must reference a stored private evidence document' using errcode='23514';
   end if;
   select * into d from public.rights_evidence_documents where id=(e->>'document_id')::uuid;
   if d is null or d.freelancer_user_id<>new.contributor_user_id then
     raise exception 'rights evidence must be the contributor''s own stored document' using errcode='23514';
   end if;
   if d.document_status in ('revoked','expired','rejected') or d.purged_at is not null or d.scan_result<>'clean' then
     raise exception 'rights evidence documents must be malware-scanned clean and not revoked, expired or rejected' using errcode='23514';
   end if;
   if e->>'sha256' is distinct from d.checksum_sha256 then
     raise exception 'rights evidence fingerprint does not match the stored document' using errcode='23514';
   end if;
 end loop;
 return new;
end $$;
revoke all on function public.media_rights_evidence_guard() from public,anon,authenticated;
drop trigger if exists media_rights_evidence_guard on public.media_rights_declarations;
create trigger media_rights_evidence_guard before insert or update on public.media_rights_declarations
 for each row execute function public.media_rights_evidence_guard();

-- Storage path of a declaration's evidence document for an authorized, independent rights reviewer or the contributor.
create or replace function public.rights_declaration_evidence_path(p_declaration_id uuid,p_document_id uuid) returns jsonb
language plpgsql stable security definer set search_path=pg_catalog,public as $$
declare r record; d record;
begin
 select * into r from public.media_rights_declarations where id=p_declaration_id;
 if r is null or not exists(select 1 from jsonb_array_elements(r.evidence) e where e->>'document_id'=p_document_id::text) then return null; end if;
 if not (r.contributor_user_id=auth.uid() or (public.has_permission('rights.review',null)
     and not exists(select 1 from public.organization_members m where m.organization_id=r.organization_id and m.user_id=auth.uid() and m.status='active'))) then
   return null;
 end if;
 select * into d from public.rights_evidence_documents where id=p_document_id;
 return jsonb_build_object('storage_path',d.storage_path,'original_filename',d.original_filename,'mime_type',d.mime_type,'purged',d.purged_at is not null,
   'scan_result',d.scan_result,'checksum_sha256',d.checksum_sha256);
end $$;
revoke all on function public.rights_declaration_evidence_path(uuid,uuid) from public,anon,authenticated;
grant execute on function public.rights_declaration_evidence_path(uuid,uuid) to egvox_api;

-- 5. Retention runs (sweep log) -------------------------------------------------------------------------------------------
create table if not exists public.retention_runs (
 id uuid primary key default gen_random_uuid(),
 category text not null references public.retention_policies(category) on delete restrict,
 policy_version integer not null,
 started_by uuid not null references public.profiles(id),
 evaluated integer not null default 0 check(evaluated>=0),
 scheduled integer not null default 0 check(scheduled>=0),
 skipped_hold integer not null default 0 check(skipped_hold>=0),
 skipped_protected integer not null default 0 check(skipped_protected>=0),
 details jsonb not null default '{}'::jsonb check(jsonb_typeof(details)='object'),
 created_at timestamptz not null default now()
);
create index if not exists retention_runs_idx on public.retention_runs(category,created_at desc);
drop trigger if exists retention_runs_append_only on public.retention_runs;
create trigger retention_runs_append_only before update or delete on public.retention_runs for each row execute function public.compliance_reject_mutation();

-- Sweep: schedules purges for eligible items of an automated purge category, skipping holds and protected evidence.
create or replace function public.compliance_run_retention(p_category text) returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare p record; v_eval int:=0; v_sched int:=0; v_hold int:=0; v_prot int:=0; v_id uuid; rec record;
begin
 if auth.uid() is null or not public.has_permission('compliance.retention.manage',null) then
   raise exception 'compliance retention authority required' using errcode='42501';
 end if;
 select * into p from public.retention_policies where category=p_category;
 if p is null then raise exception 'unknown retention category' using errcode='22023'; end if;
 if p.action<>'purge' or not p.automated then raise exception 'this category is retained or reviewed manually; no automated purge' using errcode='23514'; end if;
 if p_category='rejected_media' then
   for rec in select v.id from public.media_file_versions v where v.status in ('rejected','rework_required','expired') and v.deleted_at is null
       and v.updated_at < now()-make_interval(days=>p.retention_days) loop
     v_eval:=v_eval+1;
     if public.media_version_on_hold(rec.id) then v_hold:=v_hold+1; continue; end if;
     update public.media_file_versions set retention_until=least(coalesce(retention_until,now()),now()) where id=rec.id;
     insert into public.media_processing_jobs(job_type,version_id,idempotency_key) values('purge',rec.id,'purge-version:'||rec.id)
       on conflict(idempotency_key) do update set status=case when public.media_processing_jobs.status in ('dead_letter','cancelled') then 'queued' else public.media_processing_jobs.status end,
         available_at=now(),updated_at=now();
     v_sched:=v_sched+1;
   end loop;
 elsif p_category in ('rights_evidence','portfolio_media') then
   for rec in select d.id,d.document_version from public.rights_evidence_documents d where p_category='rights_evidence'
       and d.document_status in ('revoked','expired','rejected') and d.purged_at is null
       and greatest(coalesce(d.revoked_at,d.updated_at),d.updated_at) < now()-make_interval(days=>p.retention_days) loop
     v_eval:=v_eval+1;
     if public.rights_evidence_protected(rec.id) then
       if public.legal_hold_active('user',(select freelancer_user_id from public.rights_evidence_documents where id=rec.id))
          or (select legal_hold from public.rights_evidence_documents where id=rec.id) then v_hold:=v_hold+1; else v_prot:=v_prot+1; end if;
       continue;
     end if;
     update public.rights_evidence_documents set retention_until=least(retention_until,now()),
       document_status=case when document_status='rejected' then 'expired' else document_status end,updated_at=now() where id=rec.id;
     insert into public.portfolio_lifecycle_jobs(job_type,resource_type,resource_id,idempotency_key)
       values('storage_purge','rights_evidence_document',rec.id,'purge-evidence:'||rec.id||':'||rec.document_version) on conflict(idempotency_key) do nothing;
     v_sched:=v_sched+1;
   end loop;
   for rec in select a.id,a.media_version from public.portfolio_assets a where p_category='portfolio_media'
       and a.rights_status in ('revoked','expired','takedown') and a.storage_purge_pending and a.updated_at < now()-make_interval(days=>p.retention_days) loop
     v_eval:=v_eval+1;
     if (select legal_hold from public.portfolio_assets where id=rec.id)
        or public.legal_hold_active('user',(select freelancer_user_id from public.portfolio_assets where id=rec.id)) then v_hold:=v_hold+1; continue; end if;
     update public.portfolio_assets set retention_until=least(retention_until,now()),updated_at=now() where id=rec.id;
     insert into public.portfolio_lifecycle_jobs(job_type,resource_type,resource_id,idempotency_key)
       values('storage_purge','portfolio_asset',rec.id,'purge-asset:'||rec.id||':'||rec.media_version) on conflict(idempotency_key) do nothing;
     v_sched:=v_sched+1;
   end loop;
 elsif p_category='dsr_exports' then
   for rec in select x.id,x.request_id from public.dsr_exports x where x.purged_at is null and (x.expires_at<now()
       or x.created_at < now()-make_interval(days=>p.retention_days)) loop
     v_eval:=v_eval+1;
     update public.dsr_exports set content='{}'::jsonb,purged_at=now() where id=rec.id;
     v_sched:=v_sched+1;
   end loop;
 end if;
 insert into public.retention_runs(category,policy_version,started_by,evaluated,scheduled,skipped_hold,skipped_protected,details)
   values(p_category,p.version,auth.uid(),v_eval,v_sched,v_hold,v_prot,jsonb_build_object('retention_days',p.retention_days)) returning id into v_id;
 insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
   values(auth.uid(),'compliance.retention.run','retention_run',v_id,jsonb_build_object('category',p_category,'scheduled',v_sched,'skipped_hold',v_hold));
 return jsonb_build_object('id',v_id,'category',p_category,'evaluated',v_eval,'scheduled',v_sched,'skipped_hold',v_hold,'skipped_protected',v_prot);
end $$;
revoke all on function public.compliance_run_retention(text) from public,anon,authenticated;
grant execute on function public.compliance_run_retention(text) to egvox_api;

-- Policy change (versioned, reasoned, never below the statutory floor) and owner approval.
create or replace function public.compliance_set_retention(p_category text,p_days integer,p_action text,p_legal_basis text,p_automated boolean,p_reason text)
returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare p record;
begin
 if auth.uid() is null or not public.has_permission('compliance.retention.manage',null) then raise exception 'compliance retention authority required' using errcode='42501'; end if;
 if length(trim(coalesce(p_reason,'')))<5 then raise exception 'policy changes need a reason' using errcode='23514'; end if;
 select * into p from public.retention_policies where category=p_category for update;
 if p is null then raise exception 'unknown retention category' using errcode='22023'; end if;
 if p_days<p.minimum_days then raise exception 'retention cannot be shorter than the statutory minimum of % days',p.minimum_days using errcode='23514'; end if;
 update public.retention_policies set retention_days=p_days,action=p_action,legal_basis=p_legal_basis,automated=p_automated,version=version+1,
   review_status='owner_review_required',approved_by=null,approved_at=null,updated_by=auth.uid(),updated_at=now() where category=p_category;
 insert into public.retention_policy_versions(category,version,retention_days,action,legal_basis,automated,event,reason,changed_by)
   values(p_category,p.version+1,p_days,p_action,p_legal_basis,p_automated,'changed',p_reason,auth.uid());
 insert into public.audit_events(actor_user_id,action,target_type,metadata)
   values(auth.uid(),'compliance.retention.changed','retention_policy',jsonb_build_object('category',p_category,'version',p.version+1,'days',p_days,'action',p_action));
 return jsonb_build_object('category',p_category,'version',p.version+1,'review_status','owner_review_required');
end $$;
create or replace function public.compliance_approve_retention(p_category text,p_reason text) returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $$
declare p record;
begin
 if auth.uid() is null or not public.has_permission('compliance.retention.approve',null) then raise exception 'retention approval authority required' using errcode='42501'; end if;
 select * into p from public.retention_policies where category=p_category for update;
 if p is null then raise exception 'unknown retention category' using errcode='22023'; end if;
 if p.review_status='approved' then return jsonb_build_object('category',p_category,'version',p.version,'review_status','approved'); end if;
 update public.retention_policies set review_status='approved',approved_by=auth.uid(),approved_at=now() where category=p_category;
 insert into public.retention_policy_versions(category,version,retention_days,action,legal_basis,automated,event,reason,changed_by)
   values(p_category,p.version,p.retention_days,p.action,p.legal_basis,p.automated,'approved',coalesce(nullif(trim(p_reason),''),'Approved by owner'),auth.uid());
 insert into public.audit_events(actor_user_id,action,target_type,metadata)
   values(auth.uid(),'compliance.retention.approved','retention_policy',jsonb_build_object('category',p_category,'version',p.version));
 return jsonb_build_object('category',p_category,'version',p.version,'review_status','approved');
end $$;
revoke all on function public.compliance_set_retention(text,integer,text,text,boolean,text),public.compliance_approve_retention(text,text) from public,anon,authenticated;
grant execute on function public.compliance_set_retention(text,integer,text,text,boolean,text),public.compliance_approve_retention(text,text) to egvox_api;

-- 6. Data subject requests ------------------------------------------------------------------------------------------------
create table if not exists public.privacy_jurisdictions (
 code text primary key check(code ~ '^[A-Z_]{2,20}$'),
 name text not null,
 response_days integer not null check(response_days between 1 and 90),
 extension_days integer not null default 0 check(extension_days between 0 and 90),
 review_status text not null default 'owner_review_required' check(review_status in ('owner_review_required','approved')),
 notes text not null default ''
);
insert into public.privacy_jurisdictions(code,name,response_days,extension_days,notes) values
 ('ID_PDP','Indonesia — Personal Data Protection Law (UU 27/2022)',3,0,'Response window configured conservatively; confirm per request type with counsel.'),
 ('GDPR','EU/EEA — General Data Protection Regulation',30,60,'One month, extendable; confirm with counsel.'),
 ('OTHER','Other jurisdiction (configured case by case)',30,0,'Set the applicable window after legal review.')
on conflict(code) do nothing;

create table if not exists public.data_subject_requests (
 id uuid primary key default gen_random_uuid(),
 code text not null unique check(code ~ '^DSR-[0-9]{8}-[0-9A-F]{6}$'),
 subject_user_id uuid references public.profiles(id) on delete restrict,
 external_subject_reference text check(external_subject_reference is null or length(trim(external_subject_reference)) between 3 and 300),
 request_type text not null check(request_type in ('access','correction','deletion','restriction','objection','portability','consent_withdrawal')),
 jurisdiction text not null references public.privacy_jurisdictions(code),
 received_via text not null check(received_via in ('self_service','operator')),
 description text not null check(length(trim(description)) between 10 and 4000),
 related_resources jsonb not null default '[]'::jsonb check(jsonb_typeof(related_resources)='array' and jsonb_array_length(related_resources)<=50),
 status text not null default 'received' check(status in ('received','identity_verification','in_progress','awaiting_subject','fulfilled',
   'partially_fulfilled','rejected','withdrawn')),
 due_at timestamptz not null,
 extended_due_at timestamptz,
 extension_reason text check(extension_reason is null or length(trim(extension_reason)) between 10 and 1000),
 identity_verified_at timestamptz,
 identity_verified_by uuid references public.profiles(id),
 identity_method text check(identity_method is null or identity_method in ('authenticated_session','document_check','other')),
 assigned_to uuid references public.profiles(id),
 outcome_summary text check(outcome_summary is null or length(trim(outcome_summary)) between 10 and 4000),
 exceptions jsonb not null default '[]'::jsonb check(jsonb_typeof(exceptions)='array'),
 erasure_applied_at timestamptz,
 closed_at timestamptz,
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 check(subject_user_id is not null or external_subject_reference is not null),
 check(received_via='operator' or subject_user_id is not null),
 check((identity_verified_at is null)=(identity_method is null)),
 check(status not in ('fulfilled','partially_fulfilled') or (identity_verified_at is not null and outcome_summary is not null)),
 check(status<>'partially_fulfilled' or jsonb_array_length(exceptions)>=1),
 check(status<>'rejected' or outcome_summary is not null),
 check((status in ('fulfilled','partially_fulfilled','rejected','withdrawn'))=(closed_at is not null)),
 check(extended_due_at is null or (extended_due_at>due_at and extension_reason is not null))
);
create index if not exists dsr_subject_idx on public.data_subject_requests(subject_user_id,created_at desc);
create index if not exists dsr_queue_idx on public.data_subject_requests(status,due_at);

create or replace function public.dsr_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if tg_op='DELETE' then raise exception 'data subject requests are kept for accountability' using errcode='55000'; end if;
 if tg_op='INSERT' then
   if new.status not in ('received','in_progress') then raise exception 'requests start received' using errcode='23514'; end if;
   return new;
 end if;
 if row(new.id,new.code,new.subject_user_id,new.external_subject_reference,new.request_type,new.jurisdiction,new.received_via,new.description,
        new.due_at,new.created_by,new.created_at)
    is distinct from row(old.id,old.code,old.subject_user_id,old.external_subject_reference,old.request_type,old.jurisdiction,old.received_via,old.description,
        old.due_at,old.created_by,old.created_at) then
   raise exception 'the request record is immutable; corrections are recorded as events' using errcode='55000';
 end if;
 if old.closed_at is not null and row(new.*) is distinct from row(old.*) then raise exception 'closed requests are final' using errcode='55000'; end if;
 if new.status<>old.status and not (
   (old.status='received' and new.status in ('identity_verification','in_progress','rejected','withdrawn')) or
   (old.status='identity_verification' and new.status in ('in_progress','rejected','withdrawn')) or
   (old.status='in_progress' and new.status in ('awaiting_subject','fulfilled','partially_fulfilled','rejected')) or
   (old.status='awaiting_subject' and new.status in ('in_progress','withdrawn','rejected'))) then
   raise exception 'invalid request transition % -> %',old.status,new.status using errcode='23514';
 end if;
 if new.status='in_progress' and old.status<>'in_progress' and new.identity_verified_at is null then
   raise exception 'verify the requester identity before processing' using errcode='23514';
 end if;
 if new.erasure_applied_at is distinct from old.erasure_applied_at and old.erasure_applied_at is not null then
   raise exception 'erasure is recorded once' using errcode='55000';
 end if;
 new.updated_at:=now();
 return new;
end $$;
revoke all on function public.dsr_guard() from public,anon,authenticated;
drop trigger if exists data_subject_requests_guard on public.data_subject_requests;
create trigger data_subject_requests_guard before insert or update or delete on public.data_subject_requests for each row execute function public.dsr_guard();

create table if not exists public.dsr_events (
 id bigint generated always as identity primary key,
 request_id uuid not null references public.data_subject_requests(id) on delete restrict,
 actor_user_id uuid not null references public.profiles(id) on delete restrict,
 action text not null check(action ~ '^dsr\.[a-z_.]{3,60}$'),
 note text not null default '' check(length(note)<=4000),
 metadata jsonb not null default '{}'::jsonb check(jsonb_typeof(metadata)='object'),
 created_at timestamptz not null default now()
);
create index if not exists dsr_events_idx on public.dsr_events(request_id,created_at);
drop trigger if exists dsr_events_append_only on public.dsr_events;
create trigger dsr_events_append_only before update or delete on public.dsr_events for each row execute function public.compliance_reject_mutation();

create table if not exists public.dsr_exports (
 id uuid primary key default gen_random_uuid(),
 request_id uuid not null references public.data_subject_requests(id) on delete restrict,
 subject_user_id uuid not null references public.profiles(id) on delete restrict,
 content jsonb not null check(jsonb_typeof(content)='object'),
 sha256 text not null check(sha256 ~ '^[0-9a-f]{64}$'),
 expires_at timestamptz not null,
 download_count integer not null default 0 check(download_count between 0 and 50),
 purged_at timestamptz,
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 check(expires_at>created_at and expires_at<=created_at+interval '30 days')
);
create index if not exists dsr_exports_request_idx on public.dsr_exports(request_id,created_at desc);
create or replace function public.dsr_export_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 if tg_op='DELETE' then raise exception 'export records are kept; content is purged by retention' using errcode='55000'; end if;
 if row(new.id,new.request_id,new.subject_user_id,new.sha256,new.expires_at,new.created_by,new.created_at)
    is distinct from row(old.id,old.request_id,old.subject_user_id,old.sha256,old.expires_at,old.created_by,old.created_at) then
   raise exception 'export records are immutable' using errcode='55000';
 end if;
 if old.purged_at is not null and (new.content is distinct from old.content or new.purged_at is distinct from old.purged_at) then
   raise exception 'purged exports are final' using errcode='55000';
 end if;
 if new.content is distinct from old.content and new.purged_at is null then raise exception 'export content is immutable until purged' using errcode='55000'; end if;
 if new.download_count<old.download_count then raise exception 'download counters only increase' using errcode='55000'; end if;
 return new;
end $$;
revoke all on function public.dsr_export_guard() from public,anon,authenticated;
drop trigger if exists dsr_exports_guard on public.dsr_exports;
create trigger dsr_exports_guard before update or delete on public.dsr_exports for each row execute function public.dsr_export_guard();

-- Personal data export (access / portability): the subject's own records across domains, without storage keys, secrets or
-- other people's personal data. Restricted to compliance processing of a verified request.
create or replace function public.dsr_build_export(p_request_id uuid) returns jsonb language plpgsql stable security definer
set search_path=pg_catalog,public,auth as $$
declare r record; u uuid;
begin
 if not public.has_permission('compliance.dsr.manage',null) then raise exception 'compliance authority required' using errcode='42501'; end if;
 select * into r from public.data_subject_requests where id=p_request_id;
 if r is null or r.subject_user_id is null then raise exception 'exports are generated for platform account holders' using errcode='23514'; end if;
 if r.identity_verified_at is null then raise exception 'verify the requester identity before exporting' using errcode='23514'; end if;
 u:=r.subject_user_id;
 return jsonb_build_object(
  'generated_at',now(),'request_code',r.code,'subject_user_id',u,
  'account',(select jsonb_build_object('email',au.email,'created_at',au.created_at) from auth.users au where au.id=u),
  'profile',(select to_jsonb(p) - 'updated_at' from public.profiles p where p.id=u),
  'preferences',(select to_jsonb(x) from public.user_preferences x where x.user_id=u),
  'platform_roles',coalesce((select jsonb_agg(jsonb_build_object('role',a.role_id,'status',a.status,'created_at',a.created_at)) from public.user_role_assignments a where a.user_id=u),'[]'::jsonb),
  'organization_memberships',coalesce((select jsonb_agg(jsonb_build_object('organization',o.legal_name,'role',m.role_id,'status',m.status,'created_at',m.created_at))
     from public.organization_members m join public.organizations o on o.id=m.organization_id where m.user_id=u),'[]'::jsonb),
  'freelancer_profile',(select to_jsonb(f) from public.freelancer_profiles f where f.user_id=u),
  'freelancer_roles',coalesce((select jsonb_agg(to_jsonb(r2)) from public.freelancer_profile_roles r2 where r2.user_id=u),'[]'::jsonb),
  'service_listings',coalesce((select jsonb_agg(jsonb_build_object('id',s.id,'title',s.title,'role',s.role_id,'status',s.status,'created_at',s.created_at)) from public.service_listings s where s.freelancer_user_id=u),'[]'::jsonb),
  'portfolio_assets',coalesce((select jsonb_agg(jsonb_build_object('id',a.id,'rights_status',a.rights_status,'moderation_status',a.moderation_status,'created_at',a.created_at))
     from public.portfolio_assets a where a.freelancer_user_id=u),'[]'::jsonb),
  'rights_evidence_documents',coalesce((select jsonb_agg(jsonb_build_object('id',d.id,'type',d.evidence_type,'version',d.document_version,'filename',d.original_filename,
     'sha256',d.checksum_sha256,'status',d.document_status,'purged_at',d.purged_at,'created_at',d.created_at)) from public.rights_evidence_documents d where d.freelancer_user_id=u),'[]'::jsonb),
  'project_applications',coalesce((select jsonb_agg(jsonb_build_object('project',l.title,'status',a.status,'created_at',a.created_at))
     from public.project_applications a join public.project_listings l on l.id=a.project_id where a.freelancer_user_id=u),'[]'::jsonb),
  'conflict_declarations',coalesce((select jsonb_agg(jsonb_build_object('subject_type',c.subject_type,'relationship',c.relationship,'status',c.status,'created_at',c.created_at))
     from public.freelancer_conflict_declarations c where c.user_id=u),'[]'::jsonb),
  'offers',coalesce((select jsonb_agg(jsonb_build_object('id',o.id,'status',o.status,'currency',o.currency,'created_at',o.created_at)) from public.offers o where o.freelancer_user_id=u),'[]'::jsonb),
  'work_orders',coalesce((select jsonb_agg(jsonb_build_object('code',w.code,'status',w.status,'currency',w.currency,'created_at',w.created_at)) from public.work_orders w where w.freelancer_user_id=u),'[]'::jsonb),
  'media_uploads',coalesce((select jsonb_agg(jsonb_build_object('file_id',f.id,'title',f.title,'version',v.version,'status',v.status,'sha256',v.sha256,'size_bytes',v.size_bytes,
     'uploaded_at',v.uploaded_at,'deleted_at',v.deleted_at)) from public.media_files f join public.media_file_versions v on v.media_file_id=f.id where f.freelancer_user_id=u),'[]'::jsonb),
  'rights_declarations',coalesce((select jsonb_agg(jsonb_build_object('id',d.id,'media_version_id',d.media_version_id,'status',d.status,'participant_consent',d.participant_consent,
     'created_at',d.created_at)) from public.media_rights_declarations d where d.contributor_user_id=u),'[]'::jsonb),
  'workforce_allocations',coalesce((select jsonb_agg(jsonb_build_object('id',a.id,'status',a.status,'role',a.role_id,'created_at',a.created_at)) from public.workforce_allocations a where a.freelancer_user_id=u),'[]'::jsonb),
  'payouts',coalesce((select jsonb_agg(jsonb_build_object('currency',p.currency,'amount_minor',p.amount_minor,'status',p.status,'created_at',p.created_at)) from public.payouts p where p.freelancer_user_id=u),'[]'::jsonb),
  'notifications',coalesce((select jsonb_agg(jsonb_build_object('event_type',n.event_type,'title',n.title,'created_at',n.created_at) order by n.created_at desc)
     from (select * from public.notifications where recipient_user_id=u order by created_at desc limit 500) n),'[]'::jsonb),
  'privacy_requests',coalesce((select jsonb_agg(jsonb_build_object('code',q.code,'type',q.request_type,'status',q.status,'created_at',q.created_at)) from public.data_subject_requests q where q.subject_user_id=u),'[]'::jsonb),
  'audit_trail',coalesce((select jsonb_agg(jsonb_build_object('action',e.action,'target_type',e.target_type,'created_at',e.created_at) order by e.created_at desc)
     from (select * from public.audit_events where actor_user_id=u order by created_at desc limit 1000) e),'[]'::jsonb));
end $$;
revoke all on function public.dsr_build_export(uuid) from public,anon,authenticated;
grant execute on function public.dsr_build_export(uuid) to egvox_api;

-- Erasure readiness: obligations that block or limit deletion of the subject's account data.
create or replace function public.dsr_erasure_assessment(p_request_id uuid) returns jsonb language plpgsql stable security definer
set search_path=pg_catalog,public as $$
declare r record; u uuid; v_block jsonb:='[]'::jsonb; v_keep jsonb:='[]'::jsonb;
begin
 if not public.has_permission('compliance.dsr.manage',null) then raise exception 'compliance authority required' using errcode='42501'; end if;
 select * into r from public.data_subject_requests where id=p_request_id;
 if r is null or r.subject_user_id is null then return jsonb_build_object('blocking','[]'::jsonb,'retained','[]'::jsonb); end if;
 u:=r.subject_user_id;
 if public.legal_hold_active('user',u) then v_block:=v_block||jsonb_build_array(jsonb_build_object('category','legal_hold','basis','An active legal hold covers this account')); end if;
 if exists(select 1 from public.work_orders w where w.freelancer_user_id=u and w.status in ('funding_pending','funding_confirmed','active')) then
   v_block:=v_block||jsonb_build_array(jsonb_build_object('category','open_work_orders','basis','Open Work Orders must be completed or canceled first'));
 end if;
 if exists(select 1 from public.disputes d where d.contributor_user_id=u and d.status not in ('resolved','withdrawn')) then
   v_block:=v_block||jsonb_build_array(jsonb_build_object('category','open_disputes','basis','Open disputes must be resolved first'));
 end if;
 if exists(select 1 from public.organization_members m where m.user_id=u and m.status='active' and m.role_id in ('vendor_owner','enterprise_owner')) then
   v_block:=v_block||jsonb_build_array(jsonb_build_object('category','organization_owner','basis','Transfer organization ownership first'));
 end if;
 if exists(select 1 from public.payouts p where p.freelancer_user_id=u) or exists(select 1 from public.acceptance_records a where a.contributor_user_id=u) then
   v_keep:=v_keep||jsonb_build_array(jsonb_build_object('category','financial_records','basis','Payment, acceptance and payout records are retained under the financial records policy'));
 end if;
 if exists(select 1 from public.media_rights_declarations d where d.contributor_user_id=u and d.status='verified') then
   v_keep:=v_keep||jsonb_build_array(jsonb_build_object('category','granted_licences','basis','Rights declarations and evidence supporting licences already granted are retained'));
 end if;
 if exists(select 1 from public.work_orders w where w.freelancer_user_id=u) then
   v_keep:=v_keep||jsonb_build_array(jsonb_build_object('category','contracts','basis','Agreements and Work Orders are retained as contract records'));
 end if;
 return jsonb_build_object('blocking',v_block,'retained',v_keep);
end $$;

-- Erasure: de-identify the account profile and public presence; contract, financial and rights records are retained with
-- the documented exceptions. Atomic; refuses while blocking obligations exist.
create or replace function public.dsr_apply_erasure(p_request_id uuid) returns jsonb language plpgsql security definer
set search_path=pg_catalog,public as $$
declare r record; u uuid; a jsonb; v_listings int; v_assets int;
begin
 if auth.uid() is null or not public.has_permission('compliance.dsr.manage',null) then raise exception 'compliance authority required' using errcode='42501'; end if;
 select * into r from public.data_subject_requests where id=p_request_id for update;
 if r is null or r.subject_user_id is null then raise exception 'erasure applies to platform account holders' using errcode='23514'; end if;
 if r.request_type<>'deletion' then raise exception 'erasure applies to deletion requests' using errcode='23514'; end if;
 if r.status<>'in_progress' then raise exception 'process the request before applying erasure' using errcode='23514'; end if;
 if r.erasure_applied_at is not null then return jsonb_build_object('request_id',r.id,'already_applied',true); end if;
 a:=public.dsr_erasure_assessment(p_request_id);
 if jsonb_array_length(a->'blocking')>0 then raise exception 'erasure is blocked: %',a->'blocking' using errcode='23514'; end if;
 u:=r.subject_user_id;
 update public.profiles set display_name='Deleted user',phone=null,city=null,bio=null,status='deleted',updated_at=now() where id=u;
 update public.freelancer_profiles set profile_status='archived',updated_at=now() where user_id=u and profile_status<>'archived';
 update public.service_listings set status='archived',updated_at=now() where freelancer_user_id=u and status<>'archived';
 get diagnostics v_listings = row_count;
 update public.portfolio_assets set rights_status='revoked',moderation_status='archived',revoked_at=coalesce(revoked_at,now()),storage_purge_pending=true,
   retention_until=least(retention_until,now()),updated_at=now() where freelancer_user_id=u and rights_status='active';
 get diagnostics v_assets = row_count;
 update public.user_role_assignments set status='revoked' where user_id=u and status='active' and role_id like 'freelancer_%';
 update public.organization_members set status='removed' where user_id=u and status='active';
 update public.data_subject_requests set erasure_applied_at=now(),exceptions=a->'retained' where id=r.id;
 insert into public.dsr_events(request_id,actor_user_id,action,metadata) values(r.id,auth.uid(),'dsr.erasure_applied',
   jsonb_build_object('listings_archived',v_listings,'portfolio_assets_revoked',v_assets,'retained',a->'retained'));
 insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
   values(auth.uid(),'compliance.dsr.erasure_applied','data_subject_request',r.id,jsonb_build_object('subject_user_id',u));
 return jsonb_build_object('request_id',r.id,'listings_archived',v_listings,'portfolio_assets_revoked',v_assets,'retained',a->'retained');
end $$;
revoke all on function public.dsr_erasure_assessment(uuid),public.dsr_apply_erasure(uuid) from public,anon,authenticated;
grant execute on function public.dsr_erasure_assessment(uuid),public.dsr_apply_erasure(uuid) to egvox_api;

-- Compliance overview counts.
create or replace function public.compliance_overview() returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public as $$
begin
 if not public.has_permission('compliance.read',null) then return null; end if;
 return jsonb_build_object(
  'dsr_by_status',coalesce((select jsonb_object_agg(status,n) from (select status,count(*) n from public.data_subject_requests group by status) x),'{}'::jsonb),
  'dsr_overdue',(select count(*) from public.data_subject_requests where closed_at is null and coalesce(extended_due_at,due_at)<now()),
  'legal_holds_active',(select count(*) from public.legal_holds where status='active'),
  'policies_awaiting_review',(select count(*) from public.retention_policies where review_status='owner_review_required'),
  'evidence_awaiting_scan',(select count(*) from public.rights_evidence_documents where scan_result in ('pending','unavailable') and purged_at is null),
  'last_runs',coalesce((select jsonb_object_agg(category,created_at) from (select distinct on (category) category,created_at from public.retention_runs order by category,created_at desc) y),'{}'::jsonb));
end $$;
revoke all on function public.compliance_overview() from public,anon,authenticated;
grant execute on function public.compliance_overview() to egvox_api;

-- Audit events written by compliance API actions (server role has no direct insert on audit_events).
create or replace function public.write_compliance_audit_event(p_action text,p_target_type text,p_target_id uuid,p_metadata jsonb default '{}'::jsonb)
returns void language plpgsql security definer set search_path=pg_catalog,public,auth as $$
begin
 if auth.uid() is null or not (public.has_permission('compliance.read',null) or public.has_permission('compliance.legal_hold.manage',null)) then
   raise exception 'compliance authority required' using errcode='42501';
 end if;
 if p_action not in ('compliance.legal_hold.placed','compliance.legal_hold.released','compliance.dsr.export_generated') then
   raise exception 'unsupported compliance audit action' using errcode='22023';
 end if;
 insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata) values(auth.uid(),p_action,p_target_type,p_target_id,coalesce(p_metadata,'{}'::jsonb));
end $$;
revoke all on function public.write_compliance_audit_event(text,text,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.write_compliance_audit_event(text,text,uuid,jsonb) to egvox_api;

-- 7. Row level security -------------------------------------------------------------------------------------------------
alter table public.retention_policies enable row level security;
alter table public.retention_policy_versions enable row level security;
alter table public.legal_holds enable row level security;
alter table public.retention_runs enable row level security;
alter table public.privacy_jurisdictions enable row level security;
alter table public.data_subject_requests enable row level security;
alter table public.dsr_events enable row level security;
alter table public.dsr_exports enable row level security;

drop policy if exists retention_policies_read on public.retention_policies;
create policy retention_policies_read on public.retention_policies for select to egvox_api using (public.has_permission('compliance.read',null));
drop policy if exists retention_policies_worker on public.retention_policies;
create policy retention_policies_worker on public.retention_policies for select to egvox_worker using (true);
drop policy if exists retention_policy_versions_read on public.retention_policy_versions;
create policy retention_policy_versions_read on public.retention_policy_versions for select to egvox_api using (public.has_permission('compliance.read',null));
drop policy if exists retention_runs_read on public.retention_runs;
create policy retention_runs_read on public.retention_runs for select to egvox_api using (public.has_permission('compliance.read',null));

drop policy if exists legal_holds_read on public.legal_holds;
create policy legal_holds_read on public.legal_holds for select to egvox_api using (public.has_permission('compliance.read',null));
drop policy if exists legal_holds_insert on public.legal_holds;
create policy legal_holds_insert on public.legal_holds for insert to egvox_api
 with check (placed_by=auth.uid() and public.has_permission('compliance.legal_hold.manage',null));
drop policy if exists legal_holds_update on public.legal_holds;
create policy legal_holds_update on public.legal_holds for update to egvox_api
 using (public.has_permission('compliance.legal_hold.manage',null)) with check (public.has_permission('compliance.legal_hold.manage',null));

drop policy if exists privacy_jurisdictions_read on public.privacy_jurisdictions;
create policy privacy_jurisdictions_read on public.privacy_jurisdictions for select to egvox_api using (true);

drop policy if exists dsr_read on public.data_subject_requests;
create policy dsr_read on public.data_subject_requests for select to egvox_api using (
 public.has_permission('compliance.read',null) or (subject_user_id=auth.uid() and received_via='self_service') or created_by=auth.uid());
drop policy if exists dsr_insert on public.data_subject_requests;
create policy dsr_insert on public.data_subject_requests for insert to egvox_api with check (created_by=auth.uid() and (
 (received_via='self_service' and subject_user_id=auth.uid()) or (received_via='operator' and public.has_permission('compliance.dsr.manage',null))));
drop policy if exists dsr_update on public.data_subject_requests;
create policy dsr_update on public.data_subject_requests for update to egvox_api
 using (public.has_permission('compliance.dsr.manage',null) or (subject_user_id=auth.uid() and received_via='self_service'))
 with check (public.has_permission('compliance.dsr.manage',null) or (subject_user_id=auth.uid() and received_via='self_service' and status='withdrawn'));

drop policy if exists dsr_events_read on public.dsr_events;
create policy dsr_events_read on public.dsr_events for select to egvox_api using (public.has_permission('compliance.read',null));
drop policy if exists dsr_events_insert on public.dsr_events;
create policy dsr_events_insert on public.dsr_events for insert to egvox_api with check (actor_user_id=auth.uid() and (public.has_permission('compliance.dsr.manage',null)
 or exists(select 1 from public.data_subject_requests q where q.id=request_id and q.subject_user_id=auth.uid() and q.received_via='self_service')));

drop policy if exists dsr_exports_read on public.dsr_exports;
create policy dsr_exports_read on public.dsr_exports for select to egvox_api using (public.has_permission('compliance.dsr.manage',null) or subject_user_id=auth.uid());
drop policy if exists dsr_exports_insert on public.dsr_exports;
create policy dsr_exports_insert on public.dsr_exports for insert to egvox_api with check (created_by=auth.uid() and public.has_permission('compliance.dsr.manage',null));
drop policy if exists dsr_exports_update on public.dsr_exports;
create policy dsr_exports_update on public.dsr_exports for update to egvox_api
 using (public.has_permission('compliance.dsr.manage',null) or subject_user_id=auth.uid())
 with check (public.has_permission('compliance.dsr.manage',null) or subject_user_id=auth.uid());

-- 8. Grants ---------------------------------------------------------------------------------------------------------------
revoke all on public.retention_policies,public.retention_policy_versions,public.legal_holds,public.retention_runs,public.privacy_jurisdictions,
 public.data_subject_requests,public.dsr_events,public.dsr_exports from anon,authenticated;
revoke all on public.retention_policies,public.retention_policy_versions,public.legal_holds,public.retention_runs,public.privacy_jurisdictions,
 public.data_subject_requests,public.dsr_events,public.dsr_exports from egvox_api;
revoke all on sequence public.retention_policy_versions_id_seq,public.dsr_events_id_seq from public,anon,authenticated;
grant select on public.retention_policies,public.retention_policy_versions,public.retention_runs,public.privacy_jurisdictions to egvox_api;
grant select,insert,update on public.legal_holds,public.data_subject_requests,public.dsr_exports to egvox_api;
grant select,insert on public.dsr_events to egvox_api;
grant usage on sequence public.dsr_events_id_seq to egvox_api;
grant select on public.retention_policies to egvox_worker;
grant select,update(scan_result,scanned_at) on public.rights_evidence_documents to egvox_api;

commit;
