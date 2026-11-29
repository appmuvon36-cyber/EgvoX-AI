# Phase 05 Implementation Notes

Implemented code paths:
- `backend/domains/vendor/api/router.py`
- `supabase/migrations/20261130000100_phase05_vendor_project_catalog.sql`
- `apps/web/marketplace/ProjectCatalogView.tsx`
- `apps/web/marketplace/ProjectDetailView.tsx`
- `apps/web/workspace/VendorPortalView.tsx`
- `apps/admin/super-admin/VendorProjectModerationView.tsx`

The new vendor router is registered in the existing FastAPI application. The existing BFF allowlists only public project reads; authenticated Vendor/admin operations retain existing session and CSRF enforcement. Typed DTOs are added to the shared API contracts.

Validation evidence is recorded in the Phase 05 closure report after CI completes. Hosted verification and release remain pending because hosted migrations/deployment are prohibited in this work item.
