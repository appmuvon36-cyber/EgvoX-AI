# Phase 07 Workflows
1. Vendor creates a draft recruitment request from the shortlist (Phase 06) → opens it with non-price terms.
2. Vendor prepares a private offer per candidate (full terms, milestones summing to gross); fee disclosure computed from the current commission policy.
3. Authorized recruiter sends → eligibility (KYB, authority, candidate), funds check, reservation. **Without a payment provider this stops here (fail-closed)**; the offer stays draft and the refusal is recorded.
4. With a provider-confirmed reservation (Phase 08): freelancer views, asks clarifications, counteroffers (new version) or accepts/rejects; recruiter accepts a counteroffer only after an incremental reservation.
5. Acceptance creates an agreement; both parties confirm the hashed terms → immutable Work Order (`funding_pending`) with milestones.
6. Changes go through Change Requests decided by the other party; increases in commitment fail closed until funded.
