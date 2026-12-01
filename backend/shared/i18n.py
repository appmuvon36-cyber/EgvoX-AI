"""Localized API error messages (Master PRD §13.1–13.2: English and Bahasa Indonesia).

Error messages are authored in English. When the request asks for Indonesian (``Accept-Language: id``, sent by the
Web BFF for /id pages and by the Expo app), known messages are returned in Bahasa Indonesia; unknown messages fall back
to English unchanged (translation fallback). Error codes and details are never translated.
"""
from __future__ import annotations

from starlette.requests import Request

from shared.messages_id import MESSAGES_ID


def request_locale(request: Request) -> str:
    raw = (request.headers.get("accept-language") or "").strip().lower()
    first = raw.split(",", 1)[0].split(";", 1)[0].strip()
    return "id" if first == "id" or first.startswith("id-") else "en"


def localize(message: str, locale: str) -> str:
    if locale != "id" or not message:
        return message
    exact = MESSAGES_ID.get(message)
    if exact:
        return exact
    # Messages that carry a dynamic suffix after a colon keep the suffix (e.g. a field name) untranslated.
    head, sep, tail = message.partition(": ")
    if sep and head in MESSAGES_ID:
        return f"{MESSAGES_ID[head]}: {tail}"
    return message
