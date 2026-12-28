# EgvoX Capture: Engine and Workflow Design

- Version 0.2, 2026-12-27 (adds §11, movement coverage). Status: **design for review**. Nothing here is implemented or enabled.
- Scope: the AI that ADR-0005 already authorizes, plus the workflow that runs it. That is on-device advisory detection
  (C6), voice guidance (C7), the media pipeline (C8), annotation proposals (C9) and automated QA evidence (C10).
- Out of scope: model router and LLM, which are covered by the accepted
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
| E-11 | A storage failure, or any unexpected error, during validation left the version in `technical_validation`. The retry skipped it and the job became `succeeded`, so the video never reached QA. | `validate_version()` returned early for any status but `quarantined`; reproduced locally | Fixed on 2026-12-27 (§5.4). |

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
2. **Quality checks.** Light and camera stability (§3.6).
3. **Detectors.** Required objects and hands, from the signed model bundle. The hand requirement is in §11.3.
4. **Tracker.** Gives each object a stable identity between detections.
5. **Coverage state machine.** One instance per required object (§3.2).
6. **Prompt resolver.** C7 (§4).

Android and iOS implement steps 5 and 6 as pure functions of `(state, event, profile)` with an injected monotonic clock. They
have no camera or model dependency, so both platforms can run the same C1-style JSON test vectors on CI. This is the main
protection against the two apps behaving differently.

**Where the analysis frames come from.** The recorded video never passes through analysis code, and its path is the same whether
analysis is on or off. Otherwise switching a check on would change colour, heat and sharpness of the delivered data.

- **Android.** The encoder keeps its own camera stream. A third camera stream for analysis is not guaranteed: CameraX refused it on
  both test emulators. So the app receives the **screen** stream itself in a `SurfaceTexture`,
  draws it to the screen, and at `sample_hz` also draws a small copy that it reads back without waiting for the GPU. That stays at two camera streams.
  - This drawing step is used only when a check or a detector is enabled, at preparation and never during a recording. If it fails,
    analysis is unavailable and recording continues.
  - The time of a sample is the camera timestamp of the preview frame, converted to the recording clock. It may differ from the nearest
    video frame, so an event is matched by time and never by frame number.
  - The copy has to show the field of view of the video. Preview and video therefore use the same aspect ratio and crop. If that cannot be
    confirmed for a camera, `framed`, `too_dark` and `too_bright` are unavailable, because they judge the whole picture.
  - The copy is RGB. Luma for §3.6 is `(54 R + 183 G + 19 B + 128) div 256`, already on the full range.
  - Not a CameraX `CameraEffect`: the app's encoder is also a `Preview` use case, and CameraX 1.7.0 would merge both into one stream through
    the GPU, including the recorded video (found by the Android work in the CameraX source).
  - Rejected: splitting one stream on the GPU to screen and encoder (it changes the recorded data), and analysis only on phones that allow
    three streams (few phones, and thresholds would be measured on a different set than they are used on).
- **iOS.** A video data output gives frames next to the recording; the same rule applies: analysis works on a copy.
- **Unverified until OD-C1 runs on phones:** heat and dropped frames with this step on, and the match of the two fields of view.

### 3.2 Coverage state machine

Every threshold comes from the published profile. Validation rejects a profile unless
`0 < grace_ms <= missing_threshold_ms` and `recovery_ms > 0`. "Absent for" counts only time during which the detector was
healthy.

| From | Condition | To | Effect |
|---|---|---|---|
| UNKNOWN | object detected | VISIBLE | — |
| UNKNOWN | absent for ≥ `missing_threshold_ms`, counted from the first absent result of the recording or segment | MISSING | `object_missing`, cause `never_seen`; request prompt |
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

**Time rules.** [MODEL_BUNDLE.md §6](../../packages/json-schemas/capture/MODEL_BUNDLE.md) defines how timers count. It
includes these three rules:

- The time of a result is the capture time of its frame on the recording clock, not the moment inference finished. A result
  whose frame is older than the last one used is dropped.
- An interval longer than the profile value `detection.max_result_gap_ms` counts as an outage, even if the engine declared none.
  Otherwise two "absent" results around an undeclared stall count the whole stall as absence and raise a false `object_missing`.
- `missing_ms` is elapsed time and includes outages. The server subtracts the `guidance_degraded` periods. An open missing period
  ends at an interruption or at the end of the recording, because no `object_recovered` follows there.

### 3.3 Thermal and load behaviour

Degradation steps, in order: lower the sampling rate, stop non-required detectors, stop all inference. Recording quality is
never reduced to keep inference running. The step limits are profile values and stay unset until OD-C1. Recording stops only
if a published task policy says that live detection is mandatory.

### 3.4 Model bundle

Contract, usability rules and shared vectors: [MODEL_BUNDLE.md](../../packages/json-schemas/capture/MODEL_BUNDLE.md).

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

### 3.6 Image quality checks

Exact rules and shared vectors: [IMAGE_QUALITY.md](../../packages/json-schemas/capture/IMAGE_QUALITY.md).

They need no model, so they have their own profile section `quality` and work while `detection.enabled` is false. Each check is
optional and runs its own instance of the §3.2 machine: a bad sample is `absent`, a good one is `detected`. The warning starts after
`onset_ms` of bad samples (in place of `missing_threshold_ms`) and ends after `clear_ms` of good ones (in place of `recovery_ms`).
There is no grace state to show.

| Check | A sample is bad when |
|---|---|
| `too_dark` | At least `pixels_permille` of the pixels have luma ≤ `luma_max` |
| `too_bright` | At least `pixels_permille` of the pixels have luma ≥ `luma_min` |
| `camera_unstable` | The root mean square of the gyroscope speed over the last `window_ms` is at least `speed_mrad_s` |

- Luma is the 8-bit SDR luma plane of a small copy of the sampled frame ([size rule](../../packages/json-schemas/capture/IMAGE_QUALITY.md)), on the full range 0 to 255. Video-range input (16 to 235) is converted first.
  Pixels with x and y divisible by 4 are counted. Other formats make the check unavailable.
- A share of pixels is used instead of the mean, because automatic exposure pulls the mean to the middle and hides a lost area.
- Stability uses the samples of the sidecar, so it needs `sensors.imu`. Without a gyroscope sample in both halves of the window the
  check is unavailable. It measures turning, including a fast deliberate pan; it does not see sideways shaking. Head and chest
  mounts move more, so its limit must be evaluated per mounting.
- Comparisons use integers: `bad × 1000 ≥ pixels_permille × counted`, and the sum of squares against `speed² × samples`. Both apps then
  agree on every vector.
- Warnings are logged as `quality_warning` and `quality_recovered`. They are advice; the server measures every frame itself (§11.4).
- All limits stay unset until measured with the OD-C1 recordings.
- **Blur stays open.** Sharpness measures depend on scene texture and resolution, so a plain table looks blurred. The evaluation has to
  choose the measure first. It has no prompt trigger today; the event kind `blur` stays reserved.

---

## 4. Voice guidance (C7)

Exact rules and shared vectors for both apps: [PROMPTS.md](../../packages/json-schemas/capture/PROMPTS.md). It wins where this section is
less precise.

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
| User turned the voice off | `prompt_shown` | without `voice`; `muted_by_user` stays reserved |
| Rule 6, and no other channel is available | `prompt_suppressed` | `audio_policy` |
| Rule 4 | `prompt_suppressed` | `condition_cleared` |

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

Required before any new job type exists. **Implemented on 2026-12-27** in `backend/workers/media_pipeline.py`: rules 1, 3, 4,
5 (heartbeat; one lease length for now) and 6. They are tested in `backend/tests/test_media_queue.py`. The alert of rule 3 is an
error log, `media_job_dead_letter`. Rule 7 waits for the new job types of C8. Live since 2026-12-28.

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

### 5.8 Frame analysis (C8, implemented)

`backend/domains/capture/analysis.py` reads one validated video from disk and writes files. It has no database, storage or network
access. `frames`, `normalize` and `temporal` of §5.1 are one job, `analyse`, so the video is downloaded and decoded once. Per frame,
`signals.jsonl` holds integers only:

| Field | Meaning |
|---|---|
| `pts_us` | Time in the video, first frame 0 |
| `luma` | 5th, 50th and 95th percentile of brightness, 0 to 255 |
| `sharpness` | Variance of the Laplacian. Depends on the scene, so compare only within one recording |
| `repeat` | Identical to the frame before |
| `fast`, `slow` | Comparison with the frame before, and with the one 0.25 s earlier for slow movement: shift of the whole picture, strongest remaining change, its cell, median change |
| `exposure_us`, `turn_mrad_s` | From the phone's sidecar, only when its frame count equals that of the video |

- It also writes `proxy.mp4`: at most 960 pixels, no sound, no tags, same frame times. Still pictures are off until a C9 model needs them.
- It sets no limits and gives no verdict. The ledger status (§11.5) needs limits measured with the OD-C1 recordings.
- **Limits of the method.** Only a shift of the whole picture is removed. Turning, zooming and walking leave change everywhere, which
  `motion_median` shows. A hand that does not move, or moves without changing the picture, is not seen.
- **Evidence.** Generated videos only: a 100 ms movement in the middle and in two corners was found at the right frames and place.
  Accuracy on real recordings is not measured. One minute of synthetic 1080p H.264 at 30 fps took 43 s on one CPU and 24 s on two, in a
  cloud container, not on Railway.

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

- The payload uses the Phase 12 item structure and, after conversion, must pass `validate_data()` against the task's schema version, except for
  required attributes, full coverage and the minimum item count, which the annotator completes. The
  schema's labels are the only labels allowed.
- The proposal envelope uses integers only: confidence in permille, as in C1, and box coordinates in parts per million. They
  are converted to the 0..1 values of Phase 12 when a draft is created. The schema and the conversion are in
  [ANNOTATION_PROPOSAL.md](../../packages/json-schemas/capture/ANNOTATION_PROPOSAL.md).
- Side data that Phase 12 does not have goes next to the payload: confidence per item, evidence frame times, model version,
  runtime, input hash, frame sampling parameters.
- Proposals are checked against the movement ledger (§11.5), so movement without a proposal reaches a human.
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

Movement metrics for stages B, C, D and E are in §11.7.

The device event log is context for the reviewer. No stage may use it as proof that an object was visible (FR-C-44).

### 7.2 Evidence timing

When a recording passes `validate`, an evidence deadline starts. Its length is `routing.evidence_deadline_minutes` in
the QA Policy. The contributor can submit
the recording when the evaluation is finished or the deadline has passed. With a passed deadline the class is
`REVIEW_REQUIRED` with reason `evidence_unavailable`. So a slow or broken pipeline never blocks a contributor's payment and
never lets a recording skip review.

Evaluations stay in their own table and are never copied into `technical_results`. The reviewer gets the newest one of the media version as
`capture_evaluation` of the item. A later evaluation adds a row and changes neither an earlier one nor the item.

A recording whose task has a QA policy can also be submitted without any evaluation, once the deadline has passed. The reviewer then
still gets a `capture_evaluation`, so that it does not look like a Marketplace file: `id` and `created_at` null, `full_review` true, `hidden`
false, `class` `REVIEW_REQUIRED`, `reason_codes` `["evidence_unavailable"]`, `gates` empty, and the `policy_version_id` of the task.
It is not stored. An evaluation that arrives later takes its place.

The contributor is a party to the review, so the existing QA routes answer them too. The server never gives them an evaluation, also when the
same account has a QA role, and `technical_outcome` never depends on it. It also leaves out who reviewed or
decided: `reviewer_user_id`, and `assigned_to` and `decided_by` of a dispute. The specification checks of Phase 11 stay visible.
This has to be live before the first evaluation is attached.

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
- A class is advice in every case. A failed hard gate does not change the recording and does not stop the contributor from submitting; a person
  decides, and accepting such a recording needs a documented tolerance. Otherwise a contributor could lose pay to a machine without a review or a dispute.
- There is no overall score. If one is added later for sorting the queue, it cannot change the class.
- `PROCESSING_FAILED` is our failure, not the contributor's. It uses no revision allowance.
- `REJECTED` and `REVISION_REQUIRED` map to the existing active `qa_reason_codes`. The schema checks
  only the format of a code, so the server must check it against the table when a policy is published (C10).
- "Fast review" means the reviewer sees the evidence summary first and may decide a batch at once.
  `routing.full_review_permille` sets the share that gets a full review. That share and all thresholds stay unset until OD-C1.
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
| C1 | Delivered in `90d9fbb` and `a06bbcf`: integers only, confidence in permille, event types, policy gates. | — |
| C4 | Recording sidecar, §11.3: it cannot be rebuilt after the recording | — |
| C5 | Queue fixes §5.4 (E-3, E-4, E-5, E-11): done, live since 2026-12-28 with `egvox-api` at `1bad5bb` | — |
| C6 | §3, hand requirement §11.3, model registry, shared test vectors | OD-C1 for thresholds and enablement |
| C7 | §4 | OD-C1, OD-C6 |
| C8 | §5, every-frame signals §11.4, derived bucket and purge | Backend decision on the service |
| C9 | §6, §11.4 to §11.6 | OD-C4 |
| C10 | §7, §11.7 | OD-C1 for thresholds |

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

---

## 11. Movement coverage (C4, C6, C8, C9, C10)

Added 2026-12-27 on the owner's request: every movement made while recording must be covered by annotation and QA.

**What this section promises.** No detector finds every movement, and movement that the camera did not see cannot be recovered
from the video. So the design does not rely on one detector. It guarantees something that can be tested: **every millisecond
of a recording, for each hand, has a stated status, and a human sees every part that the system cannot explain.** The
detectors then decide how much human work is left, not whether a gap is noticed.

### 11.1 Reference systems

| Source | What it shows | Used here |
|---|---|---|
| [Open-AoE](https://arxiv.org/html/2607.14183): about 2,000 hours from more than 400 smartphone models | On-device hand-visibility check with a voice prompt when a hand reaches the image border or is truncated. Offline re-check of both hands, where a defect counts only if it lasts several frames. Three quality gates, then human inspection of a random sample. | §11.3, §11.6 |
| [HubEgo-100K](https://arxiv.org/abs/2611.21938): 10,124 hours from head-mounted phones | Stores hand visibility, frame gaps, time drift and native IMU per episode. 5.5% of episodes have a frame interval longer than 1.5 times nominal. It also states that its machine annotations were not audited by humans, which we do not copy. | §11.3, §11.4 |
| Long et al. 2026, as reported in HubEgo-100K §4.3 | Of 3,976 raw hours, 1,893 passed a camera-stability gate and 975 also passed a visible-hand gate. Training on raw clips did worse than using none; the clips that passed both gates did better, by about one to two percentage points. | Hand visibility is a quality gate, not a detail |
| [EPIC-KITCHENS-100](https://arxiv.org/abs/2006.13256) | When the same annotator could pause the video, annotated actions in one example went from 20 to 56. Short actions were the ones missed before. | §11.6 |
| [Generic event boundaries](https://arxiv.org/abs/2101.10511) | People agree reasonably on where events change without a list of action names. Five annotators per video, agreement measured as F1 at 0.2 to 1 s. | Class-free boundary signal, §11.4; agreement, §11.7 |
| [Contact transitions](https://arxiv.org/abs/2611.13486) (Nov 2026) | The best method reaches a mean average precision of about 51% on touch and release moments, within 0 to 2 frames. | Contact is one signal among several, never the only one |
| [CaptainCook4D](https://arxiv.org/abs/2312.14556) | Seven error types, including missing step and wrong order. The best zero-shot vision-language result had an F1 of 46%. | Missing steps are checked by explicit rules plus a human. No VLM. |
| Pre-annotation studies: [2,784 participants](https://arxiv.org/abs/2509.08514) and [18 annotators on video](https://arxiv.org/abs/2510.21798) | The first found that people correct fewer machine errors when correcting takes effort, and that those who favour AI miss more. The second found no loss against the consensus, but higher agreement among assisted annotators. | Proposals can anchor people, so a blind sample is needed, §11.7 |

These are results from other data and devices. They support the design. They are not evidence about EgvoX accuracy.

### 11.2 How a movement can be missed

| # | Cause | Prevented or caught by | If it still happens |
|---|---|---|---|
| M-1 | Hand leaves the frame or is cut off at the edge | Device prompt near the edge (§11.3) | `unobservable`; the movement is lost. Human decides, or the contributor records again |
| M-2 | Hand hidden by an object or the other hand | Track continues through short gaps, marked as inferred | `unobservable` after the profile limit |
| M-3 | Motion blur or low light | Exposure time and blur measured per frame; device warning | `unobservable` |
| M-4 | Movement is shorter than the sampling interval | Motion is measured on **every** frame; models re-run densely around it (§11.4) | `unexplained` |
| M-5 | Dropped frames, or a frozen camera | Frame timestamps checked for gaps | Gap is `unobservable` |
| M-6 | Pause, phone call, app killed | Interruption events with `gap_ms` | Shown as a gap, never joined silently |
| M-7 | Small finger movement without hand travel | Contact changes and motion inside the hand region | May look `quiet`. Only the blind sample finds it (§11.7) |
| M-8 | Two hands do different things | Each hand has its own ledger lane | The hand without a proposal is `unexplained` |
| M-9 | Several quick actions merged into one segment | Event boundary or contact change inside a segment | `boundary_conflict` |
| M-10 | Action or object that the label list does not know | Class-free signals do not need a label | Annotator uses `other_movement`; staff extend the list |
| M-11 | Head movement looks like hand movement, or hides it | Camera motion removed with the IMU and background flow | Strong shake makes the interval `unobservable` |
| M-12 | Detector failed, timed out or was revoked | Channel status recorded | `not_evaluated`; never counted as quiet |
| M-13 | A required step was not done | Required order checked against segments | `REVIEW_REQUIRED`, with the missing step named |
| M-14 | A human accepts the proposals without looking | Blind sample, change rate per annotator | §11.7 |

M-1 to M-3 and M-5 can only be prevented during recording. That makes §11.3 the most valuable part.

### 11.3 At recording time (C4 and C6)

**C4 must record these from the first version, because they cannot be rebuilt later:**

- the presentation timestamp of every frame, and every dropped frame with its reason. iOS reports drops through
  [`captureOutput(_:didDrop:from:)`](https://developer.apple.com/documentation/avfoundation/avcapturevideodataoutputsamplebufferdelegate/captureoutput(_:diddrop:from:));
- exposure time per frame, where the device reports it. Android has
  [`SENSOR_EXPOSURE_TIME` and `SENSOR_TIMESTAMP`](https://developer.android.com/reference/android/hardware/camera2/CaptureResult);
- accelerometer and gyroscope samples on the same monotonic clock, when the profile sets `sensors.imu`. Profiles for tasks
  that need movement coverage should set it.

This goes in a sidecar file ([format](../../packages/json-schemas/capture/RECORDING_SIDECAR.md)) that is uploaded with the video, hashed, and treated as untrusted. The server measures the
frame timestamps in the file itself and reports any difference. No GPS data is stored.

**C6 adds a hand requirement**, separate from `required_objects`, because hands need more than present or absent:

It adds no new state machine. Two instances of the §3.2 machine run side by side, each with its own three thresholds:

| Requirement | `detected` when | Prompt trigger while MISSING |
|---|---|---|
| `visible` | At least `min_hands` hands are detected | `hands_not_visible` |
| `framed` | At least `min_hands` hands are detected and clear of the edge by `edge_margin_permille` | `framing_off`, only if `visible` is not MISSING |

- Any other healthy result is `absent`. A hand that is gone is therefore also not framed. This is deliberate: a hand that flickers
  between cut off and gone would otherwise restart both timers and never be reported.
- The edge is the edge of the **recorded video**. The analysis image can have another crop or rotation, so boxes are mapped to
  the video frame first.
- A hand between `edge_margin_permille` and the larger `near_edge_margin_permille` gives a visual cue only. It is not logged.
- Events are `hands_missing` and `hands_recovered`, with the requirement, so the server can tell "gone" from "cut off".
- The contract needs no left or right hand. The server decides that for the ledger (§11.5).
- A task that does not need hands has no hand requirement. The phone does not know the current step, so one profile cannot allow
  absence in some steps only.

A short calibration before recording asks the contributor to hold both hands in the work area. It checks that hands are
visible, the light is sufficient and the mounting is stable. It warns; it blocks only if the profile says so.

### 11.4 On the server (C8 and C9)

1. **Every frame, cheap signals (C8).** `normalize` and `temporal` decode the whole file anyway. On each frame they compute
   blur, exposure, timestamp gap, camera motion, and the motion that is left after camera motion is removed.
2. **Sampled frames, models (C9).** Hands, objects and contact at the base rate.
3. **Dense second pass (C9).** Models run at the full frame rate wherever step 1 or 2 shows motion, a contact change, a
   boundary, or a disagreement.
4. **Class-free boundaries (C9).** Marks where something changes, without naming it.
5. **Ledger.** Combines all of it (§11.5).

Step 1 is what closes M-4. With fixed sampling alone, simple arithmetic shows the gap: at 2 samples per second, a 200 ms
movement falls entirely between samples 60% of the time; at 5 per second, a 100 ms movement does so 50% of the time.

Candidate models, for evaluation only: MediaPipe Hand Landmarker (§3.5), and [Hands23](https://github.com/EvaCheng-cty/hands23_detector)
for hands, contact and held objects. The Hands23 repository is under the MIT licence; the rights of its weights and training images
still need checking. [WiLoR](https://github.com/rolpotamias/WiLoR) is **not usable**: its models are CC BY-NC-ND, and it depends on
Ultralytics and the MANO model, which have their own licences.

### 11.5 Movement ledger

A derived, versioned artefact per recording. It is not a database ledger and has nothing to do with money. It has one lane per
hand. Each lane is a list of intervals that covers `[0, duration)` with no gap and no overlap.

The status is the first match:

| Order | Condition | Status | Goes to |
|---|---|---|---|
| 1 | A needed channel has no result | `not_evaluated` | Human |
| 2 | Hand cannot be judged (M-1, M-2, M-3, M-5, M-11) | `unobservable` | Human, if the policy limit is exceeded |
| 3 | Inside a proposal, but near an event boundary or contact change that is not at its start or end | `boundary_conflict` | Human |
| 4 | Motion, and a proposal names this hand | `explained` | Normal review |
| 5 | Motion, and no proposal names this hand | `unexplained` | Human |
| 6 | A proposal, but no motion | `unsupported` | Human |
| 7 | No channel shows anything | `quiet` | Blind sample only |

- A proposal must name its hand or hands. One without a hand explains nothing.
- "Hand cannot be judged" is not the same as "hand not needed". Time in which the task allows no hands is still in the ledger.
- The ledger stores the channels behind each status, the model versions and the input hashes. The same inputs give the same
  ledger.

### 11.6 Annotation (C9, Phase 12 workspace)

- The annotator sees the ledger under the video and must close every `unexplained`, `boundary_conflict`, `unsupported` and
  `not_evaluated` interval. Playback stops at each one.
- Closing uses ordinary Phase 12 segments. Annotation schemas for Capture tasks need three labels besides the actions:
  `no_task_movement`, `not_observable` and `other_movement`. This needs no new table and no new geometry.
- When a task requires movement coverage, the server refuses a submission whose segments leave an open interval. It is an extra check in
  `backend/domains/annotation`, with the interval in the error.
  Implemented on 2026-12-28 as the schema key `coverage` (`range` or `per_hand`). Without the ledger the whole task range must be explained.
- `other_movement` is reported to staff per project. Frequent use means that the label list is incomplete.
- The independent reviewer sees the ledger too, and can use the existing reason codes `missing_annotations` and
  `boundary_inaccurate`.

Finger keypoints stay out of scope until the workspace has a keypoint tool (E-8).

### 11.7 QA (C10)

QA comes before human annotation (E-1). So the QA reviewer is the first human to see the ledger. The player opens on the
intervals that need a human, and the reviewer can jump from one to the next.

Metrics for the QA Policy. They fit the C1 gate format: integers, or a check that is true or false.

| Metric | Type | Suggested severity |
|---|---|---|
| `movement_ledger_complete` | true/false | hard, `PROCESSING_FAILED`: our failure, not the contributor's |
| `no_open_movement_intervals` | true/false | soft, `REVIEW_REQUIRED` |
| `hands_observable_permille` | number | soft |
| `longest_unobservable_ms` | number | soft |
| `longest_frame_gap_ms` | number | soft |
| `required_steps_observed` | true/false | soft, `REVIEW_REQUIRED` |

All limits stay unset until OD-C1. No movement metric may recommend `REJECTED` before the evaluation shows how often it is
wrong. A contributor must not lose pay because a detector missed a hand.

**Checking the checkers.** A `quiet` interval can still hide a movement (M-7), and people miss things too. So:

1. **Blind sample.** For a random share of accepted recordings, a second annotator works without seeing proposals, ledger or the
   first result. The share is a policy value.
2. **Agreement** is reported as segment F1 at several overlap levels, and boundary error in milliseconds, per label.
3. **Missed-movement rate** is the share of movements in the merged blind result that the proposals did not have. It is reported per model
   version, and separately for low light, blur, short actions and two-handed work. An average would hide the weak cases.
4. **Estimate of what both missed**, from two independent annotators: `n1 × n2 / m`, where `m` is the number that both found. Treat it as a
   lower bound. In the synthetic check below it was right when misses were independent, and about 9% too low when both people had
   trouble with the same movements.
5. **Change rate per annotator.** Someone who never changes a proposal is sent more blind work.
6. **Known-answer checks** use real recordings that were already adjudicated. Fabricated items must not enter production.

A model version whose missed-movement rate is above the policy limit loses the fast-review path: its recordings that are not yet decided become
`REVIEW_REQUIRED`.

### 11.8 Checked and not checked

**Run on 2026-12-27**, scratch code with synthetic intervals, not committed because C8 to C10 have not started:

| Check | Result |
|---|---|
| 20,000 random recordings, two lanes each: full coverage, no overlap; motion without a proposal never `quiet`; an unobservable or failed interval never `quiet` or `explained`; a boundary inside a segment always surfaces | 0 violations |
| Both hands move, only the left has a proposal | Right hand is `unexplained` |

This proves the bookkeeping, not the detectors. **UNVERIFIED:** how well any detector finds hands, contact or motion on EgvoX
recordings; the extra processing cost of the dense pass; phone load of the hand check; exposure metadata across Android devices.
Only OD-C1 recordings can answer the first.

### 11.9 Contract and phase changes

All additive. Each belongs to the phase that uses it, and none is made here.

| Phase | Change |
|---|---|
| C4 | Sidecar with frame timestamps, drops, exposure and IMU |
| C6 | Capture Profile: `hands` requirement. Event log: hand state events and a `frames_dropped` event. Prompt catalog: hand prompts |
| C8 | Every-frame signals; ledger artefact with the technical channels |
| C9 | Contact, boundaries and dense pass; ledger statuses 3 to 6; submission check; Capture labels |
| C10 | Policy metrics of §11.7; blind-sample share |

### 11.10 Owner decisions

| Decision | Why | Needed before |
|---|---|---|
| OD-C1 (**allowed 2026-12-27**, see `CAPTURE_EVALUATION_PROTOCOL.md`): evaluation recordings by consenting team members | Without them no threshold can be set and no accuracy can be claimed | C6; the C4 device check |
| OD-C4 (open): inference host | The dense pass is the largest inference cost | C9 |
| Budget for the blind second annotation | It is paid work for a share of recordings | C10 |
| Keypoint tool in the annotation workspace | Needed only if a customer buys finger-level annotation. New Phase 12 scope | — |
| VLM for naming unknown movements | Excluded by ADR-0005 and ADR-0006. **Not recommended now:** published error detection is weak, and footage would go to a model provider | — |
