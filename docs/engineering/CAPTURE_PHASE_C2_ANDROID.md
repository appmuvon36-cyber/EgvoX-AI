# Capture Phase C2: Android app

- Date: 2026-12-27. Scope: the Android part of C2. The server and iOS report separately.
- Requirements: FR-C-01, FR-C-02, FR-C-03 (registration), FR-C-04 (client side), FR-C-06 (status); SEC-APP-1, 2, 7, 8, 9.
- Dependencies: the C1 contract, the C2 device endpoints. Open owner decisions: OD-C1 (test phones), OD-C2 (store identifiers).
- No migration and no endpoint comes from this part.

## 1. Delivered

| Item | Location in `apps/capture/android` |
|---|---|
| Sign-in with the existing EgvoX account, TOTP step, refresh rotation, local sign-out | `core/.../auth` |
| FastAPI client: one refresh after a 401, request ID, device header, `device_revoked` ends the session | `core/.../net` |
| Tokens encrypted by an Android Keystore key (StrongBox when present) | `app/.../security`, `core/.../crypto` |
| One SQLCipher database per account with its own sealed key | `app/.../data` |
| Device registration after every sign-in; list and revoke devices | `core/.../device`, `app/.../ui/account` |
| Signature verification of C1 envelopes | `core/.../signing` |
| Five tabs, home, verification status, profile, language EN/ID | `app/.../ui` |
| CI | `.github/workflows/capture-android.yml` |

## 2. Decisions

- **Ed25519:** Android documents `Signature` "Ed25519" only from
  [API 33](https://developer.android.com/reference/java/security/Signature); the app supports API 29. It therefore uses the
  Bouncy Castle 1.87 lightweight verifier on every version, without registering a provider. All shared vectors give the
  contract result. No production key is pinned yet: the server has none before C3.
- **Minimum version API 29:** the first with the thermal status API that recording needs.
- **SEC-APP-9:** cached account data and tokens are erased whenever a session ends, and leftovers of an interrupted erase go
  at the next start. Recordings do not exist before C4 and will get their own keys.
- **App switcher:** Android 13 and later hide only the preview. Older versions can do that only by also blocking screenshots.
- `ai.egvox.capture` is a placeholder identifier until OD-C2.

## 3. Checks run

Local, 2026-12-27, JDK 21, Android SDK 37.1:

| Check | Result |
|---|---|
| `:core:test` | 39 of 39 passed, including all shared signature vectors |
| `:app:testDebugUnitTest` (Robolectric, API 36) | 22 of 22 passed: account change, expiry, revocation, sign-in, MFA, screens in EN and ID, dark, 200% text at 360 dp |
| `:app:lintDebug`, warnings as errors | Passed. `MonochromeLauncherIcon` is off because no monochrome artwork exists |
| `:app:assembleRelease` with R8, then `check-release-apk.sh` | Passed: no secrets or test keys, only the INTERNET permission, no backup, no cleartext |
| Generated tokens and strings `--check` | Passed |

Emulator tests: see section 6.

## 4. Gaps

| Point | State |
|---|---|
| Sign-in against the real Supabase project and API | UNVERIFIED. Tests use an in-memory backend. The device endpoints are in production since 2026-12-27, but no signed-in request from an app has been made |
| Hardware-backed Keystore, StrongBox, TalkBack and OEM behaviour | UNVERIFIED until OD-C1 supplies phones |
| Play Integrity | Not built: needs the store identifier and Play project from OD-C2. The server reports `unavailable` and blocks nothing |
| App telemetry | Not built: none of the contract's metrics has a source before the camera (C4) |
| "Update the app" screen | Text exists, but no endpoint reports a minimum version yet |
| Repeating registration once after an unbound-device 403 | Belongs to the first command that needs the device header, in C3 |
| Help | Opens the existing `/resources` page, because the website has no help page |
| Themed launcher icon | Waits for monochrome artwork from the owner |

## 5. Next

C3 Android: task list and detail, eligibility, reservation, consent, signed bundle use with pinned production keys, and the
phone check. OD-C5 and OD-C6 block releasing real tasks, not the screens.

## 6. CI

GitHub Actions run 52184838754 on `ad14dbb`: all three jobs passed.

- Build, unit tests, lint, unsigned release build and the release APK check.
- Instrumented tests on emulators with Android 10 (API 29) and Android 16 (API 36): the Keystore key is not exportable and seals
  the session, the database files hold no plain text and do not open without the key, and only the active account's data survives.
- The earlier runs failed before any instrumented test started: first an outdated emulator action, then too little free disk.
