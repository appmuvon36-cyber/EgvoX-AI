# Phase 19 — Internationalization & Global Operations

Canonical scope: Master PRD v1.3, roadmap "Phase 19 — Internationalization & Global Operations" and §13 (languages,
localization, currency).

> Deliver: English and Bahasa Indonesia complete · Locale/timezone/currency · Country-specific onboarding · Regional legal
> configuration · Provider/payment country capability matrix · International delivery rules.
> Exit: supported country/locale configurations work without changing core business logic.

Status: **engineering complete in the repository; hosted migration `20261212000100` and deploy need owner release
authorization.** No real-user, live-payment or production test was run (AGENTS.md §9).

## 1. Design

Country, locale, legal, provider and delivery behavior is **configuration in the existing Supabase PostgreSQL**. FastAPI
reads it through `backend/domains/global_ops/rules.py`, and the database enforces the same rules with triggers. Before this
phase the rules were hard-coded (`region_for_country()` returned Indonesia for `ID` and international for every other
country; top-up limits were Python constants; `user_preferences.locale` and `public_content.locale` were `check (locale in
('id','en'))`; the organization terms version was a fixed string).

| Table | Purpose | Enforcement |
|---|---|---|
| `supported_locales` | Languages: direction (LTR/RTL), fallback, active/inactive, translation status | FK from `user_preferences.locale` and `public_content.locale`; preference trigger accepts active locales only; English cannot be deactivated |
| `country_configurations` | Onboarding open/closed, billing region, default locale and timezone, address format, registration identifier label and pattern. Row `ZZ` = every other country | Organization insert refused when onboarding is closed; billing profile region must equal the configured region (replaces `billing_profiles_check`); API validates address and registration identifier |
| `provider_country_capabilities` | Which provider may `collect` (top-ups) or `payout`, per country and currency, with limits in minor units. Country row first, then `ZZ`; no row = not offered | `payment_orders` trigger (top-ups) and `payout_accounts` trigger; API pre-checks with localized messages |
| `country_legal_documents` | Versioned, localized legal documents per country: draft → published → retired; one published version per kind/country/locale | Published text immutable; once organization terms are published for a country (or `ZZ`), new organizations must accept a published version (trigger + API) |
| `international_delivery_rules` | Destination rule per country: `allowed`, `basis_required`, `blocked` (`ZZ` default, cannot be `blocked`) | `delivery_grants` trigger checks the grantee's profile country and receiving organization countries; records `destination_countries` and `transfer_basis` immutably |
| `project_listings.timezone`, `official_projects.timezone` | Project timezone (IANA), optional; dates stay UTC | Trigger validates against `pg_timezone_names`; Pydantic validates names |

All five tables have RLS; reads go to the backend roles, writes require `platform.global.manage` (Super Admin, recent MFA
through `has_permission`). Every insert/update writes an `audit_events` row (`global.<table>.<op>`) with before/after values
(legal body text excluded). Configuration rows are never deleted (trigger), only disabled or retired.

### Seeded values = previous behavior

`ZZ` → international (Stripe, USD, English, UTC); `ID` → Indonesia (Midtrans, IDR, Bahasa Indonesia, Asia/Jakarta, NIB/NPWP
label, 5-digit postal code). Collection limits copy the old constants (USD 10.00–1,000,000.00; IDR 50,000–1,000,000,000).
Payout rows keep the previous availability (Stripe and Midtrans Iris for every country). Delivery: `ZZ` allowed. **No legal
text is seeded** — documents are written and approved by the owner's legal team and published from the console. Until
organization terms are published, onboarding keeps accepting the pre-Phase 19 version `2026-11-26`.

### Not in scope / unchanged

- No currency conversion exists, so no FX data is stored: Work Order currency is agreed and never converted (§13.3 "if
  conversion is used" — not used). Original currency stays on every money record.
- A region still binds one provider and currency (`payment_regions`), because adding a region means integrating a new payment
  provider — that is code by nature, not configuration.
- Tax rules (`regional_tax_rules`) remain out of scope (not a Phase 19 deliverable).
- Required verification documents per country are not configurable yet (documented gap; verification case types unchanged).

## 2. API (FastAPI `/api/v1`)

Public: `GET /global/locales`, `GET /global/countries`, `GET /global/countries/{cc}` (effective config, `uses_default`),
`GET /global/legal/{kind}?country=&locale=` (published document or honest 404).

Super Admin: `GET /admin/global/configuration`, `PUT /admin/global/locales/{code}`, `PUT /admin/global/countries/{cc}`,
`PUT /admin/global/provider-capabilities`, `PUT /admin/global/delivery-rules/{cc}`, `POST /admin/global/legal-documents`,
`GET|PATCH /admin/global/legal-documents/{id}`, `POST /admin/global/legal-documents/{id}/{publish|retire}`.

Integrated into existing domains: organization onboarding (country open, registration pattern, structured address, current
terms version), freelancer onboarding (country open, preference defaults from the country), `PATCH /me` (active locales
only, country defaults for new preference rows, country code upper-cased), payments (region from configuration, top-up
limits and availability from the matrix, payout onboarding checks, `GET /payments/regions` and billing profile expose the
configured limits), contracts and enterprise invoices (region from configuration), dataset and enterprise download grants
(`transfer_basis`), vendor project and Official Project timezone, organization invitation email in the organization
country's language and timezone (`/id` link for Indonesian).

Localization: `shared/i18n.py` now keeps translation catalogues per locale (`CATALOGUES`); `Accept-Language` picks the first
language that has a catalogue, English otherwise. Adding a language = a catalogue file + an `supported_locales` row; request
handling and business logic do not change. All new API and database guard messages have Indonesian translations.

## 3. Clients

- Web PWA (existing visual language): onboarding forms use a configured-country picker plus "another country (ISO code)",
  country address fields and labels, the country registration identifier label, a closed-onboarding notice, and the published
  terms (title, version, full text) when present; account profile offers active languages and IANA timezone suggestions;
  Super Admin → Configuration adds the **Global operations** console (languages, countries, provider capability matrix,
  delivery rules, legal documents); vendor project editor has a project timezone field; download grant forms accept a
  cross-border transfer basis.
- Expo: dates and times use the profile timezone and language (`formatDate` / `formatDateTime`); onboarding and account
  settings continue to open the Web PWA (unchanged pattern).

## 4. Defects found and fixed while integrating

1. **Organization onboarding could not complete through the API.** `INSERT … RETURNING` on `organizations` was evaluated
   against the SELECT policy before the creator was a member, and the owner-membership INSERT policy read `profiles`, whose
   policy reads `organization_members` → "infinite recursion detected in policy". Fixed: no `RETURNING` (read back after the
   membership exists), and `members_create_owner` uses the SECURITY DEFINER helper `organization_owner_role_valid`, which
   now also requires an active profile (migration section 8). Covered by pgTAP and e2e.
2. **Expo showed no user name**: `/me` returns `{user_id, email, profile}`; the app read `display_name` at the top level.
3. **Vendor project "Edit" loaded an empty form**: the detail endpoint returns `{project, version}`; the form now reads the
   version snapshot.
4. **CI finding on `2ccfb8b`**: on the Supabase stack the API role cannot reference the `auth` schema from an invoker trigger;
   the four configuration guards that stamp `updated_by` from `auth.uid()` now run as SECURITY DEFINER (`9498ad1`).

## 5. Evidence (local, isolated; 2026-12-02)

| Check | Result |
|---|---|
| pgTAP full suite (26 files, incl. `phase19_global_operations` 28 tests) on a fresh database with all 28 migrations | 566/566 pass |
| Backend pytest (incl. `test_phase19_global_operations.py`, updated `test_phase08_payments.py`) | 255 pass |
| `ruff --select F`, `validate_migration.py` | pass (28 files) |
| Local e2e (FastAPI + Postgres, mocked providers): all earlier phases + 32 Phase 19 checks | 545/545 pass |
| Web `tsc --noEmit`, `eslint .` (0 errors, 12 pre-existing `<img>` warnings), `next build` | pass |
| Expo `tsc --noEmit`, `expo export` Android + iOS | pass |
| CI run 46876148932 on `9498ad1` (all 6 jobs, incl. Phase 19 pgTAP on the Supabase CLI stack) | success |

Unverified: rendering of the new forms against the hosted API (no production smoke tests by policy); legal documents
(owner content); behavior with real provider accounts per country.

## 6. Owner actions

- Authorize the hosted release of `20261212000100_phase19_global_operations.sql` and the deploy of the matching commit.
- Have legal author and publish the organization terms (and other documents) per country and language from the console.
- Review the seeded country rows and provider limits; add countries, restrictions or delivery rules as the business requires.
