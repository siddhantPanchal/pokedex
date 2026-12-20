"""FastAPI application entry point for the Gen-1 Kanto Pokedex backend."""

from __future__ import annotations

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from app.config import get_settings
from app.kanto_knowledge import get_all_kanto_pokemon
from app.live_ws import router as live_router
from app.vision_service import router as vision_router


def create_app() -> FastAPI:
    """Create and configure the FastAPI application instance."""
    settings = get_settings()

    application = FastAPI(
        title="Kanto Gen-1 Pokedex Backend",
        version="0.1.0",
        description="Thin FastAPI relay for Gemini Live audio/video and Gemini Vision (#001-#151).",
    )

    allow_all = "*" in settings.cors_origins
    application.add_middleware(
        CORSMiddleware,
        allow_origins=settings.cors_origins,
        allow_credentials=not allow_all,
        allow_methods=["*"],
        allow_headers=["*"],
    )

    application.include_router(vision_router)
    application.include_router(live_router)

    @application.get("/health", tags=["health"])
    async def health() -> dict[str, object]:
        current = get_settings()
        return {
            "status": "ok",
            "service": "kanto-pokedex-backend",
            "registry_count": len(get_all_kanto_pokemon()),
            "vision_model": current.gemini_vision_model,
            "live_model": current.gemini_live_model,
            "gemini_api_key_configured": bool(current.gemini_api_key),
        }

    return application


app = create_app()
