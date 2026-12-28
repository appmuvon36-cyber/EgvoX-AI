# Capture Phase C3: backend (signed profiles, tasks, rights gate, reservations)

- Date: 2026-12-27. Scope: the server part of C3. The Android and iOS parts report separately.
- Requirements: FR-C-10, 11, 12, 13, 16, 17, 90, 91, 98, and the server data for FR-C-14 (phone checks).
- Dependencies: the C1 contract, the C2 devices, existing Work Orders, Official Projects, specification bindings and
  acknowledgements.
- Open owner decisions: OD-C5 (minimum age, prohibited scenes, consent text) and OD-C6 (audio default). They block releasing a real
  task, not the mechanism.

## 1. Delivered

| Item | Location |
|---|---|
| Migration: four tables, two permissions, two legal document kinds, `country_configurations.capture_minimum_age` | `supabase/migrations/20261228000200_capture_c3_tasks.sql` |
| Contributor endpoints | `backend/domains/capture/api/tasks.py` |
| Operations endpoints | `backend/domains/capture/api/admin_tasks.py` |
| Ed25519 signing on the server | `backend/domains/capture/signing.py`, three settings in `backend/shared/config.py` |
| Oversized Capture bodies are read and dropped before the 413 (the 502 found in C2) | `backend/app/main.py` |
| Minimum age and the two document kinds in the country API; labels in the web console | `backend/domains/global_ops/`, `apps/web/workspace/GlobalOperationsViews.tsx` |
| Indonesian text for every static Capture message. The i18n test now also reads `CaptureError` | `backend/shared/messages_id.py`, `backend/tests/test_i18n_messages.py` |

New tables: `capture_profile_versions`, `capture_tasks`, `capture_task_reservations`, `capture_consents`. None of them is created by
the 47 earlier migrations. `capture_acknowledgements` stays the record for the specification and SOP; `capture_consents` adds the legal
documents and the age statement.

| Method and path | Who |
|---|---|
| `GET /capture/tasks`, `GET /capture/tasks/{id}` | Contributor with a Work Order for the task |
| `POST /capture/tasks/{id}/reservations`, `POST /capture/reservations/{id}/release` | Contributor, own registered device |
| `POST /capture/tasks/{id}/consent`, `GET /capture/tasks/{id}/bundle` | Contributor holding a slot |
| `GET`, `POST /admin/capture/profiles`; `PUT /admin/capture/profiles/{id}`; `POST .../publish` | `capture.profile.manage` |
| `GET /admin/capture/task-sources`; `GET`, `POST /admin/capture/tasks`; `POST /admin/capture/tasks/{id}/release`; `POST .../revoke` | `capture.task.manage` |

Both permissions belong to Super Admin and Data Operations and need AAL2 with a recent TOTP.

## 2. Behaviour

- A task points at one Work Order binding or one official work package. It stores no amount: the reward shown is read from the
  Work Order terms.
- Slots are counted under a lock on the task row. A contributor has at most one open slot per task, which is also a unique index.
- A held slot expires after the time that staff set on the task, or at the end of its window. No default is built in.
- A published profile is frozen. The database accepts the signed envelope only if its payload equals the stored draft.
- Release needs eight rights items. The database checks six itself. Staff confirm two: training permission and export scope.
- Consent is tied to the binding version, the documents published now and the current minimum age. If one changes, the app must ask
  again.
- The Capture consent and prohibited-scenes texts cannot be published while they contain `[[`, the mark for undecided points in the
  drafts in `docs/capture/legal`.
- Without a signing key, publish and bundle answer 503 `signing_unavailable`. The public RFC 8032 test key is refused.

Contract changes: `GET /admin/capture/task-sources` lists what a task can point at, and `AdminTask` has `source_summary`. Both show
names only, no amounts and no freelancer. `GET /capture/tasks/{id}/bundle` can return 403 `task_not_eligible`. The server never sends
`specification_incompatible`, because a mismatch is refused when the task is created and released.

## 3. Checks run

Local, PostgreSQL 16 with stand-ins for the `auth` and `storage` schemas:

| Check | Result |
|---|---|
| Migration on a database with the 47 earlier ones, run twice | Passed |
| pgTAP, 43 files | Passed, 34 checks in the C3 file |
| Backend pytest | 503 passed, none failed |
| Migration validation, ruff on the new API files | Passed |

The tests include 17 for C3: a race for the last slot, a denial matrix over every route, key rotation and revocation, and changed
documents.

GitHub Actions and production: see section 6.

## 4. Security notes

- `anon` and `authenticated` have no access to the four tables. The API role has only `SELECT` under RLS; writes go through functions.
- The signing key exists only as a Railway variable. The API logs the public half and the key ID, never the seed.
- Every staff write adds an audit event with the actor. Revoking a task ends its open slots at once.

## 5. Gaps

| Point | State |
|---|---|
| Releasing a real task | Blocked by OD-C5, OD-C6 and by retention policies that are not approved |
| Production signing key and `signing-keys.json` | Set by the owner in Railway on 2026-12-28 as `cap-202612-01`; the public half from the startup log is in `signing-keys.json` |
| Training permission as data | The contract has no field for it, so it is a staff confirmation in the audit event |
| Console screens for profiles, tasks and the minimum age | Built: `CAPTURE_PHASE_C3_CONSOLE.md` |
| Active reservations: start, expiry and submission | C4 |
| Signed-in requests in production | UNVERIFIED |

## 6. CI and production

- First run, 52188806234 on `e2c965e`: failed. One C3 pgTAP file printed a function result that the runner read as a test line; fixed in
  the next commit. The secret scan flagged two iOS test variables of a key type, false positives that the iOS
  thread renamed in `5cc6da0`.
- Run 52190536299 on `c996edc`, which holds the final migration and code: all six jobs passed.
- Production database: applied by the owner on 2026-12-28. Functions, columns, constraints, indexes, policies, triggers and grants match the
  repository, and the history has the version. `capture_minimum_age` is 18 for Indonesia only (owner decision). Railway: deployed at 08:24 UTC on
  commit `a8a5daa`.

## 7. Next

C4 backend: recordings, events and activation of a reserved slot. It does not depend on OD-C5 or OD-C6.
