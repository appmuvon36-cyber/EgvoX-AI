-- Super Admin master data: audited create/update/delete for reference tables.
-- Deletion is only allowed for entries that are not referenced by business records; everything else is deactivated instead.
begin;

-- 1. Annotation reason codes become manageable like QA reason codes ---------------------------------------------------
alter table public.annotation_reason_codes add column if not exists created_by uuid references auth.users(id);
alter table public.annotation_reason_codes add column if not exists updated_at timestamptz not null default now();
drop policy if exists annotation_reason_codes_write on public.annotation_reason_codes;
create policy annotation_reason_codes_write on public.annotation_reason_codes for all to egvox_api
  using (public.has_permission('annotation.operations.manage',null)) with check (public.has_permission('annotation.operations.manage',null));
grant insert, update, delete on public.annotation_reason_codes to egvox_api;
grant delete on public.capture_taxonomy_nodes, public.qa_reason_codes to egvox_api;

-- 2. Reference usage (definer: counts rows the caller may not be able to read) ------------------------------------------
create or replace function public.master_data_usage(p_kind text, p_key text) returns integer
language plpgsql stable security definer set search_path=pg_catalog,public as $$
declare n bigint := 0; v_slug text;
begin
 if p_kind='activity_taxonomy' then
   if not public.has_permission('capture.taxonomy.manage',null) then raise exception 'taxonomy management authority required' using errcode='42501'; end if;
   select slug into v_slug from public.capture_taxonomy_nodes where id=p_key::uuid;
   if v_slug is null then raise exception 'taxonomy node not found' using errcode='P0002'; end if;
   select (select count(*) from public.capture_taxonomy_nodes where parent_id=p_key::uuid)
        + (select count(*) from public.capture_specifications where taxonomy_node_id=p_key::uuid)
        + (select count(*) from public.capture_specification_versions where taxonomy_node_id=p_key::uuid)
        + (select count(*) from public.freelancer_onboarding_profiles where v_slug=any(activity_slugs))
        + (select count(*) from public.enterprise_requests where v_slug=any(activity_categories))
        + (select count(*) from public.project_listings where activity_category=v_slug or activity_subcategory=v_slug) into n;
 elsif p_kind='qa_reason_code' then
   if not public.has_permission('qa.operations.manage',null) then raise exception 'QA management authority required' using errcode='42501'; end if;
   if not exists(select 1 from public.qa_reason_codes where code=p_key) then raise exception 'reason code not found' using errcode='P0002'; end if;
   select count(*) into n from public.qa_decisions where p_key=any(reason_codes);
 elsif p_kind='annotation_reason_code' then
   if not public.has_permission('annotation.operations.manage',null) then raise exception 'annotation management authority required' using errcode='42501'; end if;
   if not exists(select 1 from public.annotation_reason_codes where code=p_key) then raise exception 'reason code not found' using errcode='P0002'; end if;
   select count(*) into n from public.annotation_reviews where p_key=any(reason_codes);
 else
   raise exception 'unknown master data kind' using errcode='22023';
 end if;
 return least(n,2147483647)::integer;
end $$;
revoke all on function public.master_data_usage(text,text) from public,anon,authenticated;
grant execute on function public.master_data_usage(text,text) to egvox_api;

-- 3. Delete guard: referenced entries cannot be removed, only deactivated -----------------------------------------------
create or replace function public.master_data_delete_guard() returns trigger
language plpgsql security definer set search_path=pg_catalog,public as $$
declare k text; n integer;
begin
 if tg_table_name='capture_taxonomy_nodes' then
   if old.sensitive then raise exception 'sensitive taxonomy entries are kept for policy history; deactivate them instead' using errcode='23514'; end if;
   k := 'activity_taxonomy'; n := public.master_data_usage(k, old.id::text);
 elsif tg_table_name='qa_reason_codes' then k := 'qa_reason_code'; n := public.master_data_usage(k, old.code);
 else k := 'annotation_reason_code'; n := public.master_data_usage(k, old.code);
 end if;
 if n > 0 then raise exception 'this entry is in use; deactivate it instead of deleting' using errcode='23514'; end if;
 return old;
end $$;
revoke all on function public.master_data_delete_guard() from public,anon,authenticated;
drop trigger if exists master_data_delete_guard on public.capture_taxonomy_nodes;
create trigger master_data_delete_guard before delete on public.capture_taxonomy_nodes for each row execute function public.master_data_delete_guard();
drop trigger if exists master_data_delete_guard on public.qa_reason_codes;
create trigger master_data_delete_guard before delete on public.qa_reason_codes for each row execute function public.master_data_delete_guard();
drop trigger if exists master_data_delete_guard on public.annotation_reason_codes;
create trigger master_data_delete_guard before delete on public.annotation_reason_codes for each row execute function public.master_data_delete_guard();

-- 4. Audit every master data change -------------------------------------------------------------------------------------
create or replace function public.master_data_audit() returns trigger
language plpgsql security definer set search_path=pg_catalog,public as $$
declare v_old jsonb := case when tg_op<>'INSERT' then to_jsonb(old) end; v_new jsonb := case when tg_op<>'DELETE' then to_jsonb(new) end;
begin
 if auth.uid() is not null then
   insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata)
   values(auth.uid(),'master_data.'||lower(tg_op),tg_table_name,
          case when tg_table_name='capture_taxonomy_nodes' then (coalesce(v_new,v_old)->>'id')::uuid end,
          jsonb_build_object('key',coalesce(v_new,v_old)->>case when tg_table_name='capture_taxonomy_nodes' then 'slug' else 'code' end,
                             'previous',v_old,'current',v_new));
 end if;
 return coalesce(new,old);
end $$;
revoke all on function public.master_data_audit() from public,anon,authenticated;
drop trigger if exists master_data_audit on public.capture_taxonomy_nodes;
create trigger master_data_audit after insert or update or delete on public.capture_taxonomy_nodes for each row execute function public.master_data_audit();
drop trigger if exists master_data_audit on public.qa_reason_codes;
create trigger master_data_audit after insert or update or delete on public.qa_reason_codes for each row execute function public.master_data_audit();
drop trigger if exists master_data_audit on public.annotation_reason_codes;
create trigger master_data_audit after insert or update or delete on public.annotation_reason_codes for each row execute function public.master_data_audit();
drop trigger if exists master_data_audit on public.annotation_service_types;
create trigger master_data_audit after insert or update or delete on public.annotation_service_types for each row execute function public.master_data_audit();

commit;
