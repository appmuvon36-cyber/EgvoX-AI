# EgvoX Capture: threat model and security requirements

- Date: 2026-12-27. Inspected at commit `8f8b5ca`, plus read-only checks of the hosted Supabase project and Railway service configuration.
- Scope: the C1 "threat model addendum" for Capture. It extends `../engineering/PHASE_20_SECURITY.md` and does not repeat controls that still hold there.
- Out of scope: Marketplace features, except the shared auth, storage, worker, QA and ledger code that Capture reuses.
- The Ed25519 signature and canonical JSON format belong to the C1 contract. This document only says where they must be checked.
- Status: requirements only. None of the Capture components below exist yet, and no code, database or service was changed for this review.

## 1. Trust boundaries

FastAPI `/api/v1` is the only API that clients call. Rust is used only for new services behind it, on the same database.

```text
Capture app (untrusted) --B1--> FastAPI --B2--> Postgres (RLS, role egvox_api)
        |                          |
        |                          +--B3--> Storage: signs one object key
        +--B4--> Storage: resumable upload with that one-object token

Postgres job queue <--B5-- workers (Python today, Rust from C8) --B6--> Storage and ffmpeg/scanner
Staff console --B7--> FastAPI (AAL2 + recent TOTP)
```

| Boundary | What we assume | Main threats |
|---|---|---|
| B1 app → API | The phone, app binary and every field sent are attacker-controlled | Forged metadata, replay, access to another user's task or recording, use after device revocation |
| B2 API → DB | An API bug may happen; the database must still refuse | Cross-tenant reads, illegal state changes, double credit |
| B3/B4 storage | A signed token is a bearer secret that cannot be revoked one by one | Token leak, late upload, stale cached downloads |
| B5 DB → worker | Job rows may be duplicated, late or reclaimed | Lost recordings, endless retries, a stale worker overwriting a result |
| B6 worker → media | Every uploaded file is hostile | Code execution in ffmpeg, resource exhaustion, malware, hidden location data |
| B7 console | A staff session may be stolen | Malicious profile or model published to every phone |

Accepted limit: a determined user can film a screen or modify the app. Attestation and on-device checks raise the cost and give risk signals. They never prove that a recording is genuine, so independent QA stays the authority.

## 2. What was checked and holds

Hosted database, read-only, 2026-12-27:

- RLS is on for all 161 public tables. `anon` and `authenticated` have no table privileges and cannot execute any public function.
- Every SECURITY DEFINER function pins `search_path`.
- `media-raw-private` is private, with a 5 GiB limit and a video MIME allow-list. No storage policy opens it to browser roles.
- API requests switch to `egvox_api` and workers to `egvox_worker`; neither role can bypass RLS. The login underneath them was a problem until 2026-12-27: see F0.
- The repository and hosted migration lists match (46 migrations, up to `20261224000200`). Capture tables planned for C2 and later do not exist yet.

Code:

- `require_actor` checks the token signature, issuer, audience and expiry, then checks the live session on every request. Signing out therefore takes effect immediately at the API.
- Existing capture and media routes check Work Order ownership and return 404 for other users' objects. Object keys are not listed by read endpoints.
- Ledger entries are append-only and must balance. Acceptance posts with the key `acceptance:{record_id}`.

## 3. Findings in shared code that Capture will reuse

F0 was fixed by the owner on 2026-12-27. The owner also reports resetting the old `postgres` password that day. There are no media versions and no media jobs in the hosted database today, so F1–F8 have not affected real recordings.

| ID | Severity | Finding | Evidence | Needed before |
|---|---|---|---|---|
| F0 | High (fixed) | **Until 2026-12-27 18:05 UTC the production API logged in to the database as `postgres`, not `egvox_app`.** Requests still switch to an RLS-bound role, but any flaw that lets an attacker undo that switch, or read `DATABASE_URL`, gives full access to all data, including the ledger. `DEPLOYMENT_RAILWAY.md` says it connects as `egvox_app` | Hosted `pg_stat_activity`: every `egvox-*` connection, API and workers, uses `postgres`, which has BYPASSRLS; none use `egvox_app`. Seen twice on 2026-12-27. After the owner's change and redeploy, all five `egvox-*` connections use `egvox_app`, with no database errors logged in the first six minutes | Done |
| F1 | High | **Videos over 100 MB cannot pass the malware scan.** The scanner service sets no size options, and ClamAV's default stream limit is 100 MB. Raising only that limit is worse: larger files are skipped and reported clean | Local ClamAV 1.5.5 with default limits, using our own client: 90 MB clean, 110 MB failed. With only `StreamMaxLength` raised, 110 MB **containing a test signature** returned clean. The production scanner itself was not tested. ClamAV documents a hard 2 GB file limit; our bucket allows 5 GiB | C5 |
| F2 | High | **The media parser runs next to every server secret.** `ffprobe` processes hostile files inside the API container and inherits its environment, including the service-role key and `DATABASE_URL` | A stub `ffprobe` could read a dummy secret set in the parent | C5 |
| F3 | High | **One temporary storage error strands a recording.** The version moves to `technical_validation` first; the retry sees that status, does nothing and marks the job succeeded. Admin revalidation refuses that status too | Reproduced with fakes: attempt 1 failed, attempt 2 "succeeded" without reading the file | C5 |
| F4 | Medium | **Queue safety.** Expired leases are reclaimed without checking `max_attempts`, `finish()` does not check the lease owner, and every job type other than `validate` goes to `purge()` | Read in `media_pipeline.py`; reproduced separately by the engine workstream | Before any new job type |
| F5 | Medium | **The same video can be paid twice.** Nothing compares content hashes across files, so one recording uploaded as two files can be accepted twice | No uniqueness or check on `sha256` in the media, QA or acceptance path | C5, C10 |
| F6 | Medium | **Location inside the video is not detected.** The probe ignores location tags in the file. The specification catalog also still offers `precise_with_consent`, which conflicts with Capture's no-GPS rule | `parse_probe` accepted a file description with GPS tags and reported nothing | C3, C5 |
| F7 | Medium | **An upload can arrive after its cleanup.** Signed upload tokens last 2 hours and cannot be revoked one by one. Cancelling purges at once, and that purge job never runs again, so a late upload stays in storage with no retention | Code, plus Supabase upload documentation | C5 |
| F8 | Medium | **Files rejected as malware can still be downloaded** by the uploader and by reviewers until they are purged | The download route blocks only `deleted` and `expired` | C5 |
| F9 | Medium | **Database roles are too close together.** Even after F0 is fixed, `egvox_app` can switch to the API, worker and payments roles. `egvox_api` can also call `post_ledger_transaction` with any amounts | Role memberships and function grants, hosted | C8, C11 |
| F10 | Medium | **14 pgTAP files never run in CI**, including `payout_workflow` and `client_function_execute`, because CI lists files by hand | Compared `supabase/tests` with `ci.yml` | C2 |
| F11 | Low | **Python dependencies are not locked.** With PyJWT 2.10.0, which our range allows, each forged token forces a blocking key download. The version resolved today has a cooldown | 20 forged tokens: 21 downloads on 2.10.0, 1 on 2.15.1 | C2 |
| F12 | Low | `main` has no protection against force-push or deletion. Already recorded in ADR-0001 | GitHub API | Owner |

### 3.1 Status after review, 2026-12-28

The table above describes the code as first inspected. This one gives the state in production since 2026-12-28 17:01 UTC: egvox-api on `9fedb7c` and migrations up to `20261228000900`.

| ID | Status | What remains |
|---|---|---|
| F0 | Fixed | The API also refuses to start with a login that can bypass RLS (`5376da2`) |
| F1 | **Open until deployed** | On 2026-12-28 the owner chose to raise the scanner limits to 1.9 GB. The server change is on main (`8c16f3f`): uploads above 1.9 GB are refused, and a scanner limit alert counts as an unfinished scan, not a verdict. The production settings (`StreamMaxLength` and `MaxFileSize` 2000M, `MaxScanSize` 4000M, `MaxScanTime` 20 minutes, `AlertExceedsMax`, 3 GB of memory) are staged on Railway but not deployed. Local test with ClamAV 1.5.5 and the image's full signature database: a test signature at the end of a 1900 MB file was found (104 s), a clean 1900 MB file passed (231 s), and a 2100 MB file was refused. The database alone uses about 1.0 GB, so the current 1 GB limit is already full; the scans peaked at 1.4 GB |
| F2 | Fixed | The tool gets an empty environment and limits. It runs as the same user as the API, so the API process is also non-dumpable (`26b12c6`): a test shows that reading its secrets from `/proc` works without this and fails with it. Capture analysis is a separate process without storage credentials, and its Railway service needs owner approval |
| F3 | Fixed | The retry resumes from `technical_validation` (`8edd051`) |
| F4 | Fixed | Bounded attempts, lease check on every result, claim by known type (`8edd051`) |
| F5 | Fixed for Capture | The database refuses a second acceptance of a file with the same SHA-256 when either one comes from Capture, and more than one accepted recording per slot, also through a dispute (`20261228000800`). Two limits: a re-encoded or trimmed copy has another hash and needs reviewer or similarity evidence, and two Marketplace files are not compared |
| F6 | Fixed for Capture | Capture files may hold only listed tracks, tags and top-level boxes; XMP, `uuid` and telemetry data are refused (`media_rules.py`). For Marketplace files, location is only reported |
| F7 | Fixed | A second purge runs 26 hours after the session ends |
| F8 | Fixed | Infected files are refused for everyone. Until the scan passes, only the uploader can download a file (`26b12c6`) |
| F9 | Open | C8, C11 |
| F10 | Fixed | CI runs every file in `supabase/tests` |
| F11, F12 | Not reviewed again | |

Checked by reading the code and migrations, and read-only in production: the triggers for F5 are enabled, and the new QA tables have RLS and no write grants. No real upload or acceptance has exercised these fixes. The security review did not rerun the full test suites.

Two corrections to `CAPTURE_ENGINEERING_SPEC.md`:

- §4.4 says the ledger reference is unique. Only `idempotency_key` is unique. See SEC-DB-6.
- §1.1 omits `egvox-clamav`, which exists in the Railway project.

## 4. Requirements

"Proof" is the automated test that must exist before the phase closes. Values not already set in the platform are left to configuration or an owner decision.

### 4.1 API (FastAPI)

| ID | Requirement | Phase | Proof |
|---|---|---|---|
| SEC-API-1 | Bind a device to the login session: `capture_devices` stores the `session_id` from the verified token. A device ID sent by the client is never proof of identity | C2 | pytest: a device ID used from another session is refused |
| SEC-API-2 | Check on **every** capture command that the session's device is registered and not revoked; otherwise return `device_revoked` | C2 | pytest over all capture routes |
| SEC-API-3 | Every new endpoint has a denial test for another contributor, another organization, a signed-out session and a suspended account | C2+ | pytest matrix; CI fails if a capture route is missing from it |
| SEC-API-4 | Attestation uses a random, single-use, short-lived server challenge tied to user and device. For App Attest, also store the key and require an increasing counter | C2 | pytest: replayed, expired and foreign challenges fail |
| SEC-API-5 | A failed or missing attestation is recorded as a risk signal and never grants or blocks access alone (FR-C-03) | C2 | pytest |
| SEC-API-6 | Request models reject unknown fields. Role, price, state, acceptance and server time are never read from the client | C2+ | Existing CI check, extended to capture |
| SEC-API-7 | Commands need an `Idempotency-Key`, stored per user with a hash of the request. Same key with a different body returns 409 | C2+ | pytest |
| SEC-API-8 | Rate-limit every capture route per user. Cap event and telemetry batches by count and bytes. Telemetry has a fixed field list with no free text | C2, C4 | pytest: 413, 422, 429 |
| SEC-API-9 | Task text, SOP text and device logs are untrusted: shown as plain text and never executed, interpolated into SQL or used to choose a tool | C3 | UI and API tests with hostile strings |
| SEC-API-10 | `install_id` is unique per account, not globally, so one account cannot claim or block another's device. A new `install_id` after a revocation is easy to make, so staff revocation also ends the device's login session and marks later registrations by that account for review | C2 | pytest |

### 4.2 Database (Supabase)

| ID | Requirement | Phase | Proof |
|---|---|---|---|
| SEC-DB-1 | Each new table has RLS and policies for `egvox_api`, and no grants to `anon`, `authenticated` or `PUBLIC` | C2+ | pgTAP |
| SEC-DB-2 | Grant only the verbs used. Client-facing roles get no `DELETE`. Evidence tables are append-only | C2+ | pgTAP |
| SEC-DB-3 | State machines and slot limits are enforced in the database, including under concurrent requests | C3, C4 | pgTAP for every transition; pytest race test |
| SEC-DB-4 | Published profiles, prompt catalogs, QA policies and model versions are immutable. Publishing and revoking write an audit event | C3+ | pgTAP |
| SEC-DB-5 | No precise coordinates: no such column, and event payloads reject location keys | C3, C4 | pgTAP and pytest |
| SEC-DB-6 | Capture earnings post only through a function that takes an acceptance record ID and works out the amount itself, with a unique constraint per record and direction | C11 | pgTAP: two concurrent postings give one credit |
| SEC-DB-7 | CI runs every file in `supabase/tests` automatically instead of from a hand-written list | C2 | CI fails when a test file is skipped |
| SEC-DB-8 | The API logs in as `egvox_app` and refuses to start when its login is a superuser or can bypass RLS. The login is fixed, so the startup check can now be added | C2 | pytest; read-only check of `pg_stat_activity` |

### 4.3 Storage and upload

| ID | Requirement | Phase | Proof |
|---|---|---|---|
| SEC-ST-1 | One token per object key, chosen by the server, never with overwrite enabled. Never log tokens or signed URLs, in the app or on the server | C5 | pytest; log-redaction test |
| SEC-ST-2 | Long uploads get a new token through the API, which rechecks device, reservation and Work Order. The app never stores a longer-lived credential | C5 | pytest: renewal refused after revocation |
| SEC-ST-3 | Clean up cancelled and expired uploads **after** the last issued token has expired, then check again for a late object | C5 | Worker test for F7 |
| SEC-ST-4 | The upload contract tells the app to send `cacheControl: private, max-age=0`, as the web client does. Supabase can serve a cached download after its URL expires | C5 | Contract test |
| SEC-ST-5 | The server recomputes SHA-256 before media leaves quarantine. The app deletes its copy only after the server confirms the matching hash | C5 | Existing worker test, plus e2e scenario 8 |
| SEC-ST-6 | Flag a hash already submitted anywhere on the platform and stop it from producing a second acceptance | C5, C10 | pytest for F5 |
| SEC-ST-7 | Derived files use a separate private bucket. Malware-rejected files cannot be downloaded | C5, C8 | pytest for F8 |

### 4.4 Workers, including Rust

| ID | Requirement | Phase | Proof |
|---|---|---|---|
| SEC-WK-1 | FastAPI hands work over by inserting a job row. The Rust service has no public domain and no command endpoint, so there is no service-to-service password to leak | C8 | Railway configuration review |
| SEC-WK-2 | The separate analysis service (C8, any language) has its own database login with no table privileges. It may only execute the queue functions for its job types, and each function checks the lease owner. It never uses `egvox_app`, and `egvox_app` is not a member of its role. It cannot reach the API or payments roles, ledger, acceptance or QA decisions | C8 | pgTAP: `SET ROLE`, table reads and writes, and calls with another worker's lease are refused |
| SEC-WK-3 | The analysis service holds **no storage credential**: no service-role key, no Supabase S3 key (S3 keys read every bucket and bypass RLS, including `verification-private`), and no JWT secret. After it claims a job, the existing media worker issues short-lived signed links for that job only: one download for the source, and uploads for exact keys in the derived bucket. Links are returned only to the lease owner, cleared when the job ends and never logged. The service refuses to start if one of those credentials is in its environment. Its outputs are untrusted until the media worker checks key, size and hash | C8 | pytest and pgTAP; variable-name review |
| SEC-WK-4 | Workers claim only job types they know, stop at `max_attempts`, and renew and finish a job only while they own the lease | C5 | Tests for F4 |
| SEC-WK-5 | Every retry path returns media to a state that the next attempt will process, or to a visible dead letter | C5 | Test for F3 |
| SEC-WK-6 | ffmpeg and ffprobe run with an empty environment, local-file input only, a non-root user, and CPU, memory, output and time limits. Move them out of the API container when the separate worker exists | C5, C8 | Test for F2; oversized and malformed samples |
| SEC-WK-7 | A file is "clean" only if all of it was scanned. Set all scanner size limits together, turn on `AlertExceedsMax`, and refuse files above the limit before upload | C5 | Test with a signature at the end of a file near the limit |
| SEC-WK-8 | Scanner signatures are refreshed, and their age is visible. Today refresh is off and signatures change only on redeploy | C5 | Age check |
| SEC-WK-9 | Reject or strip location metadata before anyone else can access the file | C5 | Test for F6 |

### 4.5 Apps (Android and iOS)

| ID | Requirement | Phase | Proof |
|---|---|---|---|
| SEC-APP-1 | The bundle contains only the Supabase public key, API address and public signing keys | C2 | CI scans the built APK and app |
| SEC-APP-2 | Keep tokens encrypted with a hardware-backed key where available. Android: use Android Keystore directly, because `androidx.security:security-crypto` is deprecated. iOS: Keychain, this device only | C2 | Instrumented and simulator tests |
| SEC-APP-3 | Verify profile and bundle signature, key ID, hash, task and expiry before use. An unknown key or older version is refused with no "continue anyway" | C3 | Shared good and bad test vectors from C1 |
| SEC-APP-4 | Encrypt each staged recording with its own authenticated key, wrapped by a device key, and exclude it from backup | C4 | Test: file unreadable without the key; backup rules checked |
| SEC-APP-5 | Handle the two plaintext windows explicitly. The camera writes a plain file while recording, and a background upload needs plain chunks. Keep both in private app storage, one chunk at a time, and delete them after use and at next launch | C4, C5 | Crash and restart test |
| SEC-APP-6 | The app adds no location to video or metadata and does not request location permission | C4 | Manifest/Info.plist check; probe test on output |
| SEC-APP-7 | HTTPS only, with no exceptions in release builds. Certificate pinning only with a written rotation plan | C2 | Configuration check |
| SEC-APP-8 | Screens with task details, recordings or earnings are hidden from the app switcher. Logs and crash reports hold no tokens, URLs or personal data | C2 | UI and log tests |
| SEC-APP-9 | Sign-out always deletes tokens and cached tasks. Recordings that are not uploaded, and their keys, are deleted only when the user chooses sign-out and confirms the deletion on a warning screen that offers the upload queue first. When the session ends any other way (expiry, remote sign-out, device revocation, suspension), keep them encrypted and locked to that account ID: no preview or upload until the same account signs in and the server allows it. They are never shown to another account | C2, C5 | Two-account test; expiry and revocation test with pending recordings |
| SEC-APP-10 | Push messages contain only an event type and reference ID; links open only known in-app routes and refetch from the API | C2+ | Deep-link tests |

`device_push_tokens` currently accepts only Expo tokens. Native Capture needs an additive change for FCM and APNs.

### 4.6 Console, signing keys and AI

| ID | Requirement | Phase | Proof |
|---|---|---|---|
| SEC-OPS-1 | Publishing a profile, releasing a task, revoking a device and activating a model need AAL2 and a recent TOTP, enforced in the API **and** the database | C2+ | pytest and pgTAP |
| SEC-OPS-2 | The signing key exists only in the server's secret store. Apps ship current and next public keys. A test covers rotation and a revoked key. The publicly known key in the C1 test vectors is refused as a server signing key and as a release-build key | C3 | Contract tests; release-build check |
| SEC-OPS-3 | Model files are verified by signature and hash before loading. Revocation is checked at sync and before recording | C6 | e2e scenario 17 |
| SEC-OPS-4 | On-device and server AI output is evidence only. Its database role cannot write QA decisions, acceptance or ledger rows | C9, C10 | pgTAP |
| SEC-OPS-5 | The staff-only text LLM (ADR-0006) has no tools and no database access, and its output cannot change QA, payment or publishing. Only the allowed fields for each use leave the platform. VLM, agents and vector memory need their own ADR | C13 | Prompt-injection tests; test of the exact fields sent |
| SEC-OPS-6 | Lock Python and Rust dependencies, pin container images by digest, and scan them in CI | C2, C8 | CI |

## 5. Order of work

1. Done on 2026-12-27: F0, including the `postgres` password reset (reported by the owner).
2. Before C2 closes: SEC-API-1 to 4, SEC-DB-1, SEC-DB-7, SEC-APP-1, 2 and 7.
3. Before C5 accepts any real upload: fix F1–F8.
4. Before the Rust service is created: SEC-WK-1 to 3.
5. Before earnings: SEC-DB-6 and SEC-ST-6.

## 6. Open points

| Point | Who | Recommendation |
|---|---|---|
| Scanner signatures are never refreshed | Owner | `CLAMAV_NO_FRESHCLAMD` keeps the signatures of the deployed image. With 3 GB of memory the refresh could be turned on; not tested |
| Physical-device checks of key storage, encryption and background upload | OD-C1 | Emulator and simulator only until then; hardware behaviour is UNVERIFIED |
| Play Integrity and App Attest enrolment | OD-C2 | Build the server checks with test vectors first |
| Hosted Auth settings: token lifetime, refresh rotation, password policy | Release gate, AGENTS §14 | UNVERIFIED. None of the 148 existing sessions has a fixed end date |

## 7. Evidence and limits

- Local tests used fakes, dummy secrets and a tiny test signature database. No customer data, production upload or transaction was used.
- Not tested: the running production scanner, live storage tokens, real devices, and the full pytest or pgTAP suites. No code changed.
- Sources: [ClamAV settings](https://manpages.debian.org/unstable/clamav-daemon/clamd.conf.5.en.html), [Supabase upload FAQ](https://supabase.com/docs/guides/storage/uploads/faq), [Supabase CDN and signed URLs](https://supabase.com/docs/guides/storage/cdn/smart-cdn), [Apple App Attest](https://developer.apple.com/documentation/devicecheck/validating-apps-that-connect-to-your-server).
