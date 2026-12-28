from functools import lru_cache
from typing import Literal
from pydantic import AnyHttpUrl, model_validator
from pydantic_settings import BaseSettings, SettingsConfigDict

class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", extra="ignore", case_sensitive=False)
    supabase_url: AnyHttpUrl | None = None
    database_url: str | None = None
    supabase_jwt_audience: str = "authenticated"
    supabase_jwt_secret: str | None = None
    supabase_service_role_key: str | None = None
    cors_origins: list[str] = ["https://egvox.com", "https://adm.egvox.com"]
    verification_max_upload_bytes: int = 10 * 1024 * 1024
    public_web_url: str = "https://egvox.com"
    inquiry_rate_limit_secret: str | None = None
    smtp_host: str | None = None
    smtp_port: int = 587
    smtp_username: str | None = None
    smtp_password: str | None = None
    smtp_from: str | None = None
    smtp_use_starttls: bool = True
    smtp_use_ssl: bool = False
    smtp_timeout_seconds: int = 10
    # HTTPS email API (Resend). Preferred where outbound SMTP is blocked (e.g. Railway Free/Trial/Hobby plans).
    resend_api_key: str | None = None
    resend_api_url: str = "https://api.resend.com/emails"
    # Phase 07 fail-closed funding: only 'none' exists until a Phase 08 provider adapter is implemented.
    payment_provider: str = "none"
    # Phase 08 regional providers (ADR-0003). Server-side secrets only; missing values disable that region (fail-closed).
    stripe_secret_key: str | None = None
    stripe_webhook_secret: str | None = None
    stripe_api_base: str = "https://api.stripe.com"
    midtrans_server_key: str | None = None
    midtrans_is_production: bool = False
    midtrans_iris_creator_key: str | None = None
    webhook_max_body_bytes: int = 1_000_000
    # Phase 09 private media. Storage access is server-side with the service-role key; uploads use short-lived signed
    # TUS tokens. Malware scanning uses a clamd daemon (INSTREAM); when unset, media stays quarantined (fail closed).
    supabase_anon_key: str | None = None
    media_upload_session_ttl_seconds: int = 7200
    media_download_url_ttl_seconds: int = 300
    # The Supabase Free plan refuses files above 50 MB, and the apps end a recording at this size. Raise it with MEDIA_MAX_UPLOAD_BYTES after
    # the plan and the global storage limit allow more; the scanner limit of 1.9 GB stays on top.
    media_max_upload_bytes: int = 50_000_000
    media_max_duration_seconds: int = 4 * 3600
    media_rejected_retention_days: int = 30
    media_worker_enabled: bool = True
    media_worker_poll_seconds: int = 5
    clamav_host: str | None = None
    clamav_port: int = 3310
    clamav_timeout_seconds: int = 1260  # longer than MaxScanTime (20 minutes) on the scanner, so the scanner stops first
    lifecycle_worker_enabled: bool = True
    push_worker_enabled: bool = True
    push_worker_poll_seconds: int = 5
    # Automatic reminders for unfinished registrations (migration 20261223000100): 24 h and 72 h after sign-up.
    onboarding_reminder_worker_enabled: bool = True
    onboarding_reminder_poll_seconds: int = 900
    expo_push_access_token: str | None = None  # optional; enables Expo enhanced push security when set
    # Capture C2 attestation. Unset values (owner decision OD-C2) make the result 'unavailable'; nothing is assumed.
    capture_android_package_name: str | None = None
    play_integrity_service_account_json: str | None = None
    app_attest_app_id: str | None = None  # "<App ID prefix>.<bundle id>"
    app_attest_environment: Literal["production", "development"] = "production"
    # Capture C3 signing: key id "cap-YYYYMM-NN" and the 32-byte Ed25519 seed in hex. Unset means publish and bundle answer 503.
    capture_signing_key_id: str | None = None
    capture_signing_private_key: str | None = None
    capture_revoked_key_ids: str = ""  # comma-separated; artefacts signed with these keys are no longer served
    lifecycle_worker_poll_seconds: int = 3
    lifecycle_worker_lease_seconds: int = 600
    # Interactive docs and the live OpenAPI document are off unless explicitly enabled (local development). The contract
    # is exported with backend/scripts/export_openapi.py instead of being served to the public internet.
    api_docs_enabled: bool = False

    @model_validator(mode="after")
    def validate_smtp_transport(self):
        if self.smtp_host:
            if self.smtp_use_ssl == self.smtp_use_starttls:
                raise ValueError("Configure exactly one SMTP transport: SSL or STARTTLS")
            if self.smtp_username and not self.smtp_password:
                raise ValueError("SMTP_PASSWORD is required when SMTP_USERNAME is configured")
        return self

    @property
    def issuer(self) -> str:
        if not self.supabase_url:
            raise RuntimeError("SUPABASE_URL is required")
        return f"{str(self.supabase_url).rstrip('/')}/auth/v1"

    @property
    def jwks_url(self) -> str:
        return f"{self.issuer}/.well-known/jwks.json"

@lru_cache
def get_settings() -> Settings:
    return Settings()

settings = get_settings()
