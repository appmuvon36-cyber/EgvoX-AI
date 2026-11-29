from fastapi import APIRouter

from .profiles import router as profiles_router
from .capabilities import router as capabilities_router
from .portfolio import router as portfolio_router
from .moderation import router as moderation_router

router = APIRouter(tags=["freelancer network"])
router.include_router(profiles_router)
router.include_router(capabilities_router)
router.include_router(portfolio_router)
router.include_router(moderation_router)
