"""Production entrypoint: Uvicorn on one dual-stack socket.

asyncio sets IPV6_V6ONLY on sockets bound to "::", so `uvicorn --host ::` accepts IPv6 only. Railway health checks
arrive over IPv4 while private networking uses IPv6, so the API binds a single AF_INET6 socket with IPV6_V6ONLY
disabled and hands it to Uvicorn.
"""
from __future__ import annotations

import asyncio
import logging
import os
import socket

import uvicorn

from shared.media_tools import hide_process_memory


def dual_stack_socket(port: int) -> socket.socket:
    try:
        sock = socket.socket(socket.AF_INET6, socket.SOCK_STREAM)
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        sock.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 0)
        sock.bind(("::", port))
    except OSError:  # host without IPv6: plain IPv4 listener
        sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        sock.bind(("0.0.0.0", port))
    sock.listen(2048)
    sock.setblocking(False)
    return sock


def configure_capture_log() -> None:
    """Uvicorn configures only its own loggers, so Capture telemetry summaries (INFO) need a handler to reach the service log."""
    capture = logging.getLogger("egvox.capture")
    if not capture.handlers:
        capture.addHandler(logging.StreamHandler())
    capture.setLevel(logging.INFO)
    capture.propagate = False


# Phase 20: Uvicorn's proxy-header support trusted the left-most (client-supplied) X-Forwarded-For value when every peer
# is trusted. It is disabled; shared.security.client_address derives the client from the edge-appended right-most entry.
def main() -> None:
    hide_process_memory()
    configure_capture_log()
    port = int(os.environ.get("PORT", "8000"))
    config = uvicorn.Config("app.main:app", proxy_headers=False, server_header=False, date_header=False,
                            log_level=os.environ.get("LOG_LEVEL", "info").lower())
    asyncio.run(uvicorn.Server(config).serve(sockets=[dual_stack_socket(port)]))


if __name__ == "__main__":
    main()
