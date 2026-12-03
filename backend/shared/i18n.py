"""Localized API messages (Master PRD §13.1–13.2: English and Bahasa Indonesia).

Messages are authored in English. When the request asks for Indonesian (``Accept-Language: id``, sent by the Web BFF for
/id pages and by the Expo app), known messages are returned in Bahasa Indonesia: exact catalogue entries first, then
templates for messages with dynamic values, then a "head: detail" prefix match. Unknown messages fall back to English
unchanged. Error codes, details, stored business data and hashed artifacts are never translated.
"""
from __future__ import annotations

from typing import Any

from starlette.requests import Request

from shared.messages_id import MESSAGES_ID
from shared.messages_id_patterns import PATTERNS_ID

# Top-level response fields that carry system copy (never business data such as titles or descriptions).
NOTICE_FIELDS = ("notice", "message", "pending_note", "funding_notice", "eligibility_note")


# Translation catalogues per locale: (exact messages, (regex, template) patterns). English is the source language. Adding a
# language adds a catalogue here and a row in public.supported_locales; request handling and business logic do not change.
CATALOGUES: dict[str, tuple[dict[str, str], list]] = {"id": (MESSAGES_ID, PATTERNS_ID)}


def request_locale(request: Request) -> str:
    """First Accept-Language tag that has a catalogue (exact tag, then its base language); English otherwise."""
    raw = (request.headers.get("accept-language") or "").strip()
    for part in raw.split(","):
        tag = part.split(";", 1)[0].strip()
        if not tag:
            continue
        lowered = tag.lower()
        base = lowered.split("-", 1)[0]
        for candidate in (tag, lowered, base):
            if candidate in CATALOGUES:
                return candidate
        if base == "en":
            return "en"
    return "en"


def localize(message: str, locale: str) -> str:
    catalogue = CATALOGUES.get(locale)
    if catalogue is None or not message:
        return message
    exact_catalogue, patterns = catalogue
    exact = exact_catalogue.get(message)
    if exact:
        return exact
    for rx, template in patterns:
        m = rx.match(message)
        if m:
            return m.expand(template)
    # Messages that carry a dynamic suffix after a colon keep the suffix (e.g. a field name) untranslated.
    head, sep, tail = message.partition(": ")
    if sep and head in exact_catalogue:
        return f"{exact_catalogue[head]}: {tail}"
    return message


def localize_payload(payload: Any, locale: str) -> Any:
    """Translate the error message and top-level notice fields of a JSON response body."""
    if locale not in CATALOGUES or not isinstance(payload, dict):
        return payload
    error = payload.get("error")
    if isinstance(error, dict) and isinstance(error.get("message"), str):
        error["message"] = localize(error["message"], locale)
    for key in NOTICE_FIELDS:
        if isinstance(payload.get(key), str):
            payload[key] = localize(payload[key], locale)
    return payload


def localize_notification(item: dict[str, Any], locale: str) -> dict[str, Any]:
    if locale in CATALOGUES:
        for key in ("title", "body"):
            if isinstance(item.get(key), str):
                item[key] = localize(item[key], locale)
    return item
