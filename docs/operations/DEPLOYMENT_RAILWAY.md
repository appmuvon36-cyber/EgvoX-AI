# Railway deployment plan (deferred)

Status: **deferred by the owner on 2026-11-30.** Railway project `egvox` (production environment) exists with one empty service `egvox-api` (no source, no variables, not running). Creating `egvox-web` and `egvox-clamav` failed: *Free plan resource provision limit exceeded* (the workspace already runs four services of another product). No EgvoX code is deployed.

## Target topology
| Service | Source | Notes |
|---|---|---|
| `egvox-web` | repo root `Dockerfile`, `railway.json` | Public domain. Next.js standalone BFF. |
| `egvox-api` | root directory `backend`, `backend/Dockerfile`, `backend/railway.json` | Private only (reached via `egvox-api.railway.internal`); webhooks need a public domain for Stripe/Midtrans. In-process lifecycle and media workers. |
| `egvox-clamav` | image `clamav/clamav:stable` | Private network only, TCP 3310, ~1.5–2 GB RAM. |

Deploys are pinned to a reviewed commit (`connect-service-source` with `commitSha`), so pushes to `main` do not deploy automatically (AGENTS §10).

## Variables (set in Railway only; never committed)
- `egvox-api`: `SUPABASE_URL`, `DATABASE_URL` (dedicated login role, session pooler), `SUPABASE_SERVICE_ROLE_KEY` (entered by the owner as a sealed variable), `SUPABASE_ANON_KEY`, `PUBLIC_WEB_URL`, `CORS_ORIGINS`, `INQUIRY_RATE_LIMIT_SECRET` (random), `CLAMAV_HOST=egvox-clamav.railway.internal`, optional SMTP, Stripe and Midtrans keys (sealed).
- `egvox-web`: `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `EGVOX_API_URL=http://egvox-api.railway.internal:8000`, `PUBLIC_SITE_URL`, `APP_ORIGINS`, build arg `NEXT_PUBLIC_SITE_URL`.

## Database login role
The API connects as a dedicated LOGIN role that is a member of `egvox_api`, `egvox_worker` and `egvox_payments` (all NOLOGIN, RLS-subject). Create it at deploy time with a SCRAM verifier computed locally, so the plaintext password exists only in the Railway variable.

## To resume
1. Owner: upgrade the Railway workspace (or free capacity).
2. Create `egvox-web` and `egvox-clamav`; set root directory/Dockerfile paths; pin sources to the release commit.
3. Create the DB login role and set variables; owner adds sealed secrets.
4. Configure Supabase Auth: custom SMTP, Site URL and redirect allowlist (`https://<web-domain>/verify-email`).
5. Deploy, verify each deployment reaches SUCCESS and `/health`, then record evidence. No real transactions or real-user tests are part of verification (AGENTS §9).
