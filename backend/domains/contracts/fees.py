"""Fee disclosure waterfall in integer minor units (no floats). Mirrors the database balance checks."""
from __future__ import annotations

from dataclasses import dataclass
from typing import Literal


@dataclass(frozen=True)
class CommissionPolicy:
    version: int
    currency: str
    platform_fee_bps: int
    platform_fee_payer: Literal["recruiter", "freelancer"]
    processing_fee_bps: int
    withholding_bps: int
    fee_model: str = "legacy_v1"
    admin_fee_bps: int = 0
    admin_fee_fixed_minor: int = 0
    transaction_fee_bps: int = 0
    transaction_fee_fixed_minor: int = 0
    region: str | None = None


@dataclass(frozen=True)
class FeeWaterfall:
    currency: str
    commission_policy_version: int
    freelancer_gross_minor: int
    platform_fee_minor: int
    platform_fee_payer: str
    processing_fee_minor: int
    withholding_minor: int
    recruiter_total_minor: int
    freelancer_net_minor: int
    admin_fee_minor: int = 0
    transaction_fee_minor: int = 0

    def as_dict(self) -> dict:
        return dict(self.__dict__)


def bps_of(amount_minor: int, bps: int) -> int:
    """Round half up, integer only."""
    if amount_minor < 0 or bps < 0:
        raise ValueError("amount and basis points must be non-negative")
    return (amount_minor * bps + 5000) // 10000


def compute_waterfall(gross_minor: int, policy: CommissionPolicy) -> FeeWaterfall:
    if not isinstance(gross_minor, int) or isinstance(gross_minor, bool) or gross_minor <= 0:
        raise ValueError("freelancer gross must be a positive integer amount in minor units")
    platform = bps_of(gross_minor, policy.platform_fee_bps)
    processing = bps_of(gross_minor, policy.processing_fee_bps)
    withholding = bps_of(gross_minor, policy.withholding_bps)
    admin = bps_of(gross_minor, policy.admin_fee_bps) + policy.admin_fee_fixed_minor
    transaction = bps_of(gross_minor, policy.transaction_fee_bps) + policy.transaction_fee_fixed_minor
    if policy.fee_model == "freelancer_borne_v2" and (policy.platform_fee_payer != "freelancer" or processing):
        raise ValueError("freelancer-borne policies charge no recruiter-side fees")
    recruiter_total = gross_minor + processing + (platform if policy.platform_fee_payer == "recruiter" else 0)
    net = gross_minor - withholding - admin - transaction - (platform if policy.platform_fee_payer == "freelancer" else 0)
    if net < 0:
        raise ValueError("fees exceed the freelancer gross amount")
    return FeeWaterfall(policy.currency, policy.version, gross_minor, platform, policy.platform_fee_payer, processing,
                        withholding, recruiter_total, net, admin, transaction)
