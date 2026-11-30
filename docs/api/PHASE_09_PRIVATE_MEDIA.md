# Phase 09 API — private media (`/api/v1`)
| Method & path | Authorization | Notes |
|---|---|---|
| GET `/media/config` | authenticated | storage/scanner configured, limits, allowed MIME types |
| POST `/work-orders/{id}/media/upload-sessions` † | `media.upload`, Work Order freelancer, funded | `{filename, mime_type, size_bytes, sha256, title?, media_file_id?}` → `{id, expires_at, upload:{protocol:'tus', endpoint, headers:{x-signature[, apikey]}, chunk_size, metadata}}` |
| POST `/media/upload-sessions/{id}/complete` | uploader | verifies stored size, registers quarantined version, enqueues validation; idempotent |
| POST `/media/upload-sessions/{id}/cancel` | uploader | |
| GET `/work-orders/{id}/media` | Work Order party (RLS) | files, versions (no object keys), own open sessions |
| GET `/media/files/{id}` | party/reviewer | versions + validation results |
| POST `/media/versions/{id}/download-url` | see audit §1 | `{purpose, reason?}` → `{url, expires_in}`; denials 403 `MEDIA_ACCESS_DENIED` and logged |
| GET `/admin/media/queue?status=` | `media.review` | |
| POST `/admin/media/versions/{id}/grants` | `media.admin` + recent MFA | `{grantee_user_id, purpose, reason, expires_in_hours≤720}` |
| POST `/admin/media/grants/{id}/revoke` | `media.admin` | |
| GET `/admin/media/versions/{id}/access-log` | `media.admin` | |
| POST `/admin/media/versions/{id}/retention` | `media.admin` + recent MFA | |
| POST `/admin/media/versions/{id}/revalidate` | `media.admin` | quarantined only |
† requires `Idempotency-Key`.
