# Capture Phase C7: Android app

- Date: 2026-12-28. Scope: the Android part of C7. The catalog's console, its endpoints and iOS report separately.
- Requirements: FR-C-50 to FR-C-53, client side, and the light and stability checks that C6 left open.
- Dependencies: `PROMPTS.md` and `IMAGE_QUALITY.md` with their vectors, signed task bundles (C3), the recorder (C4), the event
  log (C5), coverage (C6), shared strings (`--phase C7`).
- Touches: `apps/capture/android` and its workflow. No server table, migration or endpoint.
- Evidence required: the shared vectors, recorder and layout tests with a silent stand-in for the voice, text at 200%, lint,
  release APK check. Speech, vibration and TalkBack need a physical phone.

## 1. Delivered

| Requirement | Behaviour | Location in `apps/capture/android` |
|---|---|---|
| FR-C-50 | Only sentences of the signed catalog are spoken, in English or Indonesian, with voices that work offline. A catalog that does not match its pin makes the task unusable | `core/.../prompt/PromptCatalog.kt`, `task/TaskBundle.kt`, `app/.../record/Prompter.kt` |
| FR-C-51 | One prompt at a time by priority, with a cooldown for each kind and for all of them. A prompt returns only after its cause has cleared for good. Banner and vibration remain when the voice cannot speak | `core/.../prompt/PromptResolver.kt`, `app/.../ui/record/RecordScreen.kt` |
| FR-C-52 | The voice needs permission of the profile. Shown, suppressed and missing prompts are logged, and so is a change of the audio route | `core/.../record/RecordingEvent.kt`, `app/.../record/Recorder.kt` |
| FR-C-53 | Switch and volume in the profile screen. A banner that was not spoken is announced to TalkBack | `ui/account/AccountScreen.kt`, `RecordScreen.kt` |
| Picture checks | Too dark, too bright and unstable, with onset and clear times. They are logged, can lead to a prompt, and are marked in the review | `core/.../model/ImageQuality.kt`, `app/.../record/LightMeter.kt`, `SegmentRecorder.kt` |

Voice and picture checks run only when a signed profile switches them on. None does (OD-C1, OD-C6).

## 2. Decisions

- **One banner.** While a warning about heat, storage or battery is shown, the prompt takes the place of its explanation. A
  screen reader announces the two lines separately.
- **With large text and guidance chips** the readings of battery, heat and storage give way to the picture. A problem has the banner.
- **Heat, storage and a stopped recording** already have a message on the screen, so the catalog's sentence is only spoken.
- **Leaving the app or taking a call** says nothing. Every other stop is announced.
- **The voice is silent** when the media volume is at zero. It lowers other sound and does not stop it.
- **Light is measured on small copies** (about 640 × 360) of the recorded frames. Thresholds have to be evaluated at that size.
  A phone that cannot deliver a third picture stream records without these checks.
- **Results that stop coming** never open a warning and suspend the prompt of an open one.

## 3. Also changed in C4

- The encoder is asked for a key frame every second of video. Some encoders count frames instead of time, and on a slow camera
  the first second would not have been safe yet when the app died.

## 4. Checks run

Local, 2026-12-28:

| Check | Result |
|---|---|
| `:core:test`, `:app:testDebugUnitTest` | 254 of 254 passed. After the last review changes both suites passed again |
| Vectors `prompt-resolver.json` and `image-quality.json` | Passed as part of the above |
| `:app:lintDebug` | Passed. It first reported two errors in the new code: a value annotated differently by two platform classes, now suppressed at that one function |
| `:app:assembleRelease`, `check-release-apk.sh` | Passed |
| Generated files `--check` (C7) | Passed |

## 5. Security notes

- One permission was added: `VIBRATE`. It needs no consent of the person. The app still asks for no location.
- Sentences come only from the signed catalog. Nothing is sent to a speech service.
- Pictures for the light checks stay in memory and are never stored or sent. Only the kind and time of a warning are logged.

## 6. Gaps

| Point | State |
|---|---|
| Speech, vibration, audio focus and volume on a phone | UNVERIFIED |
| Whether speech or vibration can be heard in the audio track or seen in the motion data | UNVERIFIED. TalkBack speaking through the loudspeaker could be recorded too (OD-C6) |
| TalkBack | UNVERIFIED on a device. Labels and live regions exist |
| Catalog signed by the server | UNVERIFIED. The app contains the production key since d416a46, but nothing signed with it has been opened yet |
| Light checks on phones: a third stream, colour range before Android 13, effect on heat | UNVERIFIED |
| Rate of false prompts and warnings | Not measured. Needs the OD-C1 recordings |

## 7. Owner decisions

- **OD-C1:** thresholds, cooldowns and activation, after the evaluation recordings.
- **OD-C6:** whether a prompt may be heard in the audio track.
- **Prompt texts:** a draft is in `CAPTURE_SCREEN_STATES.md` §7.2. Publishing it approves it.

## 8. CI

Pending for 3846370.

## 9. Next

The next Android parts are in C10 (recording detail with the decision, reasons and revision) and C11 (earnings, needs OD-C3).
Both wait for their server contracts.
