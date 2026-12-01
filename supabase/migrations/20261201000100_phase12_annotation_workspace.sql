-- EgvoX Phase 12: Annotation Workspace & Freelancer Annotation (Master PRD §8, Phase 12).
-- Optional vendor-ordered annotation over QA-accepted private media: annotation projects, versioned schemas, task
-- segmentation and assignment to funded annotator Work Orders, autosaved drafts, immutable submissions, independent
-- reviewer workflow with reason codes and revision limits, exports and annotator payouts through the append-only ledger.
-- Dataset packaging and buyer acceptance remain Phase 13. Ordered and idempotent.
begin;

-- 1. Permissions ---------------------------------------------------------------------------------------------------
insert into public.permissions(id,description) values
 ('vendor.annotation.manage','Create annotation projects, schemas and tasks for own organization projects and review annotation output'),
 ('freelancer.annotation.work','Work on assigned annotation tasks under a funded annotator Work Order'),
 ('annotation.review','Review annotation submissions as platform reviewer under an audited assignment'),
 ('annotation.operations.manage','Manage annotation service types and read annotation operations across organizations')
on conflict(id) do update set description=excluded.description;
insert into public.role_permissions(role_id,permission_id)
select r.id,p.id from public.roles r cross join public.permissions p
where (r.id in ('vendor_owner','vendor_admin','vendor_project_manager') and p.id='vendor.annotation.manage')
   or (r.id='freelancer_annotator' and p.id='freelancer.annotation.work')
   or (r.id='freelancer_qa_specialist' and p.id='freelancer.qa.review')
   or (r.id in ('qa_reviewer','data_operations','super_admin') and p.id='annotation.review')
   or (r.id in ('data_operations','super_admin') and p.id='annotation.operations.manage')
on conflict do nothing;

create or replace function public.annotation_reject_mutation() returns trigger language plpgsql set search_path=pg_catalog,public as $$
begin raise exception '% rows are immutable/append-only',tg_table_name using errcode='55000'; end $$;
revoke all on function public.annotation_reject_mutation() from public,anon,authenticated;

-- 2. Service types (PRD §8.1; only types with schema, tools and reviewer competence are active) ---------------------
create table if not exists public.annotation_service_types (
 code text primary key check(code ~ '^[a-z_]{3,60}$'),
 label_en text not null check(length(label_en) between 3 and 120),
 label_id text not null check(length(label_id) between 3 and 120),
 geometry text not null check(geometry in ('segment','bbox','classification','caption','keypoint','review')),
 active boolean not null default false,
 sort_order integer not null default 0,
 updated_at timestamptz not null default now(),
 -- The workspace has no keypoint tool, and annotation review is the reviewer workflow itself, not an orderable type.
 check(not active or geometry in ('segment','bbox','classification','caption'))
);
insert into public.annotation_service_types(code,label_en,label_id,geometry,active,sort_order) values
 ('action_recognition','Action Recognition','Pengenalan Aksi','segment',true,10),
 ('temporal_action_segmentation','Temporal Action Segmentation','Segmentasi Aksi Temporal','segment',true,20),
 ('object_detection','Object Detection / Bounding Boxes','Deteksi Objek / Bounding Box','bbox',true,30),
 ('object_tracking','Object Tracking','Pelacakan Objek','bbox',true,40),
 ('hand_object_interaction','Hand-Object Interaction','Interaksi Tangan-Objek','segment',true,50),
 ('human_hand_pose','Human/Hand Pose','Pose Manusia/Tangan','keypoint',false,60),
 ('activity_classification','Activity Classification','Klasifikasi Aktivitas','classification',true,70),
 ('scene_understanding','Scene Understanding','Pemahaman Adegan','classification',true,80),
 ('video_captioning','Video Captioning','Captioning Video','caption',true,90),
 ('event_temporal_labeling','Event/Temporal Labeling','Pelabelan Event/Temporal','segment',true,100),
 ('qa_annotation_review','QA and annotation review','QA dan review anotasi','review',false,110)
on conflict(code) do nothing;

create table if not exists public.annotation_reason_codes (
 code text primary key check(code ~ '^[a-z0-9_]{3,60}$'),
 label_en text not null, label_id text not null,
 decisions text[] not null check(cardinality(decisions) between 1 and 2 and decisions <@ array['revision_requested','rejected']::text[]),
 status text not null default 'active' check(status in ('active','inactive')),
 sort_order integer not null default 0
);
insert into public.annotation_reason_codes(code,label_en,label_id,decisions,sort_order) values
 ('label_incorrect','Incorrect label','Label tidak tepat','{revision_requested,rejected}',10),
 ('boundary_inaccurate','Segment boundaries or boxes are inaccurate','Batas segmen atau box tidak akurat','{revision_requested}',20),
 ('missing_annotations','Required annotations are missing','Anotasi wajib tidak lengkap','{revision_requested}',30),
 ('attribute_incorrect','Attribute values are incorrect','Nilai atribut tidak tepat','{revision_requested}',40),
 ('track_identity_error','Track identities are inconsistent','Identitas track tidak konsisten','{revision_requested}',50),
 ('caption_inaccurate','Caption does not describe the footage','Caption tidak menggambarkan rekaman','{revision_requested,rejected}',60),
 ('instructions_not_followed','Task instructions were not followed','Instruksi tugas tidak diikuti','{revision_requested,rejected}',70),
 ('spam_or_low_effort','Spam or no meaningful annotation effort','Spam atau tanpa upaya anotasi berarti','{rejected}',80)
on conflict(code) do nothing;

-- 3. Schemas and immutable schema versions ----------------------------------------------------------------------------
create table if not exists public.annotation_schemas (
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null,
 project_id uuid not null,
 name text not null check(length(trim(name)) between 3 and 160),
 service_type text not null references public.annotation_service_types(code),
 current_version integer not null default 0 check(current_version between 0 and 1000),
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 foreign key(project_id,organization_id) references public.project_listings(id,organization_id) on delete restrict
);
create table if not exists public.annotation_schema_versions (
 id uuid primary key default gen_random_uuid(),
 schema_id uuid not null references public.annotation_schemas(id) on delete restrict,
 version integer not null check(version between 1 and 1000),
 definition jsonb not null check(jsonb_typeof(definition)='object'),
 definition_sha256 text not null check(definition_sha256 ~ '^[0-9a-f]{64}$'),
 change_note text not null default '' check(length(change_note)<=1000),
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 unique(schema_id,version)
);
drop trigger if exists annotation_schema_versions_immutable on public.annotation_schema_versions;
create trigger annotation_schema_versions_immutable before update or delete on public.annotation_schema_versions
 for each row execute function public.annotation_reject_mutation();

-- 4. Annotation projects (vendor orders optional annotation on its own project) -------------------------------------
create table if not exists public.annotation_projects (
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null,
 project_id uuid not null,
 title text not null check(length(trim(title)) between 3 and 180),
 service_type text not null references public.annotation_service_types(code),
 schema_id uuid not null references public.annotation_schemas(id) on delete restrict,
 instructions text not null default '' check(length(instructions)<=20000),
 revision_limit integer not null check(revision_limit between 0 and 10),
 review_sla_hours integer not null check(review_sla_hours between 1 and 720),
 status text not null default 'draft' check(status in ('draft','active','closed')),
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 foreign key(project_id,organization_id) references public.project_listings(id,organization_id) on delete restrict
);
create index if not exists annotation_projects_org_idx on public.annotation_projects(organization_id,created_at desc);

-- 5. Tasks (task unit = one immutable media version and time range) ---------------------------------------------------
create table if not exists public.annotation_tasks (
 id uuid primary key default gen_random_uuid(),
 annotation_project_id uuid not null references public.annotation_projects(id) on delete restrict,
 organization_id uuid not null,
 project_id uuid not null,
 schema_version_id uuid not null references public.annotation_schema_versions(id) on delete restrict,
 media_file_id uuid not null references public.media_files(id) on delete restrict,
 media_version_id uuid not null references public.media_file_versions(id) on delete restrict,
 start_ms bigint not null check(start_ms>=0),
 end_ms bigint not null,
 instructions text not null default '' check(length(instructions)<=20000),
 status text not null default 'draft' check(status in ('draft','ready','assigned','in_progress','submitted','reviewer_assigned','review',
   'revision_requested','accepted','rejected','finalized','canceled')),
 annotator_user_id uuid references public.profiles(id),
 annotator_work_order_id uuid references public.work_orders(id) on delete restrict,
 milestone_sequence integer check(milestone_sequence between 1 and 100),
 reviewer_user_id uuid references public.profiles(id),
 reviewer_type text check(reviewer_type in ('vendor_reviewer','platform_reviewer','qa_specialist')),
 reviewer_work_order_id uuid references public.work_orders(id) on delete restrict,
 due_at timestamptz,
 revision_limit integer not null check(revision_limit between 0 and 10),
 revision_count integer not null default 0 check(revision_count between 0 and 10),
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 check(end_ms>start_ms),
 check((annotator_user_id is null)=(annotator_work_order_id is null)),
 check((annotator_user_id is null)=(milestone_sequence is null)),
 check(status in ('draft','ready','canceled') or annotator_user_id is not null),
 check((reviewer_user_id is null)=(reviewer_type is null)),
 check((reviewer_type='qa_specialist')=(reviewer_work_order_id is not null)),
 check(status not in ('reviewer_assigned','review','accepted','rejected','finalized','revision_requested') or reviewer_user_id is not null),
 check(revision_count<=revision_limit)
);
create index if not exists annotation_tasks_project_idx on public.annotation_tasks(annotation_project_id,status,created_at);
create index if not exists annotation_tasks_annotator_idx on public.annotation_tasks(annotator_user_id,status,due_at);
create index if not exists annotation_tasks_reviewer_idx on public.annotation_tasks(reviewer_user_id,status);

-- Source media must be QA-accepted footage of the same organization and project; workforce and reviewers must be
-- funded and independent (annotator cannot review own output; QA Specialist conflict rules as Phase 11).
create or replace function public.annotation_task_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare mv record; aw record; rw record;
begin
 if tg_op='INSERT' then
   select v.status,v.duration_ms,f.work_order_id,w.organization_id,w.project_id into mv from public.media_file_versions v
     join public.media_files f on f.id=v.media_file_id join public.work_orders w on w.id=f.work_order_id
     where v.id=new.media_version_id and f.id=new.media_file_id;
   if mv is null or mv.organization_id<>new.organization_id or mv.project_id<>new.project_id then
     raise exception 'annotation source media must belong to the same organization and project' using errcode='23514';
   end if;
   if mv.status not in ('accepted','delivered','retained') then
     raise exception 'only QA-accepted media can be annotated' using errcode='23514';
   end if;
   if mv.duration_ms is not null and new.end_ms>mv.duration_ms+1000 then
     raise exception 'task time range exceeds the media duration' using errcode='23514';
   end if;
   if not exists(select 1 from public.annotation_projects p join public.annotation_schema_versions sv on sv.schema_id=p.schema_id
       where p.id=new.annotation_project_id and sv.id=new.schema_version_id and p.organization_id=new.organization_id and p.project_id=new.project_id) then
     raise exception 'task schema version must belong to the annotation project schema' using errcode='23514';
   end if;
   if new.status not in ('draft','ready') or new.annotator_user_id is not null or new.reviewer_user_id is not null then
     raise exception 'new tasks start unassigned as draft or ready' using errcode='23514';
   end if;
   return new;
 end if;
 if new.annotation_project_id<>old.annotation_project_id or new.organization_id<>old.organization_id or new.project_id<>old.project_id
   or new.schema_version_id<>old.schema_version_id or new.media_version_id<>old.media_version_id or new.media_file_id<>old.media_file_id
   or new.start_ms<>old.start_ms or new.end_ms<>old.end_ms or new.created_at<>old.created_at or new.revision_limit<>old.revision_limit then
   raise exception 'task identity, source media and time range are immutable' using errcode='55000';
 end if;
 if old.status in ('finalized','rejected','canceled') and row(new.*) is distinct from row(old.*) then
   raise exception 'closed annotation tasks are immutable' using errcode='55000';
 end if;
 if new.status<>old.status and not (
   (old.status='draft' and new.status in ('ready','canceled')) or
   (old.status='ready' and new.status in ('assigned','canceled')) or
   (old.status='assigned' and new.status in ('in_progress','ready','canceled')) or
   (old.status='in_progress' and new.status in ('submitted','ready')) or
   (old.status='submitted' and new.status='reviewer_assigned') or
   (old.status='reviewer_assigned' and new.status in ('review','submitted')) or
   (old.status='review' and new.status in ('revision_requested','accepted','rejected','submitted')) or
   (old.status='revision_requested' and new.status='in_progress') or
   (old.status='accepted' and new.status='finalized')) then
   raise exception 'invalid annotation task transition % -> %',old.status,new.status using errcode='23514';
 end if;
 if new.status='revision_requested' and old.status<>'revision_requested' then
   if old.revision_count>=old.revision_limit then raise exception 'revision limit reached: accept or reject with a reason code' using errcode='23514'; end if;
   new.revision_count:=old.revision_count+1;
 end if;
 if new.annotator_user_id is distinct from old.annotator_user_id and new.annotator_user_id is not null then
   if old.status not in ('ready','assigned') then raise exception 'annotators are assigned before work starts' using errcode='55000'; end if;
   select w.organization_id,w.project_id,w.freelancer_user_id,w.status,l.role_id into aw from public.work_orders w
     join public.offers o on o.id=w.offer_id join public.service_listings l on l.id=o.listing_id where w.id=new.annotator_work_order_id;
   if aw is null or aw.freelancer_user_id<>new.annotator_user_id or aw.role_id<>'freelancer_annotator' or aw.organization_id<>new.organization_id
     or aw.project_id<>new.project_id or aw.status not in ('funding_confirmed','active') then
     raise exception 'annotators need a funded annotator Work Order for the same organization and project' using errcode='42501';
   end if;
   if not exists(select 1 from public.work_order_milestones m join public.work_orders w on w.id=m.work_order_id
       where m.work_order_id=new.annotator_work_order_id and m.terms_version=w.current_terms_version and m.sequence=new.milestone_sequence) then
     raise exception 'milestone must exist on the annotator Work Order' using errcode='23514';
   end if;
 end if;
 if new.reviewer_user_id is distinct from old.reviewer_user_id and new.reviewer_user_id is not null then
   if new.reviewer_user_id=new.annotator_user_id then
     raise exception 'conflict of interest: annotators cannot review their own output' using errcode='42501';
   end if;
   if new.reviewer_type='vendor_reviewer' and not exists(select 1 from public.organization_members m where m.user_id=new.reviewer_user_id
       and m.organization_id=new.organization_id and m.status='active' and m.role_id in ('vendor_owner','vendor_admin','vendor_project_manager')) then
     raise exception 'vendor reviewers must be active members of the organization' using errcode='42501';
   end if;
   if new.reviewer_type in ('platform_reviewer','qa_specialist') and exists(select 1 from public.organization_members m
       where m.user_id=new.reviewer_user_id and m.organization_id=new.organization_id and m.status='active') then
     raise exception 'conflict of interest: independent reviewers cannot be members of the organization' using errcode='42501';
   end if;
   if new.reviewer_type='platform_reviewer' and not exists(select 1 from public.user_role_assignments u join public.role_permissions rp on rp.role_id=u.role_id
       where u.user_id=new.reviewer_user_id and u.organization_id is null and u.status='active' and rp.permission_id='annotation.review') then
     raise exception 'platform reviewers need an annotation review role' using errcode='42501';
   end if;
   if new.reviewer_type='qa_specialist' then
     select w.organization_id,w.project_id,w.freelancer_user_id,w.status,l.role_id into rw from public.work_orders w
       join public.offers o on o.id=w.offer_id join public.service_listings l on l.id=o.listing_id where w.id=new.reviewer_work_order_id;
     if rw is null or rw.freelancer_user_id<>new.reviewer_user_id or rw.role_id<>'freelancer_qa_specialist' or rw.organization_id<>new.organization_id
       or rw.project_id<>new.project_id or rw.status not in ('funding_confirmed','active') then
       raise exception 'QA Specialists need a funded QA Work Order for the same organization and project' using errcode='42501';
     end if;
     if exists(select 1 from public.freelancer_conflict_declarations d where d.user_id=new.reviewer_user_id and d.status='active'
         and (d.organization_id=new.organization_id or d.project_id=new.project_id)) then
       raise exception 'conflict of interest: the reviewer declared a conflict for this organization or project' using errcode='42501';
     end if;
     if exists(select 1 from public.annotation_tasks t where t.annotation_project_id=new.annotation_project_id and t.annotator_user_id=new.reviewer_user_id) then
       raise exception 'conflict of interest: the reviewer annotated tasks of this project' using errcode='42501';
     end if;
   end if;
 end if;
 new.updated_at:=now();
 return new;
end $$;
revoke all on function public.annotation_task_guard() from public,anon,authenticated;
drop trigger if exists annotation_tasks_guard on public.annotation_tasks;
create trigger annotation_tasks_guard before insert or update on public.annotation_tasks for each row execute function public.annotation_task_guard();
drop trigger if exists annotation_tasks_no_delete on public.annotation_tasks;
create trigger annotation_tasks_no_delete before delete on public.annotation_tasks for each row execute function public.annotation_reject_mutation();

-- 6. Drafts (autosave), immutable submissions and reviews -------------------------------------------------------------
create table if not exists public.annotation_drafts (
 task_id uuid primary key references public.annotation_tasks(id) on delete restrict,
 data jsonb not null check(jsonb_typeof(data)='object'),
 saved_by uuid not null references public.profiles(id),
 saved_at timestamptz not null default now()
);
create table if not exists public.annotation_submissions (
 id uuid primary key default gen_random_uuid(),
 task_id uuid not null references public.annotation_tasks(id) on delete restrict,
 version integer not null check(version between 1 and 20),
 schema_version_id uuid not null references public.annotation_schema_versions(id) on delete restrict,
 data jsonb not null check(jsonb_typeof(data)='object'),
 data_sha256 text not null check(data_sha256 ~ '^[0-9a-f]{64}$'),
 item_count integer not null check(item_count between 1 and 100000),
 submitted_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 unique(task_id,version)
);
drop trigger if exists annotation_submissions_immutable on public.annotation_submissions;
create trigger annotation_submissions_immutable before update or delete on public.annotation_submissions
 for each row execute function public.annotation_reject_mutation();

create table if not exists public.annotation_reviews (
 id uuid primary key default gen_random_uuid(),
 task_id uuid not null references public.annotation_tasks(id) on delete restrict,
 submission_id uuid not null unique references public.annotation_submissions(id) on delete restrict,
 reviewer_user_id uuid not null references public.profiles(id) on delete restrict,
 reviewer_type text not null check(reviewer_type in ('vendor_reviewer','platform_reviewer','qa_specialist')),
 decision text not null check(decision in ('accepted','revision_requested','rejected')),
 reason_codes text[] not null default '{}',
 notes text not null default '' check(length(notes)<=4000),
 created_at timestamptz not null default now(),
 check(decision='accepted' or (cardinality(reason_codes) between 1 and 10 and length(trim(notes))>=10)),
 check(decision<>'accepted' or cardinality(reason_codes)=0)
);
create or replace function public.annotation_review_guard() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare t record; v_bad int;
begin
 select * into t from public.annotation_tasks where id=new.task_id;
 if t is null or t.status not in ('reviewer_assigned','review') or t.reviewer_user_id is distinct from new.reviewer_user_id
   or t.reviewer_type is distinct from new.reviewer_type then
   raise exception 'reviews require the task''s assigned reviewer while it is in review' using errcode='42501';
 end if;
 if new.submission_id<>(select id from public.annotation_submissions where task_id=new.task_id order by version desc limit 1) then
   raise exception 'reviews apply to the latest submission' using errcode='23514';
 end if;
 select count(*) into v_bad from unnest(new.reason_codes) c where not exists(select 1 from public.annotation_reason_codes q
   where q.code=c and q.status='active' and new.decision=any(q.decisions));
 if v_bad>0 then raise exception 'reason codes must be active and allowed for this decision' using errcode='23514'; end if;
 return new;
end $$;
revoke all on function public.annotation_review_guard() from public,anon,authenticated;
drop trigger if exists annotation_reviews_guard on public.annotation_reviews;
create trigger annotation_reviews_guard before insert on public.annotation_reviews for each row execute function public.annotation_review_guard();
drop trigger if exists annotation_reviews_immutable on public.annotation_reviews;
create trigger annotation_reviews_immutable before update or delete on public.annotation_reviews for each row execute function public.annotation_reject_mutation();

-- 7. Annotator payouts: accepted tasks release payable from the annotator Work Order ---------------------------------
alter table public.ledger_transactions drop constraint if exists ledger_transactions_reference_type_check;
alter table public.ledger_transactions add constraint ledger_transactions_reference_type_check
 check(reference_type in ('payment_order','fund_reservation','offer','refund','payout','work_order','ledger_transaction','acceptance_record','annotation_acceptance'));

create table if not exists public.annotation_acceptances (
 id uuid primary key default gen_random_uuid(),
 task_id uuid not null unique references public.annotation_tasks(id) on delete restrict,
 submission_id uuid not null references public.annotation_submissions(id) on delete restrict,
 annotator_work_order_id uuid not null references public.work_orders(id) on delete restrict,
 organization_id uuid not null references public.organizations(id) on delete restrict,
 annotator_user_id uuid not null references public.profiles(id) on delete restrict,
 milestone_sequence integer not null check(milestone_sequence between 1 and 100),
 price_basis text not null,
 units_milli bigint not null default 0 check(units_milli>=0),
 direction text not null check(direction in ('release','none')),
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
 payment_status text not null check(payment_status in ('released','not_payable','release_blocked')),
 payment_status_reason text check(payment_status_reason is null or length(payment_status_reason)<=500),
 ledger_transaction_id uuid references public.ledger_transactions(id) on delete restrict,
 evidence jsonb not null check(jsonb_typeof(evidence)='object'),
 evidence_sha256 text not null check(evidence_sha256 ~ '^[0-9a-f]{64}$'),
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 check(recruiter_minor = gross_minor + processing_fee_minor + case when platform_fee_payer='recruiter' then platform_fee_minor else 0 end),
 check(net_minor = gross_minor - withholding_minor - admin_fee_minor - transaction_fee_minor - case when platform_fee_payer='freelancer' then platform_fee_minor else 0 end),
 check((direction='none')=(gross_minor=0)),
 check((payment_status='released')=(ledger_transaction_id is not null)),
 check(payment_status<>'released' or direction='release')
);
create index if not exists annotation_acceptances_wo_idx on public.annotation_acceptances(annotator_work_order_id,created_at);
create or replace function public.annotation_acceptance_guard() returns trigger language plpgsql set search_path=pg_catalog,public as $$
begin
 if tg_op='DELETE' then raise exception 'annotation acceptances are immutable' using errcode='55000'; end if;
 if old.payment_status='release_blocked' and new.payment_status='released' and new.ledger_transaction_id is not null
   and (row(new.task_id,new.gross_minor,new.recruiter_minor,new.net_minor,new.evidence_sha256,new.created_at)
        = row(old.task_id,old.gross_minor,old.recruiter_minor,old.net_minor,old.evidence_sha256,old.created_at)) then
   new.updated_at:=now(); return new;
 end if;
 raise exception 'annotation acceptances are immutable' using errcode='55000';
end $$;
revoke all on function public.annotation_acceptance_guard() from public,anon,authenticated;
drop trigger if exists annotation_acceptances_guard on public.annotation_acceptances;
create trigger annotation_acceptances_guard before update or delete on public.annotation_acceptances for each row execute function public.annotation_acceptance_guard();

-- 8. Exports and audit trail (append-only) -----------------------------------------------------------------------------
create table if not exists public.annotation_exports (
 id uuid primary key default gen_random_uuid(),
 annotation_project_id uuid not null references public.annotation_projects(id) on delete restrict,
 format text not null check(format in ('json','jsonl','csv')),
 task_count integer not null check(task_count>=0),
 item_count integer not null check(item_count>=0),
 content_sha256 text not null check(content_sha256 ~ '^[0-9a-f]{64}$'),
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now()
);
create table if not exists public.annotation_events (
 id bigint generated always as identity primary key,
 actor_user_id uuid not null references public.profiles(id) on delete restrict,
 action text not null check(action ~ '^annotation\.[a-z_.]{3,80}$'),
 target_type text not null check(target_type in ('annotation_project','annotation_schema','annotation_task','annotation_submission','annotation_review','annotation_acceptance','annotation_export','annotation_service_type')),
 target_id text not null check(length(target_id) between 3 and 80),
 metadata jsonb not null default '{}'::jsonb check(jsonb_typeof(metadata)='object'),
 created_at timestamptz not null default now()
);
create index if not exists annotation_events_target_idx on public.annotation_events(target_type,target_id,created_at);
drop trigger if exists annotation_exports_append_only on public.annotation_exports;
create trigger annotation_exports_append_only before update or delete on public.annotation_exports for each row execute function public.annotation_reject_mutation();
drop trigger if exists annotation_events_append_only on public.annotation_events;
create trigger annotation_events_append_only before update or delete on public.annotation_events for each row execute function public.annotation_reject_mutation();

-- 9. Visibility helpers and reviewer/annotator context (SECURITY DEFINER; server role only) ---------------------------
create or replace function public.annotation_task_visible(p_task_id uuid) returns boolean language sql stable security definer
set search_path=pg_catalog,public as $$
 select exists(select 1 from public.annotation_tasks t where t.id=p_task_id and (
   t.annotator_user_id=auth.uid() or t.reviewer_user_id=auth.uid()
   or public.has_permission('vendor.annotation.manage',t.organization_id) or public.has_permission('vendor.work_order.read',t.organization_id)
   or public.has_permission('annotation.review',null) or public.has_permission('annotation.operations.manage',null)))
$$;
create or replace function public.annotation_project_visible(p_project_id uuid) returns boolean language sql stable security definer
set search_path=pg_catalog,public as $$
 select exists(select 1 from public.annotation_projects p where p.id=p_project_id and (
   public.has_permission('vendor.annotation.manage',p.organization_id) or public.has_permission('vendor.work_order.read',p.organization_id)
   or public.has_permission('annotation.review',null) or public.has_permission('annotation.operations.manage',null)
   or exists(select 1 from public.annotation_tasks t where t.annotation_project_id=p.id and (t.annotator_user_id=auth.uid() or t.reviewer_user_id=auth.uid()))))
$$;
-- Annotator Work Order context for the payout calculation when the finalizing reviewer is not a Work Order party.
create or replace function public.annotation_work_order_context(p_task_id uuid) returns jsonb language plpgsql stable security definer
set search_path=pg_catalog,public as $$
declare v jsonb;
begin
 if not public.annotation_task_visible(p_task_id) then return null; end if;
 select jsonb_build_object('id',w.id,'code',w.code,'status',w.status,'organization_id',w.organization_id,'freelancer_user_id',w.freelancer_user_id,
   'currency',w.currency,'current_terms_version',w.current_terms_version,'recruiter_user_id',o.created_by,'terms',tv.terms,'fee_snapshot',tv.fee_snapshot,
   'region',(select region from public.billing_profiles where organization_id=w.organization_id),
   'milestones',coalesce((select jsonb_agg(jsonb_build_object('id',m.id,'sequence',m.sequence,'amount_minor',m.amount_minor) order by m.sequence)
      from public.work_order_milestones m where m.work_order_id=w.id and m.terms_version=w.current_terms_version),'[]'::jsonb))
   into v from public.annotation_tasks t join public.work_orders w on w.id=t.annotator_work_order_id join public.offers o on o.id=w.offer_id
   join public.work_order_term_versions tv on tv.work_order_id=w.id and tv.version_number=w.current_terms_version where t.id=p_task_id;
 return v;
end $$;
create or replace function public.annotation_schema_visible(p_schema_id uuid) returns boolean language sql stable security definer
set search_path=pg_catalog,public as $$
 select exists(select 1 from public.annotation_schemas s where s.id=p_schema_id and (
   public.has_permission('vendor.annotation.manage',s.organization_id) or public.has_permission('annotation.review',null)
   or public.has_permission('annotation.operations.manage',null)
   or exists(select 1 from public.annotation_tasks t join public.annotation_schema_versions v on v.id=t.schema_version_id
     where v.schema_id=s.id and (t.annotator_user_id=auth.uid() or t.reviewer_user_id=auth.uid()))))
$$;
revoke all on function public.annotation_task_visible(uuid),public.annotation_project_visible(uuid),public.annotation_work_order_context(uuid),
 public.annotation_schema_visible(uuid) from public,anon,authenticated;
grant execute on function public.annotation_task_visible(uuid),public.annotation_project_visible(uuid),public.annotation_work_order_context(uuid),
 public.annotation_schema_visible(uuid) to egvox_api;

-- Assigned annotators and reviewers can read the source media rows of their tasks (signed URLs stay API-authorized).
drop policy if exists media_files_annotation_read on public.media_files;
create policy media_files_annotation_read on public.media_files for select to egvox_api using (
 exists(select 1 from public.annotation_tasks t where t.media_file_id=media_files.id and (t.annotator_user_id=auth.uid() or t.reviewer_user_id=auth.uid())
   and t.status not in ('finalized','rejected','canceled')));
drop policy if exists media_versions_annotation_read on public.media_file_versions;
create policy media_versions_annotation_read on public.media_file_versions for select to egvox_api using (
 exists(select 1 from public.annotation_tasks t where t.media_version_id=media_file_versions.id and (t.annotator_user_id=auth.uid() or t.reviewer_user_id=auth.uid())
   and t.status not in ('finalized','rejected','canceled')));

-- 10. Row level security -----------------------------------------------------------------------------------------------
alter table public.annotation_service_types enable row level security;
alter table public.annotation_reason_codes enable row level security;
alter table public.annotation_schemas enable row level security;
alter table public.annotation_schema_versions enable row level security;
alter table public.annotation_projects enable row level security;
alter table public.annotation_tasks enable row level security;
alter table public.annotation_drafts enable row level security;
alter table public.annotation_submissions enable row level security;
alter table public.annotation_reviews enable row level security;
alter table public.annotation_acceptances enable row level security;
alter table public.annotation_exports enable row level security;
alter table public.annotation_events enable row level security;

drop policy if exists annotation_service_types_read on public.annotation_service_types;
create policy annotation_service_types_read on public.annotation_service_types for select to egvox_api using (true);
drop policy if exists annotation_service_types_update on public.annotation_service_types;
create policy annotation_service_types_update on public.annotation_service_types for update to egvox_api
 using (public.has_permission('annotation.operations.manage',null)) with check (public.has_permission('annotation.operations.manage',null));
drop policy if exists annotation_reason_codes_read on public.annotation_reason_codes;
create policy annotation_reason_codes_read on public.annotation_reason_codes for select to egvox_api using (true);

drop policy if exists annotation_schemas_read on public.annotation_schemas;
-- Organization check inline so INSERT ... RETURNING sees the new row; task-based visibility through a definer helper
-- (a direct join through annotation_schema_versions would recurse into this policy).
create policy annotation_schemas_read on public.annotation_schemas for select to egvox_api using (
 public.has_permission('vendor.annotation.manage',organization_id) or public.annotation_schema_visible(id));
drop policy if exists annotation_schemas_write on public.annotation_schemas;
create policy annotation_schemas_write on public.annotation_schemas for insert to egvox_api
 with check (created_by=auth.uid() and public.has_permission('vendor.annotation.manage',organization_id));
drop policy if exists annotation_schemas_update on public.annotation_schemas;
create policy annotation_schemas_update on public.annotation_schemas for update to egvox_api
 using (public.has_permission('vendor.annotation.manage',organization_id)) with check (public.has_permission('vendor.annotation.manage',organization_id));
drop policy if exists annotation_schema_versions_read on public.annotation_schema_versions;
create policy annotation_schema_versions_read on public.annotation_schema_versions for select to egvox_api using (public.annotation_schema_visible(schema_id));
drop policy if exists annotation_schema_versions_insert on public.annotation_schema_versions;
create policy annotation_schema_versions_insert on public.annotation_schema_versions for insert to egvox_api
 with check (created_by=auth.uid() and exists(select 1 from public.annotation_schemas s where s.id=schema_id and public.has_permission('vendor.annotation.manage',s.organization_id)));

drop policy if exists annotation_projects_read on public.annotation_projects;
create policy annotation_projects_read on public.annotation_projects for select to egvox_api using (
 public.has_permission('vendor.annotation.manage',organization_id) or public.annotation_project_visible(id));
drop policy if exists annotation_projects_insert on public.annotation_projects;
create policy annotation_projects_insert on public.annotation_projects for insert to egvox_api
 with check (created_by=auth.uid() and public.has_permission('vendor.annotation.manage',organization_id));
drop policy if exists annotation_projects_update on public.annotation_projects;
create policy annotation_projects_update on public.annotation_projects for update to egvox_api
 using (public.has_permission('vendor.annotation.manage',organization_id)) with check (public.has_permission('vendor.annotation.manage',organization_id));

drop policy if exists annotation_tasks_read on public.annotation_tasks;
create policy annotation_tasks_read on public.annotation_tasks for select to egvox_api using (
 annotator_user_id=auth.uid() or reviewer_user_id=auth.uid() or public.has_permission('vendor.annotation.manage',organization_id)
 or public.annotation_task_visible(id));
drop policy if exists annotation_tasks_insert on public.annotation_tasks;
create policy annotation_tasks_insert on public.annotation_tasks for insert to egvox_api
 with check (created_by=auth.uid() and public.has_permission('vendor.annotation.manage',organization_id));
drop policy if exists annotation_tasks_update on public.annotation_tasks;
create policy annotation_tasks_update on public.annotation_tasks for update to egvox_api
 using (annotator_user_id=auth.uid() or reviewer_user_id=auth.uid() or public.has_permission('vendor.annotation.manage',organization_id)
   or public.has_permission('annotation.review',null))
 with check (annotator_user_id=auth.uid() or reviewer_user_id=auth.uid() or public.has_permission('vendor.annotation.manage',organization_id)
   or public.has_permission('annotation.review',null) or annotator_user_id is null);

drop policy if exists annotation_drafts_rw on public.annotation_drafts;
create policy annotation_drafts_rw on public.annotation_drafts for all to egvox_api
 using (exists(select 1 from public.annotation_tasks t where t.id=task_id and (t.annotator_user_id=auth.uid() or public.annotation_task_visible(t.id))))
 with check (saved_by=auth.uid() and exists(select 1 from public.annotation_tasks t where t.id=task_id and t.annotator_user_id=auth.uid()
   and t.status in ('assigned','in_progress')));
drop policy if exists annotation_submissions_read on public.annotation_submissions;
create policy annotation_submissions_read on public.annotation_submissions for select to egvox_api using (public.annotation_task_visible(task_id));
drop policy if exists annotation_submissions_insert on public.annotation_submissions;
create policy annotation_submissions_insert on public.annotation_submissions for insert to egvox_api
 with check (submitted_by=auth.uid() and exists(select 1 from public.annotation_tasks t where t.id=task_id and t.annotator_user_id=auth.uid() and t.status='in_progress'));
drop policy if exists annotation_reviews_read on public.annotation_reviews;
create policy annotation_reviews_read on public.annotation_reviews for select to egvox_api using (public.annotation_task_visible(task_id));
drop policy if exists annotation_reviews_insert on public.annotation_reviews;
create policy annotation_reviews_insert on public.annotation_reviews for insert to egvox_api with check (reviewer_user_id=auth.uid());

drop policy if exists annotation_acceptances_read on public.annotation_acceptances;
create policy annotation_acceptances_read on public.annotation_acceptances for select to egvox_api using (
 annotator_user_id=auth.uid() or public.has_permission('vendor.work_order.read',organization_id) or public.annotation_task_visible(task_id)
 or public.has_permission('finance.payments.read',null));
drop policy if exists annotation_acceptances_insert on public.annotation_acceptances;
create policy annotation_acceptances_insert on public.annotation_acceptances for insert to egvox_api
 with check (created_by=auth.uid() and exists(select 1 from public.annotation_tasks t where t.id=task_id and t.reviewer_user_id=auth.uid()));
drop policy if exists annotation_acceptances_update on public.annotation_acceptances;
create policy annotation_acceptances_update on public.annotation_acceptances for update to egvox_api
 using (annotator_user_id=auth.uid() or public.has_permission('vendor.annotation.manage',organization_id) or public.has_permission('finance.payments.manage',null))
 with check (annotator_user_id=auth.uid() or public.has_permission('vendor.annotation.manage',organization_id) or public.has_permission('finance.payments.manage',null));

drop policy if exists annotation_exports_read on public.annotation_exports;
create policy annotation_exports_read on public.annotation_exports for select to egvox_api using (public.annotation_project_visible(annotation_project_id));
drop policy if exists annotation_exports_insert on public.annotation_exports;
create policy annotation_exports_insert on public.annotation_exports for insert to egvox_api
 with check (created_by=auth.uid() and exists(select 1 from public.annotation_projects p where p.id=annotation_project_id
   and public.has_permission('vendor.annotation.manage',p.organization_id)));
drop policy if exists annotation_events_read on public.annotation_events;
create policy annotation_events_read on public.annotation_events for select to egvox_api
 using (actor_user_id=auth.uid() or public.has_permission('annotation.operations.manage',null));
drop policy if exists annotation_events_insert on public.annotation_events;
create policy annotation_events_insert on public.annotation_events for insert to egvox_api with check (actor_user_id=auth.uid());

-- 11. Grants (no browser roles; no DELETE except draft rows owned by the annotator) ---------------------------------------
revoke all on public.annotation_service_types,public.annotation_reason_codes,public.annotation_schemas,public.annotation_schema_versions,
 public.annotation_projects,public.annotation_tasks,public.annotation_drafts,public.annotation_submissions,public.annotation_reviews,
 public.annotation_acceptances,public.annotation_exports,public.annotation_events from public,anon,authenticated;
revoke all on sequence public.annotation_events_id_seq from public,anon,authenticated;
grant select on public.annotation_reason_codes to egvox_api;
grant select,update on public.annotation_service_types to egvox_api;
grant select,insert,update on public.annotation_schemas,public.annotation_projects,public.annotation_tasks,public.annotation_drafts,
 public.annotation_acceptances to egvox_api;
grant select,insert on public.annotation_schema_versions,public.annotation_submissions,public.annotation_reviews,public.annotation_exports,
 public.annotation_events to egvox_api;
grant usage on sequence public.annotation_events_id_seq to egvox_api;

commit;
