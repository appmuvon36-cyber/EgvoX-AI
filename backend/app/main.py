from contextlib import asynccontextmanager
import asyncio
import json
import logging
import asyncpg
from uuid import uuid4
from fastapi import FastAPI, Request, HTTPException
from fastapi.exceptions import RequestValidationError
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse, Response
from shared.config import settings
from shared.i18n import localize_payload, request_locale
from domains.identity.api.router import router as identity_router
from domains.organizations.api.router import router as organizations_router
from domains.content.api.router import router as content_router
from domains.freelancer.api.router import router as freelancer_router
from domains.vendor.api.router import router as vendor_router
from domains.discovery.api.router import router as discovery_router
from domains.contracts.api.router import router as contracts_router
from domains.payments.api.router import router as payments_router
from domains.media.api.router import router as media_router
from domains.capture.api.router import router as capture_router
from domains.capture.api.devices import router as capture_devices_router
from domains.capture.api.recordings import router as capture_recordings_router
from domains.capture.api.uploads import router as capture_uploads_router
from domains.capture.api.models import router as capture_models_router
from domains.capture.api.prompts import router as capture_prompts_router
from domains.capture.api.qa_policies import router as capture_qa_policies_router
from domains.capture.api.phone_models import router as capture_phone_models_router
from domains.capture.api.earnings import router as capture_earnings_router
from domains.capture.signing import announce_signing_key
from domains.capture.api.tasks import router as capture_tasks_router
from domains.capture.api.admin_tasks import router as capture_admin_tasks_router
from domains.qa.api.router import router as qa_router
from domains.annotation.api.router import router as annotation_router
from domains.delivery.api.router import router as delivery_router
from domains.crm.api.router import router as crm_router
from domains.official.api.router import router as official_router
from domains.production.api.router import router as production_router
from domains.compliance.api.router import router as compliance_router
from domains.finance.api.router import router as finance_router
from domains.oversight.api.router import router as oversight_router
from domains.platform_admin.api.router import router as platform_admin_router
from domains.platform_admin.api.directory import router as platform_directory_router
from domains.devices.api.router import router as devices_router
from domains.global_ops.api.router import router as global_ops_router
from domains.analytics.api.router import router as analytics_router
from domains.master_data.api.router import router as master_data_router
from domains.referral.api.router import router as referral_router

logger = logging.getLogger("egvox.api")

async def require_restricted_login(pool) -> None:
    """SEC-DB-8: every request runs under RLS, so a login that can skip RLS (postgres, service_role) must never serve traffic."""
    if await pool.fetchval("select rolsuper or rolbypassrls from pg_catalog.pg_roles where rolname=session_user"):
        raise RuntimeError("DATABASE_URL must use the egvox_app login; the configured login can bypass row-level security")


@asynccontextmanager
async def lifespan(app: FastAPI):
    if not settings.database_url:
        raise RuntimeError("DATABASE_URL is required")
    if not settings.supabase_url:
        raise RuntimeError("SUPABASE_URL is required")
    app.state.pool = await asyncpg.create_pool(
        settings.database_url, min_size=1, max_size=10, command_timeout=30,
        server_settings={"application_name": "egvox-api"})
    try:
        await require_restricted_login(app.state.pool)
    except BaseException:
        await app.state.pool.close()
        raise
    announce_signing_key()
    worker_task = None
    if settings.lifecycle_worker_enabled:
        from workers.freelancer_lifecycle import run_worker

        async def supervise_lifecycle_worker():
            while True:
                try:
                    await run_worker()
                except asyncio.CancelledError:
                    raise
                except Exception:
                    logger.exception("freelancer_lifecycle_worker_start_failed; retrying")
                    await asyncio.sleep(max(5, settings.lifecycle_worker_poll_seconds * 5))

        worker_task = asyncio.create_task(
            supervise_lifecycle_worker(), name="egvox-freelancer-lifecycle-worker"
        )
    media_task = None
    if settings.media_worker_enabled:
        from workers.media_pipeline import run_media_worker

        async def supervise_media_worker():
            while True:
                try:
                    await run_media_worker()
                except asyncio.CancelledError:
                    raise
                except Exception:
                    logger.exception("media_worker_start_failed; retrying")
                    await asyncio.sleep(max(10, settings.media_worker_poll_seconds * 5))

        media_task = asyncio.create_task(supervise_media_worker(), name="egvox-media-worker")
    push_task = None
    if settings.push_worker_enabled:
        from workers.push_notifications import run_push_worker

        async def supervise_push_worker():
            while True:
                try:
                    await run_push_worker()
                except asyncio.CancelledError:
                    raise
                except Exception:
                    logger.exception("push_worker_start_failed; retrying")
                    await asyncio.sleep(max(10, settings.push_worker_poll_seconds * 5))

        push_task = asyncio.create_task(supervise_push_worker(), name="egvox-push-worker")
    reminder_task = None
    if settings.onboarding_reminder_worker_enabled:
        from workers.onboarding_reminders import run_onboarding_reminder_worker

        async def supervise_reminder_worker():
            while True:
                try:
                    await run_onboarding_reminder_worker()
                except asyncio.CancelledError:
                    raise
                except Exception:
                    logger.exception("onboarding_reminder_worker_start_failed; retrying")
                    await asyncio.sleep(300)

        reminder_task = asyncio.create_task(supervise_reminder_worker(), name="egvox-onboarding-reminder-worker")
    try:
        yield
    finally:
        for task in (worker_task, media_task, push_task, reminder_task):
            if task:
                task.cancel()
                try:
                    await asyncio.wait_for(task, timeout=15)
                except (asyncio.CancelledError, TimeoutError):
                    pass
        await app.state.pool.close()

app = FastAPI(title="EgvoX API", version="1.0.0",
    openapi_url="/api/v1/openapi.json" if settings.api_docs_enabled else None,
    docs_url="/api/v1/docs" if settings.api_docs_enabled else None, redoc_url=None, lifespan=lifespan)

async def _localized_response(response):
    """PRD §13.2: return known error messages and system notices in Bahasa Indonesia for Indonesian clients (codes stay
    unchanged; business data and file downloads are never rewritten)."""
    body = b"".join([chunk async for chunk in response.body_iterator])
    try:
        payload = json.loads(body)
        if isinstance(payload, dict):
            body = json.dumps(localize_payload(payload, "id"), default=str).encode()
    except ValueError:
        pass
    headers = {k: v for k, v in response.headers.items() if k.lower() != "content-length"}
    return Response(content=body, status_code=response.status_code, headers=headers, media_type="application/json")


# Phase 20 hardening: body size ceiling (media goes directly to Storage via resumable uploads; the largest API body is a
# verification document) and security headers on every API response.
MAX_BODY_BYTES = 26 * 1024 * 1024
# Capture bodies from phones are small and sent often, so they get their own ceiling.
SMALL_BODY_BYTES = 64 * 1024
SMALL_BODY_PREFIXES = ("/api/v1/capture/devices", "/api/v1/capture/telemetry", "/api/v1/capture/tasks", "/api/v1/capture/reservations")
# An event batch holds up to 500 events.
EVENT_BODY_BYTES = 256 * 1024
EVENT_BODY_PREFIX = "/api/v1/capture/recordings"
API_SECURITY_HEADERS = {
    "X-Content-Type-Options": "nosniff",
    "X-Frame-Options": "DENY",
    "Referrer-Policy": "no-referrer",
    "Strict-Transport-Security": "max-age=63072000; includeSubDomains; preload",
    "Cross-Origin-Resource-Policy": "same-site",
    "Permissions-Policy": "camera=(), microphone=(), geolocation=()",
}
API_CSP = "default-src 'none'; frame-ancestors 'none'; base-uri 'none'"
DOCS_CSP = ("default-src 'none'; script-src 'self' 'unsafe-inline' https://cdn.jsdelivr.net; style-src 'self' 'unsafe-inline' https://cdn.jsdelivr.net; "
            "img-src 'self' data: https://fastapi.tiangolo.com; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'")


class BodyLimitMiddleware:
    """ASGI body ceiling enforced while streaming: proxies (Cloudflare/Railway) may forward bodies without Content-Length,
    so the declared length alone is not trusted. Oversized requests get 413 before the application reads them."""
    def __init__(self, app, limit: int):
        self.app, self.limit = app, limit

    async def __call__(self, scope, receive, send):
        if scope["type"] != "http":
            return await self.app(scope, receive, send)
        path = scope.get("path", "")
        limit = min(self.limit, SMALL_BODY_BYTES if path.startswith(SMALL_BODY_PREFIXES) else
                    EVENT_BODY_BYTES if path.startswith(EVENT_BODY_PREFIX) else self.limit)
        declared = dict(scope.get("headers") or []).get(b"content-length")
        if declared is not None and (not declared.isdigit() or int(declared) > limit):
            # A proxy that is still sending turns an early answer into a 502, so a moderate body is read and dropped first.
            if declared.isdigit() and int(declared) <= self.limit:
                await self._drain(receive)
            return await self._reject(send)
        received = 0
        started = False

        async def guarded_receive():
            nonlocal received
            message = await receive()
            if message["type"] == "http.request":
                received += len(message.get("body", b""))
                if received > limit:
                    raise _BodyTooLarge()
            return message

        async def tracking_send(message):
            nonlocal started
            if message["type"] == "http.response.start":
                started = True
            await send(message)

        try:
            await self.app(scope, guarded_receive, tracking_send)
        except _BodyTooLarge:
            if not started:
                await self._reject(send)

    async def _drain(self, receive):
        dropped = 0
        while dropped <= self.limit:
            message = await receive()
            dropped += len(message.get("body", b""))
            if message["type"] != "http.request" or not message.get("more_body"):
                return

    @staticmethod
    async def _reject(send):
        body = b'{"error":{"code":"PAYLOAD_TOO_LARGE","message":"Request body is too large"}}'
        await send({"type": "http.response.start", "status": 413, "headers": [(b"content-type", b"application/json"),
                    (b"content-length", str(len(body)).encode()), (b"connection", b"close")]})
        await send({"type": "http.response.body", "body": body})


class _BodyTooLarge(Exception):
    pass


@app.middleware("http")
async def security_boundary(request: Request, call_next):
    response = await call_next(request)
    for name, value in API_SECURITY_HEADERS.items():
        response.headers.setdefault(name, value)
    response.headers.setdefault("Content-Security-Policy", DOCS_CSP if request.url.path == "/api/v1/docs" else API_CSP)
    if request.url.path.startswith("/api/v1/") and request.url.path != "/api/v1/openapi.json":
        response.headers.setdefault("Cache-Control", "no-store")
    return response


@app.middleware("http")
async def request_context(request: Request, call_next):
    candidate = request.headers.get("x-request-id", "")
    request_id = candidate if candidate and len(candidate) <= 128 and all(c.isalnum() or c in "._:-" for c in candidate) else str(uuid4())
    request.state.request_id = request_id
    response = await call_next(request)
    if (request_locale(request) == "id" and response.headers.get("content-type", "").startswith("application/json")
            and "content-disposition" not in response.headers and int(response.headers.get("content-length") or 0) <= 2_000_000):
        response = await _localized_response(response)
    response.headers["X-Request-ID"] = request_id
    logger.info("request_complete", extra={"request_id": request_id, "method": request.method,
        "path": request.url.path, "status_code": response.status_code})
    return response

app.add_middleware(BodyLimitMiddleware, limit=MAX_BODY_BYTES)
app.add_middleware(CORSMiddleware, allow_origins=settings.cors_origins, allow_credentials=True,
    allow_methods=["GET", "POST", "PATCH", "DELETE", "OPTIONS"],
    allow_headers=["Authorization", "Content-Type", "X-Request-ID", "Idempotency-Key", "Accept-Language"])

@app.exception_handler(HTTPException)
async def http_error(request: Request, exc: HTTPException):
    if isinstance(exc.detail, str):
        message = exc.detail
    elif isinstance(exc.detail, dict) and isinstance(exc.detail.get("message"), str):
        message = exc.detail["message"]
    else:
        message = "Request rejected"
    return JSONResponse(status_code=exc.status_code, content={"error": {
        "code": getattr(exc, "code", "HTTP_ERROR"), "message": message,
        "details": getattr(exc, "details", None) or (exc.detail if isinstance(exc.detail, dict) else {})},
        "request_id": getattr(request.state, "request_id", None)})

@app.exception_handler(RequestValidationError)
async def validation_error(request: Request, exc: RequestValidationError):
    return JSONResponse(status_code=422, content={"error": {
        "code": "VALIDATION_ERROR", "message": "Request validation failed",
        "details": {"issues": [{"loc": issue.get("loc"), "type": issue.get("type"), "msg": issue.get("msg")} for issue in exc.errors()]}},
        "request_id": getattr(request.state, "request_id", None)})

@app.exception_handler(Exception)
async def unhandled(request: Request, exc: Exception):
    logger.exception("unhandled_request_error", extra={"request_id": getattr(request.state, "request_id", None)})
    return JSONResponse(status_code=500, content={"error": {
        "code": "INTERNAL_ERROR", "message": "An unexpected error occurred"},
        "request_id": getattr(request.state, "request_id", None)})

@app.get("/health", include_in_schema=False)
async def health():
    return {"status": "ok", "service": "egvox-api"}

app.include_router(identity_router, prefix="/api/v1")
app.include_router(organizations_router, prefix="/api/v1")
app.include_router(content_router, prefix="/api/v1")
app.include_router(freelancer_router, prefix="/api/v1")
app.include_router(vendor_router, prefix="/api/v1")
app.include_router(discovery_router, prefix="/api/v1")
app.include_router(contracts_router, prefix="/api/v1")
app.include_router(payments_router, prefix="/api/v1")
app.include_router(media_router, prefix="/api/v1")
app.include_router(capture_router, prefix="/api/v1")
app.include_router(capture_devices_router, prefix="/api/v1")
app.include_router(capture_tasks_router, prefix="/api/v1")
app.include_router(capture_admin_tasks_router, prefix="/api/v1")
app.include_router(capture_recordings_router, prefix="/api/v1")
app.include_router(capture_uploads_router, prefix="/api/v1")
app.include_router(capture_models_router, prefix="/api/v1")
app.include_router(capture_prompts_router, prefix="/api/v1")
app.include_router(capture_qa_policies_router, prefix="/api/v1")
app.include_router(capture_phone_models_router, prefix="/api/v1")
app.include_router(capture_earnings_router, prefix="/api/v1")
app.include_router(qa_router, prefix="/api/v1")
app.include_router(annotation_router, prefix="/api/v1")
app.include_router(delivery_router, prefix="/api/v1")
app.include_router(crm_router, prefix="/api/v1")
app.include_router(official_router, prefix="/api/v1")
app.include_router(production_router, prefix="/api/v1")
app.include_router(compliance_router, prefix="/api/v1")
app.include_router(finance_router, prefix="/api/v1")
app.include_router(oversight_router, prefix="/api/v1")
app.include_router(platform_admin_router, prefix="/api/v1")
app.include_router(platform_directory_router, prefix="/api/v1")
app.include_router(devices_router, prefix="/api/v1")
app.include_router(global_ops_router, prefix="/api/v1")
app.include_router(analytics_router, prefix="/api/v1")
app.include_router(master_data_router, prefix="/api/v1")
app.include_router(referral_router, prefix="/api/v1")
