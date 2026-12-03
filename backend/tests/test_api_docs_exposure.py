"""Security: the live OpenAPI document and interactive docs are not served unless explicitly enabled."""
from fastapi.testclient import TestClient

from app.main import app


def test_openapi_and_docs_are_not_served_by_default():
    client = TestClient(app)
    for path in ("/api/v1/openapi.json", "/api/v1/docs", "/docs", "/redoc", "/openapi.json"):
        assert client.get(path).status_code == 404, path


def test_contract_can_still_be_exported():
    assert "/api/v1/me" in app.openapi()["paths"]
