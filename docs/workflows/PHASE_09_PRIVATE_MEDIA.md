# Phase 09 workflows
1. Freelancer opens a funded Work Order → selects a video → browser computes SHA-256 → session created → resumable TUS upload → complete → version `quarantined`.
2. Worker: `technical_validation` → size/checksum/signature/probe → malware scan → `human_review` (or `rejected` with reason; scanner missing → back to `quarantined`, retried).
3. Data Ops reviews the queue, opens media with a logged reason, grants vendor access when appropriate; accept/rework/reject decisions arrive in Phase 11.
4. Replacement uploads create a new version that re-enters validation.
5. Rejected media is purged after retention; expired/canceled sessions are cleaned.
