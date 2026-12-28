"""Phase 12 annotation rules: schema definitions, data validation, segmentation and exports."""
from pathlib import Path

import pytest

from domains.annotation.rules import SchemaError, definition_sha256, normalize_definition, open_intervals, render_export, segment_ranges, validate_data

ROOT = Path(__file__).resolve().parents[1]
SEG = {"labels": [{"key": "pick", "name_en": "Pick item", "name_id": "Ambil barang"}, {"key": "place"}],
       "attributes": [{"key": "hand", "type": "enum", "options": ["left", "right"], "required": True}], "min_items": 1}


def test_definition_normalized_and_hashed():
    d = normalize_definition(SEG, "segment")
    assert d["labels"][1] == {"key": "place", "name_en": "place", "name_id": "place"} and d["allow_tracks"] is False
    assert definition_sha256(d) == definition_sha256(normalize_definition(SEG, "segment"))


@pytest.mark.parametrize("bad", [{"labels": []}, {"labels": [{"key": "Bad Key"}]}, {"labels": [{"key": "a"}, {"key": "a"}]},
                                 {"labels": [{"key": "a"}], "attributes": [{"key": "x", "type": "enum", "options": []}]},
                                 {"labels": [{"key": "a"}], "attributes": [{"key": "x", "type": "color"}]}])
def test_invalid_definitions(bad):
    with pytest.raises(SchemaError):
        normalize_definition(bad, "segment")


def test_keypoint_types_have_no_tool():
    with pytest.raises(SchemaError):
        normalize_definition(SEG, "keypoint")


def test_segment_validation():
    d = normalize_definition(SEG, "segment")
    ok = {"segments": [{"id": "s1", "label": "pick", "start_ms": 1000, "end_ms": 2000, "attributes": {"hand": "left"}}]}
    assert validate_data(d, ok, 0, 10000, strict=True) == ([], 1)
    bad = {"segments": [{"id": "s1", "label": "jump", "start_ms": 9000, "end_ms": 12000, "attributes": {}},
                        {"id": "s1", "label": "pick", "start_ms": 1, "end_ms": 2, "attributes": {"hand": "up"}}], "boxes": [{"x": 1}]}
    errors, _ = validate_data(d, bad, 0, 10000, strict=True)
    joined = " | ".join(errors)
    for needle in ("unknown label", "inside the task range", "hand is required", "unique id", "invalid value", "boxes are not part"):
        assert needle in joined
    assert validate_data(d, {"segments": []}, 0, 10000, strict=False)[0] == []
    assert "at least 1" in validate_data(d, {"segments": []}, 0, 10000, strict=True)[0][0]


COVER = {"labels": [{"key": k} for k in ("pick", "no_task_movement", "not_observable", "other_movement")], "coverage": "range"}
HANDS = {**COVER, "coverage": "per_hand", "attributes": [{"key": "hand", "type": "enum", "options": ["left", "right", "both"], "required": True}]}


def _seg(start, end, hand=None):
    return {"id": f"{start}-{end}-{hand}", "label": "pick", "start_ms": start, "end_ms": end, "attributes": {"hand": hand} if hand else {}}


def test_a_definition_without_coverage_keeps_its_hash():
    assert "coverage" not in normalize_definition(SEG, "segment")
    assert definition_sha256(normalize_definition({**SEG, "coverage": None}, "segment")) == definition_sha256(normalize_definition(SEG, "segment"))


@pytest.mark.parametrize("bad,geometry", [
    ({**COVER, "coverage": "most"}, "segment"), (COVER, "bbox"), ({**COVER, "labels": COVER["labels"][:3]}, "segment"), ({**COVER, "coverage": "per_hand"}, "segment"),
    ({**HANDS, "attributes": [{**HANDS["attributes"][0], "required": False}]}, "segment"),
    ({**HANDS, "attributes": [{**HANDS["attributes"][0], "options": ["left", "right", "foot"]}]}, "segment")])
def test_coverage_needs_segments_and_the_labels_for_a_moment_without_action(bad, geometry):
    with pytest.raises(SchemaError):
        normalize_definition(bad, geometry)


def test_coverage_refuses_a_submission_with_an_unexplained_moment():
    d = normalize_definition(COVER, "segment")
    data = {"segments": [_seg(6000, 9000), _seg(1000, 4000), _seg(2000, 5000)]}
    errors, _ = validate_data(d, data, 1000, 10000, strict=True)
    assert errors == ["coverage: 5000 to 6000 ms has no segment", "coverage: 9000 to 10000 ms has no segment"]
    assert validate_data(d, data, 1000, 10000, strict=False)[0] == errors  # the autosave already tells the annotator
    data["segments"] += [_seg(5000, 6000), _seg(9000, 10000)]
    assert validate_data(d, data, 1000, 10000, strict=True) == ([], 5)
    assert "0 to 1000 ms" in validate_data(d, {"segments": []}, 0, 1000, strict=True)[0][0]


def test_coverage_per_hand_checks_each_hand_alone():
    d = normalize_definition(HANDS, "segment")
    assert open_intervals(d, [_seg(0, 1000, "left"), _seg(400, 600, "both")], 0, 1000) == [("right", 0, 400), ("right", 600, 1000)]
    assert open_intervals(d, [_seg(0, 1000, "both")], 0, 1000) == []


def test_coverage_survives_broken_items_and_limits_its_messages():
    d = normalize_definition(HANDS, "segment")
    errors, _ = validate_data(d, {"segments": ["x", {"start_ms": "0", "end_ms": 5}, {"start_ms": 0, "end_ms": 5, "attributes": "x"}]}, 0, 1000, strict=True)
    assert any(e.startswith("coverage: left hand, 0 to 1000") for e in errors)
    many = {"segments": [_seg(n * 10, n * 10 + 5, "both") for n in range(100)]}
    assert sum(e.startswith("coverage") for e in validate_data(d, many, 0, 1000, strict=True)[0]) == 21


def test_tracking_boxes_need_track_ids_and_normalized_geometry():
    d = normalize_definition({"labels": [{"key": "cup"}], "allow_tracks": True}, "bbox")
    good = {"boxes": [{"id": "b1", "label": "cup", "frame_ms": 500, "x": 0.1, "y": 0.2, "w": 0.3, "h": 0.4, "track_id": "t1"}]}
    assert validate_data(d, good, 0, 1000, strict=True)[0] == []
    errors, _ = validate_data(d, {"boxes": [{"id": "b1", "label": "cup", "frame_ms": 500, "x": 0.9, "y": 0.2, "w": 0.3, "h": 0.4}]}, 0, 1000, strict=True)
    assert any("normalized" in e for e in errors) and any("track_id" in e for e in errors)


def test_captions_and_classifications():
    cap = normalize_definition({}, "caption")
    assert validate_data(cap, {"captions": [{"start_ms": 0, "end_ms": 500, "text": "Hands restock a shelf"}]}, 0, 1000, strict=True)[0] == []
    cls = normalize_definition({"labels": [{"key": "kitchen"}]}, "classification")
    assert validate_data(cls, {"classifications": [{"label": "kitchen"}]}, 0, 1000, strict=True)[0] == []


def test_segmentation():
    assert segment_ranges(95000, 30) == [(0, 30000), (30000, 60000), (60000, 90000), (90000, 95000)]
    assert segment_ranges(60500, 30) == [(0, 30000), (30000, 60500)]
    assert segment_ranges(12000, None) == [(0, 12000)]
    with pytest.raises(ValueError):
        segment_ranges(0, 30)


def test_exports_are_deterministic_and_csv_safe():
    tasks = [{"task_id": "t1", "media_version_id": "v1", "start_ms": 0, "end_ms": 1000,
              "data": {"captions": [{"start_ms": 0, "end_ms": 500, "text": "=HYPERLINK(\"x\")"}]}}]
    content, media_type, items = render_export("csv", {"service_type": "video_captioning"}, tasks)
    assert media_type == "text/csv" and items == 1 and "'=HYPERLINK" in content
    j1 = render_export("json", {"v": 1}, tasks)[0]
    assert j1 == render_export("json", {"v": 1}, tasks)[0] and '"format": "egvox.annotation.v1"' in j1
    assert render_export("jsonl", {}, tasks)[0].count("\n") == 1


def test_router_contracts():
    src = (ROOT / "domains/annotation/api/router.py").read_text()
    for route in ('"/annotation/projects/{project_id}/tasks"', '"/annotation/tasks/{task_id}/draft"', '"/annotation/tasks/{task_id}/submit"',
                  '"/annotation/tasks/{task_id}/reviews"', '"/annotation/projects/{project_id}/exports"', '"/annotation/tasks/{task_id}/media-url"'):
        assert route in src
    for command in ("annotation.task.submit", "annotation.task.review"):
        assert command in src
    sql = (ROOT.parent / "supabase/migrations/20261201000100_phase12_annotation_workspace.sql").read_text().lower()
    for invariant in ("only qa-accepted media can be annotated", "annotators cannot review their own output", "revision limit reached",
                      "annotators need a funded annotator work order", "from public,anon,authenticated"):
        assert invariant in sql
