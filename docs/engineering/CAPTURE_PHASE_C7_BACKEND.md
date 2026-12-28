# Capture C7 backend: signed prompt catalogs

Scope: FR-C-93 and FR-C-98, and the server part of FR-C-50 and FR-C-51. Contract: the C7 routes of the OpenAPI draft.

- Dependencies: C3 profiles and signing; the C6 migration runs first.
- Owner decisions: OD-C6 (audio policy) keeps **voice guidance off**. A catalog may already be used for visual prompts.

## 1. Delivered

| Part | Where |
|---|---|
| Table `capture_prompt_catalogs` and its functions; no text is seeded | `supabase/migrations/20261228000600_capture_c7_prompts.sql`, MD5 `2d9d72f307c5b897039e0804e224d1e5` |
| Four staff routes with the existing permission `capture.profile.manage` | `backend/domains/capture/api/prompts.py` |
| Publishing a profile checks the catalog it names | `backend/domains/capture/api/admin_tasks.py` |
| The task bundle carries the signed catalog and pins its hash | `backend/domains/capture/api/tasks.py` |

No earlier migration has a table for prompt texts.

## 2. Behaviour

- A catalog is a draft until staff publish it. Publishing is the approval of the English and Indonesian texts, signs them and freezes them.
- A profile that names a catalog can be published only when the catalog is published and the profile has a cooldown for every
  `cooldown_key` (`prompt_catalog_not_published`, `cooldown_missing`).
- A catalog signed with a revoked key is not sent: the task bundle answers 503 `signing_unavailable`, as for a profile.
- A profile may carry the `quality` part, because both phone apps read it (Android `3846370`, iOS `6953931`). `quality.enabled` is
  refused with `feature_not_available` until OD-C1 measurements exist.

## 3. Checks run

| Check | Result |
|---|---|
| pytest, Python 3.13, all backend tests against PostgreSQL 16 | Passed; `test_capture_prompts.py` has 6 tests |
| pgTAP `capture_c7_prompts.test.sql` | 11 of 11; the six Capture files pass together |
| ruff, static migration check, migration applied twice | Passed |
| GitHub EgvoX CI | Green on `36535ab` (run 52258137137) |

## 4. Security notes

- Staff routes need AAL2 with a recent TOTP, in the API and in the database, and write an audit event.
- The API role only reads the table under RLS. Browser roles and the worker have no access. A phone gets a catalog only inside the
  bundle of a task that the contributor has reserved.

## 5. Gaps

| Gap | State |
|---|---|
| Migration in production | Live since 2026-12-28. Functions, columns, constraints, indexes, policies, triggers and grants match the repository, and the history has the version |
| Deploy | Live on `1bad5bb` since 09:18 UTC. The routes answer 401 without a session. Signed-in use is UNVERIFIED |
| Catalog texts | Drafts of the UI thread; staff approve them by publishing |
| Voice guidance | Off until the prompt evaluation and OD-C6 |

## 6. Next

C8 needs a benchmark and the owner's approval for a separate media worker. The other backend part is C9, automatic quality checks.
