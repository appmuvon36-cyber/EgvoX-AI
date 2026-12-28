"""Phase 09 private media: pure helpers, storage contract, clamd protocol and source-level security invariants."""
import asyncio
import struct
from pathlib import Path

import httpx
import pytest

from domains.media import storage
from domains.media.api.router import safe_filename
from workers.media_pipeline import Reject, container_signature_ok, parse_probe, retry_delay_seconds

ROOT = Path(__file__).resolve().parents[1]
MIGRATION = (ROOT.parent / "supabase/migrations/20261130000500_phase09_private_media_storage.sql").read_text()


def test_safe_filename_strips_paths_and_control_characters():
    assert safe_filename("../../etc/passwd\x00.mp4") == "_.._etc_passwd.mp4"
    assert safe_filename("   ") == "video"
    assert len(safe_filename("a" * 400 + ".mp4")) == 200


def test_container_signatures():
    assert container_signature_ok(b"\x00\x00\x00\x18ftypmp42" + b"\x00" * 8, "video/mp4")
    assert container_signature_ok(bytes.fromhex("1A45DFA3") + b"\x00" * 8, "video/webm")
    assert not container_signature_ok(b"MZ\x90\x00" + b"\x00" * 12, "video/mp4")


def test_parse_probe_extracts_metadata_and_rejects_policy_violations():
    meta = parse_probe({"streams": [{"codec_type": "video", "codec_name": "h264", "width": 1920, "height": 1080, "avg_frame_rate": "30000/1001",
                                      "duration": "12.5"}, {"codec_type": "audio", "codec_name": "aac"}], "format": {"format_name": "mov,mp4"}})
    assert meta["duration_ms"] == 12500 and meta["video_codec"] == "h264" and meta["frame_rate"] == pytest.approx(29.97, 0.01)
    with pytest.raises(Reject) as exc:
        parse_probe({"streams": [{"codec_type": "audio", "codec_name": "aac"}]})
    assert exc.value.reason == "video_stream_missing"
    with pytest.raises(Reject):
        parse_probe({"streams": [{"codec_type": "video", "codec_name": "gif", "duration": "3"}]})


def test_retry_backoff_is_bounded():
    assert retry_delay_seconds(1) == 60 and retry_delay_seconds(20) == 6 * 3600


def test_clamd_reply_parsing():
    assert storage.parse_clamd_reply(b"stream: OK\x00").clean
    found = storage.parse_clamd_reply(b"stream: Eicar-Test-Signature FOUND\x00")
    assert not found.clean and found.signature == "Eicar-Test-Signature"
    with pytest.raises(storage.ScanUnavailable):
        storage.parse_clamd_reply(b"INSTREAM size limit exceeded. ERROR\x00")
    with pytest.raises(storage.ScanUnavailable):
        storage.parse_clamd_reply(b"stream: Heuristics.Limits.Exceeded.MaxFileSize FOUND\x00")


def test_upload_limit_never_exceeds_what_the_scanner_can_read(monkeypatch):
    monkeypatch.setattr(storage.settings, "media_max_upload_bytes", 5 * 1024**3)
    assert storage.max_upload_bytes() == storage.SCAN_MAX_BYTES < 2000 * 1024**2
    monkeypatch.setattr(storage.settings, "media_max_upload_bytes", 1000)
    assert storage.max_upload_bytes() == 1000


def test_clamd_instream_protocol():
    received = bytearray()

    async def handler(reader, writer):
        while not received.endswith(b"\x00\x00\x00\x00"):
            data = await reader.read(65536)
            if not data:
                break
            received.extend(data)
        writer.write(b"stream: OK\x00")
        await writer.drain()
        writer.close()

    async def run():
        server = await asyncio.start_server(handler, "127.0.0.1", 0)
        port = server.sockets[0].getsockname()[1]
        async with server:
            return await storage.clamd_scan([b"hello", b"world"], host="127.0.0.1", port=port)

    result = asyncio.run(run())
    assert result.clean
    assert bytes(received).startswith(b"zINSTREAM\x00" + struct.pack(">I", 5) + b"hello")


def test_scan_without_scanner_fails_closed(monkeypatch):
    monkeypatch.setattr(storage.settings, "clamav_host", None)
    with pytest.raises(storage.ScanUnavailable):
        asyncio.run(storage.clamd_scan([b"x"]))


def test_tus_contract_uses_direct_storage_host_and_signed_token(monkeypatch):
    monkeypatch.setattr(storage.settings, "supabase_url", "https://abcdefgh.supabase.co")
    monkeypatch.setattr(storage.settings, "supabase_anon_key", None)
    c = storage.public_upload_contract("tok", "wo/a/b/c.mp4", "video/mp4")
    assert c["endpoint"] == "https://abcdefgh.storage.supabase.co/storage/v1/upload/resumable/sign"
    assert c["headers"] == {"x-signature": "tok"} and c["chunk_size"] == 6 * 1024 * 1024
    assert c["metadata"]["bucketName"] == "media-raw-private"


def test_storage_requires_server_credentials(monkeypatch):
    monkeypatch.setattr(storage.settings, "supabase_service_role_key", None)
    with pytest.raises(storage.StorageUnavailable):
        storage.MediaStorage()


def test_signed_upload_token_extraction(monkeypatch):
    monkeypatch.setattr(storage.settings, "supabase_url", "https://abcdefgh.supabase.co")
    monkeypatch.setattr(storage.settings, "supabase_service_role_key", "srv")
    seen = {}

    def handler(request):
        seen["auth"] = request.headers.get("authorization")
        return httpx.Response(200, json={"url": "/object/upload/sign/media-raw-private/k.mp4?token=abc.def"})

    monkeypatch.setattr(storage, "_TRANSPORT", lambda: httpx.MockTransport(handler))
    assert asyncio.run(storage.MediaStorage().create_signed_upload("k.mp4")) == "abc.def"
    assert seen["auth"] == "Bearer srv"


def test_migration_security_invariants():
    assert "values('media-raw-private','media-raw-private',false" in MIGRATION
    assert "from anon,authenticated" in MIGRATION
    assert "grant delete" not in MIGRATION.lower()
    for table in ("media_upload_sessions", "media_files", "media_file_versions", "media_validation_results", "media_access_grants",
                  "media_access_events", "media_processing_jobs"):
        assert f"alter table public.{table} enable row level security" in MIGRATION
    assert "scan_result='clean'" in MIGRATION  # review/acceptance requires a clean scan and verified checksum


def test_api_never_returns_object_keys():
    src = (ROOT / "domains/media/api/router.py").read_text()
    assert 'd.pop("object_key", None)' in src and 'd.pop("bucket", None)' in src
    assert "logger" not in src  # signed URLs/tokens are never logged
