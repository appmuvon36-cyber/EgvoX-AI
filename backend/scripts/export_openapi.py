"""Write the FastAPI OpenAPI contract to a file (or stdout) without serving it publicly.

Usage: python backend/scripts/export_openapi.py [output.json]
"""
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from app.main import app  # noqa: E402

document = json.dumps(app.openapi(), indent=2, sort_keys=True)
if len(sys.argv) > 1:
    Path(sys.argv[1]).write_text(document + "\n", encoding="utf-8")
else:
    print(document)
