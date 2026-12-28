# Capture Phase C5: iOS app

- Date: 2026-12-28. Scope: the iOS part of C5. The server and Android report separately.
- Requirements: FR-C-26 (sending the event log) and FR-C-30 to FR-C-35, client side; SEC-APP-5 and SEC-APP-9 for uploads.
- Dependencies: the recording and upload endpoints of the contract, encrypted recordings from C4, shared strings (`--phase C5`).
- Touches: `apps/capture/ios` and `.github/workflows/capture-ios.yml`. No server table, migration or endpoint.
- Evidence required: uploader and queue against a scripted server, UI flow with pause, background and refusal, sign-out warning,
  release build and bundle scan. The C5 backend is live since 2026-12-28 08:24 UTC (reported by the backend thread).

## 1. Delivered

| Requirement | Behaviour | Location in `apps/capture/ios` |
|---|---|---|
| FR-C-26 | The event log is sent in order in small batches and goes on from the number the server names | `CaptureCore`: `Recording/RecordingUploader` |
| FR-C-30 | The recording is registered when the contributor sends it. One upload session for the video, one for the sidecar | `Recording/RecordingAPI`, `RecordingUploader` |
| FR-C-31 | Resumable upload in chunks, decrypted in memory. Checksums are those measured before encryption | `Recording/TusClient` |
| FR-C-32 | One queue per account, retry after 5 s up to 5 min. In the background iOS sends the current part and wakes the app for the next one; a background task resumes the queue later | `Recording/UploadQueue`; `Platform/ChunkSender`, `App/AppDelegate` |
| FR-C-33 | Every command keeps its idempotency key with the recording, also when the app is closed in between | `Recording/Upload` |
| FR-C-34 | Wi-Fi only by default. Mobile data for everything (Account) or for one recording | `UploadQueue`; `Features/AccountView`, `ProductionView` |
| FR-C-35 | The local copy is deleted by itself only when the server reports `sha256_verified` | `UploadQueue` |
| SEC-APP-9 | Signing out with recordings offers the queue first. Only the confirmed choice deletes them and their keys | `AccountView`, `AppModel` |
| Screen states §4.4 | Discard after registration, too late, and the server's accept-until time | `ProductionView`, `ReviewView` |

## 2. Decisions

- **Discarding a registered recording** asks the server first. The files go only after it agrees. Without a connection everything stays.
- **A lost registration answer** is looked up on the server before discarding, so that no slot stays taken unnoticed.
- **A refusal is not repeated by itself.** One exception: when the reservation ended while the phone was offline and the task was
  reserved again, the recording is sent once for the new reservation.
- **The app computes no deadline.** It shows the server's time if there is one, and never refuses or deletes because of it.
- **An upload does not start while the camera records.**

## 3. Checks run

| Check | Result |
|---|---|
| CaptureCore on Linux | 85 tests passed |
| Compile check for slow expressions; syntax check of app and tests | Passed |
| gitleaks on `apps/capture/ios` | No leaks |
| Full suite on macOS, on `1bad5bb` with the complete C5 app | [52261904232](https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/52261904232): 34 of 35 app and UI tests passed, all new C5 tests among them. The accessibility audit of the recording screen failed |
| That audit after the fix in `78b0472` | **PENDING**. GitHub found no macOS runner within 15 minutes, twice ([52267149693](https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/52267149693), [52302332210](https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/52302332210)) |
| Release build and bundle scan with C5 | **PENDING**, they follow the audit in the same job. Last passed with C4 in [52219828342](https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/52219828342) |

The audit has failed on that screen since C4. The first fix, in `6953931`, left one finding: the recording status is only as high as its text.
`78b0472` enlarges its touch area.

Servers, accounts, recordings and keys in the tests are synthetic and exist only in the test sources and the debug build.

## 4. Security notes

- In the foreground nothing leaves the encrypted store except in memory. In the background iOS sends only files, so one decrypted part
  is written to a private folder outside backups, deleted when it has left, and cleared at the next start.
- iOS keeps the request of that part, including the upload token, until it is sent. The token is short-lived and opens one file.
- The app stores no upload token itself and does not log one.
- Another account on the same phone sees neither recordings nor their size.

## 5. Gaps

| Point | State |
|---|---|
| Upload to the real API and Supabase Storage, including the discard route | UNVERIFIED. The backend is live, but no real task has been recorded with this app |
| Background transfer and background tasks on an iPhone | UNVERIFIED. iOS decides when they run, and the simulator does not show that |
| File size | The app sets no limit of its own. Supabase Free refuses files above 50 MB |
| Signed task bundles | The production public key `cap-202612-01` is bundled since `d416a46`. No bundle signed with it has been opened on a phone yet |
| Simulator screenshots | Not reviewed: the build session cannot reach GitHub's artifact storage |

## 6. Owner decisions

- **Supabase plan:** uploads above 50 MB need Pro.
- **OD-C1, OD-C2, OD-C6** are unchanged and do not block this phase.

## 7. Next

A first real recording and upload from an iPhone (needs OD-C2), then C6 iOS: signed model files and detection on the phone.
