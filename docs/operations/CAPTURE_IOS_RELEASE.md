# EgvoX Capture for iPhone: release material

Status 2026-12-30: DRAFT. Nothing has been sent to Apple. A release needs the owner's authorization and OD-C2.

## 1. Release checklist

| # | Step | Who | State |
|---|---|---|---|
| 1 | Apple Developer account, final app ID, signing certificate (OD-C2) | Owner | Open. `ai.egvox.capture` in `Config/Base.xcconfig` is a placeholder |
| 2 | Legal texts of each country reviewed and published (OD-C5) | Owner, lawyer | Open. Drafts in `docs/capture/legal` |
| 3 | Audio policy (OD-C6). Until then no profile records audio and the microphone is never asked for | Owner | Open |
| 4 | Account deletion also covers Capture data, see section 4 | Backend, security | Open |
| 5 | Complete macOS suite passes in one run, with release build and bundle scan | iOS | Open, see `CAPTURE_PHASE_C11_IOS.md` |
| 6 | Device matrix on real iPhones: camera, heat, calls, full storage, headstrap, background upload, VoiceOver | Owner (phones, participants), iOS | Open |
| 7 | One task from sign-in to a decision on the production API with an authorised account | Owner, iOS | Open |
| 8 | Release values set at build time: `EGVOX_API_URL`, `EGVOX_SUPABASE_URL`, `EGVOX_SUPABASE_PUBLISHABLE_KEY` (publishable only) | iOS | Open. The app shows a configuration screen without them |
| 9 | `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` raised | iOS | Open, now 0.1.0 (1) |
| 10 | Data declaration of section 2 entered in App Store Connect and compared with Xcode's privacy report | Owner, iOS | Draft |
| 11 | Listing text, screenshots, age rating, support and privacy addresses | Owner, UI/UX | Text drafted in section 3 |
| 12 | Encryption answer confirmed. `ITSAppUsesNonExemptEncryption` is `false`, because the app uses only the encryption of iOS (TLS, Keychain, CryptoKit) | Owner | To confirm |
| 13 | Test account for App Review with a task that can be recorded | Owner, backend | Open. AGENTS.md forbids invented production data, so the owner decides how |
| 14 | Written release authorization | Owner | Open |

## 2. Data declaration (App Privacy)

It has to match `EgvoXCapture/Resources/PrivacyInfo.xcprivacy`. All of it is linked to the person. Nothing is used for tracking.

| Apple category | What the app sends | Purpose |
|---|---|---|
| Email address | Sign-in | App functionality |
| User ID | Account of every request | App functionality |
| Device ID | Install ID made by the app, phone model, iOS and app version | App functionality |
| Photos or videos | The recorded task video | App functionality; other purposes: licensed datasets under the terms of the Work Order |
| Head movement | Accelerometer and gyroscope samples taken while recording, when the task asks for them. The phone is worn on the head. They go into the file that is uploaded with the video | App functionality; other purposes: as for the video |
| Other data types | Difference to UTC when a recording starts. It hints at a time zone, not at a place | App functionality; other purposes: as for the video |
| Other user content | Text of a dispute or a note to QA | App functionality |
| Other financial info | Amount of a requested withdrawal, reference to a saved payout account | App functionality |
| Other usage data | Events of a recording (start, interruption, guidance), consent given | App functionality |
| Performance data | Camera start time, dropped frames, model speed, upload recoveries, heat level | App functionality, analytics |

Not collected: location, contacts, photo library, advertising ID, browsing or search history, crash reports.
**Audio data** has to be added if OD-C6 allows sound. Identity documents are handled on the website, not in the app.

## 3. Listing text (draft, the owner approves the wording)

| Field | English | Bahasa Indonesia |
|---|---|---|
| Name | EgvoX Capture | EgvoX Capture |
| Subtitle (30) | Record tasks, get reviewed | Rekam task, lalu ditinjau |

**English.** EgvoX Capture is for contributors who record everyday tasks from their own point of view. Choose a task, read the
instructions, prepare your phone, and record. Recordings are encrypted on your phone and can wait for Wi-Fi before they are sent. See the
decision on every recording, answer a request for a new one, and follow your earnings. You need an EgvoX account, and some tasks need a
verified identity.

**Bahasa Indonesia.** EgvoX Capture untuk kontributor yang merekam kegiatan sehari-hari dari sudut pandang mereka sendiri. Pilih task, baca
instruksinya, siapkan ponsel, lalu rekam. Rekaman dienkripsi di ponsel dan dapat menunggu Wi-Fi sebelum dikirim. Lihat keputusan untuk
setiap rekaman, rekam ulang bila diminta, dan pantau pendapatan Anda. Anda memerlukan akun EgvoX, dan sebagian task memerlukan identitas
terverifikasi.

No amounts, no promise of income and no claim about automatic acceptance may be added.

**Notes for App Review.** The camera is used only while a task is prepared or recorded. The person agrees to the recording terms before
the first recording of a task. The app never decides on acceptance or payment. Account deletion: profile, "Privacy and account deletion".

## 4. Account deletion

Apple asks apps with account creation to let people start the deletion in the app; a direct link to the web page is accepted
([guideline 5.1.1(v)](https://developer.apple.com/help/app-review/guideline-reference/5-1-1-account-deletion)). The profile screen
links to the existing request form (`/workspace?tab=settings`, `POST /privacy/requests`, type `deletion`).

Open on the server (`docs/engineering/CAPTURE_PHASE_C12_BACKEND.md`): migration 20261230000100 extends the erasure to Capture data but
is not applied yet, and a contributor who ever had a Work Order cannot be erased, because a Work Order never ends. Both wait for the
owner. Until then Apple's requirement is met in the app only, not on the server.
