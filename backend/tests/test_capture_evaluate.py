"""The evaluation tool of CAPTURE_EVALUATION_PROTOCOL.md, on synthetic segments only."""
import importlib.util
import itertools
import json
import random
from pathlib import Path

import pytest

spec = importlib.util.spec_from_file_location("capture_evaluate", Path(__file__).resolve().parents[1] / "scripts/capture_evaluate.py")
ev = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ev)


def seg(start, end, hand="left", label="grasp", confidence=900):
    return {"hand": hand, "label": label, "start_ms": start, "end_ms": end, "confidence": confidence}


def dataset(root, recordings=None, truth=(), found=(), notes=((), ())):
    recordings = recordings or [{"id": "r1", "participant": "P01", "phone": "Phone A", "condition": "baseline", "split": "report", "duration_ms": 10_000}]
    for folder in ("truth", "annotations", "predictions/m1"):
        (root / folder).mkdir(parents=True)
    (root / "manifest.json").write_text(json.dumps({"dataset_version": "v1", "recordings": recordings}))
    for r in recordings:
        for name, segments in ((f"truth/{r['id']}", truth), (f"predictions/m1/{r['id']}", found),
                               (f"annotations/{r['id']}.a", notes[0]), (f"annotations/{r['id']}.b", notes[1])):
            (root / f"{name}.json").write_text(json.dumps({"segments": list(segments)}))
    return root


def test_missed_movements_and_false_alarms_are_counted_per_hand(tmp_path):
    root = dataset(tmp_path, truth=[seg(0, 1000, "both"), seg(2000, 3000)], found=[seg(0, 1000), seg(5000, 6000, "right")])
    result = ev.measure(root, "m1", "abc", "report")["all"]
    assert (result["movements"], result["predictions"]) == (3, 2)
    top = result["by_overlap"]["500"]
    assert (top["missed"]["count"], top["missed"]["of"], top["false_alarms"]["count"]) == (2, 3, 1)


def test_one_long_prediction_does_not_cover_two_movements():
    assert len(ev.match([seg(0, 1000), seg(1000, 2000)], [seg(0, 2000)], 500)) == 1


def test_matching_is_the_largest_possible():
    rng = random.Random(5)
    for _ in range(300):
        def some(n):
            return [seg(a, a + rng.randint(1, 60)) for a in (rng.randrange(100) for _ in range(n))]
        truth, found = some(rng.randint(0, 5)), some(rng.randint(0, 5))
        small, big, flip = (truth, found, False) if len(truth) <= len(found) else (found, truth, True)
        best = max(sum(ev.overlap_permille(s, big[j]) >= 250 for s, j in zip(small, order, strict=True))
                   for order in itertools.permutations(range(len(big)), len(small)))
        assert len(ev.match(truth, found, 250)) == best, flip


def test_label_counts_only_in_the_labelled_score():
    entry = ev.score([([seg(0, 1000, label="press")], [seg(100, 900, label="grasp")])])["by_overlap"]["500"]
    assert (entry["f1_permille"], entry["f1_with_label_permille"]) == (1000, 0)
    assert (entry["start_error_median_ms"], entry["end_error_median_ms"]) == (100, 100)


def test_unobservable_time_is_neither_a_miss_nor_a_false_alarm(tmp_path):
    truth = [seg(0, 1000, label="not_observable"), seg(1000, 2000, label="no_task_movement"), seg(3000, 4000)]
    root = dataset(tmp_path, truth=truth, found=[seg(200, 900), seg(1200, 1900), seg(3000, 4000)])
    entry = ev.measure(root, "m1", "abc", "report")["all"]["by_overlap"]["500"]
    assert entry["missed"]["count"] == 0 and entry["false_alarms"]["count"] == 1  # only the one during rest


def test_rates_carry_their_interval():
    assert ev.rate(0, 0)["permille"] is None
    small, large = ev.rate(1, 10), ev.rate(100, 1000)
    assert small["permille"] == large["permille"] == 100
    assert small["high"] - small["low"] > large["high"] - large["low"] and 0 <= small["low"] < 100 < small["high"]


def test_confidence_limit_and_sweep(tmp_path):
    rec = {"id": "r1", "participant": "P01", "phone": "Phone A", "condition": "baseline", "split": "choose", "duration_ms": 10_000}
    root = dataset(tmp_path, [rec], truth=[seg(0, 1000), seg(2000, 3000)], found=[seg(0, 1000, confidence=300), seg(2000, 3000, confidence=800)])
    assert ev.measure(root, "m1", "abc", "choose", 500)["all"]["by_overlap"]["500"]["missed"]["count"] == 1
    sweep = ev.measure(root, "m1", "abc", "choose", sweep=True)["sweep"]
    assert [sweep[k]["500"]["missed"]["count"] for k in ("300", "400", "900")] == [0, 1, 2]


def test_results_are_split_by_condition_and_phone(tmp_path):
    recs = [{"id": f"r{i}", "participant": f"P0{i}", "phone": f"Phone {i}", "condition": c, "split": "report", "duration_ms": 5000}
            for i, c in enumerate(("baseline", "dim_light"), 1)]
    root = dataset(tmp_path, recs, truth=[seg(0, 1000)], found=[seg(0, 1000)])
    (root / "predictions/m1/r2.json").write_text('{"segments": []}')
    result = ev.measure(root, "m1", "abc", "report")
    missed = {k: v["by_overlap"]["500"]["missed"]["count"] for k, v in result["by_condition"].items()}
    assert missed == {"baseline": 0, "dim_light": 1} and set(result["by_phone"]) == {"Phone 1", "Phone 2"}


def test_agreement_compares_the_two_annotations(tmp_path):
    root = dataset(tmp_path, notes=([seg(0, 1000), seg(2000, 3000)], [seg(0, 1000)]))
    assert ev.agreement(root)["all"]["by_overlap"]["500"]["f1_permille"] == 667
    (root / "annotations/r1.b.json").unlink()
    with pytest.raises(ev.DatasetError, match="exactly two"):
        ev.agreement(root)


def test_bad_data_sets_are_refused(tmp_path):
    def rec(**changes):
        return {"id": "r1", "participant": "P01", "phone": "A", "condition": "baseline", "split": "report", "duration_ms": 1000, **changes}
    cases = [([rec(participant="Budi")], (), "never a name"), ([rec(), rec(id="r2", split="choose")], (), "both splits"), ([rec(), rec()], (), "own id"),
             ([rec(id="../x")], (), "own id"), ([rec()], [seg(0, 2000)], "integer times"), ([rec()], [seg(0, 10, hand="foot")], "needs a hand")]
    for i, (recordings, truth, message) in enumerate(cases):
        root = tmp_path / str(i)
        root.mkdir()
        (root / "truth").mkdir()
        (root / "manifest.json").write_text(json.dumps({"dataset_version": "v1", "recordings": recordings}))
        (root / "truth/r1.json").write_text(json.dumps({"segments": list(truth)}))
        with pytest.raises(ev.DatasetError, match=message):
            ev.measure(root, "m1", "abc", "report")


def test_missing_predictions_and_a_sweep_on_the_report_split_are_errors(tmp_path, capsys):
    root = dataset(tmp_path, truth=[seg(0, 1000)])
    with pytest.raises(ev.DatasetError, match="report split"):
        ev.measure(root, "m1", "abc", "report", sweep=True)
    (root / "predictions/m1/r1.json").unlink()
    assert ev.main(["measure", str(root), "--model", "m1", "--app-commit", "abc", "--split", "report"]) == 1
    assert "missing" in capsys.readouterr().err


def test_command_line_report(tmp_path, capsys):
    root = dataset(tmp_path, truth=[seg(0, 1000)], found=[seg(0, 1000)])
    assert ev.main(["measure", str(root), "--model", "m1", "--app-commit", "abc", "--split", "report"]) == 0
    first = json.loads(capsys.readouterr().out)
    assert first["participants"] == 1 and first["created_at"] and first["input_sha256"] == ev.measure(root, "m1", "abc", "report")["input_sha256"]
