# Phase 05 API Contracts

All business routes are under `/api/v1`. Authenticated writes use the existing session and CSRF-aware same-origin API client. Public catalog endpoints are read-only and rate-limited.

## Vendor organization and KYB
- `GET /vendor/organizations/{organization_id}`
- `GET /vendor/organizations/{organization_id}/verification/history`
- `PATCH /vendor/organizations/{organization_id}`
- `POST /vendor/organizations/{organization_id}/verification/submit`
- Reuse Phase 02 verification document upload/download endpoints with the returned verification case ID. Uploads accept a constrained `document_type`: `business_registration`, `tax_certificate`, `business_address`, `authorized_representative_identity`, `authorized_representative_authorization`, or `supporting_document`.
- `GET /admin/vendors/verification`
- `POST /admin/vendors/{organization_id}/verification/decision`

## Project Catalog
- `GET /vendor/projects?organization_id=...`
- `GET /vendor/projects/{project_id}`
- `GET /vendor/projects/{project_id}/versions`
- `GET /vendor/projects/{project_id}/moderation-history`
- `GET /vendor/projects/{project_id}/invitations`
- `POST /vendor/projects?organization_id=...`
- `PATCH /vendor/projects/{project_id}`
- `POST /vendor/projects/{project_id}/submit`
- `POST /vendor/projects/{project_id}/archive`
- `GET /public/projects`
- `GET /public/projects/{slug}`

## Moderation
- `GET /admin/projects/moderation`
- `POST /admin/projects/{project_id}/decision`
- Supported decision transitions: start_review, approve, publish, reject, request_revision, suspend, unpublish and archive. Rejection, revision, suspension and unpublish/archive require a reason. KYB approval/rejection uses the Phase 02 review RPC; the reviewer must have recent TOTP AAL2, and approval requires business registration and authorized representative identity evidence; non-owner representatives also require an authorization letter. Publication re-checks current Vendor KYB eligibility.

## Applications and invitations
- `POST /projects/{project_id}/express-interest`
- `GET /vendor/projects/{project_id}/applications`
- `PATCH /vendor/applications/{application_id}`
- `POST /vendor/projects/{project_id}/invitations`
- `GET /freelancer/project-invitations`
- `POST /freelancer/project-invitations/{invitation_id}/respond`
- `GET /notifications`
- `POST /notifications/{notification_id}/read`

Applications use only basic viewed/rejected review transitions; advanced matching, shortlist intelligence and screening workflows remain in Phase 06. No price/bid fields are accepted. There are no private offers, counteroffers, funding, agreements, Work Orders, payments or payouts in this API.

## Public response policy
Public project responses intentionally omit budget disclosure, internal review notes, legal registration identifiers, representative contact data, private documents, recruitment notes and private member data.
