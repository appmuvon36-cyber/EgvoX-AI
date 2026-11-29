# Phase 05 Database Changes

Migration: `supabase/migrations/20261130000100_phase05_vendor_project_catalog.sql`.

## Reused tables
- `organizations`: adds verification expiry/suspension metadata and expands the existing verification status constraint.
- `verification_cases`: adds expiry/suspension timestamps and expands the existing case status constraint.
- `verification_documents`: reused without duplication.
- `roles`, `permissions`, `role_permissions`: adds Phase 05 scoped permissions.

## New tables
- `vendor_profiles`
- `project_listings`
- `project_listing_versions` (immutable snapshots)
- `project_moderation_events`
- `project_applications`
- `project_invitations`
- `notifications`

## Integrity and access
A narrowly scoped `suspend_vendor_verification(uuid,text)` SECURITY DEFINER function applies the Phase 02 recent-TOTP AAL2 gate to Vendor KYB suspension. `write_vendor_audit_event(text,text,uuid,jsonb)` validates Phase 05 actor/resource permissions before writing the shared audit log. Foreign keys, unique project slugs, unique project/user applications and invitations, JSON shape checks, lifecycle checks, supporting indexes and RLS policies are included. Browser roles are explicitly revoked from the new business tables; the backend `egvox_api` role is granted the required operations. Public API reads are constrained by Vendor approval, catalog publication eligibility and expiry. Version snapshots reject update/delete operations at the database layer.

The migration is ordered and idempotent. It is not applied to hosted Supabase in this implementation run.
