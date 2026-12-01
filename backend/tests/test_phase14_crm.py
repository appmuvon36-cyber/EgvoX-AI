"""Phase 14 enterprise CRM rules and contracts (pure; no database)."""
import os

import pytest
from pydantic import ValidationError

os.environ.setdefault("DATABASE_URL", "postgresql://localhost/egvox_unused")
os.environ.setdefault("SUPABASE_URL", "http://local.test")

from domains.crm.api.router import DecisionInput, ProposalInput, RequestInput  # noqa: E402
from domains.crm.rules import MANUAL_TRANSITIONS, QuoteError, contract_terms, new_code, price_lines, signing_digest  # noqa: E402


def test_codes_match_database_patterns():
    import re
    assert re.fullmatch(r"ER-[0-9]{8}-[0-9a-f]{8}", new_code("ER")) and re.fullmatch(r"EC-[0-9]{8}-[0-9a-f]{8}", new_code("EC"))


def test_price_lines_integer_minor_units_and_rounding():
    lines, subtotal = price_lines([{"description": "Collection", "quantity": 100, "unit_price_minor": 20000},
                                   {"description": "Annotation", "quantity": 12.5, "unit_price_minor": 333}])
    assert lines[0]["amount_minor"] == 2_000_000 and lines[1]["quantity_milli"] == 12500 and lines[1]["amount_minor"] == 4163  # 4162.5 -> half up
    assert subtotal == 2_004_163
    with pytest.raises(QuoteError):
        price_lines([{"description": "x" * 3, "quantity": 1.0001, "unit_price_minor": 1}])
    with pytest.raises(QuoteError):
        price_lines([{"description": "free", "quantity": 1, "unit_price_minor": 0}])


def test_manual_transitions_never_skip_to_commercial_states():
    reachable = set().union(*MANUAL_TRANSITIONS.values())
    assert not reachable & {"proposal_sent", "contract_pending", "contract_signed"}


def test_contract_terms_snapshot_and_digest_are_deterministic():
    req = {"code": "ER-20261203-aaaaaaaa", "company_legal_name": "Acme"}
    rv = {"version": 2, "specification_sha256": "a" * 64}
    p = {"version": 1, "title": "T", "scope": "S" * 20, "deliverables": ["d"], "currency": "USD", "line_items": [], "subtotal_minor": 10, "tax_minor": 0,
         "total_minor": 10, "payment_schedule": [{"title": "All", "amount_minor": 10}]}
    t = contract_terms(req, rv, p, {"clauses": ["No public catalog publication"]})
    assert t["requirement_sha256"] == "a" * 64 and "does not recruit marketplace freelancers" in t["workforce_model"]
    c = {"contract_number": "EC-1", "terms": t, "currency": "USD", "total_minor": 10, "payment_terms_days": 30}
    assert signing_digest(c) == signing_digest(dict(c)) and signing_digest({**c, "payment_terms_days": 60}) != signing_digest(c)


def test_request_and_proposal_contracts():
    base = {"company_legal_name": "Acme", "country_code": "SG", "business_email": "a@acme.test", "contact_person": "Ana", "use_case": "Kitchen manipulation dataset."}
    RequestInput.model_validate(base)
    with pytest.raises(ValidationError):
        RequestInput.model_validate({**base, "budget_min_minor": 10})
    with pytest.raises(ValidationError):
        RequestInput.model_validate({**base, "budget_currency": "USD", "budget_min_minor": 10, "budget_max_minor": 5})
    with pytest.raises(ValidationError):
        DecisionInput.model_validate({"decision": "declined", "reason": ""})
    with pytest.raises(ValidationError):
        ProposalInput.model_validate({"requirement_version_id": "11111111-1111-1111-1111-111111111111", "title": "T", "scope": "s" * 20, "deliverables": ["d"],
                                      "currency": "EUR", "line_items": [{"description": "abc", "quantity": 1, "unit_price_minor": 1}],
                                      "payment_schedule": [{"title": "All", "amount_minor": 1}], "valid_until": "2027-01-01"})
