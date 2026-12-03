# Phase 02 API contracts

Base path: `/api/v1`. The OpenAPI contract is exported with `python backend/scripts/export_openapi.py`; the live `/api/v1/openapi.json` and `/api/v1/docs` are served only when `API_DOCS_ENABLED=true` (local development), never in production.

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

## Final endpoint and contract inventory — 2026-11-29

All protected FastAPI endpoints below are under same-origin /api/v1 and require a verified bearer JWT plus active live Auth session. The Next.js BFF forwards access token, request ID, content type and Idempotency-Key when supplied. Browser clients do not access Supabase business tables.

Identity:
- GET /me — MeDTO (profile, email, locale, timezone, active organization).
- PATCH /me — ProfilePatchRequest; durable profile mutation quota.
- GET /me/roles — RoleListDTO; server-resolved role assignments.
- POST /onboarding/freelancer — FreelancerOnboardingRequest; persona allowlist and rate limit.
- GET /sessions — SessionDTO (AAL, recent MFA, current JWT expiry).

Organizations/invitations:
- POST /onboarding/organizations — Vendor/Enterprise legal/business details and terms acceptance.
- GET /organizations — OrganizationListDTO.
- POST /organizations/{id}/context — active membership/resource authorization and rate limit.
- GET /organizations/{id}/members — MemberListDTO.
- PATCH /organizations/{id}/members/{member_id} — MembershipStatusRequest and permission check.
- GET/POST /organizations/{id}/invitations — InvitationListDTO / InvitationCreateRequest; role-kind allowlist.
- POST /organizations/invitations/accept — InvitationTokenRequest; confirmed email and expiry.
- POST /organizations/{id}/members — path-bound acceptance; expected organization checked before membership insert.
- POST /organizations/invitations/reject — InvitationTokenRequest; confirmed email and expiry.
- POST /organizations/{id}/invitations/{invitation_id}/revoke — permission and rate limit.
- POST /organizations/{id}/invitations/{invitation_id}/resend — token rotation, expiry reset and delivery status.

Verification:
- POST /verification/drafts — VerificationCreateRequest; owner or active-org permission.
- POST /verification/submissions — VerificationCreateRequest; required Idempotency-Key with replay/conflict handling.
- POST /verification/{case_id}/submit — locked one-time draft transition; repeated submission is rejected, not replayed.
- GET /verification/status — VerificationStatusDTO; submitter/subject/active-org scoped.
- POST /verification/{case_id}/documents — multipart PDF/JPEG/PNG, 10 MiB cap, signature validation and private storage.
- GET /verification/{case_id}/documents — VerificationDocumentListDTO; owner or authorized reviewer.
- GET /verification/{case_id}/documents/{document_id}/download — 5-minute signed URL after case/document ownership check.
- PATCH /verification/{case_id}/decision — VerificationDecisionRequest; reviewer permission, AAL2, recent TOTP and reason/evidence checks.

Auth BFF at /api/auth/{action}: GET session and mfa-list; POST signup, signin, refresh, signout, recover, verify, update-password, mfa-enroll, mfa-challenge, mfa-verify and mfa-unenroll. All POST requests enforce same-origin. Signout, password update and MFA factor mutations additionally enforce double-submit CSRF. Access/refresh tokens are HttpOnly. TOTP verification can rotate Auth session and updates the protected cookies.

TypeScript request/response DTOs are in packages/api-contracts/index.ts; transport is in packages/api-client-ts/index.ts. FastAPI Pydantic models remain server validation authority. Idempotency is guaranteed only for POST /verification/submissions; draft submit is a locked one-time transition, not a generic replay cache.

Exact-main evidence: commit e3f234ff9825a8c7bde909fab49b4e9705371582, CI #300 all jobs SUCCESS (https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/46226009659). Backend 38 pytest passed; local migrations and pgTAP passed; static migration validation passed; frontend lint/typecheck/build passed; Semgrep, Trivy and Gitleaks passed. CI does not claim browser E2E or production runtime validation.
