"""Super Admin user & organization directory contracts (pure; no database)."""
import os

import pytest
from fastapi import HTTPException
from pydantic import ValidationError

os.environ.setdefault("DATABASE_URL", "postgresql://localhost/egvox_unused")
os.environ.setdefault("SUPABASE_URL", "http://local.test")

from domains.platform_admin.api.directory import (  # noqa: E402
    BulkReminder, OrgEdit, Reminder, UserEdit, _patch, _reminder_email,
)


def test_user_edit_allows_contact_fields_only_with_reason():
    UserEdit.model_validate({"patch": {"display_name": "Name", "city": "Bandung"}, "reason": "Correcting the display name"})
    for bad in ({"patch": {"email": "x@y.z"}, "reason": "Correcting the account"},
                {"patch": {"status": "deleted"}, "reason": "Correcting the account"},
                {"patch": {"city": "Bandung"}, "reason": "short"},
                {"patch": {"country_code": "IDN"}, "reason": "Correcting the account"}):
        with pytest.raises(ValidationError):
            UserEdit.model_validate(bad)


def test_organization_edit_excludes_kyb_legal_identity():
    OrgEdit.model_validate({"patch": {"contact_person": "New", "website": "https://example.test"}, "reason": "Updating contact details"})
    for field in ("legal_name", "registration_identifier", "country_code", "verification_status"):
        with pytest.raises(ValidationError):
            OrgEdit.model_validate({"patch": {field: "X"}, "reason": "Updating contact details"})
    with pytest.raises(ValidationError):
        OrgEdit.model_validate({"patch": {"website": "javascript:alert(1)"}, "reason": "Updating contact details"})


def test_reminders_are_fixed_templates_not_free_text():
    Reminder.model_validate({"kind": "create_service_listing"})
    for bad in ({"kind": "custom"}, {"kind": "create_service_listing", "message": "hello"}):
        with pytest.raises(ValidationError):
            Reminder.model_validate(bad)
    with pytest.raises(ValidationError):
        BulkReminder.model_validate({"kind": "complete_onboarding", "user_ids": []})


def test_empty_patch_is_rejected():
    with pytest.raises(HTTPException):
        _patch(UserEdit.model_validate({"patch": {}, "reason": "Correcting the account"}).patch)


def test_reminder_email_is_escaped_and_localized():
    mail = _reminder_email({"email": "u@example.test", "locale": "id", "title": "Judul <b>", "body": "Isi & detail"})
    assert "/id/workspace" in mail.text and "&lt;b&gt;" in mail.html and "&amp;" in mail.html and "<b>" not in mail.html
    assert "/id/" not in _reminder_email({"email": "u@example.test", "locale": "en", "title": "T", "body": "B"}).text
