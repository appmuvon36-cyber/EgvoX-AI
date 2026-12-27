"""Capture errors that carry a stable machine code in error.code (OpenAPI x-error-codes)."""
from typing import Any

from fastapi import HTTPException


class CaptureError(HTTPException):
    def __init__(self, status_code: int, code: str, message: str, details: dict[str, Any] | None = None):
        super().__init__(status_code, message)
        self.code = code
        self.details = details or {}


def device_revoked(status_code: int = 403) -> CaptureError:
    return CaptureError(status_code, "device_revoked", "This device has been revoked")
