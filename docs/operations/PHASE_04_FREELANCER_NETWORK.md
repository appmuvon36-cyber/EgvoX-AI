# Phase 04 Operations Runbook

## Configuration dependencies

Reuse existing backend configuration only:

- `DATABASE_URL`
- `SUPABASE_URL`
- `SUPABASE_SERVICE_ROLE_KEY` (backend only)
- `INQUIRY_RATE_LIMIT_SECRET` (HMAC key for public inquiry and public catalog rate limits)
- existing Supabase Auth JWT/JWKS configuration
- existing public web URL and CORS allowlist

Never expose service-role or HMAC secrets to browser builds.

## Migration and verification

1. CI applies ordered migrations to disposable Supabase.
2. CI runs `supabase/tests/phase04_freelancer_network.test.sql`.
3. Backend Phase 04 unit/API contract tests run with the existing test suite.
4. Existing frontend ESLint, TypeScript and Next.js production build run.
5. Existing Semgrep, Trivy and Gitleaks checks run.
6. Hosted migration and deployment are separate, require authorization and are not part of this phase delivery.

## Portfolio purge recovery

- A revoke or takedown first blocks public access in PostgreSQL.
- The API attempts removal of both private source and preview objects.
- If Storage removal fails, `storage_purge_pending=true` remains.
- An authorized Super Admin uses the retry-purge action to repeat the private object removal.
- Do not restore consent or expose a preview merely because purge is pending.

## Release boundary

No staging environment, staging deployment, production deployment, production smoke test, real-user test or real transaction is authorized by this implementation request. Hosted verification remains unperformed. Release requires separate authorization and runtime configuration confirmation.

## Known limitations

Portfolio preview supports still images only. Consent expiry is enforced synchronously on public reads; no scheduled cleanup worker is included. Rights evidence is a stored reference plus Data Rights Manifest, not a separate document vault.
