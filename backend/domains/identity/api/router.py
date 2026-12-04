from fastapi import APIRouter, Depends, HTTPException
from pydantic import ConfigDict, BaseModel, Field
from datetime import datetime
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError
from pydantic import field_validator
from shared.security import Actor, db_connection, require_actor, has_recent_mfa, rate_limit
from domains.global_ops.rules import country_config
from shared.countries import normalize_country
from shared.onboarding_options import FreelancerCapabilities
import json
import re
import asyncpg

router = APIRouter(tags=["identity"])

class ProfilePatch(BaseModel):
    model_config = ConfigDict(extra="forbid")
    display_name: str | None = Field(default=None, min_length=1, max_length=120)
    phone: str | None = Field(default=None, max_length=40)
    country_code: str | None = Field(default=None, pattern="^[A-Za-z]{2}$")
    city: str | None = Field(default=None, max_length=120)

    @field_validator("country_code")
    @classmethod
    def _country(cls, value: str | None):
        return normalize_country(value) if value is not None else None

    @field_validator("display_name", "city")
    @classmethod
    def _plain_text(cls, value: str | None):
        if value is None:
            return None
        value = " ".join(value.split())
        if not value or re.search(r"[\x00-\x1f\x7f<>{}]", value):
            raise ValueError("must be plain text without control characters or < > { }")
        return value

    @field_validator("phone")
    @classmethod
    def _phone(cls, value: str | None):
        if value is None or value.strip() == "":
            return None
        value = value.strip()
        if not re.fullmatch(r"\+?[0-9 ()-]{6,40}", value):
            raise ValueError("must contain only digits, spaces, +, ( ) or -")
        return value
    bio: str | None = Field(default=None, max_length=2000)
    locale: str | None = Field(default=None, pattern=r"^[a-z]{2}(-[A-Z]{2})?$")
    timezone: str | None = Field(default=None, max_length=64)

    @field_validator("timezone")
    @classmethod
    def validate_timezone(cls, value: str | None):
        if value is not None:
            try: ZoneInfo(value)
            except ZoneInfoNotFoundError as exc: raise ValueError("Unknown IANA timezone") from exc
        return value

class ProfileResponse(BaseModel):
    id: str
    display_name: str | None = None
    phone: str | None = None
    country_code: str | None = None
    city: str | None = None
    bio: str | None = None
    status: str
    onboarding_completed_at: datetime | None = None
    locale: str
    timezone: str
    active_organization_id: str | None = None

class MeResponse(BaseModel):
    user_id: str
    email: str
    profile: ProfileResponse

class RoleResponse(BaseModel):
    id: str
    display_name: str
    scope: str
    organization_id: str | None = None
    status: str

class RoleListResponse(BaseModel):
    items: list[RoleResponse]

class SessionResponse(BaseModel):
    authenticated: bool
    user_id: str
    aal: str
    recent_mfa: bool
    expires_at: int | None = None

class FreelancerOnboarding(BaseModel):
    model_config = ConfigDict(extra="forbid")
    persona_roles: list[str] = Field(min_length=1, max_length=3)
    country_code: str = Field(pattern="^[A-Za-z]{2}$")
    city: str = Field(min_length=2, max_length=120)
    bio: str | None = Field(default=None, max_length=2000)
    capabilities: FreelancerCapabilities | None = None

    @field_validator("country_code")
    @classmethod
    def _country(cls, value: str) -> str:
        return normalize_country(value)

@router.get("/me", response_model=MeResponse)
async def me(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    row = await db.fetchrow("""select p.id::text,p.display_name,p.phone,p.country_code,p.city,p.bio,
        p.status,p.onboarding_completed_at,coalesce(u.locale,'id') locale,
        coalesce(u.timezone,'Asia/Jakarta') timezone, u.active_organization_id::text active_organization_id
        from public.profiles p left join public.user_preferences u on u.user_id=p.id
        where p.id=$1::uuid""", actor.user_id)
    if not row:
        raise HTTPException(409, "Profile not provisioned")
    if row["status"] != "active":
        raise HTTPException(403, "Account suspended")
    return {"user_id": actor.user_id, "email": actor.email, "profile": dict(row)}

@router.patch("/me", response_model=MeResponse)
async def patch_me(payload: ProfilePatch, _rate=Depends(rate_limit("identity.profile_update",30,3600)), actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    v = payload.model_dump(exclude_unset=True)
    if v.get("country_code"):
        v["country_code"] = v["country_code"].upper()
    if v.get("locale") and not await db.fetchval("select exists(select 1 from public.supported_locales where code=$1 and status='active')", v["locale"]):
        raise HTTPException(422, "This language is not available")
    await db.execute("""update public.profiles set
        display_name=coalesce($2,display_name), phone=coalesce($3,phone),
        country_code=coalesce($4,country_code), city=coalesce($5,city),
        bio=coalesce($6,bio), updated_at=now() where id=$1::uuid""",
        actor.user_id, v.get("display_name"), v.get("phone"), v.get("country_code"),
        v.get("city"), v.get("bio"))
    if "locale" in v or "timezone" in v:
        # New preference rows start from the user's country defaults (Phase 19 country configuration).
        cfg = await country_config(db, await db.fetchval("select country_code from public.profiles where id=$1::uuid", actor.user_id))
        await db.execute("""insert into public.user_preferences(user_id,locale,timezone)
            values($1::uuid,coalesce($2,$4),coalesce($3,$5))
            on conflict(user_id) do update set
            locale=coalesce($2,user_preferences.locale),
            timezone=coalesce($3,user_preferences.timezone),updated_at=now()""",
            actor.user_id, v.get("locale"), v.get("timezone"), cfg["default_locale"], cfg["default_timezone"])
    return await me(actor, db)

@router.get("/me/roles", response_model=RoleListResponse)
async def roles(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    rows = await db.fetch("""select r.id,r.display_name,r.scope,ura.organization_id::text,ura.status
        from public.user_role_assignments ura join public.roles r on r.id=ura.role_id
        where ura.user_id=$1::uuid and ura.status='active'
        union all
        select r.id,r.display_name,'organization',om.organization_id::text,om.status
        from public.organization_members om join public.roles r on r.id=om.role_id
        where om.user_id=$1::uuid and om.status='active' order by scope,id""", actor.user_id)
    return {"items": [dict(r) for r in rows]}

@router.post("/onboarding/freelancer", status_code=201)
async def freelancer(payload: FreelancerOnboarding, _rate=Depends(rate_limit("identity.freelancer_onboard",5,3600)), actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    allowed = {"freelancer_contributor", "freelancer_annotator", "freelancer_qa_specialist"}
    roles = set(payload.persona_roles)
    if not roles or not roles.issubset(allowed):
        raise HTTPException(422, "Only freelancer persona roles may self-register")
    status = await db.fetchval("select status from public.profiles where id=$1::uuid", actor.user_id)
    if status != "active":
        raise HTTPException(403, "Active profile required")
    cfg = await country_config(db, payload.country_code)
    if cfg["onboarding_status"] != "open":
        raise HTTPException(422, "Onboarding is not available for this country yet")
    await db.execute("""insert into public.user_preferences(user_id,locale,timezone) values($1::uuid,$2,$3) on conflict(user_id) do nothing""",
                     actor.user_id, cfg["default_locale"], cfg["default_timezone"])
    await db.execute("""update public.profiles set country_code=$2,city=$3,bio=$4,
        onboarding_completed_at=coalesce(onboarding_completed_at,now()),updated_at=now()
        where id=$1::uuid""", actor.user_id, payload.country_code.upper(), payload.city, payload.bio)
    for role in roles:
        await db.execute("""insert into public.user_role_assignments(user_id,role_id,status,created_by)
            values($1::uuid,$2,'active',$1::uuid)
            on conflict(user_id,role_id,organization_id) do nothing""", actor.user_id, role)
    if payload.capabilities is not None:
        await _save_capabilities(db, actor.user_id, payload.capabilities)
    await db.execute("""select public.write_audit_event('identity.freelancer_onboarded','profile',$1::uuid,
        jsonb_build_object('roles',$2::text[],'country_code',$3::text,'city',$4::text))""",
        actor.user_id, sorted(roles), payload.country_code.upper(), payload.city)
    return {"status": "completed", "roles": sorted(roles)}


async def _save_capabilities(db, user_id: str, c: FreelancerCapabilities) -> None:
    try:
        async with db.transaction():
            await db.execute("""insert into public.freelancer_onboarding_profiles(user_id,activity_slugs,capture,annotation,qa,languages,weekly_hours)
              values($1::uuid,$2::text[],$3::jsonb,$4::jsonb,$5::jsonb,$6::text[],$7)
              on conflict(user_id) do update set activity_slugs=excluded.activity_slugs,capture=excluded.capture,annotation=excluded.annotation,
              qa=excluded.qa,languages=excluded.languages,weekly_hours=excluded.weekly_hours""",
              user_id, c.activity_slugs, c.capture.model_dump_json(), c.annotation.model_dump_json(), c.qa.model_dump_json(), c.languages, c.weekly_hours)
    except (asyncpg.CheckViolationError, asyncpg.RaiseError) as exc:
        raise HTTPException(422, str(getattr(exc, "message", "") or exc).split("\n")[0]) from exc


@router.get("/me/onboarding-profile")
async def my_onboarding_profile(actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    row = await db.fetchrow("""select activity_slugs,capture,annotation,qa,languages,weekly_hours,updated_at
      from public.freelancer_onboarding_profiles where user_id=$1::uuid""", actor.user_id)
    if not row:
        return {"profile": None}
    d = dict(row)
    for k in ("capture", "annotation", "qa"):
        d[k] = json.loads(d[k]) if isinstance(d[k], str) else d[k]
    return {"profile": d}


@router.put("/me/onboarding-profile")
async def update_onboarding_profile(payload: FreelancerCapabilities, _rate=Depends(rate_limit("identity.onboarding_profile", 30, 3600)),
                                    actor: Actor = Depends(require_actor), db=Depends(db_connection)):
    await _save_capabilities(db, actor.user_id, payload)
    return {"status": "saved"}

@router.get("/sessions", response_model=SessionResponse)
async def sessions(actor: Actor = Depends(require_actor)):
    return {"authenticated": True, "user_id": actor.user_id,
        "aal": actor.aal, "recent_mfa": has_recent_mfa(actor), "expires_at": actor.claims.get("exp")}
