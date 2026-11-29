from pathlib import Path

import pytest
from pydantic import ValidationError

from fastapi import HTTPException

from domains.content.api.router import (
    ContentCreate, ContentUpdate, EnterpriseInquiryCreate,
    inquiry_rate_limit_key, validate_inquiry_transition,
)

ROOT = Path(__file__).resolve().parents[2]
MIGRATION = (ROOT / "supabase/migrations/20261129000400_phase03_public_content_cms_inquiries.sql").read_text()
ROUTER = (ROOT / "backend/domains/content/api/router.py").read_text()
SECURITY = (ROOT / "backend/shared/security.py").read_text()
PROXY = (ROOT / "app/api/v1/[...path]/route.ts").read_text()


def test_content_contract_accepts_only_supported_locale_and_slug():
    valid = ContentCreate(content_type="faq", slug="enterprise-partnership", locale="id",
        title="Kemitraan Enterprise", body="Penjelasan permintaan kemitraan.")
    assert valid.locale == "id"
    with pytest.raises(ValidationError):
        ContentCreate(content_type="faq", slug="Invalid Slug", locale="id",
            title="FAQ", body="Body")
    with pytest.raises(ValidationError):
        ContentCreate(content_type="faq", slug="valid-slug", locale="fr",
            title="FAQ", body="Body")
    with pytest.raises(ValidationError):
        ContentCreate(content_type="faq", slug="valid-slug", locale="id",
            title="  ", body="Body")
    with pytest.raises(ValidationError):
        ContentUpdate.model_validate({"title": None})


def test_content_update_cannot_change_publication_status_or_author():
    payload = ContentUpdate(title="Updated title")
    assert payload.model_dump(exclude_unset=True) == {"title": "Updated title"}
    with pytest.raises(ValidationError):
        ContentUpdate.model_validate({"status": "published"})


def test_enterprise_inquiry_requires_consent_and_valid_minimum_fields():
    payload = EnterpriseInquiryCreate(company_name="Example Robotics", country="Indonesia",
        business_email="buyer@example.com", contact_person="Jane Doe",
        contact_phone="+62812345678", domain_category="Automotive",
        estimated_volume="50-250 hours", requirement_summary="We need egocentric collection and annotation.",
        consent_to_contact=True, locale="en")
    assert payload.consent_to_contact is True
    with pytest.raises(ValidationError):
        EnterpriseInquiryCreate(company_name="Example Robotics", country="Indonesia",
            business_email="buyer@example.com", contact_person="Jane Doe",
            contact_phone="+62812345678", domain_category="Automotive",
            estimated_volume="50-250 hours", requirement_summary="We need egocentric collection and annotation.",
            consent_to_contact=False, locale="en")
    with pytest.raises(ValidationError):
        EnterpriseInquiryCreate(company_name="  ", country="Indonesia",
            business_email="buyer@example.com", contact_person="Jane Doe",
            contact_phone="+62812345678", domain_category="Automotive",
            estimated_volume="50-250 hours", requirement_summary="We need egocentric collection and annotation.",
            consent_to_contact=True, locale="en")


def test_public_routes_use_backend_only_connection_and_rate_limit():
    assert 'Depends(public_db_connection)' in ROUTER
    assert 'public_inquiry_rate_limits' in ROUTER
    assert 'returning hit_count' in ROUTER
    assert 'async def public_db_connection' in SECURITY
    assert 'SET LOCAL ROLE egvox_api' in SECURITY


def test_every_cms_write_and_inquiry_read_uses_server_permission():
    for permission in ("content.read", "content.create", "content.update",
                       "content.publish", "content.archive",
                       "enterprise.inquiry.read", "enterprise.inquiry.update"):
        assert f'require_permission(db,actor,"{permission}")' in ROUTER


def test_public_bff_allowlist_does_not_open_general_anonymous_business_api():
    assert "public/enterprise-inquiries" in PROXY
    assert "headers.set('origin', request.nextUrl.origin)" in PROXY
    assert "content" in PROXY
    assert "Authentication required" in PROXY
    assert "validCsrf" in PROXY


def test_phase03_migration_keeps_business_data_private_and_content_public_only():
    sql = MIGRATION.lower()
    assert "revoke all on public.public_content,public.enterprise_inquiries" in sql
    assert "to egvox_api" in sql
    assert "public.has_permission('content.publish',null)" in sql
    assert "public.has_permission('enterprise.inquiry.read',null)" in sql
    assert "status='published' and published_at is not null" in sql



def test_inquiry_lifecycle_allows_only_forward_transitions():
    validate_inquiry_transition("submitted", "reviewing")
    validate_inquiry_transition("reviewing", "contacted")
    validate_inquiry_transition("contacted", "qualified")
    validate_inquiry_transition("qualified", "closed")
    validate_inquiry_transition("submitted", "submitted")
    with pytest.raises(HTTPException) as exc:
        validate_inquiry_transition("closed", "reviewing")
    assert exc.value.status_code == 409
    with pytest.raises(HTTPException) as exc:
        validate_inquiry_transition("submitted", "qualified")
    assert exc.value.status_code == 409


def test_inquiry_rate_limit_key_is_normalized_and_hmac_protected():
    first = inquiry_rate_limit_key(" Buyer@Example.com ", "test-secret")
    second = inquiry_rate_limit_key("buyer@example.com", "test-secret")
    other_secret = inquiry_rate_limit_key("buyer@example.com", "different-secret")
    assert first == second
    assert first != other_secret
    assert "buyer@example.com" not in first
    assert len(first) == 64
