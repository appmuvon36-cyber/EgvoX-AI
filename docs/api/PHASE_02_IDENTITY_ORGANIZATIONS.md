# Phase 02 API contracts

Base path: `/api/v1`; OpenAPI `/api/v1/openapi.json`; interactive docs `/api/v1/docs`.

## Identity
- `GET /me`, `PATCH /me`, `GET /me/roles`
- `POST /onboarding/freelancer`
- `GET /sessions`

## Organizations
- `POST /onboarding/organizations`, `GET /organizations`
- `POST /organizations/{id}/context`
- `GET /organizations/{id}/members`, `PATCH /organizations/{id}/members/{member_id}`
- `GET /organizations/{id}/invitations`, `POST /organizations/{id}/invitations`
- `POST /organizations/invitations/accept`, `POST /organizations/invitations/reject`
- `POST /organizations/{id}/invitations/{invitation_id}/revoke`, `POST /organizations/{id}/invitations/{invitation_id}/resend`
- `POST /verification/submissions`, `GET /verification/status`
- `POST /verification/{case_id}/documents`, `GET /verification/{case_id}/documents/{document_id}/download`
- `PATCH /verification/{case_id}/decision` — privileged reviewer, AAL2 required.

All protected routes require a verified Supabase access JWT. PostgreSQL permission checks combine actor, active membership and role scope. Platform-role requests requiring authorization are rejected unless the JWT assurance claim is AAL2.


## Invitation email delivery

- Invitation creation/resend sends a provider-neutral email through the backend `EmailProvider` interface; the included SMTP adapter uses STARTTLS by default.
- The acceptance URL uses the existing `/accept-invitation#token=...` route. The token stays in the URL fragment and is not sent in HTTP requests or Referer headers.
- API responses never return the raw invitation token. They return invitation metadata and `delivery: { status, attempts, error_code }`; the invitation list exposes delivery status/attempt count.
- The backend retries transient delivery errors up to three attempts. A later authorized resend rotates the one-time token and retries delivery.
- Delivery persistence is backend-only and stores status, attempt count, sanitized error code and timestamps only; it never stores token, URL, message body or provider response.


## Invitation delivery and submission idempotency

Invitation create/resend returns invitation metadata and delivery status only; the raw token is not returned. The provider-neutral backend adapter sends the invitation email and records status/attempt count. The delivery link targets `/accept-invitation#token=...`, matching the existing UI fragment parser. Without SMTP configuration the API reports `failed/provider_not_configured`.

`POST /verification/submissions` requires an `Idempotency-Key` header (8–128 URL-safe characters). The backend stores only SHA-256 digests of the key and canonical request body. Repeating the same key and payload returns the original submission; reusing the key with a different payload returns HTTP 409. Missing/invalid keys return HTTP 428. The frontend retains the same key while retrying the same onboarding submission, and the BFF forwards the header to FastAPI.

## Exact-main automated contract evidence — 2026-11-29

CI run [46184472243](https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/46184472243) on commit `b1c6709bbb56a9d1c17d0bc6df2894649bbffd03` completed successfully. Frontend ESLint, TypeScript and Next.js production build passed. Backend pytest reported 31 passed; local Supabase migrations and 42/42 pgTAP assertions passed.

The frontend contract suite verifies the same-origin Auth BFF and typed API usage for the covered authentication path, idempotency header forwarding, invitation token non-disclosure and absence of browser-local auth flags/direct Supabase business-table CRUD on the enumerated Phase 02 pages. This is static/contract evidence only; no browser acceptance, real-user, staging or production smoke testing was performed.

Verification submission has explicit idempotency semantics. Do not infer universal idempotency/replay protection for every mutation endpoint.

Hosted Supabase Auth templates, SMTP, redirect allowlist, password/MFA policies and JWT/session settings remain UNVERIFIED; the repository does not claim hosted configuration or real invitation delivery is active.