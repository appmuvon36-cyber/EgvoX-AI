"""Regression tests for production runtime issues found on the first Railway deployment."""
import re
import socket
from pathlib import Path

from app.serve import dual_stack_socket

ROOT = Path(__file__).resolve().parents[1]


def test_entrypoint_socket_accepts_ipv4():
    sock = dual_stack_socket(0)
    try:
        port = sock.getsockname()[1]
        client = socket.create_connection(("127.0.0.1", port), timeout=2)
        client.close()
        if sock.family == socket.AF_INET6:
            assert sock.getsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY) == 0
    finally:
        sock.close()


def test_dockerfile_uses_dual_stack_entrypoint():
    assert 'CMD ["python", "-m", "app.serve"]' in (ROOT / "Dockerfile").read_text()


def test_no_text_concatenated_interval_parameters():
    # asyncpg infers "$n::text" and rejects Python ints on PostgreSQL 17; intervals use "$n::int * interval '1 second'".
    for path in (ROOT / "workers").glob("*.py"):
        assert not re.search(r"\$\d::text\|\|' seconds'", path.read_text()), path
