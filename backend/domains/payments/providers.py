"""Payment provider adapters (ADR-0003).

International: Stripe (Checkout Sessions for top-ups, Refunds, Connect Express accounts + Transfers for payouts).
Indonesia: Midtrans (Snap for top-ups, Core API refunds, Iris beneficiaries + payouts).
Hosted payment pages only — EgvoX never handles card or bank credentials beyond Iris beneficiary registration.
HTTP transport is injectable so automated tests never call providers. Missing credentials => adapter unavailable.
"""
from __future__ import annotations

import base64
import hashlib
import hmac
import time
import uuid
from dataclasses import dataclass
from typing import Any

import httpx

from shared.config import settings

_TRANSPORT: httpx.AsyncBaseTransport | None = None  # tests inject httpx.MockTransport


class ProviderError(Exception):
    def __init__(self, message: str, status: int | None = None):
        super().__init__(message)
        self.status = status


class ProviderUnavailable(Exception):
    pass


def _client(**kwargs: Any) -> httpx.AsyncClient:
    return httpx.AsyncClient(timeout=20, transport=_TRANSPORT, **kwargs)


# --------------------------------------------------------------------------------------- webhook verification (pure)
def verify_stripe_signature(payload: bytes, header: str | None, secret: str, tolerance: int = 300, now: int | None = None) -> bool:
    """Stripe-Signature: t=<ts>,v1=<hex HMAC-SHA256(secret, f"{t}.{payload}")>; rejects stale timestamps."""
    if not header or not secret:
        return False
    parts: dict[str, list[str]] = {}
    for item in header.split(","):
        key, _, value = item.strip().partition("=")
        parts.setdefault(key, []).append(value)
    try:
        timestamp = int(parts.get("t", [""])[0])
    except ValueError:
        return False
    if abs((now or int(time.time())) - timestamp) > tolerance:
        return False
    expected = hmac.new(secret.encode(), f"{timestamp}.".encode() + payload, hashlib.sha256).hexdigest()
    return any(hmac.compare_digest(expected, candidate) for candidate in parts.get("v1", []))


def midtrans_signature(order_id: str, status_code: str, gross_amount: str, server_key: str) -> str:
    return hashlib.sha512(f"{order_id}{status_code}{gross_amount}{server_key}".encode()).hexdigest()


def verify_midtrans_notification(payload: dict[str, Any], server_key: str) -> bool:
    if not server_key:
        return False
    try:
        expected = midtrans_signature(str(payload["order_id"]), str(payload["status_code"]), str(payload["gross_amount"]), server_key)
    except KeyError:
        return False
    return hmac.compare_digest(expected, str(payload.get("signature_key", "")))


def idr_minor_to_rupiah(amount_minor: int) -> int:
    if amount_minor % 100:
        raise ValueError("IDR amount must be whole rupiah")
    return amount_minor // 100


def rupiah_string_to_minor(value: str) -> int:
    """Midtrans gross_amount like '150000.00' -> minor units (sen)."""
    whole, _, frac = str(value).partition(".")
    if not whole.isdigit() or (frac and (not frac.isdigit() or len(frac) > 2)):
        raise ValueError("invalid Midtrans amount")
    return int(whole) * 100 + int((frac + "00")[:2] or 0)


# --------------------------------------------------------------------------------------- Stripe
@dataclass(frozen=True)
class CheckoutResult:
    session_ref: str
    redirect_url: str


class StripeAdapter:
    provider = "stripe"

    def __init__(self, secret_key: str, api_base: str):
        self.secret_key = secret_key
        self.api_base = api_base.rstrip("/")

    async def _post(self, path: str, data: dict[str, Any], idempotency_key: str | None = None) -> dict[str, Any]:
        headers = {"Authorization": f"Bearer {self.secret_key}"}
        if idempotency_key:
            headers["Idempotency-Key"] = idempotency_key
        async with _client() as client:
            response = await client.post(f"{self.api_base}{path}", data=data, headers=headers)
        body = response.json() if response.content else {}
        if response.status_code >= 400:
            raise ProviderError(str(body.get("error", {}).get("message", "Stripe request failed"))[:300], response.status_code)
        return body

    async def create_checkout(self, order_id: str, amount_minor: int, currency: str, success_url: str, cancel_url: str,
                              idempotency_key: str) -> CheckoutResult:
        body = await self._post("/v1/checkout/sessions", {
            "mode": "payment", "client_reference_id": order_id, "success_url": success_url, "cancel_url": cancel_url,
            "line_items[0][quantity]": "1", "line_items[0][price_data][currency]": currency.lower(),
            "line_items[0][price_data][unit_amount]": str(amount_minor),
            "line_items[0][price_data][product_data][name]": "EgvoX recruitment funding",
            "metadata[order_id]": order_id, "payment_intent_data[metadata][order_id]": order_id,
        }, idempotency_key)
        return CheckoutResult(body["id"], body["url"])

    async def refund(self, payment_ref: str, amount_minor: int, refund_id: str) -> str:
        body = await self._post("/v1/refunds", {"payment_intent": payment_ref, "amount": str(amount_minor), "metadata[refund_id]": refund_id},
                                f"refund-{refund_id}")
        return body["id"]

    async def create_connected_account(self, email: str, freelancer_user_id: str) -> str:
        body = await self._post("/v1/accounts", {"type": "express", "email": email, "capabilities[transfers][requested]": "true",
                                                 "metadata[freelancer_user_id]": freelancer_user_id}, f"acct-{freelancer_user_id}")
        return body["id"]

    async def account_link(self, account_id: str, refresh_url: str, return_url: str) -> str:
        body = await self._post("/v1/account_links", {"account": account_id, "refresh_url": refresh_url, "return_url": return_url,
                                                      "type": "account_onboarding"})
        return body["url"]

    async def transfer(self, account_id: str, amount_minor: int, currency: str, payout_id: str) -> str:
        body = await self._post("/v1/transfers", {"amount": str(amount_minor), "currency": currency.lower(), "destination": account_id,
                                                  "metadata[payout_id]": payout_id}, f"payout-{payout_id}")
        return body["id"]


# --------------------------------------------------------------------------------------- Midtrans
class MidtransAdapter:
    provider = "midtrans"

    def __init__(self, server_key: str, production: bool, iris_creator_key: str | None):
        self.server_key = server_key
        self.iris_creator_key = iris_creator_key
        self.snap_base = "https://app.midtrans.com" if production else "https://app.sandbox.midtrans.com"
        self.core_base = "https://api.midtrans.com" if production else "https://api.sandbox.midtrans.com"
        self.iris_base = "https://app.midtrans.com/iris" if production else "https://app.sandbox.midtrans.com/iris"

    @staticmethod
    def _basic(key: str) -> str:
        return "Basic " + base64.b64encode(f"{key}:".encode()).decode()

    async def _request(self, method: str, url: str, key: str, payload: dict[str, Any] | None = None) -> dict[str, Any]:
        async with _client() as client:
            response = await client.request(method, url, json=payload, headers={"Authorization": self._basic(key), "Accept": "application/json"})
        body: Any = response.json() if response.content else {}
        if isinstance(body, list):
            return {"beneficiaries": body} if response.status_code < 400 else {}
        if response.status_code >= 400:
            message = body.get("error_messages") or body.get("status_message") or "Midtrans request failed"
            raise ProviderError(str(message)[:300], response.status_code)
        return body

    async def create_checkout(self, order_id: str, amount_minor: int, finish_url: str, customer_email: str) -> CheckoutResult:
        body = await self._request("POST", f"{self.snap_base}/snap/v1/transactions", self.server_key, {
            "transaction_details": {"order_id": order_id, "gross_amount": idr_minor_to_rupiah(amount_minor)},
            "item_details": [{"id": "egvox-recruitment-funding", "price": idr_minor_to_rupiah(amount_minor), "quantity": 1, "name": "EgvoX recruitment funding"}],
            "customer_details": {"email": customer_email} if customer_email else {},
            "callbacks": {"finish": finish_url},
        })
        return CheckoutResult(body["token"], body["redirect_url"])

    async def refund(self, order_id: str, amount_minor: int, refund_id: str, reason: str) -> str:
        body = await self._request("POST", f"{self.core_base}/v2/{order_id}/refund", self.server_key,
                                   {"refund_key": refund_id, "amount": idr_minor_to_rupiah(amount_minor), "reason": reason[:200]})
        if str(body.get("status_code")) not in {"200", "201"}:
            raise ProviderError(str(body.get("status_message", "Midtrans refund rejected"))[:300])
        return str(body.get("refund_key", refund_id))

    def _iris_key(self) -> str:
        if not self.iris_creator_key:
            raise ProviderUnavailable("Midtrans Iris payouts are not configured")
        return self.iris_creator_key

    async def create_beneficiary(self, alias: str, name: str, bank: str, account: str, email: str) -> str:
        await self._request("POST", f"{self.iris_base}/api/v1/beneficiaries", self._iris_key(),
                            {"name": name, "account": account, "bank": bank, "alias_name": alias, "email": email})
        return alias

    async def create_payout(self, beneficiary_alias: str, amount_minor: int, payout_id: str) -> str:
        """Bank details are read from the Iris beneficiary record; EgvoX stores only the alias and a masked hint."""
        beneficiaries = await self._request("GET", f"{self.iris_base}/api/v1/beneficiaries", self._iris_key())
        rows = beneficiaries if isinstance(beneficiaries, list) else beneficiaries.get("beneficiaries", [])
        match = next((b for b in rows if b.get("alias_name") == beneficiary_alias), None)
        if not match:
            raise ProviderError("Iris beneficiary not found")
        body = await self._request("POST", f"{self.iris_base}/api/v1/payouts", self._iris_key(), {"payouts": [{
            "beneficiary_name": match["name"], "beneficiary_account": match["account"], "beneficiary_bank": match["bank"],
            "amount": str(idr_minor_to_rupiah(amount_minor)), "notes": f"EgvoX payout {payout_id[:8]}"}]})
        return str(body["payouts"][0]["reference_no"])

    async def payout_status(self, reference_no: str) -> str:
        body = await self._request("GET", f"{self.iris_base}/api/v1/payouts/{reference_no}", self._iris_key())
        return str(body.get("status", "unknown"))


def stripe_adapter() -> StripeAdapter | None:
    return StripeAdapter(settings.stripe_secret_key, settings.stripe_api_base) if settings.stripe_secret_key else None


def midtrans_adapter() -> MidtransAdapter | None:
    if not settings.midtrans_server_key:
        return None
    return MidtransAdapter(settings.midtrans_server_key, settings.midtrans_is_production, settings.midtrans_iris_creator_key)


def provider_configured(region: str) -> bool:
    if region == "international":
        return bool(settings.stripe_secret_key and settings.stripe_webhook_secret)
    return bool(settings.midtrans_server_key)


# --------------------------------------------------------------------------------------- credential verification
async def verify_credentials(region: str) -> dict[str, Any]:
    """Read-only credential check used by the release-readiness console. It never creates a charge, customer or payout:
    Stripe reads the account balance; Midtrans asks for the status of a random, non-existent order (404 = key accepted)."""
    if not provider_configured(region):
        return {"status": "not_configured"}
    try:
        async with _client() as client:
            if region == "international":
                r = await client.get(f"{settings.stripe_api_base.rstrip('/')}/v1/balance",
                                     headers={"Authorization": f"Bearer {settings.stripe_secret_key}"})
                ok, live = r.status_code == 200, (r.json() if r.status_code == 200 and r.content else {}).get("livemode")
                mode = "live" if live else ("test" if ok else None)
            else:
                base = "https://api.midtrans.com" if settings.midtrans_is_production else "https://api.sandbox.midtrans.com"
                r = await client.get(f"{base}/v2/egvox-credential-check-{uuid.uuid4().hex}/status",
                                     headers={"Authorization": MidtransAdapter._basic(settings.midtrans_server_key or ""), "Accept": "application/json"})
                body = r.json() if r.content else {}
                code = str(body.get("status_code", r.status_code))
                ok, mode = code == "404", ("production" if settings.midtrans_is_production else "sandbox")
    except (httpx.HTTPError, ValueError):
        return {"status": "unreachable"}
    if ok:
        return {"status": "verified", "mode": mode}
    return {"status": "rejected", "http_status": r.status_code}
