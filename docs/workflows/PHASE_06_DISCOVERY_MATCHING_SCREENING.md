# Phase 06 Workflows

## Discovery → shortlist
Vendor opens `/vendor/discovery` (or **Discovery & shortlist** on a published project in the Vendor Portal) → selects project and role → **Find candidates** → server applies hard eligibility, scores eligible candidates with the active policy and returns the ranking plus exclusion counts → Vendor shortlists a candidate (server re-evaluates; an existing application is linked automatically and moves to `shortlisted`).

From the public catalog, **Recruit Freelancer** now leads (after sign-in) to `/vendor/discovery?listing=<slug>`, where a Vendor can add that capability to a published project's shortlist (`source=catalog`). The listing remains price-free.

## Shortlist entry lifecycle
`shortlisted → screening_invited → screening_responded | screening_declined`, then `qualified | not_qualified`; `removed` from any active state (reason required). Linked applications mirror `shortlisted → screening_invited → qualified | not_qualified` (PRD §21.3). `offer_pending` and later states belong to Phase 07.

## Non-binding screening
Vendor sends 1–10 questions → freelancer receives a notification and sees the invitation at `/freelancer/screening` with the fixed disclaimer → answers every question or declines before expiry → the shortlist entry advances automatically → Vendor qualifies, marks not qualified or removes. A screening result is never an offer, agreement or Work Order.

## Conflict declarations
Freelancer declares a conflict with a public project or its Vendor (`/freelancer/screening`) → active declarations exclude them from that party's discovery, shortlist, screening and invitations → withdrawing restores eligibility.

## Draft recruitment request (Phase 06 exit)
Vendor selects same-role shortlist entries that are `shortlisted`, `screening_responded` or `qualified` → enters title, scope and optional quantity → server re-checks eligibility and KYB, snapshots the published project version, geography, deadline and candidate scores → request is created as `draft`. Cancel requires a reason. Offers, funds checks, reservation, agreements and Work Orders continue in Phase 07.
