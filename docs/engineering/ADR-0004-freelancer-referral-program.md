# ADR-0004: Freelancer referral program (Atlas Capture milestone model)

- Status: Accepted (owner request, 2026-12-04)
- Scope: product revision on top of Master PRD v1.3. The PRD has no referral or affiliate section. The project owner asked
  for a referral program that adopts the Atlas Capture mechanism and shows it on the freelancer dashboard. This ADR records
  that revision, as AGENTS.md §1 and §11 require.

## Research (sources read 2026-12-04)

- Atlas Capture official site, "Atlas Capture has a new look" (atlascapture.io/blog/new-look, 6 Oct 2026). Its section
  "Bring a friend. You both get paid." says: share your referral code. As the friend's **approved hours** add up, **you
  each** earn a bonus at three milestones: 1 approved hour → $10 each, 20 → $50 each, 50 → $100 each. The milestones apply to
  friends who sign up from 11 October. Existing referral codes stay the same.
- The same page: approved hours go into the wallet weekly. Withdrawals unlock at 5 approved hours, with a $10 minimum,
  and ID verification is required before the first payout.
- Atlas Capture contributor terms (atlascapture.io/terms §2.5, §7.2): contributors must not manipulate referral
  information. Atlas may recover amounts attributable to fraud.
- Earlier, superseded Atlas Capture announcements (social posts) described percentage models: 10% of the friend's
  earnings until the friend made $100, later 7.5% / 10% of approved earnings. A site at atlascapture.work advertises
  "$10 for every 5 sign-ups" for affiliates. We could not confirm that site as official. Sign-up bounties also reward
  accounts that never deliver work, so we do not adopt that model.

## Decision

EgvoX adopts the current official Atlas Capture model:

| Item | EgvoX rule |
|---|---|
| Code | Every freelancer gets one personal 8-character code and the link `/register?ref=CODE`. |
| Attribution | The referred freelancer applies the code once, within the program's attribution window, and before any approved work. |
| Commission basis | **Approved video hours** of the referred freelancer: the total duration of media items accepted by independent QA (acceptance records, including dispute adjustments), minus later reversals. Uploads, pending, rework and rejected items do not count. |
| Commission | Fixed bonus per milestone, paid to **both** the referrer and the referred freelancer (each side's amount is set per milestone, so "each" as in Atlas, or one-sided). |
| Payment | Credited to the freelancer's earnings (ledger: platform referral expense → freelancer payable), then withdrawn with the existing payout workflow (verification, payout policy, finance review). |
| Program | Thresholds, amounts, currency region and attribution window are configured by the platform owner (Super Admin, MFA). Nothing is seeded. The admin form offers an "Atlas Capture template" (60 / 1,200 / 3,000 approved minutes; USD 10 / 50 / 100 each side) that the owner must review and activate. IDR amounts are entered by the owner. |
| Versioning | A referral binds to the program active in its region when the code is applied. A new version applies to new referrals only. |
| Abuse controls | No self-referral, one referrer per account, no mutual referrals, same payment region (so the bonus is withdrawable), suspended accounts earn nothing, administrators can stop a referral and void a paid bonus with a compensating ledger entry. |

### Commission calculation

For a referral bound to program P, with referred freelancer F:

```
approved_ms(F) = Σ duration_ms of QA-accepted items of F − Σ duration_ms of reversed items
for each milestone m in P (ordered):
  if approved_ms(F) ≥ m.approved_minutes × 60 000 and not yet awarded:
     referrer  += m.referrer_reward_minor   (ledger, once)
     referred  += m.referee_reward_minor    (ledger, once)
```

With the Atlas template, a friend who reaches 50 approved hours earns the referrer and the friend USD 10 + 50 + 100 =
**USD 160 each**. Evaluation runs on every QA acceptance (database trigger) and is idempotent. If a posting fails, the
failure is recorded instead of blocking QA acceptance, and it is retried when the dashboard is refreshed or by an
administrator.

## Consequences

- The ledger gains the account type `platform_referral_expense`, the kinds `referral_reward` / `referral_reward_reversal`
  and the reference type `referral_reward` (additive change).
- Only video contribution counts toward approved hours, as in Atlas Capture. Annotation-only freelancers can refer
  others, but they do not reach milestones themselves.
- A referrer sees each friend's first name and approved-hour progress, never the friend's earnings.
- The program is inactive until the owner activates one. The dashboard shows an honest "no active program" state.
- Not in scope: multi-level referral, percentage commission, sign-up bounties, and native (Expo) screens. Expo parity is a
  documented follow-up.
- Referral bonuses are platform marketing spend paid to freelancers' earnings. Tax treatment and public program terms
  are owner and legal decisions. EgvoX shows the owner's terms summary and does not invent legal text.

## Revision 1 (owner decision, 2026-12-04): one global USD program

The owner chose to match Atlas Capture exactly, including the currency: one referral program in USD for every
freelancer. Indonesian freelancers earn the same USD 10 / 50 / 100 bonuses (at 1 / 20 / 50 approved hours, each side)
instead of a separate rupiah program.

- Migration `20261220000100_referral_global_usd`: every freelancer belongs to the `international` referral region, and
  programs can only be configured for that region. The "same payment region" rule therefore no longer limits who can
  refer whom.
- Bonuses are credited to the freelancer's USD (`international`) earnings balance. An Indonesian freelancer keeps
  rupiah earnings from work in the `indonesia` balance and withdraws USD referral bonuses through a Stripe payout account
  (Stripe USD payouts are enabled for all countries in the provider capability matrix). Whether Stripe can onboard a
  given country's account is decided by Stripe at onboarding; this was not tested with a real account.
- The owner instructed activation of the program with the Atlas Capture values: milestones 60 / 1,200 / 3,000 approved
  minutes, USD 10 / 50 / 100 to the referrer and to the referred freelancer, and a 30-day window to apply a code after
  sign-up. The owner has not yet provided program terms text, so the terms summary is left empty.

## Revision 2 (owner decision, 2026-12-04): referral terms adopted from Atlas Capture

The owner instructed EgvoX to use the Atlas Capture referral terms, because EgvoX runs the same milestone mechanism with
the same bonus values.

- Sources read 2026-12-04: Atlas Capture "Bring a friend. You both get paid." (atlascapture.io/blog/new-look) and the
  Atlas Capture online contributor terms (atlascapture.io/terms): §2.5 (no manipulation of identity, country, device or
  referral information), §3.3(5) (no referral abuse), §7.1–7.3 (only accepted work is payable; recovery of amounts
  attributable to fraud; verification before payment), §7.5 (contributor responsible for taxes).
- Migration `20261224000200_referral_terms_document` adds the legal document kind `referral_terms` and publishes
  "EgvoX Freelancer Referral Program Terms" version 2026-12-04 for all countries in English and Indonesian, authored by
  the platform owner account. The text adapts those Atlas rules to EgvoX's implementation (one code, one referrer,
  attribution window, approved video hours = QA-accepted duration minus reversals, bonus to both sides, payout workflow
  with verification, fraud voiding with compensating ledger entries, program versioning). It does not copy Atlas's
  document verbatim and does not write bonus amounts or milestones into the text: those are the active program's values
  shown on the dashboard, so the terms cannot drift from the configuration.
- The text is served at `/legal/referral-terms` (EN) and `/id/legal/referral-terms` (ID) and linked from the referral
  card and the register page when a referral code is present. Later versions are published through the Global
  operations console like the other legal documents.
- Not a legal opinion: whether the adapted text is sufficient for each jurisdiction remains an owner and legal decision.
