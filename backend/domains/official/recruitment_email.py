"""Official EgvoX recruitment notices: localized in-app notification + email for Official Project invitations.

The sender is "Official EgvoX", EgvoX's internal recruitment for enterprise Official Projects. The texts are fixed
templates filled with facts of the allocation (project, work package, role, capacity, reply-by date). The project
manager's optional invitation note is quoted as part of the structured offer; this is not free-form messaging. Each
email attempt is recorded with its outcome through official_record_recruitment_email; delivery is never assumed.
"""
from __future__ import annotations

from html import escape
from typing import Any

from domains.discovery.api.router import _loads
from shared.config import settings
from shared.email_delivery import OutboundEmail, default_email_provider, deliver_with_retry
from shared.security import Actor

SENDER = "Official EgvoX"
ROLE = {"freelancer_contributor": ("Video Contributor", "Kontributor Video"),
        "freelancer_annotator": ("Data Annotator", "Anotator Data"),
        "freelancer_qa_specialist": ("QA Specialist", "Spesialis QA")}
PERIOD = {"day": ("day", "hari"), "week": ("week", "minggu"), "month": ("month", "bulan")}
FREELANCER_EVENTS = ("invited", "withdrawn", "released")
STAFF_EVENTS = ("accepted", "declined")


def _date(value: Any) -> str:
    return str(value or "")[:10]


def notice_copy(event: str, locale: str, ctx: dict, reason: str = "") -> tuple[str, str]:
    """Fixed title and body for one recipient language."""
    idn = locale == "id"
    i = 1 if idn else 0
    role = ROLE.get(ctx.get("role_id"), (ctx.get("role_id") or "", ctx.get("role_id") or ""))[i]
    period = PERIOD.get(ctx.get("capacity_period"), ("", ""))[i]
    work = f"{ctx.get('project_code')} · {ctx.get('work_package_code')} · {ctx.get('work_package_title')}"
    who = (ctx.get("freelancer") or {}).get("display_name") or ("Freelancer")
    if event == "invited":
        title = f"{SENDER}: undangan rekrutmen untuk Anda" if idn else f"{SENDER}: you are invited to a project"
        body = (f"{SENDER} mengundang Anda ke {work} sebagai {role}, kapasitas {ctx.get('capacity_units')} per {period}. "
                f"Jawab sebelum {_date(ctx.get('expires_at'))}. Konfirmasi kapasitas ini tidak mengikat; penugasan berbayar menyusul terpisah."
                if idn else
                f"{SENDER} invites you to {work} as {role}, capacity {ctx.get('capacity_units')} per {period}. "
                f"Reply by {_date(ctx.get('expires_at'))}. This capacity confirmation is non-binding; a funded engagement follows separately.")
    elif event in ("withdrawn", "released"):
        title = f"{SENDER}: alokasi project ditutup" if idn else f"{SENDER}: project allocation closed"
        state = {"withdrawn": ("withdrawn", "ditarik"), "released": ("released", "dilepas")}[event][i]
        body = (f"Alokasi Anda untuk {work} telah {state}." if idn else f"Your allocation for {work} was {state}.")
        if reason:
            body += (f" Alasan: {reason[:300]}" if idn else f" Reason: {reason[:300]}")
    elif event == "accepted":
        title = "Freelancer mengonfirmasi kapasitas" if idn else "Freelancer confirmed capacity"
        body = (f"{who} menerima undangan {work}." if idn else f"{who} accepted the invitation for {work}.")
    else:
        title = "Freelancer menolak undangan" if idn else "Freelancer declined the invitation"
        body = (f"{who} menolak undangan {work}." if idn else f"{who} declined the invitation for {work}.")
        if reason:
            body += (f" Alasan: {reason[:300]}" if idn else f" Reason: {reason[:300]}")
    return title, body


def notice_email(recipient: str, locale: str, title: str, body: str, ctx: dict, event: str) -> OutboundEmail:
    idn = locale == "id"
    base = settings.public_web_url.rstrip("/") + ("/id" if idn else "")
    if event in FREELANCER_EVENTS:
        url, cta = f"{base}/workspace?tab=offers", ("Buka Penawaran Rekrutmen" if idn else "Open Recruitment Offers")
    else:
        url, cta = f"{base}/workspace", ("Buka Workspace" if idn else "Open Workspace")
    note = (ctx.get("message") or "").strip() if event == "invited" else ""
    note_label = "Catatan dari Official EgvoX" if idn else "Note from Official EgvoX"
    scope = (ctx.get("scope") or "").strip() if event == "invited" else ""
    scope_label = "Lingkup pekerjaan" if idn else "Scope of work"
    text = f"{title}\n\n{body}\n"
    html = f"<p><strong>{escape(title)}</strong></p><p>{escape(body)}</p>"
    if scope:
        text += f"\n{scope_label}: {scope[:1500]}\n"
        html += f"<p><strong>{escape(scope_label)}:</strong> {escape(scope[:1500])}</p>"
    if note:
        text += f"\n{note_label}: {note[:1000]}\n"
        html += f"<p><strong>{escape(note_label)}:</strong> {escape(note[:1000])}</p>"
    text += f"\n{cta}: {url}\n\n— {SENDER}"
    html += f"<p><a href=\"{escape(url, quote=True)}\">{escape(cta)}</a></p><p>— {escape(SENDER)}</p>"
    return OutboundEmail(recipient=recipient, subject=f"{SENDER} — {title}", text=text, html=html)


async def notify_allocation(db, actor: Actor, allocation_id: str, event: str, reason: str = "") -> dict:
    """Creates the localized in-app notification(s) and sends the email(s) for one allocation event."""
    ctx = _loads(await db.fetchval("select public.official_recruitment_email_context($1::uuid)", allocation_id), None)
    if not ctx:
        return {"email": []}
    if event in FREELANCER_EVENTS:
        recipients = [ctx.get("freelancer") or {}]
        notif_event = "official.allocation.invited" if event == "invited" else "official.allocation.closed"
    else:
        seen: set[str] = set()
        recipients = []
        for staff in ctx.get("staff") or []:
            if staff.get("user_id") and staff["user_id"] not in seen and staff["user_id"] != actor.user_id:
                seen.add(staff["user_id"])
                recipients.append(staff)
        notif_event = f"official.allocation.{event}"
    outcomes = []
    for person in recipients:
        uid = person.get("user_id")
        if not uid or uid == actor.user_id:
            continue
        locale = person.get("locale") or "id"
        title, body = notice_copy(event, locale, ctx, reason)
        await db.execute("""insert into public.notifications(recipient_user_id,event_type,title,body,resource_type,resource_id,actor_user_id)
          values($1::uuid,$2,$3,$4,'workforce_allocation',$5::uuid,$6::uuid)""", uid, notif_event, title, body[:1000], allocation_id, actor.user_id)
        if person.get("account_status") != "active" or not person.get("email"):
            status, code = "skipped", "recipient_unavailable"
        else:
            status, _attempts, code = await deliver_with_retry(default_email_provider(),
                                                               notice_email(person["email"], locale, title, body, ctx, event), max_attempts=2)
        await db.execute("select public.official_record_recruitment_email($1::uuid,$2::uuid,$3,$4,$5,$6)", allocation_id, uid, event, locale, status, code)
        outcomes.append({"recipient_user_id": uid, "status": status, "error_code": code})
    return {"email": outcomes}
