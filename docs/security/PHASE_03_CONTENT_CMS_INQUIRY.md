# Phase 03 — CMS & Enterprise Inquiry Security

## Authorization

- Admin operations require verified JWT actor, active profile and backend permission checks on each request.
- Platform-privileged actions retain Phase 02 recent-MFA/AAL2 enforcement in `require_permission`.
- Permission keys: `content.read`, `content.create`, `content.update`, `content.publish`, `content.archive`, `enterprise.inquiry.read`, `enterprise.inquiry.update`.
- Frontend-provided roles/status/actor IDs are not trusted. Content create/update contracts exclude status and actor identity.

## Database

All Phase 03 tables have RLS enabled; direct PUBLIC/anon/authenticated table grants are revoked. Only the backend role receives required SQL privileges. Inquiry records are private; public clients receive only submission receipt fields. Content and inquiry mutations create audit rows.

## Public intake abuse controls

- Configured website Origin is checked by FastAPI and same-origin is also enforced at the BFF.
- Honeypot field rejects likely automated submissions.
- Fixed hourly HMAC digest counter limits each normalized business email to five accepted inquiries per hour. The HMAC pepper is server-only (`INQUIRY_RATE_LIMIT_SECRET`, with backend secret fallback); raw email is not stored in the rate-limit table.
- IP digest is stored, not the raw IP or user agent.
- Email, phone, length, locale and consent are validated server-side.
- The backend stores the inquiry before the UI displays success.

## Content safety and media

CMS accepts a validated HTTP(S) featured-image URL; Phase 03 does not introduce file upload. No Storage bucket or upload permission is added. Rich HTML is not rendered; content body is rendered as escaped text. Any future upload workflow requires a separate scoped design, MIME/size validation and storage policy.

## Release boundaries and residual controls

No hosted migration, Auth configuration change, secret rotation, deployment, real-user test or production smoke test was performed. Before release, verify `EGVOX_API_URL`, `PUBLIC_WEB_URL`, backend database connection and trusted reverse-proxy client-IP handling. Rate-limit effectiveness depends on the deployment proxy presenting the actual client IP safely to ASGI; do not trust arbitrary forwarded headers.
