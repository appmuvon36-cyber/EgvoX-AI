"""Phase 19 — internationalization & global operations: configuration-driven country rules, localized messages and emails."""
import os
from pathlib import Path

import pytest

os.environ.setdefault("DATABASE_URL", "postgresql://localhost/egvox_unused")
os.environ.setdefault("SUPABASE_URL", "http://local.test")

from domains.global_ops.rules import (  # noqa: E402
    LEGACY_ORGANIZATION_TERMS_VERSION, address_problem, capability_problem, check_timezone, registration_problem,
)
from shared.email_delivery import invitation_email, invitation_link  # noqa: E402
from shared.i18n import CATALOGUES, localize, request_locale  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
MIGRATION = (ROOT / "supabase/migrations/20261212000100_phase19_global_operations.sql").read_text()
ID_CFG = {"address_format": {"fields": ["line1", "line2", "district", "city", "region", "postal_code"], "required": ["line1", "city", "region", "postal_code"],
                             "postal_code_pattern": "^[0-9]{5}$"}, "registration_pattern": "^[0-9][0-9. -]{12,21}$", "registration_label_en": "NIB or NPWP"}
DEFAULT_CFG = {"address_format": {"fields": ["line1", "line2", "city", "region", "postal_code"], "required": ["line1", "city"]}, "registration_pattern": None,
               "registration_label_en": "Company registration number"}


def test_address_rules_follow_the_country_format():
    ok = {"line1": "Jl. Sudirman 1", "city": "Jakarta Selatan", "region": "DKI Jakarta", "postal_code": "12190"}
    assert address_problem(ID_CFG, ok) is None
    assert address_problem(ID_CFG, {**ok, "postal_code": "1219"}) == "Postal code format is not valid for this country"
    assert address_problem(ID_CFG, {k: v for k, v in ok.items() if k != "region"}) == "Address field is required: region"
    assert address_problem(DEFAULT_CFG, {"line1": "1 Main St", "city": "Austin", "district": "x"}).startswith("Address fields not used")
    assert address_problem(DEFAULT_CFG, {"line1": "1 Main St", "city": "Austin"}) is None


def test_registration_identifier_rules_follow_the_country():
    assert registration_problem(ID_CFG, "1234567890123") is None            # NIB, 13 digits
    assert registration_problem(ID_CFG, "01.234.567.8-901.000") is None     # NPWP with punctuation
    assert "NIB or NPWP" in registration_problem(ID_CFG, "ABC-123")
    assert registration_problem(DEFAULT_CFG, "ANY-FORMAT-123") is None


def test_provider_capability_limits():
    cap = {"status": "enabled", "min_minor": 1000, "max_minor": 100_000_000}
    assert capability_problem(cap, 1000) is None
    assert capability_problem(cap, 999) == "Amount must be at least 1000 minor units"
    assert capability_problem(cap, 100_000_001) == "Amount must be at most 100000000 minor units"
    assert capability_problem({**cap, "status": "disabled"}, 5000) and capability_problem(None)
    assert capability_problem({"status": "enabled", "min_minor": None, "max_minor": None}, 1) is None


def test_timezones_are_iana_names():
    assert check_timezone("Asia/Jakarta") == "Asia/Jakarta" and check_timezone(None) is None
    with pytest.raises(ValueError):
        check_timezone("Mars/Olympus")


def test_request_locale_uses_available_catalogues_with_english_fallback():
    class R:
        def __init__(self, h): self.headers = {"accept-language": h}
    assert request_locale(R("id-ID,id;q=0.9")) == "id"
    assert request_locale(R("fr-FR,id;q=0.5")) == "id"     # first language with a catalogue
    assert request_locale(R("en-US,id;q=0.5")) == "en"
    assert request_locale(R("fr-FR")) == "en" and request_locale(R("")) == "en"
    assert set(CATALOGUES) == {"id"}
    assert localize("Onboarding is not available for this country yet", "id") == "Pendaftaran belum tersedia untuk negara ini"
    assert localize("Onboarding is not available for this country yet", "fr") == "Onboarding is not available for this country yet"


def test_invitation_email_is_localized_and_escaped():
    url = invitation_link("https://egvox.com", "tok", "id")
    assert url == "https://egvox.com/id/accept-invitation#token=tok"
    mail = invitation_email("m@example.test", "<PT Data>", "vendor_admin", url, "2026-12-09 10:00 WIB", "id")
    assert mail.subject.startswith("Undangan bergabung") and "&lt;PT Data&gt;" in mail.html and "Tinjau dan terima undangan" in mail.html
    assert "berlaku hingga 2026-12-09 10:00 WIB" in mail.text
    assert invitation_email("m@example.test", "Acme", "vendor_admin", url, "x", "fr").subject.startswith("Invitation to join")


def test_migration_seeds_reproduce_previous_behavior_and_no_legal_text():
    assert "('ZZ','All other countries','Negara lainnya','open','international','en','UTC'" in MIGRATION
    assert "('ID','Indonesia','Indonesia','open','indonesia','id','Asia/Jakarta'" in MIGRATION
    assert "('stripe','ZZ','USD','collect','enabled',1000,100000000" in MIGRATION
    assert "('midtrans','ID','IDR','collect','enabled',5000000,100000000000" in MIGRATION
    assert "insert into public.country_legal_documents" not in MIGRATION  # legal text is authored by the owner
    assert "drop constraint if exists billing_profiles_check" in MIGRATION and "billing_profiles_region_guard" in MIGRATION
    assert LEGACY_ORGANIZATION_TERMS_VERSION == "2026-11-26"


def test_routes_and_permissions():
    from app.main import app
    paths = set(app.openapi()["paths"])
    for p in ("/api/v1/global/locales", "/api/v1/global/countries", "/api/v1/global/countries/{country_code}", "/api/v1/global/legal/{kind}",
              "/api/v1/admin/global/configuration", "/api/v1/admin/global/countries/{country_code}", "/api/v1/admin/global/provider-capabilities",
              "/api/v1/admin/global/delivery-rules/{country_code}", "/api/v1/admin/global/legal-documents",
              "/api/v1/admin/global/legal-documents/{document_id}/{action}"):
        assert p in paths, p
    router = (ROOT / "backend/domains/global_ops/api/router.py").read_text()
    assert router.count("await _manage(db, actor)") >= 9  # every admin route requires platform.global.manage (+ MFA for platform roles)
    assert "('platform.global.manage'" in MIGRATION and "values('super_admin','platform.global.manage')" in MIGRATION
