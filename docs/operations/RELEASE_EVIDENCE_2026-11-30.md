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
| 20261130000800 | phase11_data_qa_acceptance | applied 2026-12-01 on the owner's explicit release authorization, after CI passed (`d4b9c64`, `db42e30`) |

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

## Post-checks after 20261130000800 (2026-12-01)
- 15 recorded migrations; md5 of the recorded `20261130000800` statement = `4fc9f1be458d79d31e63d63080242b92` = repository file.
- 10 Phase 11 tables, all with RLS; 0 public tables without RLS; 0 browser-role table privileges; 0 SECURITY DEFINER
  functions executable by browser roles.
- `assert_ledger_balanced` is now SECURITY DEFINER (fixes the Phase 08 balance check under caller RLS).
- 20 approved QA reason codes and 12 QA role-permission rows; no business rows seeded.
- Security advisor: unchanged — only the intended INFO notice on `identity_rate_limits`.
- Railway: `egvox-api` and `egvox-web` re-pinned to `e504a48`; both deployments SUCCESS (API health check 200 over IPv4, no worker
  exceptions in logs after startup). Remaining production configuration (SMTP, payment provider
  keys, rate-limit secret, Auth Site URL/redirects) is deferred by the owner to the final deployment phase (AGENTS.md §14).
- No production smoke test or real transaction was run (AGENTS.md §9).

## Post-checks after 20261201000100 (2026-12-01, Phase 12)
- Owner release authorization given in session on 2026-12-01 ("Saya otorisasi, terapkan migrasi Phase 12 dan deploy").
- Payload rehearsed first on a local copy at state 000800: applied, recorded md5 matched, re-run refused by the guard.
- 16 recorded migrations; md5 of the recorded `20261201000100` statement = `280bdc7d6d4ddf3382a3bcb4a98f45a9` = repository file.
- 12 Phase 12 tables (`annotation_*`), all with RLS; 0 browser-role table privileges; 0 `annotation_*` functions executable by
  browser roles. 9 active annotation service types (approved taxonomy); no business rows seeded.
- Security advisor: unchanged — only the intended INFO notice on `identity_rate_limits`.
- Railway: `egvox-api` and `egvox-web` re-pinned to `3de167b`; both deployments SUCCESS; API `/health` 200 after startup and
  the web service serving public content requests. Remaining production configuration stays deferred to the final phase.
- No production smoke test or real transaction was run (AGENTS.md §9).

## Post-checks after 20261202000100 (2026-12-01, Phase 13)
- Owner release authorization given in session on 2026-12-01 ("Ya, lanjutkan implementasi … Rilis Phase 13").
- Payload rehearsed on a local copy at state 20261201000100: applied, recorded md5 matched, re-run refused by the guard.
- 17 recorded migrations; md5 of the recorded `20261202000100` statement = `4df9806aa56050ea5a35895ac72150cb` = repository file.
- 7 Phase 13 tables, all with RLS; 0 public tables without RLS; 0 browser-role table privileges; 0 SECURITY DEFINER functions
  executable by browser roles; 12 delivery role-permission rows; no business rows seeded (0 packages, 0 declarations).
- Security advisor: unchanged — only the intended INFO notice on `identity_rate_limits`.
- Railway: `egvox-api` and `egvox-web` re-pinned to `02d8bb6`; both deployments SUCCESS; API `/health` 200 after startup and
  the web service serving public content requests. This release also ships the localization follow-up (`c1396dd`).
- No production smoke test or real transaction was run (AGENTS.md §9).

## Post-checks after 20261202000200 and 20261203000100 (2026-12-01, defect fix + Phase 14)
- Owner release authorization given in session on 2026-12-01 ("Saya otorisasi, terapkan kedua migrasi dan deploy full").
- Both payloads rehearsed on a local copy at state 20261202000100: applied in order, recorded md5 matched, re-runs refused.
- 19 recorded migrations; recorded md5 `20261202000200` = `c260a746bd4a7ca237e184098a6c3f89`, `20261203000100` = `a5a61fa7b24c29db02d395e7fb4a75ea`
  (both equal the repository files).
- Production defect fixed: `preferences_self` now uses the server-only `has_active_resource_assignment` helper, removing the
  RLS recursion that made organization context switching fail with HTTP 500.
- 6 Phase 14 tables, all with RLS; 0 public tables without RLS; 0 browser-role table privileges; 0 SECURITY DEFINER functions
  executable by browser roles; no business rows seeded (0 enterprise requests).
- Security advisor: unchanged — only the intended INFO notice on `identity_rate_limits`.
- Railway: `egvox-api` and `egvox-web` re-pinned to `ea251e6`; both deployments SUCCESS; API `/health` 200 and public content
  served. `egvox-clamav` (image `clamav/clamav:stable`) unchanged and SUCCESS.
- No production smoke test or real transaction was run (AGENTS.md §9).

## Post-checks after 20261204000100 (2026-12-01, Phase 15)
- Owner release authorization given in session on 2026-12-01 ("otorisasi migrasikan full ke supabase dan deploy full ke railway").
- Payload rehearsed on a local copy at state 20261203000100: applied, recorded md5 matched, re-run refused.
- 20 recorded migrations; recorded md5 `20261204000100` = `63dd4924023b0e40fa9ab1d3da97d3bb` = repository file.
- 5 Phase 15 tables, all with RLS; 0 public tables without RLS; 0 browser-role table privileges; 0 SECURITY DEFINER functions
  executable by browser roles; no business rows seeded (0 Official Projects).
- Security advisor: unchanged — only the intended INFO notice on `identity_rate_limits`.
- Railway: `egvox-api` and `egvox-web` re-pinned to `0c024ce`; both deployments SUCCESS; API `/health` 200. `egvox-clamav`
  (image `clamav/clamav:stable`) unchanged and SUCCESS.
- No production smoke test or real transaction was run (AGENTS.md §9).

## Post-checks after 20261205000100 (2026-12-01, Phase 16 + public API fix)
- Owner release authorization given in session on 2026-12-01 ("Ya, saya otorisasi rilis Phase 16"; confirmed "Lanjut").
- Payload rehearsed on a local copy at state 20261204000100: applied, recorded md5 matched.
- The 84 KB payload was staged in five chunks in a private `egvox_release` schema (each chunk md5-verified against the
  repository lines); the assembled payload md5 was checked inside the migration block before executing atomically. The
  staging schema was dropped afterwards.
- 21 recorded migrations; recorded md5 `20261205000100` = `8331989cb1e7924c52f6a59e015d7a80` = repository file.
- 7 Phase 16 tables, all with RLS; 0 public tables without RLS; 0 browser-role privileges on Phase 16 tables; 0 SECURITY
  DEFINER functions executable by browser roles; invoice settlement executable by `egvox_payments` only (not `egvox_api`).
  No business rows seeded (no operating organization designated yet).
- Security advisor: INFO notices only — `identity_rate_limits` (existing) and `enterprise_invoice_sequences` (new; deny-by-default,
  written only by the definer numbering function), both intended.
- Public API defect: production returned 503 "Public API rate limiting is not configured" for `/public/services` and
  `/public/projects` (seen in API logs at 13:55 UTC) because `INQUIRY_RATE_LIMIT_SECRET` was unset. Fixed in `1d6f1a5`: derived
  domain-separated key from an existing server-only secret (no new secret handled) and per-visitor buckets behind the web BFF.
  Verified locally against all public endpoints without the variable (200).
- Railway: `egvox-api` and `egvox-web` re-pinned to `1d6f1a5` (CI success); both deployments SUCCESS; API `/health` 200 and
  public content served 200 after deploy. Direct production requests from this session are blocked by its network proxy, so the
  post-deploy public catalog response must be confirmed by reloading the site. `egvox-clamav` unchanged.
- Owner follow-up: Super Admin designates the EgvoX operating organization per currency (approved vendor with billing profile).
- No production smoke test or real transaction was run (AGENTS.md §9).

## Post-checks after 20261206000100 (2026-12-01, Phase 17 compliance block)
- Owner release authorization given in session on 2026-12-01 ("Ya, Saya setuju otorisasi Full").
- Payload rehearsed on a local copy at state 20261205000100: applied, recorded md5 matched, re-run refused.
- Staged in four md5-verified chunks in a private `egvox_release` schema; assembled md5 checked inside the migration block before
  atomic execution; staging schema dropped afterwards (0 remaining).
- 22 recorded migrations; recorded md5 `20261206000100` = `4de833806648be1e36c9b513ac202b36` = repository file.
- 8 Phase 17 tables, all with RLS; 0 public tables without RLS; 0 browser-role privileges on Phase 17 tables; 0 SECURITY DEFINER
  functions executable by browser roles. Configuration rows only: 8 retention policies and 3 privacy jurisdictions, all
  `owner_review_required` (no business records seeded).
- Security advisor: INFO notices only — `identity_rate_limits` and `enterprise_invoice_sequences` (both existing, intended).
- Railway: `egvox-api` and `egvox-web` re-pinned to `a4c03c4` (CI success); both deployments SUCCESS. `egvox-clamav` unchanged.
- Public pages reloaded after deploy (external fetch): `/services`, `/id/services` and `/projects` return 200 with honest empty
  states ("No published capability listings yet", "No public projects yet"); no API error.
- Owner follow-up: review and approve retention policies and jurisdiction response windows in the Compliance console (Super
  Admin with MFA). Seeded values are configuration, not legal advice.
- No production smoke test or real transaction was run (AGENTS.md §9).

## Post-checks after 20261207000100, 20261208000100, 20261209000100 (2026-12-02, Phase 17 finance, oversight, landing copy)
- Owner release authorization given in session on 2026-12-02 ("Saya otorisasi full migrasi").
- Rehearsal on a fresh local database at state 20261206000100: both Phase 17 payloads applied, recorded md5 matched, re-run refused,
  0 tables without RLS. Hosted pre-check: 22 migrations, the constraint names replaced by the finance migration present, 0 invoices.
- 20261207000100 staged in five md5-verified chunks, 20261208000100 in two; each assembled payload md5 was checked inside the
  migration block before atomic execution; staging schema dropped.
- Recorded md5: `20261207000100` = `08bf300839da18bf542d75020acddb54`, `20261208000100` = `9814c1ffeb2ac83fdfec4e4630e04bac`,
  `20261209000100` = `4108b2c839ba812c2c6ff03a24aef412` (all equal to the repository files); 25 recorded migrations.
- 0 public tables without RLS; 0 browser-role privileges on the new finance tables or `audit_events`; 0 SECURITY DEFINER functions
  executable by browser roles; credit-note refund results executable by `egvox_payments` only; 0 business rows created.
- 20261209000100 updated only the two seeded, never-edited CMS introduction rows (2 content audit events).
- Security advisor: INFO notices for `identity_rate_limits`, `enterprise_invoice_sequences`, `enterprise_credit_note_sequences`
  (deny-by-default, written only by definer numbering functions) and one WARN: Supabase Auth leaked-password protection disabled —
  a hosted Auth setting deferred to the release gate (AGENTS.md §14); owner action, not changed by this release.
- Railway: `egvox-api` and `egvox-web` pinned to `0244b33` (SUCCESS), then `egvox-web` to `32997df` (landing copy, CI success,
  SUCCESS; `egvox-api` build skipped by Railway because no backend files changed — backend code identical to `0244b33`).
- Production landing page reloaded (external fetch, EN and ID): new hero, CTA "Join as a Freelancer" / "Gabung sebagai Freelancer",
  "Data Annotation" wording; no "human annotation" text in the hero.
- 20261210000100 (platform administration): payload staged and md5-verified on hosted; executed after the owner confirmed on
  2026-12-02 ("Lanjut dan saya setujui full"). See the next section.
- No production smoke test or real transaction was run (AGENTS.md §9).

## Post-checks after 20261210000100 (2026-12-02, Phase 17 platform administration)
- Owner confirmation in session on 2026-12-02 ("Lanjut dan saya setujui full"; leaked-password protection to stay disabled by owner
  decision — recorded as an accepted release-gate deviation, not as a configured control).
- Rehearsed on the local copy (applied, functions present, full pgTAP suite 528 passed). Staged in two md5-verified chunks; assembled
  md5 checked inside the migration block before atomic execution; staging dropped (0 remaining).
- 26 recorded migrations; recorded md5 `20261210000100` = `6d92fb5fe8acba19f334739ca697533d` = repository file.
- 0 public tables without RLS; 0 SECURITY DEFINER functions executable by browser roles; administration functions executable by
  `egvox_api` only (`admin_active_super_admins` not granted); `platform.identity.manage` held by `super_admin` only.
- Security advisor unchanged: three intended INFO notices and the Auth leaked-password WARN (owner decision: stays disabled).
- Production platform roles at release: 0 active Super Admin, 0 active Finance Operator. The console cannot be used until the first
  Super Admin is bootstrapped once with the service-role provisioning function (owner action, see PHASE_17_CLOSURE.md §4).
- Railway: `egvox-api` and `egvox-web` pinned to `09d42a9` (includes `c2123f8` platform administration and `824b6a1` landing calls
  to action; CI success); both deployments SUCCESS, API `/health` 200. Production landing reloaded (ID): new hero and freelancer calls
  to action ("Daftar sebagai Freelancer", Contributor / Data Annotator / QA Specialist) served.
- No production smoke test or real transaction was run (AGENTS.md §9).

## Post-checks after 20261211000100 (2026-12-02, Phase 18 mobile push)
- Owner authorization in session on 2026-12-02 ("Saya otorisasi migrasi dan deploy"); order: migration first, then deploy (the push
  worker requires the new tables).
- Rehearsed on the local copy (applied; pgTAP `phase18_mobile_push` 10 passed). Executed on hosted as one atomic block with the
  payload md5 checked inside the block; re-run refused by the recorded-version guard.
- 27 recorded migrations; recorded md5 `20261211000100` = `adb741c9e736c4f6b6e0ac2bdc64307b` = repository file.
- 0 public tables without RLS; 0 browser-role privileges on `device_push_tokens` / `push_deliveries`; 0 SECURITY DEFINER functions
  executable by browser roles (`register_push_token` / `revoke_push_token` executable by `egvox_api` only); 0 business rows created.
- Security advisor unchanged: three intended INFO notices and the Auth leaked-password WARN (owner decision: stays disabled).
- Railway: `egvox-api` (deployment `64837dc0`) and `egvox-web` (deployment `a0e05c48`) pinned to `9ba5733`; both SUCCESS; API
  startup complete, `/health` 200, no worker errors in startup logs.
- Push delivery stays inactive in practice until the owner creates the EAS project (`extra.eas.projectId`) and, optionally, sets
  `EXPO_PUSH_ACCESS_TOKEN` in Railway; no token is registered yet.
- No production smoke test or real transaction was run (AGENTS.md §9).

## Post-checks after 20261212000100 and deploy 3fe3612 (2026-12-02, Phase 19 + domains)
- Owner authorization in session on 2026-12-02 ("Ya, saya otorisasi full migrasi dan deploy").
- Rehearsed on a fresh local database at state 20261211000100 (applied, re-run refused, 0 tables without RLS). Staged on
  hosted in four md5-verified chunks; assembled md5 checked inside the migration block before atomic execution; staging
  dropped. Recorded md5 `20261212000100` = `5e8ae209a4890c21eb7ada8851fa7304` = repository file; 28 recorded migrations.
- 0 public tables without RLS; 0 browser-role privileges on the five configuration tables; 0 SECURITY DEFINER functions
  executable by browser roles; seeds present (2 countries, 4 provider capabilities, 2 locales, 1 delivery rule);
  `members_create_owner` no longer reads `profiles` (onboarding recursion fixed).
- Super Admin bootstrap: `provision_platform_role(f7d14006-…, 'super_admin', …)` executed with service-role claims on owner
  instruction; assignment active; `platform.role_provisioned` audit event recorded. No MFA factor yet (owner enrolls in the
  console's Security & MFA settings).
- Railway: `egvox-api` (deployment `eb100575`) and `egvox-web` (`d0226608`) pinned to `3fe3612` (CI run 46921728971 green);
  both SUCCESS; API startup complete and `/health` 200; public landing page reloaded externally: no `/admin` or `/ops`
  links, `og:url` = `https://egvox.com`; internal PRD copies no longer served.
- Custom domains attached: `egvox.com` → egvox-web, `api.egvox.com` → egvox-api (awaiting owner DNS records).
  `adm.egvox.com` refused by the Railway plan limit (one custom domain per service); `ADMIN_HOST` deliberately left unset
  so the Super Admin console stays reachable at `/admin` until that domain can be attached.
- Variables: web `PUBLIC_SITE_URL`, `NEXT_PUBLIC_SITE_URL`, `APP_ORIGINS`; API `PUBLIC_WEB_URL`, `CORS_ORIGINS`
  (railway domain kept in the allow-lists until DNS verifies).
- No production smoke test or real transaction was run (AGENTS.md §9).

## Post-checks after deploy 1184b40 (2026-12-02, Phase 20 hardening + internal console service)
- Owner instruction in session on 2026-12-02 (DNS for egvox.com / api.egvox.com in place; create a dedicated Railway service
  for Super Admin and Data Operations). No database migration in this release.
- Custom domains: `egvox.com` (egvox-web), `api.egvox.com` (egvox-api), `adm.egvox.com` (new service `egvox-admin`) all
  verified with valid certificates.
- `egvox-admin` created from the same repository/Dockerfile; Supabase URL/anon key and API URL as Railway references to
  `egvox-web`; `INTERNAL_CONSOLE_ONLY=true`, `ADMIN_HOST=adm.egvox.com`, healthcheck `/login`.
- Origins tightened: web `APP_ORIGINS=https://egvox.com`, `ADMIN_HOST=adm.egvox.com`; API
  `CORS_ORIGINS=["https://egvox.com","https://adm.egvox.com"]` (Railway domains removed).
- CI run 46928180875 on `1184b40` green; deployments SUCCESS: egvox-admin `aed0227b`, egvox-api `8b3253fb` (startup complete,
  `/health` 200), egvox-web `1d7184a8`.
- External checks: `https://egvox.com/admin` → `https://adm.egvox.com/login?next=/admin` (robots `noindex, nofollow`);
  `https://adm.egvox.com/` → sign-in; `https://api.egvox.com/api/v1/global/countries/ID` → 200 JSON.
- Hosted database audit (read-only): 0 tables without RLS, 0 RLS tables without policies (documented exceptions), 0 SECURITY
  DEFINER functions without pinned search_path or executable by browser roles, 0 browser table grants, 0 PUBLIC policies,
  application roles without superuser/BYPASSRLS/CREATEROLE.
- No production smoke test or real transaction was run (AGENTS.md §9).

## Release 2026-12-02 — onboarding fix, ISO countries, activity taxonomy (commit 018184e)

**Authorization.** The owner asked to apply and fully integrate this on egvox.com and /id ("terapkan dan integrasikan full"),
building on the earlier standing authorization for migrations and deploys. The change also fixes a production defect: the
freelancer onboarding endpoint returned HTTP 500.

**CI.** Run 46946114189 on 018184e succeeded.

**Hosted migration `20261213000100_onboarding_capabilities_taxonomy`.**
- Staged in 2 chunks. Each chunk md5 and the total md5 (`93877a5d2bf2b3a0c3382eb1bde079e8`) matched the file.
- Executed once and recorded in `supabase_migrations.schema_migrations`. The staging schema was dropped.
- Post-checks:
  - 23 active level-1 domains and 119 active level-2 activities.
  - 0 sensitive nodes active.
  - `egvox_api` holds UPDATE on `profiles.onboarding_completed_at`.
  - `freelancer_onboarding_profiles` exists with RLS on.
  - `enterprise_inquiries.specification` exists.

**Railway.** egvox-api, egvox-web and egvox-admin were pinned to 018184e. All three deployments reached SUCCESS
(02580ca1, 4669dfe5, 1e2e74a5).

**Production checks (read-only, no data written).**

| Check | Result |
|---|---|
| `GET api.egvox.com/api/v1/global/activity-taxonomy` | 200 |
| `GET egvox.com/api/v1/global/activity-taxonomy` (BFF, public) | 200 |
| `/enterprise/partnership` and `/id/enterprise/partnership` | 249 countries, 23 data domains, specification chips rendered, 0 page errors |
| `/id/onboarding/freelancer` without a session | 307 to sign-in, as expected |
| `adm.egvox.com/login` | 200 |

**Not verified.** No onboarding or inquiry was submitted in production, because the no-real-transaction rule applies. The
submit path is covered locally by e2e R21: onboarding succeeds and the taxonomy, ISO and device validations hold.

## Release 2026-12-02 (2): marketplace search, capability profile, SEO/GEO, Cloudflare hardening

- Authorization: owner message of 2026-12-02 ("Saya otorisasi, lanjutkan") covering this batch's migration and deploy.
- Commits: `d68952f` (marketplace search filters, capability profile view/edit, migration 20261214000100) and
  `06090650f83919927ccef3843c9f3e9ad6163350` (SEO/GEO).
- CI run 46996685234 on `0609065`: success (lint/typecheck/build, FastAPI + isolated migration checks, Expo bundles,
  Semgrep, Trivy, Gitleaks).
- Local checks: pytest 265 passed; ruff F clean; validate_migration 30 files; pgTAP 29 files / 590 tests PASS;
  isolated e2e 558/558 (7 new S22 search-filter checks); `next build` OK; Expo `tsc` clean; Playwright on 8 public pages
  0 page errors.
- Hosted migration `20261214000100_capability_profile_moderator_read` (md5 `4ebd8f41b06a5255e3536d347739af38`) applied
  in one guarded DO block (md5 check, refuse-if-recorded, recorded in `supabase_migrations.schema_migrations`).
  Post-check: policy `freelancer_onboarding_profiles_review` = `verification.review OR freelancer.moderation.read`.
- Railway deployments pinned to `0609065`: egvox-api `7b4fb2fe` SUCCESS, egvox-web `5a0837a5` SUCCESS,
  egvox-admin `6258256a` SUCCESS.
- Cloudflare (zone egvox.com): dynamic redirect `www.egvox.com/*` → `https://egvox.com/<path>` 301 (query preserved);
  SSL mode Full (strict) after confirming valid Railway certificates; Always Use HTTPS on; minimum TLS 1.2; Early Hints on.
- Production read-only checks: `/`, `/id`, `/marketplace/services`, `/id/marketplace/projects`,
  `/categories/retail-store-operations` → 200 with correct `lang`, self canonical, hreflang en/id/x-default,
  `index, follow`; `/login` noindex; `/categories/retail` 308 → taxonomy slug; `/opengraph-image` 200 image/png;
  `robots.txt` 86 disallow lines; `sitemap.xml` 62 URLs; `llms.txt` 200; API `public/projects?country=ID&open_only=true`
  200, `country=IDN` 422, `public/services?activity_domain=agriculture` 200; `www` 301; `adm.egvox.com/login` 200;
  `api.egvox.com/health` 200. No writes, logins or transactions were performed.
- UNVERIFIED / owner: Supabase Auth Site URL must be `https://egvox.com` (no MCP access to auth config); Search Console /
  Bing Webmaster sitemap submission.

## Release 2026-12-03: Phase 21 integration (configuration left to the owner)

- Authorization: owner message of 2026-12-03 ("Integrasikan full dahulu phase 21"), covering migration and deploy.
- DNS (owner-approved): removed the duplicate `_dmarc` record `p=reject` (the Resend record `p=quarantine; rua=…` remains,
  single DMARC policy) and the malformed `www.egvox.com` TXT `"_railway-verify.www"`. Google Search Console domain
  verified by the owner. Resend API key "Onboarding" removed (owner-approved; `egvox-smtp` untouched).
- Monitoring: `.github/workflows/uptime.yml` (commit `818b3f4`); manual runs succeeded. Cloudflare Health Checks are
  unavailable on the Free plan (API: "health checks disabled for zone"); Railway monitors require Pro.
- Commits: `f158692` (release readiness + credential verification, migration 20261215000100), `ef087ec` (legal pages,
  EAS env wiring, owner checklist). CI run 47003596252: success.
- Local checks: pytest 265 passed; ruff F clean; validate_migration 31 files; pgTAP 30 files / 597 tests PASS;
  isolated e2e 565/565 (7 new release-readiness checks, incl. "no secret values in the response"); `next build` OK;
  Expo `tsc` clean; local render of `/legal*` (EN/ID, noindex when unpublished, 404 for unknown slug).
- Hosted migration `20261215000100_phase21_release_readiness` (md5 `048d1d714b788cebd1940313d0ab4cec`) applied in one
  guarded DO block; post-check: both functions SECURITY DEFINER, `anon` cannot execute, `egvox_api` can.
- Railway deployments pinned to `ef087ec4831eb14cff80c847cdfcca02236aa48e`: egvox-api `a4cd7b41`, egvox-web `a22dfb6d`,
  egvox-admin `261208ec` — all SUCCESS.
- Production read-only checks: `/legal` and `/id/legal` 200 (index) with "not yet published" state; `/legal/privacy`
  and `/id/legal/freelancer-terms` 200 `noindex`; footer links to `/legal`; `POST /admin/system/payment-credentials/verify`
  and `GET /admin/system/configuration` without a session → 401; API health, admin login, home → 200; uptime run success.
  No credential check was executed in production (no provider keys are configured yet).
- Remaining (owner configuration): see `docs/operations/PHASE_21_OWNER_CONFIGURATION.md`.

## Release 2026-12-03 (2): persona dashboards, payout workflow, Super Admin master data

- Authorization: owner message of 2026-12-03 (dashboard UI without "Phase" text, KPI/charts per persona, master data CRUD,
  payout/withdraw workflow), released under the standing "full migration, deploy and integrate" practice.
- Commits on `main`: `fe8512f` (remove Phase labels), `9b8d35d` (payout workflow, migration 20261216000100),
  `cab30d9` (persona dashboards, migration 20261216000200), `9f87b16` (master data hub, migration 20261216000300).
  CI for `9f87b16`: all 6 jobs success (lint/typecheck/build, FastAPI + isolated migration checks, Expo bundles, Semgrep,
  Gitleaks, Trivy).
- Local checks (2026-12-03): pytest 265 passed; ruff F clean; validate_migration 34 files; pgTAP 33 files / 634 tests PASS
  (new: `payout_workflow` 18, `dashboard_analytics` 9, `master_data_admin` 10); isolated e2e 619/619 (W22 payout,
  D22 dashboards, M22 master data); `next build` OK; Expo `tsc` clean. Local render: freelancer and vendor dashboards
  (light and dark) show KPIs, monthly charts with table view, progress breakdowns and transactions from e2e records; no
  "Phase" text. Not rendered in a browser: the internal console views (Super Admin dashboard, master data, payout
  queue), because console login needs hosted Supabase Auth. Covered by typecheck, lint, build and API e2e only.
- Hosted migrations applied in guarded DO blocks (md5 checked, version not yet recorded, then recorded):
  `20261216000100_payout_workflow` (`bb07b8ccfb53b64a046babf9143952d0`), `20261216000200_dashboard_analytics`
  (`ebbf69c9edd222d576703dc860091a44`), `20261216000300_master_data_admin` (`15871a58ec7c4885190ef2ccb3ff55d2`).
  Pre-check: 0 payouts and 0 payout accounts in production. Post-check: 6 functions present; `authenticated` cannot
  execute `dashboard_analytics`; `anon` cannot execute `master_data_usage`; `egvox_api` cannot execute
  `payout_provider_reversed` (payments role only); `payout_policies` has RLS on and 0 rows (not seeded, owner decision);
  9 guard/audit triggers present. Security advisors unchanged (3 INFO tables with service-only access; leaked-password
  protection disabled by owner decision).
- Railway deployments pinned to `9f87b16f4a7be3699c223993b4cf4b9d75bcc82c`: egvox-api `c5f95b4d`, egvox-web `57c11f43`,
  egvox-admin `3cb3a832` — all SUCCESS.
- Production read-only checks: without a session, `GET /dashboard/analytics`, `GET /admin/master-data/summary`,
  `DELETE /admin/qa/reason-codes/{code}`, `GET /admin/payouts`, `PUT /admin/payout-policies/{region}` and
  `GET /payments/indonesia/payouts/eligibility` all return 401; API health 200; egvox.com, /id 200; adm.egvox.com redirects to its login page. No payout, policy or master data write was
  executed in production.
- Owner configuration added: checklist item 15 (payout policy) in `PHASE_21_OWNER_CONFIGURATION.md`. Workflow:
  `docs/workflows/PAYOUT_WITHDRAWAL_WORKFLOW.md`.

## Hotfix 2026-12-03: MFA factor list (commit 5f8a3cc)

- Symptom reported by the owner: the console showed "MFA belum aktif" and enrolling again failed with
  `A factor with the friendly name "EgvoX authenticator 2026-12-03" for this user already exists`.
- Cause: the BFF `GET /api/auth/mfa-list` called `GET /auth/v1/factors`, which Supabase Auth does not provide, so the
  factor list was always empty. A read-only check showed the Super Admin's TOTP factor was `verified` since
  2026-12-03 00:27 UTC. Side effect: console login skipped the MFA code step and opened restricted mode.
- Fix: read factors from `GET /auth/v1/user`. Enrollment now removes abandoned unverified factors and uses a unique name.
- Checks: tsc, eslint and `next build` OK; CI all 6 jobs success. Railway egvox-web `09a8ef64` and egvox-admin `d4c0996e`
  pinned to `5f8a3cc564e62174e7856ddcfb67cc6707abe66a`, both SUCCESS; `GET /api/auth/mfa-list` without a session → 401.
  No MFA factor was changed in production.

## Security and bug audit 2026-12-03 (commits c6396eb, dd5eb72)

Scope: production read-only probes, Supabase advisors and logs, Railway logs and HTTP metrics, code review of the public
API surface, BFF proxy, auth cookies, JWT verification, webhooks, client bundles. No production data was written except
the reviewed migration below; no real transaction or user test was run.

Checked and found in order:
- Database: every `public` table has RLS; `anon`/`authenticated` have no table grants in `public`; no client-executable
  SECURITY DEFINER function; the only view (`ledger_account_balances`) is `security_invoker`. `pg_graphql` is not
  installed (no GraphQL surface). Storage: RLS on all storage tables, no permissive client policies, private buckets
  private, `egvox-public-content` public with 0 objects.
- API: 430 routes; only 19 are unauthenticated (health, published content, public catalogs, global config, payment
  regions, signed provider webhooks). Production responses of the public catalogs/config expose no price, email or
  phone. Without a session, admin routes return 401 at the API and at the BFF. CORS does not grant foreign origins;
  BFF login from a foreign origin → 403. Scanner traffic (`.env`, `.git`, `phpinfo`, credential files) → 404 only.
- Headers on egvox.com, adm.egvox.com, api.egvox.com: CSP, HSTS preload, X-Frame-Options DENY, nosniff,
  Referrer-Policy, Permissions-Policy. Auth cookies httpOnly + secure + SameSite=Lax, CSRF double-submit on writes.
- Client bundles (14 production JS chunks) and Expo/web source: no service-role key, provider secret or database URL.
- Logs: no Postgres ERROR/FATAL in 24 h; API 5xx: 0 in 72 h. The earlier `profiles` permission error (2026-12-02
  18:10) predates its fix (018184e, 18:39). Auth `GET /factors` 405s predate the MFA hotfix.

Fixed:
1. Bug — web logged `useAppState must be used inside AppStateProvider` (2026-12-03 03:55, 04:50): Next.js rendered the
   404 boundary outside the root layout. `app/not-found.tsx` now takes the locale from the URL. Local check: `/x`,
   `/id/x`, malformed `/%c0%ae` → 404 with the right language, no server error.
2. Exposure — `api.egvox.com/api/v1/openapi.json` and `/api/v1/docs` served the full API contract publicly. Now off
   unless `API_DOCS_ENABLED=true`; contract export via `backend/scripts/export_openapi.py`; test added.
3. Hardening — eight trigger functions in `public` still had PostgreSQL's default PUBLIC EXECUTE. Migration
   `20261216000400_revoke_client_function_execute` (`66096df235dec0ca34bb47629bee6129`) applied in a guarded DO block;
   post-check: 0 public functions executable by `anon`/`authenticated`; pgTAP test added.

Checks run: pgTAP 34 files / 636 tests PASS; API e2e 619/619; pytest 267 passed; ruff F clean; static migration
validation 35 files; tsc, eslint, `next build` OK; CI on dd5eb72: all 6 jobs success (Gitleaks, Semgrep, Trivy, lint/
typecheck/build, Expo bundles, FastAPI + migration checks). Railway pinned to `dd5eb72a1b9d4cb77704b8c8fb0fc5cb7145558a`:
egvox-api `ba2ce4b7`, egvox-web `c1b465b6`, egvox-admin `2345f820` — all SUCCESS. Post-deploy: egvox.com, /id 200;
unknown pages 404; API docs/openapi 404; `/admin/payouts` 401; `mfa-list` 401.

Not done / open:
- The Claude Security multi-agent scan could not run (Workflow tool unavailable in this session); review was manual.
- Supabase performance advisors: 191 RLS policies re-evaluate `auth.*()` per row, 290 unindexed foreign keys,
  83 unused indexes, 33 multiple permissive policies. No security impact; worth a dedicated performance pass before
  traffic grows.
- Leaked-password protection remains disabled (owner decision). Hosted Auth settings (signup, password policy, session
  lifetime) were not readable from here and stay UNVERIFIED per AGENTS.md §14.

## Hotfix 2026-12-03: freelancer dashboard "no access" (commit 30e4c22)

Symptom: the freelancer workspace analytics panel showed "Anda tidak memiliki akses ke dasbor ini" (403).
Root cause: `dashboard_analytics('freelancer')` required a `freelancer_profiles` row, which exists only after the public
freelancer profile is saved. A freelancer with an active global freelancer role and completed onboarding but no saved
profile was refused.

Fix: migration `20261216000500_freelancer_dashboard_access.sql` accepts an active global freelancer persona role
(`freelancer_contributor`, `freelancer_annotator`, `freelancer_qa_specialist`) or an existing freelancer profile. The scope
still reads only the caller's own rows; no other scope changed. EXECUTE stays revoked from public/anon/authenticated and
granted only to `egvox_api`.

Checks run (2026-12-03):
- Local: pgTAP 34 files / 637 PASS (new test: role holder without profile reads own dashboard; vendor without role or
  profile still 42501); e2e 619/619; `validate_migration.py` 36 files OK.
- CI on 30e4c22: Semgrep, Gitleaks, Trivy, lint/typecheck/build, Expo bundles success; FastAPI/migration job see GitHub.
- Hosted release: payload md5 `fe28c6fd5983eb4cc07fe39cd080be22` matched; version `20261216000500` recorded; function
  source contains the new check; `authenticated`/`anon` EXECUTE false, `egvox_api` true.
- Hosted read-only simulation inside a rolled-back transaction as the affected freelancer (role `egvox_api`, JWT claims):
  scope `freelancer` returned without error.
- No application code changed, so the Railway services were not redeployed.

## SEO / GEO performance pass 2026-12-03 (commit 6940a29)

Audit tools: Lighthouse 12 (mobile, headless Chromium), Playwright DOM inspection, curl against production public pages.

Findings before the change:
- Page metadata (description, canonical, hreflang, OG) was streamed into `<body>`; Lighthouse reported "no meta
  description" (SEO 92) and crawlers outside the Next.js bot list could miss it.
- `/id/*` server HTML rendered English body content (client locale snapshot defaulted to `en` on the server); only the
  metadata was Indonesian. Crawlers that do not execute JavaScript saw English duplicates on Indonesian URLs.
- Landing illustrations were 0.84–0.95 MB JPEGs without responsive sizes or lazy loading (`/id` LCP 11.0 s).
- `llms.txt` was a build-time snapshot with "Category list is temporarily unavailable".
- CSP blocked the Cloudflare Web Analytics beacon injected at the edge (console errors).
- Two inquiry selects and the country select had no associated label.

Changes: `htmlLimitedBots: /.*/`; root layout passes the URL locale to `AppStateProvider`; home page server-renders
published CMS FAQ and emits FAQPage JSON-LD from those records only; catalogs emit CollectionPage + BreadcrumbList;
`llms.txt` is per request and lists published resources/FAQ; WebP 480/960/1376 variants plus recompressed JPEG fallback,
intrinsic size, lazy loading, hero `fetchpriority=high`; CSP allows `static.cloudflareinsights.com` (script) and
`cloudflareinsights.com` (connect); image cache 30 days; select labels.

Checks run: `tsc --noEmit`, `eslint --quiet`, `next build` OK; local standalone server confirmed metadata in `<head>`,
Indonesian SSR on `/id`, JSON-LD types. CI on 6940a29: all 6 jobs success. Railway web `24090690` and admin `fce467c7`
SUCCESS pinned to `6940a290f2cc04035e127716bf3a85215f0b025b`.

Lighthouse after deploy (mobile):

| URL | Performance | Accessibility | Best practices | SEO | LCP |
|---|---|---|---|---|---|
| / | 90 | 96 | 96 | 100 | 2.6 s |
| /id | 99 | 96 | 96 | 100 | 1.4 s |
| /marketplace/services | 99 | 96 | 96 | 100 | 1.1 s |
| /id/marketplace/projects | 98 | 96 | 96 | 100 | 0.9 s |

Open items: colour contrast of the brand accent colours (#FC840E, #027F86 on light backgrounds) is below WCAG AA on small
text; changing them alters the approved visual language, so it needs an owner/design decision. The remaining console
error in the audit is this container's proxy refusing the Cloudflare beacon host, not a site error. Search Console and
Bing Webmaster verification/sitemap submission are owner actions and are UNVERIFIED.

### Follow-up 2026-12-03: robots.txt blocked public read APIs for Googlebot rendering (commit ad8d94c)

Google Search Console URL inspection of `/id` reported 3/26 resources "blocked by robots.txt":
`/api/v1/content?content_type=faq`, `/api/v1/content?content_type=landing_section`, `/api/v1/global/activity-taxonomy`.
Cause: `Disallow: /api/` also covered unauthenticated read endpoints used while rendering. Route enumeration confirmed
every route under `/api/v1/content`, `/api/v1/global/` and `/api/v1/public/` uses `public_db_connection` (published data
only; admin routes live under `/api/v1/admin/...`). robots.txt now allows those three prefixes; all other `/api/` paths
remain disallowed; `/api/*` responses send `X-Robots-Tag: noindex, nofollow`. CI 6/6 success; Railway web `fa7475e0` and
admin `de3b6a68` SUCCESS pinned to `ad8d94c47bfbf4098b3fa173fd8c8f5d0ba85dc9`; live robots.txt and header verified.

### Release 2026-12-04: Super Admin user and organization directory with reminders (commit 74c9627)

Scope: Master Data gains "Users" and "Organizations (vendor & enterprise)" tabs. Super Admin can list users with email,
email confirmation, personas, account status and completeness gaps (onboarding, freelancer profile, recruitment catalog
listing, organization verification, project listing); filter by gap/persona/status; edit contact fields with a reason
(audited); suspend/reactivate through the existing access endpoint; and send structured reminders. Organizations show
members (email), projects, verification cases and audited contact edits; KYB legal identity (legal name, registration
identifier, country) stays read-only. Reminders are fixed EN/ID templates delivered as system notifications (no
free-form messaging), limited to one per user and kind per 24 hours, plus a best-effort email whose outcome
(sent/failed/skipped) is recorded. No account creation or hard delete: users self-register; removal goes through
suspension or the privacy (DSR) erasure workflow. All functions require `platform.identity.manage` with a recent TOTP
session (enforced in `has_permission`).

Checks run (local): pgTAP 35 files / 656 tests PASS (new `admin_user_org_directory.test.sql`, 19 tests); e2e 619/619;
backend pytest 272 passed; ruff F OK; validate_migration OK; `tsc --noEmit`, `eslint --quiet`, `next build` OK.
CI on `74c96272f244e8c789af95246be7fe05c600f3cd`: all 6 jobs success.

Hosted migration `20261217000100_admin_user_org_directory` applied via md5-guarded release block (digest
`f18db8462978b2edbd19aa4ffee0ac7e`). Post-checks: version recorded; 10 functions present; `authenticated`/`anon` cannot
execute directory or reminder functions; `egvox_api` can execute the public functions but not the internal helpers;
`admin_reminders` has RLS enabled, no client grants and one select policy for `egvox_api`.

Railway pinned to `74c96272f244e8c789af95246be7fe05c600f3cd`: api `eabac980`, web `c1125207`, admin `708a4989` SUCCESS.
Read-only probe: `/api/v1/admin/directory/users`, `/organizations` and the reminder POST return 401 without a session.

Unverified: reminder email delivery depends on hosted SMTP configuration (deployment-only item, AGENTS.md §14); until it
is configured the email outcome is recorded as failed/skipped while the in-app notification is still created. The
authenticated directory view was not exercised against production (no real-user testing).

Follow-up 2026-12-04 (SMTP check, read-only, no secret values read): `egvox-api` has `SMTP_HOST`, `SMTP_PORT`,
`SMTP_USERNAME`, `SMTP_PASSWORD`, `SMTP_FROM`, `SMTP_USE_SSL` and `SMTP_USE_STARTTLS` set (names only, via service
description); the service passes startup validation (fail-closed SMTP transport check) and is healthy. Resend sender
domain `egvox.com` is verified with sending enabled, and Supabase Auth confirmation emails show status delivered.
No API-originated email (invitation or reminder) has been attempted yet, so end-to-end delivery from the API remains
UNVERIFIED until the first real reminder/invitation; its outcome will be recorded in `admin_reminders` /
`organization_invitation_deliveries`.

### Fix 2026-12-04: verification upload, signed-in navbar, disabled controls (commit e4fa76a)

Owner report (mobile): the "Upload document" button on `/id/account/verification` could not be tapped, and the navbar
still offered "Sign in"/"Join" after signing in. Causes: the upload button was disabled until a file was chosen but had
no disabled styling, and the native file input rendered as plain text; `SiteHeader` never checked the session.
Changes: visible file-picker control with the chosen file name, the only open case preselected, only draft/submitted
cases listed (the states the API accepts), a hint explaining why the button is disabled, progress state; `SiteHeader`
reads `/api/auth/session` (one refresh attempt when a session cookie exists) and shows "My Workspace"/"Sign out" when
signed in; global base styles make every disabled button look disabled and give native file pickers a visible button.
Button audit: 150 web/admin files scanned; no `href="#"` dead links; buttons without handlers were false positives
(handlers after an arrow function); shared button classes already style the disabled state, and the global rule covers
the remaining inline-styled disabled buttons.
Checks: `tsc --noEmit`, `eslint --quiet`, `next build` OK; CI 6/6 success; Railway web `31521678` and admin `f8d85579`
SUCCESS pinned to `e4fa76a9dc205d27241d6dac36ee037643a730f7`. Not verified with a signed-in production session (no
real-user testing); the owner is asked to re-check on the device that reported the issue.

### Fix 2026-12-04: reminder email failed (commit 9b6cb1e)

First production reminder recorded `failed / provider_delivery_failed`. Railway DNS logs at the send time show the API
resolving `smtp_resend.com` (underscore; NXDOMAIN) — the `SMTP_HOST` value has a typo; Resend's host is
`smtp.resend.com`. Railway documentation also states outbound SMTP is only available on the Pro plan and above.
Change: delivery uses the Resend HTTPS API (port 443) when `RESEND_API_KEY` is set, or when Resend SMTP credentials are
configured (`SMTP_USERNAME=resend`, password = Resend API key); otherwise SMTP. Failure codes are now
`provider_unreachable` / `provider_auth_failed` / `provider_rejected_message` / `provider_delivery_failed`; provider
responses are never stored. Release readiness reports either transport.
Checks: backend pytest 280 passed (new `test_email_transport.py`), ruff F OK; CI 6/6 success; Railway api `01363a45`
SUCCESS pinned to `9b6cb1eef36d33beeccdf4688efe064860462cad`. Owner action: correct `SMTP_HOST` and, unless
`SMTP_USERNAME` is `resend`, set `RESEND_API_KEY`; then send one reminder and check its recorded email status.
End-to-end delivery from the API remains UNVERIFIED until then.

### Release 2026-12-04: Official EgvoX recruitment email (commit cabd822, migration 20261218000100)

Scope: Super Admin / platform project manager recruits through "Official EgvoX" (EgvoX's internal recruiter for enterprise
Official Projects, Phase 15 flow: signed enterprise contract → Official Project → work package → invite eligible
freelancer). Each invitation, withdrawal/release and freelancer accept/decline now creates a localized (EN/ID by the
recipient's language) in-app notification and sends an email through the configured transport (Resend HTTPS API or SMTP).
Every email attempt is recorded in `official_recruitment_emails` (sent / failed / skipped + short code; no provider
responses, no message content). Consoles: Super Admin module "Official EgvoX Recruitment" and Master Data tab
"Official EgvoX recruitment"; per-allocation email status; freelancer view "Official EgvoX — recruitment offers"
(`/workspace?tab=offers`, linked from the email). Acceptance stays a non-binding capacity confirmation (Phase 15);
the funded binding engagement remains a separate step.
Migration: table with RLS (read only with `official_project.manage`), no browser grants, no direct API writes; two
SECURITY DEFINER helpers revoked from public/anon/authenticated and granted only to `egvox_api`.
Checks: pgTAP 36 files / 667 tests PASS (new `official_recruitment_email.test.sql`, 11); e2e 619/619; backend pytest 283
passed (new `test_official_recruitment_email.py`), ruff F OK, migration static validation OK (38 files); `tsc`, `eslint`,
`next build` OK; CI 6/6 success on `cabd82258e53fb1de2dab80444cd044fe20e239c`.
Hosted release: md5-guarded payload (`2e24400f517ee07a4ddad2d869ff8fde`) validated on a fresh local database (applied, re-run
refused by the version guard), then applied via SQL; post-check: version recorded, RLS on, `authenticated`/`anon` have no
table or function access, `egvox_api` can execute. Railway api `a6a7b6f3`, web `1f8716d2`, admin `4f3019ff` SUCCESS pinned to the full SHA above.
Not verified: email delivery end to end (depends on the owner correcting `SMTP_HOST` / setting `RESEND_API_KEY`); no
real-user invitation was sent (no real-user testing).

## Freelancer referral program (ADR-0004), released 2026-12-04

- Commits: `804f5060668e4d21d0b6b11b30b812bc2a2dcf54` (feature) and `023922fba2b36f834f06d9b95fa875a1910d1f38` (migration header cites ADR-0004). CI 6/6 success on both.
- Local checks at `804f506`: `tsc --noEmit` passed, `eslint --quiet` passed, `next build` passed; pgTAP 37 files / 689 tests PASS (referral file 22/22); e2e 619/619; pytest 287 passed; ruff F clean; static migration check 39 files passed.
- Hosted migration `20261219000100_freelancer_referral_program`: applied through the md5-guarded release block (digest `0e6117fbde2a6bb6733306f1ff4f5c4f`). Before that it was validated on a fresh local database, where a re-run was refused ("version already recorded").
- Post-checks (read-only): version recorded; 6 referral tables with RLS; 0 programs and 0 codes (nothing seeded); acceptance trigger present; `anon`/`authenticated` have no execute or select access; `egvox_api` can execute the public functions but not `_referral_evaluate`. Security advisors: no new findings (only the pre-existing INFO items and the owner-accepted leaked-password setting).
- Railway deployments pinned to `023922f…`, all SUCCESS: api `f459aa74-eb21-41d7-a4fd-6ac0eafd95a2`, web `ff26a01d-ec38-4fc8-ae89-9a7f7f918240`, admin `fc88ea12-a465-4a26-8aa9-c15ba3489d2c`.
- Read-only probes: `GET /api/v1/freelancer/referral` without a session returns 401; `POST /api/v1/admin/referral-programs` without a session returns 401; `/register?ref=…` returns 200.
- Not verified: no real referral, bonus posting or payout was exercised in production (AGENTS.md §9). The program stays inactive until the owner creates and activates one (Super Admin with MFA). Expo screens are a documented follow-up.

## Referral revision 1: one global USD program, activated (2026-12-04)

- Owner decisions (2026-12-04): Indonesian freelancers earn the same USD bonuses as everyone else (Atlas Capture parity), and the program is activated now. Recorded in ADR-0004 revision 1.
- Commit `436d0fc4a0944f7c87ad19345fb7d221c6576831`, CI 6/6 success. Local checks: tsc and eslint passed, next build compiled; pgTAP 37 files / 689 tests PASS; e2e 619/619; pytest 287 passed; ruff F clean; static migration check 40 files passed.
- Hosted migration `20261220000100_referral_global_usd` applied through the md5-guarded block (digest `df69246e39324e21b8a22800bee57802`). Before that it was validated locally, where a re-run was refused.
- Program activated on owner instruction: id `ee2b2a94-40cf-4e10-a9d1-423cb24d7ab7`, region international, USD, 30-day code window. Milestones: 60 / 1,200 / 3,000 approved minutes, USD 10 / 50 / 100 to the referrer and to the referred freelancer. Recorded under the Super Admin profile, with an `audit_events` entry naming the owner instruction. Terms summary is empty until the owner provides text.
- Railway deployments pinned to `436d0fc…`, all SUCCESS: api `cdaa7a18-f68b-422a-a05c-f7c0c35b772f`, web `7583df40-b72d-4e7a-9891-5f5152c62a00`, admin `7a3f1539-fc22-4d35-b483-51b1506c77c5`.
- Email transport re-check (read-only): api service has `SMTP_HOST`, `SMTP_PORT`, `SMTP_USERNAME`, `SMTP_PASSWORD`, `SMTP_FROM`, `SMTP_USE_SSL` and `SMTP_USE_STARTTLS` set (names only). Resend domain `egvox.com` is verified with sending enabled. The 10 most recent Resend messages (sign-up confirmations and API onboarding reminders, 2026-12-04) are all `delivered`. The earlier "email pending" note is withdrawn.
- Not verified: no real referral, bonus or Stripe payout for an Indonesian account was exercised (AGENTS.md §9). Whether Stripe onboards an account for a given country is decided by Stripe at onboarding.

## Landing page platform statistics (2026-12-04)

- Request: a landing-page section of counter cards taken from the database, counting registered records only (nothing awaiting validation).
- Commits: `ca3eea44afd746669fb2c5c29d05cd04a4175896` (migration, API, section, referral eligibility fix) and `c335934d046c228c8800c14207502c059dbc93b2` (card labels wrap on narrow screens instead of truncating). CI 6/6 success on both.
- Definitions (migration `20261221000100_public_platform_stats`):
  - A registered freelancer has an active profile, completed onboarding, a confirmed email and an active freelancer role.
  - Vendors and enterprises are counted only when verification is approved and not suspended or expired.
  - Catalog projects are counted only when they are published, with the vendor approved.
  - Official Projects are counted when active, paused or completed.
  - QA-approved video hours are accepted duration minus reversals.
  - Only aggregates are returned, never identities.
- Endpoint `GET /api/v1/public/platform-stats`: public, rate-limited (120/min), cached for 60 s. It goes through `public_db_connection` (role `egvox_api`). The SECURITY DEFINER function is executable only by `egvox_api`. The web BFF allowlists it as a public read.
- Section states: a skeleton while loading, an honest error message if the API fails, and zeros shown as zeros (no invented figures).
- Referral eligibility fix in the same migration: a code is available to any registered freelancer. The optional capability profile (`freelancer_profiles`, 0 rows in production) is no longer required.
- Local checks at `ca3eea4`: pgTAP 38 files / 699 tests PASS (new `public_platform_stats.test.sql`, 9; referral 23); pytest 289 passed; e2e 619/619; `tsc`, `eslint` and `next build` passed. At `c335934`: `tsc` and `eslint` passed, and CI ran the full suite.
- Hosted migration applied through the md5-guarded block (digest `b8fa77ec02c4084c0bfc22dca9183c4b`). Before that it was validated on a fresh local database, where a re-run was refused.
- Railway: api `a558d791-7524-46bd-a7d3-cb001ceb8cd7` SUCCESS at `ca3eea4`; web `b88114cf-b148-482a-8776-248aa0d3e75a` and admin `68d8ba2c-ea38-432c-bafb-bbcce64eb6d2` pinned to `c335934…`.
- Read-only probe: the API returned 8 registered freelancers from 4 countries; 8 video contributors, 3 data annotators, 4 QA specialists; 0 vendors, enterprises, projects and approved hours. The landing page renders these figures in ID (desktop) and EN (mobile).
- After the `c335934` deploy, the mobile (EN) section shows full labels wrapped onto two lines. The counts had risen to 9 freelancers / 9 video contributors / 4 annotators / 5 QA specialists, because another account completed registration (live data, cached for at most 60 s).
- Not verified: Expo landing parity (the mobile app has no marketing landing screen).
- Owner decision (2026-12-04): fabricated placeholder counts were declined (AGENTS.md §4; public "verified" claims). Instead, cards whose count is 0 are hidden and appear on their own once real records exist. If every count is 0, the whole section is omitted. Commit `f2e1d4f3789b5f26d32c4fabfabef02501519ab8`, CI 6/6 success. Railway web `d762c009-35f1-4ad3-ac51-39c794203a3b` and admin `f5f7153a-c415-4825-aa87-06d580f50f2b` SUCCESS, pinned to that SHA. Production mobile render: 4 cards (9 freelancers from 4 countries, 9 video contributors, 4 annotators, 5 QA specialists).
- Owner decision (2026-12-04, later the same day): the counters must also include accounts and organizations still in validation. This supersedes the earlier "registered only" definition. Migration `20261222000100_platform_stats_include_pending` defines the counts as follows:
  - freelancers: every active (not suspended or deleted) account that holds no platform staff role and is not a vendor or enterprise member. Email confirmation and onboarding are not required.
  - roles: active freelancer role assignments.
  - organizations: every organization except rejected or suspended ones.
  - catalog listings: every listing except rejected, suspended or archived ones.
  - official projects: every project except canceled ones.
  Referral eligibility is unchanged. Card labels no longer say "verified". The section refreshes every 30 s while visible and when the tab regains focus. The API cache is now 15 s.
  - Commit `90620d09de4ad7313062154ae89ced8944d93f82`, CI 6/6 success. Local checks: pgTAP 38 files / 701 tests PASS (`public_platform_stats` 11); pytest 289 passed; ruff F clean; static migration check 42 files passed; `tsc` and `eslint` passed.
  - Hosted release: md5-guarded block (digest `31efa0d244dc10bf1a722a523a648f23`), validated first on a fresh local database where a re-run was refused. The first hosted call returned a gateway error. A read-only check showed the version was not recorded and the old definition was still active. The block (atomic, version-guarded) was then run once more and succeeded. Post-check: version recorded; `anon`/`authenticated` cannot execute; `egvox_api` can execute.
  - Railway deployments pinned to `90620d0…`, all SUCCESS: api `5797fa52-fc21-4d5d-a1f2-4e268051d28b`, web `e7126a41-2fc3-4458-8d55-40502f5b89c5`, admin `142e57b7-3c9e-4139-9f75-117f7274a1c2`.
  - Read-only probe: the API returns 13 freelancers (14 accounts minus 1 staff), 10 video contributors, 4 annotators, 5 QA specialists, 4 countries. The `/id` mobile render shows these figures with the new note.

## Automatic onboarding reminders and Expo platform statistics (2026-12-04)

- Owner request: automatic reminders for accounts that have not finished registering, and the landing statistics in the Expo app.
- Reminders (migrations `20261223000100_onboarding_auto_reminders` and `20261223000200_onboarding_reminder_spacing`):
  - At most two reminders per kind: the first at 24 h after sign-up, the second at 72 h and at least 48 h after the first. Only accounts younger than 30 days are reminded.
  - `confirm_email`: Supabase Auth resends its own signup confirmation (`/auth/v1/resend`, fresh link, localized verify-email redirect).
  - `complete_onboarding`: the fixed localized in-app notification (the Super Admin reminder template) plus a templated email linking to the Workspace.
  - Skipped: suspended or deleted accounts, platform staff, organization members (onboarding kind), and accounts that got a manual reminder of the same kind in the last 24 h.
  - Outcomes are recorded per reminder (sent / failed / skipped + short code). No addresses or provider responses are logged.
  - Claimed and recorded only by `egvox_worker` through SECURITY DEFINER functions. RLS is on, and the API role can read the rows only with `platform.identity.manage`.
  - The worker runs in the API process (`ONBOARDING_REMINDER_WORKER_ENABLED`, default on; 15-minute poll).
- Expo: the sign-in screen shows the same "EgvoX in numbers" cards as the Web landing page: same public endpoint, labels, hide-zero rule, 30 s refresh while active and refresh on app return. Documented platform deviation: the Web card icons (lucide) are omitted because the app ships no icon library.
- Commits: `53d886ec38a5c5d180a3b9ab831f03263a60d9f4` (feature) and `2f654036a31dff5cce54996ac93a7f0143c8ec58` (48-hour spacing). CI 6/6 success on both.
- Local checks: pgTAP 39 files / 712 tests PASS (`onboarding_auto_reminders` 11); pytest 292 passed (`test_onboarding_reminders` 3); e2e 619/619; ruff F clean; static migration check 44 files passed; `tsc` (web and mobile) and `eslint` passed.
- Hosted releases: md5-guarded blocks `699fbf4624c140976593bc370d411898` and `69895ba46591ccdf762202ef0df835d9`, each validated first on a fresh local database where a re-run was refused. Post-checks: versions recorded; RLS on; `anon`/`authenticated`/`egvox_api` cannot execute the claim; `egvox_worker` can; spacing rule present in the live function.
- Railway deployments pinned to `53d886e…`, all SUCCESS: api `1f4ff2ef-a82f-4d9e-b872-c8887d0ace79`, web `50fdbf17-c1c4-4325-b9fd-a2c2f2807b50`, admin `3fe8b0b8-ba2b-48dc-b9a7-2572526ab3f2`. The spacing fix is database-only, so no redeploy was needed.
- First production cycle (read-only check): 1 `complete_onboarding` reminder, status `sent`.
- Gap found and fixed: an account first reminded about 71 h after sign-up would have received the second reminder within about 30 minutes. Migration `20261223000200` closed this before the second reminder became due.
- Not verified: the Expo screen was type-checked but not run on a device or simulator. `confirm_email` delivery depends on the hosted Auth resend limits and on CAPTCHA settings; a rejection is recorded as `failed` with `auth_<status>`.

## 2026-12-04 — Auth hardening: confirm password, show/hide, password policy, BFF rate limits

- Commits on `main`: `dd113ea26ca23fa15b35274d530dcbd3f5def49d` (auth forms + BFF hardening),
  `e1f78dc696c09ff17141b36feea0df68ee21fe49` (interim FastAPI cap, superseded),
  `c5e91ff83a40c7b880179f8d1dc1a4d399638433` (pin `opentelemetry-api<1.46`, FastAPI range restored).
- Root cause of the CI break on unchanged backend code: `opentelemetry-api` 1.46.0 (released 2026-12-04) changed
  the logs `get_logger()` signature used by FastAPI's telemetry middleware, so every request returned 500. Pinned
  below 1.46; the api image rebuilt with this pin.
- Scope: register and password-reset forms gain a confirmation field, live mismatch message, Eye/EyeOff toggle and
  policy checklist (EN/ID); shared `lib/password-policy.ts` enforced in browser and auth BFF (12–256 chars, 3 of 4
  character classes, no runs/sequences, no common or personal passwords); BFF per-address and per-email rate limits
  with `Retry-After`, JSON content-type + 16 KB body cap, UUID checks for MFA ids, token charset check, name
  sanitization, generic errors (no account enumeration; recovery always answers ok), upstream timeout -> 502,
  `Cache-Control: no-store`. No schema change.
- Existing controls re-verified in production headers: CSP (`frame-ancestors 'none'`, `object-src 'none'`,
  `base-uri 'self'`, `form-action 'self'`), HSTS preload, X-Frame-Options DENY, nosniff, Referrer-Policy,
  Permissions-Policy, COOP. Double-submit CSRF and open-redirect guard unchanged. FastAPI dynamic SQL audit: only
  allowlisted column names/Pydantic fields are interpolated; all values are bound parameters.
- Local checks: `tsc --noEmit` and `eslint` clean, `next build` OK; BFF checks against a local mock Supabase
  (403 no origin, 415 non-JSON, 400 array body, 422 bad email / weak / personal password / markup in name, 200 valid
  signup, generic sign-in error, recovery 200 for unknown address, 403 MFA without CSRF, 404 unknown action, 429 with
  Retry-After on the 9th sign-in for one email); Playwright iPhone 13 render of /id/register (toggle switches type,
  mismatch blocks submit).
- CI on `c5e91ff8…`: 6/6 success.
- Railway: egvox-api `5bd770f7…`, egvox-web `d6ce4869…`, egvox-admin `61c2140d…` — all SUCCESS, pinned to the full SHA.
- Production checks (read-only / rejected before action): api health 200, platform stats 200, signup with a weak
  password 422, non-JSON sign-in 415, MFA verify without CSRF 403. No account created, no sign-in performed.
- Known limits: rate-limit counters are in-process (single web replica; reset on restart). Leaked-password protection
  in Supabase Auth stays disabled by owner decision; the hosted password policy remains UNVERIFIED (AGENTS §14).

## 2026-12-04 — Onboarding feedback, dashboard next-steps banner, profile validation, audit

- Commit on `main`: `c825911d9bbab62c04ea85515a8b3aed48a9c067`. No schema migration.
- Root causes found in production logs: onboarding POSTs returned 201 but the page gave no visible feedback, so
  users clicked repeatedly (8 subjects hold duplicate open verification cases, max 4 per subject, all `submitted`);
  the account profile form sent an empty `display_name` (repeated 422s); the Workspace read `/me` at the wrong level
  and showed every user as "EgvoX user".
- Scope: freelancer and organization onboarding show success/error banners that scroll into view, client validation
  with field messages, redirect after success, status card for already-onboarded users, full-name capture, retry
  reuses the organization created on the first attempt; FastAPI returns the existing open verification case instead
  of inserting a duplicate; yellow next-steps banner on the Workspace overview (name, identity verification, catalog
  profile) driven only by `/verification/status` and listing statuses, hidden automatically when all steps are done;
  profile name/city/phone validation in browser and Pydantic; API validation errors name the field; route error
  boundary; postcss / postcss-selector-parser overrides.
- Local checks: `tsc`, `eslint` clean, `next build` OK; ruff OK; pytest 292 passed; pgTAP 39 files / 712 PASS;
  isolated e2e 619/619; Playwright (Pixel 7) onboarding flow against local API: empty submit -> name error, missing
  country -> "Pilih negara Anda.", success -> status + redirect to `/id/workspace?onboarded=1`, banner shows identity
  pending + catalog todo, revisit -> status card; duplicate submit with a new idempotency key returns the same case.
- Audit: gitleaks (history) 1 finding — a Google/Firebase browser API key in `firebase-applet-config.json`
  (added b91a5fa6, removed 8731345); history not rewritten (AGENTS §10), owner to delete/restrict the key in Google
  Cloud. detect-secrets: false positives only; no secrets in the client bundle; only `.env.example` files tracked.
  pip-audit 0; `bun audit` 0 after overrides; mobile npm audit 3 moderate (minimatch, build-time Expo tooling).
  bandit: B104 only (expected bind in serve.py). Supabase advisors: 3 INFO + leaked-password protection (owner
  decision). External probes: `.env`, `.git`, `/docs`, `/openapi.json`, source maps 404.
- CI on `c825911d…`: 6/6 success.
- Railway: egvox-api `05ed21f1…`, egvox-web `b6096d20…`, egvox-admin `db5017cb…` — all SUCCESS, pinned to the full SHA.
- Production checks (read-only / rejected before action): api health 200, platform stats 200, unauthenticated
  verification status 401, unauthenticated `PATCH /me` 401, `/id/onboarding/freelancer` and `/id/workspace` redirect
  to login (307). No account created, no submission made.
- Known gaps: existing duplicate verification cases not cleaned (needs owner approval); Expo parity for the banner
  and onboarding feedback not built (needs EAS build authorization); rate-limit counters remain in-process.

## 2026-12-04 — Verification duplicate cleanup, referral terms, sidebar sign-out, Expo parity, dead-code removal

- Commits on `main`: `bf443c2` (one open verification case per subject), `7f22ff8` (referral terms, ADR-0004 rev. 2),
  `53a4304` (sidebar sign-out, shared password policy, Expo parity), `dcb987c9bf76803830038853cc2d9a1b1df2e04c`
  (dead code and unused dependencies). CI 6/6 success on `dcb987c…`.
- Hosted migrations (owner-approved), each applied through the md5-guarded block after validation on a fresh local
  database where a re-run was refused ("version already recorded"):
  - `20261224000100_verification_open_case_unique` (digest `5ed0f2814351c6b568408bf9a5ce9f9d`): pre-checks showed only
    `verification_documents` references the table and no triggers on it; 8 subjects held duplicate open cases with no
    documents. Result: 28 → 12 cases, 16 duplicates removed (each recorded as `verification.duplicate_removed` in
    `audit_events` with the kept case id), 0 duplicate groups left, partial unique index
    `verification_cases_one_open_uidx` present.
  - `20261224000200_referral_terms_document` (digest `baba738522f6431dacb101be80ac97c0`): document kind `referral_terms`
    added; "EgvoX Freelancer Referral Program Terms" v2026-12-04 published for ZZ in `en` and `id`.
- Code: API returns the open case when a concurrent submit hits the unique index (409 on draft submit); referral terms
  served at `/legal/referral-terms` and linked from the referral card and register page; Workspace sidebar Sign out;
  password policy moved to `packages/security` and used by the Expo register/login (show/hide, confirmation,
  checklist); Expo Home shows the yellow next-steps notice; dead `/onboarding` web link in the app replaced by
  `/workspace`. Removed: two unrendered onboarding views (~1,170 lines), unused hook/helpers/types/validators, two
  uncalled portfolio storage helpers, 7 unused npm packages.
- Local checks: pgTAP 41 files / 719 PASS; pytest 294 passed (new `test_verification_open_case.py`); ruff F clean; `tsc`,
  `eslint`, `next build` OK; Expo `tsc` OK; isolated e2e 619/619; Playwright (desktop, local API): sidebar "Keluar"
  signs out to `/id/login`, session cookies cleared, `/id/workspace` then redirects to login; `/id/legal/referral-terms`
  renders.
- Exposure audit: gitleaks on the working tree found only Next.js build output (`.next`, git-ignored, not deployed); a
  stale local webpack cache was deleted. The 21 JavaScript chunks served by egvox.com contain no Google API key,
  service-role key, live Stripe key or private key. Tracked files contain no personal email addresses. The Firebase
  browser key in git history (b91a5fa6) remains until the owner deletes or restricts it in Google Cloud; history is not
  rewritten (AGENTS §10).
- Railway: egvox-api `ac4060b1…`, egvox-web `8989e29e…`, egvox-admin `74416091…` — all SUCCESS, pinned to the full SHA.
- Production checks (read-only): api health 200, platform stats 200, `GET /global/legal/referral_terms` 200 (en and id,
  v2026-12-04, ZZ), unauthenticated verification status 401, `/id/workspace` → login (307), `/legal/referral-terms` and
  `/id/legal/referral-terms` render the published titles. Supabase security advisors: no new findings.
- Known gaps: the Expo app signs up directly with Supabase Auth, so for mobile sign-ups the password policy is enforced
  in the app and by the hosted Supabase password policy (UNVERIFIED, AGENTS §14), not by the web BFF. The adapted
  referral terms are not a legal opinion. No EAS build was run.

## 2026-12-04 — Identity document guidance, backend dead-code removal, exposure re-audit

Commits: `831c2a1` (verification guidance), `adca9fc` (backend dead code). Railway api/web/admin pinned to
`adca9fc0027766dc286bd654852f1e4e0c051dd8`. No schema change.

- Verification page explains which identity document to upload, based on the profile country: local national ID
  (e.g. KTP-el for Indonesia) or licence/state ID where there is no national card, plus passport; generic national-ID
  examples when the country is not in the guide. Photo/scan requirements listed. Organization (KYB) cases show business
  evidence examples (NIB, akta + SK Kemenkumham, NPWP badan for Indonesia). Case types shown with readable labels.
  Static explanatory copy only; reviewers still decide acceptance.
- Web and Expo next-steps notice name KTP-el/passport explicitly.
- Backend: synthetic `offer_terms_example` moved from the production contracts router into its test module (AGENTS §4);
  unused constants, `payout_requested` ledger helper and `require_aal2` removed; persona self-registration now uses the
  shared `SELF_ASSIGNABLE_PERSONA_ROLES` constant.
- Exposure re-audit (read-only): `/.env`, `/.git/config`, source maps, `package.json`, API `/docs` `/openapi.json`
  `/redoc` all 404 in production; security headers present. gitleaks on the working tree: findings only in the
  untracked local `.next` build manifests (per-build keys, not committed, not served). Tracked files: only
  `.env.example` placeholders. Frontend unused-file/export scan: none outside API contract DTOs.
- Checks: ruff F clean; pytest 293 passed; pgTAP 41 files / 719 PASS; e2e 619/619; tsc (web, Expo), eslint
  (0 errors), next build OK; Playwright render of `/id/account/verification` for ID, US and an unlisted country.
- Unchanged open item: the Firebase key in public git history must be deleted/restricted by the owner in Google Cloud.
