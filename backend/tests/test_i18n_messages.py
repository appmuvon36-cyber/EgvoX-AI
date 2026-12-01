"""PRD §13.2 localized API errors: Indonesian clients receive known messages in Bahasa Indonesia; codes are unchanged."""
import os
import re
from pathlib import Path

os.environ.setdefault("DATABASE_URL", "postgresql://localhost/egvox_unused")
os.environ.setdefault("SUPABASE_URL", "http://local.test")

from shared.i18n import localize  # noqa: E402
from shared.messages_id import MESSAGES_ID  # noqa: E402

ROOT = Path(__file__).resolve().parents[1]


def test_localize_exact_prefix_and_fallback():
    assert localize("Work Order not found", "id") == "Work Order tidak ditemukan"
    assert localize("Work Order not found", "en") == "Work Order not found"
    assert localize("Insufficient permission: extra", "id") == "Izin tidak mencukupi: extra"
    assert localize("Some brand new message", "id") == "Some brand new message"


def test_every_static_api_message_has_an_indonesian_translation():
    missing = set()
    for p in ROOT.glob("**/*.py"):
        if "tests" in p.parts:
            continue
        for m in re.finditer(r'HTTPException\(\s*\d+\s*,\s*(f?)"((?:[^"\\]|\\.)+)"', p.read_text()):
            if not m.group(1) and m.group(2) not in MESSAGES_ID:
                missing.add(m.group(2))
    assert not missing, sorted(missing)[:20]


def test_middleware_translates_error_envelope():
    from fastapi.testclient import TestClient
    from app.main import app
    client = TestClient(app, raise_server_exceptions=False)  # no lifespan: the 401 happens before any database access
    en = client.get("/api/v1/me")
    idr = client.get("/api/v1/me", headers={"Accept-Language": "id-ID,id;q=0.9"})
    assert en.status_code == idr.status_code == 401
    assert en.json()["error"]["code"] == idr.json()["error"]["code"]
    assert en.json()["error"]["message"] != idr.json()["error"]["message"]
    assert idr.json()["error"]["message"] in MESSAGES_ID.values()
