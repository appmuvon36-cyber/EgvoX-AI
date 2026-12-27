# Capture Phase C2: backend (devices, attestation, telemetry)

- Date: 2026-12-27. Scope: the server part of C2. The Android and iOS shells report separately.
- Requirements: FR-C-03, FR-C-04, FR-C-95, FR-C-98, PRD §8 telemetry; SEC-API-1 to 6, 8, 10; SEC-DB-1, 2, 7.
- Dependencies: the C1 contract. Open owner decision: OD-C2 (store accounts and app IDs).

## 1. Delivered

| Item | Location |
|---|---|
| Migration: `capture_devices`, `capture_device_attestations`, permission `capture.device.manage` (Super Admin only) | `supabase/migrations/20261228000100_capture_c2_devices.sql` |
| Endpoints | `backend/domains/capture/api/devices.py` |
| Play Integrity and App Attest checks | `backend/domains/capture/attestation.py` |
| Capture codes in `error.code` | `backend/domains/capture/errors.py`, one additive change in `app/main.py` |
| 64 KiB body limit for device and telemetry routes | `backend/app/main.py` |
| CI runs every pgTAP file (14 were skipped), and the device API tests run against the CI database | `.github/workflows/ci.yml` |
| The API refuses to start with a login that can bypass RLS (SEC-DB-8) | `backend/app/main.py` |
| PyJWT 2.15.1 or later (threat model F11) | `backend/pyproject.toml` |

Neither table existed before: C0 checked the 46 migrations and the live schema.

| Method and path | Who |
|---|---|
| `POST`, `GET /capture/devices`; `DELETE /capture/devices/{id}` | Contributor, own devices |
| `POST /capture/devices/{id}/attestation-challenge`, `POST /capture/devices/{id}/attestation` | Contributor, from the device's session |
| `POST /capture/telemetry` | Contributor, from the device's session |
| `GET /admin/capture/devices`, `POST /admin/capture/devices/{id}/revoke` | Super Admin, AAL2 with recent TOTP |

## 2. Behaviour

- A device is bound to the `session_id` of the verified token. Its ID from another session is refused with 403. The app then calls
  `POST /capture/devices` again.
- A revoked installation stays revoked (409 `device_revoked`). Its session cannot enrol under a new install ID.
- Staff revocation ends the device's login session, and later registrations by that account carry `review_required`. Revoking
  another of one's own devices also ends that session. Revoking the current device leaves the app to sign out itself.
- Attestation challenges are random, last 5 minutes, work once, and are stored only as a hash. The provider call holds no
  database connection. The token is not stored.
- A failed or missing attestation never blocks anything. A new session starts again at `not_checked`.
- Until OD-C2 supplies app IDs and credentials, every attestation returns `unavailable`. Settings: `CAPTURE_ANDROID_PACKAGE_NAME`,
  `PLAY_INTEGRITY_SERVICE_ACCOUNT_JSON`, `APP_ATTEST_APP_ID`, `APP_ATTEST_ENVIRONMENT`.
- Telemetry goes to the service log as one summary per batch with the device type, without account or device IDs. There is no table.

Contract changes, in the same commit: `AdminDevice` adds the owner, the review flag and the reason; `DELETE` can return
`device_revoked`; the text says how an app binds the challenge.

## 3. Checks run

Local, on PostgreSQL 16 with stand-ins for the `auth` and `storage` schemas:

| Check | Result |
|---|---|
| All 47 migrations on an empty database | Passed |
| `capture_c2_devices.test.sql` | 28 of 28 passed |
| The other 41 pgTAP files, including the 14 that CI skipped | Passed |
| Backend pytest, with the device tests on a database through an `egvox_app` login | 439 of 439 passed. 4 older tests that expected the old CI file or no C2 routes were updated |
| ruff, compileall, migration validation | Passed |

GitHub Actions and the production migration: see section 6.

## 4. Gaps

| Point | State |
|---|---|
| Real Play Integrity and App Attest tokens | UNVERIFIED until OD-C2. App Attest was tested with Apple's published sample, Play Integrity with synthetic replies |
| App Attest assertions with an increasing counter (rest of SEC-API-4) | Not built: no C2 command uses one. The public key is stored for the first command that does, in C4 |
| Marketplace routes for a self-revoked current device | Still work until the app signs out. Capture commands are refused at once |
| Python lock file (rest of F11, SEC-OPS-6) | Not built |

## 5. Next

C3 backend: signed profiles, tasks, the rights gate and reservations. OD-C5 and OD-C6 block releasing real tasks, not the mechanism.

## 6. CI and production

- GitHub Actions run 52150446319 on `ab07091`: all six jobs passed, with 747 pgTAP checks in 42 files and 439 pytest tests. The
  first run failed because five of the skipped files could not insert `auth.mfa_factors` rows in a real Supabase stack. Only their
  fixtures were changed.
- Production database: applied on 2026-12-27 (UTC). The Supabase connector's confirmation never reached the owner, so the owner
  ran the file in the SQL Editor. Afterwards the functions, columns, constraints, indexes, policies, triggers and API grants had
  the same fingerprints as a clean local build of the 47 migrations. RLS is on, `anon` and `authenticated` have no access, and
  only `super_admin` has `capture.device.manage`. The history row `20261228000100` holds the exact file (same MD5).
- Supabase security advisor: nothing about the C2 objects. It still lists three older tables with RLS and no policy, and leaked
  password protection being off.
- Railway: the owner approved the deploy on 2026-12-27. Deployment `074540cb` of `egvox-api` is pinned to `ab07091`, so pushes to
  `main` do not deploy. The service had no source attached, so the repository was attached again with that pin. `web` and `admin`
  were not touched.
- After the deploy: health checks pass, the new startup login check passed, the database connections use `egvox_app`, two public
  Marketplace reads returned 200, and nearly four hours of logs show no error.
- Probes on `api.egvox.com` without a login: `/health` 200, and all eight C2 endpoints 401.
- Found in those probes: a 70 KB telemetry body is refused with 413 by the API (Railway's request log), but the client receives a
  502 from Cloudflare. Probable cause, not confirmed: `BodyLimitMiddleware` answers and closes before it reads the body. The limit
  holds, but an app that retries on 502 would send the same body again. Fix it with the next API deploy.
- UNVERIFIED in production: every signed-in C2 request.
