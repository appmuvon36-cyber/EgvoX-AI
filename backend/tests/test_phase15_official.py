"""Phase 15 Official Project contracts (pure; no database)."""
import os

import pytest
from pydantic import ValidationError

os.environ.setdefault("DATABASE_URL", "postgresql://localhost/egvox_unused")
os.environ.setdefault("SUPABASE_URL", "http://local.test")

from domains.official.api.router import AllocationInput, PlanInput, RespondInput, WorkPackageInput  # noqa: E402


def test_work_package_contract():
    base = {"title": "Kitchen capture", "scope": "Capture kitchen footage.", "role_id": "freelancer_contributor", "target_quantity": 100,
            "quantity_unit": "video_hours", "required_capacity": 40}
    WorkPackageInput.model_validate(base)
    with pytest.raises(ValidationError):
        WorkPackageInput.model_validate({**base, "role_id": "vendor_owner"})
    with pytest.raises(ValidationError):
        WorkPackageInput.model_validate({**base, "target_locations": ["indonesia"]})


def test_allocations_are_time_boxed_and_responses_explained():
    with pytest.raises(ValidationError):
        AllocationInput.model_validate({"freelancer_user_id": "11111111-1111-1111-1111-111111111111", "listing_id": "11111111-1111-1111-1111-111111111111",
                                        "capacity_units": 5, "expires_in_days": 31})
    with pytest.raises(ValidationError):
        RespondInput.model_validate({"decision": "declined", "reason": ""})
    assert "rate" not in AllocationInput.model_fields and "price" not in AllocationInput.model_fields  # non-binding: no commercial terms


def test_cost_plan_lines_are_integer_minor_units():
    PlanInput.model_validate({"cost_plan": [{"label": "Contributors", "role_id": "freelancer_contributor", "amount_minor": 1000}]})
    with pytest.raises(ValidationError):
        PlanInput.model_validate({"cost_plan": [{"label": "Contributors", "amount_minor": 10.5}]})
