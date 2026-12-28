"""What a Capture video file may contain (SEC-WK-9, SEC-DB-5). The apps write plain video, so everything else is refused.

The probe lists tracks and tags. It does not show XMP or other private boxes, so the box tree is read here as well.
"""
from __future__ import annotations

import os
import re
import struct
from typing import Any, BinaryIO, Iterator

FORMAT_TAGS = {"major_brand", "minor_version", "compatible_brands", "creation_time", "encoder", "com.android.version", "com.android.capture.fps",
               "com.android.manufacturer", "com.android.model", "com.apple.quicktime.make", "com.apple.quicktime.model",
               "com.apple.quicktime.software", "com.apple.quicktime.creationdate"}
TRACK_TAGS = {"creation_time", "language", "handler_name", "vendor_id", "encoder"}
COORDINATES = re.compile(r"[+-]?\d{1,3}\.\d{2,}\s*[,;/ +-]\s*[+-]?\d{1,3}\.\d{2,}")
TOP_BOXES = {b"ftyp", b"styp", b"moov", b"moof", b"mdat", b"free", b"skip", b"wide", b"sidx", b"mfra", b"prft"}
CONTAINERS = {b"moov", b"trak", b"mdia", b"minf", b"dinf", b"stbl", b"edts", b"mvex", b"udta", b"moof", b"traf", b"mfra"}
FORBIDDEN_BOXES = {b"uuid", b"XMP_", b"xml ", b"bxml", b"loci", b"\xa9xyz", b"gpmd", b"GPMF", b"camm", b"gps "}
MAX_BOXES = 2_000_000


def track_problem(probe: dict[str, Any], has_audio: bool) -> str | None:
    """A reason code when the probe output shows a track or tag that is not on the list."""
    streams = probe.get("streams", [])
    kinds = [s.get("codec_type") for s in streams]
    if kinds.count("video") != 1 or set(kinds) - {"video", "audio"}:
        return "embedded_metadata"
    if kinds.count("audio") > (1 if has_audio else 0):
        return "audio_requirement_not_met"
    for tags, allowed in [(probe.get("format", {}).get("tags"), FORMAT_TAGS), *((s.get("tags"), TRACK_TAGS) for s in streams)]:
        for name, value in (tags or {}).items():
            if str(name).lower() not in allowed or len(str(value)) > 200 or COORDINATES.search(str(value)):
                return "embedded_metadata"
    return None


def _boxes(file: BinaryIO, start: int, end: int) -> Iterator[tuple[bytes, int, int]]:
    """(type, content start, content end). Raises ValueError when the sizes do not fit."""
    position = start
    while position < end:
        file.seek(position)
        head = file.read(16)
        if end - position == 4 and head[:4] == b"\0\0\0\0":
            return  # a QuickTime user data list may end with four zero bytes
        if end - position < 8 or len(head) < 8:
            raise ValueError("cut box header")
        size, kind, header = struct.unpack(">I", head[:4])[0], head[4:8], 8
        if size == 1:
            if len(head) < 16:
                raise ValueError("cut box header")
            size, header = struct.unpack(">Q", head[8:])[0], 16
        elif size == 0:
            size = end - position
        if size < header or position + size > end:
            raise ValueError("box size")
        yield kind, position + header, position + size
        position += size


def box_problem(path: str) -> str | None:
    """A reason code when the MP4 or MOV box tree is broken or holds a box that can carry private data."""
    count = 0

    def walk(file: BinaryIO, start: int, end: int, parent: bytes | None) -> str | None:
        nonlocal count
        for kind, inner, stop in _boxes(file, start, end):
            count += 1
            if count > MAX_BOXES:
                raise ValueError("too many boxes")
            if kind in FORBIDDEN_BOXES or (parent is None and kind not in TOP_BOXES):
                return "embedded_metadata"
            if kind in CONTAINERS:
                problem = walk(file, inner, stop, kind)
                if problem:
                    return problem
        return None

    try:
        with open(path, "rb") as file:
            return walk(file, 0, os.path.getsize(path), None)
    except (ValueError, RecursionError):
        return "file_corrupt"
