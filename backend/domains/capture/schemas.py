"""Runtime validation against the Capture JSON Schemas.

The API image only contains backend/, so backend/domains/capture/schemas holds copies of packages/json-schemas/capture.
Edit the package, then run `python scripts/sync_capture_schemas.py`; a test fails when the copies differ.
"""
from __future__ import annotations

import json
from functools import lru_cache
from pathlib import Path
from typing import Any

from jsonschema import Draft202012Validator
from referencing import Registry, Resource

from domains.capture.contracts import semantic_issues

DIRECTORY = Path(__file__).with_name("schemas")
MAX_ISSUES = 20


@lru_cache
def _registry() -> Registry:
    return Registry().with_resources(
        (contents["$id"], Resource.from_contents(contents))
        for contents in (json.loads(path.read_text(encoding="utf-8")) for path in sorted(DIRECTORY.glob("*.schema.json"))))


@lru_cache
def _validator(name: str) -> Draft202012Validator:
    contents = json.loads((DIRECTORY / f"{name}.schema.json").read_text(encoding="utf-8"))
    return Draft202012Validator(contents, registry=_registry())


def document_issues(name: str, document: Any) -> list[dict[str, str]]:
    """[{path, rule}] for a document, e.g. name="capture-profile.published". Empty means valid.

    The rule is a JSON Schema keyword or a code of semantic_issues(). Submitted values are never echoed.
    """
    issues: list[dict[str, str]] = []
    for error in _validator(name).iter_errors(document):
        issues.append({"path": "/" + "/".join(str(part) for part in error.absolute_path), "rule": str(error.validator)})
        if len(issues) == MAX_ISSUES:
            break
    if issues:
        return issues
    return [{"path": "/", "rule": code} for code in semantic_issues(document)]
