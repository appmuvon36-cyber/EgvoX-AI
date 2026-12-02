import hashlib
import hmac
import json
import time
from dataclasses import dataclass
from functools import lru_cache
from typing import Any
from uuid import UUID
import jwt
from jwt import InvalidTokenError, PyJWKClient, PyJWKClientError
from fastapi import Depends, HTTPException, Request
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from shared.config import settings

bearer = HTTPBearer(auto_error=False)
PLATFORM_ROLE_IDS = frozenset({
    "platform_sales_partnership", "platform_project_manager", "data_operations",
    "qa_reviewer", "finance_operator", "trust_safety", "compliance_officer", "super_admin",
})
SELF_ASSIGNABLE_PERSONA_ROLES = frozenset({
    "freelancer_contributor", "freelancer_annotator", "freelancer_qa_specialist",
})

@dataclass(frozen=True)
class Actor:
    user_id: str
    email: str
    aal: str
    claims: dict[str, Any]

@lru_cache
def jwks() -> PyJWKClient:
    return PyJWKClient(settings.jwks_url, cache_keys=True, lifespan=300)

def verify_token(token: str) -> dict[str, Any]:
    try:
        algorithm = jwt.get_unverified_header(token).get("alg")
        if algorithm in {"RS256", "ES256", "ES384", "EdDSA"}:
            key = jwks().get_signing_key_from_jwt(token).key
            claims = jwt.decode(token, key, algorithms=[algorithm],
                audience=settings.supabase_jwt_audience, issuer=settings.issuer,
                options={"require": ["exp", "iat", "sub", "iss", "aud"]}, leeway=30)
        elif algorithm == "HS256" and settings.supabase_jwt_secret:
            claims = jwt.decode(token, settings.supabase_jwt_secret, algorithms=["HS256"],
                audience=settings.supabase_jwt_audience, issuer=settings.issuer,
                options={"require": ["exp", "iat", "sub", "iss", "aud"]}, leeway=30)
        else:
            raise InvalidTokenError("Unconfigured signing algorithm")
        UUID(str(claims["sub"]))
        if claims.get("role") != "authenticated" or claims.get("is_anonymous") is True:
            raise InvalidTokenError("Invalid JWT role")
        return claims
    except (InvalidTokenError, PyJWKClientError, KeyError, ValueError) as exc:
        raise HTTPException(401, "Invalid or expired access token") from exc

async def require_actor(request: Request, credentials: HTTPAuthorizationCredentials | None = Depends(bearer)) -> Actor:
    if not credentials or credentials.scheme.lower() != "bearer":
        raise HTTPException(401, "Authentication required")
    claims = verify_token(credentials.credentials)
    try:
        user_id = str(UUID(str(claims["sub"])))
        session_id = str(UUID(str(claims["session_id"])))
    except (KeyError, TypeError, ValueError, AttributeError) as exc:
        raise HTTPException(401, "Access token is missing a valid user or session identifier") from exc

    # JWT signature/expiry validation is necessary but not sufficient after logout.
    # Check the live Supabase session and its refresh-token revocation state on every request.
    pool = request.app.state.pool
    async with pool.acquire() as conn:
        async with conn.transaction():
            await conn.execute("SET LOCAL ROLE egvox_api")
            await conn.execute(
                "SELECT set_config('request.jwt.claims',$1,true)",
                json.dumps(claims, separators=(",", ":")),
            )
            await conn.execute("SELECT set_config('request.jwt.claim.sub',$1,true)", user_id)
            active = await conn.fetchval(
                "SELECT public.is_auth_session_active($1::uuid,$2::uuid)",
                session_id, user_id,
            )
    if not active:
        raise HTTPException(401, "Session has expired or been revoked")
    return Actor(user_id, str(claims.get("email", "")).lower(),
        str(claims.get("aal", "aal1")), claims)

async def enforce_rate_limit(request: Request, actor: Actor, action: str, limit: int, window_seconds: int) -> None:
    """Consume a durable per-actor fixed-window quota in its own committed transaction."""
    pool = request.app.state.pool
    async with pool.acquire() as conn:
        async with conn.transaction():
            await conn.execute("SET LOCAL ROLE egvox_api")
            await conn.execute("SELECT set_config('request.jwt.claims',$1,true)",
                json.dumps(actor.claims, separators=(",", ":")))
            await conn.execute("SELECT set_config('request.jwt.claim.sub',$1,true)", actor.user_id)
            allowed = await conn.fetchval(
                "SELECT public.consume_identity_rate_limit($1,$2,$3)",
                action, limit, window_seconds,
            )
    if not allowed:
        raise HTTPException(429, "Rate limit exceeded", headers={"Retry-After": str(window_seconds)})

def public_rate_limit_key() -> bytes | None:
    """HMAC key for anonymous client buckets. INQUIRY_RATE_LIMIT_SECRET when set; otherwise a domain-separated key derived
    from a server-only secret that every API deployment already has, so the public catalog never depends on an extra
    variable. Still fails closed when no server secret exists at all. Client IPs are only stored as keyed hashes."""
    if settings.inquiry_rate_limit_secret:
        return settings.inquiry_rate_limit_secret.encode()
    base = settings.supabase_service_role_key or settings.supabase_jwt_secret or settings.database_url
    if not base:
        return None
    return hmac.new(base.encode(), b"egvox-public-api-rate-limit-v1", hashlib.sha256).digest()

def client_address(request: Request) -> str:
    """Client IP for anonymous rate limiting. The Railway edge appends the real peer address as the right-most
    X-Forwarded-For entry (and the web BFF forwards exactly that value), so the right-most entry is used; left-most entries
    are client-controlled and must never be trusted (Phase 20: forged X-Forwarded-For no longer bypasses limits)."""
    headers = getattr(request, "headers", None) or {}
    forwarded = [part.strip() for part in (headers.get("x-forwarded-for") or "").split(",") if part.strip()]
    if forwarded:
        return forwarded[-1][:64]
    client = getattr(request, "client", None)
    return client.host if client else "unknown"

def public_rate_limit(action: str, limit: int, window_seconds: int):
    async def dependency(request: Request):
        key=public_rate_limit_key()
        if key is None:
            raise HTTPException(503,"Public API rate limiting is not configured")
        if not action or not action.replace("_","").replace("-","").replace(".","").isalnum() or not 1 <= limit <= 1000 or not 1 <= window_seconds <= 86400:
            raise HTTPException(500,"Invalid public rate limit policy")
        client_ip=client_address(request)
        digest=hmac.new(key,f"egvox-public-api:{action}:{client_ip}".encode(),hashlib.sha256).hexdigest()
        pool=request.app.state.pool
        async with pool.acquire() as conn:
            async with conn.transaction():
                await conn.execute("SET LOCAL ROLE egvox_api")
                await conn.execute("SELECT set_config('egvox.request_id',$1,true)",getattr(request.state,"request_id",""))
                allowed=await conn.fetchval("""with bucket as (
                    select to_timestamp(floor(extract(epoch from clock_timestamp())/$3)*$3) window_started_at
                ), consumed as (
                    insert into public.public_inquiry_rate_limits(key_hash,window_started_at,hit_count)
                    select $1,window_started_at,1 from bucket
                    on conflict(key_hash,window_started_at) do update
                    set hit_count=public.public_inquiry_rate_limits.hit_count+1
                    returning hit_count
                ) select hit_count <= $2 from consumed""",digest,limit,window_seconds)
                if int(time.time()) % 300 == 0:
                    await conn.execute("delete from public.public_inquiry_rate_limits where window_started_at < now()-interval '2 days'")
        if not allowed:
            raise HTTPException(429,"Public catalog rate limit exceeded",headers={"Retry-After":str(window_seconds)})
    return dependency

def rate_limit(action: str, limit: int, window_seconds: int):
    async def dependency(request: Request, actor: Actor = Depends(require_actor)):
        await enforce_rate_limit(request, actor, action, limit, window_seconds)
    return dependency

async def db_connection(request: Request, actor: Actor = Depends(require_actor)):
    pool = request.app.state.pool
    async with pool.acquire() as conn:
        async with conn.transaction():
            await conn.execute("SET LOCAL ROLE egvox_api")
            await conn.execute("SELECT set_config('request.jwt.claims',$1,true)",
                json.dumps(actor.claims, separators=(",", ":")))
            await conn.execute("SELECT set_config('request.jwt.claim.sub',$1,true)", actor.user_id)
            await conn.execute("SELECT set_config('egvox.request_id',$1,true)", getattr(request.state, "request_id", ""))
            profile_status = await conn.fetchval("SELECT status FROM public.profiles WHERE id=$1::uuid", actor.user_id)
            if profile_status is None:
                raise HTTPException(409, "Profile not provisioned")
            if profile_status != "active":
                raise HTTPException(403, "Account suspended")
            yield conn

def require_aal2(actor: Actor) -> None:
    if actor.aal != "aal2":
        raise HTTPException(403, "Privileged platform sessions require MFA (AAL2)")

def has_recent_mfa(actor: Actor, max_age_seconds: int = 600) -> bool:
    if actor.aal != "aal2":
        return False
    methods = actor.claims.get("amr", [])
    now = int(time.time())
    for method in methods if isinstance(methods, list) else []:
        if not isinstance(method, dict) or method.get("method") != "totp":
            continue
        try:
            timestamp = int(method.get("timestamp", 0))
        except (TypeError, ValueError):
            continue
        if now - max_age_seconds <= timestamp <= now + 30:
            return True
    return False

def require_recent_mfa(actor: Actor, max_age_seconds: int = 600) -> None:
    if not has_recent_mfa(actor, max_age_seconds):
        raise HTTPException(403, "Recent MFA re-authentication is required")

async def require_permission(conn, actor: Actor, permission: str, org_id: str | None = None):
    privileged = await conn.fetchval("""select exists(select 1 from public.user_role_assignments u
        join public.roles r on r.id=u.role_id where u.user_id=$1::uuid and u.status='active'
        and r.scope='platform')""", actor.user_id)
    if privileged:
        require_recent_mfa(actor)
    if org_id is not None:
        active_org = await conn.fetchval("select active_organization_id::text from public.user_preferences where user_id=$1::uuid", actor.user_id)
        if active_org != org_id:
            raise HTTPException(409, "Switch to this organization before accessing its workspace")
    allowed = await conn.fetchval("select public.has_permission($1,$2::uuid)", permission, org_id)
    if not allowed:
        raise HTTPException(403, "Insufficient permission")


async def public_db_connection(request: Request):
    """Backend-only database connection for explicitly public API routes."""
    pool = request.app.state.pool
    async with pool.acquire() as conn:
        async with conn.transaction():
            await conn.execute("SET LOCAL ROLE egvox_api")
            await conn.execute(
                "SELECT set_config('egvox.request_id',$1,true)",
                getattr(request.state, "request_id", ""),
            )
            yield conn
