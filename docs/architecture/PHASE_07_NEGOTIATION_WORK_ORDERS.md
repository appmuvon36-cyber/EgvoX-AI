# Phase 07 Architecture

New bounded domain `backend/domains/contracts` in the existing FastAPI modular monolith:
- `funding.py` — `FundingGateway` protocol; `UnconfiguredFundingGateway` is the only production adapter (FastAPI dependency `get_funding_gateway`). Phase 08 adds provider adapters behind the same protocol; webhooks/capture move reservations to committed.
- `fees.py` — integer basis-point waterfall mirroring the database checks.
- `api/router.py` — request lifecycle, offers, negotiation, agreements, Work Orders, Change Requests, commission policies.
Candidate eligibility at send time reuses the Phase 06 deterministic matching (conflicts, persona, spec) so stale shortlists cannot produce binding offers.

State machines: offer `draft → sent → viewed → countered ↔ (revise → draft → sent) → accepted | rejected | withdrawn | expired`; agreement `signature_pending → agreement_signed`; Work Order `funding_pending → funding_confirmed (Phase 08) → active`.

Web: `RecruitmentViews.tsx` + routes from PRD §4.1. Native: `apps/mobile` uses the same endpoints (ADR-0002).
