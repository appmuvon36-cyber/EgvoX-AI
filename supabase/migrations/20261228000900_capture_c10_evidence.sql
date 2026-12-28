-- EgvoX Capture C10, part 2: versioned QA policies (FR-C-92) and automated evidence for the reviewer (FR-C-63, 64). An evaluation is advice: it never
-- changes a recording, an item, a decision or the ledger, and the contributor never receives it. A task without a policy works as before.
-- No policy and no threshold is seeded here; those stay owner decisions (OD-C1).
begin;

create table if not exists public.capture_qa_policies (
 id uuid primary key,
 version integer not null unique check(version>=1),
 policy jsonb not null check(jsonb_typeof(policy)='object' and pg_column_size(policy)<=262144),
 status text not null default 'draft' check(status in ('draft','published')),
 -- SHA-256 of the canonical JSON. The policy stays on the server, so nothing is signed.
 sha256 text check(sha256 ~ '^[0-9a-f]{64}$'),
 -- True when an enabled gate uses a metric of the video analysis (C8).
 needs_analysis boolean,
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 published_by uuid references public.profiles(id),
 published_at timestamptz,
 check((status='published')=(sha256 is not null and needs_analysis is not null and published_by is not null and published_at is not null))
);
create index if not exists capture_qa_policies_created_idx on public.capture_qa_policies(created_at desc,id desc);

create or replace function public.capture_qa_policy_guard() returns trigger language plpgsql set search_path=pg_catalog,public as $$
begin
 if tg_op='DELETE' then raise exception 'a capture QA policy cannot be deleted' using errcode='55000'; end if;
 if old.status='published' then raise exception 'a published capture QA policy is immutable' using errcode='55000'; end if;
 if new.id<>old.id or new.created_by<>old.created_by or new.created_at<>old.created_at then
   raise exception 'capture QA policy identity is immutable' using errcode='55000';
 end if;
 new.updated_at := now();
 return new;
end $$;
drop trigger if exists capture_qa_policies_guard on public.capture_qa_policies;
create trigger capture_qa_policies_guard before update or delete on public.capture_qa_policies
 for each row execute function public.capture_qa_policy_guard();

-- Outcome: ok, exists, not_found or immutable. FastAPI has checked the document against its schema.
create or replace function public.save_capture_qa_policy(p_id uuid,p_policy jsonb,p_create boolean) returns text
language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_status text; v_version integer := (p_policy->>'version')::int;
begin
 perform public.capture_require_staff('qa.operations.manage');
 if p_policy->>'policy_version_id' is distinct from p_id::text then
   raise exception 'the policy must carry its own id' using errcode='22023';
 end if;
 perform pg_advisory_xact_lock(hashtextextended('capture_qa_policies',0));
 select c.status into v_status from public.capture_qa_policies c where c.id=p_id for update;
 if p_create and v_status is not null then return 'exists'; end if;
 if not p_create and v_status is null then return 'not_found'; end if;
 if v_status='published' then return 'immutable'; end if;
 if exists(select 1 from public.capture_qa_policies c where c.version=v_version and c.id<>p_id) then return 'exists'; end if;
 if p_create then
   insert into public.capture_qa_policies(id,version,policy,created_by) values(p_id,v_version,p_policy,auth.uid());
 else
   update public.capture_qa_policies c set version=v_version,policy=p_policy where c.id=p_id;
 end if;
 perform public.capture_audit(case when p_create then 'capture.qa_policy_created' else 'capture.qa_policy_updated' end,'capture_qa_policy',p_id,
   jsonb_build_object('version',v_version));
 return 'ok';
end $$;

-- Outcome: ok, not_found or immutable. p_canonical is the canonical JSON text of exactly the stored draft.
create or replace function public.publish_capture_qa_policy(p_id uuid,p_canonical text,p_needs_analysis boolean) returns text
language plpgsql security definer set search_path=pg_catalog,public as $$
declare c public.capture_qa_policies; v_sha text := encode(sha256(convert_to(p_canonical,'UTF8')),'hex');
begin
 perform public.capture_require_staff('qa.operations.manage');
 select * into c from public.capture_qa_policies x where x.id=p_id for update;
 if c.id is null then return 'not_found'; end if;
 if c.status='published' then return 'immutable'; end if;
 if p_canonical::jsonb is distinct from c.policy then
   raise exception 'the text does not match the stored policy' using errcode='22023';
 end if;
 update public.capture_qa_policies x set status='published',sha256=v_sha,needs_analysis=p_needs_analysis,published_by=auth.uid(),published_at=now() where x.id=p_id;
 perform public.capture_audit('capture.qa_policy_published','capture_qa_policy',p_id,jsonb_build_object('version',c.version,'sha256',v_sha));
 return 'ok';
end $$;

-- A task names its policy when it is created; capture_task_guard keeps it fixed from then on.
alter table public.capture_tasks add column if not exists qa_policy_version_id uuid references public.capture_qa_policies(id);

create or replace function public.create_capture_task(
 p_work_order_id uuid,p_binding_version integer,p_work_package_id uuid,p_spec_version_id uuid,p_profile_version_id uuid,p_title text,
 p_content jsonb,p_slots_total integer,p_slots_per_contributor integer,p_window_start timestamptz,p_window_end timestamptz,
 p_allowed_countries text[],p_reservation_ttl_seconds integer,p_qa_policy_version_id uuid
) returns uuid language plpgsql security definer set search_path=pg_catalog,public as $$
declare s record; v_id uuid;
begin
 select * into s from public.capture_task_source(p_work_order_id,p_binding_version,p_work_package_id);
 if s.outcome<>'ok' or s.spec_version_id<>p_spec_version_id
    or not exists(select 1 from public.capture_profile_versions where id=p_profile_version_id and status='published')
    or (p_qa_policy_version_id is not null and not exists(select 1 from public.capture_qa_policies where id=p_qa_policy_version_id and status='published')) then
   raise exception 'the task source or profile changed' using errcode='55000';
 end if;
 insert into public.capture_tasks(work_order_id,binding_version,work_package_id,spec_version_id,sop_version_id,profile_version_id,title,content,
   slots_total,slots_per_contributor,window_start,window_end,allowed_countries,reservation_ttl_seconds,qa_policy_version_id,created_by)
   values(p_work_order_id,p_binding_version,p_work_package_id,s.spec_version_id,s.sop_version_id,p_profile_version_id,trim(p_title),p_content,
   p_slots_total,p_slots_per_contributor,p_window_start,p_window_end,p_allowed_countries,p_reservation_ttl_seconds,p_qa_policy_version_id,auth.uid()) returning id into v_id;
 perform public.capture_audit('capture.task_created','capture_task',v_id,jsonb_strip_nulls(jsonb_build_object('work_order_id',p_work_order_id,
   'work_package_id',p_work_package_id,'profile_version_id',p_profile_version_id,'qa_policy_version_id',p_qa_policy_version_id)));
 return v_id;
end $$;

-- The API of C3 to C8 still calls this form.
create or replace function public.create_capture_task(
 p_work_order_id uuid,p_binding_version integer,p_work_package_id uuid,p_spec_version_id uuid,p_profile_version_id uuid,p_title text,
 p_content jsonb,p_slots_total integer,p_slots_per_contributor integer,p_window_start timestamptz,p_window_end timestamptz,
 p_allowed_countries text[],p_reservation_ttl_seconds integer
) returns uuid language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 return public.create_capture_task(p_work_order_id,p_binding_version,p_work_package_id,p_spec_version_id,p_profile_version_id,p_title,p_content,
   p_slots_total,p_slots_per_contributor,p_window_start,p_window_end,p_allowed_countries,p_reservation_ttl_seconds,null);
end $$;

-- Whoever creates tasks need not manage QA policies, so this answers only yes or no.
create or replace function public.capture_qa_policy_published(p_id uuid) returns boolean
language sql stable security definer set search_path=pg_catalog,public as $$
 select exists(select 1 from public.capture_qa_policies p where p.id=p_id and p.status='published')
$$;

-- Evidence -----------------------------------------------------------------------------------------------------------------
create table if not exists public.capture_qa_evaluations (
 id uuid primary key default gen_random_uuid(),
 recording_id uuid not null references public.capture_recordings(id),
 version_id uuid not null references public.media_file_versions(id),
 policy_version_id uuid not null references public.capture_qa_policies(id),
 -- Null: the policy needs no analysis, or its deadline passed without one.
 analysis_id uuid references public.capture_analyses(id),
 evaluator_version integer not null check(evaluator_version>=1),
 class text not null check(class in ('ACCEPTED','REVIEW_REQUIRED','REVISION_REQUIRED','REJECTED','PROCESSING_FAILED','POLICY_BLOCKED')),
 result jsonb not null check(jsonb_typeof(result)='object' and pg_column_size(result)<=262144),
 sha256 text not null check(sha256 ~ '^[0-9a-f]{64}$'),
 created_at timestamptz not null default now(),
 unique nulls not distinct (version_id,policy_version_id,analysis_id,evaluator_version)
);
create index if not exists capture_qa_evaluations_recording_idx on public.capture_qa_evaluations(recording_id);
drop trigger if exists capture_qa_evaluations_immutable on public.capture_qa_evaluations;
create trigger capture_qa_evaluations_immutable before update or delete on public.capture_qa_evaluations
 for each row execute function public.capture_reject_mutation();

-- When the contributor may submit without the evidence. Null: the policy of the task has no evaluation to wait for.
create or replace function public.capture_evidence_deadline(p_recording_id uuid) returns timestamptz
language sql stable security definer set search_path=pg_catalog,public as $$
 select greatest(r.video_verified_at,r.sidecar_verified_at)+make_interval(mins=>(p.policy#>>'{routing,evidence_deadline_minutes}')::int)
  from public.capture_recordings r join public.capture_tasks t on t.id=r.task_id join public.capture_qa_policies p on p.id=t.qa_policy_version_id
  where r.id=p_recording_id
$$;

-- True for every Marketplace file, and for a recording that waits for submission and has its evidence, or waited long enough for it.
create or replace function public.capture_review_ready(p_media_file_id uuid) returns boolean
language sql stable security definer set search_path=pg_catalog,public as $$
 select coalesce((select r.state='SERVER_REGISTERED' and (exists(select 1 from public.capture_qa_evaluations e where e.recording_id=r.id)
   or coalesce(public.capture_evidence_deadline(r.id)<=now(),true)) from public.capture_recordings r where r.media_file_id=p_media_file_id),true)
$$;

-- What the evaluator of the media worker needs, oldest first. Only facts that the server established itself, except the start time.
create or replace function public.capture_qa_evaluations_due(p_evaluator_version integer,p_limit integer) returns setof jsonb
language sql stable security definer set search_path=pg_catalog,public as $$
 select jsonb_build_object('version_id',v.id,'policy_version_id',p.id,'policy_sha256',p.sha256,'policy',p.policy,'analysis_id',d.analysis_id,
   'analysis',case when d.analysis_id is not null then jsonb_build_object('status',a.status,'version',a.analysis_version,'summary',a.summary) end,
   'fields',(select s.fields from public.capture_specification_versions s where s.id=r.spec_version_id),
   'media',jsonb_build_object('sha256',v.sha256,'mime_type',v.mime_type,'video_codec',v.video_codec,'audio_codec',v.audio_codec,'duration_ms',v.duration_ms,
     'width',v.width,'height',v.height,'frame_rate',v.frame_rate),
   'facts',jsonb_build_object(
     'checksum_matches',r.video_verified_at is not null and r.sidecar_verified_at is not null and v.sha256 is not null,
     'rights_gate_passed',t.rights_gate_passed_at is not null and exists(select 1 from public.capture_consents c where c.task_id=t.id
       and c.contributor_user_id=r.contributor_user_id and c.work_order_id=x.work_order_id and c.accepted_at<=r.created_at),
     'content_unique',not exists(select 1 from public.media_file_versions o where o.sha256=v.sha256 and o.media_file_id<>v.media_file_id),
     'device_active',exists(select 1 from public.capture_devices c where c.id=r.device_id and c.revoked_at is null),
     'recorded_in_task_window',r.started_at>=t.window_start and r.started_at<t.window_end))
  from public.capture_recordings r join public.capture_tasks t on t.id=r.task_id join public.capture_task_reservations x on x.id=r.reservation_id
  join public.capture_qa_policies p on p.id=t.qa_policy_version_id and p.status='published'
  join public.media_files f on f.id=r.media_file_id join public.media_file_versions v on v.media_file_id=f.id and v.version=f.current_version
  left join lateral (select n.* from public.capture_analyses n where n.version_id=v.id and n.status in ('succeeded','failed')
    order by n.analysis_version desc limit 1) a on true
  cross join lateral (select case when p.needs_analysis then a.id end analysis_id) d
  where r.state in ('SERVER_REGISTERED','QA_PENDING') and v.status='human_review'
   and (not p.needs_analysis or a.id is not null or public.capture_evidence_deadline(r.id)<=now())
   and not exists(select 1 from public.capture_qa_evaluations e where e.version_id=v.id and e.policy_version_id=p.id
     and e.analysis_id is not distinct from d.analysis_id and e.evaluator_version=p_evaluator_version)
  order by greatest(r.video_verified_at,r.sidecar_verified_at) limit least(greatest(p_limit,1),50)
$$;

-- p_canonical is the canonical JSON text of the result. A repeated call changes nothing.
create or replace function public.record_capture_qa_evaluation(p_version_id uuid,p_policy_version_id uuid,p_analysis_id uuid,p_evaluator_version integer,
 p_class text,p_canonical text) returns boolean language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_recording uuid; v_count integer;
begin
 select r.id into v_recording from public.media_file_versions v join public.capture_recordings r on r.media_file_id=v.media_file_id
  join public.capture_tasks t on t.id=r.task_id where v.id=p_version_id and t.qa_policy_version_id=p_policy_version_id;
 if v_recording is null or (p_analysis_id is not null and not exists(select 1 from public.capture_analyses a where a.id=p_analysis_id
     and a.version_id=p_version_id and a.status in ('succeeded','failed'))) or p_canonical::jsonb->>'class' is distinct from p_class then
   raise exception 'the evaluation does not belong to this recording' using errcode='22023';
 end if;
 insert into public.capture_qa_evaluations(recording_id,version_id,policy_version_id,analysis_id,evaluator_version,class,result,sha256)
  values(v_recording,p_version_id,p_policy_version_id,p_analysis_id,p_evaluator_version,p_class,p_canonical::jsonb,encode(sha256(convert_to(p_canonical,'UTF8')),'hex'))
  on conflict do nothing;
 get diagnostics v_count = row_count;
 return v_count=1;
end $$;

create or replace function public.capture_hard_gate_failed(p_version_id uuid) returns boolean
language sql stable security definer set search_path=pg_catalog,public as $$
 select coalesce((select e.class in ('POLICY_BLOCKED','PROCESSING_FAILED') from public.capture_qa_evaluations e where e.version_id=p_version_id
  order by e.created_at desc,e.evaluator_version desc limit 1),false)
$$;

-- The newest evidence of every file in a batch, for its reviewer and for QA staff. Never for the contributor, whatever role they also have.
-- A recording in the full-review sample hides its class and gates until its decision, so that the reviewer judges without the machine's opinion.
-- A failed hard gate is always shown. Without a share in the policy every recording is in the sample.
create or replace function public.capture_review_evaluations(p_review_id uuid) returns table(item_id uuid,evaluation jsonb)
language sql stable security definer set search_path=pg_catalog,public as $$
 select i.id,case when s.hidden then jsonb_build_object('id',e.id,'full_review',true,'hidden',true)
   else jsonb_build_object('id',e.id,'full_review',s.full_review,'hidden',false,'class',e.class,'reason_codes',e.result->'reason_codes','gates',e.result->'gates',
     'policy_version_id',e.policy_version_id,'created_at',e.created_at) end
  from public.qa_reviews r join public.qa_review_items i on i.review_id=r.id
  join lateral (select x.* from public.capture_qa_evaluations x where x.version_id=i.version_id order by x.created_at desc,x.evaluator_version desc limit 1) e on true
  join public.capture_qa_policies p on p.id=e.policy_version_id
  cross join lateral (select coalesce(case when jsonb_typeof(p.policy#>'{routing,full_review_permille}')='number'
    then mod(abs(hashtextextended(e.version_id::text||p.id::text,0)::numeric),1000)<(p.policy#>>'{routing,full_review_permille}')::int end,true) full_review) q
  cross join lateral (select q.full_review,q.full_review and i.status='pending' and e.class not in ('POLICY_BLOCKED','PROCESSING_FAILED') hidden) s
  where r.id=p_review_id and r.contributor_user_id<>auth.uid()
   and (public.has_permission('qa.review',null) or public.has_permission('qa.operations.manage',null) or public.has_permission('dispute.manage',null)
    or public.has_permission('vendor.qa.manage',r.organization_id)
    or exists(select 1 from public.qa_assignments a where a.review_id=r.id and a.reviewer_user_id=auth.uid() and a.status in ('assigned','reviewing')))
$$;

-- The functions of part 1 with the evidence rules.
create or replace function public.capture_qa_item_sync() returns trigger language plpgsql security definer set search_path=pg_catalog,public as $$
declare r public.capture_recordings; v_state text; v_reasons text[] := '{}';
begin
 select * into r from public.capture_recordings x where x.media_file_id=new.media_file_id for update;
 if r.id is null then return null; end if;
 if tg_op='INSERT' then
   if not public.capture_review_ready(new.media_file_id) then raise exception 'this capture recording is not ready for review' using errcode='23514'; end if;
   v_state := 'QA_PENDING';
 elsif new.status<>old.status then
   v_state := case new.status when 'accepted' then 'ACCEPTED' when 'rework' then 'REVISION_REQUIRED' else 'REJECTED' end;
   v_reasons := case when old.status='pending' then coalesce((select d.reason_codes from public.qa_decisions d where d.item_id=new.id),'{}')
     else array['dispute_decision'] end;
 elsif old.active and not new.active then
   v_state := 'SERVER_REGISTERED';
 else
   return null;
 end if;
 update public.capture_recordings set state=v_state,reason_codes=v_reasons where id=r.id;
 -- A revision keeps the slot open for one more recording; the other decisions end it.
 if v_state in ('ACCEPTED','REJECTED') then
   update public.capture_task_reservations set state='CLOSED' where id=r.reservation_id and state='SUBMITTED' and not exists(
     select 1 from public.capture_recordings x where x.reservation_id=r.reservation_id and x.id<>r.id
      and x.state not in ('ACCEPTED','REVISION_REQUIRED','REJECTED','POLICY_BLOCKED','PROCESSING_FAILED','DISCARDED_BY_USER'));
 end if;
 return null;
end $$;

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
   where q.code=c and q.code<>'dispute_decision' and q.status='active' and new.decision=any(q.decisions));
 if v_bad>0 then raise exception 'reason codes must be active and allowed for this decision' using errcode='23514'; end if;
 if new.decision='accepted' and ii.technical_outcome='fail' and new.tolerance_note is null then
   raise exception 'accepting an item that failed a required technical check needs a documented tolerance' using errcode='23514';
 end if;
 if new.decision='accepted' and new.tolerance_note is null and public.capture_hard_gate_failed(ii.version_id) then
   raise exception 'accepting a recording that failed a hard gate of the QA policy needs a documented tolerance' using errcode='23514';
 end if;
 v_reworks := public.qa_reworks_used(ii.media_file_id);
 if new.decision='rework' and v_reworks>=rr.revision_limit then
   raise exception 'revision limit reached: accept or reject with a reason code' using errcode='23514';
 end if;
 new.revision_number:=v_reworks+case when new.decision='rework' then 1 else 0 end;
 return new;
end $$;

alter table public.capture_qa_policies enable row level security;
alter table public.capture_qa_evaluations enable row level security;
drop policy if exists capture_qa_policies_read on public.capture_qa_policies;
create policy capture_qa_policies_read on public.capture_qa_policies for select to egvox_api
 using ((select public.has_permission('qa.operations.manage',null)));
-- Nobody reads evaluations directly; capture_review_evaluations decides what a reviewer sees.
drop policy if exists capture_qa_evaluations_none on public.capture_qa_evaluations;
create policy capture_qa_evaluations_none on public.capture_qa_evaluations for select to egvox_api using (false);

revoke all on public.capture_qa_policies,public.capture_qa_evaluations from public,anon,authenticated,egvox_api,egvox_worker,egvox_analysis;
grant select on public.capture_qa_policies to egvox_api;
revoke all on function public.capture_qa_policy_guard(),public.save_capture_qa_policy(uuid,jsonb,boolean),public.publish_capture_qa_policy(uuid,text,boolean),
 public.create_capture_task(uuid,integer,uuid,uuid,uuid,text,jsonb,integer,integer,timestamptz,timestamptz,text[],integer,uuid),
 public.create_capture_task(uuid,integer,uuid,uuid,uuid,text,jsonb,integer,integer,timestamptz,timestamptz,text[],integer),
 public.capture_qa_policy_published(uuid),public.capture_evidence_deadline(uuid),public.capture_review_ready(uuid),public.capture_qa_evaluations_due(integer,integer),
 public.record_capture_qa_evaluation(uuid,uuid,uuid,integer,text,text),public.capture_hard_gate_failed(uuid),public.capture_review_evaluations(uuid),
 public.capture_qa_item_sync(),public.qa_decision_before() from public,anon,authenticated,egvox_api,egvox_worker,egvox_analysis;
grant execute on function public.save_capture_qa_policy(uuid,jsonb,boolean),public.publish_capture_qa_policy(uuid,text,boolean),
 public.create_capture_task(uuid,integer,uuid,uuid,uuid,text,jsonb,integer,integer,timestamptz,timestamptz,text[],integer,uuid),
 public.create_capture_task(uuid,integer,uuid,uuid,uuid,text,jsonb,integer,integer,timestamptz,timestamptz,text[],integer),
 public.capture_qa_policy_published(uuid),public.capture_review_ready(uuid),public.capture_review_evaluations(uuid) to egvox_api;
grant execute on function public.capture_qa_evaluations_due(integer,integer),public.record_capture_qa_evaluation(uuid,uuid,uuid,integer,text,text) to egvox_worker;

commit;
