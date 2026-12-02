# Monitoring (free tier, no Railway Pro)

- **Uptime**: `.github/workflows/uptime.yml` runs every 15 minutes (and on manual dispatch). Read-only GETs with 3
  retries: web EN/ID, marketplace, `api.egvox.com/health`, a public API read, `adm.egvox.com/login`, the `www` 301
  redirect, sitemap and robots. No secrets, no writes, no logins.
- **Alerting**: a failing run fails the workflow (GitHub notifies the account that owns the schedule) and opens a single
  issue labelled `uptime` with the result table; later failures comment on it; the first fully green run closes it.
- **Not available on current plans**: Cloudflare zone Health Checks (API: "health checks disabled for zone" on Free) and
  Railway metric monitors (Pro only). Revisit if the plan changes.
- **Limits**: GitHub scheduled workflows can be delayed under load and are paused after 60 days without repository
  activity; this is availability probing only, not latency SLOs or log/error tracking.
- **Manual run**: Actions → "EgvoX uptime monitor" → Run workflow.
