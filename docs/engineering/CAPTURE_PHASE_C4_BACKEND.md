# Capture Phase C4: backend (recordings and event log)

- Date: 2026-12-28. Scope: the server part of C4. The Android and iOS recorders report separately.
- Requirements: FR-C-24, FR-C-26, FR-C-33 (registration part); SEC-API-8, SEC-DB-1, 2, 3, 5.
- Dependencies: C3 tasks and reservations, the sidecar contract (`RECORDING_SIDECAR.md`), Phase 10 `capture_sessions`.
- Owner decisions: none block this part. Two policies are open, see section 5.

## 1. Delivered

| Item | Location |
|---|---|
| Migration: `capture_recordings`, `capture_recording_events`, four nullable link columns on `capture_sessions` | `supabase/migrations/20261228000300_capture_c4_recordings.sql` |
| `POST /capture/recordings`, `POST /capture/recordings/{id}/events` | `backend/domains/capture/api/recordings.py` |
| 256 KiB body limit for these routes; a Marketplace status change on a Capture session is refused | `backend/app/main.py`, `backend/domains/capture/api/router.py` |

The two tables are in none of the 48 earlier migrations. Sessions stay in the existing `capture_sessions` table.

## 2. Behaviour

- The phone registers a finished recording. The first one turns the held slot into an active one and starts the one session of the slot.
- A slot holds one recording. A recording that ended as revision, rejected, blocked or failed makes room for another.
- The same request always returns the same recording, also with a new `Idempotency-Key` and after the task was revoked. Other data under
  the same recording ID gives 409.
- Registration needs the current consent, an eligible contributor, the exact profile and specification of the task, and no audio when the
  profile forbids it.
- Events are appended in order. A repeated batch adds nothing. A gap, a time that runs back or changed content gives 409 with the last
  stored number. The closed schema refuses unknown keys, so no coordinates or free text are stored.
- Nothing here can mark a recording as accepted: the database refuses every state change until C5 adds the verified ones.

Contract changes: `POST /capture/recordings` can also return 409 `slot_already_recorded` and 403 `task_not_eligible`.

## 3. Checks run

| Check | Result |
|---|---|
| Migration after the 48 earlier ones, run twice | Passed |
| pgTAP, 44 files | Passed after one correction in the new test file (18 checks for C4) |
| Backend pytest | 526 passed, none failed (6 for C4: parallel registration, parallel event batches, refusals, foreign access) |
| ruff, migration validation | Passed |
| GitHub EgvoX CI, run 52216298528 on `b325024` (contains C4) | All jobs green |

## 4. Security notes

- The tables have RLS, no access for `anon` and `authenticated`, and `SELECT` only for the API role. Writes go through two functions.
- A recording is bound to the account, the phone and the login session. Another phone of the same account gets 404.
- Device time, size and duration are stored as claims. C5 verifies the files.

## 5. Gaps

| Point | State |
|---|---|
| Grace period (FR-C-17) | Decided by the owner on 2026-12-28: 24 hours after the end of the task or of the held reservation, for a recording that started before that end. A revoked task, or a slot taken by someone else, stays refused. Added to the C4 migration, which was not live yet; two more tests |
| How long an active slot without an upload stays reserved | Owner decision, needed before C5 is released. Staff can revoke the task meanwhile |
| Upload, checksum verification, later states | C5 |
| Signed-in requests in production | Live since 2026-12-28 08:24 UTC on commit `a8a5daa`: health is 200 and the routes refuse a request without a session (401). A signed-in request with a real account is UNVERIFIED |

## 6. Next

C5 backend: first the worker faults F1 to F8, then upload sessions for video and sidecar, completion and the processing monitor.

## 7. Fault found in the existing media upload

The API gave clients the plain resumable upload address. Supabase Storage accepts an `x-signature` token only at
`/upload/resumable/sign`; the plain address needs a user JWT. Supabase's own example and storage tests use `/sign`, so `tus_endpoint()`
now returns it. This also affects the Marketplace web and mobile uploads. The fix works after the next deploy. An upload to the
real project has not been tested (UNVERIFIED).
