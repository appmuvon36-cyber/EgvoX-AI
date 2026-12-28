"""Frame measurements of the Capture analysis, on small generated videos."""
import asyncio
import json
import shutil
import subprocess

import numpy as np
import pytest

from domains.capture import analysis
from domains.capture.analysis import ARTEFACT_TYPES, AnalysisError, Params, analyse
from shared.media_tools import stream_tool

pytestmark = pytest.mark.skipif(not shutil.which("ffmpeg"), reason="ffmpeg is not installed")
WIDTH, HEIGHT = 640, 360


def texture(height=HEIGHT, width=WIDTH):
    """A smooth random picture, like a table with objects on it."""
    rough = np.random.default_rng(7).integers(40, 200, (height // 8 + 2, width // 8 + 2)).astype(np.float32)
    big = np.kron(rough, np.ones((8, 8), np.float32))
    return ((big + np.roll(big, 4, 0) + np.roll(big, 4, 1) + np.roll(big, 4, (0, 1))) / 4)[:height, :width].astype(np.uint8)


def ffmpeg(*arguments, data=None):
    subprocess.run(["ffmpeg", "-v", "error", "-y", *map(str, arguments)], input=data, check=True)


def video(path, frames, *options, fps=30, quality=("-c:v", "libx264", "-preset", "ultrafast", "-crf", "12", "-pix_fmt", "yuv420p")):
    height, width = frames[0].shape
    ffmpeg("-f", "rawvideo", "-pix_fmt", "gray", "-s", f"{width}x{height}", "-r", fps, "-i", "pipe:0", *options, *quality, path,
           data=b"".join(f.tobytes() for f in frames))
    return str(path)


async def run(tmp_path, source, sidecar=None, name="out", params=Params()):
    out = tmp_path / name
    out.mkdir()
    result = await analyse(source, sidecar, str(out), params)
    return result, [json.loads(line) for line in (out / "signals.jsonl").read_text().splitlines()], out


def probe(path, entries):
    return json.loads(subprocess.run(["ffprobe", "-v", "error", "-show_entries", entries, "-of", "json", path], capture_output=True, check=True).stdout)


def frame_times(path):
    return sorted(round(float(p["pts_time"]) * 1e6) for p in probe(path, "packet=pts_time")["packets"])


@pytest.mark.parametrize("corner", [(120, 320), (0, 0), (HEIGHT - 40, WIDTH - 40)])
async def test_a_movement_of_100_ms_is_seen_where_and_when_it_happens(tmp_path, corner):
    y, x = corner
    frames = [texture() for _ in range(30)]
    for n in (14, 15, 16):
        frames[n][y:y + 40, x:x + 40] = 255
    _, rows, _ = await run(tmp_path, video(tmp_path / "v.mp4", frames))
    strongest = sorted(rows[1:], key=lambda r: -r["fast"]["motion_max"])[:2]
    assert sorted(r["n"] for r in strongest) == [14, 17]
    assert all(r["fast"]["motion_cell"] == [x // 40, y // 40] for r in strongest)
    quiet = max(r["fast"]["motion_max"] for r in rows[1:] if r["n"] not in (14, 15, 16, 17))
    assert strongest[1]["fast"]["motion_max"] > 10 * max(quiet, 1)


async def test_a_moving_camera_is_reported_as_camera_and_not_as_motion(tmp_path):
    wide = texture(HEIGHT, WIDTH + 400)
    _, rows, _ = await run(tmp_path, video(tmp_path / "v.mp4", [wide[:, n * 8:n * 8 + WIDTH].copy() for n in range(30)]))
    # 8 pixels of 640 to the left per frame.
    assert {tuple(r["fast"]["camera"]) for r in rows[2:]} == {(-125, 0)}
    assert max(r["fast"]["motion_max"] for r in rows[2:]) < 300


async def test_slow_movement_shows_in_the_slow_comparison(tmp_path):
    frames = [texture() for _ in range(40)]
    for n, frame in enumerate(frames):
        left = 200 + n // 2
        frame[100:200, left:left + 60] = 230
    _, rows, _ = await run(tmp_path, video(tmp_path / "v.mp4", frames))
    fast, slow = (float(np.median([r[k]["motion_max"] for r in rows if r[k]])) for k in ("fast", "slow"))
    assert slow > 3 * max(fast, 1)
    assert rows[7]["slow"] is None and rows[8]["slow"]


async def test_light_uses_the_full_range_and_blur_lowers_sharpness(tmp_path):
    black = [np.zeros((HEIGHT, WIDTH), np.uint8)] * 3
    result, rows, _ = await run(tmp_path, video(tmp_path / "black.mp4", black), name="black")
    assert rows[0]["luma"] == [0, 0, 0] and result.summary["repeated_frames"] == 2
    _, rows, _ = await run(tmp_path, video(tmp_path / "white.mp4", [np.full((HEIGHT, WIDTH), 255, np.uint8)] * 3), name="white")
    assert rows[0]["luma"][1] >= 254
    sharp = video(tmp_path / "sharp.mp4", [texture()] * 3)
    ffmpeg("-i", sharp, "-vf", "gblur=sigma=4", tmp_path / "soft.mp4")
    _, one, _ = await run(tmp_path, sharp, name="sharp")
    _, two, _ = await run(tmp_path, str(tmp_path / "soft.mp4"), name="soft")
    assert two[0]["sharpness"] < one[0]["sharpness"] / 2


async def test_frame_times_survive_gaps_and_the_proxy_keeps_them(tmp_path):
    source = video(tmp_path / "v.mp4", [np.roll(texture(), n, 1) for n in range(30)], "-vf", "select='not(between(n,10,14))'", "-fps_mode", "vfr",
                   "-metadata", "title=private")
    result, rows, out = await run(tmp_path, source)
    times = [r["pts_us"] for r in rows]
    assert len(rows) == 25 and times[0] == 0 and times[10] - times[9] == pytest.approx(200_000, abs=100)
    assert result.summary["frame_interval_us"]["over_1_5_median"] == 1
    proxy = frame_times(str(out / "proxy.mp4"))
    assert len(proxy) == len(times) and max(abs(a - b) for a, b in zip(times, proxy)) < 100


async def test_the_proxy_is_small_upright_and_has_no_sound_or_tags(tmp_path):
    upright = video(tmp_path / "v.mp4", [texture(720, 1280)] * 10)
    ffmpeg("-display_rotation", "90", "-i", upright, "-f", "lavfi", "-i", "sine=d=0.3", "-c:v", "copy", "-c:a", "aac",
           "-metadata", "comment=private", tmp_path / "turned.mp4")
    result, _, out = await run(tmp_path, str(tmp_path / "turned.mp4"), params=Params(frame_hz=10))
    data = probe(str(out / "proxy.mp4"), "stream=codec_name,width,height:format_tags")
    assert [(s["codec_name"], s["width"], s["height"]) for s in data["streams"]] == [("h264", 540, 960)]
    assert not {"comment", "encoder", "creation_time"} & set(data["format"].get("tags", {}))
    stills = [a for a in result.artefacts if a.kind == "frame"]
    assert [a.pts_us for a in stills] == pytest.approx([0, 100_000, 200_000, 300_000][:len(stills)], abs=1) and len(stills) >= 3
    assert {(a.kind, a.media_type) for a in result.artefacts} == set(ARTEFACT_TYPES.items())
    assert all((out / a.name).stat().st_size == a.size_bytes for a in result.artefacts)


async def test_the_sidecar_is_compared_and_joined(tmp_path):
    source = video(tmp_path / "v.mp4", [texture()] * 4, fps=25)
    lines = [{"type": "header", "imu": True}]
    lines += [{"type": "frame", "n": n, "t_us": n * 40_000, "pts_us": n * 40_000 + (n == 2) * 500, "exposure_us": 8000 + n} for n in range(4)]
    lines += [{"type": "drop", "t_us": 50_000, "count": 2, "reason": "late"},
              {"type": "imu", "sensor": "gyroscope", "samples": [[10_000, 300_000, 400_000, 0], [70_000, 0, 0, 1_000_000], [75_000, 0, 0, 1_000_000]]},
              {"type": "end", "frames": 4, "duration_ms": 160, "closed": "normal"}]
    sidecar = tmp_path / "sidecar.jsonl"
    sidecar.write_text("".join(json.dumps(line) + "\n" for line in lines))
    result, rows, _ = await run(tmp_path, source, str(sidecar))
    assert result.summary["sidecar"] == {"frames": 4, "frames_match": True, "drops": 2, "closed": "normal", "max_pts_difference_us": 500}
    assert [r["exposure_us"] for r in rows] == [8000, 8001, 8002, 8003]
    assert [r["turn_mrad_s"] for r in rows] == [None, 500, 1000, None]
    sidecar.write_text("".join(json.dumps(line) + "\n" for line in lines[:4]))
    result, rows, _ = await run(tmp_path, source, str(sidecar), name="short")
    assert result.summary["sidecar"]["frames_match"] is False and rows[0]["exposure_us"] is None


async def test_the_same_video_gives_the_same_signals(tmp_path):
    source = video(tmp_path / "v.mp4", [np.roll(texture(), 3 * n, 0) for n in range(12)])
    hashes = [{a.kind: a.sha256 for a in (await run(tmp_path, source, name=str(n)))[0].artefacts}["signals"] for n in range(2)]
    assert hashes[0] == hashes[1]


async def test_broken_files_and_limits_are_final_errors(tmp_path):
    (tmp_path / "text.mp4").write_bytes(b"not a video" * 100)
    with pytest.raises(AnalysisError, match="video_unreadable"):
        await run(tmp_path, str(tmp_path / "text.mp4"), name="a")
    source = video(tmp_path / "v.mp4", [np.roll(texture(), 9 * n, 1) for n in range(30)], "-movflags", "+faststart")
    data = (tmp_path / "v.mp4").read_bytes()
    start = data.index(b"mdat") + 4
    (tmp_path / "zero.mp4").write_bytes(data[:start] + bytes(len(data) - start))
    with pytest.raises(AnalysisError, match="video_undecodable"):
        await run(tmp_path, str(tmp_path / "zero.mp4"), name="b")
    # A file that ends early still gives the frames that can be read, and says that something was wrong.
    (tmp_path / "cut.mp4").write_bytes(data[: start + (len(data) - start) // 2])
    result, rows, _ = await run(tmp_path, str(tmp_path / "cut.mp4"), name="c")
    assert 0 < len(rows) < 30 and result.summary["decoder_messages"] > 0
    with pytest.raises(AnalysisError, match="too_many_frames"):
        await run(tmp_path, source, name="d", params=Params(frame_hz=30, max_frames=5))
    with pytest.raises(AnalysisError, match="output_too_large"):
        await run(tmp_path, source, name="e", params=Params(max_total_bytes=1000))


async def test_cancelling_stops_the_tool(tmp_path, monkeypatch):
    processes = []

    def remember(command, cpu_seconds):
        context = stream_tool(["ffmpeg", "-v", "error", "-re", *command[command.index("-v") + 2:]], cpu_seconds)

        class Wrapper:
            async def __aenter__(self):
                processes.append(await context.__aenter__())
                return processes[0]

            async def __aexit__(self, *error):
                return await context.__aexit__(*error)
        return Wrapper()
    monkeypatch.setattr(analysis, "stream_tool", remember)
    source = video(tmp_path / "v.mp4", [texture()] * 300)
    task = asyncio.create_task(run(tmp_path, source))
    while not processes:
        await asyncio.sleep(0.05)
    await asyncio.sleep(0.3)
    task.cancel()
    with pytest.raises(asyncio.CancelledError):
        await asyncio.wait_for(task, 5)
    assert processes[0]._process.returncode is not None
