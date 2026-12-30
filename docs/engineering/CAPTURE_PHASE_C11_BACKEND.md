# Capture C11 backend: earnings, and the phone list (FR-C-07)

Scope: FR-C-70 to FR-C-75, and FR-C-07, which the owner asked for on 2026-12-28 while C11 was open.

- Dependencies: C10 (recordings follow their QA item), the Phase 11 acceptance records and releases, the Phase 8 ledger and the existing payout workflow, OD-C3
  (decided 2026-12-28: every recording is paid by the `price_basis` of its own Work Order).
- Touched functions: `post_ledger_transaction`, `capture_review_evaluations`. New table: `capture_phone_models`; no earlier migration has a list of phones.
- No second ledger: Phase 11 already posts a release when a QA batch is closed, also for a Capture recording.
- Production: both migrations live since 2026-12-30 (applied by the owner; functions, columns, constraints, index, policy and grants equal the repository; history rows recorded). `egvox-api` runs `8abfe30` since 2026-12-30 12:26 UTC: `/health` 200, the new routes 401 without a session, no error in the start log.

## 1. Delivered

| Part | Where |
|---|---|
| Ledger postings take turns; missing evidence is shown to the reviewer | `supabase/migrations/20261228001000_capture_c11_earnings.sql`, MD5 `7b5aac51b36d0c93c789f59d3c196b02` |
| Phone list | `supabase/migrations/20261228001100_capture_phone_models.sql`, MD5 `48321910aa259b6198c7c900cc70f831` |
| `GET /capture/earnings/summary`, `GET /capture/earnings` (read only) | `backend/domains/capture/api/earnings.py`, `backend/domains/capture/earnings.py` |
| Releases of one Work Order are priced one after the other | `backend/domains/qa/api/router.py` |
| `reason_code` in `GET /payments/{region}/payouts/eligibility` | `backend/domains/payments/api/router.py` |
| `GET /capture/phone-models`, `/admin/capture/phone-models` (GET, POST, PUT), `phone_model` of a device | `phone_models.py`, `devices.py` |

`reason_code` is null or one of `nothing_payable`, `payout_account_missing`, `destination_cooling_off`, `payout_open`, `below_minimum`.

## 2. Behaviour

1. **pending** is an estimate for recordings in an open QA batch without a decision. It uses the same function as the release, including the milestone cap.
   **approved** is accepted, but the batch is still open or the organization's funds are missing. Both cover Capture only.
2. **available**, **payout_in_progress** and **paid** are the one wallet of the account, so they include Marketplace and referral income.
3. One entry of the history is one QA batch. The ledger has no amount per recording, so none is invented when a batch holds several.
4. Withdrawing, disputes, adjustments and the referral program are the existing ones. Their rules did not change.
5. The phone list is advice. A phone that is not on it is never refused. No phone is seeded; the 35 drafts in
   `packages/api-contracts/capture/phone-models.draft.json` have to be added and activated by staff.

6. The bundle of a task tells the app the largest video the server accepts (`max_video_bytes`), so the app ends a recording before it is too large to send.
   Without `MEDIA_MAX_UPLOAD_BYTES` it is 50 MB, the limit of the Supabase Free plan; production does not set the variable. After an upgrade the owner raises
   the storage limit and the variable. The scanner limit of 1.9 GB always applies on top.

## 3. Faults found in existing code and fixed

These also affected the Marketplace, because both use the same code.

| Fault | Effect | Fix |
|---|---|---|
| Two QA batches of one Work Order closed at the same moment read the same released total | Each could pay the full milestone. The test paid 500 USD on a 300 USD milestone | A lock per Work Order for closing a batch and for resolving a dispute |
| Two postings at the same moment could each pass the balance check | An account could go below zero | The posting function locks the accounts before the check |
| The contributor cannot read the organization's billing region | A retry of a waiting payment or a dispute that the contributor accepted last never reached the ledger | The region now comes from the existing QA context function |

None of them happened in production: on 2026-12-28 it had no acceptance record, no ledger posting and no payout (read-only check).

## 4. Security

- The earnings routes read the signed-in contributor's own rows only, need a registered device, and change nothing.
- The phone list is written by staff with `capture.device.manage`, AAL2 and a recent TOTP, through one function that writes an audit event. RLS shows
  drafts to staff only.
- Model codes are compared as text, never as a pattern.

## 5. Tests that were run (2026-12-28, local PostgreSQL 16, synthetic data)

- `test_capture_earnings.py`: 14 passed. Four closings of one batch give one posting (scenario 15), three payout requests give one payout, three retries and three
  acceptances of a dispute post once. After each step every posting is balanced and the contributor holds exactly what the records say.
- The two tests for simultaneous work fail with the old code and pass with the new code.
- `test_capture_phone_models.py`: 2 passed. `capture_c11_earnings.test.sql` (pgTAP): 20 passed.
- All Capture tests, all other backend tests and all 51 pgTAP files passed. CI: see the commit.

## 6. Gaps

- UNVERIFIED: use with a signed-in account in production; the payout to a real provider.
- A failed or slow payment provider is not covered here; that is the existing payout workflow.
- Owner: the 50 MB limit of the Supabase Free plan is still open.

## 7. Next

C12 (release hardening). It needs OD-C2 for the store accounts.
