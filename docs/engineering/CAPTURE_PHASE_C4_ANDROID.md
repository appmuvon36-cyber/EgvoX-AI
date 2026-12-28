# Capture Phase C4: Android app

- Date: 2026-12-28. Scope: the Android part of C4. The server and iOS report separately.
- Requirements: FR-C-20 to FR-C-27, client side, and the framing test of FR-C-15 that C3 left open.
- Dependencies: the C4 contract (`6463faf`, `RECORDING_SIDECAR.md`), signed task bundles from C3, shared strings and tokens.
- Touches: `apps/capture/android`, `packages/design-system/capture/strings.json` (one key, `review_send_later`), the Android
  workflow. No server table, migration or endpoint.
- Evidence required: state machine, crypto, recovery and flow tests, layout at 200% text, lint, release APK check, and real
  recordings on the Android emulator.

## 1. Delivered

| Requirement | Behaviour | Location in `apps/capture/android` |
|---|---|---|
| FR-C-15 | Live picture with horizon grid, a five-second test clip that is never uploaded, confirmation that both hands are visible | `app/.../ui/record/CameraSteps.kt` |
| FR-C-20 | CameraX and MediaCodec with resolution, frame rate, codec, audio and orientation from the signed profile | `app/.../record/PhoneCamera.kt`, `SegmentRecorder.kt` |
| FR-C-21 | The §6.1 states; every change is stored before the next step | `core/.../record/RecordingLog.kt`, `app/.../record/Recorder.kt` |
| FR-C-22 | Call, background, permission, storage, temperature, lost camera and ended process pause the recording. What was written stays and can be continued or finished | `Recorder.kt`, `app/.../ui/record/AfterRecording.kt` |
| FR-C-23 | Each recording has its own AES key, wrapped by a Keystore key, in the no-backup folder. Video and measurements are encrypted while they are written | `core/.../crypto/StagedFile.kt`, `core/.../record/RecordingStore.kt` |
| FR-C-24 | Sidecar with frames, exposure and, when the profile asks, motion. UTC times. No coordinates | `core/.../record/Sidecar.kt`, `MotionRecorder.kt` |
| FR-C-25 | REC, the timer and the stop button are always on screen while recording | `app/.../ui/record/RecordScreen.kt` |
| FR-C-26 | Numbered event log of start, interruptions, storage, temperature and end | `core/.../record/RecordingEvent.kt` |
| FR-C-27 | Ten-second countdown, can be cancelled or skipped, writes nothing | `CameraSteps.kt` |

## 2. Decisions

- **One owner for the camera.** `Recorder` belongs to the account, not to a screen, and runs one command at a time.
- **Segments.** Each part is a fragmented MP4 that is readable up to its last whole fragment. Finishing joins the parts
  without encoding again. The finished video is a fragmented MP4 too.
- **What a killed app leaves.** The video is encrypted in chunks that carry their length and is written out after each fragment
  of about a second (since 76414d4). Before that up to 64 KB could be lost.
- **Continuing** is possible until the phone restarts, because the monotonic clock starts again. After that a recording can
  only be finished.
- **Stopping** needs a one-second hold, measured in real time. Android's "remove animations" setting must not shorten it. A
  tap or a screen reader opens a confirmation while the recording goes on.
- **Registration moves to C5.** One reservation holds one recording, so the app may only register the one the person sends.
  "Record again" would otherwise be refused with `slot_already_recorded`. The review screen says that sending comes later.
- **Signing out keeps recordings**, encrypted and tied to the account (SEC-APP-9). The warning and deletion come with the queue.
- **Object guidance is off** and the recording screen says so (OD-C1 covers test recordings only).

## 3. Checks run

Local, 2026-12-28:

| Check | Result |
|---|---|
| `:core:test` and `:app:testDebugUnitTest` | 153 of 153 passed |
| `:app:lintDebug` | Passed. A first run reported two errors, which were fixed |
| `:app:assembleRelease`, `check-release-apk.sh` | Passed |
| Generated files `--check` for Android (C4) and iOS (C3) | Passed |

After the lint fix only the layout tests were repeated. They draw each screen in Indonesian, English dark, Indonesian at 200%
text, and English on a phone held sideways. One flow test goes from the task list to a finished and discarded recording.

## 4. Security notes

- The app never writes video, sound or measurements in plain form. The player decrypts in memory.
- Leftovers of a crash, test clips and discarded recordings are deleted at the next start at the latest.
- The recorder asks for no location, and the sidecar format has no field for it.

## 5. Gaps

| Point | State |
|---|---|
| Recording on physical phones: heat, battery, long recordings, calls, headstrap | UNVERIFIED |
| A bundle signed by the server | UNVERIFIED. The app contains the production key since d416a46; no real task has reached the recorder yet |
| Phones that cannot deliver the screen and the video as two direct outputs | The app refuses to record, because CameraX would silently change the size of the video (`PhoneCamera.kt`). See `CAPTURE_PHASE_C7_ANDROID.md` §6 |
| Thresholds for heat, storage and battery | From the signed profile; without them the signals of the system apply |

## 6. Owner decisions

- **OD-C1:** voice and object guidance stay off.
- **OD-C6:** audio default. The app follows the signed profile.
- **OD-C2:** store identifiers and Play Integrity.

## 7. Next

C5 Android: register the recording and its events when the person sends it, resumable upload, queue, network rule and sign-out
warning.

## 8. CI

Run 52302492127 (b962ac3): build, unit tests, lint and release check passed. All 3 recording tests and 4 storage tests of this phase
and C2 passed on the API 29 and API 36 emulators, including the recovery of a recording after the app was killed. The run as a
whole failed on one new C7 test (`CAPTURE_PHASE_C7_ANDROID.md` §8).

Two faults were found on the way:

- A killed app could lose the whole recording. The encrypted file is now written out after each fragment, and the encoder is asked
  for a key frame every second.
- On API 29 the emulator's camera refused the test's stand-in for the screen. Its source (`EmulatedFakeCamera3.cpp`, Android 10)
  turns an output that the GPU does not read into a format that it does not accept again. The real screen is read by the GPU, and
  the stand-in now is too.
