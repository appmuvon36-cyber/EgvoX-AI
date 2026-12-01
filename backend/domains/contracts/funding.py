"""Phase 07 funding gateway abstraction — FAIL-CLOSED.

Binding offers require provider-confirmed funds. Phase 07 ships no payment-provider adapter (that is Phase 08 and
depends on the open legal/provider decision in Master PRD §32), so the only production gateway is
``UnconfiguredFundingGateway``: every funds check returns ``provider_not_configured`` and every reservation fails.
Nothing in this module can report funds as available without a real provider reference, and the database rejects
reserved/authorized reservations that lack one.
"""
from __future__ import annotations

import json
from dataclasses import dataclass
from typing import Literal, Protocol

from fastapi import Depends

from shared.security import db_connection

FundsStatus = Literal["provider_not_configured", "insufficient", "sufficient", "billing_profile_missing", "currency_region_mismatch"]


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

    async def reserve(self, organization_id: str, currency: str, amount_minor: int, idempotency_key: str, reference_id: str | None = None) -> ReservationResult: ...


class UnconfiguredFundingGateway:
    """Default production gateway: refuses every funds check and reservation."""

    name = "none"

    def __init__(self, reason: str = "provider_not_configured"):
        self.reason = reason

    async def check_available(self, organization_id: str, currency: str, amount_minor: int) -> FundsCheck:
        return FundsCheck("provider_not_configured", self.reason)

    async def reserve(self, organization_id: str, currency: str, amount_minor: int, idempotency_key: str, reference_id: str | None = None) -> ReservationResult:
        return ReservationResult("failed", "none", None, self.reason)


class LedgerFundingGateway:
    """Phase 08 production gateway: funds = provider-settled Recruitment Balance in the organization's regional ledger.

    Fail-closed: no billing profile, a currency that is not the region currency, or an unconfigured regional provider all
    refuse. Reservations are ledger holds (available -> reserved) referenced by the ledger transaction id.
    """

    name = "egvox_ledger"

    def __init__(self, db):
        self.db = db

    async def _region(self, organization_id: str) -> str | None:
        return await self.db.fetchval("select region from public.billing_profiles where organization_id=$1::uuid", organization_id)

    async def check_available(self, organization_id: str, currency: str, amount_minor: int) -> FundsCheck:
        from domains.payments import ledger
        from domains.payments.providers import provider_configured
        from domains.payments.regions import REGIONS

        region = await self._region(organization_id)
        if region is None:
            return FundsCheck("billing_profile_missing", "Fund the organization's Recruitment Balance first")
        if REGIONS[region].currency != currency:
            return FundsCheck("currency_region_mismatch", f"{region} region settles in {REGIONS[region].currency}")
        if not provider_configured(region):
            return FundsCheck("provider_not_configured", f"{REGIONS[region].provider} is not configured")
        available = (await ledger.balances(self.db, region, "organization", organization_id)).get("recruiter_available", 0)
        return FundsCheck("sufficient" if available >= amount_minor else "insufficient")

    async def reserve(self, organization_id: str, currency: str, amount_minor: int, idempotency_key: str, reference_id: str | None = None) -> ReservationResult:
        from domains.payments import ledger

        check = await self.check_available(organization_id, currency, amount_minor)
        if check.status != "sufficient":
            return ReservationResult("failed", "egvox_ledger", None, check.status)
        if await self.db.fetchval("select public.is_official_operating_org($1::uuid)", organization_id):
            # Phase 16: an operating organization's balance is Official Project production funding; each offer draws only on
            # its own project's unreserved funding and only while that project is active (the database enforces the same).
            raw = await self.db.fetchval("select public.official_offer_funding($1::uuid)", reference_id)
            official = json.loads(raw) if isinstance(raw, str) else raw
            if not official:
                return ReservationResult("failed", "egvox_ledger", None, "not_official_production_offer")
            if official["status"] != "active":
                return ReservationResult("failed", "egvox_ledger", None, "official_project_not_active")
            if int(official["headroom_minor"]) < amount_minor:
                return ReservationResult("failed", "egvox_ledger", None, "official_funding_insufficient")
        region = await self._region(organization_id)
        try:
            tx = await ledger.post(self.db, region, currency, "reservation", "offer", reference_id or organization_id, f"reserve:{idempotency_key}",
                                   "Offer funds reservation", ledger.reservation(organization_id, amount_minor))
        except Exception:  # concurrent offers must not overspend: the posting function refuses negative balances
            return ReservationResult("failed", "egvox_ledger", None, "insufficient")
        return ReservationResult("reserved", "egvox_ledger", tx)



def get_funding_gateway(db=Depends(db_connection)) -> FundingGateway:
    """FastAPI dependency (Phase 08): ledger-backed, region-aware, fail-closed. Shares the request's DB transaction."""
    return LedgerFundingGateway(db)
