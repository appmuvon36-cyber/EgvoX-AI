# Capture Phase C3: Android app

- Date: 2026-12-27. Scope: the Android part of C3. The server and iOS report separately.
- Requirements: FR-C-10 to FR-C-17, client side. The framing test of FR-C-15 needs the camera and moves to C4.
- Dependencies: the C3 contract, the C3 endpoints (`e2c965e`), shared strings and tokens.
- Touches: `apps/capture/android`, `packages/design-system/capture/strings.json`. No server table, migration or endpoint.
- Evidence required: rule, contract, flow and layout tests, lint, release APK check, emulator tests.

## 1. Delivered

| Requirement | Behaviour | Location in `apps/capture/android` |
|---|---|---|
| FR-C-10 | Task list, filters, honest empty state, encrypted copy for reading offline | `app/.../ui/tasks`, `app/.../data` |
| FR-C-11 | Detail with goal, steps, objects, prohibited scenes, mounting, audio, criteria, reward from the server's terms | `app/.../ui/tasks` |
| FR-C-12 | Reserve with an idempotency key that a retry reuses, release after confirmation, server state after the timer ends | `core/.../task/TaskApi.kt`, `app/.../ui/tasks/TaskModel.kt` |
| FR-C-13 | The bundle is refused unless signatures, hashes, reservation, work order and phone all match | `core/.../task/TaskBundle.kt` |
| FR-C-14 | Resolution, frame rate, codec and motion sensor against the signed profile | `core/.../task/PhoneCheck.kt`, `app/.../device/PhoneHardware.kt` |
| FR-C-15 | Permissions, storage, battery, temperature, network, mounting tutorial | `core/.../task/Preflight.kt`, `app/.../ui/prepare` |
| FR-C-16 | Procedure, prohibited scenes, consent and server-supplied minimum age. Both boxes start empty | `app/.../ui/prepare/ConsentStep.kt` |
| FR-C-17 | Expired or stopped reservations and offline state block the start | `app/.../ui/tasks`, `app/.../ui/prepare` |

A 403 for an unbound phone now registers the phone once and repeats the command, which C2 left open.

## 2. Decisions

- **Limits come only from the signed profile.** A missing storage, battery or temperature limit makes that row information.
- **Temperature:** Android `NONE` is `nominal`, `LIGHT` and `MODERATE` are `fair`, `SEVERE` is `serious`, `CRITICAL` and above
  are `critical`.
- **Free storage** counts space that is free now, not caches that the system might clear.
- **Permissions:** the app now declares the camera, microphone and network state. The microphone is requested only when the
  profile turns audio on. Nothing is recorded in C3.
- **Production signing keys** are read at build time from `packages/json-schemas/capture/signing-keys.json`. The build stops if
  the published test key is in it. The file is empty, so **every real bundle is refused today**.
- **No recording button** exists. The preparation screen says that recording is not available in this version.

## 3. Checks run

Local, 2026-12-27:

| Check | Result |
|---|---|
| `:core:test` | 53 of 53 passed |
| `:app:testDebugUnitTest` | 51 of 51 passed: reservation, consent, refused bundle, unsuitable phone, stopped task, layout |
| `:app:lintDebug` | Passed |
| `:app:assembleRelease`, `check-release-apk.sh` | Passed on `6559efd`: no secrets or test keys, and only the four expected permissions |
| Generated files `--check` for Android and iOS, generator tests | Passed, 8 of 8 generator tests |

Layout tests draw each C3 screen in Indonesian, English dark, and Indonesian at 200% text at 360 dp.

## 4. Security notes

- The app calls FastAPI only. It holds public keys, never a signing key.
- Task data is in the per-account SQLCipher database and is erased when the session ends. Bundles are verified again on use.
- Legal documents are shown as plain text, and only if their ID matches the one the task names.

## 5. Gaps

| Point | State |
|---|---|
| Any C3 command against the production API | UNVERIFIED. Tests use answers written from the contract |
| A bundle signed by the server | UNVERIFIED. No production key exists |
| Camera, codec, thermal and sensor readings on physical phones | UNVERIFIED |
| Headstrap photos | Missing owner asset. The tutorial has text only |
| Framing examples in the task detail | The contract has no field for them |

## 6. Owner decisions

- **OD-C5:** the owner set the minimum age for Indonesia to 18. The country documents are drafts until they are approved and
  published, and until then tasks cannot be taken. The app reads both from the server.
- **OD-C6:** audio default. The app follows the signed profile.
- **OD-C2:** store identifiers and Play Integrity.

## 7. Next

C4 Android: the CameraX recorder, countdown, recording state machine, interruption recovery and encrypted staging.

## 8. CI

The workflow runs unit tests, lint, the release check and emulator tests on Android 10 and 16.

Run [52190354680](https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/52190354680) on `bf11b53`, which contains all of C3 and the first,
still unused C4 core classes, passed on 2026-12-27 UTC: unit tests, lint, the release APK check, and the Keystore and encrypted database tests on
API 29 and API 36. An earlier run stopped because Maven Central answered with status 429; `ci-gradle.sh` now waits and tries again in that case only.
