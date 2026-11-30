# Phase 09 security review
| Threat | Control |
|---|---|
| Public raw video | Private bucket, no storage RLS policies for browsers, object keys never returned, signed URLs ≤ 15 min and never logged. |
| Upload to someone else's slot / unfunded work | Session RLS + API checks: uploader = Work Order freelancer, funded status; token scoped to one generated object key. |
| Tampered or substituted file | Server-side SHA-256 vs declared, size check, container signature, ffprobe; immutable versions. |
| Malware | clamd scan required before review; unavailable scanner → stays quarantined. |
| Over-broad access | Purpose-bound download authorization, expiring revocable grants (MFA), break-glass with MFA + reason, append-only access log including denials. |
| Privilege escalation via definer function | EXECUTE revoked from PUBLIC/anon/authenticated (CI caught Supabase default privileges). |
| Storage credential exposure | Service-role key server-side only; browsers receive a single-object signed TUS token. |
| Resource abuse | Rate limits on sessions/downloads, ≤10 open sessions, size and duration limits, session TTL, retention purge. |
