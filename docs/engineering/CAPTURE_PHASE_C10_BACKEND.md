# Capture C10 backend: quality review of a recording

Scope: FR-C-63 to FR-C-68, FR-C-92 and FR-C-98. FR-C-67 (partial acceptance) is unchanged Phase 11 behaviour: a batch is accepted per clip. FR-C-62 belongs to C9.

- Dependencies: C4 and C5 recordings, C8 analysis (optional evidence), the Phase 11 QA domain. C9 is not needed; it waits for OD-C4.
- Touched tables: `capture_recordings`, `capture_task_reservations`, `capture_tasks`, `qa_review_items`, `qa_decisions`, `qa_reason_codes` (one label).
- New tables: `capture_qa_policies`, `capture_qa_evaluations`. No earlier migration has a table for QA policies or automated evidence.
- Production: the owner ran both migrations; on 2026-12-28 17:00 UTC functions, options, grants, columns, constraints, indexes, policies and triggers matched the repository, and the history rows were added. egvox-api is pinned to `9fedb7c` (CI green, all six jobs), deployed with the owner's approval for one deploy.

## 1. Delivered

| Part | Where |
|---|---|
| Recording follows its QA item, recording again, one acceptance per slot and per video | `supabase/migrations/20261228000800_capture_c10_review.sql`, MD5 `bfac458b462b4a3cf327908d36ffd16d` |
| QA policies, evidence, what a reviewer sees | `supabase/migrations/20261228000900_capture_c10_evidence.sql`, MD5 `09cc5324ffeeb8fd6dbb10264aee892d` |
| `GET /capture/recordings/{id}`; `task_title`, `work_order_id`, `can_submit` in the list | `backend/domains/capture/api/recordings.py` |
| `/admin/capture/qa-policies` (GET, POST, PUT, publish), `qa_policy_version_id` of a task | `qa_policies.py`, `admin_tasks.py` |
| Evaluator (pure function) and its loop in the media worker | `backend/domains/capture/evaluation.py`, `backend/workers/media_pipeline.py` |

Submitting, reviewing, deciding and disputes use the existing `/qa` routes. There is no second decision table.

## 2. Behaviour

1. The contributor submits a verified recording with a milestone. The recording becomes `QA_PENDING`; withdrawing the batch returns it to `SERVER_REGISTERED`.
2. A person decides. The recording follows: `ACCEPTED`, `REVISION_REQUIRED` or `REJECTED`. A dispute can change that, with the reason `dispute_decision`.
3. After `REVISION_REQUIRED` the same slot takes one more recording until the task ends. The task and its bundle show the slot as active again. Another open
   slot of the task has to be finished first (`other_slot_open`).
4. The revision limit of the Work Order counts for the slot. Before, a new file would have started again at zero.
5. A rejection is final for its slot. The way on is a dispute.
6. A slot has at most one accepted recording, and the same video is accepted once if one of the files comes from Capture (F5, SEC-ST-6). This also holds for disputes.
7. A task may name a published QA policy. Then submission waits for the automated evidence, at most `evidence_deadline_minutes`. Without a policy nothing changes.
8. The evidence is advice. It never changes a recording, item, decision or ledger entry. The reviewer sees it after deciding when the recording is in the
   full-review sample, which is every recording until the policy sets a share. A failed hard gate is always shown, and accepting it needs a documented tolerance.

## 3. Security

- Decisions still need an assigned person who is not the contributor (Phase 11 guard, unchanged).
- All new writes go through definer functions with a fixed search path. The API role cannot read evidence; the function that shows it refuses the contributor, also with a QA role.
- Fixed an existing leak: `GET /qa/reviews/{id}`, `/qa/disputes` and `/qa/disputes/{id}` told the contributor which staff member reviewed or decided.
- Policy changes need AAL2 with a recent TOTP and are written to `audit_events`.

## 4. Checks run

| Check | Result |
|---|---|
| All backend tests, Python 3.13, PostgreSQL 16 | 743 passed. `test_onboarding_reminders.py` depends on the order of the test files and passed on its own |
| New tests | `test_capture_qa.py` 6, `test_capture_evaluation.py` 17, both through the real API and the worker code |
| pgTAP | All 50 files pass; `capture_c10_review` 8 of 8, `capture_c10_evidence` 10 of 10 |
| ruff, migrations applied twice | Passed |

## 5. Gaps

- No QA policy exists and no threshold is chosen. Until OD-C1 is measured, review is by people only.
- Metrics of detection, hands and movement are not available, so a policy that enables them cannot be published. They follow C9.
- Metrics from the video analysis stay empty until the analysis service runs on Railway.
- The evaluator runs with the media worker role and can only call two functions. ENGINE_DESIGN section 2 describes a separate role; that matters once inference runs (C9).
- UNVERIFIED: a signed-in reviewer using the web workspace with Capture recordings, and staff access to the derived files (proxy, frames).
- The replacement has to be recorded on the phone that holds the slot.

## 6. Owner decisions

- Whether a revision may be recorded after the task window. Today it may not.
- Values of a first QA policy, after the OD-C1 measurements: evidence deadline, thresholds and the share of full reviews.
- Creating the Railway service for video analysis.

## 7. Tahapan Implementasi Selanjutnya

1. Done: both migrations and one egvox-api deploy.
2. Apps: submit, result, recording again and dispute screens against the live routes.
3. C9 after OD-C4, C11 after OD-C3.
