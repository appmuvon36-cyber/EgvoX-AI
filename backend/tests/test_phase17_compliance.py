"""Phase 17 compliance contracts (pure; no database)."""
import os

import pytest
from pydantic import ValidationError

os.environ.setdefault("DATABASE_URL", "postgresql://localhost/egvox_unused")
os.environ.setdefault("SUPABASE_URL", "http://local.test")

from domains.compliance.api.router import CloseInput, HoldInput, OperatorRequestInput, PrivacyRequestInput, RetentionInput  # noqa: E402
from domains.delivery.api.router import EvidenceRef  # noqa: E402


def test_retention_changes_need_reasons_and_only_purges_run_automatically():
    RetentionInput.model_validate({"retention_days": 30, "action": "purge", "legal_basis": "Dispute window", "automated": True, "reason": "Align policy"})
    with pytest.raises(ValidationError):
        RetentionInput.model_validate({"retention_days": 30, "action": "retain", "legal_basis": "Records", "automated": True, "reason": "Align policy"})
    with pytest.raises(ValidationError):
        RetentionInput.model_validate({"retention_days": 30, "action": "purge", "legal_basis": "Dispute window", "automated": True, "reason": ""})


def test_privacy_requests_are_typed_and_operator_requests_identify_a_subject():
    PrivacyRequestInput.model_validate({"request_type": "access", "description": "Send me my personal data."})
    with pytest.raises(ValidationError):
        PrivacyRequestInput.model_validate({"request_type": "sell_my_data", "description": "Send me my personal data."})
    with pytest.raises(ValidationError):
        OperatorRequestInput.model_validate({"request_type": "deletion", "description": "A bystander asked for removal."})
    OperatorRequestInput.model_validate({"request_type": "deletion", "description": "A bystander asked for removal.", "external_subject_reference": "Ticket 1"})


def test_holds_and_closures_are_explained():
    with pytest.raises(ValidationError):
        HoldInput.model_validate({"subject_type": "user", "subject_id": "11111111-1111-1111-1111-111111111111", "reason": "short"})
    with pytest.raises(ValidationError):
        CloseInput.model_validate({"outcome_summary": "ok"})


def test_rights_evidence_references_stored_documents_not_client_hashes():
    assert "document_id" in EvidenceRef.model_fields and "sha256" not in EvidenceRef.model_fields
