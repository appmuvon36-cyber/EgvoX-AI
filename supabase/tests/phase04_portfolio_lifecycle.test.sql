begin;
create extension if not exists pgtap;
select plan(25);

select has_table('public','rights_evidence_documents','private rights evidence vault exists');
select has_table('public','portfolio_lifecycle_jobs','durable lifecycle queue exists');
select has_table('public','portfolio_lifecycle_events','lifecycle audit events exist');
select has_column('public','portfolio_assets','media_kind','portfolio supports image and video kinds');
select has_column('public','portfolio_assets','media_processing_status','media processing lifecycle is persisted');
select has_column('public','portfolio_assets','rights_evidence_document_id','portfolio links a versioned rights document');
select has_column('public','portfolio_assets','preview_expires_at','preview has independent expiry');
select has_column('public','portfolio_assets','scheduled_takedown_at','scheduled takedown is persisted');

select ok((select relrowsecurity from pg_class where oid='public.rights_evidence_documents'::regclass),'rights evidence RLS enabled');
select ok((select relrowsecurity from pg_class where oid='public.portfolio_lifecycle_jobs'::regclass),'worker queue RLS enabled');
select ok((select relrowsecurity from pg_class where oid='public.portfolio_lifecycle_events'::regclass),'lifecycle event RLS enabled');
select ok((select not rolcanlogin and not rolsuper and not rolbypassrls from pg_roles where rolname='egvox_worker'),'worker role is NOLOGIN and cannot bypass RLS');
select ok(exists(select 1 from pg_policies where schemaname='public' and tablename='portfolio_assets' and policyname='portfolio_assets_api_select'),'public portfolio RLS eligibility policy exists');
select ok(exists(select 1 from pg_policies where schemaname='public' and tablename='rights_evidence_documents' and policyname='rights_evidence_api_select'),'evidence access is API-scoped');
select ok(exists(select 1 from pg_policies where schemaname='public' and tablename='portfolio_lifecycle_jobs' and policyname='portfolio_jobs_worker_all'),'worker-only queue policy exists');
select ok(not has_table_privilege('authenticated','public.rights_evidence_documents','SELECT'),'browser-authenticated role cannot query legal evidence');
select ok(not has_table_privilege('anon','public.portfolio_lifecycle_jobs','SELECT'),'anonymous role cannot query worker queue');
select ok(has_table_privilege('egvox_worker','public.portfolio_lifecycle_jobs','SELECT,INSERT,UPDATE'),'worker has scoped queue DML grants');
select ok((select not public from storage.buckets where id='egvox-freelancer-rights-evidence'),'rights evidence bucket is private');
select ok((select file_size_limit=10485760 from storage.buckets where id='egvox-freelancer-rights-evidence'),'rights evidence bucket capped at 10 MiB');
select ok((select file_size_limit=104857600 from storage.buckets where id='egvox-freelancer-portfolio'),'portfolio media size capped at 100 MiB');
select ok(exists(select 1 from pg_indexes where schemaname='public' and indexname='portfolio_assets_evidence_document_unique'),'evidence document cannot be reused across portfolio assets');
select ok(exists(select 1 from pg_constraint where conname='portfolio_lifecycle_job_lease_check'),'queue lease invariant is constrained');
select ok(exists(select 1 from pg_indexes where schemaname='public' and indexname='portfolio_lifecycle_jobs_claim_idx'),'queue claim index exists');
select ok(exists(select 1 from pg_auth_members m join pg_roles r on r.oid=m.roleid join pg_roles u on u.oid=m.member where r.rolname='egvox_worker' and u.rolname='postgres'),'private postgres runtime can assume worker role');

select * from finish();
rollback;
