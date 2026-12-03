# Phase 21 — End-to-End Integration & Production Release Gate

Canonical scope: Master PRD v1.3 roadmap Phase 21. Deliver: full persona E2E workflows, payment sandbox/live verification as
applicable, storage access tests, contract and rights checks, mobile release checks, production monitoring, rollback plan,
operational documentation, support escalation. Exit: all critical user journeys pass; no fake/mock data in production paths;
no unresolved critical security issue; release evidence recorded.

Policy reminder (AGENTS.md §9): end-to-end journeys run against an isolated local stack (FastAPI + Postgres with the
Supabase-compatible shim, mocked payment providers). Production checks are read-only or are rejected before any action; no
real user, payment or media data was created by these checks.

## 1. Gate status (2026-12-02)

| Exit criterion | Status | Evidence |
|---|---|---|
| All critical user journeys pass | **Pass (isolated E2E)** | 545/545 checks (§2) on the release commit; pgTAP 575; pytest 262 |
| No fake/mock data in production paths | **Pass** | code scan (§4); hosted database holds 2 real accounts, 0 business records, 8 editorial CMS rows |
| No unresolved critical security issue | **Pass** | Phase 20 findings fixed; production read-only security checks (§3); hosted RLS/permission audit 0 violations |
| Release evidence recorded | **Pass** | `docs/operations/RELEASE_EVIDENCE_2026-11-30.md` |
| Payment live verification | **UNVERIFIED (blocked)** | Stripe/Midtrans keys not configured; payment flows verified only with signed mock providers |
| Mobile store release | **UNVERIFIED (blocked)** | EAS project and Apple/Google accounts pending (owner); Android/iOS bundles build in CI |
| Production monitoring alerts | **Owner action** | Railway monitors need the Pro plan; health checks and logs are active (§6) |
| Hosted backups / PITR | **UNVERIFIED (owner)** | local restore rehearsal passed (Phase 20); hosted availability not represented as verified |

## 2. Persona journeys (isolated E2E, `e2e_phase19` suite on the release commit)

| Area | Checks | Journeys covered |
|---|---|---|
| Discovery, negotiation, Work Orders (P06–P07) | in suite | vendor discovery, recruitment request, offers, counter-offers, binding acceptance with reservation |
| Regional payments & ledger (P08) | ≈19 | top-ups (Stripe/Midtrans mocks), signed webhooks, forged/duplicate rejection, settled vs pending funds, reservation and commitment |
| Private media (P09) | 31 | scoped upload sessions, quarantine, malware/ffprobe validation, signed short-lived downloads, access log, MFA-gated grants |
| Capture specification (P10) | 35 | spec versions, acknowledgement, submission gating |
| Data QA & acceptance (P11) | 56 | independent QA assignment, conflict checks, partial acceptance, revision limits, disputes, ledger release |
| Annotation (P12) | 44 | projects, schema builder, tasks, review, revisions, exports, payouts |
| Dataset delivery (P13) | 47 | rights-gated packaging, manifests (SHA-256), delivery grants, quotas, buyer acceptance |
| Enterprise CRM (P14) | 49 | inquiries, requests, requirement versions, contracts, dual signature |
| Official Projects (P15) | 29 | generation from contract, work packages, allocations, milestones |
| Enterprise production (P16) | 77 | operating organization, invoices, enterprise deliveries and acceptance |
| Compliance, finance, oversight, platform admin (P17) | 114 | rights evidence, retention, DSR, credit notes, dual-control bank settlement, audit viewer, role administration |
| Mobile push (P18) | 8 | token registration, delivery, revocation |
| Global operations (P19) | 32 | country onboarding rules, legal documents, provider capability limits, delivery rules, locales, timezones |

Contract and rights checks: P13 rights manifest/licence gating, P14 contract signature flow, P17 rights evidence and DSR.
Storage access tests: P09/P13 (signed URLs, expiry, quotas, denial for non-grantees, private buckets).

## 3. Production read-only verification (2026-12-02)

| Check | Result |
|---|---|
| `https://egvox.com` | 200; CSP, HSTS preload, X-Frame-Options DENY, nosniff, Referrer/Permissions-Policy, COOP |
| `https://egvox.com/admin`, `/ops` | 307 → `https://adm.egvox.com/...` |
| `https://adm.egvox.com/` | → `/admin` → sign-in; `X-Robots-Tag: noindex`; public paths → `egvox.com` |
| `https://api.egvox.com/health` | 200; API CSP `default-src 'none'`, `Cache-Control: no-store` |
| Auth endpoints from foreign / missing / internal origin | 403 `Cross-origin request rejected` |
| BFF write without session | 401; path traversal (`..`, `%2e%2e`) 404 |
| API without / with forged token | 401 |
| CORS preflight foreign origin / egvox.com | rejected (400) / allowed |
| Anonymous `/workspace` | 307 → sign-in |
| SMTP | Railway `egvox-api` has all SMTP variables and starts cleanly; Supabase Auth custom SMTP active (email rate limit raised to 100/h, only possible with custom SMTP); Resend domain `egvox.com` verified (DKIM, SPF, MX, Forge) |

Findings from this verification, fixed in `2ed186f`: Cloudflare in front of Railway made the edge-appended IP a Cloudflare
address (rate limits now use `CF-Connecting-IP` only from Cloudflare ranges); a body without `Content-Length` bypassed the API
size check (now enforced while streaming); anonymous `/global/*` configuration reads were not on the BFF public allow-list.

## 4. No fake data in production paths
Repository scan of web, admin, operations, mobile, shared packages and backend for mock/fixture/dummy/fake/sample/demo data:
only comments stating that no fixture data is used. Empty states and errors are honest. Seeded rows are configuration
(roles, permissions, countries, locales, provider limits, delivery rule) and editorial CMS copy.

## 5. Rollback plan
1. **Application:** every service is pinned to a reviewed commit. Roll back with Railway → service → Deployments → previous
   SUCCESS deployment → Rollback (or reconnect the source to the previous commit SHA). Order: web/admin first, API second unless
   the API change is the cause.
2. **Database:** migrations are forward-only. Corrective changes ship as a new reviewed migration (compensating DDL); money
   corrections use compensating ledger entries. Point-in-time restore is the last resort and requires the owner (hosted PITR
   availability UNVERIFIED).
3. **Configuration:** Railway variables and Supabase Auth settings are reverted in their dashboards; secrets are rotated, never
   copied into the repository.
4. **DNS/edge:** Cloudflare records and Railway custom domains; keep TTLs low during changes.

## 6. Operations
- Health checks: API `/health`, web `/`, admin `/login` (Railway restarts on failure, max 5 retries).
- Logs: structured API logs with `request_id` (returned in every response), Railway deploy/HTTP logs, Supabase Auth/Postgres logs.
- Alerting (owner): Railway monitors for error rate and latency (Pro plan) or a deployment-failure webhook to Slack/Discord;
  Resend dashboard for bounces/complaints; Supabase advisors weekly.
- Runbooks: `docs/engineering/PHASE_20_SECURITY.md` §7 (secret leak, payment anomaly, account takeover, malicious upload,
  availability).

## 7. Support escalation
| Level | Who | Scope | Target |
|---|---|---|---|
| L1 | Support (email/inquiry form) | account access, verification status, how-to | first reply 1 business day |
| L2 | Data Operations / Trust & Safety (internal console) | moderation, media/QA disputes, DSR intake | 2 business days |
| L3 | Engineering on call | outages, data integrity, security incidents | Sev-1 immediately, Sev-2 same day |
| Finance | Finance Operators (two, dual control) | payments, refunds, credit notes, bank settlements | per finance SLA |
| Legal/Compliance | Compliance Officer + owner | rights disputes, legal holds, regulator requests | per jurisdiction deadlines |

Severity: Sev-1 = outage, data exposure or money integrity; Sev-2 = core journey degraded; Sev-3 = single-user issue.

## 8. Remaining owner actions before public launch
1. Payment provider keys (Stripe, Midtrans) in Railway, then webhook endpoints `https://api.egvox.com/api/v1/webhooks/{stripe,midtrans}`;
   one sandbox transaction per region verified by the owner.
2. EAS project + Apple/Google accounts; store builds; `NEXT_PUBLIC_ANDROID_STORE_URL` / `NEXT_PUBLIC_IOS_STORE_URL` when published.
3. Super Admin MFA enrollment; two Finance Operators assigned; organization terms published by legal.
4. Monitoring/alerting; backup/PITR decision recorded (AGENTS.md §14).
5. `www.egvox.com` redirect at Cloudflare (Railway plan allows one custom domain per service).


## 9. Integration completed 2026-12-03 (configuration left to the owner)
- **Release readiness** (internal console → System configuration): payment keys and webhook secrets, Midtrans mode,
  Iris, provider capabilities, SMTP, storage access, malware scanner, Expo push token, Super Admin MFA coverage,
  finance dual control (two operators with MFA) and published legal documents per kind/locale. Booleans and counts
  only; secrets are never returned (e2e asserts it). DB summary `admin_release_readiness()` (migration 20261215000100).
- **Read-only credential verification**: `POST /api/v1/admin/system/payment-credentials/verify` (Super Admin, MFA,
  rate-limited, audited via `record_payment_credential_check`, which stores region/status/mode only). Stripe: `GET
  /v1/balance`; Midtrans: status of a random non-existent order (404 = key accepted). No charge, customer or payout.
- **Public legal pages**: `/legal` and `/legal/{privacy,freelancer-terms,recruiter-terms,organization-terms}` (EN/ID)
  render the published documents from `GET /global/legal/{kind}`; unpublished documents show an honest
  "not yet published" state with `noindex`. Footer "Privacy Policy & Terms" links to `/legal`; published pages join the sitemap.
- **Mobile release wiring**: `apps/mobile/app.config.js` takes `EAS_PROJECT_ID` / `EAS_OWNER` from the build environment
  (no hard-coded account identifiers) and sets the EAS Update URL when the project exists.
- **Monitoring**: `.github/workflows/uptime.yml` (see `docs/operations/MONITORING.md`).
- Owner checklist: `docs/operations/PHASE_21_OWNER_CONFIGURATION.md`.
- Checks: pgTAP 30 files / 597 tests; isolated e2e 565/565 (7 new release-readiness checks).
