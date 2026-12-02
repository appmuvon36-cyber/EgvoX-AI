"""Phase 17 oversight contracts (pure; no database)."""
import os

os.environ.setdefault("DATABASE_URL", "postgresql://localhost/egvox_unused")
os.environ.setdefault("SUPABASE_URL", "http://local.test")

from domains.oversight.api.router import _flatten, router  # noqa: E402


def test_report_csv_flattens_nested_sections_without_inventing_values():
    rows: list[tuple[str, str]] = []
    _flatten("", {"verification": {"backlog": 0, "oldest_waiting_hours": None}, "payouts": {}}, rows)
    assert rows == [("verification.backlog", "0"), ("verification.oldest_waiting_hours", "")]


def test_oversight_routes_are_read_only():
    methods = {m for r in router.routes for m in getattr(r, "methods", set())}
    assert methods == {"GET"}
