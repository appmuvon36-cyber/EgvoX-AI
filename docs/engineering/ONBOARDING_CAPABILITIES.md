# Onboarding capabilities, full country list and activity taxonomy

Date: 2026-12-02. Scope: a fix to the identity onboarding (Phase 02/19) and enterprise intake (Phase 03/14) forms already in
production. No new domain was added.

## Production defect fixed
- `POST /api/v1/onboarding/freelancer` returned 500 on egvox.com (`/onboarding/freelancer` and `/id/onboarding/freelancer`).
  - Cause 1: `egvox_api` had no `UPDATE` privilege on `profiles.onboarding_completed_at`. Migration
    `20261213000100_onboarding_capabilities_taxonomy.sql` grants that single column.
  - Cause 2: untyped asyncpg parameters inside `jsonb_build_object` raised `IndeterminateDatatypeError` in the audit
    insert. Parameters are now cast in identity, organizations and vendor routers.
  - `test_phase20_security.py::test_jsonb_build_object_parameters_are_typed` guards this bug class.

## Countries
- All 249 ISO 3166-1 alpha-2 codes are accepted.
  - Backend: `backend/shared/countries.py`.
  - Web: `lib/countries.ts`. Names are localized EN/ID through `Intl.DisplayNames` and rendered client-side only, so
    hydration cannot mismatch.
- Forms using the searchable `CountrySelect` (`apps/web/shared/OnboardingFields.tsx`):
  - Freelancer onboarding.
  - Vendor and enterprise organization onboarding.
  - Enterprise partnership inquiry (`/enterprise/partnership`).
  - Corporate landing inquiry.
- Enterprise inquiries now send ISO codes, not free-text names. The API rejects non-ISO values with 422.
- Country rules (onboarding open/closed, address format, registration label) still come from the Phase 19 country
  configuration. Countries without their own row use the `ZZ` default.

## Activity taxonomy
- `capture_taxonomy_nodes` gained 17 level-1 domains and about 126 level-2 activities, each with EN and ID labels.
  - Coverage is modelled on the activity scopes of public egocentric and robot-learning datasets and data vendors:
    household, cooking, manufacturing, warehouse and logistics, retail, agriculture, construction, automotive, lab work,
    crafts, sports, mobility, office, and others.
  - Sensitive domains are stored **inactive** and are not offered: personal care, clinical healthcare, and caregiving
    for children and the elderly. Activating them needs a policy decision.
- Public endpoint: `GET /api/v1/global/activity-taxonomy`, which returns active domains with their children. It is on
  the BFF public allow-list.

## Freelancer capability profile
- The new table `freelancer_onboarding_profiles` holds one row per user.
  - RLS: users read and write their own row; `verification.review` holders may read.
  - A definer guard checks that activity slugs are active and that languages are ISO 639 codes.
  - Each jsonb column is limited to 8 KB.
- The profile is sent as `capabilities` on `POST /onboarding/freelancer`. Two further endpoints read and update it:
  `GET /me/onboarding-profile` and `PUT /me/onboarding-profile`.
- Sections shown per persona:
  - **Contributor:** device types (smartphone, action camera, smart glasses, 360°, depth, stereo, headset, data glove,
    and more), smartphone platform, device models, mounts, maximum resolution and fps, capture features (IMU, gaze,
    depth, hand tracking, and more), and environments.
  - **Annotator:** annotation types (bbox through RLHF), tools, and years of experience.
  - **QA:** review types and years of experience.
  - **Common to all:** activities, languages, and weekly hours.
- Option values are validated by `backend/shared/onboarding_options.py`. Labels live in `lib/onboarding-options.ts`.
  `backend/tests/test_onboarding_options_sync.py` keeps the two files identical.

## Enterprise inquiry specification
- `enterprise_inquiries.specification` (jsonb, at most 8 KB) holds:
  - use cases (robot manipulation, humanoid, AMR, AR/VR, smart glasses, and more)
  - required activities
  - modalities
  - capture devices
  - annotation types
  - delivery formats (MP4+JSONL/COCO, rosbag, LeRobot, RLDS, WebDataset, HDF5)
  - target countries
- The domain category is chosen from the active taxonomy.

## Mobile
- The Expo app has no onboarding or inquiry forms; onboarding stays in the Web PWA. Mobile needs no change.

## Evidence (local, 2026-12-02)

| Check | Result |
|---|---|
| pytest | 265 passed |
| ruff F | clean |
| pgTAP | 28 files, 587 tests, including `onboarding_capabilities_taxonomy.test.sql` (12) |
| `validate_migration.py` | passed |
| e2e | 551/551, including R21 onboarding, taxonomy and ISO checks |
| tsc and eslint | clean |
| `next build` | passed |

- Local production-build render check (local API) on `/enterprise/partnership` and `/id/enterprise/partnership`: 249 countries, 23 domains, 0
  page errors.

## Follow-up 2026-12-02: profile view/edit, reviewer view, marketplace search
- Workspace → Capability management shows the onboarding capability profile (`CapabilityProfileEditor`,
  `GET/PUT /me/onboarding-profile`) with view and edit modes.
- Verification/moderation queue: profile items include `review_details.onboarding_capabilities`, rendered by
  `CapabilitySummary`. Migration `20261214000100` lets freelancer moderators (`freelancer.moderation.read`, privileged
  AAL2 + TOTP session) read the profile; pgTAP `capability_profile_moderator_read.test.sql`.
- Freelancer catalog filters: country, activity (taxonomy slug, matched against slug/EN/ID labels of the domain and its
  sub-activities), device, mounting, annotation tool, availability, resolution, FPS, verified. Project catalog filters:
  text search (title/summary/description/category/subcategory), country (organization or project geography), activity
  category (case-insensitive) and open applications only. Expo catalog has country and activity filters.
- Local e2e: 7 new `S22` checks (558/558 total).
