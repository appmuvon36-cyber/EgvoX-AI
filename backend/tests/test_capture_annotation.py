"""Capture C9: an accepted recording is annotated by a person in the Phase 12 workspace, and full coverage is enforced there. Synthetic data only."""
import json
from uuid import uuid4

import asyncpg
import pytest

from domains.annotation.rules import COVERAGE_LABELS, definition_sha256, normalize_definition
from test_capture_devices import needs_db, world  # noqa: F401
from test_capture_qa import Bench
from test_capture_tasks import key, lab  # noqa: F401
from test_capture_uploads import desk, make_video, needs_ffmpeg, sidecar  # noqa: F401

pytestmark = [needs_db, needs_ffmpeg]
DEFINITION = normalize_definition({"labels": [{"key": k} for k in ("pick", *COVERAGE_LABELS)], "coverage": "per_hand",
                                   "attributes": [{"key": "hand", "type": "enum", "options": ["left", "right", "both"], "required": True}]}, "segment")


def seg(start, end, label, hand):
    return {"id": str(uuid4()), "label": label, "start_ms": start, "end_ms": end, "attributes": {"hand": hand}}


async def test_an_accepted_recording_is_annotated_without_an_unexplained_moment(desk, tmp_path):  # noqa: F811
    b = await Bench(desk.lab, desk.workers).begin(make_video(tmp_path / "v.mp4"))
    raw, staff = b.lab.raw, b.lab.staff.user
    schema, version, project, task = (str(uuid4()) for _ in range(4))
    # The organization and the project of the test Work Order have its id.
    await raw("insert into public.annotation_schemas(id,organization_id,project_id,name,service_type,created_by) values($1::uuid,$2::uuid,$2::uuid,'Test','hand_object_interaction',$3::uuid)",
              schema, b.wo, staff)
    await raw("insert into public.annotation_schema_versions(id,schema_id,version,definition,definition_sha256,created_by) values($1::uuid,$2::uuid,1,$3::jsonb,$4,$5::uuid)",
              version, schema, json.dumps(DEFINITION), definition_sha256(DEFINITION), staff)
    await raw("""insert into public.annotation_projects(id,organization_id,project_id,title,service_type,schema_id,revision_limit,review_sla_hours,created_by,status)
      values($1::uuid,$2::uuid,$2::uuid,'Test','hand_object_interaction',$3::uuid,1,24,$4::uuid,'active')""", project, b.wo, schema, staff)
    media = await b.lab.pool.fetchrow("""select v.id::text,v.media_file_id::text file,v.duration_ms from public.media_file_versions v
      join public.capture_recordings r on r.media_file_id=v.media_file_id where r.id=$1::uuid""", b.id)

    async def create():
        # Not as a replica, so the source rule of Phase 12 runs.
        async with b.lab.pool.acquire() as c, c.transaction():
            await c.execute("""insert into public.annotation_tasks(id,annotation_project_id,organization_id,project_id,schema_version_id,media_file_id,media_version_id,
              start_ms,end_ms,status,revision_limit,created_by) values($1::uuid,$2::uuid,$3::uuid,$3::uuid,$4::uuid,$5::uuid,$6::uuid,0,$7,'ready',1,$8::uuid)""",
                            task, project, b.wo, version, media["file"], media["id"], media["duration_ms"], staff)

    with pytest.raises(asyncpg.CheckViolationError, match="only QA-accepted"):
        await create()
    await b.review()
    assert (await b.decide("accepted")).status_code == 201
    await create()

    annotator = await b.lab.contributor()
    await b.lab.pool.execute("insert into public.user_role_assignments(user_id,role_id,status) values($1::uuid,'freelancer_annotator','active')", annotator.user)
    await raw("update public.annotation_tasks set status='assigned',annotator_user_id=$2::uuid,annotator_work_order_id=$3::uuid,milestone_sequence=1 where id=$1::uuid",
              task, annotator.user, b.wo)
    end, half = media["duration_ms"], media["duration_ms"] // 2

    async def submit(*segments):
        r = await annotator.call("PUT", f"/annotation/tasks/{task}/draft", {"data": {"segments": list(segments)}})
        assert r.status_code == 200, r.text
        return r.json()["validation"], await annotator.call("POST", f"/annotation/tasks/{task}/submit", key=key())

    hints, refused = await submit(seg(0, end, "pick", "left"), seg(0, half, "pick", "right"))
    assert hints == [f"coverage: right hand, {half} to {end} ms has no segment"]
    assert refused.status_code == 422 and refused.json()["error"]["details"]["errors"] == hints
    assert await b.lab.pool.fetchval("select count(*) from public.annotation_submissions where task_id=$1::uuid", task) == 0

    hints, sent = await submit(seg(0, end, "pick", "left"), seg(0, half, "pick", "right"), seg(half, end, "not_observable", "right"))
    assert hints == [] and sent.status_code == 200, sent.text
    row = await b.lab.pool.fetchrow("select submitted_by::text,item_count from public.annotation_submissions where task_id=$1::uuid", task)
    assert (row["submitted_by"], row["item_count"]) == (annotator.user, 3)
