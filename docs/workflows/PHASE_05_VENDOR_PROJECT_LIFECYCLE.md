# Phase 05 Workflows

## Vendor KYB
Organization owner/admin completes the existing Vendor organization record and operational profile → submits KYB → attaches legal evidence using Phase 02 verification document endpoints → Super Admin reviews the shared verification case → approve/reject/request revision/suspend → approval enables catalog publishing; expiry/suspension disables publication eligibility.

## Project publication
Draft creation writes version 1 → Vendor edits create immutable version N+1 → Vendor submits current version → Super Admin starts review → approve → publish. Request revision/reject/suspend/unpublish/archive decisions are explicit and audited. Vendor submission alone never publishes a project.

## Applications
Eligible freelancer (approved Phase 04 profile and at least one published capability listing) applies to an open published project → Vendor views and changes basic application status → freelancer receives notification. Application status does not create a contract or financial obligation.

## Invitations
Vendor invites a known eligible freelancer to a published project → freelancer receives notification → freelancer accepts or declines before expiry. No ranking, candidate matching, offer, negotiation or contract workflow is started.

## Notifications
Application, moderation and invitation events create recipient-specific records in `notifications`; the authenticated recipient can list and mark their own notifications read.
