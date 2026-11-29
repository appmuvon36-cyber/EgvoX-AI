# EgvoX Identity & Organizations API

One FastAPI runtime owns bounded Identity and Organizations domains. Run from this directory:

```bash
python -m venv .venv
. .venv/bin/activate
pip install -e '.[dev]'
cp .env.example .env
uvicorn app.main:app --reload
ruff check shared app domains workers tests --select F
pytest -q
python -m compileall -q app shared domains workers tests
python scripts/validate_migration.py
```

Required server secrets: `SUPABASE_URL` and `DATABASE_URL`. The database credential must be backend-only and able to `SET LOCAL ROLE egvox_api`. The migration provisions this `NOLOGIN` role and grants it to the private `postgres` connection role; `egvox_api` receives the DML grants and the same actor-scoped RLS policies. Supabase's public `authenticated` role receives read-only grants on these application tables, so browser clients cannot bypass FastAPI for business mutations. Each API transaction sets verified JWT claims before querying. Do not use a browser key as a database credential. `SUPABASE_SERVICE_ROLE_KEY` is optional and used only by backend private Storage upload/download operations.

JWT verification accepts Supabase asymmetric JWKS signing algorithms. Legacy HS256 is accepted only if `SUPABASE_JWT_SECRET` is explicitly configured. Issuer, audience, expiry, issued-at, subject UUID and authenticated role are mandatory.

Never point local tests at hosted production. The migration is a reviewed artifact and has not been applied to the hosted Supabase project.

## Phase 04 portfolio media and lifecycle worker

The existing FastAPI service starts `workers.freelancer_lifecycle` as an asyncio task from the application lifespan when `LIFECYCLE_WORKER_ENABLED=true` (default). No new repository, database, or infrastructure service is created. Each backend replica may run a worker; PostgreSQL `FOR UPDATE SKIP LOCKED` claims and lease expiry coordinate concurrent workers.

Worker runtime requirements:
- `DATABASE_URL` must be a backend-only private PostgreSQL connection role that can `SET ROLE egvox_worker` (the ordered migration grants this NOLOGIN role to `postgres`).
- `SUPABASE_SERVICE_ROLE_KEY` is required only server-side for private Storage object operations.
- System binaries `ffmpeg` and `ffprobe` must be installed in the existing backend runtime. On Debian/Ubuntu use `apt-get install ffmpeg`.
- Configure `LIFECYCLE_WORKER_ENABLED`, `LIFECYCLE_WORKER_POLL_SECONDS` and `LIFECYCLE_WORKER_LEASE_SECONDS`.

Video uploads enter the private quarantine prefix and return HTTP 202 while the durable `video_transcode` job runs. A successful job creates a 30-second maximum H.264/AAC MP4 derivative and watermarked WebP thumbnail. The original remains private. The API never returns Storage object paths or permanent signed URLs.

Rights evidence accepts PDF/JPEG/PNG up to 10 MiB and is versioned with SHA-256 checksums in a separate private bucket. A document must be approved and unexpired before it can be associated with a portfolio asset. Public preview checks publication, ownership, explicit preview permission, consent, preview expiry, media readiness and approved evidence on every request.

Lifecycle defaults: media purge retention is at least 30 days after revocation/expiry; evidence retention is at least 365 days after revocation/expiry. Legal holds block deletion. Queue retry uses bounded exponential backoff (5 seconds to 1 hour), eight attempts by default, 10-minute leases, and a dead-letter state. Reconciliation runs hourly and checks approved derivative existence plus stale processing jobs.

Moderator endpoints:
- `GET /api/v1/admin/freelancer/lifecycle-jobs`
- `GET /api/v1/admin/freelancer/lifecycle-events`
- `POST /api/v1/admin/freelancer/lifecycle-jobs/{job_id}/retry`
- `POST /api/v1/admin/freelancer/portfolio/{asset_id}/legal-hold`
- `POST /api/v1/admin/freelancer/rights-documents/{document_id}/legal-hold`

The worker has not been run against hosted Supabase. Local CI uses a disposable Supabase stack and synthetic FFmpeg fixtures only. Hosted migration and deployment remain separate release actions.
