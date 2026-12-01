-- EgvoX Phase 11: Data QA & Acceptance (Master PRD §9, §12.3, §21.8, §21.10, Phase 11).
-- Technical validation against the bound capture specification version, manual review queues with independent,
-- conflict-checked reviewer assignment, QA reason codes, rework/rejection with revision limits, partial (file-level and
-- batch-level) acceptance, immutable acceptance evidence linked to ledger payment eligibility, and the dispute/appeal
-- lifecycle. Annotation QA (Phase 12) and dataset package / buyer acceptance (Phase 13) are out of scope.
-- Ordered and idempotent.
begin;

-- 1. Permissions ---------------------------------------------------------------------------------------------------
insert into public.permissions(id,description) values
 ('qa.review','Review submitted media batches as platform QA under an audited assignment'),
 ('qa.operations.manage','Manage QA queues, reviewer assignments and QA reason codes'),
 ('vendor.qa.manage','Review own organization Work Order submissions, assign QA Specialists and finalize acceptance'),
 ('freelancer.qa.review','Review media batches under an assigned QA Specialist Work Order'),
 ('dispute.manage','Review and decide QA disputes and appeals')
on conflict(id) do update set description=excluded.description;
insert into public.role_permissions(role_id,permission_id)
select r.id,p.id from public.roles r cross join public.permissions p
where (r.id in ('qa_reviewer','data_operations','super_admin') and p.id='qa.review')
   or (r.id in ('data_operations','super_admin') and p.id='qa.operations.manage')
   or (r.id in ('vendor_owner','vendor_admin','vendor_project_manager') and p.id='vendor.qa.manage')
   or (r.id='freelancer_qa_specialist' and p.id='freelancer.qa.review')
   or (r.id in ('trust_safety','compliance_officer','super_admin') and p.id='dispute.manage')
on conflict do nothing;

create or replace function public.qa_reject_mutation() returns trigger language plpgsql set search_path=pg_catalog,public as $$
begin raise exception '% rows are immutable/append-only',tg_table_name using errcode='55000'; end $$;
revoke all on function public.qa_reject_mutation() from public,anon,authenticated;

-- 2. QA reason codes (approved taxonomy; extensible by QA operations) ------------------------------------------------
create table if not exists public.qa_reason_codes (
 code text primary key check(code ~ '^[a-z0-9_]{3,60}$'),
 layer text not null check(layer in ('technical','specification','content','privacy','metadata')),
 label_en text not null check(length(trim(label_en)) between 3 and 160),
 label_id text not null check(length(trim(label_id)) between 3 and 160),
 decisions text[] not null check(cardinality(decisions) between 1 and 2 and decisions <@ array['rework','rejected']::text[]),
 status text not null default 'active' check(status in ('active','inactive')),
 sort_order integer not null default 0 check(sort_order between -10000 and 10000),
 created_by uuid references public.profiles(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now()
);
insert into public.qa_reason_codes(code,layer,label_en,label_id,decisions,sort_order) values
 ('file_corrupt','technical','File is corrupt or cannot be decoded','File rusak atau tidak dapat didekode','{rework,rejected}',10),
 ('resolution_below_spec','technical','Resolution below the specification','Resolusi di bawah spesifikasi','{rework,rejected}',20),
 ('frame_rate_mismatch','technical','Frame rate does not match the specification','Frame rate tidak sesuai spesifikasi','{rework,rejected}',30),
 ('codec_container_mismatch','technical','Codec or container not allowed by the specification','Codec atau container tidak diizinkan spesifikasi','{rework,rejected}',40),
 ('duration_out_of_range','technical','Clip duration outside the specified range','Durasi klip di luar rentang spesifikasi','{rework,rejected}',50),
 ('audio_requirement_not_met','technical','Audio requirement not met','Persyaratan audio tidak terpenuhi','{rework,rejected}',60),
 ('perspective_not_egocentric','specification','Perspective or camera mounting does not match','Perspektif atau pemasangan kamera tidak sesuai','{rework,rejected}',70),
 ('orientation_mismatch','specification','Orientation does not match the specification','Orientasi tidak sesuai spesifikasi','{rework}',80),
 ('activity_not_matching','content','Recorded activity does not match the required activity','Aktivitas yang direkam tidak sesuai aktivitas wajib','{rework,rejected}',90),
 ('activity_incomplete','content','Required activity sequence is incomplete','Urutan aktivitas wajib tidak lengkap','{rework}',100),
 ('object_visibility_insufficient','content','Required objects or hands are not visible enough','Objek atau tangan yang wajib terlihat kurang jelas','{rework}',110),
 ('excessive_shake_or_blur','content','Excessive shake, blur or obstruction','Guncangan, blur atau halangan berlebihan','{rework}',120),
 ('lighting_insufficient','content','Lighting or environment does not meet the specification','Pencahayaan atau lingkungan tidak memenuhi spesifikasi','{rework}',130),
 ('privacy_unredacted_pii','privacy','Unredacted faces, screens or personal data','Wajah, layar atau data pribadi belum diredaksi','{rework,rejected}',140),
 ('bystander_without_consent','privacy','Identifiable bystander without required consent','Orang sekitar dapat dikenali tanpa persetujuan','{rework,rejected}',150),
 ('location_policy_violation','privacy','Location data violates the GPS/location policy','Data lokasi melanggar kebijakan GPS/lokasi','{rework,rejected}',160),
 ('consent_evidence_missing','privacy','Required participant consent evidence is missing','Bukti persetujuan partisipan yang wajib tidak ada','{rework,rejected}',170),
 ('metadata_incomplete','metadata','Required metadata is missing or inconsistent','Metadata wajib hilang atau tidak konsisten','{rework}',180),
 ('duplicate_submission','content','Duplicate of previously submitted footage','Duplikat rekaman yang sudah pernah dikirim','{rejected}',190),
 ('out_of_scope_content','content','Content is outside the Work Order scope','Konten di luar cakupan Work Order','{rejected}',200)
on conflict(code) do nothing;

-- 3. Review batches (one submission of current-version files against one milestone) -------------------------------
create table if not exists public.qa_reviews (
 id uuid primary key default gen_random_uuid(),
 work_order_id uuid not null references public.work_orders(id) on delete restrict,
 work_order_code text not null check(work_order_code ~ '^WO-[0-9]{8}-[A-F0-9]{8}$'),
 organization_id uuid not null references public.organizations(id) on delete restrict,
 contributor_user_id uuid not null references public.profiles(id) on delete restrict,
 milestone_id uuid not null references public.work_order_milestones(id) on delete restrict,
 milestone_sequence integer not null check(milestone_sequence between 1 and 100),
 terms_version integer not null check(terms_version between 1 and 100),
 binding_version integer not null,
 spec_version_id uuid not null references public.capture_specification_versions(id) on delete restrict,
 revision_limit integer not null check(revision_limit between 0 and 20),
 review_due_at timestamptz not null,
 status text not null default 'submitted' check(status in ('submitted','in_review','finalized','withdrawn')),
 submitted_at timestamptz not null default now(),
 finalized_at timestamptz,
 finalized_by uuid references public.profiles(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 -- QA validates against the specification version referenced by the Work Order (PRD §5.3).
 foreign key(work_order_id,binding_version) references public.work_order_capture_bindings(work_order_id,binding_version) on delete restrict,
 check((status='finalized')=(finalized_at is not null and finalized_by is not null)),
 check(review_due_at>submitted_at)
);
create index if not exists qa_reviews_wo_idx on public.qa_reviews(work_order_id,created_at desc);
create index if not exists qa_reviews_queue_idx on public.qa_reviews(status,review_due_at);
create index if not exists qa_reviews_org_idx on public.qa_reviews(organization_id,status,created_at desc);

create table if not exists public.qa_review_items (
 id uuid primary key default gen_random_uuid(),
 review_id uuid not null references public.qa_reviews(id) on delete restrict,
 media_file_id uuid not null references public.media_files(id) on delete restrict,
 version_id uuid not null references public.media_file_versions(id) on delete restrict,
 active boolean not null default true,
 status text not null default 'pending' check(status in ('pending','accepted','rework','rejected')),
 technical_outcome text not null check(technical_outcome in ('pass','warning','fail')),
 technical_results jsonb not null check(jsonb_typeof(technical_results)='array'),
 duration_ms bigint check(duration_ms is null or duration_ms>=0),
 decided_at timestamptz,
 created_at timestamptz not null default now(),
 unique(review_id,media_file_id),
 check((status='pending')=(decided_at is null))
);
-- A file version is reviewed in at most one active batch.
create unique index if not exists qa_review_items_active_version_uidx on public.qa_review_items(version_id) where active;
create index if not exists qa_review_items_review_idx on public.qa_review_items(review_id);

-- Items enter a batch only as the current, technically validated (human_review) version of a file of this Work Order.
create or replace function public.qa_review_item_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare rr record; vv record;
begin
 if tg_op='INSERT' then
   select * into rr from public.qa_reviews where id=new.review_id;
   select v.status,v.version,f.current_version,f.work_order_id,f.freelancer_user_id,v.media_file_id,v.duration_ms into vv
     from public.media_file_versions v join public.media_files f on f.id=v.media_file_id where v.id=new.version_id;
   if vv is null or vv.media_file_id<>new.media_file_id or vv.work_order_id<>rr.work_order_id or vv.freelancer_user_id<>rr.contributor_user_id then
     raise exception 'item must be a file of the review''s Work Order and contributor' using errcode='23514';
   end if;
   if vv.version<>vv.current_version or vv.status<>'human_review' then
     raise exception 'only the current, technically validated version can be submitted for review' using errcode='23514';
   end if;
   if new.status<>'pending' or not new.active then raise exception 'new review items start pending and active' using errcode='23514'; end if;
   new.duration_ms:=vv.duration_ms;
   return new;
 end if;
 if new.review_id<>old.review_id or new.media_file_id<>old.media_file_id or new.version_id<>old.version_id
   or new.technical_outcome<>old.technical_outcome or new.technical_results<>old.technical_results or new.created_at<>old.created_at then
   raise exception 'review item identity and technical findings are immutable' using errcode='55000';
 end if;
 if new.active<>old.active and (new.active or old.status<>'pending'
     or (select status from public.qa_reviews where id=old.review_id) not in ('submitted','withdrawn')) then
   raise exception 'items can only be withdrawn while pending in an unreviewed batch' using errcode='55000';
 end if;
 if new.status<>old.status and not (
   (old.status='pending' and new.status in ('accepted','rework','rejected')) or
   (old.status in ('rework','rejected') and new.status='accepted') or (old.status='accepted' and new.status='rejected')) then
   raise exception 'invalid review item transition % -> %',old.status,new.status using errcode='23514';
 end if;
 return new;
end $$;
revoke all on function public.qa_review_item_guard() from public,anon,authenticated;
drop trigger if exists qa_review_items_guard on public.qa_review_items;
create trigger qa_review_items_guard before insert or update on public.qa_review_items for each row execute function public.qa_review_item_guard();
drop trigger if exists qa_review_items_no_delete on public.qa_review_items;
create trigger qa_review_items_no_delete before delete on public.qa_review_items for each row execute function public.qa_reject_mutation();

create or replace function public.qa_review_guard() returns trigger language plpgsql set search_path=pg_catalog,public as $$
begin
 if new.work_order_id<>old.work_order_id or new.work_order_code<>old.work_order_code or new.organization_id<>old.organization_id
   or new.contributor_user_id<>old.contributor_user_id or new.milestone_id<>old.milestone_id or new.terms_version<>old.terms_version or new.binding_version<>old.binding_version
   or new.spec_version_id<>old.spec_version_id or new.revision_limit<>old.revision_limit or new.review_due_at<>old.review_due_at
   or new.submitted_at<>old.submitted_at or new.created_at<>old.created_at then
   raise exception 'review batch identity is immutable' using errcode='55000';
 end if;
 if old.status in ('finalized','withdrawn') and row(new.*) is distinct from row(old.*) then
   raise exception 'closed review batches are immutable' using errcode='55000';
 end if;
 if new.status<>old.status then
   if not ((old.status='submitted' and new.status in ('in_review','withdrawn')) or (old.status='in_review' and new.status in ('submitted','finalized'))) then
     raise exception 'invalid review batch transition % -> %',old.status,new.status using errcode='23514';
   end if;
   if new.status='withdrawn' and exists(select 1 from public.qa_decisions d where d.review_id=new.id) then
     raise exception 'a batch with decisions cannot be withdrawn' using errcode='55000';
   end if;
   if new.status='finalized' and exists(select 1 from public.qa_review_items i where i.review_id=new.id and i.active and i.status='pending') then
     raise exception 'every item needs a decision before the batch is finalized' using errcode='23514';
   end if;
 end if;
 new.updated_at:=now();
 return new;
end $$;
revoke all on function public.qa_review_guard() from public,anon,authenticated;

-- 4. Reviewer assignments with recorded conflict-of-interest checks -------------------------------------------------
create table if not exists public.qa_assignments (
 id uuid primary key default gen_random_uuid(),
 review_id uuid not null references public.qa_reviews(id) on delete restrict,
 reviewer_user_id uuid not null references public.profiles(id) on delete restrict,
 reviewer_type text not null check(reviewer_type in ('vendor_reviewer','platform_qa','qa_specialist')),
 qa_work_order_id uuid references public.work_orders(id) on delete restrict,
 status text not null check(status in ('assigned','reviewing','completed','released')),
 conflict_checks jsonb not null default '[]'::jsonb check(jsonb_typeof(conflict_checks)='array'),
 assigned_by uuid not null references public.profiles(id),
 release_reason text check(release_reason is null or length(release_reason) between 5 and 500),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 check((reviewer_type='qa_specialist')=(qa_work_order_id is not null)),
 check((status='released')=(release_reason is not null))
);
create unique index if not exists qa_assignments_one_active_uidx on public.qa_assignments(review_id) where status in ('assigned','reviewing');
create index if not exists qa_assignments_reviewer_idx on public.qa_assignments(reviewer_user_id,status,created_at desc);

-- Independence (PRD §1.1 QA independence, §21.10, Scenario F) is enforced in the database as well as the API.
create or replace function public.qa_assignment_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare rr record; qq record;
begin
 if tg_op='UPDATE' then
   if new.review_id<>old.review_id or new.reviewer_user_id<>old.reviewer_user_id or new.reviewer_type<>old.reviewer_type
     or new.qa_work_order_id is distinct from old.qa_work_order_id or new.assigned_by<>old.assigned_by or new.created_at<>old.created_at
     or new.conflict_checks<>old.conflict_checks then
     raise exception 'assignment identity is immutable' using errcode='55000';
   end if;
   if new.status<>old.status and not ((old.status='assigned' and new.status in ('reviewing','released','completed'))
       or (old.status='reviewing' and new.status in ('completed','released'))) then
     raise exception 'invalid assignment transition % -> %',old.status,new.status using errcode='23514';
   end if;
   new.updated_at:=now();
   return new;
 end if;
 select * into rr from public.qa_reviews where id=new.review_id;
 if rr.status not in ('submitted','in_review') then raise exception 'only open batches can be assigned' using errcode='55000'; end if;
 if new.status<>'assigned' then raise exception 'new assignments start as assigned' using errcode='23514'; end if;
 if new.reviewer_user_id=rr.contributor_user_id then
   raise exception 'conflict of interest: reviewers cannot review their own submissions' using errcode='42501';
 end if;
 if new.reviewer_type in ('platform_qa','qa_specialist') and exists(select 1 from public.organization_members m
     where m.user_id=new.reviewer_user_id and m.organization_id=rr.organization_id and m.status='active') then
   raise exception 'conflict of interest: independent reviewers cannot be members of the recruiting organization' using errcode='42501';
 end if;
 if new.reviewer_type='platform_qa' and not exists(select 1 from public.user_role_assignments u join public.role_permissions rp on rp.role_id=u.role_id
     where u.user_id=new.reviewer_user_id and u.organization_id is null and u.status='active' and rp.permission_id='qa.review') then
   raise exception 'platform QA reviewers need an active QA review role' using errcode='42501';
 end if;
 if new.reviewer_type='vendor_reviewer' and not exists(select 1 from public.organization_members m
     where m.user_id=new.reviewer_user_id and m.organization_id=rr.organization_id and m.status='active'
       and m.role_id in ('vendor_owner','vendor_admin','vendor_project_manager')) then
   raise exception 'vendor reviewers must be active members of the recruiting organization' using errcode='42501';
 end if;
 if new.reviewer_type='qa_specialist' then
   select w.organization_id,w.project_id,w.freelancer_user_id,w.status,l.role_id into qq from public.work_orders w
     join public.offers o on o.id=w.offer_id join public.service_listings l on l.id=o.listing_id where w.id=new.qa_work_order_id;
   if qq is null or qq.freelancer_user_id<>new.reviewer_user_id or qq.role_id<>'freelancer_qa_specialist'
     or qq.organization_id<>rr.organization_id or qq.status not in ('funding_confirmed','active')
     or qq.project_id<>(select project_id from public.work_orders where id=rr.work_order_id) then
     raise exception 'QA Specialists need a funded QA Work Order for the same organization and project' using errcode='42501';
   end if;
   if exists(select 1 from public.freelancer_conflict_declarations d where d.user_id=new.reviewer_user_id and d.status='active'
       and (d.organization_id=rr.organization_id or d.project_id=qq.project_id)) then
     raise exception 'conflict of interest: the reviewer declared a conflict for this organization or project' using errcode='42501';
   end if;
   -- Scenario F: reject when the reviewer created or materially contributed to output of the same project.
   if exists(select 1 from public.media_files f join public.work_orders w on w.id=f.work_order_id
       where f.freelancer_user_id=new.reviewer_user_id and w.project_id=qq.project_id) then
     raise exception 'conflict of interest: the reviewer contributed media to this project' using errcode='42501';
   end if;
 end if;
 return new;
end $$;
revoke all on function public.qa_assignment_guard() from public,anon,authenticated;
drop trigger if exists qa_assignments_guard on public.qa_assignments;
create trigger qa_assignments_guard before insert or update on public.qa_assignments for each row execute function public.qa_assignment_guard();
drop trigger if exists qa_assignments_no_delete on public.qa_assignments;
create trigger qa_assignments_no_delete before delete on public.qa_assignments for each row execute function public.qa_reject_mutation();

-- 5. Decisions (one immutable decision per item version) -------------------------------------------------------------
create table if not exists public.qa_decisions (
 id uuid primary key default gen_random_uuid(),
 review_id uuid not null references public.qa_reviews(id) on delete restrict,
 item_id uuid not null unique references public.qa_review_items(id) on delete restrict,
 assignment_id uuid not null references public.qa_assignments(id) on delete restrict,
 reviewer_user_id uuid not null references public.profiles(id) on delete restrict,
 decision text not null check(decision in ('accepted','rework','rejected')),
 reason_codes text[] not null default '{}',
 notes text not null default '' check(length(notes)<=4000),
 criteria_results jsonb not null check(jsonb_typeof(criteria_results)='array'),
 evidence jsonb not null default '[]'::jsonb check(jsonb_typeof(evidence)='array'),
 tolerance_note text check(tolerance_note is null or length(tolerance_note) between 10 and 2000),
 spec_version_id uuid not null references public.capture_specification_versions(id) on delete restrict,
 media_version_id uuid not null references public.media_file_versions(id) on delete restrict,
 revision_number integer not null default 0 check(revision_number between 0 and 20),
 created_at timestamptz not null default now(),
 -- No discretionary rejection without a reason code and evidence (PRD §9.2).
 check(decision='accepted' or (cardinality(reason_codes) between 1 and 10 and length(trim(notes))>=10)),
 check(decision<>'accepted' or cardinality(reason_codes)=0)
);
create index if not exists qa_decisions_review_idx on public.qa_decisions(review_id,created_at);

create or replace function public.qa_decision_before() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare ii record; rr record; aa record; v_bad int; v_reworks int;
begin
 select * into ii from public.qa_review_items where id=new.item_id;
 select * into rr from public.qa_reviews where id=new.review_id;
 select * into aa from public.qa_assignments where id=new.assignment_id;
 if ii is null or ii.review_id<>new.review_id or not ii.active or ii.status<>'pending' then
   raise exception 'item is not awaiting a decision in this batch' using errcode='55000';
 end if;
 if rr.status not in ('submitted','in_review') then raise exception 'batch is not open for decisions' using errcode='55000'; end if;
 if aa is null or aa.review_id<>new.review_id or aa.reviewer_user_id<>new.reviewer_user_id or aa.status not in ('assigned','reviewing') then
   raise exception 'decisions require the reviewer''s active assignment for this batch' using errcode='42501';
 end if;
 if new.spec_version_id<>rr.spec_version_id or new.media_version_id<>ii.version_id then
   raise exception 'decision must reference the batch specification version and the item media version' using errcode='23514';
 end if;
 select count(*) into v_bad from unnest(new.reason_codes) c where not exists(select 1 from public.qa_reason_codes q
   where q.code=c and q.status='active' and new.decision=any(q.decisions));
 if v_bad>0 then raise exception 'reason codes must be active and allowed for this decision' using errcode='23514'; end if;
 if new.decision='accepted' and ii.technical_outcome='fail' and new.tolerance_note is null then
   raise exception 'accepting an item that failed a required technical check needs a documented tolerance' using errcode='23514';
 end if;
 select count(*) into v_reworks from public.qa_decisions d join public.qa_review_items x on x.id=d.item_id
   where x.media_file_id=ii.media_file_id and d.decision='rework';
 if new.decision='rework' and v_reworks>=rr.revision_limit then
   raise exception 'revision limit reached: accept or reject with a reason code' using errcode='23514';
 end if;
 new.revision_number:=v_reworks+case when new.decision='rework' then 1 else 0 end;
 return new;
end $$;
create or replace function public.qa_decision_after() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 update public.qa_review_items set status=new.decision,decided_at=new.created_at where id=new.item_id;
 update public.media_file_versions set status=case new.decision when 'accepted' then 'accepted' when 'rework' then 'rework_required' else 'rejected' end,
   status_reason=left('QA '||new.decision||coalesce(': '||array_to_string(new.reason_codes,', '),''),500)
   where id=new.media_version_id and status='human_review';
 update public.qa_assignments set status='reviewing' where id=new.assignment_id and status='assigned';
 update public.qa_reviews set status='in_review' where id=new.review_id and status='submitted';
 return null;
end $$;
revoke all on function public.qa_decision_before(),public.qa_decision_after(),public.qa_review_guard() from public,anon,authenticated;
drop trigger if exists qa_decisions_before on public.qa_decisions;
create trigger qa_decisions_before before insert on public.qa_decisions for each row execute function public.qa_decision_before();
drop trigger if exists qa_decisions_after on public.qa_decisions;
create trigger qa_decisions_after after insert on public.qa_decisions for each row execute function public.qa_decision_after();
drop trigger if exists qa_decisions_immutable on public.qa_decisions;
create trigger qa_decisions_immutable before update or delete on public.qa_decisions for each row execute function public.qa_reject_mutation();
drop trigger if exists qa_reviews_guard on public.qa_reviews;
create trigger qa_reviews_guard before update on public.qa_reviews for each row execute function public.qa_review_guard();
drop trigger if exists qa_reviews_no_delete on public.qa_reviews;
create trigger qa_reviews_no_delete before delete on public.qa_reviews for each row execute function public.qa_reject_mutation();

-- Media versions: dispute outcomes may overturn a QA decision (Phase 09 lifecycle extended, all other rules unchanged).
create or replace function public.media_version_guard() returns trigger language plpgsql set search_path=public as $$
declare allowed boolean;
begin
 if tg_op='DELETE' then raise exception 'media versions are immutable' using errcode='55000'; end if;
 if new.media_file_id<>old.media_file_id or new.version<>old.version or new.upload_session_id<>old.upload_session_id
   or new.bucket<>old.bucket or new.object_key<>old.object_key or new.original_filename<>old.original_filename
   or new.size_bytes<>old.size_bytes or new.declared_sha256<>old.declared_sha256 or new.uploaded_by<>old.uploaded_by
   or new.uploaded_at<>old.uploaded_at or new.created_at<>old.created_at then
   raise exception 'media version identity is immutable' using errcode='55000';
 end if;
 if (old.sha256 is not null and new.sha256 is distinct from old.sha256)
   or (old.mime_type is not null and new.mime_type is distinct from old.mime_type)
   or (old.duration_ms is not null and new.duration_ms is distinct from old.duration_ms)
   or (old.video_codec is not null and new.video_codec is distinct from old.video_codec) then
   raise exception 'media technical metadata is immutable once recorded' using errcode='55000';
 end if;
 if new.status<>old.status then
   allowed := case old.status
     when 'uploaded' then new.status in ('quarantined','rejected')
     when 'quarantined' then new.status in ('technical_validation','rejected','expired')
     when 'technical_validation' then new.status in ('human_review','quarantined','rejected')
     when 'human_review' then new.status in ('accepted','rework_required','rejected','quarantined')
     when 'accepted' then new.status in ('delivered','retained','rejected')
     when 'delivered' then new.status in ('retained')
     when 'rework_required' then new.status in ('accepted','expired','deleted')
     when 'rejected' then new.status in ('accepted','expired','deleted')
     when 'retained' then new.status in ('expired')
     when 'expired' then new.status in ('deleted')
     else false end;
   if not allowed then raise exception 'invalid media status transition % -> %',old.status,new.status using errcode='23514'; end if;
 end if;
 new.updated_at := now();
 return new;
end $$;
revoke all on function public.media_version_guard() from public,anon,authenticated;

-- 6. Acceptance records: immutable evidence + payment eligibility (PRD §9.3, §12.3) ----------------------------------
alter table public.ledger_transactions drop constraint if exists ledger_transactions_reference_type_check;
alter table public.ledger_transactions add constraint ledger_transactions_reference_type_check
 check(reference_type in ('payment_order','fund_reservation','offer','refund','payout','work_order','ledger_transaction','acceptance_record'));

-- Phase 08 fix: the deferred balance check ran with the caller's RLS view of ledger_entries, so a posting that touches
-- platform accounts (acceptance releases, Stripe payout_paid) looked unbalanced to a vendor/freelancer session. The check
-- now reads every entry of the transaction (SECURITY DEFINER, no behavior change for already-visible postings).
create or replace function public.assert_ledger_balanced() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_debits bigint; v_credits bigint; v_bad int;
begin
  select coalesce(sum(amount_minor) filter(where direction='debit'),0), coalesce(sum(amount_minor) filter(where direction='credit'),0)
    into v_debits,v_credits from public.ledger_entries where transaction_id=new.transaction_id;
  if v_debits<>v_credits or v_debits=0 then raise exception 'ledger transaction % is not balanced',new.transaction_id using errcode='23514'; end if;
  select count(*) into v_bad from public.ledger_entries e join public.ledger_accounts a on a.id=e.account_id
    join public.ledger_transactions t on t.id=e.transaction_id
    where e.transaction_id=new.transaction_id and (a.region<>t.region or a.currency<>t.currency);
  if v_bad>0 then raise exception 'ledger transaction % mixes regions or currencies',new.transaction_id using errcode='23514'; end if;
  return null;
end; $$;
revoke all on function public.assert_ledger_balanced() from public,anon,authenticated;

create table if not exists public.acceptance_records (
 id uuid primary key default gen_random_uuid(),
 kind text not null check(kind in ('batch_acceptance','dispute_adjustment')),
 review_id uuid not null references public.qa_reviews(id) on delete restrict,
 dispute_id uuid,
 work_order_id uuid not null references public.work_orders(id) on delete restrict,
 organization_id uuid not null references public.organizations(id) on delete restrict,
 contributor_user_id uuid not null references public.profiles(id) on delete restrict,
 milestone_id uuid not null references public.work_order_milestones(id) on delete restrict,
 milestone_sequence integer not null check(milestone_sequence between 1 and 100),
 accepted_item_ids uuid[] not null default '{}',
 reversed_item_ids uuid[] not null default '{}',
 accepted_count integer not null default 0 check(accepted_count>=0),
 rework_count integer not null default 0 check(rework_count>=0),
 rejected_count integer not null default 0 check(rejected_count>=0),
 price_basis text not null,
 units_milli bigint not null default 0 check(units_milli>=0),
 direction text not null check(direction in ('release','reversal','none')),
 currency char(3) not null check(currency ~ '^[A-Z]{3}$'),
 gross_minor bigint not null default 0 check(gross_minor>=0),
 platform_fee_minor bigint not null default 0 check(platform_fee_minor>=0),
 platform_fee_payer text not null check(platform_fee_payer in ('recruiter','freelancer')),
 processing_fee_minor bigint not null default 0 check(processing_fee_minor>=0),
 admin_fee_minor bigint not null default 0 check(admin_fee_minor>=0),
 transaction_fee_minor bigint not null default 0 check(transaction_fee_minor>=0),
 withholding_minor bigint not null default 0 check(withholding_minor>=0),
 recruiter_minor bigint not null default 0 check(recruiter_minor>=0),
 net_minor bigint not null default 0 check(net_minor>=0),
 capped_minor bigint not null default 0 check(capped_minor>=0),
 payment_status text not null check(payment_status in ('released','reversed','not_payable','release_blocked')),
 payment_status_reason text check(payment_status_reason is null or length(payment_status_reason)<=500),
 ledger_transaction_id uuid references public.ledger_transactions(id) on delete restrict,
 evidence jsonb not null check(jsonb_typeof(evidence)='object'),
 evidence_sha256 text not null check(evidence_sha256 ~ '^[0-9a-f]{64}$'),
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 -- The released amounts mirror the Work Order fee snapshot exactly (fee waterfall balance).
 check(recruiter_minor = gross_minor + processing_fee_minor + case when platform_fee_payer='recruiter' then platform_fee_minor else 0 end),
 check(net_minor = gross_minor - withholding_minor - admin_fee_minor - transaction_fee_minor - case when platform_fee_payer='freelancer' then platform_fee_minor else 0 end),
 check((direction='none')=(gross_minor=0)),
 check((payment_status in ('released','reversed'))=(ledger_transaction_id is not null)),
 check(payment_status<>'released' or direction='release'),
 check(payment_status<>'reversed' or direction='reversal'),
 check((kind='dispute_adjustment')=(dispute_id is not null))
);
create unique index if not exists acceptance_records_batch_uidx on public.acceptance_records(review_id) where kind='batch_acceptance';
create index if not exists acceptance_records_wo_idx on public.acceptance_records(work_order_id,created_at);
create index if not exists acceptance_records_contributor_idx on public.acceptance_records(contributor_user_id,created_at desc);

create or replace function public.acceptance_record_guard() returns trigger language plpgsql set search_path=pg_catalog,public as $$
begin
 if tg_op='DELETE' then raise exception 'acceptance records are immutable' using errcode='55000'; end if;
 -- Only a blocked release may later be released (after funding is restored); everything else is immutable.
 if old.payment_status='release_blocked' and new.payment_status='released' and new.ledger_transaction_id is not null
   and (row(new.kind,new.review_id,new.work_order_id,new.gross_minor,new.recruiter_minor,new.net_minor,new.evidence_sha256,new.created_at)
        = row(old.kind,old.review_id,old.work_order_id,old.gross_minor,old.recruiter_minor,old.net_minor,old.evidence_sha256,old.created_at)) then
   new.updated_at:=now();
   return new;
 end if;
 raise exception 'acceptance records are immutable' using errcode='55000';
end $$;
revoke all on function public.acceptance_record_guard() from public,anon,authenticated;
drop trigger if exists acceptance_records_guard on public.acceptance_records;
create trigger acceptance_records_guard before update or delete on public.acceptance_records for each row execute function public.acceptance_record_guard();

-- 7. Disputes and appeals (PRD §9.4) ---------------------------------------------------------------------------------
create table if not exists public.disputes (
 id uuid primary key default gen_random_uuid(),
 work_order_id uuid not null references public.work_orders(id) on delete restrict,
 review_id uuid not null references public.qa_reviews(id) on delete restrict,
 organization_id uuid not null references public.organizations(id) on delete restrict,
 contributor_user_id uuid not null references public.profiles(id) on delete restrict,
 opened_by uuid not null references public.profiles(id) on delete restrict,
 opener_role text not null check(opener_role in ('contributor','organization')),
 category text not null check(category in ('rejection','rework_request','acceptance','review_delay','other')),
 claim text not null check(length(trim(claim)) between 20 and 4000),
 status text not null default 'opened' check(status in ('opened','evidence_requested','under_review','decision_proposed','appealed','resolved','withdrawn')),
 assigned_to uuid references public.profiles(id),
 decision_outcome text check(decision_outcome is null or decision_outcome in ('upheld','overturned','partially_overturned')),
 decision_rationale text check(decision_rationale is null or length(trim(decision_rationale)) between 20 and 4000),
 decision_item_ids uuid[] not null default '{}',
 decided_by uuid references public.profiles(id),
 decided_at timestamptz,
 appeal_count integer not null default 0 check(appeal_count between 0 and 1),
 contributor_accepted_at timestamptz,
 organization_accepted_at timestamptz,
 resolution text check(resolution is null or resolution in ('accepted_by_parties','appeal_decided','withdrawn')),
 resolved_at timestamptz,
 adjustment_record_id uuid references public.acceptance_records(id) on delete restrict,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 check((status in ('resolved','withdrawn'))=(resolved_at is not null and resolution is not null)),
 check(status not in ('decision_proposed','resolved') or resolution='withdrawn' or (decision_outcome is not null and decision_rationale is not null and decided_by is not null)),
 check(decision_outcome is distinct from 'upheld' or cardinality(decision_item_ids)=0)
);
create unique index if not exists disputes_one_open_uidx on public.disputes(review_id,opener_role) where status not in ('resolved','withdrawn');
create index if not exists disputes_queue_idx on public.disputes(status,created_at);
create index if not exists disputes_wo_idx on public.disputes(work_order_id,created_at desc);
alter table public.acceptance_records drop constraint if exists acceptance_records_dispute_fk;
alter table public.acceptance_records add constraint acceptance_records_dispute_fk foreign key(dispute_id) references public.disputes(id) on delete restrict;

create table if not exists public.dispute_items (
 dispute_id uuid not null references public.disputes(id) on delete restrict,
 item_id uuid not null references public.qa_review_items(id) on delete restrict,
 primary key(dispute_id,item_id)
);
create table if not exists public.dispute_events (
 id uuid primary key default gen_random_uuid(),
 dispute_id uuid not null references public.disputes(id) on delete restrict,
 actor_user_id uuid not null references public.profiles(id) on delete restrict,
 actor_role text not null check(actor_role in ('contributor','organization','platform')),
 event_type text not null check(event_type in ('opened','evidence_added','evidence_requested','assigned','decision_proposed','decision_accepted','appealed','resolved','withdrawn')),
 statement text not null default '' check(length(statement)<=4000),
 evidence_refs jsonb not null default '[]'::jsonb check(jsonb_typeof(evidence_refs)='array'),
 created_at timestamptz not null default now()
);
create index if not exists dispute_events_dispute_idx on public.dispute_events(dispute_id,created_at);

create or replace function public.dispute_guard() returns trigger language plpgsql set search_path=pg_catalog,public as $$
begin
 if new.work_order_id<>old.work_order_id or new.review_id<>old.review_id or new.opened_by<>old.opened_by or new.opener_role<>old.opener_role
   or new.category<>old.category or new.claim<>old.claim or new.created_at<>old.created_at then
   raise exception 'dispute identity is immutable' using errcode='55000';
 end if;
 -- Closed disputes are immutable; only the link to the compensating acceptance record is set once on resolution.
 if old.status in ('resolved','withdrawn') and ((to_jsonb(new)-'adjustment_record_id'-'updated_at') <> (to_jsonb(old)-'adjustment_record_id'-'updated_at')
     or (old.adjustment_record_id is not null and new.adjustment_record_id is distinct from old.adjustment_record_id)) then
   raise exception 'closed disputes are immutable' using errcode='55000';
 end if;
 if new.status<>old.status and not (
   (old.status='opened' and new.status in ('evidence_requested','under_review','withdrawn')) or
   (old.status='evidence_requested' and new.status in ('under_review','withdrawn')) or
   (old.status='under_review' and new.status in ('evidence_requested','decision_proposed')) or
   (old.status='decision_proposed' and new.status in ('resolved','appealed')) or
   (old.status='appealed' and new.status='under_review')) then
   raise exception 'invalid dispute transition % -> %',old.status,new.status using errcode='23514';
 end if;
 if new.status='appealed' and old.status<>'appealed' then
   if old.appeal_count>=1 then raise exception 'a dispute can be appealed once' using errcode='23514'; end if;
   new.appeal_count:=old.appeal_count+1;
 end if;
 new.updated_at:=now();
 return new;
end $$;
revoke all on function public.dispute_guard() from public,anon,authenticated;
drop trigger if exists disputes_guard on public.disputes;
create trigger disputes_guard before update on public.disputes for each row execute function public.dispute_guard();
drop trigger if exists disputes_no_delete on public.disputes;
create trigger disputes_no_delete before delete on public.disputes for each row execute function public.qa_reject_mutation();
drop trigger if exists dispute_items_immutable on public.dispute_items;
create trigger dispute_items_immutable before update or delete on public.dispute_items for each row execute function public.qa_reject_mutation();
drop trigger if exists dispute_events_append_only on public.dispute_events;
create trigger dispute_events_append_only before update or delete on public.dispute_events for each row execute function public.qa_reject_mutation();

-- Dispute outcome applied to items (definer; called by the API inside the resolving transaction).
create or replace function public.qa_apply_dispute_outcome(p_dispute_id uuid) returns integer language plpgsql security definer
set search_path=pg_catalog,public as $$
declare d record; v_item record; v_count int:=0; v_target text;
begin
 select * into d from public.disputes where id=p_dispute_id for update;
 if d is null or d.status<>'resolved' or d.decision_outcome not in ('overturned','partially_overturned') then
   raise exception 'only resolved, overturning disputes change item decisions' using errcode='55000';
 end if;
 if not (public.has_permission('dispute.manage',null) or d.opened_by=auth.uid()
   or (auth.uid() in (d.contributor_user_id)) or public.has_permission('vendor.qa.manage',d.organization_id)) then
   raise exception 'not authorized' using errcode='42501';
 end if;
 for v_item in select i.* from public.qa_review_items i where i.id=any(d.decision_item_ids)
     and exists(select 1 from public.dispute_items x where x.dispute_id=d.id and x.item_id=i.id) for update loop
   v_target:=case when d.opener_role='contributor' then 'accepted' else 'rejected' end;
   if (v_target='accepted' and v_item.status in ('rework','rejected')) or (v_target='rejected' and v_item.status='accepted') then
     update public.qa_review_items set status=v_target where id=v_item.id;
     update public.media_file_versions set status=v_target,status_reason=left('Dispute '||d.id||' overturned the QA decision',500) where id=v_item.version_id
       and status in ('rework_required','rejected','accepted');
     v_count:=v_count+1;
   end if;
 end loop;
 return v_count;
end $$;
revoke all on function public.qa_apply_dispute_outcome(uuid) from public,anon,authenticated;
grant execute on function public.qa_apply_dispute_outcome(uuid) to egvox_api;

-- 8. QA audit trail -------------------------------------------------------------------------------------------------
create table if not exists public.qa_audit_events (
 id bigint generated always as identity primary key,
 actor_user_id uuid not null references public.profiles(id) on delete restrict,
 action text not null check(action ~ '^qa\.[a-z_.]{3,80}$'),
 target_type text not null check(target_type in ('qa_review','qa_assignment','qa_decision','acceptance_record','dispute','qa_reason_code')),
 target_id text not null check(length(target_id) between 3 and 80),
 metadata jsonb not null default '{}'::jsonb check(jsonb_typeof(metadata)='object'),
 created_at timestamptz not null default now()
);
create index if not exists qa_audit_events_target_idx on public.qa_audit_events(target_type,target_id,created_at);
drop trigger if exists qa_audit_events_append_only on public.qa_audit_events;
create trigger qa_audit_events_append_only before update or delete on public.qa_audit_events for each row execute function public.qa_reject_mutation();

-- 9. Visibility helpers (SECURITY DEFINER; server role only) ---------------------------------------------------------
create or replace function public.qa_review_visible(p_review_id uuid) returns boolean language sql stable security definer
set search_path=pg_catalog,public as $$
 select exists(select 1 from public.qa_reviews r where r.id=p_review_id and (
   r.contributor_user_id=auth.uid() or public.has_permission('vendor.work_order.read',r.organization_id)
   or public.has_permission('qa.review',null) or public.has_permission('qa.operations.manage',null)
   or public.has_permission('dispute.manage',null) or public.has_permission('finance.payments.read',null)
   or exists(select 1 from public.qa_assignments a where a.review_id=r.id and a.reviewer_user_id=auth.uid())))
$$;
create or replace function public.qa_dispute_visible(p_dispute_id uuid) returns boolean language sql stable security definer
set search_path=pg_catalog,public as $$
 select exists(select 1 from public.disputes d where d.id=p_dispute_id and (
   d.contributor_user_id=auth.uid() or public.has_permission('vendor.work_order.read',d.organization_id)
   or public.has_permission('dispute.manage',null) or public.has_permission('qa.operations.manage',null)))
$$;
revoke all on function public.qa_review_visible(uuid),public.qa_dispute_visible(uuid) from public,anon,authenticated;
grant execute on function public.qa_review_visible(uuid),public.qa_dispute_visible(uuid) to egvox_api;

-- Work Order context for reviewers who are not Work Order parties (platform QA, QA Specialists, dispute reviewers).
-- Phase 07 work order, terms and milestone rows stay party-only; this returns the read-only subset QA needs.
create or replace function public.qa_work_order_context(p_work_order_id uuid,p_review_id uuid default null) returns jsonb language plpgsql stable
security definer set search_path=pg_catalog,public as $$
declare v jsonb; s jsonb;
begin
 if not (exists(select 1 from public.qa_reviews r where r.work_order_id=p_work_order_id and (p_review_id is null or r.id=p_review_id)
            and public.qa_review_visible(r.id))
      or exists(select 1 from public.disputes d where d.work_order_id=p_work_order_id and public.qa_dispute_visible(d.id))) then
   return null;
 end if;
 select jsonb_build_object('id',w.id,'code',w.code,'status',w.status,'organization_id',w.organization_id,'project_id',w.project_id,
   'freelancer_user_id',w.freelancer_user_id,'currency',w.currency,'current_terms_version',w.current_terms_version,'recruiter_user_id',o.created_by,
   'terms',t.terms,'fee_snapshot',t.fee_snapshot,'region',(select region from public.billing_profiles where organization_id=w.organization_id),
   'milestones',coalesce((select jsonb_agg(jsonb_build_object('id',m.id,'sequence',m.sequence,'title',m.title,'due_at',m.due_at,'amount_minor',m.amount_minor,
      'currency',m.currency,'status',m.status) order by m.sequence) from public.work_order_milestones m
      where m.work_order_id=w.id and m.terms_version=w.current_terms_version),'[]'::jsonb))
   into v from public.work_orders w join public.offers o on o.id=w.offer_id
   join public.work_order_term_versions t on t.work_order_id=w.id and t.version_number=w.current_terms_version where w.id=p_work_order_id;
 if p_review_id is not null then
   select jsonb_build_object('id',sv.id,'version',sv.version,'fields',sv.fields,'fields_sha256',sv.fields_sha256,'title',cs.title,
     'sop_title',sop.title,'sop_body',sop.body,'sop_version',sop.version)
     into s from public.qa_reviews r join public.capture_specification_versions sv on sv.id=r.spec_version_id
     join public.capture_specifications cs on cs.id=sv.specification_id
     left join public.work_order_capture_bindings b on b.work_order_id=r.work_order_id and b.binding_version=r.binding_version
     left join public.capture_sop_versions sop on sop.id=b.sop_version_id where r.id=p_review_id;
   v:=v||jsonb_build_object('specification',s);
 end if;
 return v;
end $$;
revoke all on function public.qa_work_order_context(uuid,uuid) from public,anon,authenticated;
grant execute on function public.qa_work_order_context(uuid,uuid) to egvox_api;

-- Assigned QA reviewers and assigned dispute reviewers can read the media rows under review (downloads stay separately
-- authorized and logged by the API).
drop policy if exists media_files_qa_reviewer_read on public.media_files;
create policy media_files_qa_reviewer_read on public.media_files for select to egvox_api using (
 exists(select 1 from public.qa_review_items i join public.qa_assignments a on a.review_id=i.review_id
   where i.media_file_id=media_files.id and a.reviewer_user_id=auth.uid() and a.status in ('assigned','reviewing'))
 or exists(select 1 from public.qa_review_items i join public.dispute_items x on x.item_id=i.id join public.disputes d on d.id=x.dispute_id
   where i.media_file_id=media_files.id and d.assigned_to=auth.uid() and d.status not in ('resolved','withdrawn')));
drop policy if exists media_versions_qa_reviewer_read on public.media_file_versions;
create policy media_versions_qa_reviewer_read on public.media_file_versions for select to egvox_api using (
 exists(select 1 from public.qa_review_items i join public.qa_assignments a on a.review_id=i.review_id
   where i.version_id=media_file_versions.id and a.reviewer_user_id=auth.uid() and a.status in ('assigned','reviewing'))
 or exists(select 1 from public.qa_review_items i join public.dispute_items x on x.item_id=i.id join public.disputes d on d.id=x.dispute_id
   where i.version_id=media_file_versions.id and d.assigned_to=auth.uid() and d.status not in ('resolved','withdrawn')));

-- 10. Row level security ---------------------------------------------------------------------------------------------
alter table public.qa_reason_codes enable row level security;
alter table public.qa_reviews enable row level security;
alter table public.qa_review_items enable row level security;
alter table public.qa_assignments enable row level security;
alter table public.qa_decisions enable row level security;
alter table public.acceptance_records enable row level security;
alter table public.disputes enable row level security;
alter table public.dispute_items enable row level security;
alter table public.dispute_events enable row level security;
alter table public.qa_audit_events enable row level security;

drop policy if exists qa_reason_codes_read on public.qa_reason_codes;
create policy qa_reason_codes_read on public.qa_reason_codes for select to egvox_api using (true);
drop policy if exists qa_reason_codes_write on public.qa_reason_codes;
create policy qa_reason_codes_write on public.qa_reason_codes for all to egvox_api
 using (public.has_permission('qa.operations.manage',null)) with check (public.has_permission('qa.operations.manage',null));

drop policy if exists qa_reviews_read on public.qa_reviews;
-- Contributor check inline so INSERT ... RETURNING sees the new row (a STABLE helper cannot see it yet).
create policy qa_reviews_read on public.qa_reviews for select to egvox_api
 using (contributor_user_id=auth.uid() or public.qa_review_visible(id));
drop policy if exists qa_reviews_insert on public.qa_reviews;
create policy qa_reviews_insert on public.qa_reviews for insert to egvox_api
 with check (contributor_user_id=auth.uid() and status='submitted' and exists(select 1 from public.work_orders w where w.id=work_order_id
   and w.freelancer_user_id=auth.uid() and w.organization_id=qa_reviews.organization_id and w.status in ('funding_confirmed','active')));
drop policy if exists qa_reviews_update on public.qa_reviews;
create policy qa_reviews_update on public.qa_reviews for update to egvox_api
 using (contributor_user_id=auth.uid() or public.has_permission('vendor.qa.manage',organization_id) or public.has_permission('qa.review',null)
   or exists(select 1 from public.qa_assignments a where a.review_id=qa_reviews.id and a.reviewer_user_id=auth.uid() and a.status in ('assigned','reviewing')))
 with check (contributor_user_id=auth.uid() or public.has_permission('vendor.qa.manage',organization_id) or public.has_permission('qa.review',null)
   or exists(select 1 from public.qa_assignments a where a.review_id=qa_reviews.id and a.reviewer_user_id=auth.uid()));

drop policy if exists qa_items_read on public.qa_review_items;
create policy qa_items_read on public.qa_review_items for select to egvox_api using (public.qa_review_visible(review_id));
drop policy if exists qa_items_insert on public.qa_review_items;
create policy qa_items_insert on public.qa_review_items for insert to egvox_api
 with check (exists(select 1 from public.qa_reviews r where r.id=review_id and r.contributor_user_id=auth.uid() and r.status='submitted'));
drop policy if exists qa_items_withdraw on public.qa_review_items;
create policy qa_items_withdraw on public.qa_review_items for update to egvox_api
 using (exists(select 1 from public.qa_reviews r where r.id=review_id and r.contributor_user_id=auth.uid()))
 with check (status='pending' and not active);

drop policy if exists qa_assignments_read on public.qa_assignments;
create policy qa_assignments_read on public.qa_assignments for select to egvox_api
 using (reviewer_user_id=auth.uid() or public.qa_review_visible(review_id));
drop policy if exists qa_assignments_insert on public.qa_assignments;
create policy qa_assignments_insert on public.qa_assignments for insert to egvox_api
 with check (assigned_by=auth.uid() and (
   (reviewer_type='platform_qa' and ((reviewer_user_id=auth.uid() and public.has_permission('qa.review',null)) or public.has_permission('qa.operations.manage',null)))
   or (reviewer_type='vendor_reviewer' and exists(select 1 from public.qa_reviews r where r.id=review_id and public.has_permission('vendor.qa.manage',r.organization_id)))
   or (reviewer_type='qa_specialist' and exists(select 1 from public.qa_reviews r where r.id=review_id and public.has_permission('vendor.qa.manage',r.organization_id)))));
drop policy if exists qa_assignments_update on public.qa_assignments;
create policy qa_assignments_update on public.qa_assignments for update to egvox_api
 using (reviewer_user_id=auth.uid() or public.has_permission('qa.operations.manage',null)
   or exists(select 1 from public.qa_reviews r where r.id=review_id and public.has_permission('vendor.qa.manage',r.organization_id)))
 with check (reviewer_user_id=auth.uid() or public.has_permission('qa.operations.manage',null)
   or exists(select 1 from public.qa_reviews r where r.id=review_id and public.has_permission('vendor.qa.manage',r.organization_id)));

drop policy if exists qa_decisions_read on public.qa_decisions;
create policy qa_decisions_read on public.qa_decisions for select to egvox_api
 using (reviewer_user_id=auth.uid() or public.qa_review_visible(review_id));
drop policy if exists qa_decisions_insert on public.qa_decisions;
create policy qa_decisions_insert on public.qa_decisions for insert to egvox_api
 with check (reviewer_user_id=auth.uid() and exists(select 1 from public.qa_assignments a where a.id=assignment_id
   and a.reviewer_user_id=auth.uid() and a.status in ('assigned','reviewing')));

drop policy if exists acceptance_records_read on public.acceptance_records;
create policy acceptance_records_read on public.acceptance_records for select to egvox_api
 using (contributor_user_id=auth.uid() or public.has_permission('vendor.work_order.read',organization_id) or public.qa_review_visible(review_id));
drop policy if exists acceptance_records_insert on public.acceptance_records;
create policy acceptance_records_insert on public.acceptance_records for insert to egvox_api
 with check (created_by=auth.uid() and (public.has_permission('vendor.qa.manage',organization_id) or public.has_permission('qa.review',null)
   or public.has_permission('dispute.manage',null) or contributor_user_id=auth.uid()
   or exists(select 1 from public.qa_assignments a where a.review_id=acceptance_records.review_id and a.reviewer_user_id=auth.uid())));
drop policy if exists acceptance_records_update on public.acceptance_records;
create policy acceptance_records_update on public.acceptance_records for update to egvox_api
 using (public.has_permission('vendor.qa.manage',organization_id) or public.has_permission('finance.payments.manage',null) or contributor_user_id=auth.uid())
 with check (public.has_permission('vendor.qa.manage',organization_id) or public.has_permission('finance.payments.manage',null) or contributor_user_id=auth.uid());

drop policy if exists disputes_read on public.disputes;
create policy disputes_read on public.disputes for select to egvox_api
 using (opened_by=auth.uid() or public.qa_dispute_visible(id));
drop policy if exists disputes_insert on public.disputes;
create policy disputes_insert on public.disputes for insert to egvox_api
 with check (opened_by=auth.uid() and status='opened' and (
   (opener_role='contributor' and contributor_user_id=auth.uid()) or (opener_role='organization' and public.has_permission('vendor.qa.manage',organization_id))));
drop policy if exists disputes_update on public.disputes;
create policy disputes_update on public.disputes for update to egvox_api
 using (contributor_user_id=auth.uid() or public.has_permission('vendor.qa.manage',organization_id) or public.has_permission('dispute.manage',null))
 with check (contributor_user_id=auth.uid() or public.has_permission('vendor.qa.manage',organization_id) or public.has_permission('dispute.manage',null));
drop policy if exists dispute_items_read on public.dispute_items;
create policy dispute_items_read on public.dispute_items for select to egvox_api using (public.qa_dispute_visible(dispute_id)
 or exists(select 1 from public.disputes d where d.id=dispute_id and d.opened_by=auth.uid()));
drop policy if exists dispute_items_insert on public.dispute_items;
create policy dispute_items_insert on public.dispute_items for insert to egvox_api
 with check (exists(select 1 from public.disputes d join public.qa_review_items i on i.review_id=d.review_id
   where d.id=dispute_id and i.id=item_id and d.opened_by=auth.uid() and d.status='opened'));
drop policy if exists dispute_events_read on public.dispute_events;
create policy dispute_events_read on public.dispute_events for select to egvox_api using (public.qa_dispute_visible(dispute_id)
 or exists(select 1 from public.disputes d where d.id=dispute_id and d.opened_by=auth.uid()));
drop policy if exists dispute_events_insert on public.dispute_events;
create policy dispute_events_insert on public.dispute_events for insert to egvox_api
 with check (actor_user_id=auth.uid() and (public.qa_dispute_visible(dispute_id)
   or exists(select 1 from public.disputes d where d.id=dispute_id and d.opened_by=auth.uid())));

drop policy if exists qa_audit_read on public.qa_audit_events;
create policy qa_audit_read on public.qa_audit_events for select to egvox_api
 using (actor_user_id=auth.uid() or public.has_permission('qa.operations.manage',null) or public.has_permission('dispute.manage',null));
drop policy if exists qa_audit_insert on public.qa_audit_events;
create policy qa_audit_insert on public.qa_audit_events for insert to egvox_api with check (actor_user_id=auth.uid());

-- 11. Grants (no browser roles; no DELETE) ---------------------------------------------------------------------------
revoke all on public.qa_reason_codes,public.qa_reviews,public.qa_review_items,public.qa_assignments,public.qa_decisions,
 public.acceptance_records,public.disputes,public.dispute_items,public.dispute_events,public.qa_audit_events from public,anon,authenticated;
revoke all on sequence public.qa_audit_events_id_seq from public,anon,authenticated;
grant select,insert,update on public.qa_reason_codes,public.qa_reviews,public.qa_review_items,public.qa_assignments,public.acceptance_records,
 public.disputes to egvox_api;
grant select,insert on public.qa_decisions,public.dispute_items,public.dispute_events,public.qa_audit_events to egvox_api;
grant usage on sequence public.qa_audit_events_id_seq to egvox_api;

commit;
