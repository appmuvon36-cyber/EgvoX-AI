"""Regional payment services (ADR-0003). Region is bound server-side from the organization's legal country."""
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
    min_topup_minor: int
    max_topup_minor: int


REGIONS: dict[str, RegionConfig] = {
    "international": RegionConfig("international", "stripe", "USD", "en", 1_000, 100_000_000),
    "indonesia": RegionConfig("indonesia", "midtrans", "IDR", "id", 5_000_000, 100_000_000_000),
}
CURRENCY_REGION = {cfg.currency: name for name, cfg in REGIONS.items()}


def region_for_country(country_code: str) -> Region:
    return "indonesia" if (country_code or "").upper() == "ID" else "international"


def validate_amount(region: str, amount_minor: int) -> str | None:
    cfg = REGIONS[region]
    if not isinstance(amount_minor, int) or isinstance(amount_minor, bool):
        return "Amount must be an integer in minor units"
    if amount_minor < cfg.min_topup_minor or amount_minor > cfg.max_topup_minor:
        return f"Amount must be between {cfg.min_topup_minor} and {cfg.max_topup_minor} minor units"
    if cfg.currency == "IDR" and amount_minor % 100:
        return "IDR amounts must be whole rupiah"
    return None
