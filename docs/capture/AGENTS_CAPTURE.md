# AGENTS_CAPTURE.md — EgvoX Capture implementation rules

Mandatory for every contributor, coding agent and automation working on EgvoX Capture. These rules **add to** the root
`AGENTS.md`; they never relax it. Where they conflict, the stricter rule applies. Product authority:
`EGVOX_CAPTURE_MASTER_PRD.md` → ADR-0005 → `MASTER_PRD.md` v1.3 invariants.

## 1. Work sequence (every phase)

READ → UNDERSTAND → INSPECT → RECONCILE REPOSITORY AND DATABASE → IDENTIFY EXISTING DOMAIN SERVICES → PLAN → IMPLEMENT →
MIGRATE → TEST → SECURITY REVIEW → PERFORMANCE REVIEW → REPORT.

- Implement only the active, owner-authorized Capture phase (C0–C13) and its listed deliverables.
- Start each phase by listing its in-scope requirements (FR-C IDs), dependencies, files and tables to touch, and evidence.
- Record evidence in `docs/engineering/CAPTURE_PHASE_Cxx.md`. Never claim a check passed unless it was run.

## 2. Single source of truth

- One EgvoX account system (Supabase Auth), one Supabase project, one FastAPI `/api/v1`, one ledger, one payout workflow.
- Capture **extends** existing tables (Phase 09 media, Phase 10 capture, Phase 11 QA, Phase 12 annotation, Phase 08/17
  ledger, Phase 15 official). Before creating a table, prove in the phase plan that no existing table covers it.
- Do not create a second user table, wallet, ledger, media registry, QA decision table, notification store or Firebase
  source of truth.
- Do not assume a table exists because the architecture document names it; verify in `supabase/migrations` and (read-only)
  the live schema.

## 3. Clients (Android, iOS)

- Native only: Kotlin + Compose + CameraX (Android); Swift + SwiftUI + AVFoundation (iOS). No Capture code in the Expo
  Marketplace app or the Web PWA, except links to existing web workspaces.
- Clients call FastAPI for every business operation. No direct Postgres/PostgREST business CRUD. Storage access only with
  server-issued, short-lived, object-scoped upload tokens.
- Never ship service-role keys, signing private keys, provider secrets or test credentials in a bundle. Only the public
  Supabase anon key and the pinned public signing keys.
- Tokens in Keystore/Keychain. Local DB encrypted. Staged media encrypted and excluded from OS backup. Logs redacted.
- Clients never compute earnings, never decide acceptance, never trust their own role. Local detection is labelled
  "advisory" in UI and code.
- UI follows `CAPTURE_UI_UX_SPEC.md`: EgvoX tokens, anti-AI-slop rules, the single brand gradient only where §2.3 allows,
  never on the camera overlay. Any deviation needs a documented rationale in the phase evidence.

## 4. Backend

- New endpoints live in `backend/domains/capture` (or the existing domain that owns the concept: media, qa, annotation,
  payments, devices). Pydantic DTOs, request IDs, rate and payload limits, consistent errors, OpenAPI published.
- Resolve actor, organization, assignment and resource permission on every protected call. Test BOLA/IDOR and cross-tenant
  access for every new endpoint.
- Idempotency keys for: reservation, recording create, upload-session create, upload completion, event batch, QA finalize,
  ledger posting, payout. Backed by `command_idempotency` or a unique constraint.
- State transitions are enforced in the database (guard triggers or constraints) and covered by tests for every allowed and
  every forbidden transition.

## 5. Database

- Ordered, reviewed, additive SQL migrations in `supabase/migrations`. No drops or repurposing of existing objects without
  impact analysis and owner approval. Every migration has a documented recovery plan.
- RLS on every new table; no grants to `anon`/`authenticated` (match `20261216000400`). SECURITY DEFINER only when
  essential, with fixed `search_path`, revoked from public.
- Versioned artefacts (profiles, prompt catalogs, QA policies, model versions, spec versions) are immutable after publish;
  reuse `capture_reject_mutation()`-style guards.
- Money: integer minor units + currency; append-only ledger; corrections by compensating entries; one ledger reference per
  Production Unit.
- UTC timestamps. No GPS coordinates. Coarse location only.

## 6. Media and processing

- Raw media only in private buckets; derived artefacts in a separate private bucket; no public URLs.
- Every upload enters quarantine; checksum re-verified server-side; versions immutable.
- Workers use the lease queue (`media_processing_jobs` pattern): idempotent job keys, bounded retries, dead letter, audited
  requeue. Hard gates short-circuit; never averaged.
- Rust is introduced only in C8, only with benchmark evidence and owner approval, as **one** Railway service. Rust never
  authorizes, never exposes a public API, never writes ledger or acceptance rows.

## 7. AI (Capture scope only, ADR-0005)

- Allowed: on-device advisory detection (C6), server annotation proposals verified by humans (C9), automated QA evidence and
  routing (C10).
- Allowed by ADR-0006, within its limits: a deterministic model router, once a purpose has two approved models; structured
  context from existing tables; and two text-only LLM uses for staff in the operations console (C13, after C10).
- Not allowed without a new ADR: any other LLM use, VLM, agents, vector memory, model-generated text shown as instructions,
  training on contributor data.
- Every model: registry entry, artefact hash, rights reference for training data, evaluation report, rollback target.
  Activation requires AAL2 + recent TOTP and an audit event.
- Model output is untrusted: schema-validated, never executed, never converted to SQL, never selects tools, never writes
  QA decisions or ledger rows.
- Thresholds (grace, missing, recovery, cooldown, confidence) are never hardcoded and never invented; they come from
  published profiles backed by evaluation evidence (OD-C1). Without evidence, features stay disabled.

## 8. QA and earnings

- Final QA decisions only in the existing QA domain, with independent, conflict-checked human QA and sampling of
  auto-accepted items. Partial acceptance supported.
- Earnings only from `acceptance_records`, rates only from Work Order term versions or Official Project funding. Never
  hardcode or copy third-party rates. No "escrow"/"e-money" wording.

## 9. Privacy and rights

- No task release without the rights/consent gate (purpose, consent, bystander rules, prohibited scenes, audio policy,
  retention, training permission, export scope).
- Push payloads carry only an event type and a reference ID.
- Do not claim redaction/blurring is perfect.
- Raw data never becomes training data without recorded rights.

## 10. Testing and environments

- Automated checks only: unit, pgTAP, pytest, contract, worker, Android (JUnit/Robolectric/Compose/emulator),
  iOS (XCTest/XCUITest/simulator), local e2e harness.
- No staging. No real-user tests, pilots, field trials or live transactions. Physical-device evaluation only under the
  owner-authorized protocol OD-C1, with consenting team members and no customer data.
- Fixtures only inside tests. Never in production builds or runtime. Mockups are labelled "Contoh"/"Example".

## 11. Git and release

- Commit directly to `main` in small, phase-scoped commits (root AGENTS §10). No force-push, no history rewrite.
- No automatic deploy. Store releases, Railway service additions, production migrations and model activations each need
  explicit owner authorization and pinned, reviewed commits (full SHA).
- No secrets, keystores, provisioning profiles or signing keys in git. Signing material lives in the owner-controlled
  secret stores.

## 12. Reporting

Each phase report lists: changed files, migrations, endpoints, tests run with results, security notes, known gaps
(including UNVERIFIED items), open owner decisions, and the next verified step.
