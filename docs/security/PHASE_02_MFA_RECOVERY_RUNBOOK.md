# EgvoX — Privileged MFA Factor-Loss Recovery Runbook

Status: documented operational procedure; not a self-service product workflow.

## 1. Normal prevention

- Privileged platform users must enroll at least two independent TOTP factors where supported (for example, separate authenticator devices).
- Store the second factor separately from the primary device. Do not store screenshots of QR secrets or OTP seeds in shared drives, chat, email or ticket attachments.
- Factor enrollment/removal requires recent AAL2 authentication. Never disable MFA globally to recover one account.

## 2. One factor lost, one factor remains

1. The user signs in with the remaining verified factor and reaches AAL2.
2. Re-authenticate immediately before factor changes.
3. Remove only the lost factor using Supabase Auth MFA APIs.
4. Enroll and verify a replacement factor.
5. Confirm the account still has two independent verified factors.
6. Record the support incident ID and factor lifecycle event in the audit trail.

## 3. All factors lost

Supabase Auth does not currently provide native recovery codes. Do not create an undocumented bypass, trust a request from an unauthenticated email alone, or directly modify `auth.mfa_factors` / `auth.sessions` with SQL.

1. Open a support incident using the approved support channel. Capture the affected user ID, incident ID and the reason for recovery; never put passwords, access tokens, refresh tokens, OTP values or TOTP seeds in the ticket.
2. Verify identity through the existing verified email plus an independent, previously registered business/contact channel. For organization-owned accounts, independently verify the authorized representative. Do not accept new contact details supplied only in the recovery request.
3. Require two distinct authorized reviewers: one Trust & Safety reviewer and one Compliance Officer. Both must authenticate with their own privileged AAL2 sessions and re-authenticate immediately before approval. The requester cannot approve their own recovery.
4. Temporarily suspend privileged access while the incident is reviewed. Do not grant a replacement role or bypass AAL2 as a workaround.
5. After both approvals, use the Supabase Auth Admin MFA factor deletion API from a trusted backend/admin environment to remove only the confirmed lost factor(s). Use the supported Auth Admin API, not direct database writes. Reference: https://supabase.com/docs/reference/javascript/auth-admin-mfa-deletefactor
6. Revoke existing sessions using the supported Supabase Auth sign-out/admin session controls. Require a password recovery or credential reset if compromise is suspected.
7. Ask the user to sign in again, enroll and verify two independent TOTP factors, and confirm a fresh AAL2 session.
8. Restore privileged access only after the two reviewers confirm the identity check, factor re-enrollment and audit record. Record reviewer IDs, timestamps, reason, factor IDs and the incident reference; store evidence references, not raw identity documents, in the audit event.

## 4. Security constraints

- Service-role credentials remain backend-only and must never be exposed to the browser or pasted into support tickets.
- Never log authorization headers, JWTs, refresh tokens, OTPs, recovery links or TOTP secrets.
- Never approve recovery based solely on possession of the account email inbox.
- Never remove all factors for a privileged account without dual control and an auditable incident.
- If identity cannot be established independently, deny recovery and preserve the account's privileged restrictions.

## 5. Implementation boundary

This runbook defines the safe manual response when all factors are lost. Automated recovery request intake, dual-approval state machine and automated factor reset are not implemented in Phase 02 and remain an operational/product gap. The normal two-factor enrollment and server-side AAL2 enforcement remain mandatory.
