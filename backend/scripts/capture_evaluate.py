"""Measure movement detection against ground truth (docs/capture/CAPTURE_EVALUATION_PROTOCOL.md).

Offline tool. It is not imported by the API or a worker, opens no connection and never reads video. A data set is a folder
outside this repository:

  manifest.json                         {"dataset_version": "v1", "recordings": [{"id", "participant": "P01", "phone", "condition",
                                         "split": "choose"|"report", "duration_ms"}]}
  annotations/<recording>.<person>.json two independent annotations
  truth/<recording>.json                the adjudicated annotation
  predictions/<model>/<recording>.json  model output

Every annotation or prediction file is {"segments": [{"hand": "left"|"right"|"both", "label", "start_ms", "end_ms"}]}. A
prediction also has "confidence", in permille.

  python scripts/capture_evaluate.py agreement DATASET
  python scripts/capture_evaluate.py measure DATASET --model NAME --app-commit SHA --split choose --sweep
  python scripts/capture_evaluate.py measure DATASET --model NAME --app-commit SHA --split report --min-confidence 400

The tool reports. It never picks a threshold: the owner does that from the report.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import math
import re
import statistics
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

HANDS = ("left", "right")
OVERLAPS = (100, 250, 500)  # permille of temporal intersection over union: from "noticed" to "placed well"
UNOBSERVABLE, NO_MOVEMENT = "not_observable", "no_task_movement"
ID_RE = re.compile(r"^[A-Za-z0-9_-]{1,60}$")
PARTICIPANT_RE = re.compile(r"^P[0-9]{2,4}$")


class DatasetError(ValueError):
    pass


def lanes(data: Any, where: str, duration_ms: int, predicted: bool = False) -> dict[str, list[dict[str, Any]]]:
    """Validated segments per hand. A segment for both hands counts once for each hand."""
    out: dict[str, list[dict[str, Any]]] = {h: [] for h in HANDS}
    if not isinstance(data, dict) or not isinstance(data.get("segments"), list):
        raise DatasetError(f"{where}: expected an object with a segments list")
    for i, s in enumerate(data["segments"]):
        at = f"{where}: segment {i}"
        if not isinstance(s, dict) or s.get("hand") not in (*HANDS, "both") or not isinstance(s.get("label"), str) or not s["label"]:
            raise DatasetError(f"{at}: needs a hand (left, right or both) and a label")
        a, b = s.get("start_ms"), s.get("end_ms")
        if type(a) is not int or type(b) is not int or not 0 <= a < b <= duration_ms:
            raise DatasetError(f"{at}: needs integer times with 0 <= start_ms < end_ms <= {duration_ms}")
        if predicted and (type(s.get("confidence")) is not int or not 0 <= s["confidence"] <= 1000):
            raise DatasetError(f"{at}: needs a confidence between 0 and 1000")
        for hand in HANDS if s["hand"] == "both" else (s["hand"],):
            out[hand].append(s)
    return out


def overlap_permille(a: dict[str, Any], b: dict[str, Any]) -> float:
    inter = min(a["end_ms"], b["end_ms"]) - max(a["start_ms"], b["start_ms"])
    return 0.0 if inter <= 0 else 1000 * inter / (max(a["end_ms"], b["end_ms"]) - min(a["start_ms"], b["start_ms"]))


def match(truth: list[dict[str, Any]], found: list[dict[str, Any]], minimum: int, labels: bool = False) -> list[tuple[int, int]]:
    """Largest one-to-one matching, so one long prediction cannot cover several movements."""
    options = [sorted((j for j, f in enumerate(found) if overlap_permille(t, f) >= minimum and (not labels or t["label"] == f["label"])),
                      key=lambda j: -overlap_permille(t, found[j])) for t in truth]
    owner: dict[int, int] = {}

    def place(i: int, seen: set[int]) -> bool:
        for j in options[i]:
            if j not in seen:
                seen.add(j)
                if j not in owner or place(owner[j], seen):
                    owner[j] = i
                    return True
        return False

    for i in range(len(truth)):
        place(i, set())
    return sorted((i, j) for j, i in owner.items())


def observable(truth: list[dict[str, Any]], found: list[dict[str, Any]]) -> tuple[list[dict[str, Any]], list[dict[str, Any]]]:
    """Real movements, and predictions that do not lie mostly where people agreed that nothing can be judged."""
    hidden = [t for t in truth if t["label"] == UNOBSERVABLE]

    def covered(s: dict[str, Any]) -> bool:
        ms = sum(max(0, min(s["end_ms"], h["end_ms"]) - max(s["start_ms"], h["start_ms"])) for h in hidden)
        return 2 * ms >= s["end_ms"] - s["start_ms"]

    return [t for t in truth if t["label"] not in (UNOBSERVABLE, NO_MOVEMENT)], [f for f in found if f["label"] not in (UNOBSERVABLE, NO_MOVEMENT) and not covered(f)]


def rate(hits: int, total: int) -> dict[str, Any]:
    """A rate in permille with its 95% Wilson interval. It treats movements as independent, so the true uncertainty is larger."""
    if not total:
        return {"count": hits, "of": total, "permille": None, "low": None, "high": None}
    z, p = 1.96, hits / total
    mid, half = p + z * z / (2 * total), z * math.sqrt(p * (1 - p) / total + z * z / (4 * total * total))
    scale = 1 + z * z / total
    return {"count": hits, "of": total, "permille": round(1000 * p), "low": round(1000 * max(0.0, (mid - half) / scale)),
            "high": round(1000 * min(1.0, (mid + half) / scale))}


def score(pairs: list[tuple[list[dict[str, Any]], list[dict[str, Any]]]]) -> dict[str, Any]:
    """pairs: one (truth, found) per recording and hand."""
    n_truth, n_found = sum(len(t) for t, _ in pairs), sum(len(f) for _, f in pairs)
    out: dict[str, Any] = {"movements": n_truth, "predictions": n_found, "by_overlap": {}}
    for minimum in OVERLAPS:
        matched = [(t[i], f[j]) for t, f in pairs for i, j in match(t, f, minimum)]
        named = sum(len(match(t, f, minimum, labels=True)) for t, f in pairs)
        entry = {"missed": rate(n_truth - len(matched), n_truth), "false_alarms": rate(n_found - len(matched), n_found),
                 "f1_permille": round(2000 * len(matched) / (n_truth + n_found)) if n_truth + n_found else None,
                 "f1_with_label_permille": round(2000 * named / (n_truth + n_found)) if n_truth + n_found else None}
        for side in ("start_ms", "end_ms"):
            errors = [abs(t[side] - f[side]) for t, f in matched]
            entry[f"{side[:-3]}_error_median_ms"] = round(statistics.median(errors)) if errors else None
        out["by_overlap"][str(minimum)] = entry
    return out


class Dataset:
    def __init__(self, root: Path):
        self.root, self.hash = root, hashlib.sha256()
        manifest = self.read("manifest.json")
        self.version, self.recordings = manifest.get("dataset_version"), manifest.get("recordings")
        if not isinstance(self.version, str) or not self.version or not isinstance(self.recordings, list) or not self.recordings:
            raise DatasetError("manifest.json: needs dataset_version and recordings")
        split_of: dict[str, str] = {}
        ids: set[str] = set()
        for r in self.recordings:
            if not isinstance(r, dict) or not ID_RE.match(str(r.get("id", ""))) or r["id"] in ids:
                raise DatasetError("manifest.json: every recording needs its own id (letters, digits, - and _)")
            ids.add(r["id"])
            if not PARTICIPANT_RE.match(str(r.get("participant", ""))):
                raise DatasetError(f"{r['id']}: participant must be a code such as P01, never a name")
            if r.get("split") not in ("choose", "report") or type(r.get("duration_ms")) is not int or r["duration_ms"] <= 0:
                raise DatasetError(f"{r['id']}: needs split (choose or report) and a positive duration_ms")
            if not all(isinstance(r.get(k), str) and r[k] for k in ("phone", "condition")):
                raise DatasetError(f"{r['id']}: needs phone and condition")
            if split_of.setdefault(r["participant"], r["split"]) != r["split"]:
                raise DatasetError(f"{r['participant']} is in both splits; the report would then measure people it was tuned on")

    def read(self, name: str) -> Any:
        try:
            raw = (self.root / name).read_bytes()
        except FileNotFoundError as exc:
            raise DatasetError(f"{name}: file is missing") from exc
        self.hash.update(name.encode() + b"\0" + hashlib.sha256(raw).digest())
        try:
            return json.loads(raw)
        except ValueError as exc:
            raise DatasetError(f"{name}: not valid JSON") from exc

    def segments(self, name: str, recording: dict[str, Any], predicted: bool = False) -> dict[str, list[dict[str, Any]]]:
        return lanes(self.read(name), name, recording["duration_ms"], predicted)


def groups(items: list[tuple[dict[str, Any], Any]], key: str) -> dict[str, list[Any]]:
    out: dict[str, list[Any]] = {}
    for recording, pair in items:
        out.setdefault(recording[key], []).append(pair)
    return dict(sorted(out.items()))


def summary(items: list[tuple[dict[str, Any], Any]]) -> dict[str, Any]:
    return {"all": score([p for _, p in items]), **{f"by_{k}": {name: score(pairs) for name, pairs in groups(items, k).items()}
                                                    for k in ("condition", "phone")}}


def agreement(root: Path) -> dict[str, Any]:
    data = Dataset(root)
    items = []
    for r in data.recordings:
        files = sorted(p.name for p in (root / "annotations").glob(f"{r['id']}.*.json"))
        if len(files) != 2:
            raise DatasetError(f"{r['id']}: needs exactly two independent annotations, found {len(files)}")
        first, second = (data.segments(f"annotations/{name}", r) for name in files)
        items += [(r, (observable(first[h], [])[0], observable(second[h], [])[0])) for h in HANDS]
    return {"kind": "annotator_agreement", "dataset_version": data.version, "input_sha256": data.hash.hexdigest(), **summary(items)}


def measure(root: Path, model: str, app_commit: str, split: str, min_confidence: int = 0, sweep: bool = False) -> dict[str, Any]:
    if not ID_RE.match(model):
        raise DatasetError("model: use letters, digits, - and _")
    if sweep and split != "choose":
        raise DatasetError("a sweep is only for the choose split; choosing on the report split makes its result worthless")
    data = Dataset(root)
    recordings = [r for r in data.recordings if r["split"] == split]
    if not recordings:
        raise DatasetError(f"no recording is in the {split} split")
    loaded = [(r, data.segments(f"truth/{r['id']}.json", r), data.segments(f"predictions/{model}/{r['id']}.json", r, True)) for r in recordings]

    def at(limit: int) -> list[tuple[dict[str, Any], Any]]:
        return [(r, observable(t[h], [s for s in f[h] if s["confidence"] >= limit])) for r, t, f in loaded for h in HANDS]

    result = {"kind": "detection", "dataset_version": data.version, "model": model, "app_commit": app_commit, "split": split,
              "min_confidence_permille": min_confidence, "recordings": len(recordings),
              "participants": len({r["participant"] for r in recordings}), "phones": len({r["phone"] for r in recordings}),
              "input_sha256": data.hash.hexdigest(), **summary(at(min_confidence))}
    if sweep:
        result["sweep"] = {str(limit): score([p for _, p in at(limit)])["by_overlap"] for limit in range(0, 1000, 100)}
    return result


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=(__doc__ or "").split("\n")[0])
    sub = parser.add_subparsers(dest="command", required=True)
    sub.add_parser("agreement").add_argument("dataset", type=Path)
    m = sub.add_parser("measure")
    m.add_argument("dataset", type=Path)
    m.add_argument("--model", required=True)
    m.add_argument("--app-commit", required=True)
    m.add_argument("--split", choices=("choose", "report"), required=True)
    m.add_argument("--min-confidence", type=int, default=0)
    m.add_argument("--sweep", action="store_true")
    a = parser.parse_args(argv)
    try:
        report = agreement(a.dataset) if a.command == "agreement" else measure(a.dataset, a.model, a.app_commit, a.split, a.min_confidence, a.sweep)
    except DatasetError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1
    print(json.dumps({**report, "created_at": datetime.now(timezone.utc).isoformat(timespec="seconds")}, indent=2, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
