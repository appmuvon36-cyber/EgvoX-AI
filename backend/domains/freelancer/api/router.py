from fastapi import APIRouter

from .profiles import router as profiles_router
from .capabilities import router as capabilities_router
from .portfolio import router as portfolio_router
from .portfolio_media import router as portfolio_media_router
from .rights_documents import router as rights_documents_router
from .lifecycle_admin import router as lifecycle_admin_router
from .scheduled_lifecycle import router as scheduled_lifecycle_router
from .moderation import router as moderation_router

router = APIRouter(tags=["freelancer network"])
router.include_router(profiles_router)
router.include_router(capabilities_router)
router.include_router(portfolio_router)
router.include_router(portfolio_media_router)
router.include_router(rights_documents_router)
router.include_router(lifecycle_admin_router)
router.include_router(scheduled_lifecycle_router)
router.include_router(moderation_router)
