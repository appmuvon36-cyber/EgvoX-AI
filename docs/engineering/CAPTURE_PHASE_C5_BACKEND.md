# Capture Phase C5: backend (upload sessions, server verification, processing monitor)

- Date: 2026-12-28. Scope: the server part of C5. The Android and iOS upload clients report separately.
- Requirements: FR-C-30, 31, 33, 35, 96, 98; SEC-ST-2, SEC-DB-1, 2, 3; threat model F2, F6, F7, F8.
- Dependencies: C4 recordings, the C5 contract, the existing media tables, bucket, queue and worker.

## 1. Delivered

| Item | Location |
|---|---|
| Migration: Capture columns on `media_upload_sessions`, verification times and states on `capture_recordings`, job type `capture_sidecar`, permission `capture.processing.manage` | `supabase/migrations/20261228000400_capture_c5_uploads.sql` |
| `POST /capture/recordings/{id}/upload-session`, `POST /capture/recordings/{id}/complete`, `GET /capture/recordings` | `backend/domains/capture/api/uploads.py`, `recordings.py` |
| `GET /admin/capture/processing`, `POST /admin/capture/processing/jobs/{id}/requeue` | `backend/domains/capture/api/uploads.py` |
| Verification of the video and the sidecar | `backend/workers/media_pipeline.py`, `backend/domains/capture/media_rules.py` |

No new table: uploads, versions, jobs and the bucket are the existing ones. Migration MD5 `2055c07fad40b311a7f2f804628e8a43`.

## 2. Behaviour

- A session is open for 24 hours and belongs to one file of one recording. The same `Idempotency-Key` returns the same session with a new
  token. A new key replaces the open session. An ended key opens nothing.
- Every token needs the phone that made the recording, a live reservation and a funded Work Order.
- A token does not depend on the end of the task: a recording registered in the grace period can still be uploaded.
- `complete` compares hash and size with the declaration and with what storage reports. Parallel repeats create one file version.
- The worker then reads the whole file. The video needs a matching SHA-256, a clean malware scan, a readable MP4, the registered audio
  state, and only expected tracks, tags and boxes. The sidecar needs a matching hash and every line must fit the closed schema.
- Only when both files are verified does the recording become `SERVER_REGISTERED` and the reservation `SUBMITTED`.
- `CHECKSUM_MISMATCH` lets the phone send the file again. `REJECTED` and `POLICY_BLOCKED` end the recording and free the slot.
- `POST /capture/recordings/{id}/discard` gives up a recording before all its files arrived. It frees the slot, deletes what arrived and is audited.
- A fault on our side leaves the recording as it was. Staff see the dead job and can requeue it with a reason, which is audited.
  The monitor also returns the queue depth per status.
- The same video bytes in another recording are flagged as `duplicate_content`. Blocking a second acceptance belongs to C10.
- Marketplace upload routes cannot reach the files of a Capture recording; row policies enforce it in the database too.

A Capture Profile with `detection.max_result_gap_ms` or `detection.hands` cannot be published until both apps read these fields.

## 3. Checks run

| Check | Result |
|---|---|
| Migration on PostgreSQL 16 after C2 to C4, run twice | Passed |
| pgTAP, 45 files on PostgreSQL 16 | Passed (24 checks for C5, after correcting three faults in the new test file) |
| Backend pytest, Python 3.13 and Python 3.12 as a non-root user | 609 passed on each (20 for C5); 613 on Python 3.13 after the grace period, the queue depth and the discard command were added |
| ruff, static migration validation | Passed |
| GitHub EgvoX CI, run 52255517353 on `a8a5daa` (final C4 and C5) | All jobs green |

The tests use synthetic videos made by ffmpeg, storage in memory and a stand-in for the malware scanner.

## 4. Security notes

- The API role runs only the four API functions and the worker role only its three. Neither can accept a recording.
- Location is refused in tags, in `uuid`/XMP boxes, in telemetry tracks and in the sidecar, whose schema allows only numbers and fixed words.
- The sidecar gets no malware scan for that reason.
- File limits stop one sidecar from occupying the worker: 1 MiB per line and one million lines.

## 5. Gaps

| Point | State |
|---|---|
| Upload to the real Supabase project, real scanner, real phone files | UNVERIFIED |
| C5 migration on the real Supabase database | Applied by the owner on 2026-12-28. Functions, columns, constraints, indexes, policies, triggers, grants, reason codes and the bucket match the repository; the history has C4 and C5 |
| egvox-api on Railway | Live since 2026-12-28 08:24 UTC on commit `a8a5daa`: health is 200 and the routes refuse a request without a session (401). A signed-in request with a real account is UNVERIFIED. A body over the limit now gets 413 instead of 502 |
| Free plan: 50 MB per file | Owner action: storage refuses larger videos although the API accepts them |
| Malware scan above 100 MB (F1) | Open; such a video ends as a dead job, not as accepted |
| How long an active slot without upload stays reserved | Owner decision; a separate additive migration |
| Tags written by real Android and iOS encoders | UNVERIFIED: the allowlist may need additions after the first phone recording |

## 6. Release order

The C5 code reads the new columns also in the Marketplace upload route and the worker. **Migrations C3, C4 and C5 must all be live before
this code is deployed.** An earlier deploy must be pinned to a commit before C4.

## 7. Next

Apply C3, C4 and C5, deploy, then one verified upload. C6 backend: signed model files and revocations.
