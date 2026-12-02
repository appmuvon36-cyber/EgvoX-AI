"""Phase 17 closure: platform administration contracts (pure; no database)."""
import os

import pytest
from pydantic import ValidationError

os.environ.setdefault("DATABASE_URL", "postgresql://localhost/egvox_unused")
os.environ.setdefault("SUPABASE_URL", "http://local.test")

from domains.platform_admin.api.router import RELEASE_CHECKS, RoleChange, StatusChange  # noqa: E402


def test_role_changes_are_platform_roles_with_reasons():
    RoleChange.model_validate({"role_id": "finance_operator", "grant": True, "reason": "Second finance operator"})
    for bad in ({"role_id": "vendor_owner"}, {"reason": "short"}, {"extra": 1}):
        with pytest.raises(ValidationError):
            RoleChange.model_validate({"role_id": "finance_operator", "grant": True, "reason": "Second finance operator", **bad})


def test_account_status_is_suspend_or_reactivate_only():
    StatusChange.model_validate({"status": "suspended", "reason": "Investigation of access"})
    with pytest.raises(ValidationError):
        StatusChange.model_validate({"status": "deleted", "reason": "Investigation of access"})


def test_release_checks_cover_deferred_production_prerequisites():
    ids = {k for k, _ in RELEASE_CHECKS}
    assert {"auth_site_url", "auth_password_policy", "auth_mfa", "smtp_sender_domain", "backups"} <= ids
