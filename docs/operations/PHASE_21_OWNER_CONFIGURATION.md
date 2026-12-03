# Phase 21 — owner configuration checklist

All integration code is deployed. The items below are configuration only; secrets are entered by the owner directly in the
provider dashboards and Railway, never in chat or in the repository. After each step, open the internal console
(`https://adm.egvox.com` → System configuration → **Release readiness**) to see the item turn **ready**.

| # | Item | Where | Exact setting |
|---|---|---|---|
| 1 | Stripe secret key | Railway → egvox-api → Variables | `STRIPE_SECRET_KEY` (start with a test key `sk_test_…`) |
| 2 | Stripe webhook | Stripe Dashboard → Developers → Webhooks | Endpoint `https://api.egvox.com/api/v1/webhooks/stripe`; events `checkout.session.completed`, `checkout.session.async_payment_succeeded`, `checkout.session.async_payment_failed`, `checkout.session.expired`, `account.updated`; copy the signing secret to `STRIPE_WEBHOOK_SECRET` |
| 3 | Midtrans server key | Railway → egvox-api | `MIDTRANS_SERVER_KEY` (sandbox `SB-Mid-server-…`); `MIDTRANS_IS_PRODUCTION=false` until go-live |
| 4 | Midtrans notification URL | Midtrans Dashboard → Settings → Payment → Notification URL | `https://api.egvox.com/api/v1/webhooks/midtrans` |
| 5 | Midtrans Iris (payouts, optional) | Railway → egvox-api | `MIDTRANS_IRIS_CREATOR_KEY` once Iris is approved |
| 6 | Verify keys (read-only) | Console → Release readiness → **Verify Stripe keys / Verify Midtrans key** | Reads Stripe balance / a non-existent Midtrans order status; creates nothing; audited |
| 7 | Provider capabilities | Console → Global operations → Provider capabilities | Enable `stripe` / `midtrans` collect (and payout) for the countries you serve |
| 8 | Super Admin MFA | `https://adm.egvox.com` → Account → Security | Enroll TOTP for every Super Admin |
| 9 | Finance dual control | Console → Access management | Grant `finance_operator` to two different people; both enroll TOTP |
| 10 | Legal documents | Console → Global operations → Legal documents | Paste the legal team's text for `privacy_notice`, `freelancer_terms`, `recruiter_terms`, `organization_terms` (country `ZZ` = default, or per country; EN and ID), then **Publish**. Public pages: `https://egvox.com/legal` and `/id/legal` |
| 11 | EAS project | Expo account | `cd apps/mobile && npx eas init` (or set `EAS_PROJECT_ID` / `EAS_OWNER` as EAS/CI environment variables); `eas build --profile production`; `eas submit` with Apple/Google accounts |
| 12 | Store links | Railway → egvox-web | `NEXT_PUBLIC_ANDROID_STORE_URL`, `NEXT_PUBLIC_IOS_STORE_URL` once the apps are published (redeploy web) |
| 13 | Expo push token (optional) | Railway → egvox-api | `EXPO_PUSH_ACCESS_TOKEN` if enhanced push security is enabled in the EAS project |
| 14 | Malware scanner | Railway | `CLAMAV_HOST` / `CLAMAV_PORT` when a ClamAV service is provisioned (uploads stay quarantined without it) |
| 15 | Payout policy | Console → Master Data → Payout policy | Per region: minimum payout, two-approver threshold, destination cooling-off (hours). Business decision; not seeded. Without it every payout needs two finance approvers |

Rules that stay in force: no live transaction tests by engineering; the owner performs the first sandbox payment per region
and records it; switching Stripe/Midtrans to live keys is a separate release decision.
