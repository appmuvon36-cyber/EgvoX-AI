# Phase 09 — Private Media Submission & Storage · auth remediation · hosted migration · deployment readiness

Date: 2026-11-30. Baseline: `main` after Phase 08 (`3fcbe03`). Canonical scope: Master PRD v1.3 Phase 09, §7.2–7.6, §20.3.

## 1. In-scope deliverables → implementation
| PRD deliverable | Implementation |
|---|---|
| Private upload session | `media_upload_sessions` bound to a Work Order in `funding_confirmed`/`active`, opened only by its freelancer (`media.upload`), idempotent (`Idempotency-Key`), max 10 open per user, TTL ≤ 2 h. |
| Resumable/multipart upload | Browser → Supabase Storage TUS (`/storage/v1/upload/resumable`, direct storage host, 6 MiB chunks) using a signed single-object token (`x-signature`) issued by FastAPI. Web client resumes interrupted uploads (HEAD offset). The service-role key never leaves the API. |
| Quarantine | Private bucket `media-raw-private` (no public access, no browser storage policies). Completion verifies the stored object size, registers the version as `quarantined` and enqueues validation. |
| File registry | `media_files` + `media_file_versions`; object keys are never returned by the API. |
| SHA-256 checksum | Declared by the client (incremental in-browser hash), recomputed server-side by the worker; mismatch → `rejected` (`checksum_mismatch`). DB constraint: review/acceptance states require `sha256 = declared_sha256` and a clean scan. |
| Metadata | ffprobe: container, video/audio codec, duration, resolution, frame rate; size, MIME allowlist, container signature; uploader, Work Order, version, server timestamps. |
| File versioning | Immutable identity columns and write-once technical metadata (trigger); guarded status lifecycle (PRD §7.4); replacement = new version that re-enters validation; no DELETE grants. |
| Access grants | `media_access_grants` (purpose `qa_review`/`vendor_review`/`delivery`/`break_glass`, ≤ 30 days, revocable), created by `media.admin` with recent MFA. |
| Download authorization | Short-lived signed URLs (default 300 s, max 900 s): uploader (`owner_review`), reviewers with a logged reason (`qa_review`), vendors only after acceptance or with an active grant, break-glass with MFA + reason. Every authorization and denial is written to the append-only `media_access_events`. |
| Retention | Rejected media gets `retention_until` (default 30 days; 1 day for malware) and is purged by the worker (`expired → deleted`); expired/canceled sessions are cleaned up; admins can set retention (MFA). |
| Malware scanning | clamd INSTREAM client. Without a configured scanner media stays `quarantined` with `scan_result='unavailable'` and the job retries (fail closed); infected → `rejected` (`malware_detected`). |
| Google Drive transitional adapter | Not required (PRD: "if required"); not built. Personal Drive links are not accepted as delivery proof. |

Out of scope (later phases): QA accept/rework/reject decisions and reason codes (Phase 11), capture sessions (Phase 10), delivery packaging (Phase 13), native upload in Expo (Phase 18).

## 2. Clients
- Web: Work Order "Private media" section (hash → session → resumable upload → complete, pause, replacement versions, status, temporary download), freelancer workspace Uploads tab, Super Admin "Media & QA Review" and Data Ops Uploads/Quarantine modules (queue, logged QA access, grants, revocation, revalidation, access log).
- Expo: Work Order detail shows media versions and statuses; upload links to the Web PWA (native upload is Phase 18 per ADR-0002).

## 3. Earlier-phase remediation in this change
| Finding | Severity | Fix |
|---|---|---|
| Auth BFF compared `Origin` with `request.nextUrl.origin`, which is the internal listener behind a TLS proxy → every sign-up/sign-in/CSRF-protected POST rejected (403) when hosted | Critical | Public origin from Host + `X-Forwarded-Proto` plus configured `APP_ORIGINS`/`PUBLIC_SITE_URL` (`lib/server-env.ts`); verified locally with proxied headers (same-origin 200, cross-origin 403). |
| Email links used the internal origin for `redirect_to` | High | Canonical `PUBLIC_SITE_URL`. |
| Verification page handled only `token_hash`; Supabase default templates return fragment tokens | High | Fragment tokens are validated server-side (`/api/auth/exchange`) before httpOnly cookies are set; link errors are shown. |
| Server config read from build-time-inlined `NEXT_PUBLIC_*` | Medium | Runtime `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `EGVOX_API_URL`. |
| Client-side Firebase "Google Workspace" plugin: second identity provider, Gmail/Drive scopes in the browser, Firebase config committed with a gitleaks exception | High | Removed (panel, config, packages, gitleaks exception, Gemini dependency and AI Studio metadata). The Firebase web API key remains in git history: restrict or rotate it in Google Cloud. |
| Hosted Supabase had only Phase 01–02 migrations, so Phase 03–08 features could not work against the hosted database | Critical | Phase 03–09 migrations applied (see §5). |
| Phase 01 granted browser roles SELECT on identity tables, default full privileges on `identity_rate_limits` and RPC access to four definer helpers (found by the hosted security advisor) | High | Migration `20261130000600` + cross-phase pgTAP invariant; default privileges changed to prevent regressions. |

## 4. Automated checks (local, 2026-11-30)
| Check | Result |
|---|---|
| pytest | 166 passed (12 new Phase 09) |
| Static migration validation | 12 files passed |
| pgTAP, fresh PostgreSQL 16 + Supabase shim | 11 suites, 277 assertions passed |
| Isolated e2e (mocked storage + fake clamd, real ffprobe on a synthetic clip; includes the Phase 08 flow) | 52/52 passed |
| Incremental SHA-256 (browser implementation) vs Node `crypto` across block boundaries | passed |
| Web `tsc`, ESLint (0 errors), `next build`; Expo `tsc` | passed |
| CI on the real Supabase image | first run failed one Phase 09 assertion (definer function executable by browser roles via Supabase default privileges) → fixed in `8797863`; `91e0bec` and `153c5b8` passed all 6 jobs |
| pgTAP incl. cross-phase browser-access invariant (with Supabase default privileges emulated) | 12 suites, 282 assertions passed |

## 5. Hosted Supabase migration (project `chbnaxhkklwudynedhki`)
Phase 03–09 migrations and the browser-role hardening migration `20261130000600` were applied to the hosted project (it held no business data). Each file ran atomically with its history row; recorded md5 equals the repository file; security advisor clean apart from one intended INFO notice. Details: `docs/operations/RELEASE_EVIDENCE_2026-11-30.md`.

## 6. Known gaps
- Railway deployment deferred by the owner (Free plan resource limit; see `docs/operations/DEPLOYMENT_RAILWAY.md`).
- Malware scanner (clamd) not provisioned → uploads stay quarantined until it is.
- Supabase Auth hosted settings (SMTP sender, Site URL, redirect allowlist, email templates) are deployment prerequisites (AGENTS §14) and `UNVERIFIED`. With Supabase's built-in email service, confirmation emails are only sent to project team addresses and are heavily rate limited, so public registration needs custom SMTP.
- Bucket `file_size_limit` is 5 GiB; the Supabase plan's global upload limit may be lower and must be raised for large raw video.
