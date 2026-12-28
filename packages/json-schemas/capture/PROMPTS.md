# Guidance prompts on the device (contract version 1.0, phase C7)

These rules make `CAPTURE_ENGINE_DESIGN.md` §4 exact, so that both apps choose the same prompt. `test-vectors/prompt-resolver.json` is the
shared test. Prompts are advice: they never stop a recording and never decide acceptance.

## 1. When guidance runs

- The task bundle has a verified prompt catalog, and `global_cooldown_ms` and the cooldown of every `cooldown_key` in it are numbers.
  Otherwise guidance is off and recording works as usual. The app's own banners, for example for low storage, do not depend on this.
- `voice_enabled` controls only the voice. A profile can use a catalog for visual prompts.
- Guidance does not need detection. Image quality, `storage_low`, `thermal_warning` and `recording_stopped` use the same resolver.

## 2. Needs

A need is a trigger, plus the object key for `object_missing`. It is what the contributor should fix now.

| Trigger | Opens | Closes |
|---|---|---|
| `object_missing` | The machine of that object enters MISSING (`MODEL_BUNDLE.md` §6) | It enters VISIBLE or UNKNOWN |
| `hands_not_visible`, `framing_off` | It becomes the prompt trigger of `MODEL_BUNDLE.md` §7 | The machine `visible`, or `framed`, enters VISIBLE or UNKNOWN |
| `storage_low`, `thermal_warning` | The app starts to show the matching warning | The warning ends |
| `recording_stopped` | The recorder stopped because of a failure | Recording resumes or is finalized |
| `too_dark`, `too_bright`, `camera_unstable` | The machine of that check enters MISSING (`IMAGE_QUALITY.md` §4) | It enters VISIBLE or UNKNOWN |

- An open need is **active** or **held**. It is held when its condition is not true at this moment: the machine is RECOVERING, hands have
  another trigger, or the detector or check is unavailable. A held need asks for nothing. Active again is the same need, not a new one.
- A recording pause closes every detector and image quality need, because its machine returns to UNKNOWN.
- The prompt of a need is the first one in the catalog with its trigger. Without one, the need asks for nothing and logs nothing.

## 3. Cooldowns

- Both cooldowns start when a prompt is shown. They use the recording clock (`offset_ms`) and continue during a pause.
- A cooldown has passed when the time since then is at least its value.
- The own cooldown belongs to the `cooldown_key`. Prompts with the same key share it. The global cooldown applies to every prompt.
- A `critical` prompt ignores the global cooldown, never its own.

## 4. Choosing

The order of prompts is: higher priority, then earlier in the catalog, then the order of `required_objects`. At most one prompt speaks
and at most one waits. Only the voice makes a prompt speak; without voice it is shown and the resolver is free again.

Run these steps after every change of a need, every detector result and the end of speech:

1. **Waiting prompt.** If its need is no longer active: `condition_cleared`.
2. **End of speech.** An error or a stop of the voice counts as its end.
3. **New needs.** Each need that opened now makes one request. If a cooldown has not passed: `cooldown`.
4. **Waiting prompt, when nothing speaks.** If a cooldown has not passed: `cooldown`. Otherwise it competes in step 5.
5. **Requests that remain.**
   - Nothing speaks: the first in order is shown. The others end with `higher_priority_active`.
   - A prompt speaks that is not critical, and the first in order is critical: the voice stops and the critical prompt is shown. The other
     requests end with `higher_priority_active`. A prompt that was already waiting keeps waiting.
   - Otherwise the first in order waits. It replaces a waiting prompt only with a higher priority. All others end with
     `higher_priority_active`.
6. **Reminder.** If step 5 had no request, nothing speaks and nothing waits: of the active needs whose cooldowns have both passed, the first
   in order is shown. A reminder that cannot be shown makes no request, so it logs nothing. `recording_stopped` has no reminder.

Every request ends in exactly one `prompt_shown` or `prompt_suppressed` event. When the recording ends, all needs close first, so a waiting
prompt gets its event before `recording_finalized`. A `recording_stopped` prompt after that event is shown but not logged.

## 5. Channels

`prompt_shown.channels` lists what was really used, in the order voice, visual, haptic.

- `visual`: always.
- `haptic`: when the prompt has it.
- `voice`: only when all hold: the prompt has it, `voice_enabled`, the contributor has not turned it off, a voice for the language is
  installed, and the audio policy allows it.
- Audio policy: while the recording has an audio track, voice needs `prompts_in_audio_track: true`, whatever the audio route is.
- Without an installed voice, log `guidance_degraded` with cause `voice_unavailable` once per recording.
- The suppression causes `muted_by_user` and `audio_policy` stay reserved. They cannot occur while the visual channel is mandatory.

## 6. Text

The app shows and speaks the catalog text in the app language, unchanged. It never builds a sentence, also not with an object name.
The overlay names the missing objects.

## 7. Not decided here

| Open | Decided by |
|---|---|
| Cooldown values, turning voice on | Owner, with results of the evaluation protocol (OD-C1, OD-C6) |
| Limits of the image quality checks | Owner, with results of the OD-C1 protocol |
| Screen reader speech while audio is recorded: it can be heard in the audio track | OD-C6 |
