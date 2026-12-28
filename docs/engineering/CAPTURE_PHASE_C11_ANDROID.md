# Capture Phase C11: Android app

- Date: 2026-12-28. Scope: the Android part of C11, with two additions that were requested on the same day: the list of recommended
  phones (FR-C-07) and the size limit of a video. The server and iOS report separately.
- Requirements, client side: FR-C-70, FR-C-72, FR-C-73, FR-C-74, FR-C-07.
- Dependencies: the C11 contract (034efe2) and its server (`CAPTURE_PHASE_C11_BACKEND.md`), the existing payout routes, the phone
  contract (ab71bab), `Bundle.max_video_bytes` (245b0ac), screen rules `CAPTURE_SCREEN_STATES.md` §5.2 and §5.3, shared strings
  (`--phase C11`).
- Touches: `apps/capture/android` and its workflow. No migration, no endpoint, and no new local table.
- Evidence required: tests of the requests, of typed amounts and of every flow; layout at 200% text, dark and on its side; lint; release
  APK check. A real balance and a real withdrawal need the deployed server and the owner's consent.

## 1. Delivered

| Part | Behaviour | Location in `apps/capture/android` |
|---|---|---|
| Balances | One card for the whole account, a separate one for what Capture still expects. An estimate that leaves recordings out shows no amount | `app/.../ui/earnings/EarningsScreen.kt`, `core/.../earnings/EarningsApi.kt` |
| History | Newest first, with "show more". Amounts that were taken back carry a minus | same, `EarningsModel.kt` |
| Details | Units, before deductions, deductions, net, the reason in words, and a link to the QA decision of each recording | `EarningsScreen.kt` |
| Withdraw | The server decides whether it is possible. One reason instead of the form if not. A question before the request, and cancelling while it waits for review | `WithdrawScreen.kt`, `WithdrawModel.kt`, `core/.../earnings/PayoutApi.kt` |
| Typed amounts | Thousands and decimals in both languages. Rupiah are whole | `core/.../earnings/TypedAmount.kt` |
| Home | The available balance, hidden at zero | `ui/shell/HomeScreen.kt` |
| Phones | The name and advice for this phone, the list for Android and iPhone, and a way there when a phone does not fit a task | `ui/account/PhonesScreen.kt`, `DevicesScreen.kt`, `core/.../device/PhoneModel.kt` |
| Video size | The checklist names the longest recording. The recording ends before the limit, and the review says why (9246229) | `core/.../record/VideoSize.kt`, `ui/record/CameraSteps.kt` |

## 2. Decisions

- **No second way to move money.** Withdrawals use the payout routes of the Marketplace. Payout accounts are only changed on the web.
- **The app adds nothing up** and knows no rate, fee or minimum. All of them come from the server.
- **The balance is stored for reading, withdrawals are not.** Without a network the last balance shows its time and the button is off.
  Nothing is queued.
- **An unanswered request** is repeated with the same Idempotency-Key while the amount stays the same. A refusal ends the attempt.
- **English sentences of the server** (`reason`, `notice`, `failure_reason`) are not shown; the codes are translated. Only the reason
  that a person wrote for a rejected withdrawal appears, as plain text.
- **The phone list is advice.** Only the phone check of a task decides whether a phone can record. A server without the list shows nothing
  about it.

## 3. Checks run

Local, 2026-12-28:

| Check | Result |
|---|---|
| `:core:test`, `:app:testDebugUnitTest` | 327 tests: 325 passed in the full run. The two others were one layout test of the size limit, in two layouts, that tapped before the phone check had finished. The test now waits; it passed in all four layouts afterwards. The full suite was not run again |
| New | `EarningsApiTest`, `TypedAmountTest`, `EarningsTest`, and five flows in `ScreenLayoutTest` in four layouts |
| `:app:lintDebug` | Passed |
| `:app:assembleRelease`, `check-release-apk.sh` | Passed |
| Generated files `--check` (C11) | Passed |

CI and what it found:

- Run 52359813457 (477e51d, with the video size limit but before earnings): build, API 29 and API 36 passed.
- Run 52358730797 (ddb1397) failed on API 36: a killed app had left no motion samples. They were stored per 200, so a slow sensor could lose
  many seconds. They are now also stored every two seconds (6084988).
- Run 52363268428 (408ae75, with C11) failed in one layout test, so the emulator jobs did not start. The test reported video before the
  recorder had taken up the first frame. A real camera goes on reporting; the test now waits. It failed in one of three local runs before
  and in none of six afterwards.
- Run 52371532265 (fd6edab, with C11 and both corrections): build, unit tests, lint, release check, API 29 and API 36 passed.

## 4. Security notes

- No new permission, address or key. Every call goes to FastAPI.
- The stored balance is in the encrypted database of the account and is deleted with the session (SEC-APP-9).
- The app never asks for an account number and shows only the masked hint of the server.
- Biometrics before a withdrawal (FR-C-05) are optional and not in this phase.

## 5. Gaps

| Point | State |
|---|---|
| The production API | The C11 and phone routes are not deployed yet. Until then the earnings tab says that the section is not available, and nothing about the phone list appears |
| A real balance and a real withdrawal | UNVERIFIED. Tested only against stand-ins with the shapes of the contract |
| The size estimate against a real encoder | UNVERIFIED on a phone |
| TalkBack | UNVERIFIED on a device |

## 6. Owner decisions

Migrations 20261228001000 and 20261228001100 and the deployment of the API wait for the owner. OD-C2 (store account, app ID, credentials)
is open. No amount, rate or minimum was assumed.

## 7. Next

C12, after the server of C11 is live and a test on a real phone has been authorised.
