-- Regression: switching the active organization through the server role must not hit RLS recursion and must still
-- require membership, organization.read or an active resource assignment. Synthetic fixtures inside this transaction only.
begin;
create extension if not exists pgtap;
select plan(4);

insert into auth.users(id,email) values('1c000000-0000-0000-0000-00000000000a','owner@ctx.test'),('1c000000-0000-0000-0000-00000000000b','outsider@ctx.test');
insert into public.organizations(id,kind,legal_name,country_code,registration_identifier,business_email,industry,contact_person,authorized_representative,business_purpose,
  terms_accepted_at,terms_version,verification_status,created_by) values('1c000000-0000-0000-0000-0000000000e1','enterprise','Ctx Ltd','SG','CTX-1','o@ctx.test','x','c','r','p',
  now(),'v1','submitted','1c000000-0000-0000-0000-00000000000a');
insert into public.organization_members(organization_id,user_id,role_id,status,created_by) values('1c000000-0000-0000-0000-0000000000e1',
  '1c000000-0000-0000-0000-00000000000a','enterprise_owner','active','1c000000-0000-0000-0000-00000000000a');
select ok(not has_function_privilege('authenticated','public.has_active_resource_assignment(uuid)','EXECUTE')
  and has_function_privilege('egvox_api','public.has_active_resource_assignment(uuid)','EXECUTE'),'Assignment helper is server-only');

create temp table ctx_results(name text primary key, ok boolean, detail text);
grant all on ctx_results to egvox_api;
set local role egvox_api;
do $$
begin
  perform set_config('request.jwt.claims','{"sub":"1c000000-0000-0000-0000-00000000000a","role":"authenticated"}',true);
  begin
    insert into public.user_preferences(user_id,active_organization_id) values('1c000000-0000-0000-0000-00000000000a','1c000000-0000-0000-0000-0000000000e1')
      on conflict(user_id) do update set active_organization_id=excluded.active_organization_id;
    insert into ctx_results values('member_switch',true,null);
  exception when others then insert into ctx_results values('member_switch',false,sqlstate||' '||sqlerrm); end;
  perform set_config('request.jwt.claims','{"sub":"1c000000-0000-0000-0000-00000000000b","role":"authenticated"}',true);
  begin
    insert into public.user_preferences(user_id,active_organization_id) values('1c000000-0000-0000-0000-00000000000b','1c000000-0000-0000-0000-0000000000e1')
      on conflict(user_id) do update set active_organization_id=excluded.active_organization_id;
    insert into ctx_results values('outsider_denied',false,'allowed');
  exception when others then insert into ctx_results values('outsider_denied',sqlstate='42501',sqlstate||' '||sqlerrm); end;
end $$;
reset role;
select ok(coalesce((select ok from ctx_results where name='member_switch'),false),'A member switches the active organization without RLS recursion');
select is((select active_organization_id::text from public.user_preferences where user_id='1c000000-0000-0000-0000-00000000000a'),
  '1c000000-0000-0000-0000-0000000000e1','The active organization is stored');
select ok(coalesce((select ok from ctx_results where name='outsider_denied'),false),'Non-members cannot select the organization');

select * from finish();
rollback;
