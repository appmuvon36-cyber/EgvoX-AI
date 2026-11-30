# Phase 08 workflows
1. **Vendor top-up**: `/billing` (or `/id/billing`) → amount → hosted Stripe Checkout / Midtrans Snap → return shows "awaiting provider confirmation" → webhook settles → available balance + invoice.
2. **Binding offer**: send requires available ≥ recruiter total → reservation; reject/withdraw/expiry releases; both parties confirm the agreement → commitment → Work Order `funding_confirmed`.
3. **Change Request increase**: delta reserved and committed; insufficient funds → fail closed.
4. **Refund**: settled, unreserved funds only → provider refund → webhook succeeds (posting) or fails (compensation).
5. **Freelancer payout setup**: International → Stripe Connect onboarding; Indonesia → Midtrans Iris beneficiary. Payout requests open only after Phase 11 acceptance credits payable funds.
6. **Fee disclosure**: recruiter pays gross; freelancer bears service, admin and transaction fees and withholding, itemized on every offer version.
7. **Finance admin**: publish USD/IDR fee policies (MFA), review per-region overview, run reconciliation.
