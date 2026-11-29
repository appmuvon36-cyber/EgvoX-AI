# Phase 03 — Operations & Release Readiness

## Required runtime settings

- Next.js: `EGVOX_API_URL` for same-origin BFF and server-side published content metadata/sitemap retrieval.
- FastAPI: `DATABASE_URL`, `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY` (server-only CMS image upload), and `PUBLIC_WEB_URL` (website origin; default `https://egvox.ai`).
- FastAPI: `INQUIRY_RATE_LIMIT_SECRET` (recommended dedicated high-entropy HMAC pepper; backend-only credential fallback is supported). `SUPABASE_SERVICE_ROLE_KEY` is required only for server-side Storage uploads. Set `INQUIRY_RATE_LIMIT_SECRET` to a dedicated high-entropy secret; otherwise the backend uses an existing server-only credential as HMAC pepper.
- Inquiry limiter: rate limits are keyed by a server-side HMAC digest of normalized business email, not the shared Next.js-to-FastAPI proxy IP. Keep the HMAC pepper server-only.

## Scheduled publication

Scheduled content is transitioned when a public content read observes a due schedule. The transition and audit event run in the same request transaction. This avoids a new worker/service in Phase 03. If publication must occur at an exact wall-clock instant without traffic, a dedicated scheduler is a later operational decision; the public API will not expose scheduled content before the backend transition.

## Verification boundary

CI runs disposable local Supabase migrations and pgTAP, backend pytest/static checks, frontend lint/typecheck/build, Semgrep, Gitleaks and Trivy. This phase did not mutate hosted Supabase, deploy, create staging, run real-user tests, submit live inquiries or execute production smoke tests.

## Release checklist

1. Confirm `EGVOX_API_URL` targets the existing FastAPI service.
2. Confirm `PUBLIC_WEB_URL` exactly matches the public origin accepted by inquiry intake.
3. Verify inquiry email-HMAC rate limiting and configured Origin during separately authorized release validation.
4. Verify the public-read `egvox-public-content` bucket and server-only upload credentials; never add browser write policies.
5. Apply the ordered migration only under separate hosted-change authorization.
6. Configure production content assets and editorial approval through CMS.
7. Confirm sitemap and canonical host align with the approved domain before enabling indexing.
