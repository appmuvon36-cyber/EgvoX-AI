# Phase 20 — Security Hardening, Performance & Reliability

Canonical scope: Master PRD v1.3 roadmap Phase 20: threat model, permission/RLS audit, OWASP review, dependency and secret
scan, upload abuse controls, payment/webhook hardening, load tests, backup/restore rehearsal, incident runbooks,
observability. Exit: critical/high vulnerabilities resolved or formally risk-accepted; recovery and operational controls
demonstrated. No real-user, live-payment or production test was run (AGENTS.md §9); every check below ran locally/in CI.

## 1. Architecture and trust boundaries

```
Browser ──HTTPS──▶ egvox.com (egvox-web, Next.js BFF) ──private network──▶ egvox-api (FastAPI) ──▶ Supabase Postgres (RLS)
Staff   ──HTTPS──▶ adm.egvox.com (egvox-admin, same BFF, INTERNAL_CONSOLE_ONLY) ──┘                └▶ Supabase Auth / Storage
Expo app ─HTTPS──▶ api.egvox.com (egvox-api)        Stripe / Midtrans ──signed webhooks──▶ api.egvox.com
```

| Boundary | Main threats (STRIDE) | Controls |
|---|---|---|
| Browser → BFF | CSRF, XSS, clickjacking, open redirect, session theft | httpOnly session cookies; double-submit CSRF token + Origin allow-list on every mutating call; SameSite=Lax; CSP, `frame-ancestors 'none'`, X-Frame-Options DENY, nosniff, HSTS preload, COOP; `safeInternalPath` for post-login redirects; React output escaping, no `dangerouslySetInnerHTML` with user data |
| BFF → API | path traversal, oversize bodies, spoofed client identity | strict path-segment allow-list (no `.`/`..`/encoded slashes), 26 MiB body ceiling, client address = edge-appended right-most `X-Forwarded-For` |
| Public API (Expo, webhooks) | brute force, scraping, DoS, injection, mass assignment | Supabase JWT verified server-side + live session check; per-user and keyed per-IP rate limits; body ceiling and `Content-Length` requirement; every request model `extra="forbid"`; parameterised SQL only |
| API → Postgres | privilege escalation, BOLA/IDOR, cross-org access | `egvox_api` role without BYPASSRLS; RLS on every table; `has_permission` (org scope + platform AAL2/recent TOTP); SECURITY DEFINER functions pinned `search_path`, not executable by browser roles |
| Payments | forged/replayed webhooks, amount tampering, double credit | HMAC (Stripe, 5-minute tolerance) / SHA-512 (Midtrans) signatures; amount + currency match; append-only ledger; idempotency keys; provider events recorded once; capture requires explicit `fraud_status=accept` |
| Media | malware, oversized/abusive uploads, public exposure | private buckets, scoped short-lived upload/download grants, declared size cap, quarantine + ClamAV + ffprobe validation, immutable versions, Pillow 13 for image processing |
| Internal consoles | exposure, account takeover | separate service and host (noindex), public pages carry no links; privileged actions need AAL2 + TOTP within 10 minutes (enforced in FastAPI and RLS) |

## 2. Findings and fixes (this phase)

| # | Severity | Finding | Fix |
|---|---|---|---|
| F1 | High | Anonymous rate limits could be bypassed: Uvicorn proxy headers with `forwarded_allow_ips="*"` used the client-supplied left-most `X-Forwarded-For`; the BFF also forwarded the left-most value | `proxy_headers=False`; `client_address()` uses the right-most (edge-appended) entry; BFF forwards the same. Verified: 400 requests with randomised left-most entries → 160 × 429 |
| F2 | High | Pillow 12.3.0 (image decoding of user uploads) had 9 published CVEs | Pillow ≥ 13.0.0; pip-audit: no known vulnerabilities |
| F3 | Medium | Open redirect after sign-in: `next=/\evil.com` passed the `startsWith('/') && !startsWith('//')` check | `lib/safe-redirect.ts` (rejects `//`, backslashes, encoded variants, control characters, cross-origin) |
| F4 | Medium | No security headers on web pages or API responses | CSP + HSTS + frame/nosniff/referrer/permissions/COOP on the web; CSP `default-src 'none'`, HSTS, nosniff, `Cache-Control: no-store` on the API; `X-Powered-By` and `Server` removed |
| F5 | Medium | No request size ceiling at BFF/API; chunked bodies unbounded | 26 MiB ceiling at both; chunked POST/PUT/PATCH without length → 411 |
| F6 | Medium | BFF accepted `.`/`..` path segments (could reach upstream paths outside `/api/v1`) | strict segment allow-list → 404 |
| F7 | Low | Seven request models accepted unknown fields | `extra="forbid"`; CI test fails if any route body model allows extra fields |
| F8 | Low | Midtrans card capture accepted a missing `fraud_status` | requires explicit `accept` |
| F9 | Info | Internal PRD copies and screenshots were served from `public/` | moved to `docs/` (previous release) |

### Reviewed, no change needed
- **SQL injection:** all values are bound parameters (`$n`); dynamic SQL only interpolates column names from fixed Pydantic
  model fields or constant lists, and `FOR UPDATE` toggles. Semgrep runs in CI.
- **SSRF:** the API never fetches user-supplied URLs; outbound calls go to fixed hosts (Supabase, Stripe, Midtrans, Expo push).
- **CSRF on auth endpoints:** `/api/auth/*` require an allowed Origin; session-changing actions also require the CSRF token.
- **Transactions:** money commands use idempotency keys, row locks, append-only ledger postings with compensating entries,
  and database guards (pgTAP covers double-funding, reservation and settlement invariants).

## 3. Permission / RLS audit (`supabase/tests/phase20_security_audit.test.sql`, 9 invariants)
Every SECURITY DEFINER function pins `search_path`; none executable by PUBLIC/anon/authenticated; every RLS table has
policies (documented deny-by-default exceptions); no policy targets PUBLIC; no anonymous unconditional writes; PUBLIC holds no
table privileges; browser roles cannot create objects or read views; application roles are not superuser, cannot bypass RLS
or create roles. Runs in CI with the 26 earlier pgTAP files (575 tests locally) and after a restore (below). The same
queries return 0 violations on the hosted database (read-only check, 2026-12-02).

## 4. Scans
| Scan | Result |
|---|---|
| pip-audit (backend) | no known vulnerabilities after Pillow 13 / pytest 9 |
| npm audit (Expo app) | 3 moderate (`minimatch` via `@expo/fingerprint`, build-time tooling, fix requires an Expo major upgrade) — **risk-accepted**: not shipped in the app bundle, no network exposure |
| Trivy, Gitleaks, Semgrep | run on every CI push; green on `1184b40` (CI run 46928180875) |

## 5. Load test (local, isolated)
Local FastAPI + Postgres with the e2e dataset, 600 requests per scenario, concurrency 40:

| Scenario | req/s | p50 | p95 | p99 | errors |
|---|---|---|---|---|---|
| `GET /public/projects` | 285 | 123 ms | 238 ms | 319 ms | 0 |
| `GET /global/countries` | 425 | 81 ms | 219 ms | 243 ms | 0 |
| `GET /me` (JWT + live session check) | 493 | 67 ms | 158 ms | 228 ms | 0 |
| `GET /notifications` | 306 | 120 ms | 237 ms | 301 ms | 0 |

Not a production capacity figure (single local process); production capacity stays UNVERIFIED by policy.

## 6. Backup / restore rehearsal (local)
`pg_dump -Fc` of the e2e database (1.5 MB) restored into a fresh database in 2 s with 0 errors; profiles, Work Orders,
ledger entries (row count and content digest), audit events and media versions identical; the security invariants pass on
the restored copy. Hosted backup/PITR availability remains an owner release-gate item (AGENTS.md §14; not represented as
verified).

## 7. Incident runbooks
1. **Leaked secret** (service-role key, webhook secret, provider key): rotate in Supabase/Stripe/Midtrans; update Railway
   variables; redeploy; review `audit_events` and provider dashboards for use in the exposure window; record the incident.
2. **Payment anomaly** (unexpected settlement, duplicate credit): finance freezes affected organizations' offers; compare
   `provider_events`, `payment_orders` and ledger; correct only with compensating entries through the finance console.
3. **Account takeover / privileged misuse:** Super Admin suspends the account (Platform access), revokes platform roles;
   Supabase signs out sessions; review audit trail by actor; require MFA re-enrollment.
4. **Malicious upload / data exposure:** keep the version in quarantine or reject it; revoke delivery grants; compliance opens
   a DSR/legal hold where needed; signed URLs expire within minutes by design.
5. **Availability / abuse:** check Railway metrics and logs (`request_id` in every response and log line); temporarily lower
   public rate limits; scale replicas; roll back to the previous pinned commit with Railway rollback.

## 8. Observability
Structured JSON logs with `request_id` on every API request (status, method, path), Railway deployment logs, HTTP metrics
(error rate, latency) and service metrics per service. Health checks: API `/health`, web `/`, admin `/login`. Alerting rules
(error-rate and latency monitors) are an owner configuration item in Railway.

## 9. Residual risks (accepted or owner-owned)
- CSP keeps `'unsafe-inline'` for scripts/styles (Next.js runtime bootstrap); mitigated by React escaping and no inline user HTML.
- Supabase leaked-password protection disabled by owner decision; hosted password/MFA/session settings verified at release gate.
- Expo build-tooling `minimatch` moderate advisories (see §4).
- Production capacity, hosted backups/PITR and alerting are UNVERIFIED (release gate).
