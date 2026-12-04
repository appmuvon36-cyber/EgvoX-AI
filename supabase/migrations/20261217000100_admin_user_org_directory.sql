-- Super Admin Master Data: user and organization directory with completeness tracking and structured reminders.
-- * User directory: email, email confirmation, account status, persona, onboarding, freelancer profile, recruitment catalog
--   (service listing) and organization verification gaps, with filters and pagination. Platform permission
--   platform.identity.manage (Super Admin, recent TOTP enforced by has_permission) is required to read email addresses.
-- * Users and organizations are edited only through audited functions with a reason. Accounts are not created or hard-deleted
--   here: accounts come from self-registration (terms, consent, email verification) and removal goes through suspension or the
--   privacy (DSR) erasure workflow. Organization legal identity (legal name, registration identifier, country) stays under
--   KYB and is not editable here; contact details are.
-- * Reminders are system notifications built from fixed, localized templates (no free-form messaging, AGENTS.md §2), one
--   per user and kind per 24 hours. Email delivery status is recorded by the API after it attempts delivery.
begin;

create table if not exists public.admin_reminders (
 id uuid primary key default gen_random_uuid(),
 recipient_user_id uuid not null references public.profiles(id) on delete cascade,
 organization_id uuid references public.organizations(id) on delete cascade,
 kind text not null check(kind in ('complete_onboarding','complete_freelancer_profile','create_service_listing',
   'complete_organization_verification','create_project_listing')),
 locale text not null check(locale in ('en','id')),
 notification_id uuid references public.notifications(id) on delete set null,
 email_status text not null default 'pending' check(email_status in ('pending','sent','failed','skipped')),
 email_error_code text check(email_error_code is null or length(email_error_code)<=60),
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now(),
 email_attempted_at timestamptz
);
create index if not exists admin_reminders_recipient_idx on public.admin_reminders(recipient_user_id,kind,created_at desc);
create index if not exists admin_reminders_org_idx on public.admin_reminders(organization_id,created_at desc) where organization_id is not null;
create index if not exists admin_reminders_created_by_idx on public.admin_reminders(created_by);
create index if not exists admin_reminders_notification_idx on public.admin_reminders(notification_id);
alter table public.admin_reminders enable row level security;
revoke all on public.admin_reminders from public,anon,authenticated;
-- Writes happen only inside the SECURITY DEFINER functions below; the API role may read reminder rows only with identity authority.
grant select on public.admin_reminders to egvox_api;
create policy admin_reminders_identity_read on public.admin_reminders for select to egvox_api
 using (public.has_permission('platform.identity.manage',null));

-- Per-user facts used by the directory, detail view and reminders (internal helper; not executable by clients).
create or replace function public._admin_user_facts(p_user_id uuid) returns jsonb language sql stable security definer
set search_path=pg_catalog,public,auth as $$
 with p as (select * from public.profiles where id=p_user_id),
 roles as (select coalesce(array_agg(a.role_id order by a.role_id),'{}') persona from public.user_role_assignments a join public.roles r on r.id=a.role_id
   where a.user_id=p_user_id and a.status='active' and a.organization_id is null and r.scope='persona' and a.role_id<>'guest'),
 plat as (select coalesce(array_agg(a.role_id order by a.role_id),'{}') platform from public.user_role_assignments a join public.roles r on r.id=a.role_id
   where a.user_id=p_user_id and a.status='active' and a.organization_id is null and r.scope='platform'),
 orgs as (select coalesce(jsonb_agg(jsonb_build_object('organization_id',o.id,'name',o.legal_name,'kind',o.kind,'role_id',m.role_id,
     'verification_status',o.verification_status,
     'project_listings',(select count(*) from public.project_listings pl where pl.organization_id=o.id)) order by o.legal_name),'[]'::jsonb) list
   from public.organization_members m join public.organizations o on o.id=m.organization_id where m.user_id=p_user_id and m.status='active'),
 fp as (select profile_status,public_handle from public.freelancer_profiles where user_id=p_user_id),
 sl as (select count(*) total,count(*) filter(where status='published') published from public.service_listings where freelancer_user_id=p_user_id)
 select jsonb_build_object(
   'persona_roles',to_jsonb(roles.persona),'platform_roles',to_jsonb(plat.platform),'organizations',orgs.list,
   'onboarding_completed',(select onboarding_completed_at is not null from p),
   'freelancer_profile_status',(select profile_status from fp),'public_handle',(select public_handle from fp),
   'service_listings_total',sl.total,'service_listings_published',sl.published,
   'missing',to_jsonb(array_remove(array[
     case when (select onboarding_completed_at from p) is null then 'complete_onboarding' end,
     case when cardinality(roles.persona)>0 and coalesce((select profile_status from fp),'')<>'approved' then 'complete_freelancer_profile' end,
     case when cardinality(roles.persona)>0 and sl.published=0 then 'create_service_listing' end,
     case when exists(select 1 from jsonb_array_elements(orgs.list) x where x->>'verification_status'<>'approved'
          and x->>'role_id' in ('vendor_owner','vendor_admin','enterprise_owner')) then 'complete_organization_verification' end,
     case when exists(select 1 from jsonb_array_elements(orgs.list) x where x->>'kind'='vendor' and (x->>'project_listings')::int=0
          and x->>'role_id' in ('vendor_owner','vendor_admin','vendor_project_manager')) then 'create_project_listing' end
   ]::text[],null)),
   'last_reminder_at',(select max(created_at) from public.admin_reminders r where r.recipient_user_id=p_user_id))
 from roles,plat,orgs,sl
$$;
revoke all on function public._admin_user_facts(uuid) from public,anon,authenticated;

create or replace function public.admin_user_directory(p_q text default null,p_persona text default null,p_missing text default null,
  p_status text default null,p_limit integer default 25,p_offset integer default 0) returns jsonb language plpgsql stable security definer
set search_path=pg_catalog,public,auth as $$
declare v_q text:=lower(trim(coalesce(p_q,''))); v_limit int:=greatest(least(coalesce(p_limit,25),100),1); v_offset int:=greatest(coalesce(p_offset,0),0);
 v_like text;
begin
 if not public.has_permission('platform.identity.manage',null) then raise exception 'platform identity authority required' using errcode='42501'; end if;
 if p_persona is not null and p_persona not in ('freelancer','vendor','enterprise','platform','none') then raise exception 'unsupported persona filter' using errcode='22023'; end if;
 if p_status is not null and p_status not in ('active','suspended','deleted') then raise exception 'unsupported status filter' using errcode='22023'; end if;
 if p_missing is not null and p_missing not in ('complete_onboarding','complete_freelancer_profile','create_service_listing','complete_organization_verification',
   'create_project_listing','confirm_email') then raise exception 'unsupported completeness filter' using errcode='22023'; end if;
 v_like:='%'||replace(replace(replace(v_q,'\','\\'),'%','\%'),'_','\_')||'%';
 return (with base as (
   select p.id,p.display_name,u.email,(u.email_confirmed_at is not null) email_confirmed,p.status,p.created_at,p.country_code,
     nullif(to_jsonb(u)->>'last_sign_in_at','') last_sign_in_at,public._admin_user_facts(p.id) f
   from public.profiles p join auth.users u on u.id=p.id
   where (v_q='' or lower(u.email) like v_like or lower(coalesce(p.display_name,'')) like v_like)
     and (p_status is null or p.status=p_status)),
 filtered as (select * from base where
   (p_persona is null
    or (p_persona='freelancer' and jsonb_array_length(f->'persona_roles')>0)
    or (p_persona in ('vendor','enterprise') and exists(select 1 from jsonb_array_elements(f->'organizations') x where x->>'kind'=p_persona))
    or (p_persona='platform' and jsonb_array_length(f->'platform_roles')>0)
    or (p_persona='none' and jsonb_array_length(f->'persona_roles')=0 and jsonb_array_length(f->'organizations')=0 and jsonb_array_length(f->'platform_roles')=0))
   and (p_missing is null or (p_missing='confirm_email' and not email_confirmed) or (f->'missing') ? p_missing))
 select jsonb_build_object('total',(select count(*) from filtered),'limit',v_limit,'offset',v_offset,
   'items',coalesce((select jsonb_agg(jsonb_build_object('id',id,'display_name',display_name,'email',email,'email_confirmed',email_confirmed,
       'status',status,'created_at',created_at,'last_sign_in_at',last_sign_in_at,'country_code',country_code) || f order by created_at desc)
     from (select * from filtered order by created_at desc,id limit v_limit offset v_offset) page),'[]'::jsonb)));
end $$;

create or replace function public.admin_user_detail(p_user_id uuid) returns jsonb language plpgsql stable security definer
set search_path=pg_catalog,public,auth as $$
begin
 if not public.has_permission('platform.identity.manage',null) then raise exception 'platform identity authority required' using errcode='42501'; end if;
 return (select jsonb_build_object('id',p.id,'display_name',p.display_name,'email',u.email,'email_confirmed',u.email_confirmed_at is not null,
   'phone',p.phone,'country_code',p.country_code,'city',p.city,'status',p.status,'created_at',p.created_at,'updated_at',p.updated_at,
   'last_sign_in_at',nullif(to_jsonb(u)->>'last_sign_in_at',''),
   'locale',(select locale from public.user_preferences where user_id=p.id),
   'mfa_factors',(select count(*) from auth.mfa_factors f where f.user_id=p.id and f.status='verified'),
   'service_listings',coalesce((select jsonb_agg(jsonb_build_object('id',s.id,'title',s.title,'role_id',s.role_id,'status',s.status,'slug',s.slug,'updated_at',s.updated_at) order by s.updated_at desc)
      from public.service_listings s where s.freelancer_user_id=p.id),'[]'::jsonb),
   'reminders',coalesce((select jsonb_agg(jsonb_build_object('id',r.id,'kind',r.kind,'email_status',r.email_status,'created_at',r.created_at) order by r.created_at desc)
      from (select * from public.admin_reminders where recipient_user_id=p.id order by created_at desc limit 20) r),'[]'::jsonb),
   'recent_changes',coalesce((select jsonb_agg(jsonb_build_object('action',e.action,'metadata',e.metadata,'created_at',e.created_at) order by e.id desc)
      from (select * from public.audit_events e where e.target_type='profile' and e.target_id=p.id order by e.id desc limit 20) e),'[]'::jsonb))
   || public._admin_user_facts(p.id)
  from public.profiles p join auth.users u on u.id=p.id where p.id=p_user_id);
end $$;

create or replace function public.admin_update_user_profile(p_user_id uuid,p_patch jsonb,p_reason text) returns jsonb language plpgsql security definer
set search_path=pg_catalog,public,auth as $$
declare v_old public.profiles; v_new public.profiles; v_bad text;
begin
 if auth.uid() is null or not public.has_permission('platform.identity.manage',null) then raise exception 'platform identity authority required' using errcode='42501'; end if;
 if p_reason is null or length(trim(p_reason))<10 then raise exception 'a reason of at least 10 characters is required' using errcode='23514'; end if;
 if jsonb_typeof(p_patch)<>'object' then raise exception 'patch must be an object' using errcode='22023'; end if;
 select k into v_bad from jsonb_object_keys(p_patch) k where k not in ('display_name','phone','country_code','city') limit 1;
 if v_bad is not null then raise exception 'field % cannot be edited here', v_bad using errcode='22023'; end if;
 select * into v_old from public.profiles where id=p_user_id for update;
 if not found then raise exception 'profile not found' using errcode='P0002'; end if;
 if v_old.status='deleted' then raise exception 'erased accounts cannot be edited' using errcode='23514'; end if;
 update public.profiles set
   display_name=case when p_patch ? 'display_name' then nullif(left(trim(p_patch->>'display_name'),120),'') else display_name end,
   phone=case when p_patch ? 'phone' then nullif(left(trim(p_patch->>'phone'),40),'') else phone end,
   country_code=case when p_patch ? 'country_code' then nullif(upper(trim(p_patch->>'country_code')),'') else country_code end,
   city=case when p_patch ? 'city' then nullif(left(trim(p_patch->>'city'),120),'') else city end,
   updated_at=now()
 where id=p_user_id returning * into v_new;
 insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
   values(auth.uid(),'identity.profile_edited_by_admin','profile',p_user_id,jsonb_build_object('reason',trim(p_reason),
     'changed',(select coalesce(jsonb_agg(k),'[]'::jsonb) from jsonb_object_keys(p_patch) k
       where (to_jsonb(v_old)->k) is distinct from (to_jsonb(v_new)->k))));
 return jsonb_build_object('user_id',p_user_id,'display_name',v_new.display_name,'phone',v_new.phone,'country_code',v_new.country_code,'city',v_new.city);
end $$;

-- Fixed reminder templates (title, body) per kind and locale.
create or replace function public._admin_reminder_copy(p_kind text,p_locale text) returns jsonb language sql immutable set search_path=pg_catalog as $$
 select case p_locale when 'id' then case p_kind
   when 'complete_onboarding' then jsonb_build_object('title','Lengkapi onboarding EgvoX Anda','body','Selesaikan onboarding di Workspace agar akun Anda dapat dicocokkan dengan pekerjaan yang sesuai.')
   when 'complete_freelancer_profile' then jsonb_build_object('title','Lengkapi profil freelancer Anda','body','Profil freelancer publik yang disetujui diperlukan sebelum Anda dapat menerbitkan listing di katalog rekrutmen. Buka Workspace → Profil.')
   when 'create_service_listing' then jsonb_build_object('title','Buat listing katalog rekrutmen Anda','body','Terbitkan listing layanan agar recruiter dapat menemukan Anda dan mengirim penawaran privat. Buka Workspace → Layanan.')
   when 'complete_organization_verification' then jsonb_build_object('title','Lengkapi verifikasi organisasi Anda','body','Kirim atau perbarui verifikasi KYB organisasi agar Anda dapat menerbitkan project dan merekrut freelancer.')
   when 'create_project_listing' then jsonb_build_object('title','Buat project pertama Anda','body','Terbitkan project pengumpulan data agar freelancer terverifikasi dapat mendaftar. Buka Workspace → Project.')
   end else case p_kind
   when 'complete_onboarding' then jsonb_build_object('title','Complete your EgvoX onboarding','body','Finish onboarding in your Workspace so your account can be matched with suitable work.')
   when 'complete_freelancer_profile' then jsonb_build_object('title','Complete your freelancer profile','body','An approved public freelancer profile is required before you can publish a recruitment catalog listing. Open Workspace → Profile.')
   when 'create_service_listing' then jsonb_build_object('title','Create your recruitment catalog listing','body','Publish a service listing so recruiters can find you and send private offers. Open Workspace → Services.')
   when 'complete_organization_verification' then jsonb_build_object('title','Complete your organization verification','body','Submit or update your organization''s KYB verification so you can publish projects and recruit freelancers.')
   when 'create_project_listing' then jsonb_build_object('title','Create your first project listing','body','Publish a data-collection project so verified freelancers can apply. Open Workspace → Projects.')
   end end
$$;
revoke all on function public._admin_reminder_copy(text,text) from public,anon,authenticated;

create or replace function public.admin_send_reminder(p_user_id uuid,p_kind text,p_organization_id uuid default null) returns jsonb language plpgsql security definer
set search_path=pg_catalog,public,auth as $$
declare v_locale text; v_copy jsonb; v_notification uuid; v_id uuid; v_email text; v_status text;
begin
 if auth.uid() is null or not public.has_permission('platform.identity.manage',null) then raise exception 'platform identity authority required' using errcode='42501'; end if;
 if p_kind not in ('complete_onboarding','complete_freelancer_profile','create_service_listing','complete_organization_verification','create_project_listing') then
   raise exception 'unsupported reminder kind' using errcode='22023'; end if;
 select p.status,u.email into v_status,v_email from public.profiles p join auth.users u on u.id=p.id where p.id=p_user_id;
 if v_status is null then raise exception 'profile not found' using errcode='P0002'; end if;
 if v_status<>'active' then raise exception 'reminders can only be sent to active accounts' using errcode='23514'; end if;
 if p_organization_id is not null and not exists(select 1 from public.organization_members where organization_id=p_organization_id and user_id=p_user_id and status='active') then
   raise exception 'recipient is not an active member of this organization' using errcode='23514'; end if;
 if exists(select 1 from public.admin_reminders where recipient_user_id=p_user_id and kind=p_kind and created_at>now()-interval '24 hours') then
   raise exception 'a reminder of this kind was already sent to this user in the last 24 hours' using errcode='23514'; end if;
 select case when locale like 'id%' then 'id' else 'en' end into v_locale from public.user_preferences where user_id=p_user_id;
 v_locale:=coalesce(v_locale,'en');
 v_copy:=public._admin_reminder_copy(p_kind,v_locale);
 insert into public.notifications(recipient_user_id,event_type,title,body,resource_type,resource_id,actor_user_id)
   values(p_user_id,'admin.reminder.'||p_kind,v_copy->>'title',v_copy->>'body',case when p_organization_id is null then null else 'organization' end,p_organization_id,auth.uid())
   returning id into v_notification;
 insert into public.admin_reminders(recipient_user_id,organization_id,kind,locale,notification_id,created_by)
   values(p_user_id,p_organization_id,p_kind,v_locale,v_notification,auth.uid()) returning id into v_id;
 insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
   values(auth.uid(),'identity.reminder_sent','profile',p_user_id,jsonb_build_object('kind',p_kind,'organization_id',p_organization_id,'reminder_id',v_id));
 return jsonb_build_object('reminder_id',v_id,'user_id',p_user_id,'kind',p_kind,'locale',v_locale,'title',v_copy->>'title','body',v_copy->>'body','email',v_email);
end $$;

create or replace function public.admin_record_reminder_email(p_reminder_id uuid,p_status text,p_error_code text default null) returns void language plpgsql security definer
set search_path=pg_catalog,public as $$
begin
 if auth.uid() is null or not public.has_permission('platform.identity.manage',null) then raise exception 'platform identity authority required' using errcode='42501'; end if;
 if p_status not in ('sent','failed','skipped') then raise exception 'unsupported email status' using errcode='22023'; end if;
 update public.admin_reminders set email_status=p_status,email_error_code=left(p_error_code,60),email_attempted_at=now()
  where id=p_reminder_id and created_by=auth.uid() and email_status='pending';
end $$;

-- Organizations ---------------------------------------------------------------------------------------------------------------
create or replace function public.admin_org_directory(p_q text default null,p_kind text default null,p_verification text default null,
  p_limit integer default 25,p_offset integer default 0) returns jsonb language plpgsql stable security definer
set search_path=pg_catalog,public,auth as $$
declare v_q text:=lower(trim(coalesce(p_q,''))); v_limit int:=greatest(least(coalesce(p_limit,25),100),1); v_offset int:=greatest(coalesce(p_offset,0),0); v_like text;
begin
 if not public.has_permission('platform.identity.manage',null) then raise exception 'platform identity authority required' using errcode='42501'; end if;
 if p_kind is not null and p_kind not in ('vendor','enterprise') then raise exception 'unsupported organization kind' using errcode='22023'; end if;
 if p_verification is not null and p_verification not in ('draft','submitted','under_review','changes_requested','approved','rejected','suspended','expired') then
   raise exception 'unsupported verification filter' using errcode='22023'; end if;
 v_like:='%'||replace(replace(replace(v_q,'\','\\'),'%','\%'),'_','\_')||'%';
 return (with filtered as (select o.* from public.organizations o
   where (v_q='' or lower(o.legal_name) like v_like or lower(coalesce(o.trading_name,'')) like v_like or lower(o.business_email) like v_like
          or lower(o.registration_identifier) like v_like)
     and (p_kind is null or o.kind=p_kind) and (p_verification is null or o.verification_status=p_verification))
 select jsonb_build_object('total',(select count(*) from filtered),'limit',v_limit,'offset',v_offset,
   'items',coalesce((select jsonb_agg(jsonb_build_object('id',o.id,'kind',o.kind,'legal_name',o.legal_name,'trading_name',o.trading_name,
       'country_code',o.country_code,'business_email',o.business_email,'contact_person',o.contact_person,'verification_status',o.verification_status,
       'catalog_publishing_enabled',o.catalog_publishing_enabled,'created_at',o.created_at,
       'members',(select count(*) from public.organization_members m where m.organization_id=o.id and m.status='active'),
       'project_listings',(select count(*) from public.project_listings pl where pl.organization_id=o.id),
       'published_projects',(select count(*) from public.project_listings pl where pl.organization_id=o.id and pl.status in ('published','active')),
       'last_reminder_at',(select max(created_at) from public.admin_reminders r where r.organization_id=o.id)) order by o.created_at desc)
     from (select * from filtered order by created_at desc,id limit v_limit offset v_offset) o),'[]'::jsonb)));
end $$;

create or replace function public.admin_org_detail(p_organization_id uuid) returns jsonb language plpgsql stable security definer
set search_path=pg_catalog,public,auth as $$
begin
 if not public.has_permission('platform.identity.manage',null) then raise exception 'platform identity authority required' using errcode='42501'; end if;
 return (select jsonb_build_object('id',o.id,'kind',o.kind,'legal_name',o.legal_name,'trading_name',o.trading_name,'country_code',o.country_code,
   'registration_identifier',o.registration_identifier,'website',o.website,'business_email',o.business_email,'address',o.address,'industry',o.industry,
   'contact_person',o.contact_person,'authorized_representative',o.authorized_representative,'business_purpose',o.business_purpose,
   'verification_status',o.verification_status,'verified_at',o.verified_at,'verification_expires_at',o.verification_expires_at,
   'catalog_publishing_enabled',o.catalog_publishing_enabled,'created_at',o.created_at,'updated_at',o.updated_at,
   'members',coalesce((select jsonb_agg(jsonb_build_object('user_id',p.id,'display_name',p.display_name,'email',u.email,'role_id',m.role_id,
        'status',m.status,'account_status',p.status) order by m.role_id,p.display_name)
      from public.organization_members m join public.profiles p on p.id=m.user_id join auth.users u on u.id=p.id where m.organization_id=o.id),'[]'::jsonb),
   'projects',coalesce((select jsonb_object_agg(status,n) from (select status,count(*) n from public.project_listings where organization_id=o.id group by status) x),'{}'::jsonb),
   'verification_cases',coalesce((select jsonb_agg(jsonb_build_object('id',v.id,'case_type',v.case_type,'status',v.status,'submitted_at',v.submitted_at,
        'reviewed_at',v.reviewed_at,'review_reason',v.review_reason) order by v.created_at desc)
      from (select * from public.verification_cases where subject_type='organization' and subject_id=o.id order by created_at desc limit 10) v),'[]'::jsonb),
   'reminders',coalesce((select jsonb_agg(jsonb_build_object('id',r.id,'kind',r.kind,'recipient_user_id',r.recipient_user_id,'email_status',r.email_status,
        'created_at',r.created_at) order by r.created_at desc)
      from (select * from public.admin_reminders where organization_id=o.id order by created_at desc limit 20) r),'[]'::jsonb),
   'recent_changes',coalesce((select jsonb_agg(jsonb_build_object('action',e.action,'metadata',e.metadata,'created_at',e.created_at) order by e.id desc)
      from (select * from public.audit_events e where e.target_type='organization' and e.target_id=o.id order by e.id desc limit 20) e),'[]'::jsonb))
  from public.organizations o where o.id=p_organization_id);
end $$;

create or replace function public.admin_update_organization(p_organization_id uuid,p_patch jsonb,p_reason text) returns jsonb language plpgsql security definer
set search_path=pg_catalog,public as $$
declare v_old public.organizations; v_new public.organizations; v_bad text;
begin
 if auth.uid() is null or not public.has_permission('platform.identity.manage',null) then raise exception 'platform identity authority required' using errcode='42501'; end if;
 if p_reason is null or length(trim(p_reason))<10 then raise exception 'a reason of at least 10 characters is required' using errcode='23514'; end if;
 if jsonb_typeof(p_patch)<>'object' then raise exception 'patch must be an object' using errcode='22023'; end if;
 select k into v_bad from jsonb_object_keys(p_patch) k
   where k not in ('trading_name','website','business_email','industry','contact_person','authorized_representative','address') limit 1;
 if v_bad is not null then raise exception 'field % cannot be edited here (legal identity is managed through KYB)', v_bad using errcode='22023'; end if;
 if p_patch ? 'address' and jsonb_typeof(p_patch->'address')<>'object' then raise exception 'address must be an object' using errcode='22023'; end if;
 if p_patch ? 'business_email' and coalesce(p_patch->>'business_email','') !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'invalid business email' using errcode='22023'; end if;
 select * into v_old from public.organizations where id=p_organization_id for update;
 if not found then raise exception 'organization not found' using errcode='P0002'; end if;
 update public.organizations set
   trading_name=case when p_patch ? 'trading_name' then nullif(left(trim(p_patch->>'trading_name'),200),'') else trading_name end,
   website=case when p_patch ? 'website' then nullif(left(trim(p_patch->>'website'),300),'') else website end,
   business_email=case when p_patch ? 'business_email' then lower(trim(p_patch->>'business_email')) else business_email end,
   industry=case when p_patch ? 'industry' then coalesce(nullif(left(trim(p_patch->>'industry'),120),''),industry) else industry end,
   contact_person=case when p_patch ? 'contact_person' then coalesce(nullif(left(trim(p_patch->>'contact_person'),200),''),contact_person) else contact_person end,
   authorized_representative=case when p_patch ? 'authorized_representative' then coalesce(nullif(left(trim(p_patch->>'authorized_representative'),200),''),authorized_representative) else authorized_representative end,
   address=case when p_patch ? 'address' then p_patch->'address' else address end,
   updated_at=now()
 where id=p_organization_id returning * into v_new;
 insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
   values(auth.uid(),'organization.edited_by_admin','organization',p_organization_id,jsonb_build_object('reason',trim(p_reason),
     'changed',(select coalesce(jsonb_agg(k),'[]'::jsonb) from jsonb_object_keys(p_patch) k where (to_jsonb(v_old)->k) is distinct from (to_jsonb(v_new)->k))));
 return jsonb_build_object('organization_id',p_organization_id,'updated_at',v_new.updated_at);
end $$;

revoke all on function public.admin_user_directory(text,text,text,text,integer,integer),public.admin_user_detail(uuid),
 public.admin_update_user_profile(uuid,jsonb,text),public.admin_send_reminder(uuid,text,uuid),public.admin_record_reminder_email(uuid,text,text),
 public.admin_org_directory(text,text,text,integer,integer),public.admin_org_detail(uuid),public.admin_update_organization(uuid,jsonb,text)
 from public,anon,authenticated;
grant execute on function public.admin_user_directory(text,text,text,text,integer,integer),public.admin_user_detail(uuid),
 public.admin_update_user_profile(uuid,jsonb,text),public.admin_send_reminder(uuid,text,uuid),public.admin_record_reminder_email(uuid,text,text),
 public.admin_org_directory(text,text,text,integer,integer),public.admin_org_detail(uuid),public.admin_update_organization(uuid,jsonb,text)
 to egvox_api;

commit;
