# Capture Phase C12: iOS app

- Date: 2026-12-30. Status: **IN PROGRESS.** This is the part that does not need the Apple account (OD-C2) or a real iPhone.
- Requirements: production readiness of the client. No new FR-C. Master PRD §10 (scenarios) and §11 (stores), SEC-APP-1 to 10.
- Dependencies: C2 to C11; OD-C2, OD-C5 and OD-C6 are open.
- Touches: `apps/capture/ios`, its workflow, one shared string, `docs/operations/CAPTURE_IOS_RELEASE.md`. No migration, no endpoint.
- Evidence required: complete macOS suite in one run, release build, bundle scan, data declaration that matches the code, results on real
  iPhones, the owner's authorization.

## 1. Findings of the review and what was done

| Finding | Action |
|---|---|
| The privacy manifest declared no collected data, although the app sends email, videos and device data | Fixed: ten categories declared, none for tracking. They include motion samples and the time zone difference, which the Android thread pointed out |
| No way to start an account deletion from the app (App Store guideline 5.1.1(v)) | Fixed: "Privacy and account deletion" in the profile opens the existing request form |
| CI did not check the manifest | Fixed: the scan of the release bundle fails without the declaration, or when a location, contacts, tracking or photo library permission appears |
| The erasure function of the server did not cover all Capture data | Open. Migration 20261230000100 is written, not applied; Work Orders that never end still block an erasure (`CAPTURE_PHASE_C12_BACKEND.md`) |
| The complete suite has not passed in one run | Open. The time limit was too short and is now 70 minutes |

## 2. Security requirements in the app

| ID | State | Evidence |
|---|---|---|
| SEC-APP-1, 7 | Met in CI | Scan of the release bundle; HTTPS only, loopback only in debug builds |
| SEC-APP-2 | Met in the simulator | `testSessionRoundTripAndProtection`, `testReinstallDropsOldKeychainItems` |
| SEC-APP-3 | Met with test vectors | `SigningContractTests`, `testUnsignedInstructionsStopTheTask`. No bundle signed with the production key opened yet |
| SEC-APP-4 | Met in the simulator | `testRecordedVideoPlaysAndIsEncrypted` (also checks that backups leave it out) |
| SEC-APP-5 | Met in the simulator | The app writes encrypted files directly; upload parts are removed after use and at the next start |
| SEC-APP-6 | Met | `testBundleAsksForNoLocation`, bundle scan |
| SEC-APP-8 | Met by design, app switcher unverified on an iPhone | `RootView` covers every screen when the app is not active. The source has no log calls |
| SEC-APP-9 | Met in the simulator | `testRefusedRecordingStaysUntilSignOutDeletesIt`, `testRecordingSurvivesTheEndOfTheAppAndOtherAccounts` |
| SEC-APP-10 | Not applicable | The app has no push messages |

## 3. Scenarios of the Master PRD §10, client side

| Scenario | Test |
|---|---|
| 1 Recording to acceptance | `testRecordInterruptReviewAndRecover`, `testSendPauseAndConfirm`, `testRecordingGoesThroughQA`; not in one piece and not against the API |
| 2 Offline, then upload | `UploadQueueTests`, `testUploadGoesOnInTheBackground` |
| 3, 4, 5 Object missing, back, wrong | `testGuidanceIsShownAndReviewed`, `DetectionTests`, `PromptTests` with drawn frames |
| 6 Interruption | `testRecordInterruptReviewAndRecover`, `RecordingTests` |
| 7, 8, 9 Upload interrupted, repeated, invalid | `testContinuesAfterAnInterruption`, `testSendsEverythingOnce`, `testARefusalKeepsTheRecording` |
| 11, 12 Human review, revision | `ReviewTests`, `testRecordingGoesThroughQA` |
| 13 Task expired offline | `testBundleWorksOfflineUntilItExpires`, `testAnEndedReservationIsReplacedOnce` |
| 14 Blocked or withdrawn | `testCaptureRefusalDoesNotRegisterAgain`, `testRevokedDeviceIsLockedOut` |
| 17 Model revoked | `testARevokedModelIsDeletedUnlessARecordingUsesIt` |
| 10, 15, 16, 18 | Server only |

## 4. Checks run

| Check | Result |
|---|---|
| Generator `--phase C12 --platform ios --check`; Android stays unchanged at C11 | Passed |
| Generator tests | 8 passed |
| Privacy manifest is a valid property list | Passed |
| Syntax check of the app and its tests | Clean |
| Secret scan of `apps/capture/ios` | No leaks |
| `testAccessibilityAudit`, `testSignInNavigateAndSignOut` on macOS, release build and new bundle scan | Passed, macOS run 52793783231 on commit 5979d1a, which includes the ten-category privacy declaration. Three earlier runs the same day (52761688213, 52767019532, 52775249387) ended without starting because GitHub had no macOS runner |

## 5. Gaps

Real iPhone, real camera, production API with an account, production-signed bundle, background transfer, calls, heat, VoiceOver: UNVERIFIED.
CI screenshots could not be opened from here and are not reviewed.

## 6. Owner decisions

OD-C2, OD-C5, OD-C6, phones and participants for the device test, and the release itself. See the checklist in
`docs/operations/CAPTURE_IOS_RELEASE.md`.
