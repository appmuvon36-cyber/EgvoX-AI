# Capture C6 backend: model registry and revocation

Scope: FR-C-41, FR-C-45, FR-C-94 and FR-C-98, server side. Contract: `MODEL_BUNDLE.md` and the C6 routes of the OpenAPI draft.

- Dependencies: C3 profiles, reservations and signing; the private storage client of Phase 09.
- Owner decisions: OD-C1 allows development and evaluation. No threshold, model or class is chosen here, and **no profile can enable detection yet**.

## 1. Delivered

| Part | Where |
|---|---|
| Tables `capture_model_files`, `capture_model_bundles`, `capture_model_revocations`; private bucket `capture-models-private`; permission `capture.model.manage` | `supabase/migrations/20261228000500_capture_c6_models.sql`, MD5 `743bc910b1fd501fd2eaf047be791626` |
| Nine staff routes and two contributor routes | `backend/domains/capture/api/models.py` |
| Task bundle carries the signed model bundle that its profile names | `backend/domains/capture/api/tasks.py` |
| Server logs the public half of the signing key at startup | `backend/domains/capture/signing.py` |
| Profiles may carry `detection.max_result_gap_ms` and `detection.hands`; both apps read them | `backend/domains/capture/api/admin_tasks.py` |

No earlier migration has a table for model files, bundles or revocations.

## 2. Behaviour

- A file is registered by hash, size and format, uploaded straight to storage with a token for that one object, and verified after the server
  has read all of it. A wrong object is deleted. Registering again checks an upload that finished without its check.
- A bundle is a draft until it is signed. Publishing refuses files that are not verified or differ, revoked versions, a published model
  version with other content, and missing provenance. A signed bundle cannot be changed or deleted.
- Provenance (source, licence, rights reference) stays with staff and is not in the manifest.
- A revocation is final and keeps its first reason. Publishing and revoking use one lock, so a revoked version is never signed.
- A phone gets a 10-minute address only for a file of a bundle that its own live slot names, on the device of that slot. Revoked: 410. Anything
  else: 404. A file that another valid model of the bundle also uses stays available.
- A revoked bundle, or one signed with a revoked key, is left out of new task bundles. The task still works without detection.
- The revocation list for phones holds ids only.

## 3. Checks run

| Check | Result |
|---|---|
| pytest, Python 3.13, all backend tests against PostgreSQL 16 | Passed; `test_capture_models.py` has 10 tests |
| pgTAP `capture_c6_models.test.sql` | 20 of 20 |
| All 46 pgTAP files | Passed |
| ruff, static migration check, migration applied twice | Passed |
| GitHub EgvoX CI | Green on `c6d753d` (run 52257593925) |

## 4. Security notes

- Every staff route needs AAL2 with a recent TOTP, in the API and in the database function, and writes an audit event.
- The API role only reads the three tables under RLS. Browser roles and the worker have no access.
- Signed addresses and upload tokens are never logged.
- Model files get no malware scan: the scanner knows no model format. The controls are the two staff roles, the hash and the signed manifest.
- The private signing key is never logged. A key that cannot be used is reported by a code and does not stop the API.

## 5. Gaps

| Gap | State |
|---|---|
| Migration in production | Live since 2026-12-28. Functions, columns, constraints, indexes, policies, triggers and grants match the repository, and the history has the version |
| Deploy | Live on `1bad5bb` since 09:18 UTC. The routes answer 401 without a session. Signed-in use is UNVERIFIED |
| Upload of a real model to the real project | UNVERIFIED. The Supabase Free plan limits a file to 50 MB |
| Canary release (FR-C-94) | Not in the contract yet |
| Turning detection on | Needs the evaluation of OD-C1, then a check that the bundle covers the profile (`missing_model_classes`) |
| Production signing key | Set by the owner in Railway on 2026-12-28 as `cap-202612-01`; the public half from the startup log is in `signing-keys.json` |

## 6. Next

C7 backend: signed prompt catalogues.
