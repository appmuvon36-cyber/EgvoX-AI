-- EgvoX Capture C12: deleting an account also covers Capture and the sign-in data, and a personal data export contains the Capture records.
-- The Phase 17 functions stay in charge: staff verify the person, an open obligation blocks the erasure, and what is kept is listed on the request.
begin;

-- Ends what is still open and lets the existing purge delete each video that QA has not accepted. Nothing is deleted from storage here.
create or replace function public.capture_erase_account(p_user_id uuid) returns void
language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 -- The versions first, in the same order as the worker.
 perform 1 from public.media_file_versions v join public.capture_recordings c on c.media_file_id=v.media_file_id
  where c.contributor_user_id=p_user_id order by v.media_file_id,v.version for no key update of v;
 update public.capture_task_reservations set state='REVOKED_BY_OPS' where contributor_user_id=p_user_id and state in ('HELD','ACTIVE');
 update public.capture_recordings set state=case state when 'UPLOADED' then 'REJECTED' else 'DISCARDED_BY_USER' end
  where contributor_user_id=p_user_id and state in ('CREATED','UPLOADING','CHECKSUM_MISMATCH','UPLOADED');
 update public.media_upload_sessions s set status=case s.status when 'registered' then 'failed' else 'canceled' end,failure_reason='account_deleted',updated_at=now()
  from public.capture_recordings c where c.id=s.capture_recording_id and c.contributor_user_id=p_user_id
   and (s.status in ('created','uploading','uploaded') or (s.status='registered' and s.capture_kind='sidecar' and c.state in ('DISCARDED_BY_USER','REJECTED')));
 update public.media_file_versions v set status=case when v.status in ('uploaded','quarantined','technical_validation','human_review') then 'rejected' else v.status end,
   status_reason='account_deleted',retention_until=least(v.retention_until,now()+public.retention_days_for('rejected_media',30)*interval '1 day')
  from public.capture_recordings c where c.media_file_id=v.media_file_id and c.contributor_user_id=p_user_id
   and v.status in ('uploaded','quarantined','technical_validation','human_review','rework_required','rejected');
end $$;

-- The row stays because records that are kept point to it. The address becomes free, so the person can sign up again.
create or replace function public.erase_sign_in(p_user_id uuid) returns void
language plpgsql security definer set search_path=pg_catalog,public as $$
begin
 delete from auth.sessions where user_id=p_user_id;
 delete from auth.one_time_tokens where user_id=p_user_id;
 delete from auth.mfa_factors where user_id=p_user_id;
 delete from auth.identities where user_id=p_user_id;
 update auth.users set email='deleted-'||p_user_id||'@deleted.invalid',phone=null,encrypted_password='',raw_user_meta_data='{}',raw_app_meta_data='{}',
   email_change='',phone_change='',confirmation_token='',recovery_token='',email_change_token_new='',email_change_token_current='',phone_change_token='',
   reauthentication_token='',banned_until=now()+interval '100 years',updated_at=now() where id=p_user_id;
end $$;

-- The person's own Capture records, without storage keys, hashes of secrets or other people's data.
create or replace function public.capture_account_export(p_user_id uuid) returns jsonb
language sql stable security definer set search_path=pg_catalog,public as $$
 select jsonb_build_object(
  'devices',coalesce((select jsonb_agg(jsonb_build_object('id',d.id,'platform',d.platform,'model',d.model,'os_version',d.os_version,'app_version',d.app_version,
     'capabilities',d.capabilities,'integrity_status',d.integrity_status,'registered_at',d.registered_at,'last_seen_at',d.last_seen_at,'revoked_at',d.revoked_at) order by d.registered_at)
    from public.capture_devices d where d.user_id=p_user_id),'[]'::jsonb),
  'reservations',coalesce((select jsonb_agg(jsonb_build_object('id',r.id,'task_id',r.task_id,'state',r.state,'created_at',r.created_at,'expires_at',r.expires_at) order by r.created_at)
    from public.capture_task_reservations r where r.contributor_user_id=p_user_id),'[]'::jsonb),
  'consents',coalesce((select jsonb_agg(jsonb_build_object('task_id',c.task_id,'consent_document_id',c.consent_document_id,'prohibited_scenes_document_id',c.prohibited_scenes_document_id,
     'country_code',c.country_code,'minimum_age_confirmed',c.minimum_age_confirmed,'accepted_at',c.accepted_at) order by c.accepted_at)
    from public.capture_consents c where c.contributor_user_id=p_user_id),'[]'::jsonb),
  'acknowledgements',coalesce((select jsonb_agg(jsonb_build_object('work_order_id',a.work_order_id,'binding_version',a.binding_version,'acknowledged_at',a.acknowledged_at) order by a.acknowledged_at)
    from public.capture_acknowledgements a where a.contributor_user_id=p_user_id),'[]'::jsonb),
  'recordings',coalesce((select jsonb_agg(jsonb_build_object('id',c.id,'task_id',c.task_id,'media_file_id',c.media_file_id,'state',c.state,'reason_codes',to_jsonb(c.reason_codes),
     'started_at',c.started_at,'timezone_offset_minutes',c.timezone_offset_minutes,'duration_ms',c.duration_ms,'width',c.width,'height',c.height,'has_audio',c.has_audio,
     'created_at',c.created_at) order by c.created_at)
    from public.capture_recordings c where c.contributor_user_id=p_user_id),'[]'::jsonb))
$$;

-- The Phase 17 function; the three Capture entries are new.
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
 if exists(select 1 from public.qa_reviews q join public.qa_review_items i on i.review_id=q.id join public.capture_recordings c on c.media_file_id=i.media_file_id
     where c.contributor_user_id=u and q.status in ('submitted','in_review')) then
   v_block:=v_block||jsonb_build_array(jsonb_build_object('category','open_capture_reviews','basis','Capture recordings in QA must be decided first'));
 end if;
 if exists(select 1 from public.capture_recordings c join public.media_file_versions v on v.media_file_id=c.media_file_id
     where c.contributor_user_id=u and v.status in ('accepted','delivered','retained')) then
   v_keep:=v_keep||jsonb_build_array(jsonb_build_object('category','accepted_capture_recordings','basis','Accepted Capture recordings are retained for the client that holds the rights to them'));
 end if;
 if exists(select 1 from public.capture_devices d where d.user_id=u) or exists(select 1 from public.capture_consents c where c.contributor_user_id=u) then
   v_keep:=v_keep||jsonb_build_array(jsonb_build_object('category','capture_evidence','basis','Capture consent, reservation, recording and device records are retained as evidence, without a name or contact data'));
 end if;
 return jsonb_build_object('blocking',v_block,'retained',v_keep);
end $$;

-- The Phase 17 function; the Capture and sign-in steps are new.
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
 perform public.capture_erase_account(u);
 perform public.erase_sign_in(u);
 update public.data_subject_requests set erasure_applied_at=now(),exceptions=a->'retained' where id=r.id;
 insert into public.dsr_events(request_id,actor_user_id,action,metadata) values(r.id,auth.uid(),'dsr.erasure_applied',
   jsonb_build_object('listings_archived',v_listings,'portfolio_assets_revoked',v_assets,'retained',a->'retained'));
 insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
   values(auth.uid(),'compliance.dsr.erasure_applied','data_subject_request',r.id,jsonb_build_object('subject_user_id',u));
 return jsonb_build_object('request_id',r.id,'listings_archived',v_listings,'portfolio_assets_revoked',v_assets,'retained',a->'retained');
end $$;

-- The Phase 17 function; the capture entry is new.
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
  'capture',public.capture_account_export(u),
  'audit_trail',coalesce((select jsonb_agg(jsonb_build_object('action',e.action,'target_type',e.target_type,'created_at',e.created_at) order by e.created_at desc)
     from (select * from public.audit_events where actor_user_id=u order by created_at desc limit 1000) e),'[]'::jsonb));
end $$;

revoke all on function public.capture_erase_account(uuid),public.erase_sign_in(uuid),public.capture_account_export(uuid)
 from public,anon,authenticated,service_role,egvox_api,egvox_worker,egvox_analysis;

commit;
