"""Runtime validation against the Capture JSON Schemas.

The API image only contains backend/, so backend/domains/capture/schemas holds copies of packages/json-schemas/capture.
Edit the package, then run `python scripts/sync_capture_schemas.py`; a test fails when the copies differ.
"""
from __future__ import annotations

import json
from functools import lru_cache
from pathlib import Path
from typing import Any, Iterable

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


def sidecar_issues(lines: Iterable[bytes]) -> list[dict[str, str]]:
    """[{path, rule}] for a recording sidecar read line by line (RECORDING_SIDECAR.md). Stops at the first bad line.

    The path starts with the line number. A last line without a newline was cut off by a crash and is ignored.
    """
    header: dict[str, Any] | None = None
    ended = False
    frames, last_frame = 0, (-1, -1)
    last_sample = {"accelerometer": -1, "gyroscope": -1}
    number = 0
    for number, raw in enumerate(lines, 1):
        if not raw.endswith(b"\n"):
            break
        try:
            line = json.loads(raw)
        except (ValueError, RecursionError):
            return [{"path": f"/{number}", "rule": "json"}]
        issues = document_issues("recording-sidecar", line)
        if issues:
            return [{"path": f"/{number}{issue['path']}", "rule": issue["rule"]} for issue in issues]
        kind, rule = line["type"], None
        if ended:
            rule = "line_after_end"
        elif (kind == "header") != (header is None):
            rule = "header_not_first"
        elif kind == "header":
            header = line
        elif kind == "frame":
            times = (line["t_us"], line["pts_us"])
            if line["n"] != frames:
                rule = "frame_index_gap"
            elif frames == 0 and times != (0, 0):
                rule = "first_frame_not_zero"
            elif times[0] <= last_frame[0] or times[1] <= last_frame[1]:
                rule = "time_not_increasing"
            frames, last_frame = frames + 1, times
        elif kind == "imu":
            if not header["imu"]:
                rule = "imu_not_declared"
            for sample in line["samples"]:
                if sample[0] <= last_sample[line["sensor"]]:
                    rule = rule or "time_not_increasing"
                last_sample[line["sensor"]] = sample[0]
        elif kind == "end":
            ended = True
            if line["frames"] != frames:
                rule = "frame_count_mismatch"
        if rule:
            return [{"path": f"/{number}", "rule": rule}]
    return [] if header else [{"path": "/1", "rule": "header_not_first"}]
