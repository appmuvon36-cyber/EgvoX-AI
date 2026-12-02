-- Phase 17 oversight: server-only read functions gated by platform permissions, audit search with filters and keyset
-- pagination, and operational reports computed from stored records (empty stays zero). Synthetic fixtures in this transaction.
begin;
create extension if not exists pgtap;
select plan(14);

select ok(not has_function_privilege('authenticated','public.audit_search(uuid,text,text,uuid,text,timestamptz,timestamptz,bigint,int)','EXECUTE')
  and not has_function_privilege('anon','public.ops_report(timestamptz,timestamptz)','EXECUTE')
  and not has_function_privilege('authenticated','public.oversight_work_orders(text,text,timestamptz,int)','EXECUTE')
  and has_function_privilege('egvox_api','public.oversight_projects(text,text,text,int)','EXECUTE'),'Oversight reads are server-only');
select ok(not has_table_privilege('authenticated','public.audit_events','SELECT') and not has_table_privilege('anon','public.audit_events','SELECT'),
  'Browser roles cannot read the audit trail');

insert into auth.users(id,email) values('17100000-0000-0000-0000-00000000000a','ops@p17o.test'),('17100000-0000-0000-0000-00000000000b','vendor@p17o.test'),
 ('17100000-0000-0000-0000-00000000000c','comp@p17o.test');
insert into public.user_role_assignments(user_id,role_id,organization_id,status) values('17100000-0000-0000-0000-00000000000a','data_operations',null,'active'),
 ('17100000-0000-0000-0000-00000000000c','compliance_officer',null,'active');
create function pg_temp.as_user(u text,mfa boolean default true) returns void language sql as $$
 select set_config('request.jwt.claims',case when mfa then jsonb_build_object('sub',u,'role','authenticated','aal','aal2',
   'amr',jsonb_build_array(jsonb_build_object('method','totp','timestamp',extract(epoch from now())::bigint::text)))
   else jsonb_build_object('sub',u,'role','authenticated','aal','aal1') end::text,true) $$;

-- Real-record fixtures: an organization verification case and audit events.
insert into public.organizations(id,kind,legal_name,country_code,registration_identifier,business_email,industry,contact_person,authorized_representative,business_purpose,
  terms_accepted_at,terms_version,verification_status,created_by) values('17100000-0000-0000-0000-0000000000e1','vendor','P17O Vendor','SG','R17O','v@p17o.test',
  'data','c','r','p',now(),'v1','submitted','17100000-0000-0000-0000-00000000000b');
insert into public.verification_cases(subject_type,subject_id,case_type,status,submitted_by,submitted_at) values
 ('organization','17100000-0000-0000-0000-0000000000e1','vendor_kyb','submitted','17100000-0000-0000-0000-00000000000b',now()-interval '5 hours');
insert into public.audit_events(actor_user_id,action,target_type,target_id,metadata,request_id) values
 ('17100000-0000-0000-0000-00000000000b','organization.created','organization','17100000-0000-0000-0000-0000000000e1','{}','req-p17o-1'),
 ('17100000-0000-0000-0000-00000000000b','organization.updated','organization','17100000-0000-0000-0000-0000000000e1','{}','req-p17o-2'),
 ('17100000-0000-0000-0000-00000000000a','finance.credit_note.issued','enterprise_invoice',null,'{}','req-p17o-3');

select pg_temp.as_user('17100000-0000-0000-0000-00000000000b');
select ok(public.audit_search(null,null,null,null,null,null,null,null,10) is null and public.ops_report(null,null) is null
  and public.oversight_work_orders(null,null,null,10) is null,'Non-platform users get nothing');
select pg_temp.as_user('17100000-0000-0000-0000-00000000000a',false);
select ok(public.oversight_projects('catalog',null,null,10) is null,'Platform roles without recent MFA get nothing');
select pg_temp.as_user('17100000-0000-0000-0000-00000000000a');
select ok(public.audit_search(null,null,null,null,null,null,null,null,10) is null,'Data operations does not read the audit trail');
select ok(jsonb_typeof(public.oversight_work_orders(null,null,null,10))='array' and jsonb_typeof(public.oversight_projects('official',null,null,10))='array',
  'Operations reads cross-organization Work Orders and projects');
select ok((public.ops_report(null,null)->'verification'->>'backlog')::int>=1 and (public.ops_report(null,null)->'verification'->>'oldest_waiting_hours')::int>=5,
  'Reports count the verification backlog and its age from stored cases');
select ok((public.ops_report(now()-interval '1 day',now())->'qa'->'decisions_in_window')='{}'::jsonb
  and (public.ops_report(now()-interval '1 day',now())->'work_orders'->>'disputes_open')::int>=0,'Empty windows report empty, not estimates');
select throws_ok($$select public.ops_report(now(),now()-interval '1 day')$$,'22023',null,'The report window must be positive');
select throws_ok($$select public.ops_report(now()-interval '400 days',now())$$,'22023',null,'The report window is at most one year');
select pg_temp.as_user('17100000-0000-0000-0000-00000000000c');
select is(jsonb_array_length(public.audit_search(null,'organization.',null,'17100000-0000-0000-0000-0000000000e1',null,null,null,null,10)->'items'),2,
  'Compliance searches the audit trail by action prefix and target');
select is((public.audit_search(null,null,null,null,'req-p17o-3',null,null,null,10)->'items'->0->>'action'),'finance.credit_note.issued','Audit search by request id');
select ok((public.audit_search(null,'organization',null,null,null,null,null,null,1)->>'next_before_id') is not null
  and jsonb_array_length(public.audit_search(null,'organization',null,null,null,null,null,
    (public.audit_search(null,'organization',null,null,null,null,null,null,1)->>'next_before_id')::bigint,1)->'items')=1,'Audit results page by keyset');
select ok(jsonb_array_length(public.audit_search(null,'organization%_',null,null,null,null,null,null,10)->'items')=0,'Wildcards in the action filter are literal');

select * from finish();
rollback;
