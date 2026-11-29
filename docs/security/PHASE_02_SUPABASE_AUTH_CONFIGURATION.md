# EgvoX — Supabase Auth Operational Configuration (Phase 02)

**Purpose:** Operational Auth configuration checklist. This document does not authorize or perform hosted Auth configuration changes. Phase 02 engineering and hosted database foundation can close independently of this operational activation checklist.

## Configuration status

| Setting | Repository/local target | Hosted project status | Release action |
|---|---|---|---|
| Site URL | `http://localhost:3000` locally | UNVERIFIED | Confirm canonical production origin before release |
| Redirect allowlist | localhost and `https://egvox.ai` in local config | UNVERIFIED | Add only exact verified callback URLs; remove wildcard/unused origins |
| SMTP/provider | Not configured in local Auth config | UNVERIFIED | Configure verified sender domain, credentials, TLS and delivery monitoring |
| Auth email templates | Supabase default templates; no hosted inspection evidence | UNVERIFIED | Review confirmation, recovery, email-change and invitation copy/links |
| Email confirmations | Enabled locally | UNVERIFIED | Keep enabled; verify deliverability and expiry behavior |
| Password policy | Local Supabase default; no explicit minimum/complexity override in repo | UNVERIFIED | Set and document current Supabase-supported minimum length/compromised-password controls |
| TOTP MFA | Enrollment and verification enabled locally | UNVERIFIED | Confirm TOTP enrollment/verification enabled and privileged accounts required to use AAL2 |
| JWT expiry | 900 seconds locally | UNVERIFIED | Align hosted access-token lifetime with the 15-minute session validation assumption |
| Refresh token rotation | Enabled locally; reuse interval 10 seconds | UNVERIFIED | Confirm rotation/reuse policy and test revocation behavior in isolated environment |
| Session lifetime/inactivity | No explicit hosted values recorded | UNVERIFIED | Review maximum lifetime, inactivity timeout and global sign-out behavior |
| JWT signing/JWKS | FastAPI supports configured Supabase JWKS algorithms and explicit legacy HS256 | UNVERIFIED | Verify hosted issuer, audience and signing algorithm; never copy signing secrets to clients |
| Service-role access | Backend-only environment variable | UNVERIFIED | Keep server-only, rotate/manage through secret store; never expose as NEXT_PUBLIC |
| `egvox_api` database role | Created by local migration, NOLOGIN and subject to RLS | HOSTED NOT VERIFIED | Verify role membership/privileges only during separately authorized release migration |

## Local configuration evidence

The committed `supabase/config.toml` configures local site URL, redirect URLs, email confirmation, secure password change, 900-second JWT expiry, refresh-token rotation, TOTP enrollment/verification, and a 10 MiB storage upload limit. These are disposable local Supabase settings; they are **not evidence** of hosted configuration.

## Release verification checklist

- [ ] Confirm the exact production site URL and all allowed redirect URLs.
- [ ] Verify sender domain DNS (SPF, DKIM and DMARC) and SMTP/provider credentials.
- [ ] Send controlled email-delivery checks only after separate release authorization.
- [ ] Review confirmation, recovery and email-change templates for safe links and expiry.
- [ ] Verify password minimum length and compromised-password protections supported by the hosted Auth version.
- [ ] Verify TOTP enrollment, challenge, factor removal and privileged AAL2 enforcement.
- [ ] Verify JWT issuer, audience, signing algorithm, JWKS rotation and 900-second expiry.
- [ ] Verify refresh rotation, reuse interval, session lifetime/inactivity and global sign-out.
- [ ] Verify FastAPI database connectivity and `egvox_api` role assumptions with least privilege.
- [ ] Record timestamp, reviewer, observed value and evidence link for every hosted setting.

## Safety and release boundary

Do not change hosted Auth settings, send production emails, apply migrations, create Storage buckets, or modify production roles as part of Phase 02 repository work. Each hosted mutation requires a separately authorized release plan. No setting is marked VERIFIED without read-only evidence from the hosted project or an authorized controlled verification.

## Current audit result

As of 2026-11-29, hosted SMTP, templates, redirect allowlist, password policy, TOTP policy, JWT lifetime/signing, refresh/session settings and hosted database role membership are not verified. Keep the release blocked until these checks are completed under separate authorization.


## Phase 02 execution boundary — 2026-11-29

The four Phase 02 database migrations have been applied and verified in hosted Supabase. The backend role, profile/session foundations, RLS and private verification bucket are provisioned. This does **not** verify the hosted Auth operational settings listed above.

- Hosted Auth Site URL, redirect allowlist, email confirmation, SMTP, templates, password policy, TOTP policy, JWT lifetime/signing and session lifetime: **UNVERIFIED**.
- No hosted Auth configuration was changed.
- No SMTP credentials were configured or tested; no production email was sent.
- No real-user, staging or production smoke test was performed.
- Do not enable public production registration or invitation-email delivery until the applicable hosted settings have been independently verified through authorized configuration access.
