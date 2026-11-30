# Phase 07 Security Controls
- Fail-closed funding: no code path or database state can mark funds reserved/authorized without a provider and provider reference; default gateway refuses; refusals are recorded, not hidden.
- Authorized recruiter: only `vendor_owner`/`vendor_admin` hold `vendor.offer.send`; project managers can draft only.
- Party-scoped RLS via `offer_party_role`; cross-Vendor and freelancer isolation verified in pgTAP and end-to-end tests.
- Money integrity: integer minor units, explicit currency, database-balanced waterfall, immutable versions and term snapshots; no floats.
- Idempotency for send/accept/confirm/decide with request-hash binding (reused keys with different payloads → 409).
- No chat: clarifications are typed, bounded and scoped to an offer; counteroffers only change typed fields.
- Commission policy publishing requires platform permission and recent TOTP MFA; versions immutable.
- Audit: allowlisted Phase 07 audit writer validates actor and target.
- Native client stores tokens only in OS secure storage; no service-role key in any client bundle.
