# Phase 05 Implementation Notes

Implemented code paths:
- `backend/domains/vendor/api/router.py`
- `supabase/migrations/20261130000100_phase05_vendor_project_catalog.sql`
- `apps/web/marketplace/ProjectCatalogView.tsx`
- `apps/web/marketplace/ProjectDetailView.tsx`
- `apps/web/workspace/VendorPortalView.tsx`
- `apps/admin/super-admin/VendorProjectModerationView.tsx`

The new vendor router is registered in the existing FastAPI application. The existing BFF allowlists only public project reads; authenticated Vendor/admin operations retain existing session and CSRF enforcement. Typed DTOs are added to the shared API contracts.

Final commit: `24752b0e80709b73ed97adb45aed98bd02953879`.
CI run [46292775388](https://github.com/appmuvon36-cyber/EgvoX-AI/actions/runs/46292775388) passed on this exact commit: frontend lint/typecheck/build, security scans, disposable Supabase migrations and pgTAP suites, Python static checks, isolated backend tests, and migration validation.

Hosted verification and release remain pending. The target Supabase migration ledger still lacks Phase 03/04 migrations; release must apply Phase 04 before Phase 05 under separate authorization.
