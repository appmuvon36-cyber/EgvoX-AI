# Phase 05 Security Controls

- Organization membership and RBAC are delegated to Phase 02 `require_permission` and `has_permission`; no duplicate role or membership system.
- Resource ownership is checked against the project’s owning organization on every Vendor endpoint.
- Vendor KYB review reuses Phase 02 `review_verification_case` and its recent TOTP AAL2 guard; approval requires uploaded evidence. Suspension uses a companion SECURITY DEFINER RPC with the same AAL2/recent-TOTP/self-review controls.
- Project moderation requires platform moderation permission. A Vendor owner, admin, representative or member cannot moderate its own case/project.
- KYB evidence reuses the private `verification-private` bucket and Phase 02 evidence metadata, extended with constrained `verification_documents.document_type`; approval requires business registration and representative identity evidence, plus authorization for a non-owner representative. Public DTOs never include storage paths or signed URLs.
- Public catalog SQL selects only public project fields and approved Vendor display identity. Budget disclosure and internal review data are not selected.
- New tables have RLS enabled. Browser roles `anon` and `authenticated` receive no direct table privileges; all business CRUD passes through FastAPI.
- Application and invitation contracts reject unknown fields, including price bids, compensation, offers and negotiation data.
- All Phase 05 workflow decisions use a narrowly scoped SECURITY DEFINER audit writer that validates actor, permission and resource ownership before inserting into the shared audit table; the existing Phase 02 audit allowlist is not bypassed or widened. Project moderation has an additional version-bound event record.
- Rate limits are applied to Vendor writes, KYB submissions/decisions, applications, invitations and public catalog reads.

Pre-existing Phase 02 Supabase advisor warnings remain separately tracked in the audit. No claim is made that those unrelated warnings were remediated here.
