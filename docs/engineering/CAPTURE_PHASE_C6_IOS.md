# Capture Phase C6: iOS app

- Date: 2026-12-28. Scope: the iOS part of C6. The registry, its console and Android report separately.
- Requirements: FR-C-40 to FR-C-45, client side. Detection stays disabled (OD-C1).
- Dependencies: `packages/json-schemas/capture/MODEL_BUNDLE.md` and its vectors, the model endpoints, the recorder (C4), the event log
  (C5), shared strings (`--phase C6`).
- Touches: `apps/capture/ios` and its workflow. No server table, migration or endpoint.
- Evidence required: contract vectors for bundles, coverage and hands; delivery and revocation tests; a UI flow with a scripted
  detector; accessibility audit; release build and bundle scan. Latency, precision, recall and heat need OD-C1 recordings.

## 1. Delivered

| Requirement | Behaviour | Location in `apps/capture/ios` |
|---|---|---|
| FR-C-41 | The signed model bundle is verified and has to match its pin in the task. If not, only detection is off | `CaptureCore`: `TaskBundle`, `Detection/ModelBundle` |
| FR-C-41 | Model files are fetched by hash and checked after the download and before each preparation. The network rule of the profile applies, and starting a recording stops a download | `Detection/ModelDelivery`; app: `Recording/Detection`, `Platform/FileDownloader` |
| FR-C-41 | Decoder `boxes_scores_v1`, including the way back from the letterboxed input to the picture | `Detection/ModelBundle` |
| FR-C-42 | Coverage state machine for objects, and for hands in view and inside the frame. Every threshold comes from the profile | `Detection/Coverage` |
| FR-C-43 | Frames with names, chips for objects and hands, object moments in the review. An outage hides frames and chips and says that guidance is off | `Features/GuidanceView`, `RecorderView`, `ReviewView` |
| FR-C-44 | Results are labelled as a phone suggestion. They never stop, block or judge a recording | `Detection/Guidance`, `Recording/RecordingEngine` |
| FR-C-45 | The revocation list is fetched at start, on return to the app and before each preparation. Files of revoked models are deleted unless an unfinished recording uses them | `Detection/ModelDelivery` |

## 2. Not delivered, and why

| Part | Waits for |
|---|---|
| Live inference and its frame sampler (FR-C-40) | A model and a runtime. The app names no runtime, so no model counts as usable and no file is requested |
| Unpacking and compiling `mlpackage_aar` | The same |
| Tracker, hand-object interaction | A chosen model. Their output has no contract yet |
| Blur, darkness and brightness checks | C7 contract `IMAGE_QUALITY.md`; blur is reserved there |
| Switching detection on | OD-C1 and the evaluation report |

In production the app therefore records without guidance and says so. A working detector was seen only as a scripted one, which exists
in the debug build and not in a release build.

## 3. Decisions

- **Without a revocation list no model is used.** A failed sync keeps the last list.
- **A recording keeps the models and rules it started with**, whatever is published later.
- **Neither visible nor missing** is shown as the bare name: not seen yet, gone for a moment, or back but not yet stable.
- **Two or four object chips.** Two with large text or in landscape, four otherwise. The rest is counted.
- **Event times** are when the app logged the event, a moment after the frame that caused it.
- **A profile that has detection on with an undecided value is refused as a whole**, because the server must not sign one.

## 4. Checks run

| Check | Result |
|---|---|
| CaptureCore on Linux | 97 tests passed, including the shared coverage and model bundle vectors |
| Secret scan of `apps/capture/ios` | No leaks |
| First macOS run with C6 (`6ae5809`), chosen tests, [52306607474](https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/52306607474) | 5 of 6 passed, among them the camera audit. The guidance test failed: its tap on "Skip tutorial" was lost, and the test now repeats it |
| Suite on `553493a` (C5 app), [52306172115](https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/52306172115) | 32 of 35 passed. The three failures were waiting times of the tests on a slow machine, fixed in `4f24cef` |
| Guidance test and those three on `4f24cef`, [52313541960](https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/52313541960) | All passed |
| Release build and bundle scan on `4f24cef`, same run | Passed |
| Complete suite with C6 | Runs once, together with C7: see `CAPTURE_PHASE_C7_IOS.md` |

Servers, models, thresholds, accounts and keys in the tests are synthetic and exist only in test sources and the debug build.

## 5. Security notes

- Model files are accepted only from the project's own storage host, over the address the API gives. That address is used once and
  neither stored nor logged. Redirects are refused, and a file larger than the signed manifest says is stopped.
- The pinned keys verify the model bundle like every other signed document. There is no way to continue with an unknown key.
- Model files and the revocation list are not personal. They are outside backups and outlive an account.

## 6. Gaps

| Point | State |
|---|---|
| Model delivery from the real API and storage | UNVERIFIED. No model is published |
| Speed, heat, precision and recall on a phone | UNVERIFIED, needs OD-C1 and a phone |
| Position of the frames over a real camera picture | UNVERIFIED. The simulator has no camera |
| Simulator screenshots | Not reviewed: the build session cannot reach GitHub's artifact storage |

## 7. Owner decisions

- **OD-C1:** thresholds, evaluation and the devices for it.
- **OD-C2** is needed for a build on a physical iPhone.

## 8. Next

C7 iOS: spoken and visual prompts from the signed catalog, and the light and stability checks. Both stay off until OD-C1.
