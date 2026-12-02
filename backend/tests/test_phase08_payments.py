import asyncio
import hashlib
import hmac
import json
import time
from pathlib import Path

import httpx
import pytest
from pydantic import ValidationError

from domains.contracts.api.router import CommissionPolicyInput
from domains.contracts.fees import CommissionPolicy, compute_waterfall
from domains.contracts.funding import LedgerFundingGateway
from domains.payments import ledger, providers
from domains.payments.providers import (
    MidtransAdapter, ProviderError, StripeAdapter, idr_minor_to_rupiah, midtrans_signature, rupiah_string_to_minor,
    verify_midtrans_notification, verify_stripe_signature,
)
from domains.payments.regions import REGIONS, validate_amount

ROOT = Path(__file__).resolve().parents[2]
MIGRATION = (ROOT / "supabase/migrations/20261130000400_phase08_regional_payments_ledger.sql").read_text()
MAIN = (ROOT / "backend/app/main.py").read_text()
CI = (ROOT / ".github/workflows/ci.yml").read_text()


def stripe_header(payload: bytes, secret: str, ts: int | None = None) -> str:
    ts = ts or int(time.time())
    return f"t={ts},v1=" + hmac.new(secret.encode(), f"{ts}.".encode() + payload, hashlib.sha256).hexdigest()


def test_stripe_signature_verification():
    body = b'{"id":"evt_1"}'
    assert verify_stripe_signature(body, stripe_header(body, "whsec_test"), "whsec_test")
    assert not verify_stripe_signature(body + b" ", stripe_header(body, "whsec_test"), "whsec_test")
    assert not verify_stripe_signature(body, stripe_header(body, "other"), "whsec_test")
    assert not verify_stripe_signature(body, stripe_header(body, "whsec_test", int(time.time()) - 3600), "whsec_test")
    assert not verify_stripe_signature(body, None, "whsec_test") and not verify_stripe_signature(body, "garbage", "whsec_test")


def test_midtrans_signature_and_amounts():
    payload = {"order_id": "EGX-ID-1", "status_code": "200", "gross_amount": "150000.00"}
    payload["signature_key"] = midtrans_signature("EGX-ID-1", "200", "150000.00", "SB-server-key")
    assert verify_midtrans_notification(payload, "SB-server-key")
    assert not verify_midtrans_notification({**payload, "gross_amount": "1.00"}, "SB-server-key")
    assert not verify_midtrans_notification(payload, "")
    assert rupiah_string_to_minor("150000.00") == 15_000_000 and rupiah_string_to_minor("150000") == 15_000_000
    assert idr_minor_to_rupiah(15_000_000) == 150_000
    with pytest.raises(ValueError):
        idr_minor_to_rupiah(15_000_050)
    with pytest.raises(ValueError):
        rupiah_string_to_minor("1e5")


def test_regions_are_bound_to_provider_and_currency():
    assert REGIONS["international"].provider == "stripe" and REGIONS["international"].currency == "USD"
    assert REGIONS["indonesia"].provider == "midtrans" and REGIONS["indonesia"].currency == "IDR"
    # Country → region mapping and provider limits are configuration since Phase 19 (see test_phase19_global_operations).
    assert validate_amount("international", 0) and validate_amount("international", 1000) is None
    assert validate_amount("indonesia", 5_000_050) and validate_amount("indonesia", 5_000_000) is None


def test_ledger_postings_are_balanced_and_fee_split_must_match_gross():
    for entries in (ledger.topup_settled("o", 100), ledger.reservation("o", 100), ledger.refund_requested("o", 100),
                    ledger.refund_succeeded("o", 100), ledger.payout_requested("f", 100), ledger.payout_paid("f", 100)):
        assert ledger.is_balanced(entries)
    fees = {"freelancer_gross_minor": 1000, "freelancer_net_minor": 850, "platform_fee_minor": 100, "admin_fee_minor": 20,
            "transaction_fee_minor": 30, "withholding_minor": 0}
    assert ledger.is_balanced(ledger.milestone_acceptance("o", "f", fees))
    with pytest.raises(ValueError):
        ledger.milestone_acceptance("o", "f", {**fees, "freelancer_net_minor": 900})
    with pytest.raises(ValueError):
        ledger.topup_settled("o", 0)


def test_freelancer_borne_fee_waterfall():
    policy = CommissionPolicy(5, "IDR", 1000, "freelancer", 0, 250, "freelancer_borne_v2", 100, 200_000, 150, 0, "indonesia")
    fees = compute_waterfall(100_000_000, policy)
    assert fees.recruiter_total_minor == 100_000_000
    assert fees.platform_fee_minor == 10_000_000 and fees.admin_fee_minor == 1_000_000 + 200_000 and fees.transaction_fee_minor == 1_500_000
    assert fees.freelancer_net_minor == 100_000_000 - 10_000_000 - 1_200_000 - 1_500_000 - 2_500_000
    with pytest.raises(ValueError):
        compute_waterfall(1000, CommissionPolicy(6, "USD", 100, "recruiter", 0, 0, "freelancer_borne_v2"))


def test_commission_policy_contract_is_freelancer_borne_and_regional():
    CommissionPolicyInput(currency="USD", service_fee_bps=800, admin_fee_bps=100, transaction_fee_bps=290, transaction_fee_fixed_minor=30,
                          description="Approved international schedule")
    with pytest.raises(ValidationError):
        CommissionPolicyInput(currency="EUR", service_fee_bps=800, description="unsupported currency")
    with pytest.raises(ValidationError):
        CommissionPolicyInput(currency="USD", service_fee_bps=800, platform_fee_payer="recruiter", description="payer cannot be chosen")


def _capture(handler):
    calls = []

    def wrapped(request: httpx.Request) -> httpx.Response:
        calls.append(request)
        return handler(request)
    return calls, httpx.MockTransport(wrapped)


def test_stripe_adapter_uses_hosted_checkout_with_idempotency(monkeypatch):
    calls, transport = _capture(lambda r: httpx.Response(200, json={"id": "cs_test_1", "url": "https://checkout.stripe.com/c/pay/cs_test_1"}))
    monkeypatch.setattr(providers, "_TRANSPORT", transport)
    result = asyncio.run(StripeAdapter("sk_test_x", "https://api.stripe.com").create_checkout("EGX-INT-1", 2500, "USD", "https://s", "https://c", "topup-1"))
    assert result.redirect_url.startswith("https://checkout.stripe.com")
    req = calls[0]
    body = dict(httpx.QueryParams(req.content.decode()))
    assert req.url.path == "/v1/checkout/sessions" and req.headers["Idempotency-Key"] == "topup-1"
    assert body["line_items[0][price_data][unit_amount]"] == "2500" and body["line_items[0][price_data][currency]"] == "usd"
    assert body["metadata[order_id]"] == "EGX-INT-1" and req.headers["Authorization"] == "Bearer sk_test_x"


def test_midtrans_adapter_uses_snap_in_whole_rupiah(monkeypatch):
    calls, transport = _capture(lambda r: httpx.Response(201, json={"token": "tok", "redirect_url": "https://app.sandbox.midtrans.com/snap/v4/redirection/tok"}))
    monkeypatch.setattr(providers, "_TRANSPORT", transport)
    result = asyncio.run(MidtransAdapter("SB-key", False, None).create_checkout("EGX-ID-1", 15_000_000, "https://egvox.com/id/billing", "a@b.test"))
    assert "sandbox" in result.redirect_url
    payload = json.loads(calls[0].content)
    assert payload["transaction_details"] == {"order_id": "EGX-ID-1", "gross_amount": 150000}
    assert calls[0].headers["Authorization"].startswith("Basic ")


def test_provider_errors_raise(monkeypatch):
    _, transport = _capture(lambda r: httpx.Response(402, json={"error": {"message": "card_declined"}}))
    monkeypatch.setattr(providers, "_TRANSPORT", transport)
    with pytest.raises(ProviderError):
        asyncio.run(StripeAdapter("sk_test_x", "https://api.stripe.com").refund("pi_1", 100, "r1"))


class FakeDB:
    def __init__(self, region, balance):
        self.region, self.balance = region, balance

    async def fetchval(self, query, *args):
        return self.region

    async def fetch(self, query, *args):
        return [{"account_type": "recruiter_available", "balance_minor": self.balance}]


def test_ledger_gateway_fails_closed(monkeypatch):
    from shared.config import settings
    assert asyncio.run(LedgerFundingGateway(FakeDB(None, 0)).check_available("o", "USD", 1)).status == "billing_profile_missing"
    assert asyncio.run(LedgerFundingGateway(FakeDB("international", 10**9)).check_available("o", "IDR", 1)).status == "currency_region_mismatch"
    monkeypatch.setattr(settings, "stripe_secret_key", None)
    assert asyncio.run(LedgerFundingGateway(FakeDB("international", 10**9)).check_available("o", "USD", 1)).status == "provider_not_configured"
    monkeypatch.setattr(settings, "stripe_secret_key", "sk_test_x")
    monkeypatch.setattr(settings, "stripe_webhook_secret", "whsec_x")
    assert asyncio.run(LedgerFundingGateway(FakeDB("international", 99)).check_available("o", "USD", 100)).status == "insufficient"
    assert asyncio.run(LedgerFundingGateway(FakeDB("international", 100)).check_available("o", "USD", 100)).status == "sufficient"


def test_migration_controls():
    lowered = MIGRATION.lower()
    for table in ("billing_profiles", "payment_orders", "provider_events", "invoices", "refunds", "payout_accounts", "payouts",
                  "ledger_accounts", "ledger_transactions", "ledger_entries", "reconciliation_runs"):
        assert f"alter table public.{table} enable row level security" in MIGRATION
    assert "create constraint trigger ledger_entries_balanced" in MIGRATION and "deferrable initially deferred" in MIGRATION
    assert "ledger_entries_immutable" in MIGRATION and "ledger_transactions_immutable" in MIGRATION
    assert "rolbypassrls" in MIGRATION and "egvox_payments" in MIGRATION
    assert "grant select,insert on public.ledger" not in lowered and "insert,update on public.ledger" not in lowered
    assert "(region='international' and provider='stripe' and currency='usd')" in lowered
    assert "billing region is immutable" in MIGRATION
    assert "drop constraint if exists fund_reservations_check" not in lowered


def test_registration_and_ci():
    assert "payments_router" in MAIN
    assert "phase08_regional_payments_ledger.test.sql" in CI
