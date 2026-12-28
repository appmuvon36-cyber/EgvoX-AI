"""Media safety before C5: tools without secrets, location tags, late uploads and infected files. Synthetic files only."""
import os
import shutil
import subprocess
from types import SimpleNamespace
from uuid import uuid4

import pytest

from domains.media.api import router as media
from shared import media_tools
from test_media_queue import add_version, as_worker, db, needs_db  # noqa: F401
from workers import media_pipeline as mp

needs_ffmpeg = pytest.mark.skipif(not shutil.which("ffmpeg"), reason="ffmpeg is not installed")


def fake_tool(tmp_path, monkeypatch, script):
    tool = tmp_path / "ffprobe"
    tool.write_text("#!/bin/sh\n" + script)
    tool.chmod(0o755)
    monkeypatch.setenv("PATH", f"{tmp_path}:{os.environ['PATH']}")


async def test_the_tool_sees_no_server_secret(tmp_path, monkeypatch):
    fake_tool(tmp_path, monkeypatch, "env\nulimit -c\n")
    monkeypatch.setenv("SUPABASE_SERVICE_ROLE_KEY", "dummy-secret")
    code, out, _ = await media_tools.run_tool(["ffprobe"], timeout=10)
    names = {line.split("=")[0] for line in out.decode().splitlines() if "=" in line}
    assert code == 0 and b"dummy-secret" not in out and names <= {"PATH", "LC_ALL", "PWD", "SHLVL", "_", "OLDPWD"}


async def test_hanging_and_flooding_tools_are_stopped(tmp_path, monkeypatch):
    fake_tool(tmp_path, monkeypatch, "exec sleep 60\n")
    with pytest.raises(TimeoutError):
        await media_tools.run_tool(["ffprobe"], timeout=0.3)
    fake_tool(tmp_path, monkeypatch, "exec yes\n")
    with pytest.raises(mp.Reject) as caught:
        await mp.ffprobe("x")
    assert caught.value.reason == "media_unreadable"


@needs_ffmpeg
async def test_location_is_reported_and_playlists_are_refused(tmp_path):
    def make(name, *options):
        path = str(tmp_path / name)
        subprocess.run(["ffmpeg", "-v", "error", "-f", "lavfi", "-i", "color=c=blue:s=64x64:r=5", "-t", "1", *options, path], check=True)
        return path
    plain, tagged = make("plain.mp4"), make("tagged.mp4", "-metadata", "location=+01.0000+002.0000/")
    assert (await mp.ffprobe(plain))["contains_location"] is False
    assert (await mp.ffprobe(tagged))["contains_location"] is True
    playlist = tmp_path / "list.mp4"
    playlist.write_text(f"#EXTM3U\n#EXT-X-TARGETDURATION:1\n#EXTINF:1,\n{plain}\n#EXT-X-ENDLIST\n")
    with pytest.raises(mp.Reject):
        await mp.ffprobe(str(playlist))


def test_location_tags_and_telemetry_tracks():
    for data in ({"format": {"tags": {"com.apple.quicktime.location.ISO6709": "x"}}}, {"streams": [{"tags": {"GPSLatitude": "1"}}]},
                 {"streams": [{"codec_tag_string": "gpmd"}]}):
        assert mp.contains_location(data)
    assert not mp.contains_location({"format": {"tags": {"creation_time": "x", "encoder": "y"}}, "streams": [{"codec_tag_string": "avc1"}]})


@needs_db
async def test_a_cancelled_upload_is_purged_again_after_its_token_ends(db):  # noqa: F811
    session = await db.fetchval("select upload_session_id from public.media_file_versions where id=$1", await add_version(db))
    await db.execute("update public.media_upload_sessions set status='canceled',updated_at=now() where id=$1", session)
    await as_worker(db)
    for _ in range(2):
        await mp.enqueue_due(db)
    jobs = await db.fetch("""select j.available_at-s.expires_at wait,j.status from public.media_processing_jobs j
      join public.media_upload_sessions s on s.id=j.upload_session_id where s.id=$1""", session)
    assert [(j["wait"].total_seconds(), j["status"]) for j in jobs] == [(mp.LATE_UPLOAD_HOURS * 3600, "queued")]
    assert await mp.claim(db, uuid4()) is None


async def test_nobody_downloads_an_infected_file(monkeypatch):
    events = []

    async def record(*_args, **kwargs):
        events.append(_args[2])
    monkeypatch.setattr(media, "_event", record)
    user = str(uuid4())

    class Db:
        async def fetchrow(self, *_):
            return {"id": "v", "object_key": "k", "original_filename": "f", "status": "rejected", "scan_result": "infected", "uploaded_by": user, "org_id": "o"}
    for purpose in ("owner_review", "qa_review", "break_glass"):
        answer = await media.download_url(uuid4(), media.DownloadInput(purpose=purpose, reason="Synthetic check"), None, SimpleNamespace(user_id=user), Db())
        assert answer.status_code == 403 and b"malware scan" in answer.body
    assert events == ["download_denied"] * 3
