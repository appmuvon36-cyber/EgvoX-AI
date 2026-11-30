"""Phase 07 funding gateway abstraction — FAIL-CLOSED.

Binding offers require provider-confirmed funds. Phase 07 ships no payment-provider adapter (that is Phase 08 and
depends on the open legal/provider decision in Master PRD §32), so the only production gateway is
``UnconfiguredFundingGateway``: every funds check returns ``provider_not_configured`` and every reservation fails.
Nothing in this module can report funds as available without a real provider reference, and the database rejects
reserved/authorized reservations that lack one.
"""
from __future__ import annotations

from dataclasses import dataclass
from typing import Literal, Protocol

FundsStatus = Literal["provider_not_configured", "insufficient", "sufficient"]


@dataclass(frozen=True)
class FundsCheck:
    status: FundsStatus
    reason: str | None = None


@dataclass(frozen=True)
class ReservationResult:
    status: Literal["reserved", "authorized", "failed"]
    provider: str
    provider_reference: str | None
    failure_reason: str | None = None


class FundingGateway(Protocol):
    name: str

    async def check_available(self, organization_id: str, currency: str, amount_minor: int) -> FundsCheck: ...

    async def reserve(self, organization_id: str, currency: str, amount_minor: int, idempotency_key: str) -> ReservationResult: ...


class UnconfiguredFundingGateway:
    """Default production gateway: refuses every funds check and reservation."""

    name = "none"

    def __init__(self, reason: str = "provider_not_configured"):
        self.reason = reason

    async def check_available(self, organization_id: str, currency: str, amount_minor: int) -> FundsCheck:
        return FundsCheck("provider_not_configured", self.reason)

    async def reserve(self, organization_id: str, currency: str, amount_minor: int, idempotency_key: str) -> ReservationResult:
        return ReservationResult("failed", "none", None, self.reason)


def get_funding_gateway() -> FundingGateway:
    """FastAPI dependency. Phase 07 has no provider adapters; any configured name still fails closed."""
    from shared.config import settings

    provider = (settings.payment_provider or "none").strip().lower()
    if provider == "none":
        return UnconfiguredFundingGateway()
    return UnconfiguredFundingGateway("provider_adapter_not_implemented")
