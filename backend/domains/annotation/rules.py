"""Phase 12 pure rules: annotation schema definitions, annotation data validation, task segmentation and exports.

Schema definition (immutable per version):
  {"labels": [{"key", "name_en", "name_id"}], "attributes": [{"key", "type": enum|text|number|boolean, "options", "required"}],
   "geometry": segment|bbox|classification|caption, "allow_tracks": bool, "min_items": int,
   "coverage": range|per_hand}   # only when the segments must account for every moment of the task (Capture C9)
Annotation data (one task):
  {"segments": [{"id", "label", "start_ms", "end_ms", "attributes"}],
   "boxes": [{"id", "label", "frame_ms", "x", "y", "w", "h", "track_id", "attributes"}],   # normalized 0..1
   "classifications": [{"label", "attributes"}], "captions": [{"start_ms", "end_ms", "text"}]}
"""
from __future__ import annotations

import csv
import io
import json
import re
from typing import Any

from domains.capture.catalog import canonical_sha256

GEOMETRY_KEY = {"segment": "segments", "bbox": "boxes", "classification": "classifications", "caption": "captions"}
KEY_RE = re.compile(r"^[a-z0-9_]{1,60}$")
MAX_ITEMS = 5000
MAX_COVERAGE_ERRORS = 20
# What an annotator calls a moment without an action of the task, so that full coverage never forces a wrong label.
COVERAGE_LABELS = ("no_task_movement", "not_observable", "other_movement")


class SchemaError(ValueError):
    pass


def normalize_definition(definition: dict[str, Any], geometry: str) -> dict[str, Any]:
    if geometry not in GEOMETRY_KEY:
        raise SchemaError("this service type has no annotation tool")
    if not isinstance(definition, dict):
        raise SchemaError("definition must be an object")
    labels = definition.get("labels") or []
    if geometry != "caption" and not (1 <= len(labels) <= 200):
        raise SchemaError("define between 1 and 200 labels")
    seen: set[str] = set()
    out_labels = []
    for lab in labels:
        if not isinstance(lab, dict) or not KEY_RE.match(str(lab.get("key", ""))):
            raise SchemaError("label keys use lowercase letters, digits and underscores")
        if lab["key"] in seen:
            raise SchemaError(f"duplicate label {lab['key']}")
        seen.add(lab["key"])
        name_en, name_id = str(lab.get("name_en") or lab["key"]).strip(), str(lab.get("name_id") or lab.get("name_en") or lab["key"]).strip()
        if not (1 <= len(name_en) <= 120 and 1 <= len(name_id) <= 120):
            raise SchemaError("label names must be 1-120 characters")
        out_labels.append({"key": lab["key"], "name_en": name_en, "name_id": name_id})
    attrs = []
    for att in definition.get("attributes") or []:
        if not isinstance(att, dict) or not KEY_RE.match(str(att.get("key", ""))):
            raise SchemaError("attribute keys use lowercase letters, digits and underscores")
        kind = att.get("type")
        if kind not in ("enum", "text", "number", "boolean"):
            raise SchemaError(f"attribute {att['key']}: type must be enum, text, number or boolean")
        options = att.get("options") or []
        if kind == "enum" and not (1 <= len(options) <= 100 and all(isinstance(o, str) and 1 <= len(o) <= 80 for o in options)):
            raise SchemaError(f"attribute {att['key']}: enum needs 1-100 options")
        attrs.append({"key": att["key"], "type": kind, "options": options if kind == "enum" else [], "required": bool(att.get("required"))})
    if len(attrs) > 50 or len({a["key"] for a in attrs}) != len(attrs):
        raise SchemaError("up to 50 unique attributes")
    min_items = int(definition.get("min_items", 1))
    if not 1 <= min_items <= MAX_ITEMS:
        raise SchemaError("min_items must be between 1 and 5000")
    out = {"geometry": geometry, "labels": out_labels, "attributes": attrs, "allow_tracks": bool(definition.get("allow_tracks")) and geometry == "bbox",
           "min_items": min_items}
    # The key is left out when unused, so the hash of every other definition stays the same.
    if definition.get("coverage") is not None:
        out["coverage"] = _coverage(definition["coverage"], geometry, seen, attrs)
    return out


def _coverage(mode: Any, geometry: str, labels: set[str], attrs: list[dict[str, Any]]) -> str:
    if mode not in ("range", "per_hand") or geometry != "segment":
        raise SchemaError("coverage must be range or per_hand and needs a segment service type")
    if missing := [k for k in COVERAGE_LABELS if k not in labels]:
        raise SchemaError(f"full coverage needs the labels {', '.join(missing)}")
    if mode == "per_hand":
        hand = next((a for a in attrs if a["key"] == "hand"), None)
        if not hand or hand["type"] != "enum" or not hand["required"] or not {"left", "right"} <= set(hand["options"]) <= {"left", "right", "both"}:
            raise SchemaError("coverage per hand needs a required enum attribute hand with the options left, right and optionally both")
    return mode


def definition_sha256(definition: dict[str, Any]) -> str:
    return canonical_sha256(definition)


def _check_attrs(defn: dict[str, Any], attrs: Any, where: str, errors: list[str]) -> None:
    attrs = attrs or {}
    if not isinstance(attrs, dict):
        errors.append(f"{where}: attributes must be an object")
        return
    known = {a["key"]: a for a in defn["attributes"]}
    for key in attrs:
        if key not in known:
            errors.append(f"{where}: unknown attribute {key}")
    for key, a in known.items():
        v = attrs.get(key)
        if v in (None, ""):
            if a["required"]:
                errors.append(f"{where}: attribute {key} is required")
            continue
        ok = (a["type"] == "enum" and v in a["options"]) or (a["type"] == "text" and isinstance(v, str) and len(v) <= 2000) \
            or (a["type"] == "number" and isinstance(v, (int, float)) and not isinstance(v, bool)) or (a["type"] == "boolean" and isinstance(v, bool))
        if not ok:
            errors.append(f"{where}: attribute {key} has an invalid value")


def validate_data(defn: dict[str, Any], data: dict[str, Any], start_ms: int, end_ms: int, strict: bool) -> tuple[list[str], int]:
    """Return (errors, item_count). Non-strict validation is advisory for autosave; strict blocks submission."""
    errors: list[str] = []
    if not isinstance(data, dict):
        return ["annotation data must be an object"], 0
    labels = {lab["key"] for lab in defn["labels"]}
    key = GEOMETRY_KEY[defn["geometry"]]
    for other in set(data) - {key}:
        if data.get(other):
            errors.append(f"{other} are not part of a {defn['geometry']} schema")
    items = data.get(key) or []
    if not isinstance(items, list):
        return [f"{key} must be a list"], 0
    if len(items) > MAX_ITEMS:
        errors.append(f"at most {MAX_ITEMS} items per task")
    ids: set[str] = set()
    for n, it in enumerate(items, 1):
        where = f"{key}[{n}]"
        if not isinstance(it, dict):
            errors.append(f"{where}: must be an object")
            continue
        if key != "captions" and it.get("label") not in labels:
            errors.append(f"{where}: unknown label")
        if key in ("segments", "boxes"):
            iid = str(it.get("id") or "")
            if not iid or iid in ids:
                errors.append(f"{where}: needs a unique id")
            ids.add(iid)
        if key in ("segments", "captions"):
            s, e = it.get("start_ms"), it.get("end_ms")
            if not (isinstance(s, int) and isinstance(e, int) and start_ms <= s < e <= end_ms):
                errors.append(f"{where}: start/end must lie inside the task range and start before end")
        if key == "captions" and not (isinstance(it.get("text"), str) and 1 <= len(it["text"].strip()) <= 2000):
            errors.append(f"{where}: caption text is required (max 2000)")
        if key == "boxes":
            f = it.get("frame_ms")
            if not (isinstance(f, int) and start_ms <= f <= end_ms):
                errors.append(f"{where}: frame must lie inside the task range")
            try:
                x, y, w, h = (float(it[k]) for k in ("x", "y", "w", "h"))
                if not (0 <= x <= 1 and 0 <= y <= 1 and w > 0 and h > 0 and x + w <= 1.0001 and y + h <= 1.0001):
                    raise ValueError
            except (KeyError, TypeError, ValueError):
                errors.append(f"{where}: box must be normalized (0..1) and inside the frame")
            if defn["allow_tracks"] and not str(it.get("track_id") or "").strip():
                errors.append(f"{where}: track_id is required for tracking")
        if key != "captions":
            _check_attrs(defn, it.get("attributes"), where, errors)
    if strict or items:
        gaps = open_intervals(defn, items, start_ms, end_ms)
        for hand, s, e in gaps[:MAX_COVERAGE_ERRORS]:
            errors.append(f"coverage: {hand + ' hand, ' if hand else ''}{s} to {e} ms has no segment")
        if len(gaps) > MAX_COVERAGE_ERRORS:
            errors.append(f"coverage: {len(gaps) - MAX_COVERAGE_ERRORS} more intervals have no segment")
    if strict and len(items) < defn["min_items"]:
        errors.append(f"at least {defn['min_items']} annotation(s) required")
    return errors, len(items)


def open_intervals(defn: dict[str, Any], segments: list[Any], start_ms: int, end_ms: int) -> list[tuple[str | None, int, int]]:
    """Times that no segment accounts for, as (hand or None, start, end). Empty when the schema asks for no coverage."""
    mode = defn.get("coverage")
    if not mode:
        return []
    usable = [s for s in segments if isinstance(s, dict) and type(s.get("start_ms")) is int and type(s.get("end_ms")) is int]
    out: list[tuple[str | None, int, int]] = []
    for hand in ("left", "right") if mode == "per_hand" else (None,):
        at = start_ms
        for s in sorted(usable, key=lambda s: s["start_ms"]):
            if hand and (s.get("attributes") if isinstance(s.get("attributes"), dict) else {}).get("hand") not in (hand, "both"):
                continue
            if s["start_ms"] > at:
                out.append((hand, at, min(s["start_ms"], end_ms)))
            at = max(at, s["end_ms"])
            if at >= end_ms:
                break
        if at < end_ms:
            out.append((hand, at, end_ms))
    return out


def segment_ranges(duration_ms: int, segment_seconds: int | None) -> list[tuple[int, int]]:
    """Split a media duration into task ranges (whole clip when segment_seconds is empty)."""
    if duration_ms <= 0:
        raise ValueError("media duration is unknown")
    if not segment_seconds:
        return [(0, duration_ms)]
    step = segment_seconds * 1000
    out, start = [], 0
    while start < duration_ms:
        end = min(duration_ms, start + step)
        if end - start < 1000 and out:  # fold a sub-second tail into the previous range
            out[-1] = (out[-1][0], end)
        else:
            out.append((start, end))
        start = end
    return out


def export_rows(tasks: list[dict[str, Any]]) -> list[dict[str, Any]]:
    rows = []
    for t in tasks:
        data = t["data"]
        for kind in ("segments", "boxes", "classifications", "captions"):
            for it in data.get(kind) or []:
                rows.append({"task_id": t["task_id"], "media_version_id": t["media_version_id"], "type": kind[:-1], "label": it.get("label", ""),
                             "start_ms": it.get("start_ms", ""), "end_ms": it.get("end_ms", ""), "frame_ms": it.get("frame_ms", ""),
                             "x": it.get("x", ""), "y": it.get("y", ""), "w": it.get("w", ""), "h": it.get("h", ""), "track_id": it.get("track_id", ""),
                             "text": it.get("text", ""), "attributes": json.dumps(it.get("attributes") or {}, sort_keys=True, ensure_ascii=False)})
    return rows


def render_export(fmt: str, schema: dict[str, Any], tasks: list[dict[str, Any]]) -> tuple[str, str, int]:
    """Render accepted annotation output. Returns (content, media_type, item_count)."""
    rows = export_rows(tasks)
    if fmt == "json":
        content = json.dumps({"format": "egvox.annotation.v1", "schema": schema, "tasks": tasks}, sort_keys=True, ensure_ascii=False, indent=1)
        return content, "application/json", len(rows)
    if fmt == "jsonl":
        return "".join(json.dumps(r, sort_keys=True, ensure_ascii=False) + "\n" for r in rows), "application/x-ndjson", len(rows)
    buf = io.StringIO()
    fields = ["task_id", "media_version_id", "type", "label", "start_ms", "end_ms", "frame_ms", "x", "y", "w", "h", "track_id", "text", "attributes"]
    writer = csv.DictWriter(buf, fieldnames=fields, lineterminator="\n")
    writer.writeheader()
    for r in rows:
        # Neutralize spreadsheet formula injection in free-text cells.
        writer.writerow({k: ("'" + v if isinstance(v, str) and v[:1] in "=+-@" else v) for k, v in r.items()})
    return buf.getvalue(), "text/csv", len(rows)
