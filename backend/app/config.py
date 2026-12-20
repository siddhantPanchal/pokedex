"""Runtime configuration and Gemini client factory."""

from __future__ import annotations

import os
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from dotenv import load_dotenv
from google import genai

_BACKEND_DIR = Path(__file__).resolve().parent.parent
load_dotenv(dotenv_path=_BACKEND_DIR / ".env", override=False)

DEFAULT_LIVE_MODEL = "gemini-2.5-flash-native-audio-preview-12-2025"
DEFAULT_VISION_MODEL = "gemini-3.5-flash-lite"


def resolve_vision_thinking_level(model: str) -> str:
    """Return the lowest-latency valid thinking_level for the configured vision model."""
    normalized = model.strip().lower()
    if normalized.startswith("gemini-4-") or normalized.startswith("gemini-3.8-"):
        return "low"
    return "minimal"


@dataclass(frozen=True)
class Settings:
    """Backend service configuration resolved from environment variables."""

    gemini_api_key: str
    gemini_live_model: str
    gemini_vision_model: str
    host: str
    port: int
    cors_origins: list[str]


def get_settings() -> Settings:
    """Read current settings from environment (with .env loaded at startup)."""
    raw_origins = os.getenv("CORS_ORIGINS", "*").strip()
    cors_origins = [origin.strip() for origin in raw_origins.split(",") if origin.strip()] or ["*"]

    raw_port = os.getenv("PORT", "8000").strip()
    try:
        port = int(raw_port)
    except ValueError:
        port = 8000

    return Settings(
        gemini_api_key=os.getenv("GEMINI_API_KEY", "").strip(),
        gemini_live_model=os.getenv("GEMINI_LIVE_MODEL", DEFAULT_LIVE_MODEL).strip() or DEFAULT_LIVE_MODEL,
        gemini_vision_model=os.getenv("GEMINI_VISION_MODEL", DEFAULT_VISION_MODEL).strip() or DEFAULT_VISION_MODEL,
        host=os.getenv("HOST", "0.0.0.0").strip() or "0.0.0.0",
        port=port,
        cors_origins=cors_origins,
    )


def create_genai_client(
    api_key: str | None = None,
    http_options: dict[str, Any] | None = None,
) -> genai.Client:
    """Construct a Google GenAI client for Vision or Live API calls."""
    resolved_key = (api_key if api_key is not None else get_settings().gemini_api_key).strip()
    if not resolved_key:
        raise ValueError("GEMINI_API_KEY is not configured.")
    if http_options is not None:
        return genai.Client(api_key=resolved_key, http_options=http_options)
    return genai.Client(api_key=resolved_key)
