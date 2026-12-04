-- Official EgvoX recruitment: email notifications for restricted Official Project invitations (workforce allocations).
-- * Recipient context (email, preferred language, project and work package facts) is read through one SECURITY DEFINER
--   function. The API role cannot read auth.users. Callers must hold official_project.manage, or be the allocation's
--   freelancer (for the response email to the project manager).
-- * Every email attempt is recorded with its outcome (sent / failed / skipped and a short code). Provider responses
--   are never stored. Message content is not stored here: the in-app notification and the allocation already hold it.
-- * No change to allocation terms, eligibility or state rules (Phase 15); this only adds delivery tracking.
begin;

create table if not exists public.official_recruitment_emails (
 id uuid primary key default gen_random_uuid(),
 allocation_id uuid not null references public.workforce_allocations(id) on delete restrict,
 recipient_user_id uuid not null references public.profiles(id) on delete cascade,
 event text not null check(event in ('invited','withdrawn','released','accepted','declined')),
 locale text not null check(locale in ('en','id')),
 status text not null check(status in ('sent','failed','skipped')),
 error_code text check(error_code is null or length(error_code)<=60),
 created_by uuid not null references public.profiles(id),
 created_at timestamptz not null default now()
);
create index if not exists official_recruitment_emails_allocation_idx on public.official_recruitment_emails(allocation_id,created_at desc);
create index if not exists official_recruitment_emails_recipient_idx on public.official_recruitment_emails(recipient_user_id);
create index if not exists official_recruitment_emails_created_by_idx on public.official_recruitment_emails(created_by);
alter table public.official_recruitment_emails enable row level security;
revoke all on public.official_recruitment_emails from public,anon,authenticated;
grant select on public.official_recruitment_emails to egvox_api;
create policy official_recruitment_emails_manage_read on public.official_recruitment_emails for select to egvox_api
 using (public.has_permission('official_project.manage',null));

-- Email context for one allocation. Returns null when the allocation does not exist or the caller is not allowed.
create or replace function public.official_recruitment_email_context(p_allocation_id uuid) returns jsonb language plpgsql stable security definer
set search_path=pg_catalog,public,auth as $$
declare a record; v_manage boolean;
begin
 if auth.uid() is null then raise exception 'authentication required' using errcode='42501'; end if;
 select al.*,p.code project_code,p.title project_title,p.project_manager_user_id,w.code work_package_code,w.title work_package_title,w.scope,w.due_date
   into a from public.workforce_allocations al join public.official_projects p on p.id=al.project_id
   join public.official_project_work_packages w on w.id=al.work_package_id where al.id=p_allocation_id;
 if a.id is null then return null; end if;
 v_manage:=public.has_permission('official_project.manage',null);
 if not v_manage and a.freelancer_user_id<>auth.uid() then raise exception 'not allowed' using errcode='42501'; end if;
 return jsonb_build_object(
   'allocation_id',a.id,'status',a.status,'project_code',a.project_code,'project_title',a.project_title,
   'work_package_code',a.work_package_code,'work_package_title',a.work_package_title,'scope',a.scope,'due_date',a.due_date,
   'role_id',a.role_id,'capacity_units',a.capacity_units,'capacity_period',a.capacity_period,'message',a.message,'expires_at',a.expires_at,
   'freelancer',(select jsonb_build_object('user_id',pr.id,'display_name',pr.display_name,'email',u.email,'account_status',pr.status,
       'locale',(select case when up.locale like 'id%' then 'id' else 'en' end from public.user_preferences up where up.user_id=pr.id))
     from public.profiles pr join auth.users u on u.id=pr.id where pr.id=a.freelancer_user_id),
   -- Project staff addresses are returned only for the freelancer's response notice (never the reverse to freelancers).
   'staff',coalesce((select jsonb_agg(jsonb_build_object('user_id',pr.id,'email',u.email,'account_status',pr.status,
       'locale',(select case when up.locale like 'id%' then 'id' else 'en' end from public.user_preferences up where up.user_id=pr.id)))
     from public.profiles pr join auth.users u on u.id=pr.id where pr.id in (a.project_manager_user_id,a.invited_by)),'[]'::jsonb));
end $$;

create or replace function public.official_record_recruitment_email(p_allocation_id uuid,p_recipient uuid,p_event text,p_locale text,
  p_status text,p_error_code text default null) returns uuid language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_id uuid; a record;
begin
 if auth.uid() is null then raise exception 'authentication required' using errcode='42501'; end if;
 select freelancer_user_id,invited_by,project_id into a from public.workforce_allocations where id=p_allocation_id;
 if a.freelancer_user_id is null then raise exception 'allocation not found' using errcode='P0002'; end if;
 -- Managers record invitation/closure emails to the freelancer; the freelancer records its own response email to staff.
 if not (public.has_permission('official_project.manage',null) and p_recipient=a.freelancer_user_id and p_event in ('invited','withdrawn','released'))
    and not (a.freelancer_user_id=auth.uid() and p_event in ('accepted','declined') and p_recipient<>auth.uid()
             and (p_recipient=a.invited_by or exists(select 1 from public.official_projects p where p.id=a.project_id and p.project_manager_user_id=p_recipient))) then
   raise exception 'not allowed' using errcode='42501';
 end if;
 insert into public.official_recruitment_emails(allocation_id,recipient_user_id,event,locale,status,error_code,created_by)
   values(p_allocation_id,p_recipient,p_event,case when p_locale='id' then 'id' else 'en' end,p_status,left(p_error_code,60),auth.uid()) returning id into v_id;
 return v_id;
end $$;

revoke all on function public.official_recruitment_email_context(uuid),public.official_record_recruitment_email(uuid,uuid,text,text,text,text)
 from public,anon,authenticated;
grant execute on function public.official_recruitment_email_context(uuid),public.official_record_recruitment_email(uuid,uuid,text,text,text,text) to egvox_api;

commit;
