# Release evidence — hosted Supabase schema, 2026-11-30

Project: Supabase `chbnaxhkklwudynedhki` (PostgreSQL 17, ap-southeast-1). Authorization: the project owner's instruction on
2026-11-30 to migrate the backend fully to the existing Supabase project. Deployment of application services is a separate
step and was deferred by the owner (see `DEPLOYMENT_RAILWAY.md`).

## Pre-checks
- Hosted history before: 4 migrations (`20261128000100`…`20261129000300`); md5 of each recorded statement equals the repository file.
- Hosted data before: 0 `auth.users`, 0 organizations, 0 profiles — no business data at risk.
- Backup: no backup was taken by engineering. Because the database held no business data and the schema is fully reproducible
  from the ordered repository migrations, the recovery risk was limited to schema re-application. This is recorded as an
  engineering assessment, **not** as evidence that backups/PITR exist (AGENTS.md §14); the owner's backup decision remains open.
- Every migration was first applied with the same wrapper on a fresh local PostgreSQL + Supabase shim, followed by the full
  pgTAP suite, and validated by CI on the real Supabase image.

## Method
Each repository file was executed inside one `DO` block (one transaction) together with its row in
`supabase_migrations.schema_migrations` (same version, name and exact file text), so a failure leaves neither schema nor history
changed and the CLI history stays consistent with the repository.

## Applied
| Version | Name | Result |
|---|---|---|
| 20261129000400 | phase03_public_content_cms_inquiries | applied |
| 20261129000500 | phase04_freelancer_network | applied |
| 20261129000600 | phase04_portfolio_media_rights_workers | applied |
| 20261130000100 | phase05_vendor_project_catalog | applied |
| 20261130000200 | phase06_discovery_matching_screening | applied |
| 20261130000300 | phase07_negotiation_work_orders | applied |
| 20261130000400 | phase08_regional_payments_ledger | applied |
| 20261130000500 | phase09_private_media_storage | applied |
| 20261130000600 | browser_role_access_hardening | applied after CI passed on the real Supabase image (`153c5b8`) |
| 20261130000700 | phase10_capture_specification_collection | applied after CI passed (`1086dfc`, `fc9b657`); owner approved the execution prompt |

## Post-checks (hosted, read-only queries)
- 12 recorded migrations; md5 of each recorded statement equals the repository file.
- 75 public tables, all with RLS enabled. Roles `egvox_api`, `egvox_worker`, `egvox_payments`: NOLOGIN, no BYPASSRLS.
- Buckets: `media-raw-private`, `verification-private`, `egvox-freelancer-portfolio`, `egvox-freelancer-rights-evidence` private;
  `egvox-public-content` public (CMS images only, browser writes blocked).
- Payment regions seeded (international/Stripe/USD, indonesia/Midtrans/IDR); no commission policy seeded (business decision).
- Security advisor after Phase 03–09: findings on Phase 01 grants (browser-role table access, rate-limit table default grants,
  four definer helpers callable via RPC) → fixed by `20261130000600`.

## Post-checks after 20261130000600
- 13 recorded migrations; md5 of `20261130000600` equals the repository file.
- 0 privileges for anon/authenticated on public tables/views; 0 public SECURITY DEFINER functions executable by browser roles;
  `egvox_api` keeps `has_permission`; 0 tables without RLS.
- Security advisor: only an INFO notice remains (`identity_rate_limits` has RLS without policies) — intended, the table is
  reachable only through the backend's SECURITY DEFINER rate-limit function.
- Not done (deployment phase): API database login role, Auth SMTP/Site URL/redirect allowlist, application deployment.

## Post-checks after 20261130000700
- 14 recorded migrations; md5 of the recorded `20261130000700` statement = `62e21b1973641f314ca56a31c7b312bf` = repository file.
- 10 Phase 10 tables (`capture_*`, `work_order_capture_bindings`), all with RLS; 0 public tables without RLS overall.
- 0 privileges for anon/authenticated on public tables; 0 SECURITY DEFINER functions executable by browser roles
  (`capture_work_order_party`, `capture_spec_visible` are granted to `egvox_api` only).
- `media_upload_sessions.capture_session_id` present; 15 capture role-permission rows; 9 level-1 taxonomy nodes (approved
  PRD §5.1 taxonomy labels, not business records). No specifications, templates, sessions or other business rows were seeded.
- Security advisor: unchanged — only the intended INFO notice on `identity_rate_limits`.
- Railway at the time of the check: `egvox-api` and `egvox-web` SUCCESS on `fc9b657`, `egvox-clamav` SUCCESS.
