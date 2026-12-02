"""Client address resolution behind Cloudflare and the Railway edge (Phase 20/21).

Request path in production: visitor → Cloudflare (proxy) → Railway edge → service. The Railway edge appends the address of
its peer as the right-most X-Forwarded-For entry. When that peer is a Cloudflare edge address, Cloudflare's
CF-Connecting-IP header carries the real visitor; otherwise the right-most entry is the visitor. Left-most X-Forwarded-For
values and CF-Connecting-IP from non-Cloudflare peers are client-controlled and never trusted.
"""
from __future__ import annotations

import ipaddress
from functools import lru_cache

# https://www.cloudflare.com/ips/ (published Cloudflare edge ranges)
CLOUDFLARE_RANGES = (
    "173.245.48.0/20", "103.21.244.0/22", "103.22.200.0/22", "103.31.4.0/22", "141.101.64.0/18", "108.162.192.0/18",
    "190.93.240.0/20", "188.114.96.0/20", "197.234.240.0/22", "198.41.128.0/17", "162.158.0.0/15", "104.16.0.0/13",
    "104.24.0.0/14", "172.64.0.0/13", "131.0.72.0/22",
    "2400:cb00::/32", "2606:4700::/32", "2803:f800::/32", "2405:b500::/32", "2405:8100::/32", "2a06:98c0::/29", "2c0f:f248::/32",
)
_NETWORKS = tuple(ipaddress.ip_network(r) for r in CLOUDFLARE_RANGES)


@lru_cache(maxsize=4096)
def is_cloudflare(address: str) -> bool:
    try:
        ip = ipaddress.ip_address(address.strip().strip("[]"))
    except ValueError:
        return False
    if ip.version == 6 and ip.ipv4_mapped:
        ip = ip.ipv4_mapped
    return any(ip in net for net in _NETWORKS)


def _valid_ip(value: str) -> str | None:
    try:
        return str(ipaddress.ip_address(value.strip().strip("[]")))
    except ValueError:
        return None


def resolve_client_address(forwarded_for: str | None, cf_connecting_ip: str | None, peer: str | None) -> str:
    hops = [part.strip() for part in (forwarded_for or "").split(",") if part.strip()]
    edge_peer = hops[-1] if hops else (peer or "")
    if edge_peer and is_cloudflare(edge_peer) and cf_connecting_ip:
        real = _valid_ip(cf_connecting_ip)
        if real:
            return real
    return (_valid_ip(edge_peer) or edge_peer or "unknown")[:64]
