"""Run ffmpeg and ffprobe on files from outside: no server secrets in the environment, no playlists or network inputs, and limits
on CPU, memory, file size and output (SEC-WK-6). The tools still share the container until a separate worker exists."""
from __future__ import annotations

import asyncio
import ctypes
import logging
import os
import shutil
import sys

# Only real video containers. Playlist and concat formats, which can point at other files, are not listed.
INPUT_OPTIONS = ["-protocol_whitelist", "file", "-format_whitelist", "mov,mp4,m4a,3gp,3g2,mj2,matroska,webm"]
LIMITS = ["--as=4294967296", "--cpu=600", "--fsize=1073741824", "--nofile=64", "--core=0"]
MAX_OUTPUT_BYTES = 4 * 1024 * 1024
PR_SET_DUMPABLE = 4


class ToolOutputTooLarge(RuntimeError):
    pass


def hide_process_memory() -> None:
    """Child tools run as the same user, so without this they could read the secrets of this process from /proc. Linux only."""
    if sys.platform == "linux" and ctypes.CDLL(None, use_errno=True).prctl(PR_SET_DUMPABLE, 0, 0, 0, 0) != 0:
        logging.getLogger("egvox.media_tools").error("process_memory_not_hidden")


def tool_env() -> dict[str, str]:
    return {"PATH": os.environ.get("PATH", os.defpath), "LC_ALL": "C"}


def limited(command: list[str]) -> list[str]:
    """Prefix the command with resource limits. A missing tool raises FileNotFoundError, as starting it directly would."""
    tool = shutil.which(command[0])
    if not tool:
        raise FileNotFoundError(command[0])
    prlimit = shutil.which("prlimit")
    return [prlimit, *LIMITS, "--", tool, *command[1:]] if prlimit else [tool, *command[1:]]


async def _bounded(stream: asyncio.StreamReader) -> bytes:
    data = b""
    while chunk := await stream.read(65536):
        data += chunk
        if len(data) > MAX_OUTPUT_BYTES:
            raise ToolOutputTooLarge
    return data


async def run_tool(command: list[str], timeout: float) -> tuple[int, bytes, bytes]:
    """Returns the exit code, stdout and stderr. The process never outlives this call."""
    process = await asyncio.create_subprocess_exec(*limited(command), env=tool_env(), stdin=asyncio.subprocess.DEVNULL,
                                                   stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.PIPE)
    readers = [asyncio.create_task(_bounded(stream)) for stream in (process.stdout, process.stderr)]
    try:
        async with asyncio.timeout(timeout):
            out, err = await asyncio.gather(*readers)
            return await process.wait(), out, err
    finally:
        for reader in readers:
            reader.cancel()
        await asyncio.gather(*readers, return_exceptions=True)
        if process.returncode is None:
            process.kill()
            # Empty the pipes: while one is full, asyncio (before Python 3.13) never reports that the process has ended.
            await process.communicate()
