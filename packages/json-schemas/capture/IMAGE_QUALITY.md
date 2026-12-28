# Image quality checks on the device (contract version 1.0, phase C7)

These rules make `CAPTURE_ENGINE_DESIGN.md` §3.6 exact. `test-vectors/image-quality.json` is the shared test. The checks need no model, are
advice only, and stay off until OD-C1 gives measured limits. The server measures every frame itself.

## 1. Profile

`quality` in the Capture Profile is optional. Left out or null means no checks, as does `enabled: false`. A check that is null is off.
Checks run at `sample_hz` on frames of the recording. All arithmetic is on 64-bit integers.

## 2. Luma: `too_dark` and `too_bright`

- Input is an 8-bit SDR image: the luma plane, or RGB. Any other format makes both checks unavailable.
- RGB is converted first: `(54 R + 183 G + 19 B + 128) div 256`. The result is full range.
- The plane is the analysis copy of the frame: the whole field of view of the recorded video, long side 640 pixels or the nearest size that
  the camera offers. Limits are measured on copies of this size, not on the full video, because scaling smooths small dark or bright spots.
- Count the pixels whose x and y are divisible by 4, in the visible part of the plane. Skip row padding.
- A video-range luma plane is converted first: `(min(max(y - 16, 0), 219) × 255 + 109) div 219`. Full-range luma is used as it is.
- `too_dark` is bad when `1000 × (pixels with luma ≤ luma_max) ≥ pixels_permille × counted`.
- `too_bright` is bad when `1000 × (pixels with luma ≥ luma_min) ≥ pixels_permille × counted`.

## 3. Gyroscope: `camera_unstable`

- Input is the gyroscope data that goes into the sidecar, in rad/s × 1,000,000 per axis. Limit each axis to ±35,000,000 first, so that the
  sum fits in 64 bits. The profile needs `sensors.imu: true`.
- `t` is the capture time of the frame. The window holds the samples `s` with `0 ≤ t - s < window_ms`, compared in the unit of the sensor clock.
- The check is unavailable without a sample in the newer half (`2 × (t - s) < window_ms`) or in the older half of the window.
- It is bad when `Σ(x² + y² + z²) ≥ (speed_mrad_s × 1000)² × samples`.

## 4. Warnings

Each check runs its own machine of `MODEL_BUNDLE.md` §6. A bad sample is `absent` and a good one is `detected`; `onset_ms` replaces
`missing_threshold_ms`, `clear_ms` replaces `recovery_ms`, and `quality.max_result_gap_ms` limits a gap. There is no `searching` display.

| Machine | Event |
|---|---|
| Enters MISSING | `quality_warning` with `kind` |
| RECOVERING to VISIBLE | `quality_recovered` with `kind` and `warning_ms`, the time since the warning, outages included |
| `segment_started` | None. An open warning ends at the interruption or at the end of the recording |

- `kind` is `too_dark`, `too_bright` or `unstable`. The last one belongs to the check and prompt trigger `camera_unstable`. `blur` stays reserved.
- The prompt need opens at MISSING and closes at VISIBLE or UNKNOWN. It is held while RECOVERING or unavailable (`PROMPTS.md` §2).
- An unavailable check does not log `guidance_degraded`: that event is for the detector and the voice.
