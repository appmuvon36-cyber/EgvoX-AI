"""Phase 13 dataset packaging rules (Master PRD §10.1–10.3, Phase 13).

Pure functions: license terms from a Work Order, the five package manifests (dataset, file inventory, metadata, annotation,
rights) with canonical SHA-256 digests, and the inventory CSV. Manifests describe files by checksum and technical metadata;
they never contain storage object keys, signed URLs or contributor contact data (data minimization).
"""
from __future__ import annotations

import csv
import hashlib
import io
import json
from typing import Any

LICENSE_KEYS = ("license", "territory", "duration", "permitted_use")
ACCEPTANCE_CRITERIA = ("inventory_complete", "metadata_complete", "annotation_complete", "rights_manifest_consistent", "license_matches_work_orders")
OWNERSHIP_NOTICE = ("Upload does not transfer ownership or grant rights. Ownership, consent, license and redistribution rights are recorded "
                    "per file below and are limited to the license terms of this package.")


class PackageError(ValueError):
    pass


def canonical(obj: Any) -> str:
    return json.dumps(obj, sort_keys=True, separators=(",", ":"), ensure_ascii=False, default=str)


def sha256_of(obj: Any) -> str:
    return hashlib.sha256(canonical(obj).encode()).hexdigest()


def license_from_terms(terms: dict[str, Any]) -> dict[str, str]:
    """Rights terms of a Work Order (Phase 07 offer `rights`). AI training is out of current scope but must be
    distinguishable (PRD §10.1): it is recorded as not specified unless the terms say otherwise."""
    rights = terms.get("rights") or {}
    if not all(str(rights.get(k) or "").strip() for k in LICENSE_KEYS):
        raise PackageError("Work Order rights terms are incomplete")
    out = {k: str(rights[k]).strip() for k in LICENSE_KEYS}
    out["ai_training"] = str(rights.get("ai_training") or "not_specified")
    return out


def normalize_license(raw: dict[str, Any]) -> dict[str, str]:
    if not all(isinstance(raw.get(k), str) and 2 <= len(raw[k].strip()) <= 1000 for k in LICENSE_KEYS):
        raise PackageError("License terms need license, territory, duration and permitted use")
    out = {k: raw[k].strip() for k in LICENSE_KEYS}
    out["ai_training"] = str(raw.get("ai_training") or "not_specified")
    if out["ai_training"] not in ("not_specified", "not_granted", "granted"):
        raise PackageError("ai_training must be not_specified, not_granted or granted")
    return out


def same_license(a: dict[str, Any], b: dict[str, Any]) -> bool:
    return all(str(a.get(k) or "").strip() == str(b.get(k) or "").strip() for k in LICENSE_KEYS)


def build_manifests(package: dict[str, Any], files: list[dict[str, Any]], annotations: dict[str, list[dict[str, Any]]],
                    declarations: dict[str, dict[str, Any]]) -> dict[str, dict[str, Any]]:
    """Return {kind: content}. `files` are package file rows ordered by file name; `annotations` maps media_version_id to
    accepted annotation outputs; `declarations` maps rights_declaration_id to the verified declaration."""
    if not files:
        raise PackageError("A package needs at least one file")
    inventory = {"format": "egvox.inventory.v1", "files": [{
        "media_version_id": f["media_version_id"], "file_name": f["file_name"], "sha256": f["sha256"], "size_bytes": int(f["size_bytes"]),
        "mime_type": f.get("mime_type"), "work_order": f["work_order_code"]} for f in files]}
    metadata = {"format": "egvox.metadata.v1", "files": [{
        "media_version_id": f["media_version_id"], "container": f.get("container"), "video_codec": f.get("video_codec"), "audio_codec": f.get("audio_codec"),
        "duration_ms": f.get("duration_ms"), "width": f.get("width"), "height": f.get("height"),
        "frame_rate": float(f["frame_rate"]) if f.get("frame_rate") is not None else None, "work_order": f["work_order_code"],
        "qa_decision_id": f.get("qa_decision_id"), "capture_specification_version_id": f.get("spec_version_id")} for f in files]}
    annotation = {"format": "egvox.annotation.v1", "files": [{"media_version_id": f["media_version_id"],
                  "tasks": annotations.get(f["media_version_id"], [])} for f in files],
                  "task_count": sum(len(annotations.get(f["media_version_id"], [])) for f in files)}
    rights_files = []
    for f in files:
        d = declarations[f["rights_declaration_id"]]
        rights_files.append({"media_version_id": f["media_version_id"], "rights_declaration_id": f["rights_declaration_id"],
                             "contributor": f["contributor_user_id"], "ownership_basis": d["ownership_basis"], "contributor_grant": d["contributor_grant"],
                             "participant_consent": d["participant_consent"], "bystander_handling": d["bystander_handling"],
                             "location_data": d["location_data"], "site_permission": d["site_permission"],
                             "sensitive_environment": d["sensitive_environment"],
                             "evidence": [{"type": e.get("type"), "sha256": e.get("sha256")} for e in (d.get("evidence") or [])],
                             "verified_at": str(d["reviewed_at"]), "license_terms": f["license_terms"]})
    rights = {"format": "egvox.rights.v1", "notice": OWNERSHIP_NOTICE, "license_terms": package["license_terms"], "files": rights_files}
    digests = {"inventory": sha256_of(inventory), "metadata": sha256_of(metadata), "annotation": sha256_of(annotation), "rights": sha256_of(rights)}
    dataset = {"format": "egvox.dataset.v1", "package_id": package["id"], "project_id": package["project_id"], "organization_id": package["organization_id"],
               "version": package["version"], "parent_package_id": package.get("parent_package_id"), "title": package["title"],
               "description": package.get("description") or "", "license_terms": package["license_terms"], "file_count": len(files),
               "total_bytes": sum(int(f["size_bytes"]) for f in files), "total_duration_ms": sum(int(f.get("duration_ms") or 0) for f in files),
               "annotation_task_count": annotation["task_count"], "manifests": digests}
    return {"dataset": dataset, "inventory": inventory, "metadata": metadata, "annotation": annotation, "rights": rights}


def inventory_csv(inventory: dict[str, Any]) -> str:
    buf = io.StringIO()
    fields = ["media_version_id", "file_name", "sha256", "size_bytes", "mime_type", "work_order"]
    w = csv.DictWriter(buf, fieldnames=fields, lineterminator="\n")
    w.writeheader()
    for row in inventory.get("files", []):
        w.writerow({k: ("'" + v if isinstance(v, str) and v[:1] in "=+-@" else v) for k, v in row.items() if k in fields})
    return buf.getvalue()


def acceptance_ok(decision: str, results: list[dict[str, Any]]) -> tuple[bool, str]:
    keys = {r.get("criterion") for r in results}
    if keys != set(ACCEPTANCE_CRITERIA):
        return False, "Answer every package acceptance criterion"
    if decision == "accepted" and not all(r.get("met") is True for r in results):
        return False, "A package can be accepted only when every criterion is met; request changes instead"
    if decision == "changes_requested" and all(r.get("met") is True for r in results):
        return False, "Mark the unmet criterion when requesting changes"
    return True, ""
