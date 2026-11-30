# Phase 07 Operations
- New setting `PAYMENT_PROVIDER` (default `none`). Any other value also fails closed until an adapter exists. No secrets added.
- Before Vendors can draft offers, a finance administrator publishes a commission policy per currency (Super Admin → Finance) after the PRD §32 business decision.
- Hosted release order: Phase 04 → 05 → 06 → 07 migrations, then the exact application commit — each under separate authorization. Not performed.
- Mobile: configure `EXPO_PUBLIC_API_URL`, `EXPO_PUBLIC_SUPABASE_URL`, `EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY`, `EXPO_PUBLIC_WEB_URL` (publishable values only). Store builds are Phase 18.
