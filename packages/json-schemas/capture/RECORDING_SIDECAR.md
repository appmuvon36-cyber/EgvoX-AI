# Recording sidecar (contract version 1.0, phase C4)

A UTF-8 JSON Lines file next to each video. It keeps what cannot be rebuilt later: the time of every frame, reported losses,
exposure and motion samples. The server treats it as untrusted and measures the frame times in the video itself.

`recording-sidecar.schema.json` describes **one line**. `examples/recording-sidecar.jsonl` is a whole file.

## File rules

- One JSON object per line, integers only, ended by `\n`. No blank lines and no byte order mark.
- Line order: `header` once, then `frame`, `drop` and `imu` in any order, then `end` once.
- Lines are appended while recording. After a crash, a reader ignores a last line that has no `\n`. The app removes that torn
  line and appends `end` with `closed: "recovered"`.
- A file without `end` is incomplete but valid.
- `frame.n` starts at 0 and has no gaps. `t_us` and `pts_us` both increase from frame to frame. `end.frames` is the number of frame lines.
- Samples of one sensor increase in time, also across lines. `imu` lines appear only when `header.imu` is true.

## Clock

- `t_us` is microseconds on the recording clock, the same clock and zero as `offset_ms` in the event log.
- Zero is the capture time of the first frame written to the video. Frame 0 therefore has `t_us` 0 and `pts_us` 0, and the
  event `recording_started` belongs to that instant. Losses and samples from before zero are not written.
- The clock must keep running while the phone sleeps: `SystemClock.elapsedRealtimeNanos()` on Android and
  `mach_continuous_time()` on iOS. Convert camera and sensor times to it, and measure the offset again after every interruption.
- The clock keeps running through an interruption. `pts_us` is whatever the file contains, so a gap may be closed there.
- A recording never continues after a phone restart, because the clock restarts too.
- Convert to microseconds once, rounding down.

## Values

| Field | Android | iOS |
|---|---|---|
| `exposure_us` | `SENSOR_EXPOSURE_TIME` of that frame, else `null` | Exposure in the metadata of that frame, else `null` |
| `drop.reason` | `encoder_backpressure` when the app skips a frame; `out_of_buffers` for `onCaptureBufferLost`; `capture_failed` for `onCaptureFailed` | `late`, `out_of_buffers` or `discontinuity` from `didDrop` |
| `accelerometer` | `TYPE_ACCELEROMETER` in m/s² × 1,000,000 | `CMAccelerometerData` in g × **−9.80665** × 1,000,000 |
| `gyroscope` | `TYPE_GYROSCOPE` in rad/s × 1,000,000 | `CMGyroData` in rad/s × 1,000,000 |

- Axes are those of the phone in portrait: x to the right, y to the top, z out of the screen. They do not turn with the screen.
- A phone lying still with the screen up reads about +9,806,650 on z. iOS reports the opposite sign, hence the minus.
- Request 100 samples per second for each sensor. The timestamps show the real rate.
- Write what the platform reports. Do not guess a value, a reason or a number of lost frames.

## Binding to the recording

- `RecordingInput.sidecar` carries `sha256` and `size_bytes` of the finished file, before local encryption. `client_recording_id` in the
  header must be the same recording.
- C5 uploads it through its own upload session with `kind: "sidecar"`. A different hash or size is refused.
- The recording reaches `SERVER_REGISTERED`, and `sha256_verified` becomes true, only when video and sidecar are both verified. Until
  then the app keeps both files. `Recording.pending_uploads` lists what is missing.
