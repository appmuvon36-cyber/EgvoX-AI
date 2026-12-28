# Capture Phase C5: Android app

- Date: 2026-12-28. Scope: the Android part of C5. The server and iOS report separately.
- Requirements: FR-C-26 (sending the event log) and FR-C-30 to FR-C-35, client side; SEC-APP-9 (sign-out warning).
- Dependencies: the recording and upload endpoints of the contract, encrypted recordings from C4, shared strings (`--phase C5`).
- Touches: `apps/capture/android` and its workflow. No server table, migration or endpoint.
- Evidence required: upload client against a scripted server, queue and flow tests, layout at 200% text, lint, release APK
  check. A real upload needs the C5 backend, which is not deployed yet.

## 1. Delivered

| Requirement | Behaviour | Location in `apps/capture/android` |
|---|---|---|
| FR-C-26 | The event log is sent in order in small batches. After a conflict it goes on from the number the server names | `core/.../upload/RecordingUploader.kt` |
| FR-C-30 | Upload sessions come from FastAPI, one for the sidecar and one for the video. An ended session is replaced | `RecordingApi.kt`, `RecordingUploader.kt` |
| FR-C-31 | Resumable upload in chunks, decrypted in memory. Checksums are those measured before encryption | `core/.../upload/TusClient.kt` |
| FR-C-32 | One queue per account, oldest first, retry after 5 s up to 5 min. WorkManager goes on in the background and after a restart | `app/.../upload/Uploads.kt`, `UploadWorker.kt` |
| FR-C-33 | Each command keeps its idempotency key with the recording, also when the app is closed in between | `core/.../record/Upload.kt` |
| FR-C-34 | Wi-Fi only by default. Mobile data for everything (settings) or for one recording (asks with the size) | `Uploads.kt`, `UploadCard.kt` |
| FR-C-35 | The local copy is deleted only when the server reports `sha256_verified` | `Uploads.kt` |
| SEC-APP-9 | Signing out with recordings offers the queue first. Only the red button deletes. A session that ends otherwise keeps them for the same account | `AccountScreen.kt`, `AppContainer.kt` |

## 2. Decisions

- **The recorder stays the only writer** of a recording's state. The queue asks it for changes, so nothing is overwritten.
- **The camera comes first.** An upload pauses while a recording runs.
- **A refusal is never repeated by itself.** The person can try again or discard. Once the server has registered the recording,
  it has to give it up first. One exception: when the reservation ended while the phone was offline and the account now holds another one for
  the same task, the recording is sent once for that one.
- **Uploads go only to the storage of the configured project**, whatever address an answer contains.
- **No foreground service.** The system stops background work after about ten minutes; it then goes on from the last chunk.
- **History shows arrival only** ("Uploaded", "Checking on server"). Review results come with C10.
- **Fixed on the way:** after a jump from another screen into a tab, "Home" could reopen that tab instead of Home.

## 3. Checks run

Local, 2026-12-28. There are 165 unit tests in `:core` and `:app`. After a fix only the affected classes were repeated, so the
last changes have not been through one complete local run; CI does that.

| Check | Result |
|---|---|
| `:core:test`, with 10 tests of the upload client | Passed |
| `:app:testDebugUnitTest` | First full run: 3 of 101 failed (tab bug above, a notice that depended on timing). Both fixed; the affected classes passed |
| `:app:lintDebug` | Passed |
| `:app:assembleRelease`, `check-release-apk.sh` | Passed before the last colour, order and alignment changes; not repeated |
| Generated files `--check` (C5) | Passed |

Test files, servers and accounts are synthetic and exist only in the test sources.

## 4. Security notes

- Upload tokens stay in memory. They are neither stored nor logged.
- New permissions: `RECEIVE_BOOT_COMPLETED` and `WAKE_LOCK`, for WorkManager. `FOREGROUND_SERVICE` is removed. The release
  check fails on any other permission.
- The background job's record holds no data about the person.
- Another account on the same phone sees neither recordings nor their size.

## 5. Gaps

| Point | State |
|---|---|
| Upload to the real API and Supabase Storage | UNVERIFIED. The C5 backend is not deployed |
| Background uploads on a phone, including battery savers of manufacturers | UNVERIFIED. `UploadWorker` has no test of its own; the queue it waits for has |
| File size | The app sets no limit of its own. Storage refuses files above the limit of the Supabase plan (50 MB on Free) |
| Discarding a registered recording | Added with C6 (`CAPTURE_PHASE_C6_ANDROID.md` §4). UNVERIFIED against the real API |

## 6. Owner decisions

- **Supabase plan:** uploads above 50 MB need Pro.
- **OD-C1, OD-C2, OD-C6** are unchanged and do not block this phase.

## 7. Next

C6 Android, after the C5 backend can be reached: a first real upload, then the scope of C6 in the execution plan.

## 8. CI

Run 52259465511 (76414d4): build, unit tests, lint and release check passed. The phone tests do not cover uploads; their results
are in `CAPTURE_PHASE_C4_ANDROID.md` §8.
