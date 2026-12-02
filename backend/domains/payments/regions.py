"""Regional payment services (ADR-0003). Region is bound server-side from the organization's legal country.

Since Phase 19 the country → region mapping and the top-up limits come from configuration (public.country_configurations and
public.provider_country_capabilities, see domains.global_ops.rules). A region still fixes its provider, currency and locale,
because each region is a separately integrated payment provider.
"""
from __future__ import annotations

from dataclasses import dataclass
from typing import Literal

Region = Literal["international", "indonesia"]


@dataclass(frozen=True)
class RegionConfig:
    region: Region
    provider: Literal["stripe", "midtrans"]
    currency: Literal["USD", "IDR"]
    locale: Literal["en", "id"]


REGIONS: dict[str, RegionConfig] = {
    "international": RegionConfig("international", "stripe", "USD", "en"),
    "indonesia": RegionConfig("indonesia", "midtrans", "IDR", "id"),
}
CURRENCY_REGION = {cfg.currency: name for name, cfg in REGIONS.items()}


def validate_amount(region: str, amount_minor: int) -> str | None:
    """Currency rules of the region; provider limits per country are checked against the capability matrix."""
    cfg = REGIONS[region]
    if not isinstance(amount_minor, int) or isinstance(amount_minor, bool):
        return "Amount must be an integer in minor units"
    if amount_minor <= 0:
        return "Amount must be positive"
    if cfg.currency == "IDR" and amount_minor % 100:
        return "IDR amounts must be whole rupiah"
    return None
