"""One open verification case per subject: repeat and concurrent submits return the waiting case (20261224000100)."""
import asyncio
import os

os.environ.setdefault("DATABASE_URL", "postgresql://localhost/egvox_unused")
os.environ.setdefault("SUPABASE_URL", "http://local.test")

import asyncpg  # noqa: E402

from domains.organizations.api import router as r  # noqa: E402
from shared.security import Actor  # noqa: E402

USER = "00000000-0000-0000-0000-0000000000f1"
OPEN = {"id": "00000000-0000-0000-0000-0000000000c1", "status": "submitted", "created_at": None, "submitted_at": None}


class FakeDb:
    def __init__(self, open_first, raise_insert):
        self.open_first, self.raise_insert, self.calls = open_first, raise_insert, []

    async def fetchrow(self, sql, *args):
        self.calls.append(sql.split()[0])
        if "status in ('submitted','under_review')" in sql:
            if self.open_first or self.calls.count("insert") > 0:
                return dict(OPEN)
            return None
        if sql.lstrip().startswith("insert"):
            if self.raise_insert:
                raise asyncpg.UniqueViolationError("duplicate key value violates unique constraint")
            return {**OPEN, "request_hash": "x"}
        return None

    async def execute(self, sql, *args):
        self.calls.append("execute")


def actor():
    return Actor(user_id=USER, email="f@x.test", aal="aal1", claims={})


def body():
    return r.VerificationInput(subject_type="freelancer", case_type="identity_and_capability")


def test_repeat_submit_returns_open_case_without_insert():
    db = FakeDb(open_first=True, raise_insert=False)
    out = asyncio.run(r.submit_verification(body(), idempotency_key="key-00000001", _rate=None, a=actor(), db=db))
    assert out["id"] == OPEN["id"] and "insert" not in db.calls


def test_concurrent_submit_unique_violation_returns_open_case():
    db = FakeDb(open_first=False, raise_insert=True)
    out = asyncio.run(r.submit_verification(body(), idempotency_key="key-00000002", _rate=None, a=actor(), db=db))
    assert out["id"] == OPEN["id"] and out["status"] == "submitted"
