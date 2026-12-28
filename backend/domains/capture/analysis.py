"""Measure every frame of a Capture video and make the light copies for annotation (CAPTURE_ENGINE_DESIGN.md §11.4, phase C8).

Works on local files only: no database, no storage, no network. It reports measurements and never judges a recording; limits belong
to the QA policy. Motion is what is left after the shift of the whole picture is removed. Turning, zooming and walking also leave
motion, so a high value means "look here", not "a hand moved".
"""
from __future__ import annotations

import asyncio
import hashlib
import json
import os
from collections import deque
from dataclasses import dataclass
from typing import Any, Iterator

import numpy as np

from shared.media_tools import INPUT_OPTIONS, run_tool, stream_tool

ANALYSIS_VERSION = 1  # change it whenever the same input can give another signals.jsonl
SIGNAL_LONG_SIDE = 640
CELL = 20  # pixels of the half-size picture, so one cell is 1/16 of the long side
SLOW_SECONDS = 0.25  # slow movement hardly changes neighbouring frames, so each frame is also compared with an older one
BATCH = 16
ARTEFACT_TYPES = {"signals": "application/x-ndjson", "proxy": "video/mp4", "frame": "image/jpeg"}  # kind and media type
MOSTLY_UNDECODABLE = 69  # ffmpeg's exit code when more than two thirds of the frames fail


class AnalysisError(RuntimeError):
    """The file itself is the problem, so another attempt gives the same result. Any other exception may be transient."""

    def __init__(self, reason: str):
        super().__init__(reason)
        self.reason = reason


@dataclass(frozen=True)
class Params:
    proxy_long_side: int = 960
    frame_hz: float | None = None  # still pictures for model inference (C9); none until a model needs them
    frame_long_side: int = 1280
    max_frames: int = 198  # the worker accepts 200 files per recording
    max_total_bytes: int = 2 * 1024**3  # all artefacts together
    timeout_seconds: float = 3 * 3600
    cpu_seconds: int = 4 * 3600
    threads: int = 2


@dataclass(frozen=True)
class Artefact:
    kind: str  # signals, proxy or frame
    name: str  # path below the output folder
    media_type: str
    size_bytes: int
    sha256: str
    pts_us: int | None = None


@dataclass(frozen=True)
class Analysis:
    version: int
    artefacts: list[Artefact]
    summary: dict[str, Any]


class Picture:
    """One frame in the forms that the comparisons need."""

    def __init__(self, luma: np.ndarray, window: np.ndarray):
        half = luma[: luma.shape[0] // 2 * 2, : luma.shape[1] // 2 * 2].astype(np.float32)
        self.half = (half[::2, ::2] + half[1::2, ::2] + half[::2, 1::2] + half[1::2, 1::2]) / 4
        self.spectrum = np.fft.rfft2((self.half - self.half.mean()) * window)


def camera_shift(old: Picture, new: Picture) -> tuple[int, int]:
    """(dy, dx) in pixels of the half-size picture, by phase correlation."""
    cross = new.spectrum * np.conj(old.spectrum)
    surface = np.fft.irfft2(cross / (np.abs(cross) + 1e-3), s=old.half.shape)
    y, x = np.unravel_index(int(np.argmax(surface)), surface.shape)
    height, width = surface.shape
    return int(y) - height if y > height // 2 else int(y), int(x) - width if x > width // 2 else int(x)


def cell_motion(old: Picture, new: Picture, shift: tuple[int, int]) -> np.ndarray:
    """Mean change of luma per cell after moving the old picture by `shift`. Areas that were not in the old picture count as no change."""
    (dy, dx), (height, width) = shift, new.half.shape
    change = np.zeros((-(-height // CELL) * CELL, -(-width // CELL) * CELL), np.float32)
    top, left = max(dy, 0), max(dx, 0)
    bottom, right = height + min(dy, 0), width + min(dx, 0)
    part = new.half[top:bottom, left:right] - old.half[top - dy:bottom - dy, left - dx:right - dx]
    part -= np.median(part[::4, ::4])  # automatic exposure changes the whole picture
    change[top:bottom, left:right] = part
    # Averaging 2 x 2 pixels before the absolute value removes most sensor noise.
    pooled = np.abs(change[::2, ::2] + change[1::2, ::2] + change[::2, 1::2] + change[1::2, 1::2]) / 4
    size = CELL // 2
    return pooled.reshape(pooled.shape[0] // size, size, pooled.shape[1] // size, size).mean(axis=(1, 3))


def compare(old: Picture, new: Picture) -> dict[str, Any]:
    """Camera shift in 1/10,000 of the long side; motion in 1/100 luma levels: the strongest cell, its place and the median cell."""
    still, shift = cell_motion(old, new, (0, 0)), camera_shift(old, new)
    cells = still
    if shift != (0, 0):
        moved = cell_motion(old, new, shift)
        # A large moving object can win the correlation. Keep the shift only when most of the picture agrees with it.
        if min(new.half.shape) // 2 > max(abs(shift[0]), abs(shift[1])) and np.median(moved) < np.median(still):
            cells = moved
        else:
            shift = (0, 0)
    long_side, best = max(new.half.shape), int(np.argmax(cells))
    return {"camera": [round(10_000 * shift[1] / long_side), round(10_000 * shift[0] / long_side)],
            "motion_max": round(100 * float(cells.flat[best])), "motion_cell": [best % cells.shape[1], best // cells.shape[1]],
            "motion_median": round(100 * float(np.median(cells)))}


@dataclass(frozen=True)
class Record:
    """One frame. The text is ready for the file, because an hour of video has about 100,000 of these in memory."""

    text: str
    luma: int
    sharpness: int
    repeat: bool
    fast: int | None
    slow: int | None


class FrameMeter:
    """Turns luma pictures, in order, into one record each."""

    def __init__(self, height: int, width: int, slow_frames: int):
        self.shape = (height, width)
        self.window = np.outer(np.hanning(height // 2), np.hanning(width // 2)).astype(np.float32)
        self.past: deque[Picture] = deque(maxlen=max(1, slow_frames))
        self.last_raw: bytes | None = None

    def measure(self, raws: list[bytes]) -> list[Record]:
        return [self._one(raw) for raw in raws]

    def _one(self, raw: bytes) -> Record:
        luma = np.frombuffer(raw, np.uint8).reshape(self.shape)
        share = np.cumsum(np.bincount(luma.ravel(), minlength=256)) / luma.size
        signed = luma.astype(np.int16)
        edges = 4 * signed[1:-1, 1:-1] - signed[:-2, 1:-1] - signed[2:, 1:-1] - signed[1:-1, :-2] - signed[1:-1, 2:]
        picture = Picture(luma, self.window)
        fast = compare(self.past[-1], picture) if self.past else None
        slow = compare(self.past[0], picture) if len(self.past) == self.past.maxlen else None
        values = {"luma": [int(np.searchsorted(share, p)) for p in (0.05, 0.5, 0.95)],
                  "sharpness": round(float(edges.astype(np.float32).var())),
                  "repeat": raw == self.last_raw, "fast": fast, "slow": slow}
        self.past.append(picture)
        self.last_raw = raw
        return Record(json.dumps(values, separators=(",", ":"))[1:-1], values["luma"][1], values["sharpness"], values["repeat"],
                      fast["motion_max"] if fast else None, slow["motion_max"] if slow else None)


def read_sidecar(path: str) -> dict[str, Any]:
    """The parts of a validated sidecar that are compared with the video. It comes from the phone, so it proves nothing by itself."""
    times, exposures, turns, drops, closed = [], [], [], 0, None
    with open(path, "rb") as file:
        for raw in file:
            if not raw.endswith(b"\n"):
                break
            line = json.loads(raw)
            if line["type"] == "frame":
                times.append((line["t_us"], line["pts_us"]))
                exposures.append(line["exposure_us"])
            elif line["type"] == "drop":
                drops += line.get("count") or 0
            elif line["type"] == "imu" and line["sensor"] == "gyroscope":
                turns += [(s[0], s[1] ** 2 + s[2] ** 2 + s[3] ** 2) for s in line["samples"]]
            elif line["type"] == "end":
                closed = line["closed"]
    return {"times": times, "exposures": exposures, "turns": turns, "drops": drops, "closed": closed}


def turn_speeds(times: list[tuple[int, int]], turns: list[tuple[int, int]]) -> list[int | None]:
    """Root mean square of the gyroscope speed between the previous frame and this one, in milliradians per second."""
    speeds: list[int | None] = []
    position, previous = 0, -1
    for t_us, _ in times:
        total = count = 0
        while position < len(turns) and turns[position][0] <= t_us:
            if turns[position][0] > previous:
                total, count = total + turns[position][1], count + 1
            position += 1
        speeds.append(round((total / count) ** 0.5 / 1000) if count else None)
        previous = t_us
    return speeds


def _spread(values: list[int]) -> list[int] | None:
    return [round(float(v)) for v in np.percentile(values, [5, 50, 95, 100])] if values else None


def summarize(records: list[Record], pts: list[int], sidecar: dict[str, Any] | None) -> dict[str, Any]:
    gaps = [b - a for a, b in zip(pts, pts[1:])]
    usual = round(float(np.median(gaps))) if gaps else None
    summary: dict[str, Any] = {
        "analysis_version": ANALYSIS_VERSION, "frames": len(records), "last_pts_us": pts[-1],
        "frame_interval_us": {"median": usual, "max": max(gaps, default=None), "over_1_5_median": sum(2 * g > 3 * usual for g in gaps) if gaps else 0},
        "repeated_frames": sum(r.repeat for r in records),
        # Each list is the 5th, 50th and 95th percentile and the maximum.
        "luma_median": _spread([r.luma for r in records]), "sharpness": _spread([r.sharpness for r in records]),
        "motion_fast": _spread([r.fast for r in records if r.fast is not None]),
        "motion_slow": _spread([r.slow for r in records if r.slow is not None]), "sidecar": None}
    if sidecar:
        declared = [t[1] for t in sidecar["times"]]
        same = len(declared) == len(pts)
        summary["sidecar"] = {"frames": len(declared), "frames_match": same, "drops": sidecar["drops"], "closed": sidecar["closed"],
                              "max_pts_difference_us": max(abs(a - b) for a, b in zip(declared, pts)) if same else None}
    return summary


def _fit(long_side: int, divisor: int = 2) -> str:
    """Scale down, never up, to even sizes."""
    side = f"trunc(iw*min(1,{long_side}/max(iw,ih))/{divisor})*{divisor}"
    return f"scale=w='{side}':h='{side.replace('iw*', 'ih*', 1)}'"


def build_command(video: str, out_dir: str, params: Params) -> list[str]:
    parts = 2 + bool(params.frame_hz)
    graph = [f"[0:v:0]setpts=PTS-STARTPTS,split={parts}[s0][s1]" + ("[s2]" if parts == 3 else ""),
             f"[s0]{_fit(SIGNAL_LONG_SIDE)}:flags=area:out_range=full,format=gray,split=2[luma][times]",
             f"[s1]{_fit(params.proxy_long_side)},format=yuv420p[proxy]"]
    exact = ["-fps_mode", "passthrough", "-enc_time_base", "1:1000000", "-map_metadata", "-1", "-map_chapters", "-1", "-fflags", "+bitexact"]
    outputs = ["-map", "[luma]", *exact, "-c:v", "wrapped_avframe", "-strict", "-1", "-f", "yuv4mpegpipe", "pipe:1",
               "-map", "[times]", *exact, "-c:v", "rawvideo", "-f", "framecrc", os.path.join(out_dir, "times.txt"),
               "-map", "[proxy]", *exact, "-c:v", "libx264", "-preset", "veryfast", "-crf", "27", "-flags:v", "+bitexact",
               "-force_key_frames", "expr:gte(t,n_forced)", "-threads", str(params.threads), "-movflags", "+faststart",
               "-video_track_timescale", "90000", os.path.join(out_dir, "proxy.mp4")]
    if params.frame_hz:
        graph.append(f"[s2]select='isnan(prev_selected_t)+gte(t-prev_selected_t,{1 / params.frame_hz:.6f})',{_fit(params.frame_long_side)},"
                     "format=yuvj420p[stills]")
        outputs += ["-map", "[stills]", *exact, "-c:v", "mjpeg", "-q:v", "3", "-frames:v", str(params.max_frames + 1), "-frame_pts", "1",
                    "-f", "image2", os.path.join(out_dir, "frames", "%012d.jpg")]
    return ["ffmpeg", "-nostdin", "-v", "error", "-y", "-threads", str(params.threads), *INPUT_OPTIONS, "-i", video,
            "-filter_complex_threads", str(params.threads), "-filter_complex", ";".join(graph), *outputs]


async def _probe(video: str) -> tuple[float, int]:
    """Average frames per second and the start of the video track in microseconds."""
    code, out, _ = await run_tool(["ffprobe", "-v", "error", *INPUT_OPTIONS, "-select_streams", "v:0", "-show_entries",
                                   "stream=avg_frame_rate,start_time", "-of", "json", video], timeout=120)
    streams = json.loads(out or b"{}").get("streams") if code == 0 else None
    if not streams:
        raise AnalysisError("video_unreadable")
    top, _, bottom = str(streams[0].get("avg_frame_rate", "0/1")).partition("/")
    start = str(streams[0].get("start_time", "0"))
    return int(top) / max(int(bottom or 1), 1), round(float(start) * 1e6) if start != "N/A" else 0


async def _measure(command: list[str], params: Params, fps: float) -> tuple[list[Record], int]:
    records: list[Record] = []
    async with stream_tool(command, params.cpu_seconds) as tool:
        header = await tool.stdout.readline()
        if header.startswith(b"YUV4MPEG2 "):
            size = {field[:1]: field[1:] for field in header.split()[1:]}
            width, height = int(size[b"W"]), int(size[b"H"])
            meter, batch, more = FrameMeter(height, width, round(fps * SLOW_SECONDS)), [], True
            while more:
                more = bool(await tool.stdout.readline())  # the FRAME line
                if more:
                    try:
                        batch.append(await tool.stdout.readexactly(width * height))
                    except asyncio.IncompleteReadError:
                        more = False  # the tool stopped; its exit code says why
                if batch and (not more or len(batch) == BATCH):
                    records += await asyncio.to_thread(meter.measure, batch)
                    batch = []
        code, error_lines, tail = await tool.finish()
    if code == 0 and records:
        return records, error_lines
    if code == MOSTLY_UNDECODABLE or (code >= 0 and not records and b"No space left" not in tail):
        raise AnalysisError("video_undecodable")
    raise RuntimeError(f"ffmpeg stopped with code {code} after {len(records)} frames")


def _times(path: str) -> Iterator[int]:
    with open(path, encoding="ascii") as file:
        for line in file:
            if line.startswith("#tb") and line.split(":")[1].strip() != "1/1000000":
                raise RuntimeError("unexpected time base")
            if not line.startswith("#"):
                yield int(line.split(",")[2])


def _artefact(out_dir: str, kind: str, name: str, pts_us: int | None = None) -> Artefact:
    path = os.path.join(out_dir, name)
    with open(path, "rb") as file:
        digest = hashlib.file_digest(file, "sha256").hexdigest()
    return Artefact(kind, name, ARTEFACT_TYPES[kind], os.path.getsize(path), digest, pts_us)


def _write(records: list[Record], sidecar_path: str | None, out_dir: str, params: Params) -> tuple[dict[str, Any], list[Artefact]]:
    pts = list(_times(os.path.join(out_dir, "times.txt")))
    os.remove(os.path.join(out_dir, "times.txt"))
    if len(pts) != len(records):
        raise RuntimeError("frame times and pictures differ")
    stills = sorted(os.listdir(os.path.join(out_dir, "frames")))
    if len(stills) > params.max_frames:
        raise AnalysisError("too_many_frames")
    sidecar = read_sidecar(sidecar_path) if sidecar_path else None
    matched = sidecar if sidecar and len(sidecar["times"]) == len(pts) else None
    speeds = turn_speeds(matched["times"], matched["turns"]) if matched else None
    with open(os.path.join(out_dir, "signals.jsonl"), "w", encoding="ascii", newline="\n") as file:
        for n, record in enumerate(records):
            phone = json.dumps({"exposure_us": matched["exposures"][n] if matched else None, "turn_mrad_s": speeds[n] if speeds else None},
                               separators=(",", ":"))
            file.write(f'{{"n":{n},"pts_us":{pts[n]},{record.text},{phone[1:]}\n')
    artefacts = [_artefact(out_dir, "signals", "signals.jsonl"), _artefact(out_dir, "proxy", "proxy.mp4")]
    artefacts += [_artefact(out_dir, "frame", f"frames/{name}", int(name[:-4])) for name in stills]
    if sum(a.size_bytes for a in artefacts) > params.max_total_bytes:
        raise AnalysisError("output_too_large")
    return summarize(records, pts, sidecar), artefacts


async def analyse(video: str, sidecar: str | None, out_dir: str, params: Params = Params()) -> Analysis:
    """Read one validated video, write the artefacts into the empty folder `out_dir` and describe them."""
    os.mkdir(os.path.join(out_dir, "frames"))
    async with asyncio.timeout(params.timeout_seconds):
        fps, start_us = await _probe(video)
        records, error_lines = await _measure(build_command(video, out_dir, params), params, fps)
        summary, artefacts = await asyncio.to_thread(_write, records, sidecar, out_dir, params)
    return Analysis(ANALYSIS_VERSION, artefacts, {**summary, "start_us": start_us, "decoder_messages": error_lines})
