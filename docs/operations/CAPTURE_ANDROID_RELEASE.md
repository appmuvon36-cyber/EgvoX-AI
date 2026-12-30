# EgvoX Capture for Android: release material

Status 2026-12-30: DRAFT. Nothing has been sent to Google. A release needs the owner's authorization and OD-C2.

## 1. Release checklist

| # | Step | Who | State |
|---|---|---|---|
| 1 | Google Play developer account, final app ID, upload key and Play App Signing (OD-C2) | Owner | Open. `ai.egvox.capture` in `app/build.gradle.kts` is a placeholder and cannot be changed after the first upload |
| 2 | Legal texts of each country reviewed and published (OD-C5), and the address of the privacy policy | Owner, lawyer | Open. Drafts in `docs/capture/legal` |
| 3 | Audio policy (OD-C6). Until then no profile records audio and the microphone is never asked for | Owner | Open |
| 4 | Account deletion also covers Capture data, see section 4 | Backend, security | Open |
| 5 | Unit tests, lint, release check and both emulator jobs pass on the released commit | Android | See `CAPTURE_PHASE_C12_ANDROID.md` |
| 6 | Device matrix on real phones: camera, encoder, heat, calls, full storage, headstrap, background upload, TalkBack | Owner (phones, participants), Android | Open |
| 7 | One task from sign-in to a decision on the production API with an authorised account | Owner, Android | Open |
| 8 | Production addresses and the publishable key set at build time (`apps/capture/android/README.md`) | Android | Open for a store build. The app shows a configuration screen without them |
| 9 | `versionCode` and `versionName` raised | Android | Open, now 1 (0.1.0) |
| 10 | Data safety form filled in from section 2 | Owner, Android | Draft |
| 11 | Listing text, screenshots, content rating, target audience, support address | Owner, UI/UX | Text drafted in section 3 |
| 12 | Test account for Google's review with a task that can be recorded | Owner, backend | Open. AGENTS.md forbids invented production data, so the owner decides how |
| 13 | Written release authorization | Owner | Open |

Technical conditions that the current build meets: target API 36, which Google Play
[asks for since 2026-08-31](https://support.google.com/googleplay/android-developer/answer/11926878); an app bundle can be built
(`:app:bundleRelease`, unsigned); all native libraries are aligned to 16 KB.

## 2. Data safety form

Definitions: [Play Console Help](https://support.google.com/googleplay/android-developer/answer/10787469). Everything is encrypted in
transit, linked to the account, and required for the feature that sends it.

| Data type of Google | What the app sends | Purpose |
|---|---|---|
| Email address | Sign-in | App functionality, account management |
| User IDs | Account of every request | App functionality, account management |
| Device or other IDs | Install ID made by the app. With it go the phone model and the Android and app version | App functionality, security |
| Videos | The recorded task video | App functionality |
| Other user-generated content | Text of a dispute | App functionality |
| Other financial info | Amount of a requested withdrawal | App functionality |
| App interactions | Events of a recording (start, interruption, guidance), consent given | App functionality |
| Diagnostics | Heat level and low storage while recording, upload state | App functionality |
| Other info, to be confirmed with the lawyer | Motion samples (acceleration and rotation) and the time zone offset, both stored with a video | App functionality |

- Not collected: location, contacts, photos of the library, advertising ID, crash reports. The app contains no analytics or advertising SDK.
- **Voice or sound recordings** have to be added if OD-C6 allows sound.
- **Sharing is an open question for the owner and the lawyer.** Accepted videos reach the client of the Work Order. Whether that counts as
  sharing, or falls under an exception of Google, depends on the published terms.
- Identity documents and payout accounts are handled on the website, not in the app.
- "Can users ask for deletion?": yes. Address: `https://egvox.com/workspace?tab=settings`, see section 4.

Permissions that need an explanation in the review: camera and microphone (only while a reserved task is prepared or recorded; the
microphone only for tasks with sound). `check-release-apk.sh` fails when any other permission appears.

## 3. Listing text (draft, the owner approves the wording)

| Field | English | Bahasa Indonesia |
|---|---|---|
| Name (30) | EgvoX Capture | EgvoX Capture |
| Short description (80) | Record tasks from your point of view and follow every decision. | Rekam task dari sudut pandang Anda dan pantau setiap keputusannya. |

The full description is the one in `CAPTURE_IOS_RELEASE.md` §3, so that both stores say the same. No amounts, no promise of income and no
claim about automatic acceptance may be added.

## 4. Account deletion

Google asks apps in which an account can be created for a way to delete it in the app **and** on the web, and accepts a link in the app to
the web page ([requirements](https://support.google.com/googleplay/android-developer/answer/13327111)). EgvoX Capture opens the website for
registration, so the rule may not apply strictly. The app meets the first half anyway: profile, "Privacy and account deletion".

Open:

- The page sits behind the sign-in of the website. Google wants a page that works, names the app or the developer, and shows clearly how to
  ask for deletion. A public page that explains the steps is the safe choice. That is work on the website and needs the owner's approval.
- `dsr_apply_erasure` (migration 20261206000100) does not name Capture recordings, reservations or registered phones. This is already with
  the backend thread, see `CAPTURE_IOS_RELEASE.md` §4.
