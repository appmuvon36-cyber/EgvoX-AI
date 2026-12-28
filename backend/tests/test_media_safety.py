"""Media safety before C5: tools without secrets, location tags, late uploads and infected files. Synthetic files only."""
import asyncio
import inspect
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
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


@pytest.mark.skipif(sys.platform != "linux", reason="Linux only")
def test_the_tool_cannot_read_the_server_process(tmp_path):
    """Runs as a normal user, because root may read every process."""
    source = Path(media_tools.__file__).read_text()
    tool = tmp_path / "ffprobe"
    tool.write_text("#!/bin/sh\ntr '\\0' '\\n' < /proc/$PPID/environ\n")
    tool.chmod(0o755)
    script = source + "\nif len(sys.argv) > 1: hide_process_memory()\nprint(asyncio.run(run_tool(['ffprobe'], 10)))\n"

    def run(*args):
        user = {"user": 10001, "group": 10001, "extra_groups": []} if os.getuid() == 0 else {}
        python = shutil.which("python3", path="/usr/bin:/usr/local/bin") or sys.executable
        return subprocess.run([python, "-", *args], input=script, capture_output=True, text=True, cwd="/", check=True,
                              env={"PATH": f"{tmp_path}:/usr/bin:/bin", "DUMMY": "dummy-secret"}, **user).stdout
    for folder in (tmp_path, *tmp_path.parents):
        if folder.is_relative_to(tempfile.gettempdir()) and folder != Path(tempfile.gettempdir()):
            folder.chmod(0o755)
    assert "dummy-secret" in run()  # the attack works without the protection
    hidden = run("hide")
    assert "dummy-secret" not in hidden and "ermission denied" in hidden


def test_the_server_and_the_analysis_worker_hide_their_memory_before_they_start():
    from app import serve
    from workers import capture_analysis
    for entry in (serve.main, capture_analysis.run):
        assert inspect.getsource(entry).split("\n")[1].strip() == "hide_process_memory()"
    assert inspect.getsource(capture_analysis).rstrip().endswith('if __name__ == "__main__":\n    run()')


async def test_hanging_and_flooding_tools_are_stopped(tmp_path, monkeypatch):
    fake_tool(tmp_path, monkeypatch, "exec sleep 60\n")
    with pytest.raises(TimeoutError):
        await media_tools.run_tool(["ffprobe"], timeout=0.3)
    fake_tool(tmp_path, monkeypatch, "exec yes\n")
    for _ in range(5):  # stopping a tool with a full pipe used to hang now and then on Python 3.12
        with pytest.raises(mp.Reject) as caught:
            async with asyncio.timeout(10):
                await mp.probe_file("x")
        assert caught.value.reason == "media_unreadable"


@needs_ffmpeg
async def test_location_is_reported_and_playlists_are_refused(tmp_path):
    def make(name, *options):
        path = str(tmp_path / name)
        subprocess.run(["ffmpeg", "-v", "error", "-f", "lavfi", "-i", "color=c=blue:s=64x64:r=5", "-t", "1", *options, path], check=True)
        return path
    plain, tagged = make("plain.mp4"), make("tagged.mp4", "-metadata", "location=+01.0000+002.0000/")
    assert mp.parse_probe(await mp.probe_file(plain))["contains_location"] is False
    assert mp.parse_probe(await mp.probe_file(tagged))["contains_location"] is True
    playlist = tmp_path / "list.mp4"
    playlist.write_text(f"#EXTM3U\n#EXT-X-TARGETDURATION:1\n#EXTINF:1,\n{plain}\n#EXT-X-ENDLIST\n")
    with pytest.raises(mp.Reject):
        await mp.probe_file(str(playlist))


@needs_ffmpeg
async def test_a_fragmented_android_recording_is_readable(tmp_path):
    """Android writes an empty moov, then moof and mdat pairs, without a global index."""
    path = tmp_path / "fragmented.mp4"
    subprocess.run(["ffmpeg", "-v", "error", "-f", "lavfi", "-i", "testsrc=s=64x64:r=10", "-t", "3", "-c:v", "libx264", "-g", "10", "-movflags",
                    "empty_moov+default_base_moof+frag_keyframe+skip_trailer", str(path)], check=True)
    meta = mp.parse_probe(await mp.probe_file(str(path)))
    assert mp.container_signature_ok(path.read_bytes()[:64], "video/mp4") and b"mfra" not in path.read_bytes()
    assert abs(meta["duration_ms"] - 3000) <= 100 and meta["frame_rate"] == 10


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


async def test_unscanned_files_open_only_for_the_uploader_and_infected_files_for_nobody(monkeypatch):
    user = str(uuid4())

    async def nothing(*_args, **_kwargs):
        return None

    class Link:
        async def signed_download_url(self, *_):
            return "https://local.test/file"
    monkeypatch.setattr(media, "_event", nothing)
    monkeypatch.setattr(media, "_storage", Link)
    monkeypatch.setattr(media, "require_recent_mfa", lambda _actor: None)

    async def ask(scan, purpose):
        class Db:
            async def fetchrow(self, *_):
                return {"id": "v", "object_key": "k", "original_filename": "f", "status": "quarantined", "scan_result": scan, "uploaded_by": user, "org_id": "o"}

            async def fetchval(self, *_):
                return True
        answer = await media.download_url(uuid4(), media.DownloadInput(purpose=purpose, reason="Synthetic check"), None, SimpleNamespace(user_id=user), Db())
        return "url" in answer if isinstance(answer, dict) else answer.status_code
    for purpose in ("owner_review", "qa_review", "vendor_review", "break_glass"):
        assert await ask("infected", purpose) == 403
        assert await ask("clean", purpose) is True
        for scan in ("pending", "unavailable", "error"):
            assert await ask(scan, purpose) == (True if purpose == "owner_review" else 403)
