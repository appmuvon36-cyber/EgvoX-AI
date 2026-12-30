# Capture Phase C12: Android app

- Date: 2026-12-30. Status: **IN PROGRESS.** This is the part that does not need the Play account (OD-C2) or a real phone.
- Requirements: production readiness of the client. No new FR-C. SEC-APP-1 to 10, Master PRD §24.4.
- Dependencies: C2 to C11; OD-C2, OD-C5 and OD-C6 are open.
- Touches: `apps/capture/android`, its workflow, `docs/operations/CAPTURE_ANDROID_RELEASE.md`. No migration, no endpoint.
- Evidence required: passing CI on the released commit, release check, answers for the Data safety form that match the code, results on real
  phones, the owner's authorization.

## 1. Findings of the review and what was done

| Finding | Action |
|---|---|
| No way to an account deletion from the app | Fixed: "Privacy and account deletion" in the profile opens the existing request form |
| No answers for the Data safety form of Google Play | Drafted from what the code sends, in `CAPTURE_ANDROID_RELEASE.md` §2 |
| It was not known whether the build meets the technical conditions of Google Play | Checked: target API 36, app bundle builds, native libraries aligned to 16 KB |
| The deletion page needs a sign-in, and the erasure function does not name Capture data | Open, website and backend |

## 2. Security requirements in the app

| ID | State | Evidence |
|---|---|---|
| SEC-APP-1, 6, 7 | Met in the build | `check-release-apk.sh`: no secrets, exact list of permissions, no cleartext, no backup |
| SEC-APP-2 | Met on emulators | `SecureStorageTest` |
| SEC-APP-3 | Met with test vectors | Bundle tests in `:core`, "instructions that do not verify stop the preparation" |
| SEC-APP-4 | Met on emulators | `RecordingTest`, staged file tests in `:core` |
| SEC-APP-5 | Met | The camera's output is encrypted while it is written; no plain file exists |
| SEC-APP-8 | Met by design, app switcher unverified on a phone | `MainActivity.hideFromAppSwitcher`. Log lines name only sizes and camera errors |
| SEC-APP-9 | Met in tests | `AppContainerTest`, `UploadsTest` |
| SEC-APP-10 | Not applicable | The app has no push messages |

## 3. Checks run

Local, 2026-12-30:

| Check | Result |
|---|---|
| `ScreenLayoutTest` (four layouts) and `CaptureUiTest` | Passed. The rest of the suite was not run locally; CI runs it |
| `:app:lintDebug`, `:app:assembleRelease`, `check-release-apk.sh`, `:app:bundleRelease` | Passed |
| 16 KB alignment of the APK and of all 16 native libraries | Passed |
| Generated files `--check` (C12) | Passed |
| CI run 52763007225 (8837ef5): complete unit suite, lint, release check, API 29, API 36 | Passed |

## 4. Gaps

Real phone, real camera, production API with an account, production-signed bundle, TalkBack, Play Integrity: UNVERIFIED. The link to the
website was not opened with a signed-in account.

## 5. Owner decisions

OD-C2, OD-C5, OD-C6, phones and participants for the device test, a public deletion page, and the release itself. See the checklist in
`docs/operations/CAPTURE_ANDROID_RELEASE.md`.

## 6. Next

The device matrix and one complete task on the production API, once the owner has allowed them.
