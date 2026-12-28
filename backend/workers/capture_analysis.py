"""Capture C8 analysis worker: `python -m workers.capture_analysis`, its own process beside the API.

It leases one `analyse` job, downloads the verified recording, runs domains.capture.analysis and uploads the derived files. It decodes
untrusted video, so it holds as little as possible: a database login that can only become egvox_analysis, and no storage or signing
secret. The media worker in egvox-api signs a link for each object of the job and reads the results back before they count.
"""
from __future__ import annotations

import asyncio
import hashlib
import json
import logging
import os
import re
import signal
import tempfile
from typing import Any
from uuid import uuid4

import asyncpg
import httpx

from shared.config import settings
from shared.media_tools import hide_process_memory
from workers.media_pipeline import LeaseLost, RetryLater, retry_delay_seconds, with_jitter

logger = logging.getLogger("egvox.capture_analysis")
LEASE_SECONDS = 1800
HEARTBEAT_SECONDS = LEASE_SECONDS // 6
LINK_POLLS, LINK_POLL_SECONDS = 300, 1
ROLE = "egvox_analysis"
# The image is the one of the API, so a copied variable set would silently hand this process the secrets it must not have. Of the settings
# only these may be set, and nothing that looks like a secret; a secret added to the settings later is refused without a change here.
ALLOWED_SETTINGS = {"database_url", "media_worker_poll_seconds"}
SECRET_NAME = re.compile(r"SECRET|PASSWORD|TOKEN|CREDENTIAL|SERVICE_ACCOUNT|SERVICE_ROLE|(ACCESS|PRIVATE|SERVER|API)_KEY", re.IGNORECASE)

# Injectable transport for isolated tests (no network).
_TRANSPORT: httpx.AsyncBaseTransport | None = None


def refuse_secrets(environ=os.environ) -> None:
    refused = set(type(settings).model_fields) - ALLOWED_SETTINGS
    present = sorted(name for name, value in environ.items() if value and (name.lower() in refused or SECRET_NAME.search(name)))
    if present:
        raise RuntimeError("The analysis worker must not have these variables: " + ", ".join(present))


async def refuse_other_roles(conn) -> None:
    roles = [r["rolname"] for r in await conn.fetch("select rolname from pg_roles where rolname<>session_user and pg_has_role(session_user,oid,'MEMBER')")]
    if roles != [ROLE]:
        raise RuntimeError(f"The analysis worker needs a login that is a member of {ROLE} only")


class Job:
    """One leased job and the queue functions, which all check the lease."""

    def __init__(self, pool, worker_id, data: dict[str, Any]):
        self.pool, self.worker_id, self.data = pool, worker_id, data
        self.id = data["job_id"]

    async def call(self, function: str, *args):
        marks = "".join(f",${i}" for i in range(3, 3 + len(args)))
        async with self.pool.acquire() as conn:
            return await conn.fetchval(f"select public.{function}($1::uuid,$2::uuid{marks})", self.id, self.worker_id, *args)

    async def extend(self) -> bool:
        return await self.call("extend_capture_analysis", LEASE_SECONDS)

    async def links(self, upload: bool) -> dict[str, str]:
        for _ in range(LINK_POLLS):
            if value := await self.call("capture_analysis_urls", upload):
                return json.loads(value)
            await asyncio.sleep(LINK_POLL_SECONDS)
        if not await self.extend():
            raise LeaseLost(self.id)
        raise RetryLater("links_not_signed")


async def claim(pool, worker_id, analysis_version: int) -> Job | None:
    async with pool.acquire() as conn:
        value = await conn.fetchval("select public.claim_capture_analysis($1::uuid,$2,$3)", worker_id, analysis_version, LEASE_SECONDS)
    return Job(pool, worker_id, json.loads(value)) if value else None


async def download(client: httpx.AsyncClient, url: str, expected: dict[str, Any], path: str) -> None:
    digest, size = hashlib.sha256(), 0
    async with client.stream("GET", url) as r:
        if r.status_code != 200:
            raise RetryLater(f"download_failed_{r.status_code}")
        with open(path, "wb") as out:
            async for chunk in r.aiter_bytes(1024 * 1024):
                size += len(chunk)
                if size > expected["size_bytes"]:
                    break
                digest.update(chunk)
                out.write(chunk)
    if size != expected["size_bytes"] or digest.hexdigest() != expected["sha256"]:
        raise RetryLater("download_mismatch")


async def upload(client: httpx.AsyncClient, url: str, file, path: str) -> None:
    async def body():
        with open(path, "rb") as source:
            while chunk := await asyncio.to_thread(source.read, 1024 * 1024):
                yield chunk
    r = await client.put(url, content=body(), headers={"content-type": file.media_type, "content-length": str(file.size_bytes), "cache-control": "private, max-age=0"})
    if r.status_code != 200:
        raise RetryLater(f"upload_failed_{r.status_code}")


async def process(job: Job, engine) -> str:
    """`engine` is domains.capture.analysis. Returns the outcome of the job."""
    with tempfile.TemporaryDirectory(prefix="egvox-analysis-") as tmp:
        async with httpx.AsyncClient(timeout=httpx.Timeout(60, read=300, write=300), transport=_TRANSPORT) as client:
            links = await job.links(upload=False)
            video, out = os.path.join(tmp, "video"), os.path.join(tmp, "out")
            sidecar = os.path.join(tmp, "sidecar") if job.data["sidecar"] else None
            await download(client, links["video"], job.data["video"], video)
            if sidecar:
                await download(client, links["sidecar"], job.data["sidecar"], sidecar)
            os.mkdir(out)
            try:
                result = await engine.analyse(video, sidecar, out, engine.Params())
            except engine.AnalysisError as exc:
                return await job.call("fail_capture_analysis", True, exc.reason, 0)
            files = [{"kind": a.kind, "name": a.name, "sha256": a.sha256, "size_bytes": a.size_bytes, "media_type": a.media_type} for a in result.artefacts]
            if not await job.call("register_capture_analysis_files", json.dumps(files)):
                raise LeaseLost(job.id)
            links = await job.links(upload=True)
            for artefact in result.artefacts:
                await upload(client, links[artefact.name], artefact, os.path.join(out, artefact.name))
            return await job.call("complete_capture_analysis", json.dumps(result.summary))


async def _heartbeat(job: Job) -> None:
    """Returns only when the lease is lost or the recording is no longer wanted."""
    while True:
        await asyncio.sleep(HEARTBEAT_SECONDS)
        try:
            if not await job.extend():
                return
        except Exception:
            logger.warning("capture_analysis_heartbeat_failed", extra={"job_id": job.id}, exc_info=True)


async def run_job(job: Job, engine) -> str:
    work, beat = asyncio.create_task(process(job, engine)), asyncio.create_task(_heartbeat(job))
    try:
        await asyncio.wait({work, beat}, return_when=asyncio.FIRST_COMPLETED)
        if not work.done():
            raise LeaseLost(job.id)
        return work.result()
    except LeaseLost:
        reason = "stopped"  # the call below cancels the job when the recording is no longer wanted, and changes nothing without the lease
    except RetryLater as exc:
        reason = str(exc)
    except Exception as exc:  # the message of an HTTP error can contain a signed link, so only its type is kept
        logger.error("capture_analysis_failed", extra={"job_id": job.id, "error": type(exc).__name__})
        reason = type(exc).__name__
    finally:
        for task in (work, beat):
            task.cancel()
        await asyncio.gather(work, beat, return_exceptions=True)
    return await job.call("fail_capture_analysis", False, reason, with_jitter(retry_delay_seconds(job.data["attempt"])))


async def main() -> None:
    from domains.capture import analysis as engine

    refuse_secrets()
    if not settings.database_url:
        raise RuntimeError("DATABASE_URL is required for the analysis worker")
    worker_id = uuid4()
    pool = await asyncpg.create_pool(settings.database_url, min_size=1, max_size=2, command_timeout=60,
                                     server_settings={"application_name": "egvox-capture-analysis"}, init=lambda conn: conn.execute(f"SET ROLE {ROLE}"))
    try:
        async with pool.acquire() as conn:
            await refuse_other_roles(conn)
        logger.info("capture_analysis_started", extra={"worker_id": str(worker_id), "analysis_version": engine.ANALYSIS_VERSION})
        while True:
            try:
                job = await claim(pool, worker_id, engine.ANALYSIS_VERSION)
                if job:
                    outcome = await run_job(job, engine)
                    logger.info("capture_analysis_finished", extra={"job_id": job.id, "outcome": outcome})
                    continue
            except Exception:
                logger.exception("capture_analysis_iteration_failed")
            await asyncio.sleep(max(1, settings.media_worker_poll_seconds))
    finally:
        await pool.close()


async def _run() -> None:
    task = asyncio.create_task(main())
    asyncio.get_running_loop().add_signal_handler(signal.SIGTERM, task.cancel)
    try:
        await task
    except asyncio.CancelledError:
        logger.info("capture_analysis_stopped")


def run() -> None:
    hide_process_memory()
    logging.basicConfig(level=os.environ.get("LOG_LEVEL", "INFO"))
    logging.getLogger("httpx").setLevel(logging.WARNING)  # it logs every address, and ours are signed
    asyncio.run(_run())


if __name__ == "__main__":
    run()
