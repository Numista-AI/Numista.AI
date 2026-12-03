"""
Numista.AI Centralized Backend Configuration Package
"""

import os
from typing import Optional
from google.genai import types as genai_types

# Primary Public Domain for Numista.AI
APP_PUBLIC_DOMAIN = os.getenv("APP_PUBLIC_DOMAIN", "numista.ai")

# Base Web Application URL for Deep Links & QR Codes
APP_BASE_URL = os.getenv("APP_BASE_URL", f"https://{APP_PUBLIC_DOMAIN}")

# Email Configuration
SENDER_EMAIL = os.getenv("SENDER_EMAIL", "transfers@numista.ai")
SENDGRID_API_KEY = os.getenv("SENDGRID_API_KEY", "")
SMTP_HOST = os.getenv("SMTP_HOST", "")
SMTP_PORT = int(os.getenv("SMTP_PORT", "587"))
SMTP_USER = os.getenv("SMTP_USER", "")
SMTP_PASSWORD = os.getenv("SMTP_PASSWORD", "")

# Gemini Model Configuration
# Centralized here so main.py and all routes import from one place.
# Defaults match the model IDs documented in main.py — Cloud Run env vars take precedence.
# GEMINI_FLASH_MODEL stays Hydrogen: it is the mid-fallback seat, not the accuracy primary.
GEMINI_FLASH_MODEL           = os.getenv("GEMINI_FLASH_MODEL", "gemini-4-hydrogen")
GEMINI_PRO_MODEL             = os.getenv("GEMINI_PRO_MODEL",   "gemini-4-neon")
GEMINI_ACCURACY_MODEL        = os.getenv("GEMINI_ACCURACY_MODEL", "gemini-4-neon")
GEMINI_LITE_MODEL            = os.getenv("GEMINI_LITE_MODEL",  "gemini-3.5-flash-lite")
GEMINI_IMAGE_MODEL           = os.getenv("GEMINI_IMAGE_MODEL", "gemini-3.1-flash-image")
GEMINI_IMAGE_PRO_MODEL       = os.getenv("GEMINI_IMAGE_PRO_MODEL", "gemini-3-pro-image")
GEMINI_IMAGE_PRO_MONTHLY_CAP = int(os.getenv("GEMINI_IMAGE_PRO_MONTHLY_CAP", "100"))
GEMINI_EMBEDDING_MODEL       = os.getenv("GEMINI_EMBEDDING_MODEL", "gemini-embedding-2")
# Vertex location for Neon. Never default to us-central1 (Neon is not served there).
GEMINI_LOCATION              = os.getenv("GEMINI_LOCATION", "global")

# Explicit aliases. Vision, chat, and valuation do not inherit Flash.
DEFAULT_VISION_MODEL  = os.getenv("DEFAULT_VISION_MODEL",  GEMINI_ACCURACY_MODEL)
FALLBACK_VISION_MODEL = os.getenv("FALLBACK_VISION_MODEL", GEMINI_LITE_MODEL)
DEFAULT_CHAT_MODEL    = os.getenv("DEFAULT_CHAT_MODEL",    GEMINI_ACCURACY_MODEL)
FALLBACK_CHAT_MODEL   = os.getenv("FALLBACK_CHAT_MODEL",   GEMINI_LITE_MODEL)
VALUATION_MODEL       = os.getenv("VALUATION_MODEL",       GEMINI_ACCURACY_MODEL)
MID_FALLBACK_MODEL    = os.getenv("MID_FALLBACK_MODEL",    GEMINI_FLASH_MODEL)

_BANNED_THINKING_LEVELS = {"minimal", "min"}


def assert_neon_location(location: str) -> str:
    """Refuse the single-region endpoint Neon is not served on."""
    loc = (location or "global").strip()
    if loc.lower() == "us-central1":
        raise ValueError("Gemini 4 Neon must not use location us-central1")
    return loc


def is_gemini4_model(model_id: str) -> bool:
    """Return True iff model_id targets a Gemini 4 tier (Neon/Hydrogen/Argon/Carbon)."""
    return str(model_id or "").strip().lower().startswith("gemini-4-")


def gemini4_thinking_config(
    model_id: str, level: str = "low"
) -> Optional[genai_types.ThinkingConfig]:
    """Return explicit ThinkingConfig for Gemini 4 models, or None on rollback/lite.

    Never sends MINIMAL. Unset thinking on Neon defaults to HIGH, so callers
    pass an explicit low or medium level instead.
    """
    if not is_gemini4_model(model_id):
        return None
    normalized = str(level or "").strip().lower().replace("-", "_")
    if normalized in _BANNED_THINKING_LEVELS:
        raise ValueError("thinking level MINIMAL is not allowed")
    return genai_types.ThinkingConfig(thinking_level=normalized or "low")


def model_fallback_chain(models, *, include_lite: bool = True):
    """``[primary, MID_FALLBACK_MODEL, lite]`` with duplicates removed."""
    raw = list(models or [])
    raw.append(MID_FALLBACK_MODEL)
    if include_lite:
        raw.append(GEMINI_LITE_MODEL)
    chain = []
    for model_id in raw:
        name = str(model_id or "").strip()
        if name and name not in chain:
            chain.append(name)
    return chain


def _thinking_level_from_config(config, default: str) -> str:
    thinking = getattr(config, "thinking_config", None) if config is not None else None
    level = getattr(thinking, "thinking_level", None) if thinking is not None else None
    if level is None:
        return default
    text = str(level).strip().lower()
    for name in ("minimal", "xhigh", "high", "medium", "low"):
        if text.endswith(name):
            if name == "minimal":
                raise ValueError("thinking level MINIMAL is not allowed")
            return name
    return default


def _config_for_model(config, model_id: str, thinking_level: str):
    thinking = gemini4_thinking_config(model_id, thinking_level)
    if config is None:
        if thinking is None:
            return None
        return genai_types.GenerateContentConfig(thinking_config=thinking)
    if hasattr(config, "model_copy"):
        return config.model_copy(update={"thinking_config": thinking})
    return config


def generate_with_fallback(
    client,
    models,
    *,
    contents,
    config=None,
    feature: str = "other",
    thinking_level: str = "low",
    include_lite: bool = True,
    db_client=None,
):
    """Try primary, then Hydrogen, then Lite. Meter each success. Fail closed on the cap.

    ``GeminiSpendCapExceeded`` is not treated as a model failure, so a capped
    day does not fall through to a cheaper model.
    """
    from services.gemini_spend_guard import (
        GeminiSpendCapExceeded,
        assert_under_cap,
        record_response,
    )

    if client is None:
        raise RuntimeError("Gemini client is not configured")

    level = _thinking_level_from_config(config, thinking_level)
    pre = assert_under_cap(db_client=db_client)
    chain = model_fallback_chain(models, include_lite=include_lite)
    last_error = None
    for model_id in chain:
        try:
            response = client.models.generate_content(
                model=model_id,
                contents=contents,
                config=_config_for_model(config, model_id, level),
            )
        except GeminiSpendCapExceeded:
            raise
        except Exception as exc:
            last_error = exc
            continue
        record_response(
            response,
            model_id=model_id,
            feature=feature,
            db_client=db_client,
            prior_spent_usd=pre.get("spent_usd"),
        )
        return response
    if last_error is not None:
        raise last_error
    raise RuntimeError("Gemini fallback chain was empty")
