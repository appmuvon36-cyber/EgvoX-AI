# Capture C12, backend part 1: account deletion

Date: 2026-12-30. The rest of C12 (security review, load test, monitoring, runbooks, release) is not part of this report.

## 1. Scope
- C12 in `docs/capture/CAPTURE_EXECUTION_PLAN.md`: privacy review before the release. Raised by the iOS release review (Apple guideline 5.1.1(v)).
- Depends on the Phase 17 privacy requests, the C5 purge and the C3 reservations. No new table, route or account system.
- Production: **migration not applied.** It waits for the owner's choice below.

## 2. What was missing
| Data | Before | Now, when staff apply the erasure |
|---|---|---|
| Registered phones | Already revoked by the C2 trigger | Same |
| Open reservations | Stayed until they expired | Ended (`REVOKED_BY_OPS`) |
| Unfinished recordings | Stayed | Discarded, files deleted by the existing worker |
| Sent videos without a QA acceptance | Stayed without an end date | Rejected with `account_deleted`, deleted after the `rejected_media` period (30 days), with the sidecar and derived files |
| Accepted videos | Stayed, not named | Stay, listed on the request as retained |
| Consent, reservation, recording and device records | Stayed, not named | Stay as evidence, listed on the request |
| Email, password, phone number, sign-in methods | Stayed | Deleted; the account is banned and the address can register again |
| Personal data export | No Capture records | Has a `capture` section, without storage keys |

An open QA review of a Capture recording now blocks the erasure, next to the existing blocks (legal hold, open Work Order, open dispute, organization owner).

## 3. Files
- `supabase/migrations/20261230000100_capture_c12_account_deletion.sql`: three helpers that no role can call directly; `dsr_erasure_assessment`, `dsr_apply_erasure` and
  `dsr_build_export` are the Phase 17 functions with the Capture steps added.
- `backend/tests/test_capture_account_deletion.py`, `supabase/tests/capture_c12_account_deletion.test.sql`.
- Routes: unchanged. The erasure still needs `compliance.dsr.manage`, AAL2 and a recent TOTP, and is audited.

## 4. Open
1. **A Work Order never ends.** No code sets `canceled`, and there is no completed status, so the block "open Work Order" stays for ever: a contributor who ever had a
   Work Order cannot be deleted. Ending one must also return the committed funds that were not spent, which no code does today. This is a Marketplace flow and needs
   the owner's decision.
2. A payable balance or a payout in progress does not block the erasure. Afterwards the person cannot sign in to withdraw it. To be settled together with item 1.
3. A person whose account was deleted cannot read the in-app notice about the closed request; staff have to confirm it another way.
4. Owner and lawyer: the retention periods and which records may be kept. The periods of Phase 17 still await legal review.
5. UNVERIFIED: a real deletion in production, and the hosted Auth service with an erased account.
