# EgvoX Capture: Engineering Specification

- Version 1.0, 2026-12-27.
- Companion to `EGVOX_CAPTURE_MASTER_PRD.md` and ADR-0005.
- Reconciled against repository commit `4ba98e6` and the migration set up to `20261224000200`.

Table names marked **NEW** do not exist yet. Their final columns are decided in the phase that creates them, after the
C0 live-schema inspection. Names marked **EXISTING** were verified in `supabase/migrations`.

---

## 1. System boundaries

| Layer | Technology | Owns | Must never |
|---|---|---|---|
| Capture Android | Kotlin, Jetpack Compose, CameraX, WorkManager, Room (SQLCipher), Keystore, LiteRT/MediaPipe | Camera, local state machine, encrypted staging, upload transport, advisory inference, TTS | Decide acceptance; compute money; hold service-role keys; talk to Postgres directly |
| Capture iOS | Swift, SwiftUI, AVFoundation, URLSession background, BackgroundTasks, Core Data/SQLite (file protection), Keychain, Core ML/Vision, App Attest | Same as Android | Same as Android |
| FastAPI `/api/v1` (EXISTING, `backend/`) | Python, Pydantic, Supabase JWT verification | All business commands: tasks, reservations, profiles, upload sessions, recordings, QA, earnings, devices | Be bypassed by clients; trust client role, price, state or checksum claims |
| Postgres (EXISTING Supabase project) | RLS, constraints, triggers, SECURITY DEFINER only where justified | Invariants, immutability, ledger balance | Be reached by clients for business CRUD |
| Storage (EXISTING) | Private bucket `media-raw-private`, TUS | Raw bytes | Serve public URLs |
| Python worker (EXISTING `backend/workers/media_pipeline.py`) | Lease queue on `media_processing_jobs` | Validation and purge today; probe and integrity in C5/C8 | Authorize users |
| Rust worker (NEW, C8, conditional) | Tokio, SQLx, FFmpeg | Heavy media: frame extraction, normalization, temporal events, export assembly | Expose a public API; write ledger rows; duplicate authorization |
| Inference worker (NEW, C9/C10, OD-C4) | Pinned model artefacts from the registry | Annotation proposals and automated QA evidence | Write `qa_decisions`, `acceptance_records` or ledger rows |
| Internal console (EXISTING `adm.egvox.com`, Railway service `egvox-admin`) | Next.js BFF | Capture Operations modules | Call Postgres directly |

### 1.1 Railway services

- **Today:** `egvox-api`, `egvox-web`, `egvox-admin`, `egvox-clamav` (malware scanner, private network).
- **Capture adds nothing before C8.**
- **C8 may add `egvox-media-worker`**, one service with roles selected by env, only with measured evidence (ADR-0005 §4).
- **C9/C10 inference host:** decided by OD-C4.

---

## 2. Environments

| Environment | Purpose | Data |
|---|---|---|
| Local | Developer machines, local Postgres (`supabase/` migrations), mock auth for UI tests | Synthetic fixtures inside tests only |
| CI | Unit, pgTAP, contract, e2e on disposable databases; Android instrumented tests on emulators; iOS XCTest on simulators | Synthetic fixtures inside tests only |
| Production | Real users | Real data only |

Rules:

- **No staging** (AGENTS §9).
- Store internal tracks are used only for owner-authorized install checks against production with no customer data.
- Device evaluation follows `CAPTURE_EVALUATION_PROTOCOL.md` (OD-C1, allowed 2026-12-27).

---

## 3. Contracts and versioned artefacts

All contracts live in `packages/api-contracts` (OpenAPI generated from FastAPI) and in a NEW `packages/json-schemas/capture/`.
They are consumed by:

- the Kotlin client, generated with openapi-generator, models only, with hand-written transport;
- the Swift client, generated with swift-openapi-generator;
- the TypeScript client (EXISTING `packages/api-client-ts`).

| Artefact | Storage | Signing |
|---|---|---|
| Task Specification | EXISTING `capture_specification_versions.fields` (+ `fields_sha256`) | Server signs a manifest of `{spec_version_id, sha256}` |
| SOP | EXISTING `capture_sop_versions` | Hash only |
| Capture Profile | NEW `capture_profile_versions` (immutable) | Ed25519 signature over canonical JSON. Public key pinned in the app with a rotation list. Private key in the Railway secret store, never in the repo |
| QA Policy | NEW `capture_qa_policy_versions` (immutable) | Server-side only, never sent to clients in full |
| Prompt catalog | NEW `capture_prompt_catalog_versions` (immutable; EN/ID templates with priority/cooldown keys) | Signed like profiles |
| Annotation schema | EXISTING `annotation_schema_versions` | — |
| Model bundle | NEW `model_versions` (artefact sha256, runtime, input spec, evaluation report ref, status) | Signed manifest; app verifies before load |

### 3.1 Canonical JSON

- Sorted keys, UTF-8, no insignificant whitespace, integers only for money and durations (ms).
- Hash: SHA-256 hex, matching the existing `*_sha256` check constraints.

### 3.2 Capture Profile (illustrative shape; values are never defaulted in code)

```json
{
  "profile_version_id": "uuid",
  "video": {"min_width": 0, "min_height": 0, "fps": 0, "codec": ["hevc", "h264"], "max_duration_ms": 0, "audio": "off|on"},
  "sensors": {"imu": false},
  "mounting": ["head"],
  "detection": {"enabled": false, "model_version_id": null, "sample_hz": 0,
                "required_objects": [{"key": "target_component", "grace_ms": 0, "missing_threshold_ms": 0, "recovery_ms": 0}]},
  "guidance": {"voice_enabled": false, "prompt_catalog_version_id": null, "global_cooldown_ms": 0},
  "upload": {"network": "wifi_only|any_with_consent", "chunk_bytes": 0}
}
```

- The zeros above are placeholders that show the shape.
- A published profile must pass server validation, which rejects zero or unset values for enabled features.
- `detection.enabled=false` and `guidance.voice_enabled=false` stay the published defaults until OD-C1 evidence exists.

---

## 4. Data model reconciliation

### 4.1 Reused unchanged

These tables are reused as they are:

- `profiles`, `organizations`, `organization_members`, `user_role_assignments`, `verification_cases`, `verification_documents`;
- `work_orders`, `work_order_term_versions`, `official_engagements`, `workforce_allocations`;
- `capture_specifications`, `capture_specification_versions`, `capture_sop_versions`, `work_order_capture_bindings`, `capture_acknowledgements`;
- `media_files`, `media_file_versions`, `media_validation_results`, `media_access_grants`, `media_access_events`;
- `qa_*`, `acceptance_records`, `disputes`;
- `annotation_*`;
- `ledger_*`, `payouts`, `payout_accounts`;
- `media_rights_declarations`, `rights_evidence_documents`, `retention_*`, `data_subject_requests`, `legal_holds`, `audit_events`, `command_idempotency`.

### 4.2 Extended (additive, reviewed migrations)

| Existing object | Extension | Phase |
|---|---|---|
| `device_push_tokens` | Accepts Expo tokens only today; native FCM/APNs tokens need a wider check and a delivery path (C0 finding F6) | With FR-C-80 |
| `capture_sessions` | Nullable `capture_task_id`, `reservation_id`, `device_id`, `profile_version_id`. Existing state guard unchanged | C3/C4 |
| `media_upload_sessions` | Nullable `capture_recording_id`. Existing `capture_session_id` kept | C5 |
| `media_processing_jobs.job_type` check | Add `probe`, `integrity`, `frames`, `normalize`, `temporal`, `annotate`, `auto_qa`. A new check constraint replaces the old one in a reviewed migration | C5/C8 |
| `qa_review_items.technical_results` | Unchanged. Automated evidence stays in `capture_qa_evaluations` and reaches only the reviewer (engine design §7.2) | C10 |
| `annotation_submissions` | Provenance stays in a NEW side table (`annotation_proposals`). Human submissions keep their current meaning | C9 |

### 4.3 New tables (by phase)

| Table | Purpose | Key invariants | Phase |
|---|---|---|---|
| `capture_devices` | Registered devices per user | `(user_id, install_id)` unique; `revoked_at`; integrity verdict history in `capture_device_attestations` | C2 |
| `capture_profile_versions` | Immutable signed profiles | Immutable trigger (reuse `capture_reject_mutation()`); `sha256`; `signature`; `key_id` | C3 |
| `capture_prompt_catalog_versions` | Voice and visual prompt templates EN/ID | Immutable; template keys unique per version | C7 |
| `capture_qa_policy_versions` | Server-only QA policy | Immutable; hard-gate list explicit | C10 (shape fixed in C1) |
| `capture_tasks` | Releasable task under a WO binding or an official work package | FK to `work_order_capture_bindings(work_order_id, binding_version)` **or** `official_project_work_packages`; `profile_version_id`; `slots_total`; window; allowed countries; `rights_gate_passed_at` required before `released`. A Work Order has one freelancer, so its slots count recordings, not contributors (C0 finding F3) | C3 |
| `capture_task_reservations` | Slot holds | Partial unique per `(task_id, contributor)` active; `expires_at`; slot count enforced by a transaction plus a constraint trigger | C3 |
| `capture_recordings` | Server mirror of a device recording | `client_recording_id` unique per device (idempotency); FK `capture_session_id`; `media_file_id` unique once registered; state check | C4/C5 |
| `capture_recording_events` | Uploaded local event log (prompts, recoveries, interruptions) | Append-only; `(recording_id, seq)` unique | C4/C7 |
| `capture_qa_evaluations` | Automated QA evidence per media version and policy version | Immutable; `decision_class` check; never referenced by the ledger | C10 |
| `model_versions` | Registry | Status state machine; artefact sha256; evaluation report link; activation needs AAL2 + recent TOTP | C6 |
| `inference_jobs` | Server inference runs | Idempotency key `(media_version_id, model_version_id, purpose)` | C9 |
| `annotation_proposals` | Model-proposed annotation layers | Immutable; links to the `annotation_tasks` that humans verify | C9 |

### 4.4 Production Unit and money (C11)

- The Production Unit **is** `acceptance_records` (kind `batch_acceptance`, plus partial items as already modelled).
- Earning posts through the existing `post_ledger_transaction` with reference `acceptance_record`. Its uniqueness already
  prevents double credit. C11 adds pgTAP proof for capture-originated records.
- The rate comes from the work order term version, or from official funding, per OD-C3. There is no rate table in Capture.
- The existing referral trigger (`referral_on_acceptance`) keeps working unchanged.

### 4.5 RLS and grants

- RLS is on for every NEW table.
- Browser roles (`anon`, `authenticated`) get **no** table grants, matching migration `20261216000400`. All access goes
  through FastAPI with the server role.
- pgTAP tests prove the following:
  - no client grants;
  - immutability triggers;
  - the slot-count invariant;
  - the unique idempotency keys;
  - the reservation-state transitions;
  - no cross-tenant visibility through the SECURITY DEFINER helpers.

---

## 5. API surface (FastAPI `/api/v1`, domain `backend/domains/capture` EXISTING + extensions)

All endpoints have these properties:

- They verify the Supabase JWT server-side.
- They resolve actor, membership and assignment on every call.
- They use Pydantic DTOs, request IDs, rate limits and payload limits.
- Commands accept an `Idempotency-Key` header backed by `command_idempotency`.

Existing endpoints that are reused: `/capture/spec-versions/{id}`, `/work-orders/{id}/capture`, `/work-orders/{id}/capture-acknowledgement`,
`/work-orders/{id}/capture-sessions`, `/capture-sessions/{id}/status`, `/work-orders/{id}/media/upload-sessions`,
`/media/upload-sessions/{id}/complete|cancel`, `/me/push-tokens`.

### 5.1 New contributor endpoints

| Method | Path | Notes | Phase |
|---|---|---|---|
| POST | `/capture/devices` | Register or refresh a device; idempotent on `install_id` | C2 |
| POST | `/capture/devices/{id}/attestation` | Submit a Play Integrity or App Attest token; the server verifies it with the provider | C2 |
| DELETE | `/capture/devices/{id}` | Self-revoke | C2 |
| GET | `/capture/tasks` | Eligible tasks only; cursor pagination | C3 |
| GET | `/capture/tasks/{id}` | Detail plus the term-derived reward per unit (minor units plus currency) | C3 |
| POST | `/capture/tasks/{id}/reservations` | Idempotent; returns `expires_at` | C3 |
| POST | `/capture/reservations/{id}/release` | — | C3 |
| GET | `/capture/tasks/{id}/bundle` | Signed manifest: spec version, SOP, profile, prompt catalog, model refs | C3 |
| POST | `/capture/recordings` | Create the server mirror with `client_recording_id`; idempotent | C4 |
| POST | `/capture/recordings/{id}/upload-session` | Wraps the existing media upload-session creation, bound to the WO and session | C5 |
| POST | `/capture/recordings/{id}/complete` | Verifies the checksum against the storage object, registers the media version, enqueues `probe` | C5 |
| POST | `/capture/recordings/{id}/discard` | Give up a recording before `UPLOADED` (or after `CHECKSUM_MISMATCH`); frees the slot | C5 |
| POST | `/capture/recordings/{id}/events` | Batch append of the local event log; dedupe by `seq` | C4/C7 |
| GET | `/capture/recordings?state=` | My recordings with server state | C5 |
| GET | `/capture/model-files/{sha256}` | Short-lived address of a model file in my bundle | C6 |
| GET | `/capture/model-revocations` | Revoked model bundles and versions | C6 |
| GET | `/capture/recordings/{id}` | Detail: processing, QA decision class, reason codes, revision allowance | C10 |
| GET | `/capture/earnings/summary` | Pending, approved, available and paid balances from the ledger, as read models | C11 |

### 5.2 New operations endpoints (console, staff role + MFA for privileged writes)

| Method | Path | Phase |
|---|---|---|
| POST/PUT | `/admin/capture/profiles`, `/admin/capture/profiles/{id}/publish` | C3 |
| POST | `/admin/capture/tasks`, `/admin/capture/tasks/{id}/release`, `/admin/capture/tasks/{id}/revoke` | C3 |
| GET/POST | `/admin/capture/devices`, `/admin/capture/devices/{id}/revoke` | C2 |
| POST | `/admin/capture/prompt-catalogs`, `/admin/capture/prompt-catalogs/{id}/publish` | C7 |
| GET/POST | `/admin/capture/model-files`, `/admin/capture/model-bundles`, `/admin/capture/model-revocations` (AAL2 + recent TOTP); canary later | C6 |
| GET/POST | `/admin/capture/processing`, `/admin/capture/processing/jobs/{id}/requeue` | C5/C8 |
| POST | `/admin/capture/qa-policies`, `/publish` | C10 |

### 5.3 Error contract

- Errors use the existing consistent error envelope.
- Capture-specific codes:
  - `task_not_eligible`, `reservation_expired`, `slots_exhausted`;
  - `device_revoked`, `profile_signature_invalid`;
  - `checksum_mismatch`, `upload_incomplete`, `recording_not_discardable`, `other_slot_open`;
  - `task_expired`, `rights_gate_incomplete`.

---

## 6. Upload path

```text
App → POST /capture/recordings/{id}/upload-session {kind: video | sidecar}, once per file
FastAPI → creates media_upload_sessions (bucket media-raw-private, server-chosen object key, short-lived signed TUS token)
App → TUS PATCH chunks directly to Supabase Storage (resumable; background transfer)
App → POST /capture/recordings/{id}/complete {sha256, size_bytes}
FastAPI → HEAD the object, verify size; enqueue integrity job that streams and recomputes sha256
Worker → on match: media_file_versions status uploaded→quarantined→technical_validation; on mismatch: CHECKSUM_MISMATCH, version rejected, app re-uploads
```

- A second `complete` call with the same key returns the first result.
- `SERVER_REGISTERED` needs both files: the video and its sidecar (`packages/json-schemas/capture/RECORDING_SIDECAR.md`).
- `POST /capture/recordings` finds or creates the one `capture_sessions` row of the reservation. The app never sends a session id.
- Staged local files are deleted only after the server reports `SERVER_REGISTERED` with a matching hash.

---

## 7. Processing pipeline and queues

- **Queue:** reuse the lease queue pattern of `media_processing_jobs`: `available_at`, lease owner and expiry, attempts,
  `dead_letter`.
- **pgmq:** introduced only if measured contention requires it (ADR-0005).
- **Job chain:**

  ```text
  integrity → probe → frames → normalize → temporal → (annotate) → (auto_qa) → qa_review_items
  ```

  - Each job writes an outbox row on success.
  - The next job is enqueued in the same transaction.
- **Idempotency:** a job key is derived from `(version_id, job_type, input_versions)`. Re-runs overwrite nothing. Derived
  artefacts are new immutable objects under `media-derived-private` (NEW private bucket, C8).
- **Hard gates:** short-circuit to `PROCESSING_FAILED` or `POLICY_BLOCKED`. They are never averaged into a score.

---

## 8. AI layer (authorized scope only)

| Capability | Where | Authority | Phase |
|---|---|---|---|
| Object/hand detection, tracking, blur and exposure | Device | Advisory overlay and prompts | C6 |
| Annotation proposals (objects, hands, interactions, actions, temporal segments) | Server inference worker | Proposal; a human verifies in the Phase 12 workspace | C9 |
| Automated QA stages A–F | Server | Evidence plus routing class; the decision stays in the QA domain with independent human QA | C10 |
| Model router | FastAPI backend, pure function | Chooses among approved models (ADR-0006 A) | C9 or later, once a purpose has two approved models |
| LLM, text only: explain QA evaluations; draft task specifications | Operations console, staff only | Suggestion; staff decide (ADR-0006 C) | C13 |
| VLM, agents, vector memory | — | **Not authorized** (new ADR required) | — |

Model registry rules:

- Every model has a version, an artefact hash, its training-data rights reference, an evaluation report, a rollback target
  and a status.
- Activation needs AAL2 + recent TOTP and writes an audit event.
- Revocation propagates through bundle manifests.

Prompt-injection rule: task text, transcripts and model output are untrusted. They are never executed, never turned into
SQL, and never used to choose tools.

---

## 9. Security requirements (summary)

The full threat model extends `docs/security` in C1.

- **Identity:**
  - Supabase JWT with issuer, audience, expiry and signature checks;
  - device binding;
  - revocation is checked on every capture command;
  - privileged console actions need AAL2 + recent TOTP (existing rule).
- **Transport and storage:**
  - TLS;
  - no public raw URLs;
  - signed upload tokens scoped to one object key with a short TTL;
  - separate permissions for raw, derived, annotation and export data.
- **Mobile:**
  - Keystore/Keychain;
  - SQLCipher or file protection for the local DB;
  - staged media encrypted with a per-file key wrapped by the hardware-backed key;
  - excluded from OS backups;
  - no secrets in bundles (Supabase anon key only, as today);
  - redacted logs.
- **Integrity:**
  - client checksum, re-verified on the server;
  - metadata is untrusted until validated;
  - root/jailbreak and integrity verdicts are risk signals.
- **Money:**
  - server-side calculation;
  - a unique reference per Production Unit;
  - atomic posting;
  - pgTAP and pytest idempotency proofs;
  - finance approval for adjustments.
- **Privacy:**
  - consent captured per spec version;
  - no GPS coordinates;
  - audio off unless the policy enables it;
  - raw data is never used for training without recorded rights.

---

## 10. Observability

- **Correlation:** a correlation ID travels from the app, as the `X-Request-ID` header plus `recording_id`, through
  FastAPI logs, job rows and QA evaluations to the ledger transaction reference.
- **Privacy:** no PII and no signed URLs in logs or traces (AGENTS §12).
- **Mobile metrics:**
  - camera start latency, frame drops, inference latency, thermal state, upload recovery;
  - reported through the app's own telemetry endpoint (NEW `/capture/telemetry`, batched, rate-limited, C2), not a third-party SDK, unless the owner approves one.

---

## 11. Testing strategy

| Layer | Tooling | Must cover |
|---|---|---|
| DB | pgTAP (existing harness) | Grants, RLS, immutability, slot invariant, idempotency uniqueness, state guards, ledger uniqueness for capture acceptances |
| API | pytest (existing) + contract tests against OpenAPI | Authorization matrix, BOLA/IDOR, idempotent commands, error codes |
| Workers | pytest; cargo test for Rust | Retry, lease expiry, crash recovery, checksum mismatch, duplicate job |
| Android | JUnit, Robolectric, Compose UI tests, instrumented tests on CI emulators | State machine, interruption, staging encryption, upload resume (fake TUS server in-process) |
| iOS | XCTest, XCUITest on simulators | Same as Android |
| E2E | Existing local e2e harness extended with capture flows against a local stack | The 18 scenarios in PRD §10 that do not need a physical camera |
| Device / AI evaluation | Physical devices | Allowed under `CAPTURE_EVALUATION_PROTOCOL.md`; no results yet |

---

## 12. Repository layout (target, created per phase)

```text
apps/capture/android/          # C2  (Gradle, Kotlin)
apps/capture/ios/              # C2  (Xcode project, Swift)
apps/capture/AGENTS.md         # C2  (copy of docs/capture/AGENTS_CAPTURE.md scope header)
backend/domains/capture/       # EXISTING; extended C2–C11
backend/workers/media_pipeline.py   # EXISTING; extended C5
backend/rust/                  # C8 only if justified (single workspace, one binary)
packages/json-schemas/capture/ # C1
packages/design-system/tokens.ts    # EXISTING; exported to Android (Compose theme) and iOS (asset catalog) by a script in C2
supabase/migrations/           # EXISTING; one migration per phase
supabase/tests/                # EXISTING pgTAP
docs/capture/                  # this document set
```

`apps/marketplace` and `apps/admin` are **not** renamed. The existing layout stays as it is.
