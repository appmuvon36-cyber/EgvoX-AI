"""Run ffmpeg and ffprobe on files from outside: no server secrets in the environment, no playlists or network inputs, and limits
on CPU, memory, file size and output (SEC-WK-6). The tools still share the container until a separate worker exists."""
from __future__ import annotations

import asyncio
import ctypes
import logging
import os
import shutil
import sys
from contextlib import asynccontextmanager
from typing import AsyncIterator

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


def limited(command: list[str], cpu_seconds: int | None = None) -> list[str]:
    """Prefix the command with resource limits. A missing tool raises FileNotFoundError, as starting it directly would."""
    tool = shutil.which(command[0])
    if not tool:
        raise FileNotFoundError(command[0])
    prlimit = shutil.which("prlimit")
    limits = [f"--cpu={cpu_seconds}" if cpu_seconds and limit.startswith("--cpu=") else limit for limit in LIMITS]
    return [prlimit, *limits, "--", tool, *command[1:]] if prlimit else [tool, *command[1:]]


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


class ToolStream:
    """A running tool: read `stdout` to its end, then await `finish()`."""

    def __init__(self, process: asyncio.subprocess.Process):
        self._process = process
        self.stdout = process.stdout
        self._errors = asyncio.create_task(self._drain(process.stderr))

    @staticmethod
    async def _drain(stream: asyncio.StreamReader) -> tuple[int, bytes]:
        lines, tail = 0, b""
        while chunk := await stream.read(65536):
            lines += chunk.count(b"\n")
            tail = (tail + chunk)[-2000:]
        return lines, tail

    async def finish(self) -> tuple[int, int, bytes]:
        """Exit code, number of lines on stderr and the last part of stderr."""
        lines, tail = await self._errors
        return await self._process.wait(), lines, tail

    async def close(self) -> None:
        self._errors.cancel()
        await asyncio.gather(self._errors, return_exceptions=True)
        if self._process.returncode is None:
            self._process.kill()
            await self._process.communicate()


@asynccontextmanager
async def stream_tool(command: list[str], cpu_seconds: int) -> AsyncIterator[ToolStream]:
    """For output that is too large for `run_tool`. The tool waits while nobody reads, and never outlives the block."""
    process = await asyncio.create_subprocess_exec(*limited(command, cpu_seconds), env=tool_env(), stdin=asyncio.subprocess.DEVNULL,
                                                   stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.PIPE)
    stream = ToolStream(process)
    try:
        yield stream
    finally:
        await stream.close()
