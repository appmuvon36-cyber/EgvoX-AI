# Capture Phase C10: iOS app

- Date: 2026-12-28. Scope: the iOS part of C10. C8 (media pipeline) and C9 (annotation) have no part in the app. The server, the web
  consoles and Android report separately.
- Requirements, client side: FR-C-64 (the decision classes are shown), FR-C-65 (only the existing QA decides), FR-C-68 (disputes use
  the existing route).
- Dependencies: C5 uploads, C3 reservations and signed bundles, the C10 contract (5cbd891, 9c11ff4, ff62415), the existing QA routes,
  screen rules `CAPTURE_SCREEN_STATES.md` §5 and §5.1, shared strings (`--phase C10`).
- Touches: `apps/capture/ios` and its workflow. No server table, migration or endpoint.
- Evidence required: tests of the requests, the timeline and every command; a UI flow from an arrived recording to recording again;
  accessibility audit; large text; release build and bundle scan. A real decision needs a signed-in account on the server.

## 1. Delivered

| Part | Behaviour | Location in `apps/capture/ios` |
|---|---|---|
| Status list | Task title, state in words, recordings that are ready for QA first. A saved copy without a network | `Features/ProductionView`, `CaptureCore`: `Review/ReviewRepository` |
| Status of one recording | Four steps, with a time only where the server gives one. A recording that ended early shows only the steps that were done | `Review/RecordingDetail`, `Features/RecordingReviewView` |
| Send to QA | All eligible recordings of this app from the same Work Order, ticked. One open milestone is used, several have to be chosen from. One batch per recording; one batch for all when `terms.unit_basis` is `milestone` | `Review/RecordingReview`, `Features/RecordingReviewView` |
| Withdraw | Until the review starts, after a question | same |
| Reasons | The server's labels, also of inactive codes. An unknown code is never shown raw. Notes and evidence are plain text | same |
| Record again | Only when the server names a deadline. The app first compares the open reservation with the one of the recording | same |
| Dispute | Only on a final batch with a revision or rejection and no open dispute. The text survives a refusal | same |
| Slot still in use | A recording that cannot be registered yet stays on the phone, with "retry" and "discard" | `Features/ProductionView` |
| Home | At most three newest decisions, and only if there are any | `Features/HomeView` |

## 2. Decisions

- **Sending and disputing are screens**, not sheets. Large text and the keyboard need the room.
- **Commands wait for a fresh answer.** The saved copy is only for reading. Nothing is queued without a network.
- **A lost answer** is repeated with the same Idempotency-Key. A refusal ends the attempt, so the next one gets a new key.
- **One recording per batch** (FR-C-71), each with its own key. If a later one fails, the earlier ones stay sent and are not repeated.
- **After any 409** the status is loaded again. If the recording can still be sent, the app points to the Work Order; otherwise it says
  that the status has changed.
- **Not read at all:** amounts (C11), results of automatic checks, and who reviews.

## 3. Checks run

| Check | Result |
|---|---|
| CaptureCore on Linux | 119 tests passed, 12 of them new (`ReviewTests`) |
| Secret scan of `apps/capture/ios` | No leaks |
| Generated files `--check` (C10) | Passed |
| macOS: compilation, `testRecordingGoesThroughQA`, `testDarkModeAndLargeText`, release build and bundle scan | **PENDING** |
| Complete suite with C10 | **PENDING** |

Server, recordings, decisions and keys in the tests are synthetic and exist only in test sources.

## 4. Security notes

- No new permission, address or key. Every call goes to FastAPI. The app does not touch Supabase tables.
- Saved copies are in the encrypted database of the account and are deleted with the session (SEC-APP-9).
- Text of reviewers is never turned into a link.

## 5. Gaps

| Point | State |
|---|---|
| The production API | UNVERIFIED with a signed-in account. The C10 server runs since 2026-12-28 17:01 UTC (reported by the backend thread) |
| A whole round: send, revision, record again, accept | Tested only against stand-ins with the shapes of the contract |
| Answering a dispute | Not in the app, by design. The app points to the website |
| News while the screen is open | Read when the screen opens, returns or is pulled down. There is no push message |
| VoiceOver | UNVERIFIED on an iPhone |

## 6. Owner decisions

None is needed for this part. OD-C2 (store) and OD-C3 (rates, for C11) stay open.

## 7. Next

C11 (earnings) waits for OD-C3 and its contract.
