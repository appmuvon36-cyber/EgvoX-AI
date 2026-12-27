# EgvoX Capture: Engine and Workflow Design

- Version 0.1, 2026-12-27. Status: **design for review**. Nothing here is implemented or enabled.
- Scope: the AI that ADR-0005 already authorizes, plus the workflow that runs it. That is on-device advisory detection
  (C6), voice guidance (C7), the media pipeline (C8), annotation proposals (C9) and automated QA evidence (C10).
- Out of scope: model router, LLM/VLM, agents and vector memory. See the proposal in
  [ADR-0006](../engineering/ADR-0006-capture-model-router-memory-llm.md).
- This document details `CAPTURE_ENGINEERING_SPEC.md` §7 and §8. Where it proposes something different, §1 says so. Each
  phase still starts only when the owner authorizes it.
- Reconciled against commit `8f8b5ca` and the C1 contracts of commit `90d9fbb` (`packages/json-schemas/capture`). The schemas
  define all field and event names. If this document differs, the schemas win.

---

## 1. Findings that change the plan

These come from reading the migrations and workers, not only the documents.

| # | Finding | Evidence | Resolution in this design |
|---|---|---|---|
| E-1 | The PRD (§4.1) and the job chain put annotation **before** QA. The database only accepts annotation tasks on media that QA has already accepted. | `annotation_task_guard()` in `20261201000100_phase12`: "only QA-accepted media can be annotated" | Keep the guard. Proposals are generated before QA and used as evidence. Human annotation tasks are created after footage acceptance (§6). PRD §4.1 needs a wording change when C9 starts. |
| E-2 | PRD §4.3 samples "automatically ACCEPTED" recordings, which reads as if the rest need no human. A QA decision cannot exist without a human reviewer assignment. | `qa_decisions.reviewer_user_id` and `assignment_id` are `not null`; `qa_decision_before()` checks the reviewer's active assignment | `ACCEPTED` is a routing class, not a decision. It selects a shorter human review (§7.3). |
| E-3 | The media worker sends every job type other than `validate` to `purge()`. A new job type would be marked `succeeded` without being run. | `run_media_worker()`; reproduced locally (§10) | Claim filtering by job type is deployed **before** the migration that adds job types (§5.4). |
| E-4 | A job whose worker keeps crashing is reclaimed forever and never reaches `dead_letter`. | `claim()` does not check `max_attempts` for expired leases; reproduced locally | §5.4. This already affects `validate` jobs. |
| E-5 | A worker that lost its lease can still complete the job while another worker runs it. | `finish()` does not check `lease_owner`; reproduced locally | §5.4. This already affects `validate` jobs. |
| E-6 | The spec adds `integrity` and `probe` jobs, but `validate` already recomputes SHA-256, probes the file and scans for malware. | `validate_version()` in `media_pipeline.py` | Do not add either job. `validate` stays the single entry gate (§5.1). |
| E-7 | A recording becomes submittable as soon as `validate` passes, and a review item's technical results are frozen at submission. Evidence that arrives later could never be attached. | `media_file_versions` → `human_review`; `qa_review_item_guard()` | Submission waits for evidence with a bounded deadline (§7.2). |
| E-8 | Hand keypoints cannot be verified by a human today. | `annotation_service_types.human_hand_pose` is inactive: "The workspace has no keypoint tool" | C9 proposes hands as boxes and segments only. |
| E-9 | Railway has no GPU instances. | [Railway guide](https://railway.com/guides/ai-api-hosted-inference), updated 2026-11-24 | OD-C4 cannot be answered with "a GPU service on Railway". Options are in §6.3. |
| E-10 | The detection state machine does not say what happens between `grace_ms` and `missing_threshold_ms`, or when an object never appears. | PRD §6.3 | Defined in §3.2. |

---

## 2. Components and authority

```text
DEVICE (advisory only)                         SERVER (evidence only)                     HUMAN (decides)
camera → sampler → detectors → tracker         validate → frames → normalize → temporal
              ↓                                              ↓
     coverage state machine                          infer → propose → auto_qa ─────────→ Phase 11 QA review
              ↓                                              ↓                                   ↓
     prompt resolver → TTS / banner / haptic         annotation_proposals                 acceptance_records → ledger
              ↓                                              ↓                                   ↓
     event log ─────── uploaded, untrusted ──────→ prompt/coverage context       Phase 12 annotation tasks (after acceptance)
```

| Component | May write | Must never write |
|---|---|---|
| Device engine | Local event log | Any acceptance, coverage or quality claim that the server treats as fact |
| Media worker | Derived artefacts, `media_processing_jobs`, validation results | QA decisions, ledger, authorization data |
| Inference worker | `inference_jobs`, `annotation_proposals` | `annotation_submissions`, `qa_*`, `acceptance_records`, ledger |
| Auto-QA evaluator | `capture_qa_evaluations` | `qa_decisions`, `qa_review_items` status, `acceptance_records`, ledger |
| Human reviewer, through FastAPI | `qa_decisions` | — |

These limits are database grants, not conventions. The inference and evaluation roles get a new NOLOGIN role each, without
any grant on the forbidden tables. pgTAP proves every "must never write" cell.

FastAPI `/api/v1` stays the only client API. Workers expose no public endpoint.

---

## 3. On-device engine (C6)

### 3.1 Pipeline

1. **Sampler.** Takes frames at `sample_hz` from the profile. It keeps only the newest frame. If inference is slow, frames
   are skipped, never queued. Recording always has priority over inference.
2. **Quality checks.** Blur and exposure, on the same sampled frames.
3. **Detectors.** Required objects and hands, from the signed model bundle.
4. **Tracker.** Gives each object a stable identity between detections.
5. **Coverage state machine.** One instance per required object (§3.2).
6. **Prompt resolver.** C7 (§4).

Android and iOS implement steps 5 and 6 as pure functions of `(state, event, profile)` with an injected monotonic clock. They
have no camera or model dependency, so both platforms can run the same C1-style JSON test vectors on CI. This is the main
protection against the two apps behaving differently.

### 3.2 Coverage state machine

Every threshold comes from the published profile. Validation rejects a profile unless
`0 < grace_ms <= missing_threshold_ms` and `recovery_ms > 0`. "Absent for" counts only time during which the detector was
healthy.

| From | Condition | To | Effect |
|---|---|---|---|
| UNKNOWN | object detected | VISIBLE | — |
| UNKNOWN | absent for ≥ `missing_threshold_ms` since the recording or segment began | MISSING | `object_missing`, cause `never_seen`; request prompt |
| VISIBLE | object not detected | GRACE | start absence timer; no UI change |
| GRACE | object detected | VISIBLE | clear timer |
| GRACE | absent for ≥ `grace_ms` | GRACE | overlay shows "searching"; no prompt |
| GRACE | absent for ≥ `missing_threshold_ms` | MISSING | `object_missing`, cause `lost`; request prompt |
| MISSING | still absent and the prompt cooldown has passed | MISSING | request prompt again |
| MISSING | object detected | RECOVERING | start presence timer |
| RECOVERING | object not detected | MISSING | clear presence timer; no new prompt unless the cooldown has passed |
| RECOVERING | present for ≥ `recovery_ms` | VISIBLE | `object_recovered`; clear the warning |

Only MISSING and stable recovery are logged. The other transitions are not evidence and are not uploaded. Falling back from
RECOVERING to MISSING logs nothing, because the object never counted as recovered.

**Detector unavailable.** "No result" is different from "object not there". When inference is stale, throttled or stopped, the
engine:

- freezes every timer and keeps the current state;
- shows that guidance is degraded instead of showing old boxes as live;
- emits `guidance_degraded`, and `guidance_restored` when it recovers;
- never prompts about a missing object during that time.

After a recording pause, all objects return to UNKNOWN and the absence timer restarts.

### 3.3 Thermal and load behaviour

Degradation steps, in order: lower the sampling rate, stop non-required detectors, stop all inference. Recording quality is
never reduced to keep inference running. The step limits are profile values and stay unset until OD-C1. Recording stops only
if a published task policy says that live detection is mandatory.

### 3.4 Model bundle

- The app loads a model only if the signed manifest verifies, the file hash matches, the runtime is compatible and the
  version is not revoked.
- Revocation reaches the device at the next sync. A recording in progress finishes on the loaded model and logs its version.
- The previous approved version is kept for rollback.
- If no usable model exists, detection is off and the app says so. Recording still works.

### 3.5 Candidate models

Candidates for the OD-C1 evaluation, not a selection. Licences were checked on 2026-12-27.

| Candidate | Role | Licence | Notes |
|---|---|---|---|
| [RF-DETR Nano, LiteRT build](https://huggingface.co/litert-community/RF-DETR-Nano-LiteRT) | Objects | Apache-2.0 | The publisher reports full GPU execution on a Pixel 8a, and about 26 ms per frame summed over its two graphs on a Galaxy S26. About 56 MB. |
| [D-FINE-S, LiteRT build](https://huggingface.co/litert-community/D-FINE-S-LiteRT) | Objects | Apache-2.0 | The publisher says it is not real-time on a Pixel 8a. Better suited to server use. |
| [MediaPipe Hand Landmarker](https://developers.google.com/edge/mediapipe/solutions/vision/hand_landmarker) | Hands | To be confirmed for the model file | Official Android and iOS tasks; 21 keypoints and handedness. Google reports 12 to 17 ms on a Pixel 6. |
| Ultralytics YOLO family | Objects | **AGPL-3.0 or a paid licence** | The [vendor](https://www.ultralytics.com/license) requires a paid Enterprise licence for closed-source commercial use, including fine-tuned models. Do not use without an owner decision. |

Published benchmarks are not acceptance evidence. General models are trained on common categories and will not know a
project-specific `target_component`. That needs fine-tuning on footage with recorded training rights. Contributor
recordings are not training data (AGENTS_CAPTURE §7).

iOS needs its own runtime comparison (Core ML against LiteRT) in C6. The same model on two runtimes is two registry entries
with separate evaluations.

---

## 4. Voice guidance (C7)

The resolver turns warnings into at most one prompt at a time. Rules, applied in order:

1. The state machine makes no request while guidance is disabled by the profile or the detector is degraded.
2. Drop it if the same prompt key is inside its own cooldown, or the global cooldown is active.
3. A higher priority replaces a waiting lower one. A prompt that is already speaking is interrupted only by a critical
   recording failure.
4. Re-check the condition just before speaking. If the object has returned, drop the prompt.
5. Resolve the text from the signed catalog, in the user's language. If the key or language is missing, show the visual
   warning and log it. Text is never generated.
6. If audio is muted, routed elsewhere or not allowed by the audio policy (OD-C6), use the banner and haptic only.

Every request ends in exactly one event, `prompt_shown` or `prompt_suppressed`:

| Situation | Event | Cause or channels |
|---|---|---|
| Spoken or shown | `prompt_shown` | `voice`, `visual`, `haptic` as actually used |
| Rule 2 | `prompt_suppressed` | `cooldown` |
| Rule 3 | `prompt_suppressed` | `higher_priority_active` |
| User turned prompts off | `prompt_suppressed` | `muted_by_user` |
| Rule 6, and no other channel is available | `prompt_suppressed` | `audio_policy` |
| Rule 4 | `prompt_suppressed` | **Not in the C1 schema yet.** `condition_cleared` is requested. |

Without the suppressed events, the false-prompt rate in PRD §9 cannot be measured.

---

## 5. Workflow orchestration (C8)

### 5.1 Job graph

```text
validate (existing: checksum, probe, malware)
   └─ frames ─┬─ normalize ─ temporal ─┐
              └─ infer ────────────────┴─ auto_qa
```

- The queue is `media_processing_jobs`. There is no second queue, workflow engine or pgmq.
- A stage is added only when its phase is active. Until C9, `infer` does not exist and `auto_qa` depends on `temporal` only.
- `auto_qa` runs when all its inputs have finished **or failed permanently**. Missing inputs become explicit
  `not_evaluated` results. They never count as a pass.
- Non-Capture media (Marketplace uploads) stops after `validate`, as today. The graph starts only for a version that is
  linked to a `capture_recordings` row.

### 5.2 Advancing the workflow

When a job succeeds, the worker runs one transaction: record the output, mark the job `succeeded`, insert the next jobs. The
unique `idempotency_key` makes the insert safe to repeat.

The engineering spec also asks for an outbox row per job. The queue lives in the same database as the results, so the
transaction already gives that guarantee. An outbox is only needed for events that leave the database, such as push, and
those already use `push_deliveries`. This design therefore drops the outbox.

Workflow state is derived from job rows. There is no separate workflow table that could disagree with the queue.

A reconciliation pass runs with the existing `enqueue_due()` and inserts any missing next job. It covers a crash or a
deploy that adds a stage.

### 5.3 Additive columns

Proposed for `media_processing_jobs`, all nullable so existing rows stay valid. The phase that creates them decides the
final names.

| Column | Purpose |
|---|---|
| `recording_id` | Link to the recording |
| `pipeline_version` | Version of the job graph and its parameters |
| `input_sha256` | Hash of the canonical list of input artefacts and versions |
| `parent_job_id` | Trace of what enqueued this job |
| `correlation_id` | From the upload's `X-Request-ID` |
| `deadline_at` | Used by the evidence deadline (§7.2) |

Idempotency key: `capture:{job_type}:{version_id}:{pipeline_version}:{first 16 characters of input_sha256}`. A re-run with
the same inputs is a no-op. A new model or policy version changes the inputs, so it creates a new job and new artefacts
without overwriting the old ones. An admin requeue resets a dead-letter job with an audit event. It does not create a copy.

### 5.4 Queue rules

Required before any new job type exists:

1. **Claim by type.** A worker claims only the job types that it has handlers for. An unknown type raises an error. It never
   falls through to `purge`.
2. **Deploy order.** First the worker that filters by type, then the migration that widens the `job_type` check, then the
   worker that handles the new type.
3. **Poison jobs.** An expired lease at `max_attempts` goes to `dead_letter`, with an alert.
4. **Fencing.** Complete, retry and heartbeat updates require `lease_owner = me and status = 'running'`. If no row matches, the
   worker discards its result and rolls back.
5. **Heartbeat.** Long jobs extend their lease. The lease length is per job type, not one fixed 30 minutes.
6. **Backoff** with jitter. The current backoff has none.
7. **Fairness.** Purge and validate must not wait behind long inference jobs. Each worker role claims its own types.

### 5.5 Cancellation

Consent withdrawal, task revocation or a rights block sets waiting jobs to `cancelled`. Running jobs check before they
persist output and discard it. The recording's evaluation becomes `POLICY_BLOCKED`. Retention, legal hold and DSR rules of
Phase 17 stay in charge of deletion.

### 5.6 Derived artefacts

`media-derived-private` holds frames and normalized video. Each object has a registry row with its source version, job,
hash and size. Derived objects contain the same personal content as the source. So they:

- are purged with their source, and earlier if the policy says so;
- respect legal holds on the source;
- are included in DSR handling;
- are readable only through the same short-lived, audited grants.

The current `purge()` deletes only the raw object. C8 is not complete until derived purge is tested.

### 5.7 Where it runs

The current media worker runs as a task **inside the API process** (`backend/app/main.py`). Decoding video there would
compete with user requests, so frame extraction needs its own process.

Recommendation, following the owner's guidance on 2026-12-27 that a new backend service may use Rust:

- `validate` and `purge` stay in the existing Python worker, with the §5.4 fixes.
- If the C8 benchmark supports it and the owner approves, C8 adds one Railway service, `egvox-media-worker`, in Rust, with FFmpeg run as an isolated subprocess. It owns `frames`,
  `normalize`, `temporal`, and later the dispatch of `infer`.
- It connects with its own restricted database role, and has no public endpoint. It claims jobs from the same queue.
- The `auto_qa` rules stay in Python next to `backend/domains/qa/rules.py`, so technical checks have one implementation.

This matches the Rust decision in `docs/engineering/CAPTURE_PHASE_C0.md` §2.

---

## 6. Annotation proposals (C9)

### 6.1 Flow

1. `infer` runs an approved model version on frames of one immutable media version.
2. Output is validated and stored in `inference_jobs` and `annotation_proposals`. Invalid output fails the job. It is never
   repaired silently.
3. Proposals serve as evidence for `auto_qa`.
4. A human QA reviewer accepts the footage in Phase 11.
5. Annotation tasks are created in Phase 12, as the guard requires. The matching proposal is offered as a starting **draft**.
6. The annotator edits and submits. The submission is the human's. An independent reviewer decides, as today.

A proposal cannot become accepted by itself, because no code path writes a submission without a human actor. C9 tests prove
it at the grant level.

### 6.2 Proposal contract

- The payload uses the Phase 12 item structure and, after conversion, must pass `validate_data()` against the task's schema version. The
  schema's labels are the only labels allowed.
- The proposal envelope uses integers only: confidence in permille, as in C1, and box coordinates in parts per million. They
  are converted to the 0..1 values of Phase 12 when a draft is created. C9 adds the schema.
- Side data that Phase 12 does not have goes next to the payload: confidence per item, evidence frame times, model version,
  runtime, input hash, frame sampling parameters.
- Supported geometries: segment, box, classification. Captions need an LLM/VLM and are out of scope. Keypoints wait for a
  workspace tool (E-8).
- Phase 12 allows 5,000 items per task. Dense per-frame boxes on long clips exceed that, so proposals use keyframes and the
  task's time range is split first.
- Reviewers see which items came from a model. The share of proposed items that humans change is recorded per model version.
  It is the main quality signal, and it also shows when people accept proposals without looking.

### 6.3 Inference host (OD-C4)

| Option | Consequence |
|---|---|
| External GPU provider | Footage frames leave the platform. Needs a data-processing agreement, a region decision, deletion terms and a no-training clause. |
| CPU inference in the Railway worker | No third party. Railway advises against it for request serving. It may be enough for offline batches of sampled frames; only a benchmark can tell. |
| No server inference yet | C9 waits. C10 stages A, B and F still work. |

Recommendation: benchmark CPU batch inference first, because it needs no new data processor. If an external host is chosen:

- it receives short-lived URLs for single derived frames, or the frame bytes. It never receives raw video, user IDs,
  database credentials or storage keys;
- results come back to the dispatcher, which validates and writes them;
- each project has a budget, and jobs stop when it is used up.

---

## 7. Automated QA evidence (C10)

### 7.1 Stages

| Stage | Source | Available from |
|---|---|---|
| A. File integrity | Existing `media_validation_results` | now |
| B. Technical quality | Existing `technical_checks()`, plus blur, exposure and duplicate frames from `frames` | C8 |
| C. Visual evidence | Server inference: required objects and hands | C9 |
| D. Semantic compliance | Required action order from `temporal` and inference | C9; `not_evaluated` before |
| E. Annotation quality | Schema checks on proposals. For human annotation, the Phase 12 review | C9 |
| F. Governance | Consent, rights declaration, task window, device revocation, duplicate media hash | C10 |

The device event log is context for the reviewer. No stage may use it as proof that an object was visible (FR-C-44).

### 7.2 Evidence timing

When a recording passes `validate`, an evidence deadline starts. Its length comes from the QA Policy; the C1
schema has no field for it yet, so C10 adds one. The contributor can submit
the recording when the evaluation is finished or the deadline has passed. With a passed deadline the class is
`REVIEW_REQUIRED` with reason `evidence_unavailable`. So a slow or broken pipeline never blocks a contributor's payment and
never lets a recording skip review.

At submission, `technical_results` stores the evaluation ID and its class. Later evaluations are visible to the reviewer by
media version, but do not change the frozen item.

### 7.3 Decision class

Each rule returns `pass`, `fail` or `not_evaluated`, with the measured value, the policy threshold, the evidence reference and
the component version. The class is the **first match** in this order:

| Order | Condition | Class |
|---|---|---|
| 1 | A hard gate with `on_fail: POLICY_BLOCKED` fails | `POLICY_BLOCKED` |
| 2 | A hard gate with `on_fail: PROCESSING_FAILED` fails, or the pipeline could not evaluate the file | `PROCESSING_FAILED` |
| 3 | A gate with `on_fail: REJECTED` fails | `REJECTED` (recommendation; a human decides) |
| 4 | A gate with `on_fail: REVISION_REQUIRED` fails | `REVISION_REQUIRED` (recommendation; a human decides) |
| 5 | A gate with `on_fail: REVIEW_REQUIRED` fails, or any enabled gate is `not_evaluated` (`routing.inconclusive`) | `REVIEW_REQUIRED` |
| 6 | Every enabled gate passed | `ACCEPTED` (fast review) |

- In the C1 schema a `hard` gate can only give `POLICY_BLOCKED` or `PROCESSING_FAILED`. Failures of the content itself, such as
  a missing required object, are `soft` gates. They still decide the class on their own and are never averaged.
- There is no overall score. If one is added later for sorting the queue, it cannot change the class.
- `PROCESSING_FAILED` is our failure, not the contributor's. It uses no revision allowance.
- `REJECTED` and `REVISION_REQUIRED` map to the existing active `qa_reason_codes`. The schema checks
  only the format of a code, so the server must check it against the table when a policy is published (C10).
- "Fast review" means the reviewer sees the evidence summary first and may decide a batch at once. A
  policy field, to be added in C10, sets the share that gets a full review. That share and all thresholds stay unset until OD-C1.
- Reviewers of a random sample do not see the automated class before they decide. Otherwise the false-acceptance rate would
  measure agreement with the machine.

### 7.4 Reproducibility

`capture_qa_evaluations` stores the policy version, the pipeline version, all model versions, the input hashes and the rule
results, with a canonical hash. The same inputs must give the same class. A test runs this twice.

---

## 8. Failure behaviour

| Failure | Result |
|---|---|
| Device model missing, revoked or invalid signature | Detection off, stated in the UI. Recording works. |
| Device too hot | Inference reduced, then off. Recording continues. |
| Worker crash | Lease expires, another worker resumes, attempts are bounded. |
| Inference host down | Retry with backoff, then dead letter. `auto_qa` continues with `not_evaluated`. |
| Model output fails validation | Job fails. Output is kept for diagnosis without personal data. No proposal. |
| Model revoked after use | Affected proposals and evaluations are found by model version and flagged. Finalized decisions change only through `disputes`. |
| Consent withdrawn | §5.5 |

---

## 9. Work per phase

| Phase | Engine work | Blocked by |
|---|---|---|
| C1 | Delivered in `90d9fbb`: integers only, confidence in permille, event types, policy gates. Open request: suppression cause `condition_cleared` | — |
| C5 | Queue fixes §5.4 (E-3, E-4, E-5). E-4 and E-5 can be fixed now, as they affect the running worker | — |
| C6 | §3, model registry, shared test vectors | OD-C1 for thresholds and enablement |
| C7 | §4 | OD-C1, OD-C6 |
| C8 | §5, derived bucket and purge | Backend decision on the service |
| C9 | §6 | OD-C4 |
| C10 | §7 | OD-C1 for thresholds |

Tests that every phase adds: one per row of the tables in §3.2 and §7.3, one per suppression reason in §4, one per queue
rule in §5.4, and pgTAP for each "must never write" cell in §2.

---

## 10. Evidence and gaps

**Run on 2026-12-27**, on a disposable local PostgreSQL 16, with the real `media_processing_jobs` definition from the Phase 09
migration, stub parent tables, and the real `claim()`, `purge()` and `finish()` from `media_pipeline.py`. The `job_type` check
was widened locally, as C8 would do.

| Check | Result |
|---|---|
| `frames` job, sent to `purge()` as the worker loop does | Finished as `succeeded`; nothing was processed (E-3) |
| `validate` job with `max_attempts = 2` and five expired leases | `attempt_count` reached 5; never `dead_letter` (E-4) |
| Stale worker calls `finish()` while a second worker holds the lease | Job became `succeeded` (E-5) |

E-1, E-2, E-6, E-7 and E-8 were established by reading the code.

**UNVERIFIED:** all device performance, accuracy and thermal behaviour (OD-C1); CPU inference throughput on Railway; the live
database, which this work did not inspect; the licence of the MediaPipe hand model file; the training-data rights of every
candidate model.
