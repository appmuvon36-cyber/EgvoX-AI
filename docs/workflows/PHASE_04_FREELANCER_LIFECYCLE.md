# Phase 04 Workflows

## Freelancer onboarding and profile

1. User authenticates through existing Supabase Auth and must have an active freelancer persona assignment.
2. Workspace loads the assigned roles from FastAPI; it does not let the user self-assert platform permissions.
3. Freelancer creates one profile and selects one or more assigned personas.
4. Each persona stores role-specific details; QA Specialist requires a conflict-of-interest declaration.
5. Profile is saved as draft and submitted for moderation.
6. Super Admin moves submitted profile to under review and then approves, rejects, requests revision or suspends it.
7. Role qualifications are reviewed separately. Verified state is platform-controlled.

## Skills and capability listings

1. Freelancer adds skills with category and optional evidence reference.
2. New/changed skills enter pending verification.
3. Freelancer creates a listing for a persona configured on the profile.
4. Listing stores capability tags, technical specifications, tools, qualifications, skill links, capacity, availability, SLA, scope and exclusions. It has no commercial fields.
5. Listing is submitted only after the profile has been submitted/reviewed.
6. Super Admin reviews, requests revision, approves, publishes, suspends, restores or archives according to the state machine.
7. Only published listings on approved profiles are discoverable.

## Portfolio rights and preview

1. Freelancer selects an owned capability listing.
2. Freelancer uploads a JPEG, PNG or WebP image and submits ownership, consent, license, purpose, restrictions, anonymization, rights evidence reference and optional expiry.
3. FastAPI decodes/re-encodes the source, strips metadata, creates a watermarked preview and stores both objects in private Storage.
4. Moderator reviews the Data Rights Manifest, evidence reference and protected watermarked preview.
5. Only an approved preview linked to a published listing and approved profile is publicly served.
6. Revoke/takedown immediately blocks public access and attempts private object purge. If purge fails, the pending flag remains and moderator can retry.
7. Expiry blocks public preview access on every request.

## Recruit Freelancer

The public CTA opens the authenticated workspace entry. It does not create a recruitment request, message, offer, counteroffer or agreement. Those workflows remain deferred to their designated later phase.

## Prohibited in this phase

No direct messages, chat rooms, free-form messaging, AI feature, vendor project catalog, payments, ledger, work order or transaction execution.
