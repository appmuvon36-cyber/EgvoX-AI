"""Server-side access to the private media bucket (Supabase Storage) and the clamd malware scanner.

The service-role key never leaves the API. Browsers receive only a short-lived signed TUS upload token scoped to one
object key, or a short-lived signed download URL issued after authorization. Signed URLs and tokens are never logged.
"""
from __future__ import annotations

import asyncio
import struct
from dataclasses import dataclass
from typing import Any, AsyncIterator, Callable
from urllib.parse import quote, urlparse

import httpx

from shared.config import settings

BUCKET = "media-raw-private"
# The scanner accepts 2000 MiB and ClamAV cannot go past 2 GiB. A larger file could never pass the scan, so it is refused before the upload.
SCAN_MAX_BYTES = 1_900_000_000
TUS_CHUNK_SIZE = 6 * 1024 * 1024  # Supabase Storage requires exactly 6 MiB TUS chunks
EXTENSIONS = {"video/mp4": "mp4", "video/quicktime": "mov", "video/x-matroska": "mkv", "video/webm": "webm"}

# Injectable transport for isolated tests (no network).
_TRANSPORT: Callable[[], httpx.AsyncBaseTransport | None] = lambda: None  # noqa: E731


class StorageUnavailable(RuntimeError):
    pass


class StorageError(RuntimeError):
    pass


def storage_configured() -> bool:
    return bool(settings.supabase_url and settings.supabase_service_role_key)


def scanner_configured() -> bool:
    return bool(settings.clamav_host)


def tus_endpoint() -> str:
    """Direct storage hostname, recommended for large files. Only the /sign route accepts x-signature tokens; the plain one needs a user JWT."""
    base = str(settings.supabase_url).rstrip("/")
    host = urlparse(base).hostname or ""
    if host.endswith(".supabase.co") and ".storage." not in host:
        ref = host.split(".")[0]
        return f"https://{ref}.storage.supabase.co/storage/v1/upload/resumable/sign"
    return f"{base}/storage/v1/upload/resumable/sign"


def max_upload_bytes() -> int:
    return min(settings.media_max_upload_bytes, SCAN_MAX_BYTES)


@dataclass
class ObjectInfo:
    size: int
    content_type: str | None


class MediaStorage:
    def __init__(self, bucket: str = BUCKET) -> None:
        if not storage_configured():
            raise StorageUnavailable("Private media storage is not configured")
        self.bucket = bucket
        self.base = str(settings.supabase_url).rstrip("/") + "/storage/v1"
        key = settings.supabase_service_role_key or ""
        self.headers = {"Authorization": f"Bearer {key}", "apikey": key}

    def in_bucket(self, bucket: str) -> MediaStorage:
        return MediaStorage(bucket)

    def _client(self, timeout: float = 30) -> httpx.AsyncClient:
        transport = _TRANSPORT()
        return httpx.AsyncClient(timeout=timeout, transport=transport) if transport else httpx.AsyncClient(timeout=timeout)

    async def create_signed_upload(self, object_key: str) -> str:
        async with self._client() as client:
            r = await client.post(f"{self.base}/object/upload/sign/{self.bucket}/{object_key}", headers=self.headers)
        if r.status_code >= 400:
            raise StorageError(f"signed upload creation failed ({r.status_code})")
        url = str(r.json().get("url") or "")
        token = url.split("token=", 1)[1] if "token=" in url else ""
        if not token:
            raise StorageError("signed upload token missing")
        return token

    async def signed_upload_url(self, object_key: str) -> str:
        """A link that accepts one PUT of this object within two hours. An existing object is never replaced."""
        token = await self.create_signed_upload(object_key)
        return f"{self.base}/object/upload/sign/{self.bucket}/{object_key}?token={token}"

    async def info(self, object_key: str) -> ObjectInfo | None:
        async with self._client() as client:
            r = await client.head(f"{self.base}/object/authenticated/{self.bucket}/{object_key}", headers=self.headers)
        if r.status_code in (400, 404):
            return None
        if r.status_code >= 400:
            raise StorageError(f"object lookup failed ({r.status_code})")
        return ObjectInfo(int(r.headers.get("content-length") or 0), r.headers.get("content-type"))

    async def signed_download_url(self, object_key: str, expires_in: int, filename: str) -> str:
        async with self._client() as client:
            r = await client.post(f"{self.base}/object/sign/{self.bucket}/{object_key}", headers=self.headers,
                                  json={"expiresIn": max(30, min(expires_in, 3600))})
        if r.status_code >= 400:
            raise StorageError(f"signed download creation failed ({r.status_code})")
        signed = str(r.json().get("signedURL") or r.json().get("signedUrl") or "")
        if not signed:
            raise StorageError("signed download URL missing")
        sep = "&" if "?" in signed else "?"
        return f"{self.base}{signed}{sep}download={quote(filename, safe='')}"

    async def stream(self, object_key: str) -> AsyncIterator[bytes]:
        async with self._client(timeout=None) as client:  # type: ignore[arg-type]
            async with client.stream("GET", f"{self.base}/object/authenticated/{self.bucket}/{object_key}", headers=self.headers) as r:
                if r.status_code >= 400:
                    raise StorageError(f"object download failed ({r.status_code})")
                async for chunk in r.aiter_bytes(1024 * 1024):
                    yield chunk

    async def delete(self, object_keys: list[str]) -> None:
        if not object_keys:
            return
        async with self._client() as client:
            r = await client.request("DELETE", f"{self.base}/object/{self.bucket}", headers=self.headers, json={"prefixes": object_keys})
        if r.status_code >= 400 and r.status_code != 404:
            raise StorageError(f"object delete failed ({r.status_code})")


# --------------------------------------------------------------------------------------------- clamd INSTREAM client
class ScanUnavailable(RuntimeError):
    pass


@dataclass
class ScanResult:
    clean: bool
    signature: str | None


def parse_clamd_reply(reply: bytes) -> ScanResult:
    text = reply.decode("utf-8", "replace").strip().strip("\x00")
    if text.endswith("OK"):
        return ScanResult(True, None)
    if text.endswith("FOUND"):
        signature = text.rsplit(":", 1)[-1].strip()[: -len("FOUND")].strip()[:120]
        if signature.startswith("Heuristics.Limits.Exceeded"):
            # AlertExceedsMax: part of the file was not scanned. That is neither clean nor proof of malware.
            raise ScanUnavailable("Malware scan stopped at a scanner limit: " + signature)
        return ScanResult(False, signature)
    raise ScanUnavailable("clamd returned an error: " + text[:120])


async def clamd_scan(chunks: AsyncIterator[bytes] | list[bytes], host: str | None = None, port: int | None = None) -> ScanResult:
    """Stream bytes to clamd with the INSTREAM protocol (zINSTREAM, 4-byte big-endian chunk lengths, 0 terminator)."""
    host = host or settings.clamav_host
    if not host:
        raise ScanUnavailable("Malware scanner is not configured")
    try:
        reader, writer = await asyncio.wait_for(asyncio.open_connection(host, port or settings.clamav_port), timeout=15)
    except (OSError, TimeoutError) as exc:
        raise ScanUnavailable("Malware scanner is unreachable") from exc
    try:
        writer.write(b"zINSTREAM\x00")

        async def send(chunk: bytes) -> None:
            for offset in range(0, len(chunk), 1024 * 1024):
                piece = chunk[offset: offset + 1024 * 1024]
                writer.write(struct.pack(">I", len(piece)) + piece)
                await writer.drain()

        if isinstance(chunks, list):
            for chunk in chunks:
                await send(chunk)
        else:
            async for chunk in chunks:
                await send(chunk)
        writer.write(struct.pack(">I", 0))
        await writer.drain()
        reply = await asyncio.wait_for(reader.read(4096), timeout=settings.clamav_timeout_seconds)
        return parse_clamd_reply(reply)
    except (OSError, TimeoutError) as exc:
        raise ScanUnavailable("Malware scan did not complete") from exc
    finally:
        writer.close()
        try:
            await writer.wait_closed()
        except OSError:
            pass


def public_upload_contract(token: str, object_key: str, mime: str, bucket: str = BUCKET) -> dict[str, Any]:
    headers = {"x-signature": token}
    if settings.supabase_anon_key:
        headers["apikey"] = settings.supabase_anon_key
    return {"protocol": "tus", "endpoint": tus_endpoint(), "headers": headers, "chunk_size": TUS_CHUNK_SIZE,
            "metadata": {"bucketName": bucket, "objectName": object_key, "contentType": mime}}
