"""Referral program API helpers: share link, error mapping, program validation (ADR-0004)."""
import os

os.environ.setdefault("DATABASE_URL", "postgresql://localhost/egvox_unused")
os.environ.setdefault("SUPABASE_URL", "http://local.test")

import pytest  # noqa: E402
from pydantic import ValidationError  # noqa: E402

from domains.referral.api.router import MESSAGES, ClaimInput, ProgramInput, _db_error, share_link  # noqa: E402
from shared.messages_id import MESSAGES_ID  # noqa: E402

ATLAS = [{"approved_minutes": 60, "referrer_reward_minor": 1000, "referee_reward_minor": 1000},
         {"approved_minutes": 1200, "referrer_reward_minor": 5000, "referee_reward_minor": 5000},
         {"approved_minutes": 3000, "referrer_reward_minor": 10000, "referee_reward_minor": 10000}]


def test_share_link_is_localized():
    assert share_link("ABCD2345", "id").endswith("/id/register?ref=ABCD2345")
    assert share_link("ABCD2345", "en").endswith("/register?ref=ABCD2345") and "/id/" not in share_link("ABCD2345", "en")
    assert share_link(None, "en") is None


def test_database_errors_map_to_translated_messages():
    for status, message in MESSAGES.values():
        assert message in MESSAGES_ID, message
    err = _db_error(Exception("referral codes apply only within the same payment region"))
    assert err.status_code == 422 and err.detail == "Referral codes apply only within the same payment region"
    assert _db_error(Exception("something else")).status_code == 409


def test_program_validation():
    p = ProgramInput(region="international", attribution_window_days=30, milestones=ATLAS)
    assert len(p.milestones) == 3
    with pytest.raises(ValidationError):
        ProgramInput(region="international", attribution_window_days=30, milestones=list(reversed(ATLAS)))
    with pytest.raises(ValidationError):
        ProgramInput(region="international", attribution_window_days=30,
                     milestones=[{"approved_minutes": 60, "referrer_reward_minor": 0, "referee_reward_minor": 0}])
    with pytest.raises(ValidationError):
        ProgramInput(region="mars", attribution_window_days=30, milestones=ATLAS)
    # One global USD program: a separate rupiah program is rejected, and the region defaults to international.
    with pytest.raises(ValidationError):
        ProgramInput(region="indonesia", attribution_window_days=30, milestones=ATLAS)
    assert ProgramInput(attribution_window_days=30, milestones=ATLAS).region == "international"
    err = _db_error(Exception("referral bonuses are paid in USD under the global program"))
    assert err.status_code == 422


def test_claim_code_format():
    assert ClaimInput(code="abcd2345").code == "abcd2345"
    with pytest.raises(ValidationError):
        ClaimInput(code="ABC-2345")
