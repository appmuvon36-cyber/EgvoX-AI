"""Phase 16 Enterprise Dataset Production contracts (pure; no database)."""
import os
from pathlib import Path

import pytest
from pydantic import ValidationError

os.environ.setdefault("DATABASE_URL", "postgresql://localhost/egvox_unused")
os.environ.setdefault("SUPABASE_URL", "http://local.test")

from domains.delivery.rules import ACCEPTANCE_CRITERIA  # noqa: E402
from domains.production.api.router import (  # noqa: E402
    DeliveryDecisionInput, DesignateInput, FundingInput, InvoiceInput, ReleaseInput, review_days,
)
from domains.vendor.api.router import ProjectInput  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
MIGRATION = (ROOT / "supabase/migrations/20261205000100_phase16_enterprise_production.sql").read_text()


def _criteria(met=True):
    return [{"criterion": c, "met": met} for c in ACCEPTANCE_CRITERIA]


def test_review_window_follows_contract_sla_with_bounds():
    assert review_days({}) == 10
    assert review_days({"acceptance_review_days": 5}) == 5
    assert review_days({"acceptance_review_days": 500}) == 60
    assert review_days({"acceptance_review_days": "bad"}) == 10
    assert review_days(None) == 10


def test_enterprise_decisions_need_every_criterion_and_change_notes():
    DeliveryDecisionInput.model_validate({"decision": "accepted", "criteria_results": _criteria()})
    with pytest.raises(ValidationError):
        DeliveryDecisionInput.model_validate({"decision": "changes_requested", "criteria_results": _criteria(False), "notes": "short"})
    with pytest.raises(ValidationError):
        DeliveryDecisionInput.model_validate({"decision": "approved", "criteria_results": _criteria()})


def test_money_inputs_are_positive_integer_minor_units():
    FundingInput.model_validate({"amount_minor": 1000})
    for bad in (0, -1, 10.5):
        with pytest.raises(ValidationError):
            FundingInput.model_validate({"amount_minor": bad})
    with pytest.raises(ValidationError):
        ReleaseInput.model_validate({"amount_minor": 100, "reason": ""})
    with pytest.raises(ValidationError):
        InvoiceInput.model_validate({"due_in_days": 0})
    # The invoice amount comes from the milestone payment schedule, never from the client.
    assert "amount_minor" not in InvoiceInput.model_fields and "total_minor" not in InvoiceInput.model_fields


def test_operating_organization_designation_is_currency_bound():
    DesignateInput.model_validate({"organization_id": "11111111-1111-1111-1111-111111111111", "currency": "USD", "reason": "EgvoX operating entity"})
    with pytest.raises(ValidationError):
        DesignateInput.model_validate({"organization_id": "11111111-1111-1111-1111-111111111111", "currency": "EUR", "reason": "EgvoX operating entity"})


def test_vendor_project_input_accepts_official_link_but_no_price_fields():
    assert "official_project_id" in ProjectInput.model_fields
    assert not any(k in ProjectInput.model_fields for k in ("price", "rate", "budget_minor"))


def test_migration_keeps_production_invariants():
    # Pending payments never fund production; funding is bounded by settled invoices and the cost plan.
    assert "production is funded only from provider-settled invoice payments" in MIGRATION
    assert "production funding cannot exceed the project cost plan" in MIGRATION
    # Restricted listings never reach the public catalog and accept no public applications.
    assert "official_project_id is null or public.official_allocated(official_project_id,auth.uid())" in MIGRATION
    assert "restricted production listings do not accept public applications" in MIGRATION
    # Operating organizations are never topped up or refunded directly.
    assert "operating organizations are funded only from settled enterprise invoice payments" in MIGRATION
    # Enterprises accept through deliveries only; settlement is webhook-only.
    assert "grant execute on function public.settle_enterprise_invoice(uuid) to egvox_payments;" in MIGRATION
    assert "milestone gates are accepted by the enterprise through an accepted delivery" in MIGRATION
    assert "e-money" not in MIGRATION.lower() or "not e-money" in MIGRATION.lower()


def test_public_rate_limit_key_falls_back_to_a_derived_server_key(monkeypatch):
    from types import SimpleNamespace

    from shared import security
    monkeypatch.setattr(security, "settings", SimpleNamespace(inquiry_rate_limit_secret=None, supabase_service_role_key="srv-secret",
                                                              supabase_jwt_secret=None, database_url=None))
    derived = security.public_rate_limit_key()
    assert derived and derived != b"srv-secret" and len(derived) == 32  # domain-separated, never the raw secret
    monkeypatch.setattr(security, "settings", SimpleNamespace(inquiry_rate_limit_secret="explicit", supabase_service_role_key="srv-secret",
                                                              supabase_jwt_secret=None, database_url=None))
    assert security.public_rate_limit_key() == b"explicit"
    monkeypatch.setattr(security, "settings", SimpleNamespace(inquiry_rate_limit_secret=None, supabase_service_role_key=None,
                                                              supabase_jwt_secret=None, database_url=None))
    assert security.public_rate_limit_key() is None  # still fails closed without any server secret
