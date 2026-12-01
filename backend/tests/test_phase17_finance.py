"""Phase 17 finance contracts (pure; no database)."""
import os

import pytest
from pydantic import ValidationError

os.environ.setdefault("DATABASE_URL", "postgresql://localhost/egvox_unused")
os.environ.setdefault("SUPABASE_URL", "http://local.test")

from domains.finance.api.router import BankRefundInput, BankSettlementInput, CreditNoteInput, DecisionInput  # noqa: E402

SHA = "a" * 64


def test_credit_notes_need_positive_amounts_and_reasons():
    CreditNoteInput.model_validate({"amount_minor": 100, "reason": "Scope reduced by agreement"})
    with pytest.raises(ValidationError):
        CreditNoteInput.model_validate({"amount_minor": 0, "reason": "Scope reduced by agreement"})
    with pytest.raises(ValidationError):
        CreditNoteInput.model_validate({"amount_minor": 100, "reason": "short"})
    with pytest.raises(ValidationError):
        CreditNoteInput.model_validate({"amount_minor": 100, "reason": "Scope reduced by agreement", "revenue_reversed_minor": 5})


def test_bank_settlements_need_reference_value_date_and_evidence_fingerprint():
    BankSettlementInput.model_validate({"amount_minor": 1000, "bank_reference": "BCA-20261201-0001", "value_date": "2026-12-01", "evidence_sha256": SHA})
    for bad in ({"bank_reference": "x"}, {"evidence_sha256": "nothex"}, {"value_date": "yesterday"}):
        with pytest.raises(ValidationError):
            BankSettlementInput.model_validate({"amount_minor": 1000, "bank_reference": "BCA-20261201-0001", "value_date": "2026-12-01",
                                                "evidence_sha256": SHA, **bad})
    with pytest.raises(ValidationError):
        BankSettlementInput.model_validate({"amount_minor": 1000, "bank_reference": "BCA-1", "value_date": "2026-12-01", "evidence_sha256": SHA, "approved_by": "me"})


def test_decisions_and_bank_refunds_are_typed():
    DecisionInput.model_validate({"decision": "approved"})
    with pytest.raises(ValidationError):
        DecisionInput.model_validate({"decision": "paid"})
    with pytest.raises(ValidationError):
        BankRefundInput.model_validate({"bank_reference": "BCA-OUT-0001"})


def test_credit_note_ledger_postings_balance():
    from domains.payments.ledger import is_balanced
    issue = [{"direction": "debit", "amount_minor": 50}, {"direction": "credit", "amount_minor": 50},
             {"direction": "debit", "amount_minor": 300}, {"direction": "credit", "amount_minor": 300}]
    assert is_balanced(issue)
