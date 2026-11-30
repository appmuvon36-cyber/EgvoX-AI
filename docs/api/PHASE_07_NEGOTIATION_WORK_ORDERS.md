# Phase 07 API — Negotiation, Work Orders & Contracts (fail-closed)

All routes `/api/v1`, verified Supabase JWT, organization permissions with active organization, Pydantic `extra="forbid"`. Money: integer minor units + ISO-4217 currency. Fail-closed refusals return **409** with `error.code="FAIL_CLOSED"` and `details.reasons` (and the eligibility/reservation evidence is persisted).

| Method | Path | Who | Notes |
|---|---|---|---|
| POST | `/recruitment/requests/{id}/open` | `vendor.offer.manage` | draft → open; valid KYB; non-price request terms |
| POST | `/recruitment/requests/{id}/close` | `vendor.offer.manage` | no open offers |
| POST | `/recruitment/requests/{id}/offers` | `vendor.offer.manage` | draft offer v1 for a request candidate; requires a commission policy for the currency |
| GET | `/recruitment/offers?organization_id=` | `vendor.offer.manage` | org offers with latest version |
| GET | `/recruitment/inbox` | `freelancer.offer.respond` | own non-draft offers |
| GET | `/recruitment/offers/{id}` | party | freelancer view marks `viewed`; recruiter sees eligibility checks and reserved amount |
| GET | `/recruitment/offers/{id}/versions` | party | immutable history |
| POST | `/recruitment/offers/{id}/revise` | recruiter | draft/countered → new draft version |
| POST | `/recruitment/offers/{id}/send` | `vendor.offer.send` + **Idempotency-Key** | eligibility + funds + reservation; fails closed without provider |
| POST | `/recruitment/offers/{id}/counteroffers` | freelancer | typed changes + reason → new version |
| POST | `/recruitment/offers/{id}/accept` | freelancer (recruiter version, reservation covers total) or authorized recruiter (counteroffer, incremental reservation) + **Idempotency-Key** | creates agreement |
| POST | `/recruitment/offers/{id}/reject` | freelancer | |
| POST | `/recruitment/offers/{id}/withdraw` | recruiter | before acceptance |
| POST | `/recruitment/offers/{id}/clarifications` | party | typed topic; max 5 open |
| POST | `/recruitment/clarifications/{id}/answer` | other party | |
| GET | `/agreements/{id}` | party | terms, fees, hash |
| POST | `/agreements/{id}/confirm` | party + **Idempotency-Key** | both → agreement_signed → Work Order (`funding_pending`) |
| GET | `/work-orders?organization_id=` / `/work-orders` | vendor / freelancer | |
| GET | `/work-orders/{id}` | party | terms versions, milestones, change requests |
| POST | `/work-orders/{id}/change-requests` | party | one open at a time |
| POST | `/change-requests/{id}/decide` | other party (accept/reject) or requester (withdraw) + **Idempotency-Key** | commitment increase fails closed |
| GET | `/vendor/organizations/{id}/recruitment-funding` | `vendor.offer.manage` | `provider_configured=false`, `balance=null` |
| GET | `/commission-policies/current?currency=` | authenticated | |
| POST | `/admin/commission-policies` | `commission.policy.manage` + recent MFA | immutable new version |
| GET | `/freelancer/project-applications`, `/applications/{id}`; POST `/applications/{id}/withdraw` | freelancer / vendor read | Phase 05 gap closed |
