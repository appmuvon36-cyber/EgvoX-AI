# ADR-0005: EgvoX Capture, a native Android/iOS capture app on the shared EgvoX platform

- Status: Accepted as the product baseline (owner request, 2026-12-27). Implementation is not authorized yet. Each Capture
  phase (C0–C12) starts only when the owner authorizes that phase.
- Scope: product revision on top of Master PRD v1.3. The owner supplied `EGVOX_CAPTURE_MASTER_SYSTEM_ARCHITECTURE.md`
  v1.0 (copied to `docs/capture/SOURCE_EGVOX_CAPTURE_MASTER_SYSTEM_ARCHITECTURE.md`). This ADR records how that architecture
  becomes part of the canonical EgvoX product, as AGENTS.md §1 and §11 require.
- Canonical documents created by this ADR:
  - `docs/capture/EGVOX_CAPTURE_MASTER_PRD.md` (Capture Master PRD v1.0, an annex of Master PRD v1.3)
  - `docs/capture/CAPTURE_ENGINEERING_SPEC.md`
  - `docs/capture/CAPTURE_IMPLEMENTATION_PHASES.md`
  - `docs/capture/CAPTURE_UI_UX_SPEC.md`
  - `docs/capture/AGENTS_CAPTURE.md`, referenced from AGENTS.md §15

## Context

The Marketplace already holds most of the domain that Capture needs. Inspected on 2026-12-27 at commit `4ba98e6`:

| Capability | Existing implementation |
|---|---|
| Identity and sessions | Supabase Auth, `profiles`, `organizations`, `user_role_assignments`, `verification_cases` |
| Task source | `work_orders`; official projects reach work orders through `workforce_allocations` and `official_engagements` |
| Capture specification | Phase 10 tables: `capture_specifications`, `capture_specification_versions` (immutable, sha256), `capture_sop_versions`, `work_order_capture_bindings`, `capture_acknowledgements`, `capture_sessions`, `capture_session_media` |
| Private media | Phase 09 tables: `media_upload_sessions` (TUS, `media-raw-private`), `media_files`, `media_file_versions` (immutable), `media_validation_results`, `media_processing_jobs` (lease queue), access grants and events |
| QA | Phase 11 tables: `qa_reviews`, `qa_review_items`, `qa_decisions`, `qa_reason_codes`, `acceptance_records`, `disputes` |
| Annotation | Phase 12 tables: `annotation_projects`, `annotation_schema_versions`, `annotation_tasks`, `annotation_submissions`, `annotation_reviews`, `annotation_acceptances` |
| Money | Phase 08/17 ledger (`post_ledger_transaction`, `ledger_*`), `payouts`, payout workflow, referral rewards triggered by acceptance |
| Devices and push | `device_push_tokens`, `push_deliveries` |
| Rights and compliance | `media_rights_declarations`, `rights_evidence_documents`, retention, DSR, legal holds |

The architecture document proposes the following. Each item conflicts with AGENTS.md or the PRD as written:

1. A separate native app built with Kotlin and Swift. AGENTS §5 names React Native Expo as the native stack, and AGENTS §3 requires Expo parity with the Web PWA.
2. On-device and server-side AI: detection, annotation proposals, automated QA, a model router, LLM/VLM and agents. AGENTS §1 says "No AI features in current scope unless the canonical PRD is formally revised."
3. Rust internal services. AGENTS §5 says avoid unnecessary Railway services.
4. A staging environment and pilot-derived thresholds. AGENTS §9 forbids staging and real-world trials.

## Decision

1. **Separate product, shared platform.** EgvoX Capture is a separate contributor app.
   - It shares the existing Supabase project, Supabase Auth, the FastAPI `/api/v1` boundary, private storage, QA, annotation, the ledger and payouts.
   - It adds no second user system, no second database, no second ledger and no Firebase source of truth.
   - Capture tables extend the Phase 09–12 domains. They do not duplicate them.
2. **Native stack.** Capture uses Kotlin + Jetpack Compose + CameraX on Android, and Swift + SwiftUI + AVFoundation on iOS.
   - Reason: frame-level camera control, real-time on-device inference, background upload and thermal control. A React Native bridge cannot meet these reliably.
   - AGENTS §3 Expo parity still applies to the Marketplace app (`apps/mobile`). It does not apply to Capture.
   - Capture keeps EgvoX brand parity through the shared design tokens (`packages/design-system/tokens.ts`). Its UX follows `CAPTURE_UI_UX_SPEC.md`.
3. **AI is authorized for Capture only, under guardrails, in stages.**
   - C6 (on-device detection, blur and exposure checks): advisory only. It never accepts or rejects work.
   - C9 (server-side vision models that propose annotations): proposals only. A human verifies them before acceptance.
   - C10 (automated QA checks): produce evidence and routing only. The final decision stays in the existing QA domain, and independent human QA is kept.
   - LLM/VLM assistance, the agent layer and pgvector memory (architecture §16–§19) are **not authorized** by this ADR. Each needs its own ADR (proposed ADR-0006) with an evaluation plan.
   - The Marketplace keeps the AGENTS §1 rule: no AI features.
4. **Rust services only when needed.**
   - Media probing and validation first extend the existing Python `media_pipeline` worker and `media_processing_jobs`.
   - A Rust worker is introduced in C8 only with measured evidence that Python cannot meet throughput or latency targets.
   - When introduced, it is **one** Railway service (`egvox-media-worker`): a single binary with worker roles, not eight services.
   - Rust never authorizes users, never exposes a public API and never writes ledger rows.
5. **No staging.** Environments are local/dev, CI (disposable), and production.
   - Mobile builds use local and CI builds plus store internal tracks for owner-only install checks. These run against no customer data.
   - Detection and prompt thresholds stay **unset** until results from the OD-C1 evaluation exist. Until then, voice and detection warnings ship disabled by default.
6. **Invariants carried over unchanged.**
   - No price in public listings.
   - No free-form chat: only structured clarification and system notifications.
   - Raw video is private, quarantined, and uploaded only for an authorized Work Order.
   - Upload does not transfer rights.
   - QA is independent.
   - Money uses integer minor units and an append-only ledger.
   - Recruitment Balance is not e-money, and no flow is called escrow.
   - Contributor rates come from Work Order terms or Official Project terms. They are never hardcoded and never copied from Atlas Capture.

## Owner decisions

| ID | Decision needed | Blocks |
|---|---|---|
| OD-C1 | **Decided 2026-12-27: allowed.** Consenting team members record on physical devices to build the ground-truth set and the device matrix, with no customer data, no transactions and no public pilot. The recordings measure and set thresholds and never train models. See `docs/capture/CAPTURE_EVALUATION_PROTOCOL.md` and AGENTS §15. | Still blocks: C6 and C7 thresholds and the C4 device matrix gate, until results exist |
| OD-C2 | Apple Developer and Google Play accounts for a second app (`ai.egvox.capture`), App Attest and Play Integrity enrolment | C2 store builds |
| OD-C3 | Production-unit basis. **Decided 2026-12-28: each Work Order keeps its own agreed `price_basis`.** No rate table, no amounts set here | C11 |
| OD-C4 | GPU inference host for C9 and C10. A new Railway service or an external provider needs a cost and data-processing review. | C9, C10 |
| OD-C5 | Minimum contributor age and prohibited-scene baseline per country. These must come from country legal configuration, never be invented. | C3 release of tasks |
| OD-C6 | Audio policy default (record audio or not) per task type | C3, C4 |

## Consequences

- AGENTS.md gains §15 "EgvoX Capture", which points to `docs/capture/AGENTS_CAPTURE.md`.
- Master PRD v1.3 gets a version-history line that references this annex. The Marketplace phase sequence (00–22) is unchanged.
- Capture phases are numbered C0–C12. Capture C0 reconciliation may run now, because it is documentation and read-only inspection.
- Every later phase needs owner authorization, migrations reviewed against the existing tables, and the evidence that AGENTS §11 requires.

## Options considered

| Option | Why it was not chosen |
|---|---|
| Build Capture inside the Expo Marketplace app | Camera, ML and background-upload limits. Mixing marketplace and field-instrument UX also increases risk. |
| Capture as a PWA | No reliable background upload or camera control. The architecture document excludes it. |
| A new Supabase project or Capture database | Breaks the single source of truth. Duplicates identity and ledger. |
| Eight Rust microservices from day one | Unjustified operational cost (AGENTS §5). Not needed before measured load. |
