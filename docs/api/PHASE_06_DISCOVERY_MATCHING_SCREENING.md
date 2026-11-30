# Phase 06 API Contracts — Discovery, Matching & Screening

All routes are under `/api/v1`, use the existing same-origin BFF (session cookie, CSRF on writes) and FastAPI JWT verification. Every write DTO uses `extra="forbid"` and rejects commercial text (price, rate, fee, budget, cost, currency, compensation). No response contains commercial fields. Errors use the shared envelope `{error:{code,message,details},request_id}`; eligibility failures put `reasons` in `details`.

## Public catalog search (extended)
`GET /public/services` — existing endpoint, new price-free filters: `country` (ISO-2; matches country or coverage), `availability` (`available|limited`), `min_weekly_capacity`, `verified` (`true` = verified role qualification), `max_sla_hours`, `resolution`, `fps`, `format`, `device`, `mounting`, `tool`, `activity_domain`, `skill` (verified skills only). Unknown parameters, any parameter containing price/rate/fee/budget/cost/commission/compensation/currency/pay/sort, and commercial search values return **422**. Response schema unchanged.

## Vendor discovery
| Method | Path | Permission | Notes |
|---|---|---|---|
| GET | `/vendor/projects/{project_id}/discovery?role=&limit=` | `vendor.discovery.read` on project org | Published project + valid KYB required. Returns `policy_version`, `evaluated`, `eligible`, `excluded_reasons` (counts by reason code only), ranked `items` with score, component breakdown and specification results. Audited (`discovery.candidates_viewed`). |
| GET | `/discovery/ranking-policy` | authenticated | Active immutable ranking policy (weights, fairness, excluded signals). |

## Shortlist and screening (Vendor)
| Method | Path | Permission | Notes |
|---|---|---|---|
| POST | `/vendor/projects/{project_id}/shortlist` | `vendor.shortlist.manage` | `{listing_id, source: discovery|application|invitation|catalog, application_id?, note?}`. Server re-evaluates eligibility; 422 with reasons when ineligible; 409 duplicate. Linked application moves to `shortlisted`. |
| GET | `/vendor/projects/{project_id}/shortlist` | `vendor.shortlist.manage` | Entries with match snapshot and latest screening. |
| POST | `/vendor/shortlist/{entry_id}/decision` | `vendor.shortlist.manage` | `{decision: qualify|not_qualify|remove, reason}`; reason required except qualify. Bounded transitions; revokes a pending screening on remove. |
| POST | `/vendor/shortlist/{entry_id}/screening-invitations` | `vendor.shortlist.manage` | `{questions[1..10], note?, expires_in_days 1..30}`. Only from `shortlisted`; re-checks eligibility; stores the fixed non-binding disclaimer. |

## Freelancer
| Method | Path | Permission | Notes |
|---|---|---|---|
| GET | `/freelancer/screening-invitations` | `freelancer.screening.respond` | Own invitations only. |
| POST | `/freelancer/screening-invitations/{id}/respond` | `freelancer.screening.respond` | `{decision: respond|decline, answers: {"0": "...", ...}}`; exactly one answer per question; commercial text rejected. |
| GET | `/freelancer/conflict-declarations` | `freelancer.conflict.manage` | Own declarations. |
| POST | `/freelancer/conflict-declarations` | `freelancer.conflict.manage` | `{subject_type: organization|project, project_slug, relationship, description?}`; organization = Vendor that owns the public project. |
| POST | `/freelancer/conflict-declarations/{id}/withdraw` | `freelancer.conflict.manage` | |

## Draft recruitment requests (Phase 06 exit)
| Method | Path | Permission | Notes |
|---|---|---|---|
| POST | `/recruitment/requests` | `vendor.recruitment_request.write` | `{project_id, role_id, title, scope_summary, quantity?, quantity_unit?, shortlist_entry_ids[1..50]}`. Entries must match role and be `shortlisted|screening_responded|qualified`; eligibility re-checked. Snapshots published project version, geography and deadline. Always `draft`. |
| GET | `/recruitment/requests?organization_id=` | `vendor.recruitment_request.read` | |
| GET | `/recruitment/requests/{id}` | `vendor.recruitment_request.read` | Includes candidates and scores. |
| POST | `/recruitment/requests/{id}/cancel` | `vendor.recruitment_request.write` | `{reason}`; draft only. |

PRD §17.4 offer endpoints (`/recruitment/offers/*`, `/recruitment/inbox`, `/applications/{id}/withdraw`) are Phase 07 and are not implemented.

## Changed Phase 05 behaviour
`POST /vendor/projects/{id}/invitations` now verifies the invitee's active persona through `discovery_candidate_signals` (RLS previously hid it, so invitations always failed) and rejects invitees with a conflict with the inviting Vendor.
