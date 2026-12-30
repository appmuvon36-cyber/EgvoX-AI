# Capture Phase C11: iOS app

- Date: 2026-12-30. Scope: the iOS part of C11. The server and Android report separately. The phone list (FR-C-07) and the video size
  limit are in `CAPTURE_PHASE_C10_IOS.md`.
- Requirements, client side: FR-C-70, FR-C-72, FR-C-73, FR-C-74 (shown and used, never calculated here), FR-C-75 (a link to the
  existing program).
- Dependencies: C10, the C11 contract (034efe2) and its server (`CAPTURE_PHASE_C11_BACKEND.md`), the existing payout routes, OD-C3
  (decided), screen rules `CAPTURE_SCREEN_STATES.md` §5.2 and §5.3, shared strings (`--phase C11`).
- Touches: `apps/capture/ios` and its workflow. No migration, no endpoint, no new local table.
- Evidence required: tests of the requests, of typed amounts, of every refusal; a UI flow from the balance to a cancelled withdrawal;
  accessibility audit; dark mode with large text; release build and bundle scan. A real balance needs the deployed server.

## 1. Delivered

| Part | Behaviour | Location in `apps/capture/ios` |
|---|---|---|
| Balances | One card for the whole account, a separate one for what Capture still expects. An estimate that leaves recordings out shows no amount | `Features/EarningsView`, `CaptureCore`: `Earnings/EarningsList` |
| History | Newest first, with "show more". Amounts that were taken back carry a minus | same |
| Details | Units, before deductions, deductions, net, the reason in words, and a way to the QA decision of each recording | `Features/EarningsView`, `Earnings/Earning` |
| Withdraw | The server decides whether it is possible, otherwise one reason replaces the form. A question before the request, and cancelling while it is queued | `Features/WithdrawView`, `Earnings/Withdrawal`, `Earnings/Payout` |
| Typed amounts | Thousands and decimals in both languages. Rupiah are whole | `Earnings/Payout` (`TypedAmount`) |
| Home | The available balance, hidden at zero | `Features/EarningsView` (`BalanceSummary`) |

Endpoints used: `GET /capture/earnings/summary`, `GET /capture/earnings`, `GET /payments/{region}/payouts/eligibility`,
`GET /payments/{region}/payout-accounts`, `GET` and `POST /payments/{region}/payouts`, `POST /payments/{region}/payouts/{id}/cancel`.

## 2. Decisions

- **No second way to move money.** Withdrawals use the payout routes of the Marketplace. Payout accounts are changed on the web only.
- **The app adds nothing up** and knows no rate, fee or minimum.
- **The balance is saved for reading, withdrawals are not.** Without a network the last balance shows its time and the button is off.
  Nothing is queued.
- **A lost answer** is repeated with the same Idempotency-Key while the amount stays the same. A refusal ends the attempt.
- **English sentences of the server** (`reason`, `notice`, `failure_reason`) are not shown. Only the reason that a person wrote for a
  rejected withdrawal appears, as plain text.
- **A server without C11** answers 404. The tab then says that the section is not available, and Home shows nothing.

## 3. Checks run

| Check | Result |
|---|---|
| CaptureCore on Linux | 135 tests passed, 12 of them new (`EarningsTests`) |
| Secret scan of `apps/capture/ios` | No leaks |
| `testDarkModeAndLargeText`, `testSignInNavigateAndSignOut` on macOS | Passed in run 52735367904 (51d9f81), before the last change below |
| `testEarningsAndWithdrawal` on macOS, with accessibility audit | Passed in run 52757532722 (99e1500). Before it: 52732904150 failed because the password offer of iOS covered the app, 52735367904 on two text size findings. The history no longer uses a lazy list |
| Release build and bundle scan | Passed in run 52757532722 |
| Complete macOS suite (41 tests) | **NOT PASSED IN ONE RUN.** Run 52743074229 was stopped by the time limit of 40 minutes, without a result per test. The limit is now 70 minutes. In C10 38 of 40 tests passed in one run and the other two after a fix. The complete suite has to pass before the release (C12) |

Balances, payouts and accounts in the tests are synthetic and exist only in test sources.

## 4. Security notes

- No new permission, address or key. Every call goes to FastAPI.
- The saved balance is in the encrypted database of the account and is deleted with the session (SEC-APP-9). The earnings and withdrawal
  screens are hidden in the app switcher like all others (SEC-APP-8).
- The app never asks for an account number and shows only the masked hint of the server.

## 5. Gaps

| Point | State |
|---|---|
| The production API | The C11 routes and `/capture/phone-models` are deployed since 2026-12-30 12:26 UTC (backend thread) and answer 401 without a sign-in (checked). UNVERIFIED with an account. The phone list is empty until staff fill it |
| A real balance and a real withdrawal | UNVERIFIED. Tested only against stand-ins with the shapes of the contract |
| Biometrics before a withdrawal (FR-C-05, P1) | Optional and not part of this phase |
| Older screens together with the changes of C11 | UNVERIFIED in one run, see the complete suite in section 3 |
| VoiceOver | UNVERIFIED on an iPhone |

## 6. Owner decisions

The C11 server is deployed. OD-C2 (store account, app ID) is open. No amount, rate or minimum was assumed.

## 7. Next

C12 (production readiness): it needs OD-C2 and an authorised test on a real iPhone.
