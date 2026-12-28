"""Capture C11: earnings of the contributor (FR-C-70 to FR-C-75). Read only.

Acceptance and disputes post to the ledger in the QA domain, payouts use /payments/{region}, and both keep their own rules. Pending and approved amounts belong
to Capture batches; the other balances belong to the whole account, because it has one wallet per region.
"""
from __future__ import annotations

from typing import Any
from uuid import UUID

from fastapi import APIRouter, Depends, Query

from domains.capture.api.devices import _utc, page_cursor, parse_cursor, require_capture_device
from domains.capture.api.recordings import WORK
from domains.capture.api.tasks import _json
from domains.capture.earnings import bucket, estimate, reason
from shared.security import Actor, db_connection, rate_limit, require_actor, require_permission

router = APIRouter(tags=["capture earnings"])
_OF_CAPTURE = """exists(select 1 from public.qa_review_items i join public.capture_recordings c on c.media_file_id=i.media_file_id
  where i.review_id={}.id and i.active)"""
_RELEASED = """case when a.direction='release' and a.payment_status in ('released','release_blocked') then a.gross_minor
  when a.direction='reversal' and a.payment_status='reversed' then -a.gross_minor else 0 end"""

OPEN_BATCHES = f"""select r.work_order_id::text,w.currency::text currency,t.terms,t.fee_snapshot,r.milestone_sequence,
  coalesce((select m.amount_minor from public.work_order_milestones m where m.work_order_id=w.id and m.terms_version=w.current_terms_version
    and m.sequence=r.milestone_sequence),0) milestone_minor,s.milestone_released,s.released_minor,s.released_units,
  (select jsonb_agg(jsonb_build_object('status',i.status,'duration_ms',i.duration_ms,'capture',c.id is not null)) from public.qa_review_items i
    left join public.capture_recordings c on c.media_file_id=i.media_file_id where i.review_id=r.id and i.active) items
  from public.qa_reviews r join public.work_orders w on w.id=r.work_order_id
  join public.work_order_term_versions t on t.work_order_id=w.id and t.version_number=w.current_terms_version
  cross join lateral (select coalesce(sum({_RELEASED}),0)::bigint released_minor,
    coalesce(sum({_RELEASED}) filter (where a.milestone_sequence=r.milestone_sequence),0)::bigint milestone_released,
    coalesce(sum(case when a.direction<>'reversal' then a.units_milli when a.payment_status='reversed' then -a.units_milli else 0 end),0)::bigint released_units
    from public.acceptance_records a where a.work_order_id=r.work_order_id) s
  where r.contributor_user_id=$1::uuid and r.status in ('submitted','in_review') and {_OF_CAPTURE.format('r')} order by r.submitted_at,r.id"""


async def _contributor(actor: Actor = Depends(require_actor), device: UUID = Depends(require_capture_device), db=Depends(db_connection),
                       _rate=Depends(rate_limit("capture.earnings", 60, 60))) -> Actor:
    await require_permission(db, actor, WORK)
    return actor


@router.get("/capture/earnings/summary")
async def earnings_summary(actor: Actor = Depends(_contributor), db=Depends(db_connection)):
    batches = [{**dict(r), "currency": r["currency"].strip(), **{k: _json(r[k]) for k in ("terms", "fee_snapshot", "items")}} for r in await db.fetch(OPEN_BATCHES, actor.user_id)]
    estimates = estimate(batches)
    waiting = {r["currency"].strip(): r for r in await db.fetch(f"""select a.currency::text currency,sum(a.net_minor)::bigint net_minor,sum((select count(*) from public.qa_review_items i
        join public.capture_recordings c on c.media_file_id=i.media_file_id where i.id=any(a.accepted_item_ids)))::int recordings
      from public.acceptance_records a join public.qa_reviews r on r.id=a.review_id
      where a.contributor_user_id=$1::uuid and a.payment_status='release_blocked' and {_OF_CAPTURE.format('r')} group by 1""", actor.user_id)}
    rows = await db.fetch("""select p.region,p.currency::text currency,p.region=case when (select country_code from public.profiles where id=$1::uuid)='ID'
        then 'indonesia' else 'international' end home,
      coalesce((select sum(b.balance_minor) from public.ledger_account_balances b where b.region=p.region and b.owner_type='freelancer' and b.owner_id=$1::uuid
        and b.account_type='freelancer_payable'),0)::bigint available_minor,
      coalesce((select sum(b.balance_minor) from public.ledger_account_balances b where b.region=p.region and b.owner_type='freelancer' and b.owner_id=$1::uuid
        and b.account_type='payout_pending'),0)::bigint payout_in_progress_minor,
      coalesce((select sum(o.amount_minor) from public.payouts o where o.region=p.region and o.freelancer_user_id=$1::uuid and o.status='paid'),0)::bigint paid_minor
      from public.payment_regions p order by home desc,p.region""", actor.user_id)
    balances: list[dict[str, Any]] = []
    for r in rows:
        currency = r["currency"].strip()
        found = estimates.get(currency, {"pending": bucket(), "approved": bucket()})
        if currency in waiting:
            found["approved"]["recordings"] += waiting[currency]["recordings"]
            found["approved"]["net_minor"] += waiting[currency]["net_minor"]
        money = {k: int(r[k]) for k in ("available_minor", "payout_in_progress_minor", "paid_minor")}
        if r["home"] or any(money.values()) or any(b["recordings"] for b in found.values()):
            balances.append({"region": r["region"], "currency": currency, **found, **money})
    return {"balances": balances}


@router.get("/capture/earnings")
async def earnings_history(cursor: str | None = Query(None, min_length=1, max_length=400), limit: int = Query(20, ge=1, le=100),
                           actor: Actor = Depends(_contributor), db=Depends(db_connection)):
    """Every closed QA batch with a recording and every adjustment by a dispute, newest first."""
    at, last_id = parse_cursor(cursor)
    rows = await db.fetch(f"""select a.id,a.kind,a.review_id,a.dispute_id,a.work_order_id,a.price_basis,a.units_milli,a.direction,a.currency::text currency,a.gross_minor,
        a.net_minor,a.payment_status,a.payment_status_reason,a.created_at,
        (select jsonb_agg(jsonb_build_object('id',c.id,'task_title',t.title,'state',c.state) order by c.created_at,c.id) from public.qa_review_items i
          join public.capture_recordings c on c.media_file_id=i.media_file_id join public.capture_tasks t on t.id=c.task_id
          where i.review_id=a.review_id and i.active) recordings,
        (select count(*) from public.qa_review_items i where i.review_id=a.review_id and i.active)::int batch_files
      from public.acceptance_records a join public.qa_reviews r on r.id=a.review_id where a.contributor_user_id=$1::uuid and {_OF_CAPTURE.format('r')}
      and ($2::timestamptz is null or (a.created_at,a.id)<($2::timestamptz,$3::uuid)) order by a.created_at desc,a.id desc limit $4""",
      actor.user_id, at, last_id, limit + 1)
    return {"items": [_entry(r) for r in rows[:limit]],
            "next_cursor": page_cursor(rows[limit - 1]["created_at"], rows[limit - 1]["id"]) if len(rows) > limit else None}


def _entry(r) -> dict[str, Any]:
    status = {"release_blocked": "release_waiting"}.get(r["payment_status"], r["payment_status"])
    return {"id": str(r["id"]), "kind": "acceptance" if r["kind"] == "batch_acceptance" else "adjustment", "created_at": _utc(r["created_at"]),
            "work_order_id": str(r["work_order_id"]), "review_id": str(r["review_id"]), "dispute_id": str(r["dispute_id"]) if r["dispute_id"] else None,
            "price_basis": r["price_basis"], "units_milli": r["units_milli"], "direction": r["direction"], "currency": r["currency"].strip(),
            "gross_minor": r["gross_minor"], "deductions_minor": r["gross_minor"] - r["net_minor"], "net_minor": r["net_minor"], "status": status,
            "reason": reason(r["payment_status"], r["direction"], r["payment_status_reason"]), "batch_files": r["batch_files"],
            "recordings": _json(r["recordings"])}
