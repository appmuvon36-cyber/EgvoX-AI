import inspect
from datetime import datetime, timedelta, timezone
from io import BytesIO
from pathlib import Path

import pytest
from fastapi import HTTPException
from PIL import Image
from pydantic import ValidationError

import importlib
from types import SimpleNamespace
from uuid import UUID

from domains.freelancer.api.common import (
    ListingInput, ListingPatch, ModerationInput, ProfileInput, RightsInput, RoleInput,
    _assert_moderation_transition, _contains_commercial_text, _public_role_details,
)
from domains.freelancer.api.profiles import get_profile
from domains.freelancer.api.capabilities import PublicCapabilityDTO, patch_listing
from domains.freelancer.api.portfolio import _sanitize_image, revoke_portfolio
from domains.freelancer.api.moderation import moderate
from domains.freelancer.api.router import router
from domains.freelancer.api.profiles import router as profiles_router
from domains.freelancer.api.capabilities import router as capabilities_router
from domains.freelancer.api.portfolio import router as portfolio_router
from domains.freelancer.api.moderation import router as moderation_router
from shared.security import public_rate_limit

ROOT = Path(__file__).resolve().parents[2]
MIGRATION = (ROOT / "supabase/migrations/20261129000500_phase04_freelancer_network.sql").read_text()
PROXY = (ROOT / "app/api/v1/[...path]/route.ts").read_text()
ADMIN = (ROOT / "apps/admin/super-admin/FreelancerModerationView.tsx").read_text()


def valid_profile(**overrides):
    data = dict(
        public_handle="farhan-capabilities", headline="Egocentric video capture specialist",
        biography="Experienced field contributor with multi-device capture capability.",
        experience_years=5, country_code="ID", city="Bogor", coverage=["West Java"],
        capacity_units=20, capacity_period="week", availability_status="available",
        sla_response_hours=48, service_scope="Capture and prepare consented egocentric video samples.",
        exclusions="No raw media redistribution.",
        roles=[RoleInput(role_id="freelancer_contributor", role_details={
            "activity_domains":["retail","mobility"], "capture_perspective":"egocentric",
            "devices":["GoPro"], "mounting":["chest"], "resolutions":["1080p"],
            "fps":["30"], "formats":["mp4"], "audio_capability":"optional"
        })],
    )
    data.update(overrides)
    return ProfileInput(**data)


def valid_listing(**overrides):
    data = dict(
        slug="egocentric-retail-capture", role_id="freelancer_contributor",
        title="Egocentric retail capture", summary="Retail activity capture with supported devices.",
        description="I capture consented first-person retail activity samples using supported devices.",
        capability_tags=["retail","egocentric"], equipment_tools=["GoPro","Chest mount"],
        qualifications=["Field capture experience"], technical_details={"resolutions":["1080p"],"fps":["30"]},
        skill_ids=[], capacity_units=20, capacity_period="week", availability_status="available",
        sla_response_hours=48, service_scope="Capture and prepare consented video samples.",
        exclusions="No raw media redistribution.",
    )
    data.update(overrides)
    return ListingInput(**data)


def test_profile_supports_multiple_personas_and_qa_conflict_declaration():
    p = valid_profile(roles=[
        RoleInput(role_id="freelancer_contributor", role_details={"devices":["GoPro"]}),
        RoleInput(role_id="freelancer_annotator", role_details={"specializations":["bounding_boxes"]}),
        RoleInput(role_id="freelancer_qa_specialist", role_details={"conflict_declaration":"I disclose any conflict before review."}),
    ])
    assert len(p.roles) == 3
    with pytest.raises(ValidationError):
        valid_profile(roles=[RoleInput(role_id="freelancer_qa_specialist", role_details={"qa_capabilities":["annotation"]})])


WORKSPACE = (ROOT / "apps/web/workspace/FreelancerCapabilityManagementView.tsx").read_text()


def test_annotator_workspace_default_uses_supported_role_profile_fields():
    assert "verified_qualifications:[]" not in WORKSPACE
    RoleInput(role_id="freelancer_annotator", role_details={
        "specializations": [], "domain_knowledge": [], "tools": [],
        "schemas": [], "formats": [], "sample_output_anonymized": False,
    })


def test_role_profile_rejects_unrecognized_or_commercial_fields():
    with pytest.raises(ValidationError):
        RoleInput(role_id="freelancer_contributor", role_details={"hourly_rate":10})
    with pytest.raises(ValidationError):
        valid_profile(roles=[RoleInput(role_id="freelancer_contributor", role_details={"devices":["$20 camera"]})])


def test_listing_contract_rejects_commercial_fields_and_price_text():
    valid_listing()
    with pytest.raises(ValidationError):
        ListingInput.model_validate({**valid_listing().model_dump(), "public_price": 20})
    with pytest.raises(ValidationError):
        valid_listing(summary="My hourly rate is 20 USD.")
    with pytest.raises(ValidationError):
        ListingPatch.model_validate({"price_range":"100-200"})


def test_public_projection_only_exposes_role_allowlisted_fields():
    details = _public_role_details("freelancer_qa_specialist", {
        "qa_capabilities":["privacy review","dataset package"], "conflict_declaration":"private",
        "private_notes":"do not expose", "hourly_rate":"USD 20",
    })
    assert details == {"qa_capabilities":["privacy review","dataset package"]}
    assert _contains_commercial_text({"nested":[{"unit_rate":10}]})
    assert not _contains_commercial_text({"equipment":["GoPro","Chest mount"]})


def test_rights_manifest_requires_explicit_consent_and_future_expiry():
    RightsInput(listing_id="11111111-1111-4111-8111-111111111111", evidence_document_id="22222222-2222-4222-8222-222222222222",
        ownership_basis="created_by_uploader", ownership_confirmed=True, consent_confirmed=True, permission_to_publish_preview=True,
        license_identifier="portfolio-original", permitted_purpose=["public_portfolio_preview"],
        rights_evidence_reference="rights-record-001",
        consent_expires_at=datetime.now(timezone.utc)+timedelta(days=30))
    with pytest.raises(ValidationError):
        RightsInput(listing_id="11111111-1111-4111-8111-111111111111", evidence_document_id="22222222-2222-4222-8222-222222222222",
            ownership_basis="created_by_uploader", ownership_confirmed=True, consent_confirmed=False, permission_to_publish_preview=True,
            license_identifier="portfolio-original", permitted_purpose=["public_portfolio_preview"],
            rights_evidence_reference="rights-record-001")
    with pytest.raises(ValidationError):
        RightsInput(listing_id="11111111-1111-4111-8111-111111111111", evidence_document_id="22222222-2222-4222-8222-222222222222",
            ownership_basis="licensed", ownership_confirmed=True, consent_confirmed=True, permission_to_publish_preview=True,
            license_identifier="license-001", permitted_purpose=["public_portfolio_preview"],
            rights_evidence_reference="rights-record-001",
            consent_expires_at=datetime.now(timezone.utc)-timedelta(days=1))


def test_portfolio_image_upload_reencodes_and_watermark_preview():
    source = BytesIO()
    Image.new("RGB",(40,30),(20,120,130)).save(source,format="JPEG")
    original,preview = _sanitize_image(source.getvalue(),"image/jpeg")
    assert original[:4] == b"RIFF" and original[8:12] == b"WEBP"
    assert preview[:4] == b"RIFF" and preview[8:12] == b"WEBP"
    with pytest.raises(HTTPException) as bad_mime:
        _sanitize_image(b"<svg/>","image/svg+xml")
    assert bad_mime.value.status_code == 415
    with pytest.raises(HTTPException) as oversized:
        _sanitize_image(b"x"*(8*1024*1024+1),"image/jpeg")
    assert oversized.value.status_code == 413


def test_moderation_state_machine_blocks_skipping_and_reopening_terminal_states():
    _assert_moderation_transition("listing","submitted","start_review")
    _assert_moderation_transition("listing","under_review","approve")
    _assert_moderation_transition("listing","approved","publish")
    _assert_moderation_transition("portfolio","pending","start_review")
    with pytest.raises(HTTPException) as skip:
        _assert_moderation_transition("listing","submitted","publish")
    assert skip.value.status_code == 409
    with pytest.raises(HTTPException) as terminal:
        _assert_moderation_transition("profile","archived","restore")
    assert terminal.value.status_code == 409


def test_moderation_reason_is_mandatory_for_adverse_decisions():
    ModerationInput(decision="approve")
    with pytest.raises(ValidationError):
        ModerationInput(decision="reject")
    with pytest.raises(ValidationError):
        ModerationInput(decision="takedown",reason="  ")


def test_phase04_router_exposes_owner_public_and_moderation_contracts():
    routes = {
        route.path
        for module in (profiles_router, capabilities_router, portfolio_router, moderation_router)
        for route in module.routes
    }
    assert "/freelancer/profile" in routes
    assert "/freelancer/skills" in routes
    assert "/freelancer/services/{listing_id}" in routes
    assert "/freelancer/portfolio/{asset_id}" in routes
    assert "/public/services" in routes
    assert "/public/services/{slug}" in routes
    assert "/public/freelancers/portfolio/{asset_id}/preview" in routes
    assert "/admin/freelancer/moderation" in routes
    assert "/admin/freelancer/profiles/{user_id}/roles/{role_id}/qualification" in routes
    assert "/admin/freelancer/portfolio/{asset_id}/retry-purge" in routes


def test_phase04_migration_enforces_rls_private_storage_and_no_public_commercial_columns():
    sql = MIGRATION.lower()
    for table in ("freelancer_profiles","freelancer_profile_roles","freelancer_skills",
                  "service_listings","service_listing_skills","portfolio_assets","freelancer_moderation_events"):
        assert f"alter table public.{table} enable row level security" in sql
    assert "values('egvox-freelancer-portfolio','egvox-freelancer-portfolio',false" in sql
    assert "redistribution_rights boolean not null default false check (redistribution_rights=false)" in sql
    assert "ai_training_allowed boolean not null default false check (ai_training_allowed=false)" in sql
    assert "storage_purge_pending boolean not null default false" in sql
    assert "portfolio_listing_owner_fk" in sql
    assert "service_listing_persona_fk" in sql
    assert "freelancer.moderation.decide" in sql
    assert "public/service_listings" not in sql
    listing_sql=sql.split("create table if not exists public.service_listings",1)[1].split("create index",1)[0]
    for forbidden in ("hourly_rate","unit_rate","price_range","public_price"):
        assert forbidden not in listing_sql
    assert "'start_review'" in sql and "'profile.updated'" in sql


def test_public_dto_drops_unlisted_private_and_commercial_fields():
    data = dict(id="11111111-1111-4111-8111-111111111111",slug="sample-capability",
        role_id="freelancer_contributor",title="Sample capture",summary="A safe public summary.",
        description="A public description of the capture capability.",capability_tags=["retail"],
        equipment_tools=["GoPro"],qualifications=["Field capture"],qualification_status="verified",
        technical_details={"devices":["GoPro"],"private_notes":"secret"},
        capacity_units=10,capacity_period="week",availability_status="available",
        sla_response_hours=48,service_scope="Capture permitted samples.",exclusions="No raw redistribution.",
        published_at=datetime.now(timezone.utc),public_handle="sample-freelancer",headline="Capture specialist",
        biography="A public profile biography.",experience_years=3,country_code="ID",city="Bogor",
        coverage=["West Java"],private_email="hidden@example.com",hourly_rate=10)
    data["technical_details"] = _public_role_details("freelancer_contributor",data["technical_details"])
    dto = PublicCapabilityDTO.model_validate(data)
    output = dto.model_dump()
    assert "private_email" not in output and "hourly_rate" not in output
    assert output["technical_details"] == {"devices":["GoPro"]}


def test_public_catalog_uses_hmac_ip_rate_limits_without_storing_raw_addresses():
    source=inspect.getsource(public_rate_limit)
    assert "hmac.new" in source
    assert "public_inquiry_rate_limits" in source
    assert "client_ip" in source
    assert "Retry-After" in source
    assert "x-forwarded-for" not in source.lower()


def test_phase04_public_preview_bff_is_explicitly_allowlisted():
    assert r"public\/freelancers\/portfolio" in PROXY
    assert "preview$" in PROXY
    assert "cache-control" in PROXY.lower()
    assert "Authentication required" in PROXY
    assert "validCsrf" in PROXY


def test_super_admin_moderation_ui_has_profile_listing_and_portfolio_decisions():
    for action in ("start_review","approve","publish","request_revision","reject","suspend","restore","takedown"):
        assert action in ADMIN


class _AuthorizationDB:
    def __init__(self, fetchrow_result=None, fetch_results=None):
        self.fetchrow_result = fetchrow_result
        self.fetch_results = fetch_results or []
        self.calls = []

    async def fetchrow(self, query, *args):
        self.calls.append(("fetchrow", query, args))
        return self.fetchrow_result

    async def fetch(self, query, *args):
        self.calls.append(("fetch", query, args))
        return self.fetch_results

    async def execute(self, query, *args):
        self.calls.append(("execute", query, args))
        return "UPDATE 1"


def _test_actor():
    from shared.security import Actor
    return Actor(
        user_id="11111111-1111-4111-8111-111111111111",
        email="freelancer@example.test",
        aal="aal1",
        claims={"sub":"11111111-1111-4111-8111-111111111111"},
    )


@pytest.mark.asyncio
async def test_profile_read_is_scoped_to_authenticated_freelancer(monkeypatch):
    async def allow_permission(*args, **kwargs):
        return None

    api = importlib.import_module("domains.freelancer.api.profiles")
    monkeypatch.setattr(api, "require_permission", allow_permission)
    db = _AuthorizationDB(fetchrow_result=None)
    result = await get_profile(actor=_test_actor(), db=db)
    assert result["profile"] is None
    assert db.calls[0][0] == "fetchrow"
    assert "where user_id=$1::uuid" in db.calls[0][1]
    assert db.calls[0][2] == (_test_actor().user_id,)


@pytest.mark.asyncio
async def test_listing_patch_cannot_access_another_freelancers_resource(monkeypatch):
    async def allow_permission(*args, **kwargs):
        return None

    api = importlib.import_module("domains.freelancer.api.capabilities")
    monkeypatch.setattr(api, "require_permission", allow_permission)
    db = _AuthorizationDB(fetchrow_result=None)
    with pytest.raises(HTTPException) as exc:
        await patch_listing(
            UUID("22222222-2222-4222-8222-222222222222"),
            ListingPatch(title="Updated capability"),
            actor=_test_actor(),
            db=db,
        )
    assert exc.value.status_code == 404
    assert "freelancer_user_id=$2::uuid" in db.calls[0][1]
    assert not any(call[0] == "execute" for call in db.calls)


@pytest.mark.asyncio
async def test_portfolio_revoke_cannot_access_another_freelancers_asset(monkeypatch):
    async def allow_permission(*args, **kwargs):
        return None

    api = importlib.import_module("domains.freelancer.api.portfolio")
    monkeypatch.setattr(api, "require_permission", allow_permission)
    db = _AuthorizationDB(fetchrow_result=None)
    with pytest.raises(HTTPException) as exc:
        await revoke_portfolio(
            UUID("33333333-3333-4333-8333-333333333333"),
            actor=_test_actor(),
            db=db,
        )
    assert exc.value.status_code == 404
    assert "freelancer_user_id=$2::uuid" in db.calls[0][1]
    assert not any(call[0] == "execute" for call in db.calls)


@pytest.mark.asyncio
async def test_moderation_decision_requires_backend_permission(monkeypatch):
    async def deny_permission(*args, **kwargs):
        raise HTTPException(403, "Insufficient permission")

    api = importlib.import_module("domains.freelancer.api.moderation")
    monkeypatch.setattr(api, "require_permission", deny_permission)
    db = _AuthorizationDB()
    with pytest.raises(HTTPException) as exc:
        await moderate(
            "listing",
            UUID("44444444-4444-4444-8444-444444444444"),
            ModerationInput(decision="approve"),
            actor=_test_actor(),
            db=db,
        )
    assert exc.value.status_code == 403
    assert db.calls == []


@pytest.mark.asyncio
async def test_public_rate_limit_cleanup_uses_connection_while_acquired(monkeypatch):
    security = importlib.import_module("shared.security")

    class _Transaction:
        async def __aenter__(self):
            return self

        async def __aexit__(self, exc_type, exc, tb):
            return False

    class _Connection:
        def __init__(self, pool):
            self.pool = pool
            self.executions = []

        def transaction(self):
            return _Transaction()

        async def execute(self, query, *args):
            assert self.pool.acquired is True
            self.executions.append(("execute", query, args))

        async def fetchval(self, query, *args):
            assert self.pool.acquired is True
            self.executions.append(("fetchval", query, args))
            return True

    class _Acquire:
        def __init__(self, pool):
            self.pool = pool

        async def __aenter__(self):
            self.pool.acquired = True
            return self.pool.connection

        async def __aexit__(self, exc_type, exc, tb):
            self.pool.acquired = False
            return False

    class _Pool:
        def __init__(self):
            self.acquired = False
            self.connection = _Connection(self)

        def acquire(self):
            return _Acquire(self)

    pool = _Pool()
    monkeypatch.setattr(
        security, "settings", SimpleNamespace(inquiry_rate_limit_secret="x" * 32)
    )
    monkeypatch.setattr(security.time, "time", lambda: 300)
    request = SimpleNamespace(
        app=SimpleNamespace(state=SimpleNamespace(pool=pool)),
        client=SimpleNamespace(host="203.0.113.10"),
        state=SimpleNamespace(request_id="phase04-test"),
    )

    await security.public_rate_limit("freelancer.public_catalog", 120, 60)(request)

    assert pool.acquired is False
    assert len(pool.connection.executions) == 4
    assert "public_inquiry_rate_limits" in pool.connection.executions[2][1]
    assert "delete from public.public_inquiry_rate_limits" in pool.connection.executions[3][1]
