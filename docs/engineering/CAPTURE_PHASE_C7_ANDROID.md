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
- **Light is measured on small copies**, 640 pixels on the long side. Thresholds have to be evaluated at that size. The app draws
  the picture for the screen itself and copies it on the way (`ScreenFeed.kt`), because CameraX refuses a third camera output beside
  the screen and the video. The video keeps its own output and never passes through this. It only happens when a signed profile
  switches a light check on.
- **The copy shows what the video shows** because both outputs have the same shape. If a phone has no such output, there are no copies.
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
| Light checks (too dark, too bright) | They run on the emulator (§8). UNVERIFIED on phones: heat, dropped frames, and the direction of the picture on phones whose camera sits differently |
| Phones that cannot deliver two direct outputs | CameraX would lead both through one stream and turn the video's size. The app refuses that and says that the camera is unavailable. How many phones this concerns is not known |
| Stability check | UNVERIFIED on a phone. It uses the gyroscope and needs no picture |
| Rate of false prompts and warnings | Not measured. Needs the OD-C1 recordings |

## 7. Owner decisions

- **OD-C1:** thresholds, cooldowns and activation, after the evaluation recordings.
- **OD-C6:** whether a prompt may be heard in the audio track.
- **Prompt texts:** a draft is in `CAPTURE_SCREEN_STATES.md` §7.2. Publishing it approves it.

## 8. CI

Run 52302492127 (b962ac3): build, unit tests, lint and release check passed. On API 29 and on API 36 the 7 earlier phone tests
passed. The eighth, new test failed on both, because it expected a warning from the light checks (§6). The recording itself ran.

The light checks then got their pictures from the screen's output. Run 52325492107 (ede3c2f) compared a copy with the frame of the
finished video that has the same time:

| Emulator and its camera | Result |
|---|---|
| API 36, `virtualscene` (a room) | All tests passed. The likeness of copy and video is 0.994 (1 is equal). Upside down, mirrored, turned or cut differently it is at most 0.782 |
| API 29 and 36, `emulated` | The comparison failed (0.474 and 0.768). The log shows two different scenes: this camera draws a new one for each output |
| API 29, `virtualscene` | No recording test could run. The camera took about a minute to open and then delivered no video |

So CI now uses `virtualscene` on API 36 and `emulated` on API 29. **The pictures are compared only on API 36.** On API 29 the test still
checks the warning, the recording and that copy and frame have the same time. With this setup run
52333967898 (0d61f9f) passed completely; the likeness on API 36 was 0.990.

## 9. Next

The next Android parts are in C10 (recording detail with the decision, reasons and revision) and C11 (earnings, needs OD-C3).
Both wait for their server contracts.
