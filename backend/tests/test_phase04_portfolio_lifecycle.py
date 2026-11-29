from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
MIGRATION = (ROOT / "supabase/migrations/20261129000600_phase04_portfolio_media_rights_workers.sql").read_text()
WORKER = (ROOT / "backend/workers/freelancer_lifecycle.py").read_text()
PORTFOLIO = (ROOT / "backend/domains/freelancer/api/portfolio.py").read_text()
EVIDENCE = (ROOT / "backend/domains/freelancer/api/rights_documents.py").read_text()
VIDEO_API = (ROOT / "backend/domains/freelancer/api/portfolio_media.py").read_text()
CAPABILITIES = (ROOT / "backend/domains/freelancer/api/capabilities.py").read_text()
ADMIN_API = (ROOT / "backend/domains/freelancer/api/lifecycle_admin.py").read_text()
SCHEDULED = (ROOT / "backend/domains/freelancer/api/scheduled_lifecycle.py").read_text()
BFF = (ROOT / "app/api/v1/[...path]/route.ts").read_text()


def test_media_vault_and_durable_queue_are_private_and_rls_protected():
    assert "create table if not exists public.rights_evidence_documents" in MIGRATION
    assert "create table if not exists public.portfolio_lifecycle_jobs" in MIGRATION
    assert "create table if not exists public.portfolio_lifecycle_events" in MIGRATION
    assert "alter table public.rights_evidence_documents enable row level security" in MIGRATION
    assert "alter table public.portfolio_lifecycle_jobs enable row level security" in MIGRATION
    assert "create role egvox_worker nologin" in MIGRATION
    assert "create policy portfolio_jobs_worker_all" in MIGRATION
    assert "create policy portfolio_assets_worker_all" in MIGRATION
    assert "public=false" in MIGRATION
    assert "egvox-freelancer-rights-evidence" in MIGRATION
    assert "portfolio_assets_evidence_document_unique" in MIGRATION


def test_public_portfolio_rls_requires_current_rights_and_ready_derivative():
    assert "media_processing_status='ready'" in MIGRATION
    assert "permission_to_publish_preview=true" in MIGRATION
    assert "d.document_status='approved'" in MIGRATION
    assert "d.expires_at>now()" in MIGRATION
    assert "preview_expires_at>now()" in MIGRATION
    assert "scheduled_takedown_at>now()" in MIGRATION


def test_video_and_evidence_apis_never_return_storage_paths():
    assert '@router.post("/freelancer/portfolio/video"' in VIDEO_API
    assert "quarantine/" in VIDEO_API
    assert "evidence_document_id" in VIDEO_API
    assert "async with db.transaction()" in VIDEO_API
    public_dto = CAPABILITIES.split("class PublicCapabilityDTO", 1)[1].split("\nclass ", 1)[0]
    assert "rights_evidence_reference" not in public_dto
    assert "storage_path" not in public_dto
    assert '@router.post("/freelancer/portfolio/rights-documents"' in EVIDENCE
    assert "Content-Disposition" in EVIDENCE
    assert '"inline" if inline else "attachment"' in EVIDENCE
    assert "Content-Security-Policy" in EVIDENCE
    assert "if row[\"purged_at\"]" in EVIDENCE
    assert "async with db.transaction()" in EVIDENCE
    assert "Cache-Control" in EVIDENCE
    response_start = EVIDENCE.index('return {"id": str(document_id), "evidence_type": evidence_type')
    response_end = EVIDENCE.index("\n", response_start)
    assert "storage_path" not in EVIDENCE[response_start:response_end]


def test_public_preview_is_evidence_gated_and_streams_private_objects():
    assert "join public.rights_evidence_documents" in PORTFOLIO
    assert "a.media_processing_status='ready'" in PORTFOLIO
    assert "a.permission_to_publish_preview" in PORTFOLIO
    assert "d.document_status='approved'" in PORTFOLIO
    assert "StreamingResponse" in PORTFOLIO
    assert "request.headers.get(\"range\")" in PORTFOLIO
    assert "upstream.aiter_bytes()" in PORTFOLIO
    assert "preview|thumbnail" in BFF
    assert "new NextResponse(upstream.body" in BFF


def test_lifecycle_workers_have_lock_retry_expiry_and_manual_controls():
    assert "for update skip locked" in WORKER.lower()
    assert "lease_expires_at<now()" in WORKER
    assert "on conflict(idempotency_key) do nothing" in WORKER
    assert "storage_reconcile" in WORKER
    assert "list_objects" in WORKER
    assert "orphan_portfolio_object_count" in WORKER
    assert "legal_hold" in WORKER
    assert "retention_until" in WORKER
    assert "dead_letter" in WORKER
    assert "async def retry_lifecycle_job" in ADMIN_API
    assert "async def set_portfolio_legal_hold" in ADMIN_API
    assert "async def set_evidence_legal_hold" in ADMIN_API
    assert ADMIN_API.count("async with db.transaction()") >= 3
    assert "async with db.transaction()" in ADMIN_API
    assert "on conflict(idempotency_key) do nothing" in ADMIN_API
    assert "async with db.transaction()" in PORTFOLIO
    assert "on conflict(idempotency_key) do nothing" in PORTFOLIO
    assert "async with db.transaction()" in SCHEDULED
    assert "scheduled-takedown" in (ROOT / "backend/domains/freelancer/api/scheduled_lifecycle.py").read_text()
