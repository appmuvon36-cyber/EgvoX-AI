# Railway deployment

## Current deployment (2026-11-30)
Railway workspace "EgvoX Projects", project `egvox` (`9b0c36c8-494d-48d9-9adc-0f06fc032492`), environment `production`, region
Singapore (`asia-southeast1-eqsg3a`, closest to Supabase ap-southeast-1). The earlier project in another Railway account was
left untouched (one empty service, never deployed).

| Service | Source | Status |
|---|---|---|
| `egvox-web` | repo root `Dockerfile`, pinned commit `e504a48` | SUCCESS; public domain `egvox-web-production.up.railway.app` |
| `egvox-api` | `/backend`, `backend/Dockerfile`, pinned commit `e504a48` (SUCCESS); IPv6 egress for the direct Supabase connection | `DATABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` set by the owner; connects as `egvox_app` |
| `egvox-clamav` | `clamav/clamav:stable`, private network TCP 3310 | running within the plan's 1 GB limit with `CLAMAV_NO_FRESHCLAMD=true` (signature refresh disabled to avoid double loading). Signatures are those bundled in the image; redeploy the service regularly to refresh them, or raise the memory limit and re-enable freshclam. |

Sources are pinned to reviewed commits (`commitSha`), so pushes to `main` never deploy automatically (AGENTS.md §10).

## Variables
Set by engineering (non-secret): `SUPABASE_URL`, `SUPABASE_ANON_KEY` (publishable key), `PUBLIC_WEB_URL`/`PUBLIC_SITE_URL`,
`CORS_ORIGINS`/`APP_ORIGINS`, `EGVOX_API_URL` (private network), `CLAMAV_HOST`, worker flags, `PORT`.

**Owner-only secrets (never pass through chat or the repository):**
1. Supabase SQL editor: `alter role egvox_app password '<new strong password>';` — `egvox_app` is a LOGIN role with no table
   privileges that can only switch to the RLS-subject roles `egvox_api`, `egvox_worker`, `egvox_payments`.
2. Railway `egvox-api` variables:
   - `DATABASE_URL=postgresql://egvox_app:<password>@db.chbnaxhkklwudynedhki.supabase.co:5432/postgres?sslmode=require`
   - `SUPABASE_SERVICE_ROLE_KEY` (private media storage), `INQUIRY_RATE_LIMIT_SECRET` (random 48+ characters)
   - `SUPABASE_JWT_SECRET` only if the project still signs user tokens with HS256 (JWKS is used otherwise)
   - optional: `SMTP_*`, `STRIPE_SECRET_KEY`, `STRIPE_WEBHOOK_SECRET`, `MIDTRANS_SERVER_KEY`, `MIDTRANS_IRIS_CREATOR_KEY`
3. Supabase Auth: custom SMTP; Site URL `https://egvox.com`; redirect allowlist `https://egvox.com/verify-email`,
   `https://egvox.com/id/verify-email` (and the same paths on `https://adm.egvox.com` if internal staff reset passwords there).
4. Webhooks (when payment keys exist): Stripe → `https://api.egvox.com/api/v1/webhooks/stripe`,
   Midtrans → `https://api.egvox.com/api/v1/webhooks/midtrans`.

After the variables are saved, deploy the staged changes in Railway; the API then starts, connects as `egvox_app` and runs
its in-process lifecycle and media workers. Verification is limited to deployment status, health checks and logs — no real
transactions or real-user tests (AGENTS.md §9).

## Runtime fixes found on the first database-connected deployment
- `uvicorn --host ::` listened on IPv6 only (asyncio sets `IPV6_V6ONLY`), so Railway's IPv4 health checks failed for 180 s.
  `backend/app/serve.py` now binds one dual-stack socket (IPv4 fallback where IPv6 is absent).
- The portfolio lifecycle worker sent ints for `"$n::text || ' seconds'"`; asyncpg rejects that on PostgreSQL 17. Fixed to
  `"$n::int * interval '1 second'"` with a regression test.

## Domains (2026-12-02)

| Host | Service | Purpose |
|---|---|---|
| `egvox.com` | `egvox-web` | Public site, marketplace, sign-in/registration, customer workspace (Web PWA) |
| `adm.egvox.com` | `egvox-admin` (dedicated service, same Dockerfile, `INTERNAL_CONSOLE_ONLY=true`) | Internal consoles only: `/admin` (Super Admin) and `/ops` (Data Operations), plus `/login`, `/forgot-password`, `/verify-email`, `/account/security`; every other path redirects to `egvox.com`; responses carry `X-Robots-Tag: noindex` |
| `api.egvox.com` | `egvox-api` | FastAPI `/api/v1` for the Expo apps and payment webhooks; the web BFF keeps calling `EGVOX_API_URL` server-side |

Web variables: `PUBLIC_SITE_URL=https://egvox.com`, `NEXT_PUBLIC_SITE_URL=https://egvox.com` (build time),
`APP_ORIGINS=https://egvox.com`, `ADMIN_HOST=adm.egvox.com`. Admin service (`egvox-admin`): `SUPABASE_URL`, `SUPABASE_ANON_KEY`
and `EGVOX_API_URL` as Railway references to `egvox-web` (no copied values), `APP_ORIGINS=https://adm.egvox.com`,
`ADMIN_HOST=adm.egvox.com`, `INTERNAL_CONSOLE_ONLY=true`, healthcheck `/login`. API variables:
`PUBLIC_WEB_URL=https://egvox.com`, `CORS_ORIGINS=["https://egvox.com","https://adm.egvox.com"]`. Expo builds:
`EXPO_PUBLIC_WEB_URL=https://egvox.com`, `EXPO_PUBLIC_API_URL=https://api.egvox.com` (`apps/mobile/eas.json`).
Session cookies are host-only, so staff sign in on `adm.egvox.com` separately from the public site.
The custom domains are verified with valid certificates; the `*.up.railway.app` origins were removed from `APP_ORIGINS`
and `CORS_ORIGINS` (2026-12-02).

Super Admin MFA: the first sign-in needs no authenticator; the console opens in restricted mode showing **Security & MFA**
(enable/disable TOTP). Control Plane modules unlock only while the session is AAL2 with a TOTP verification in the last
10 minutes, enforced by FastAPI and RLS (`has_permission`), as Master PRD v1.3 requires MFA for privileged roles.
