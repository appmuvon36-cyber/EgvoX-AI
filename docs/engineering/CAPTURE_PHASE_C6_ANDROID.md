# Capture Phase C6: Android app

- Date: 2026-12-28. Scope: the Android part of C6. The registry, its console and iOS report separately.
- Requirements: FR-C-40 to FR-C-45, client side. Detection stays disabled (OD-C1).
- Dependencies: `packages/json-schemas/capture/MODEL_BUNDLE.md` and its vectors, the model endpoints, the recorder (C4) and the
  event log (C5), shared strings (`--phase C6`).
- Touches: `apps/capture/android` and its workflow. No server table, migration or endpoint.
- Evidence required: contract vectors for bundles, coverage and hands; delivery and revocation tests; recorder, layout and flow
  tests with a scripted detector; lint; release APK check. Latency, precision, recall and heat need OD-C1 recordings.

## 1. Delivered

| Requirement | Behaviour | Location in `apps/capture/android` |
|---|---|---|
| FR-C-41 | The signed model bundle is verified and has to match its pin in the task. If not, only detection is off | `core/.../task/TaskBundle.kt`, `model/ModelBundle.kt` |
| FR-C-41 | Model files are fetched by hash, checked, kept once and removed when unused. The network rule of the profile applies, and a starting recording stops the download | `model/Models.kt`, `ModelStore.kt`, `app/.../detect/Detection.kt` |
| FR-C-41 | Decoder `boxes_scores_v1`, including the way back from the letterboxed input to the picture | `model/BoxesScoresV1.kt` |
| FR-C-42 | Coverage state machine for objects, and for hands in view and inside the frame. Every threshold comes from the profile | `model/Coverage.kt`, `Hands.kt` |
| FR-C-43 | Frames with names, chips for each object, a chip for the hands, marks in the review. An outage hides them all and says that guidance is off | `ui/record/GuidanceOverlay.kt`, `AfterRecording.kt` |
| FR-C-44 | Results are labelled as a phone suggestion and logged as `device_advisory`. They never stop, block or judge a recording | `model/Guidance.kt`, `record/Recorder.kt` |
| FR-C-45 | The revocation list is fetched at start, on return to the app and before each preparation. Revoked models are deleted; one that a running recording uses goes at the next sync | `Models.kt`, `ModelStore.kt` |

## 2. Not delivered, and why

| Part | Waits for |
|---|---|
| Live inference and its frame sampler (FR-C-40) | A model and a runtime. The app contains no runtime, so no model counts as usable and no file is requested |
| Tracker, hand-object interaction | A chosen model. Their output has no contract yet |
| Blur and exposure checks | Thresholds (OD-C1) and a contract for them |
| Switching detection on | OD-C1 and the evaluation report |

In production the app therefore records without guidance and says so. Screens and logs of a working detector were seen only
with a scripted one that exists in the test sources.

## 3. Decisions

- **Without a revocation list no model is used.** A failed sync keeps the last list.
- **A recording keeps the models and rules it started with**, whatever is published later.
- **Neither visible nor missing** is shown as the bare name: not seen yet, gone for a moment, or back but not yet stable.
- **Two or four object chips.** Two with large text or in landscape, four otherwise. The rest is counted.
- **Event times** are when the app logged the event, a moment after the frame that caused it.

## 4. Also changed in earlier phases

- **C4, a fault found by the phone tests:** a video with few bytes stayed in a 64 KB buffer, so a killed app could lose up to
  five seconds instead of about one. Encrypted chunks now carry their length and are written after each fragment. The fix has a
  unit test; the phone test has not confirmed it yet (§9).
- **C5:** a registered recording is discarded on the server first and only then deleted here. Recordings that the server ended, or
  refuses as too late, can be thrown away. `recording_accept_until` is shown when the server sends it; the app never acts on it.

## 5. Checks run

Local, 2026-12-28. After a failure only the affected classes were repeated, so the final commit has not been through one
complete local run; CI does that.

| Check | Result |
|---|---|
| `:core:test` with the shared vectors | Passed |
| `:app:testDebugUnitTest` | Last full run: 1 of 130 failed. It still expected a waiting recording without a discard button. Corrected; its class passed. Affected classes passed after later changes |
| Layout at 200% text, dark and landscape | Passed as part of the above; the UI/UX thread compared the images |
| `:app:lintDebug` | Passed |
| `:app:assembleRelease`, `check-release-apk.sh` | Passed before the changes of 76414d4; not repeated locally |
| Generated files `--check` (C6) | Passed |
| MP4 tags and boxes against `media_rules.py` | Passed for one H.264 file written by the same muxer on the JVM. No audio track, no camera |

## 6. Security notes

- Model addresses are used once and neither stored nor logged. Only the storage host of the configured project is contacted,
  redirects are not followed, and no session token goes there.
- A file is moved into place only when its length and SHA-256 match the signed bundle.
- No permission was added.

## 7. Gaps

| Point | State |
|---|---|
| Inference, latency, accuracy, heat | UNVERIFIED. No runtime and no model |
| Bundles signed by the server | UNVERIFIED. `signing-keys.json` is empty, so the app refuses every bundle |
| Delivery and discard against the real API | UNVERIFIED. Tested against scripted servers |
| Physical phones | UNVERIFIED |

## 8. Owner decisions

- **OD-C1:** thresholds, sampling rate and activation, after the evaluation recordings.
- **Model and runtime:** to be proposed by the engine thread; the choice adds a library to the app.
- **Signing key:** profiles and bundles answer 503 until it is set on the server.

## 9. CI

Run 52255151700 (6d3ad9b, before the C6 code): build, unit tests, lint and release check passed. Phone tests: 6 of 7 passed on
API 36 and 4 of 7 on API 29. The recovery test failed on both (fixed, see §4). On API 29 the emulator camera could not be opened
again after the first recording; the cause is not known yet. A run with the C6 code is pending.

## 10. Next

C7 Android: verified prompt catalog, prompt resolver, text to speech and the visual and haptic fallback, with voice switched off.
