# Capture Phase C10: Android app

- Date: 2026-12-28. Scope: the Android part of C10. The server, the web consoles and iOS report separately.
- Requirements, client side: FR-C-64 (the decision classes are shown), FR-C-65 (only the existing QA decides), FR-C-68 (disputes use
  the existing route). FR-C-67, acceptance of single segments, is not in this phase.
- Dependencies: C5 uploads, C3 reservations and signed bundles, the C10 contract (5cbd891, e59723d, ff62415), the existing QA routes,
  screen rules `CAPTURE_SCREEN_STATES.md` §5 and §5.1, shared strings (`--phase C10`).
- Touches: `apps/capture/android` and its workflow. No server table, migration or endpoint, and no new local table.
- Evidence required: tests of the requests, of the timeline and of every flow; layout at 200% text, dark and on its side; lint; release
  APK check. A real decision needs the deployed server.

## 1. Delivered

| Part | Behaviour | Location in `apps/capture/android` |
|---|---|---|
| Status list | Task title, state in words, recordings that are ready for QA first. Still there without a network | `app/.../ui/production/ProductionScreen.kt`, `data/RecordingRepository.kt` |
| Detail | Four steps, with a time only where the server gives one | `core/.../qa/RecordingDetail.kt`, `app/.../ui/production/RecordingDetailScreen.kt` |
| Send to QA | One recording per batch, because one batch becomes one entry in the ledger (changed in 718108e). Only for a price per milestone all eligible recordings of the Work Order are offered together. One open milestone is used, several have to be chosen from | `RecordingDetailScreen.kt`, `RecordingModel.kt` |
| Withdraw | Until the review starts, after a question | same |
| Reasons | The server's labels, also of inactive codes. Notes and evidence are plain text. An unknown code is never shown raw | same |
| Record again | Only when the server names a deadline. The app first compares the open reservation with the one of the recording | same |
| Dispute | Only on a final batch with a revision or rejection and no open dispute. The text survives a refusal | same |
| Slot still in use | A replacement that cannot be registered yet stays on the phone, with "retry" and "discard" | `ui/production/UploadCard.kt` |
| Home | At most three newest decisions, and only if there are any | `ui/shell/HomeScreen.kt` |

## 2. Decisions

- **Sending and disputing are screens**, not sheets over the detail. Text at 200%, a phone on its side and the keyboard need the room.
- **Commands wait for a fresh answer.** The stored copy is only for reading. Nothing is queued without a network.
- **A lost answer** is repeated with the same Idempotency-Key. A refusal ends the attempt, so the next one gets a new key.
- **After any 409** the detail is loaded again. If it can still be sent, the app points to the Work Order; otherwise it says that the
  status has changed.
- **Not shown:** amounts (C11), results of automatic checks, and who reviews. The app does not even read them.

## 3. Found on the way

- The server did not hand out signed instructions for a slot in revision, so recording again could not start. The contract (ff62415) and
  the server (8960e8e) were corrected. The app needs no special path.
- The task list deleted every other stored document when it was refreshed. Each list now cleans up only its own.

## 4. Checks run

Local, 2026-12-28:

| Check | Result |
|---|---|
| `:core:test`, `:app:testDebugUnitTest` | 280 of 280 passed. New: `QaApiTest`, `RecordingQaTest`, and two flows in `ScreenLayoutTest` in four layouts |
| After the UI/UX review (heading of a rejection, revisions left, steps of a recording that ended early) | `QaApiTest` 9, `RecordingQaTest` 9 and the QA flow of `ScreenLayoutTest` in 4 layouts passed; lint passed; the other tests were not run again |
| `:app:lintDebug`, build of the emulator tests | Passed |
| `:app:assembleRelease`, `check-release-apk.sh` | Passed |
| Generated files `--check` (C10) | Passed |

CI run 52325492107 (ede3c2f): build, unit tests, lint and release check passed. The emulator jobs do not test this phase; for their
state see `CAPTURE_PHASE_C7_ANDROID.md` §8.

## 5. Security notes

- No new permission, address or key. Every call goes to FastAPI; the app does not touch Supabase tables.
- The stored copies are in the encrypted database of the account and are deleted with the session (SEC-APP-9).
- Text of reviewers is never turned into a link.

## 6. Gaps

| Point | State |
|---|---|
| The production API | The C10 server is live since 2026-12-28 17:01 UTC (report of the backend work). Without a session the routes for a recording and for the reason codes answer 401, as they should. Everything behind the sign-in is UNVERIFIED |
| A whole round: send, revision, record again, accept | Tested only against stand-ins with the shapes of the contract |
| Answering a dispute | Not in the app, by design. The app points to the website |
| News while the screen is open | The status is read when the screen opens or returns. There is no push message |
| TalkBack | UNVERIFIED on a device |

## 7. Owner decisions

None is needed for this part. OD-C2 and OD-C3 stay open for the store and for C11.

## 8. Next

C11 (earnings) waits for OD-C3 and its contract.
