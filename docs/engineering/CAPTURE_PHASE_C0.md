# Capture Phase C0: existing system reconciliation

- Date: 2026-12-27. Repository baseline: `8f8b5ca`. Read-only against production; nothing was migrated, deployed or changed.
- Scope: `CAPTURE_IMPLEMENTATION_PHASES.md` C0. No FR-C requirement is implemented here. C1 contracts are tracked separately.

## 1. Result

- The live Supabase schema matches the repository. Every table that Capture plans to reuse exists; none of the planned
  NEW tables exists. No second identity, ledger, media or QA domain is needed.
- Five findings change the plan. The first two block real recordings in production, whatever is built in the apps:
  1. the Supabase organization is on the Free plan, which caps every uploaded file at 50 MB (F1);
  2. the malware scanner cannot scan the file sizes that the media bucket allows (F2);
  3. a Work Order has exactly one freelancer, so "slots" on a Work Order task cannot mean several contributors (F3);
  4. the media worker has queue defects that must be fixed before any job type is added (F4);
  5. an upload that finishes after two hours is expired and purged (F5).

## 2. Architecture decision: Rust

Owner answer (2026-12-27): Rust may be used if a new backend service is needed, otherwise follow engineering's
recommendation, without conflicting with the existing Marketplace, on one source of truth.

| Component | Language | Reason |
|---|---|---|
| All client-facing Capture endpoints, `/api/v1/capture/*` | Python, existing FastAPI service `egvox-api` | Authentication, live-session revocation, permissions, rate limits, idempotency and RLS context already live in `backend/shared/security.py`. A second API would duplicate them. |
| `integrity` and `probe` jobs (C5) | Python, existing `media_pipeline` worker | The existing `validate` job already streams, hashes, probes and scans. |
| Heavy media: frames, normalization, temporal events, export assembly (C8) | Rust, one new Railway service `egvox-media-worker` | The only new service that is currently foreseen. Conditions stay as in ADR-0005 §4: benchmark evidence and owner approval. |

Consequence: there is no Rust code and no new Railway service before C8. ADR-0005 and `AGENTS_CAPTURE.md` §6 stay unchanged.

Constraints for the Rust worker, to be applied in C8:

- It claims jobs from the same `media_processing_jobs` queue, filtered by job type, and never writes `qa_decisions`,
  `acceptance_records` or ledger rows.
- It gets its own login role that is a member of a narrow worker role only. The existing `egvox_app` login can also switch to
  `egvox_api` and `egvox_payments`, so its credentials must not be shared with the worker.
- Production Postgres allows 60 connections in total, shared with the API and its in-process workers. Pool sizes need a budget.

## 3. Live versus repository

| Check | Result |
|---|---|
| Migration history | 46 of 46 versions recorded live; the content of every file matches the recorded statements (whitespace and `;` ignored) |
| Tables' columns, constraints, indexes, policies, triggers and app/browser role grants | 902 per-table fingerprints compared with a clean local build of the migrations: 0 differences |
| Functions in `public` | 251 identical. One extra live function, `rls_auto_enable()`, runs from event trigger `ensure_rls` and enables RLS on new tables. It predates the first migration and is documented in `PHASE_02_IDENTITY.md` |
| RLS | Enabled on every `public` table; 373 policies |
| Browser roles (`anon`, `authenticated`, `PUBLIC`) | 0 table grants, 0 executable functions in `public` |
| SECURITY DEFINER without fixed `search_path` | 0 |
| App roles | `egvox_api`, `egvox_worker`, `egvox_payments` are NOLOGIN; `egvox_app` is the only login among them; none bypass RLS. It was created by hand in production and is in no migration. Correction, 2026-12-27: production connected as `postgres` until 18:05 UTC, when the owner switched it to `egvox_app` (threat model F0) |
| Storage buckets | `media-raw-private` is private, 5 GiB, four video types. `media-derived-private` does not exist (C8) |
| Security advisor | 1 warning: leaked-password protection is disabled in Supabase Auth. 3 informational: RLS without policies on two sequence tables and `identity_rate_limits` (deny-all) |
| Operational data | 0 rows in `work_orders`, `capture_sessions`, `media_files` and `acceptance_records`, so Capture migrations have no rows to convert there |

Limits of this comparison: the local build ran on PostgreSQL 16 with minimal stand-ins for the `auth` and `storage` schemas;
production is PostgreSQL 17. Auth settings, storage service settings and backups were not inspected.

### Railway (project `egvox`, production, Singapore)

| Service | Role | State |
|---|---|---|
| `egvox-api` | FastAPI plus in-process workers | Online, 1 replica, commit `adca9fc` |
| `egvox-web` | Web PWA | Online, 1 replica, commit `adca9fc` |
| `egvox-admin` | Internal console | Online, 1 replica, commit `adca9fc` |
| `egvox-clamav` | Malware scanner, private network | Online, 1 replica, 1 GB memory, signature refresh disabled |

No volumes, buckets or staged changes. `CAPTURE_ENGINEERING_SPEC.md` §1.1 omitted `egvox-clamav`; corrected with this report.

## 4. Table mapping

**Reused, verified live:** all objects in the engineering spec §4.1, plus `capture_session_media`, `media_upload_sessions`,
`media_processing_jobs`, `official_project_work_packages` and `country_legal_documents`.

**Confirmed absent in both the migrations and the live database, so still NEW:**

| Table | Why no existing table covers it | Phase |
|---|---|---|
| `capture_devices`, `capture_device_attestations` | `device_push_tokens` stores a push address, not an installation, its capabilities or its integrity history | C2 |
| `capture_profile_versions` | `capture_specification_versions` is vendor-owned task content; profiles are platform-signed device configuration | C3 |
| `capture_tasks`, `capture_task_reservations` | Work Orders and work packages have no release window, rights gate or slot hold | C3 |
| `capture_recordings`, `capture_recording_events` | `capture_sessions` is a field session with several files; nothing stores a device recording or its event log | C4 |
| `model_versions` | No model registry exists | C6 |
| `capture_prompt_catalog_versions` | No prompt catalog exists | C7 |
| `inference_jobs`, `annotation_proposals` | `annotation_submissions` holds human work only | C9 |
| `capture_qa_policy_versions`, `capture_qa_evaluations` | `qa_*` holds human reviews and decisions | C10 |

## 5. Findings

| ID | Finding | Evidence | Effect and proposed handling |
|---|---|---|---|
| F1 | The Supabase organization is on the **Free** plan. Free projects cap each uploaded file at 50 MB; a bucket limit cannot exceed that. | Connector: `plan: free`. [Supabase storage limits](https://supabase.com/docs/guides/storage/uploads/file-limits) | The 5 GiB bucket setting has no effect. Longer or high-resolution recordings are refused by storage. The owner must move to a paid plan before real uploads; nothing in C1–C4 depends on it. |
| F2 | ClamAV defaults: `StreamMaxLength` 100 MB, `MaxFileSize` 100 MB, and files over 2 GB cannot be scanned at all. No override is configured on the service. | [clamd.conf(5)](https://man.archlinux.org/man/extra/clamav/clamd.conf.5.en); service variable names; the worker streams the whole file | A file over the stream limit gets `scan_result='unavailable'`, retries and ends in `dead_letter`; it never reaches review. Resolve in C5 with the security track: scanner limits, memory, and a maximum file size below 2 GB or another control for video. |
| F3 | `work_orders.freelancer_user_id` is a single NOT NULL user, and sessions, uploads and media all require a Work Order of that user. | Phase 07, 09 and 10 migrations and RLS policies | A Work Order task has one eligible contributor, so its slots can only count recordings. Multi-contributor tasks must come from a work package, and each contributor still needs an own engagement and funded Work Order before recording. C3 must model both. |
| F4 | Media worker queue defects, listed in §6. | Code reading; two reproduced here | Fix and deploy the worker **before** the migration that adds job types (start of C5). |
| F5 | Upload sessions live at most 2 hours. The worker then marks an open session `expired` and queues deletion of the object. | `media/api/router.py`, `enqueue_due`; reproduced | An offline or background upload that finishes late is lost on the server. C5 needs session renewal. TUS upload URLs last up to 24 hours. |
| F6 | `device_push_tokens` accepts only Expo tokens and the push worker calls Expo. | Table check constraint, `push_notifications.py` | Native FCM/APNs tokens are rejected. The table is **extended**, not "reused unchanged". Needed for FR-C-80 (P1). |
| F7 | `ledger_transactions` is unique on `idempotency_key`, not on the reference. Double credit is prevented by that key together with one `batch_acceptance` per review and one active review item per media version. | Phase 08 and 11 migrations | The protection exists, but the spec's wording is inaccurate. C11 must prove the whole chain. One acceptance record covers a review batch, not a single recording. |
| F8 | Work Order terms already support `accepted_video_hour`, `clip`, `task` and other price bases. | `contracts/api/router.py`, `qa/rules.py` | OD-C3 can be decided per project type using existing bases. No new rate table. |
| F9 | 14 of the pgTAP files in `supabase/tests` are not run by CI, including `payout_workflow` and `client_function_execute`. | `.github/workflows` compared with `supabase/tests` | New Capture tests must be added to CI explicitly. Adding the 14 is a separate Marketplace task. |

## 6. Media worker defects (F4)

| # | Defect | Status |
|---|---|---|
| 1 | Every job type other than `validate` is sent to `purge()` and marked `succeeded`; `claim()` has no job-type filter, so it would also take a Rust worker's jobs | Confirmed by reading; reproduced by the AI engine track |
| 2 | `claim()` re-leases an expired job without checking `max_attempts`, so a crashing job never reaches `dead_letter` | Confirmed by reading; reproduced by the AI engine track |
| 3 | `finish()` does not check `lease_owner`, so a worker with a lost lease can close another worker's job | Confirmed by reading; reproduced by the AI engine track |
| 4 | `validate_version()` sets `technical_validation` before the download. If storage fails once, the retry sees a status other than `quarantined`, does nothing, and the job is marked `succeeded`. The file stays in `technical_validation` with no checks recorded | Reproduced here |

Defects 2–4 exist in today's Marketplace code. No live media is affected, because `media_file_versions` is empty.

## 7. Checks run

| Check | Result |
|---|---|
| Migration content hash, live against repository | Equal, 46 files |
| All 46 migrations applied to a disposable local PostgreSQL 16 | Applied without error |
| Schema fingerprints, live against local | 902 of 902 equal; 251 of 251 functions equal |
| Media worker reproduction with a failing storage stub | Attempt 1: job `retry`, version `technical_validation`. Attempt 2: job `succeeded`, version `technical_validation`, 0 checks |
| Late upload session | Session `expired`, 1 purge job queued |

Not run: pgTAP and pytest (no code or migration changed), and the Supabase CLI stack (its images could not be downloaded here).

## 8. Gate

- No duplicate identity, ledger, media or QA domain is proposed: **met**.
- Every NEW table is justified: **met** (§4).

Still open: OD-C1 to OD-C6, the Supabase plan (F1) and the scanning approach for large video (F2).
UNVERIFIED: backups, Auth configuration, the actual storage size setting, and the scanner limits inside the running container.

## 9. Next

C2 backend: `capture_devices` and `capture_device_attestations` migration, device endpoints in FastAPI, revocation checks,
pgTAP and an authorization test matrix. It starts from the C1 OpenAPI contract. Applying the migration to production and
deploying need separate owner authorization.
