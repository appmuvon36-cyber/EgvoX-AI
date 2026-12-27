# EgvoX Capture: Implementation Phases (C0–C13)

This plan adapts architecture §27 to the EgvoX repository. Rules for every phase:

- Each phase starts only after the owner authorizes it, and only after the previous phase's exit evidence is recorded
  (AGENTS §11).
- Evidence goes in `docs/engineering/CAPTURE_PHASE_Cxx.md`. It lists checks actually run, commands, results, date, commit
  SHA and gaps.
- Production migrations and deploys follow the existing release practice: commit to `main`, CI green, pin Railway to the
  full SHA, read-only probes, release evidence.

Legend: **Dep** = dependency, **Gate** = exit criterion, **Ev** = required evidence.

---

## C0: Existing system reconciliation (documentation and read-only)

- **Scope:**
  - inspect the live Supabase schema, grants, RLS, storage buckets and advisors (read-only);
  - inspect the FastAPI domains and Railway services by name only;
  - confirm or correct the table mapping in `CAPTURE_ENGINEERING_SPEC.md` §4;
  - list conflicts.
- **Deliverables:**
  - `CAPTURE_PHASE_C0.md` with the live-versus-repo diff;
  - an updated mapping;
  - a confirmed list of NEW tables.
- **Gate:** no duplicate identity, ledger, media or QA domain is proposed; every NEW table is justified.
- **Status:** done (2026-12-27), including the live read-only inspection. See `docs/engineering/CAPTURE_PHASE_C0.md`.

## C1: Product and contract foundation

- **Scope:**
  - JSON Schemas for Capture Profile, prompt catalog, QA Policy and the recording event log;
  - the canonical JSON and signing spec;
  - OpenAPI drafts for the C2–C5 endpoints;
  - the consent and rights checklist per task;
  - a threat model addendum.
- **Dep:** C0.
- **Gate:** contracts are versioned and reviewed; schema tests validate good and bad examples in CI.
- **Ev:** the schema test run, the reviewed OpenAPI diff, the threat model doc.

## C2: Native foundation

- **Scope:**
  - `apps/capture/android` and `apps/capture/ios` shells;
  - a token export script (design-system → Compose theme / iOS assets);
  - Supabase Auth sign-in through the existing auth flow;
  - Keystore/Keychain;
  - `capture_devices` migration + API + attestation verification;
  - an encrypted local DB;
  - navigation (Home / Tasks / Capture / Production / Earnings);
  - EN/ID strings;
  - a telemetry endpoint;
  - CI jobs (Gradle build + unit tests, Xcode build + XCTest on simulator).
- **Dep:** C1; OD-C2 for store identifiers (local builds can proceed with a placeholder bundle ID, documented).
- **Gate:** the same EgvoX account signs in on both apps; device revocation blocks API calls (proved by tests).
- **Ev:** CI runs, pgTAP for `capture_devices`, pytest authorization matrix.

## C3: Tasks, profiles, eligibility

- **Scope:**
  - `capture_profile_versions` (signed), `capture_tasks` and `capture_task_reservations` migrations;
  - release from a WO binding or an official work package;
  - the rights gate;
  - task list/detail/reserve/bundle endpoints;
  - console screens: Profiles, Tasks;
  - app screens: Tasks, Task detail, Pre-flight checklist, Consent/SOP acknowledgement.
- **Dep:** C2; OD-C5 and OD-C6 before releasing real tasks.
- **Gate:** only eligible, released tasks can start recording; the slot invariant is proved under concurrency (pgTAP + a
  pytest race test).
- **Ev:** migration validation, pgTAP, pytest, UI tests.

## C4: Native recording engine

- **Scope:**
  - CameraX and AVFoundation pipelines driven by the profile;
  - the recording state machine persisted locally;
  - interruption recovery;
  - encrypted staging;
  - metadata, including the per-frame sidecar (timestamps, dropped frames, exposure, IMU) of `CAPTURE_ENGINE_DESIGN.md` §11.3;
  - `capture_recordings` + `capture_recording_events` migrations + API;
  - `capture_sessions` extension.
- **Dep:** C3.
- **Gate:**
  - state-machine tests cover every transition;
  - interruption tests pass on emulator/simulator;
  - the supported device-matrix gate is **deferred to OD-C1** and recorded as UNVERIFIED.
- **Ev:** unit/instrumented test runs, pgTAP, pytest.

## C5: Upload and offline engine

- **Scope:**
  - the upload-session wrapper;
  - a TUS client with background transfer;
  - checksum verification (client and server);
  - an offline queue with backoff;
  - idempotent completion;
  - the Python worker's `integrity`/`probe` jobs;
  - console Processing monitor (read + requeue with audit).
- **Dep:** C4.
- **Gate:** interrupted uploads resume; duplicate completion creates no second media version or recording (pytest + e2e);
  checksum mismatch is rejected.
- **Ev:** e2e scenarios 2, 7, 8, 9, 13 and 16 in the local harness.

## C6: On-device capture intelligence (advisory)

- **Scope:**
  - the `model_versions` registry + console;
  - signed model bundle delivery;
  - frame sampler, detectors, tracker, blur/exposure;
  - required-object coverage state machine;
  - live overlay.
  - All of it ships **disabled by default**.
- **Dep:** C5; **OD-C1** for any threshold or enablement.
- **Gate:** state-machine and revocation tests pass; latency/precision/recall/thermal reports exist from the OD-C1 protocol
  before any profile enables detection.
- **Ev:** unit tests, a model-revocation e2e (scenario 17), the evaluation report.

## C7: Voice guidance

- **Scope:**
  - the prompt catalog (versioned, EN/ID);
  - native TTS;
  - priority/cooldown/hysteresis resolver;
  - audio-session handling;
  - visual + haptic fallback;
  - accessibility.
- **Dep:** C6; OD-C1; OD-C6.
- **Gate:** resolver unit tests; the false-prompt rate is measured under OD-C1 before enablement; TalkBack/VoiceOver checks
  pass.
- **Ev:** test runs, accessibility audit notes, the core acceptance test (PRD §9) steps 1–16 on device under OD-C1.

## C8: Media pipeline (Python first, Rust if justified)

- **Scope:**
  - frame extraction, normalization, temporal events;
  - derived private bucket;
  - job chaining with an outbox.
  - A benchmark decides whether the `egvox-media-worker` Rust service is needed. If it is, one Railway service, pinned to a
    full SHA.
- **Dep:** C5.
- **Gate:** crash/retry/duplicate tests pass; processing is idempotent; the Railway service is added only with recorded
  benchmark evidence and owner approval.
- **Ev:** worker tests, cargo test (if Rust), benchmark report.

## C9: Annotation engine

- **Scope:**
  - `inference_jobs` and `annotation_proposals`;
  - the inference worker (OD-C4);
  - proposal → Phase 12 annotation tasks;
  - split/merge editor additions in the web workspace;
  - version history.
- **Dep:** C8; OD-C4.
- **Gate:** human-verified annotation quality meets the project target set from evaluation evidence; proposals can never
  become accepted without human verification (tests).
- **Ev:** e2e scenario 10, the evaluation report.

## C10: Automated QA and human review

- **Scope:**
  - `capture_qa_policy_versions` and `capture_qa_evaluations`;
  - stages A–F;
  - routing into existing `qa_reviews`/`qa_review_items`;
  - a sampling policy for auto-accepted items;
  - app recording detail with decision class and reason codes;
  - the revision flow.
- **Dep:** C9 (stages that need annotations), C8 (others).
- **Gate:**
  - false acceptance/rejection is measured against ground truth (OD-C1);
  - hard gates are tested;
  - independent-QA conflict checks are tested.
- **Ev:** e2e scenarios 11, 12 and 14, the policy test suite.

## C11: Earning integration

- **Scope:**
  - capture-originated `acceptance_records` → ledger posting;
  - rate lookup from term versions or official funding (OD-C3);
  - earnings summary API;
  - app Earnings screen;
  - payout handoff to the existing workflow;
  - adjustments and disputes;
  - referral compatibility.
- **Dep:** C10; OD-C3.
- **Gate:** double-credit attempts fail (pgTAP + pytest, scenario 15); ledger balanced; full audit trail.
- **Ev:** test runs, a reconciliation report on synthetic test data.

## C12: Production readiness

- **Scope:**
  - security review;
  - privacy review;
  - load tests (local/CI);
  - monitoring;
  - incident runbooks;
  - store listings and data-safety declarations;
  - release checklist.
- **Dep:** C2–C11; OD-C2.
- **Gate:** the architecture §24.4 release gates are resolved or explicitly waived by the owner (waivers recorded); store
  release only with owner authorization.
- **Ev:** the release evidence document.

## C13: Staff LLM assistance (ADR-0006)

- **Scope:**
  - explanation of QA evaluations for reviewers;
  - draft task specifications from a staff brief;
  - text only, in the operations console, with a switch to turn it off.
- **Dep:** C10; the owner's choice of LLM provider and evaluation thresholds. C13 does not block C11, C12 or a release.
- **Gate:** the ADR-0006 evaluation plan passes, including the injection tests; QA, payment and publishing work with the
  feature off.
- **Ev:** the evaluation report, test runs, the provider's data terms.

---

## Dependency graph

```text
C0 → C1 → C2 → C3 → C4 → C5 ─┬→ C6 → C7
                              └→ C8 → C9 → C10 → C11 → C12
                                             └→ C13
```

C6 and C7 can proceed in parallel with C8, but both wait on OD-C1 before anything is enabled.
