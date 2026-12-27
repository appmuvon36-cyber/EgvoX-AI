# Capture Phase C2: iOS app

- Date: 2026-12-27. Scope: the iOS part of C2. The server and Android report separately.
- Requirements: FR-C-01, FR-C-02, FR-C-03 (registration), FR-C-04 (client side), FR-C-06 (status), PRD §8 telemetry (client);
  SEC-APP-1, 2, 7, 8, 9.
- Dependencies: the C1 contract, the C2 device endpoints. Open owner decisions: OD-C1 (test phones), OD-C2 (store identifiers).
- No migration and no endpoint comes from this part.

## 1. Delivered

| Item | Location in `apps/capture/ios` |
|---|---|
| Sign-in with the existing EgvoX account, TOTP step, refresh rotation, local sign-out | `CaptureCore`: `AuthClient`, `SessionManager` |
| FastAPI client: one refresh after a 401, request ID, device header, `device_revoked` | `CaptureCore`: `APIClient` |
| Device registration at every sign-in and launch; list and revoke devices | `CaptureCore`: `Devices`; `Features/AccountView` |
| Verification status of the existing Marketplace case | `CaptureCore`: `Verification`; `Features/HomeView` |
| Telemetry queue and upload. Only `thermal_state_level` has a source in C2 | `CaptureCore`: `Telemetry` |
| Canonical JSON and Ed25519 verification of C1 envelopes (CryptoKit) | `CaptureCore`: `CanonicalJSON`, `SignedArtifact` |
| Keychain items for this phone only; SQLite rows sealed with AES-GCM, outside backups | `Platform/` |
| Five tabs, home, account, languages EN/ID, light and dark, Inter, app-switcher cover | `App/`, `Design/`, `Features/` |
| CI | `.github/workflows/capture-ios.yml` |

No third-party package. Inter is bundled with its OFL license; icons are Lucide (ISC), the same set as the Web.

## 2. Decisions

- **Tab bar:** the bar is our own because the centre Record button is not possible in `TabView`. Labels stop
  growing at the xLarge text size and use the large content viewer. This differs from `CAPTURE_SCREEN_STATES.md` §8.1, which
  assumes `TabView`.
- **SEC-APP-9:** cached data and tokens are erased whenever a session ends. Recordings do not exist before C4 and will get their
  own keys.
- **Reinstall:** Keychain items outlive the app, so the first start of a new installation removes them.
- **No production signing key is pinned:** the server has none before C3, so the verifier refuses every envelope.
- `ai.egvox.capture` is a placeholder identifier until OD-C2.

## 3. Checks run

GitHub Actions [run 52182420614](https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/52182420614) on `beb4913`, passed:

| Check | Result |
|---|---|
| `swift test` on Linux (Swift 6.2) | 36 of 36 passed |
| `swift test` on macOS, adding the CryptoKit tests with all shared signature vectors, 12 refusals included | 39 of 39 passed |
| App tests on the iPhone 17 simulator: Keychain, encrypted store, wipe, reinstall, EN/ID strings, fonts, no location permission | 10 of 10 passed |
| UI tests on the simulator: sign-in, wrong password, TOTP, relaunch, revoked device, revoke another device, language, sign-out, dark with large text, accessibility audit | 7 of 7 passed |
| Generated tokens and strings `--check` | Passed |
| Unsigned release build (`iphoneos`) and bundle scan: no secret or test key, no transport security exception | Passed |

UI tests use an HTTP stub inside the test runner. Nothing of it is in the app.

Accepted accessibility audit findings, listed in `ContributorFlowTests.isReviewed`:

| Finding | Reason |
|---|---|
| Contrast of "Capture" beside the logo | Part of the logo; `teal700` on white is 4.79:1 |
| The email address is not human-readable | It is an address |
| Text size and contrast of the tab bar | See section 2. Selected label 4.79:1 (light) and 5.50:1 (dark), other labels 5.33:1 and 6.73:1; the selected icon on its shape 4.08:1 and 4.55:1, above the 3:1 for icons |

## 4. Gaps

| Point | State |
|---|---|
| Sign-in against the real Supabase project and API | UNVERIFIED. The app was tested only against the stub |
| Behaviour on a physical iPhone, including VoiceOver and file protection while locked | UNVERIFIED until OD-C1 supplies phones |
| Simulator screenshots | Kept 7 days as a CI artifact; not reviewed by anyone yet, because the build session cannot reach GitHub's artifact storage |
| App Attest | Not built: needs the app identifier and team from OD-C2. The server reports `unavailable` and blocks nothing |
| Signed build, TestFlight | Waits for OD-C2 |
| Starting offline with a registered phone | Shows "registration failed" with retry until online. To be solved with offline tasks in C3 and recording in C4 |
| Repeating registration once after an unbound-device 403 | Belongs to the first command that needs the device header, in C3 |
| "Update the app" screen | Text exists, but no endpoint reports a minimum version yet |
| Help | Opens the existing `/resources` page, because the website has no help page |

## 5. Next

C3 iOS: task list and detail, eligibility, reservation, consent, signed bundle use with pinned production keys, and the phone
check. OD-C5 and OD-C6 block releasing real tasks, not the screens.
