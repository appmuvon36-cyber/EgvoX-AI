"""Phase 17 — Finance control plane for enterprise invoices (Master PRD v1.3 Phase 17 finance; PHASE_17_PLAN.md §2 items 4-5).

Credit notes against paid enterprise invoices refund through the provider that settled the invoice (Stripe/Midtrans) or,
for invoices settled offline, by a bank transfer confirmed by a second finance operator. Every movement is an append-only
compensating ledger posting (enterprise prepaid -> refund pending -> clearing; recognised revenue reversed when the credit
reaches it; failures reverse back). Amounts already drawn into production must be released before they can be credited.
Offline bank-transfer settlements are recorded by one finance operator and approved or rejected by a different one; only an
approved settlement pays the invoice. All rules are enforced in the database; this API resolves the actor and calls them.
"""
from __future__ import annotations

import hashlib
import re
from datetime import date
from typing import Literal
from uuid import UUID

from fastapi import APIRouter, Depends, Header, HTTPException, Query
from pydantic import BaseModel, ConfigDict, Field

from domains.discovery.api.router import _loads
from domains.payments.providers import ProviderError, ProviderUnavailable, midtrans_adapter, provider_configured, stripe_adapter
from domains.production.api.router import DB_ERRORS, _db_error, _event, _has, _notify, _row
from shared.security import Actor, db_connection, rate_limit, require_actor, require_permission

router = APIRouter(tags=["finance control plane"])
REFUND_NOTICE = ("A credit note reduces what the enterprise owes or returns money it paid. Refund completion is confirmed only by the payment "
                 "provider or, for bank transfers, by a second finance operator with the bank reference.")
BANK_REF = r"^[A-Za-z0-9][A-Za-z0-9 ./:_-]{3,79}$"
SHA256 = r"^[a-fA-F0-9]{64}$"


class CreditNoteInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    amount_minor: int = Field(gt=0, le=10**13)
    reason: str = Field(min_length=10, max_length=1000)


class BankSettlementInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    amount_minor: int = Field(gt=0, le=10**13)
    bank_reference: str = Field(pattern=BANK_REF)
    value_date: date
    evidence_sha256: str = Field(pattern=SHA256)
    notes: str = Field(default="", max_length=1000)


class DecisionInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    decision: Literal["approved", "rejected"]
    reason: str = Field(default="", max_length=1000)


class BankRefundInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    bank_reference: str = Field(pattern=BANK_REF)
    evidence_sha256: str = Field(pattern=SHA256)


class CancelInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    reason: str = Field(min_length=5, max_length=1000)


def _key(header: str | None) -> str:
    if not header or not re.fullmatch(r"[A-Za-z0-9._:-]{8,128}", header):
        raise HTTPException(428, "A valid Idempotency-Key header is required")
    return header


async def _finance_reader(db, actor: Actor) -> None:
    for perm in ("finance.payments.read", "finance.enterprise.credit_note", "finance.enterprise.settlement", "enterprise.invoice.manage"):
        if await _has(db, perm):
            await require_permission(db, actor, perm)
            return
    raise HTTPException(403, "Insufficient permission")


async def _owners(db, invoice_id: str) -> list[str]:
    return [str(u) for u in (_loads(await db.fetchval("select public.finance_invoice_owner_recipients($1::uuid)", invoice_id), []) or [])]


async def _invoice(db, invoice_id) -> dict:
    i = _loads(await db.fetchval("select public.finance_invoice_header($1::uuid)", invoice_id), None)
    if not i:
        raise HTTPException(404, "Invoice not found")
    return i


# ------------------------------------------------------------------------------------------------------------- reads
@router.get("/admin/finance/enterprise-invoices")
async def list_invoices(status: Literal["issued", "paid", "void"] | None = None, q: str | None = Query(default=None, max_length=80),
                        actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _finance_reader(db, actor)
    items = _loads(await db.fetchval("select public.finance_invoice_list($1,$2)", status, (q or "").strip() or None), []) or []
    return {"items": items,
            "permissions": {"credit_note": await _has(db, "finance.enterprise.credit_note"), "settlement": await _has(db, "finance.enterprise.settlement")}}


@router.get("/admin/finance/enterprise-invoices/{invoice_id}")
async def invoice_detail(invoice_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _finance_reader(db, actor)
    i = await _invoice(db, invoice_id)
    position = _loads(await db.fetchval("select public.invoice_credit_position($1::uuid)", invoice_id), {}) or {}
    notes = [_row(r) for r in await db.fetch("""select c.id,c.number,c.amount_minor,c.revenue_reversed_minor,c.reason,c.refund_method,c.status,c.bank_reference,
      c.failure_reason,c.issued_at,c.completed_at,c.issued_by=$2::uuid issued_by_me,c.refund_id,r.status refund_status
      from public.enterprise_credit_notes c left join public.refunds r on r.id=c.refund_id where c.invoice_id=$1::uuid order by c.issued_at""", invoice_id, actor.user_id)]
    settlements = [_row(r) for r in await db.fetch("""select id,amount_minor,bank_reference,value_date,evidence_sha256,notes,status,recorded_at,decided_at,
      decision_reason,recorded_by=$2::uuid recorded_by_me from public.enterprise_bank_settlements where invoice_id=$1::uuid order by recorded_at""", invoice_id, actor.user_id)]
    orders = [_row(r) for r in await db.fetch("""select id,provider,provider_order_id,status,amount_minor,created_at,settled_at from public.payment_orders
      where enterprise_invoice_id=$1::uuid order by created_at""", invoice_id)]
    return {"invoice": i, "position": position, "credit_notes": notes, "bank_settlements": settlements, "payment_orders": orders,
            "permissions": {"credit_note": await _has(db, "finance.enterprise.credit_note"), "settlement": await _has(db, "finance.enterprise.settlement")},
            "notice": REFUND_NOTICE}


@router.get("/admin/finance/bank-settlements")
async def list_bank_settlements(status: Literal["recorded", "approved", "rejected"] | None = "recorded", actor: Actor = Depends(require_actor),
                                db=Depends(db_connection)):
    await _finance_reader(db, actor)
    return {"items": _loads(await db.fetchval("select public.finance_bank_settlement_list($1)", status), []) or []}


@router.get("/admin/finance/credit-notes")
async def list_credit_notes(status: Literal["refund_pending", "refunded", "failed"] | None = None, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _finance_reader(db, actor)
    return {"items": _loads(await db.fetchval("select public.finance_credit_note_list($1)", status), []) or []}


@router.get("/enterprise/organizations/{organization_id}/credit-notes")
async def enterprise_credit_notes(organization_id: UUID, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "enterprise.project.read", str(organization_id))
    rows = await db.fetch("""select c.id,c.number,i.number invoice_number,c.currency,c.amount_minor,c.reason,c.refund_method,c.status,c.issued_at,c.completed_at
      from public.enterprise_credit_notes c join public.enterprise_invoices i on i.id=c.invoice_id where c.organization_id=$1::uuid
      order by c.issued_at desc limit 200""", organization_id)
    return {"items": [_row(r) for r in rows], "notice": REFUND_NOTICE}


# ------------------------------------------------------------------------------------------------------- credit notes
@router.post("/admin/finance/enterprise-invoices/{invoice_id}/credit-notes", status_code=201)
async def issue_credit_note(invoice_id: UUID, payload: CreditNoteInput, idempotency_key: str | None = Header(default=None, alias="Idempotency-Key"),
                            _rate=Depends(rate_limit("finance.credit_note", 30, 3600)), actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    key = _key(idempotency_key)
    await require_permission(db, actor, "finance.enterprise.credit_note")
    i = await _invoice(db, invoice_id)
    if i["status"] == "paid" and i["payment_order_id"] and not provider_configured(i["region"]):
        raise HTTPException(503, "The payment provider for this invoice is not configured; no credit note was issued.")
    key_hash = hashlib.sha256(f"credit_note:{invoice_id}:{key}".encode()).hexdigest()
    try:
        async with db.transaction():
            out = _loads(await db.fetchval("select public.enterprise_credit_note_issue($1::uuid,$2,$3,$4)", invoice_id, payload.amount_minor,
                                           payload.reason.strip(), key_hash), {})
    except DB_ERRORS as exc:
        raise _db_error(exc) from exc
    if out.get("replayed"):
        return out
    if out["refund_method"] == "provider":
        # Submitted inside the request transaction: a provider rejection rolls back the credit note and its postings entirely.
        try:
            if i["region"] == "international":
                ref = await stripe_adapter().refund(out["provider_payment_ref"], payload.amount_minor, out["refund_id"])
            else:
                ref = await midtrans_adapter().refund(out["provider_order_id"], payload.amount_minor, out["refund_id"], payload.reason.strip()[:200])
        except (ProviderError, ProviderUnavailable, AttributeError) as exc:
            raise HTTPException(502, "The payment provider rejected the refund; no credit note was issued.") from exc
        await db.execute("select public.enterprise_credit_note_submitted($1::uuid,$2)", out["id"], ref)
    await _event(db, actor, i["project_id"], "official.credit_note.issued", "credit_note", out["id"],
                 {"number": out["number"], "invoice": i["number"], "amount_minor": payload.amount_minor, "refund_method": out["refund_method"]})
    await _notify(db, actor, await _owners(db, i["id"]), "official.credit_note.issued", "Credit note issued",
                  f"{out['number']} credits {payload.amount_minor} {i['currency']} minor units against {i['number']}; the refund is in progress.",
                  "enterprise_invoice", i["id"])
    return {"id": out["id"], "number": out["number"], "status": "refund_pending", "refund_method": out["refund_method"],
            "amount_minor": payload.amount_minor, "revenue_reversed_minor": out.get("revenue_reversed_minor", 0), "notice": REFUND_NOTICE}


async def _bank_refund(db, actor: Actor, credit_note_id: UUID, action: str, ref: str | None, sha: str | None, reason: str | None) -> dict:
    await require_permission(db, actor, "finance.enterprise.settlement")
    c = await db.fetchrow("""select c.id::text,c.number,c.amount_minor,c.currency,i.id::text invoice_id,i.number invoice_number,i.project_id::text
      from public.enterprise_credit_notes c join public.enterprise_invoices i on i.id=c.invoice_id where c.id=$1::uuid""", credit_note_id)
    if not c:
        raise HTTPException(404, "Credit note not found")
    try:
        async with db.transaction():
            result = await db.fetchval("select public.enterprise_credit_note_bank_refund($1::uuid,$2,$3,$4,$5)", credit_note_id, action, ref, sha, reason)
    except DB_ERRORS as exc:
        raise _db_error(exc) from exc
    await _event(db, actor, c["project_id"], f"official.credit_note.bank_refund_{'confirmed' if action == 'confirm' else 'canceled'}", "credit_note", c["id"],
                 {"number": c["number"]})
    if result == "refunded":
        await _notify(db, actor, await _owners(db, c["invoice_id"]), "official.credit_note.refunded", "Refund sent",
                      f"{c['number']}: the bank transfer refund against {c['invoice_number']} was confirmed.", "enterprise_invoice", c["invoice_id"])
    return {"id": c["id"], "status": result}


@router.post("/admin/finance/credit-notes/{credit_note_id}/confirm-bank-refund")
async def confirm_bank_refund(credit_note_id: UUID, payload: BankRefundInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    return await _bank_refund(db, actor, credit_note_id, "confirm", payload.bank_reference.strip(), payload.evidence_sha256.lower(), None)


@router.post("/admin/finance/credit-notes/{credit_note_id}/cancel")
async def cancel_bank_refund(credit_note_id: UUID, payload: CancelInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    return await _bank_refund(db, actor, credit_note_id, "cancel", None, None, payload.reason.strip())


# --------------------------------------------------------------------------------------------- offline bank settlement
@router.post("/admin/finance/enterprise-invoices/{invoice_id}/bank-settlements", status_code=201)
async def record_bank_settlement(invoice_id: UUID, payload: BankSettlementInput, _rate=Depends(rate_limit("finance.bank_settlement", 60, 3600)),
                                 actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "finance.enterprise.settlement")
    i = await _invoice(db, invoice_id)
    try:
        async with db.transaction():
            sid = str(await db.fetchval("select public.enterprise_bank_settlement_record($1::uuid,$2,$3,$4,$5,$6)", invoice_id, payload.amount_minor,
                                        payload.bank_reference.strip(), payload.value_date, payload.evidence_sha256.lower(), payload.notes.strip()))
    except DB_ERRORS as exc:
        if type(exc).__name__ == "UniqueViolationError":
            raise HTTPException(409, "This invoice or bank reference already has a bank settlement in verification or approved") from exc
        raise _db_error(exc) from exc
    await _event(db, actor, i["project_id"], "official.bank_settlement.recorded", "bank_settlement", sid, {"invoice": i["number"], "amount_minor": payload.amount_minor})
    return {"id": sid, "status": "recorded", "notice": "A different finance operator must approve this settlement before the invoice is paid."}


@router.post("/admin/finance/bank-settlements/{settlement_id}/decision")
async def decide_bank_settlement(settlement_id: UUID, payload: DecisionInput, actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await require_permission(db, actor, "finance.enterprise.settlement")
    s = await db.fetchrow("""select s.id::text,i.id::text invoice_id,i.number,i.project_id::text,i.currency,s.amount_minor from public.enterprise_bank_settlements s
      join public.enterprise_invoices i on i.id=s.invoice_id where s.id=$1::uuid""", settlement_id)
    if not s:
        raise HTTPException(404, "Bank settlement not found")
    try:
        async with db.transaction():
            out = _loads(await db.fetchval("select public.enterprise_bank_settlement_decide($1::uuid,$2,$3)", settlement_id, payload.decision,
                                           payload.reason.strip() or None), {})
    except DB_ERRORS as exc:
        raise _db_error(exc) from exc
    await _event(db, actor, s["project_id"], f"official.bank_settlement.{payload.decision}", "bank_settlement", s["id"], {"invoice": s["number"]})
    if payload.decision == "approved":
        await _notify(db, actor, await _owners(db, s["invoice_id"]), "official.invoice.paid", "Invoice paid",
                      f"{s['number']} was paid by bank transfer ({s['amount_minor']} {s['currency'].strip()} minor units).", "enterprise_invoice", s["invoice_id"])
    return out
