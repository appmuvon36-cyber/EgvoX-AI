# Capture C8 backend: analysis of a verified recording

Scope: FR-C-60 (frames, normalized copy and per-frame signals; idempotent and recoverable). Probe and integrity exist since C5. The analysis itself
(`backend/domains/capture/analysis.py`) belongs to the engine thread; this report covers the queue, storage, purge and the worker process.

- Dependencies: C5 uploads and the media queue.
- Production since 2026-12-28 14:27 UTC: the owner ran the migration (compared with the tested database, equal), and egvox-api runs `3182a7d` with it. The start log
  shows no error, `/health` answers 200 and the media worker is connected.
- Not in production: the analysis worker. The owner chose to create its Railway service later, so recordings wait and are analysed once it exists.

## 1. Python or Rust

Synthetic 1080p30 video, 20 s, one CPU of a cloud container, median of three runs. The same simple signals (light, sharpness, camera shift, remaining
motion) in numpy and in Rust gave identical numbers. Scripts: `backend/benchmarks/frame_signals`.

| | ffmpeg only | with numpy | with Rust |
|---|---|---|---|
| H.264, 12 Mbit/s | 6.7 s | 7.7 s | 6.8 s |
| HEVC, 8 Mbit/s | 9.0 s | 9.5 s | 8.7 s |

The signals alone take 0.39 s in numpy and 0.12 s in Rust; the rest is ffmpeg and noise between runs. **Rust is not justified**, so C8 adds no Rust
service. The full analysis of the engine thread does more per frame and also encodes a small copy: 43 s for one minute of video on one CPU
(their measurement). Railway and real camera files are UNVERIFIED.

Decoding still must not run inside the API process, so the analysis is its own process from the same image:
`python -m workers.capture_analysis`.

## 2. Delivered

| Part | Where |
|---|---|
| `capture_analyses`, `capture_derived_files`, `capture_analysis_links`, bucket `media-derived-private`, role `egvox_analysis` | `supabase/migrations/20261228000700_capture_c8_analysis.sql`, MD5 `4164b6bd254ec16a88016a1494daf94d` |
| Analysis worker | `backend/workers/capture_analysis.py` |
| Signed links, check of the results, purge of derived files | `backend/workers/media_pipeline.py` |

No earlier migration has a table for derived files or analysis results. The queue is the existing `media_processing_jobs`, with three new job types.
There is no new API route.

## 3. Behaviour

1. When both files of a recording are verified, the analysis worker creates and leases one `analyse` job per video version and analysis version. No job
   appears while no worker runs, so nothing piles up.
2. The media worker in egvox-api signs a download link for the video and sensor file, and later one upload link per result file.
3. The worker uploads. The media worker then reads every file back and compares size and SHA-256. Only then the result is `succeeded`.
4. A file that differs, storage trouble or a crash leads to another attempt with new object keys, up to six, then a dead letter in the existing monitor.
5. A video that cannot be analysed gives a `failed` result. It does not refuse the recording; people still review it.
6. A refused, blocked or deleted recording stops the job. Derived files are deleted with their source, and a legal hold keeps both. Files of attempts that
   did not count are deleted after three hours, when their upload links have expired.

The recording state does not change. C10 will use the result as evidence.

## 4. Checks run

| Check | Result |
|---|---|
| All backend tests, Python 3.13, PostgreSQL 16 | 715 passed; `test_capture_analysis_worker.py` has 12, one with the real analysis |
| Capture and media tests, Python 3.12, not root | 421 passed |
| pgTAP | All 48 files pass; `capture_c8_analysis.test.sql` 17 of 17 |
| ruff, static migration check, migration applied twice | Passed |
| GitHub EgvoX CI | Passed on `3182a7d` (run 52306380196). Earlier runs failed: the tests assumed a superuser, then a grant to `current_user` ended the local database |

## 5. Security notes

- The analysis role has no table access and runs six functions, which all check the lease. Its login can become no other role and has three connections.
- The worker holds no storage credential (SEC-WK-3). It accepts `DATABASE_URL` and the poll interval only: any other
  server setting, or a variable whose name looks like a secret, stops the start. So does a login that can become any other role.
- It hides its memory and environment from ffmpeg before it does anything else, as the API does.
- A compromised worker could still read recordings one job at a time. The files and the summary are untrusted input for C10: show them as plain data only.
- Links work for one object: downloads one hour, uploads two hours, without replacing an existing object. They are not logged and are deleted when the job ends.

## 6. Gaps

| Gap | State |
|---|---|
| Real Supabase Storage: signed upload with PUT, a link that expires during a long download | UNVERIFIED |
| Railway service: CPU, memory and disk size | Owner approval, then measured with a synthetic file |
| Supabase Free limit of 50 MB per file | The per-frame file reaches it after roughly 1.5 hours of video, the small copy possibly earlier |
| Alert when the analysis worker claims jobs unusually fast | Not built; it belongs in egvox-api, because the worker cannot be trusted to report itself |
| Staff cannot open derived files yet | C10, through short-lived, audited links |

## 7. Next

Create the analysis service with its own login when the owner approves it. C9 needs OD-C4 (host for the models).
