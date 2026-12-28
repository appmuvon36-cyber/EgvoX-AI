# Capture Phase C7: iOS app

- Date: 2026-12-28. Scope: the iOS part of C7. The catalog's console, its endpoints and Android report separately.
- Requirements: FR-C-50 to FR-C-53, client side, and the light and stability checks that C6 left open.
- Dependencies: `PROMPTS.md` and `IMAGE_QUALITY.md` with their vectors, signed task bundles (C3), the recorder (C4), the event log (C5),
  coverage (C6), shared strings (`--phase C7`).
- Touches: `apps/capture/ios` and its workflow. No server table, migration or endpoint.
- Evidence required: the shared vectors; a UI flow with a signed synthetic catalog; accessibility audit; release build and bundle
  scan. Speech, vibration and VoiceOver need a physical iPhone.

## 1. Delivered

| Requirement | Behaviour | Location in `apps/capture/ios` |
|---|---|---|
| FR-C-50 | Only sentences of the signed catalog are shown and spoken, in English or Indonesian, with voices on the phone. A catalog that does not match its pin makes the task unusable | `CaptureCore`: `Detection/Prompts`, `TaskBundle`; app: `Platform/Prompter` |
| FR-C-51 | One prompt at a time by priority, with a cooldown for each kind and for all of them. Banner and vibration remain when the voice cannot speak | `Detection/Prompts`, `Recording/RecordingEngine`, `Features/RecorderView` |
| FR-C-52 | The voice needs permission of the profile, and is not used while audio is recorded unless the profile allows it. Prompts, a missing voice and a change of the audio route are logged | `Detection/Prompts`, `Recording/RecordingEvent`, `Recording/Recorder` |
| FR-C-53 | Switch and volume in the profile screen. A prompt that was not spoken is announced to VoiceOver | `Features/AccountView`, `Recording/Recorder` |
| Picture checks | Too dark, too bright and unstable, with onset and clear times. They are logged, can lead to a prompt, and are listed in the review | `Detection/ImageQuality`, `Recording/LightMeter` |

Prompts, voice and picture checks run only when a signed profile switches them on. None does (OD-C1, OD-C6).

## 2. Decisions

- **One banner.** While a warning about heat, storage or battery is shown, the prompt takes the place of its explanation.
- **Heat, storage and a stopped recording** already have a message on the screen, so the catalog's sentence is only spoken.
- **Leaving the app or taking a call** says nothing. Other interruptions are announced.
- **The voice is silent** when the volume of the phone is at zero. iOS lowers other sound while it speaks.
- **Speech calls never run between two frames.** They have a queue of their own, so the log says "voice" when the sentence was handed over.
- **Light is measured on a copy** with a long side of 640 pixels, scaled from the recorded frame. No extra camera stream is needed.
- **Review:** missing objects, warnings and spoken prompts are in one list by time, apart from the facts of the recording.

## 3. Checks run

| Check | Result |
|---|---|
| CaptureCore on Linux | 107 tests passed, including the shared prompt and image quality vectors |
| Secret scan of `apps/capture/ios` | No leaks |
| First macOS run, [52317148810](https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/52317148810) | Did not compile: overlapping access in the prompt closure, fixed in `16c784a` |
| Guidance test, both audits, and camera screens in dark mode with large text, on `16c784a`, [52317840255](https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/52317840255) | All passed |
| Release build and bundle scan, same run | Passed |
| Complete suite with C6 and C7, `ddee0c1`, [52320610869](https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/52320610869) | 34 of 36 passed. In `testCameraScreensAccessibilityAudit` and `testRecordInterruptReviewAndRecover` the countdown ended before the test could tap "Start recording". The tests now wait for the countdown. Both run again with C10: see `CAPTURE_PHASE_C10_IOS.md` |

Servers, catalogs, limits, accounts and keys in the tests are synthetic and exist only in test sources and the debug build.

## 4. Security notes

- No permission was added. Nothing is sent to a speech service.
- Pictures for the light checks stay in memory. Only the kind and time of a warning are logged.

## 5. Gaps

| Point | State |
|---|---|
| Speech, vibration, volume and audio route on an iPhone | UNVERIFIED |
| Whether speech or vibration can be heard in an audio track or seen in the motion data | UNVERIFIED. VoiceOver through the loudspeaker could be recorded too (OD-C6) |
| Stability check | UNVERIFIED on a phone. The simulator has no gyroscope |
| Load of the light check on a phone | Not measured |
| Catalog signed by the server | UNVERIFIED. Nothing signed with the production key has been opened yet |
| Rate of false prompts and warnings | Not measured. Needs the OD-C1 recordings |

## 6. Owner decisions

- **OD-C1:** thresholds, cooldowns and activation, after the evaluation recordings.
- **OD-C6:** whether a prompt may be heard in the audio track.
- **Prompt texts:** a draft is in `CAPTURE_SCREEN_STATES.md` §7.2. Publishing it approves it.

## 7. Next

C8 (media pipeline) and C9 (annotation) have no work in the app. The next iOS work is C10: sending recordings to QA, decisions,
recording again and disputes, after `CAPTURE_SCREEN_STATES.md` §5.1 and the C10 contract.
