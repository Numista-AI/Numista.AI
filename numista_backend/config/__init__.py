"""
Numista.AI Centralized Backend Configuration Package
"""

from __future__ import annotations

import asyncio
import os
from typing import Any, Dict, Iterable, List, Optional

from google.genai import types as genai_types

from services.gemini_spend_guard import (
    MODEL_FALLBACK_USER_NOTICE,
    allow_carbon_emergency_fallback,
    assert_not_max_model,
    extract_fallback_meta,
    is_retryable_model_error,
    run_guarded_chain,
)

# Primary Public Domain for Numista.AI (Wave 4 switches via env/constant)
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

# Gemini Model Configuration (85% Quality / 15% Cost — Model Routing v2 9e31ee95)
# Centralized here so main.py and all routes import from one place.
# GEMINI_FLASH_MODEL stays Hydrogen ONLY for the 3 clearly-adequate non-numismatic
# utility jobs (eBay query rewrite, feedback field extract, feedback Cloud Function),
# plus fast signed-out query-syntax parsing in /api/public/morgan/value_preview (70af5fe0 FT-8)
# and outage Rung-2 fallback when Neon is unavailable (D11).
# Every accuracy-critical ID, valuation, attribution, analytics, grading, and estate job
# uses GEMINI_ACCURACY_MODEL / GEMINI_PRO_MODEL -> gemini-4-neon.
GEMINI_FLASH_MODEL           = os.getenv("GEMINI_FLASH_MODEL", "gemini-4-hydrogen")
GEMINI_PRO_MODEL             = os.getenv("GEMINI_PRO_MODEL",   "gemini-4-neon")
GEMINI_ACCURACY_MODEL        = os.getenv("GEMINI_ACCURACY_MODEL", "gemini-4-neon")
GEMINI_NEON_MODEL            = os.getenv("GEMINI_NEON_MODEL",  "gemini-4-neon")
GEMINI_HYDROGEN_MODEL        = os.getenv("GEMINI_HYDROGEN_MODEL", "gemini-4-hydrogen")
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

# Explicit NO Max Mode allowlist & ban set (Plan dffcf19a §1.3)
_ALLOWED_THINKING_LEVELS = frozenset({"low", "medium"})
_BANNED_THINKING_LEVELS = frozenset({"minimal", "min", "high", "xhigh", "max", "maximum"})


def assert_neon_location(location: str) -> str:
    """Refuse the single-region endpoint Neon is not served on."""
    loc = (location or "global").strip()
    if loc.lower() == "us-central1":
        raise ValueError("Gemini 4 Neon must not use location us-central1")
    return loc


def is_gemini4_model(model_id: str) -> bool:
    """Return True iff model_id targets a Gemini 4 tier."""
    return str(model_id or "").strip().lower().startswith("gemini-4-")


def _normalize_allowed_thinking_level(level: Optional[str], default: str = "low") -> str:
    raw = str(level if level is not None else default).strip().lower().replace("-", "_")
    if not raw:
        raw = default
    # Handle enum string representations like "ThinkingLevel.LOW"
    if "." in raw:
        raw = raw.rsplit(".", 1)[-1]
    if raw in _BANNED_THINKING_LEVELS or raw not in _ALLOWED_THINKING_LEVELS:
        raise ValueError(
            f"Thinking level '{level}' is forbidden (NO Max mode; only 'low' or 'medium' allowed)"
        )
    return raw


def gemini4_thinking_config(
    model_id: str, level: str = "low"
) -> Optional[genai_types.ThinkingConfig]:
    """Return explicit ThinkingConfig for Gemini 4 models, or None on rollback/lite.

    Strict NO Max mode: rejects minimal/min/high/xhigh/max/maximum and *-max models.
    Unset thinking on Neon defaults to HIGH on Vertex AI, so callers always pass
    an explicit 'low' or 'medium' level.
    """
    assert_not_max_model(model_id)
    normalized = _normalize_allowed_thinking_level(level, default="low")
    if not is_gemini4_model(model_id):
        return None
    return genai_types.ThinkingConfig(thinking_level=normalized)


def model_fallback_chain(
    models: Iterable[str],
    *,
    include_lite: bool = True,
) -> List[str]:
    """
    Build deduplicated fallback chain:
      - Default (`ALLOW_CARBON_EMERGENCY_FALLBACK=false`):
        `[primary, MID_FALLBACK_MODEL (Hydrogen), GEMINI_LITE_MODEL]` (if include_lite)
      - Emergency escalation (`ALLOW_CARBON_EMERGENCY_FALLBACK=true`):
        `[primary, MID_FALLBACK_MODEL (Hydrogen), gemini-4-carbon]`
    """
    allow_carbon = allow_carbon_emergency_fallback()
    raw = list(models or [])
    raw.append(MID_FALLBACK_MODEL)
    if allow_carbon:
        raw.append("gemini-4-carbon")
    elif include_lite:
        raw.append(GEMINI_LITE_MODEL)
    chain: List[str] = []
    for model_id in raw:
        name = str(model_id or "").strip()
        if name and name not in chain:
            assert_not_max_model(name, allow_carbon_emergency=allow_carbon)
            chain.append(name)
    return chain


def _thinking_level_from_config(config: Any, default: str) -> str:
    default_clean = _normalize_allowed_thinking_level(default, default="low")
    thinking = getattr(config, "thinking_config", None) if config is not None else None
    level = getattr(thinking, "thinking_level", None) if thinking is not None else None
    if level is None:
        return default_clean
    return _normalize_allowed_thinking_level(str(level), default=default_clean)


def _config_for_model(
    config: Any,
    model_id: str,
    thinking_level: str,
    timeout_seconds: Optional[float] = None,
) -> Any:
    thinking = gemini4_thinking_config(model_id, thinking_level)
    http_opts = None
    if timeout_seconds is not None and timeout_seconds > 0:
        timeout_ms = max(1000, int(round(float(timeout_seconds) * 1000)))
        http_opts = genai_types.HttpOptions(timeout=timeout_ms)

    if config is None:
        kwargs: Dict[str, Any] = {}
        if thinking is not None:
            kwargs["thinking_config"] = thinking
        if http_opts is not None:
            kwargs["http_options"] = http_opts
        return genai_types.GenerateContentConfig(**kwargs) if kwargs else None

    if hasattr(config, "model_copy"):
        updates: Dict[str, Any] = {"thinking_config": thinking}
        if http_opts is not None and getattr(config, "http_options", None) is None:
            updates["http_options"] = http_opts
        return config.model_copy(update=updates)
    return config


def generate_with_fallback(
    client: Any,
    models: Iterable[str],
    *,
    contents: Any,
    config: Any = None,
    feature: str = "other",
    surface: Optional[str] = None,
    thinking_level: str = "low",
    include_lite: bool = True,
    timeout_seconds: Optional[float] = 25.0,
    chain_deadline_seconds: Optional[float] = None,
    request_id: Optional[str] = None,
    db_client: Any = None,
) -> Any:
    """
    Try primary (Neon), then Hydrogen (and Lite or gated Carbon) on retryable outages ONLY.
    - Enforces NO Max mode on models and thinking levels.
    - Enforces per-rung HttpOptions(timeout=ms) + non-blocking executor timeout + chain deadline.
    - Fails closed immediately on GeminiSpendCapExceeded or non-retryable 4xx (400/401/403/422).
    - Logs `event=GEMINI_MODEL_FALLBACK` and attaches `MODEL_FALLBACK_USER_NOTICE` metadata.
    """
    if client is None:
        raise RuntimeError("Gemini client is not configured")

    level = _thinking_level_from_config(config, thinking_level)
    chain = model_fallback_chain(models, include_lite=include_lite)
    effective_deadline = chain_deadline_seconds
    if effective_deadline is None and timeout_seconds is not None and timeout_seconds > 0:
        # Default total-chain ceiling per Plan dffcf19a §1.2/§1.3 (35s chat/val, 55s vision, 90s pro)
        if timeout_seconds >= 55.0:
            effective_deadline = 90.0
        elif timeout_seconds >= 35.0:
            effective_deadline = 55.0
        elif timeout_seconds >= 20.0:
            effective_deadline = 35.0
        else:
            effective_deadline = round(float(timeout_seconds) * 1.75, 2)

    return run_guarded_chain(
        client,
        chain,
        contents=contents,
        config_for=lambda m: _config_for_model(config, m, level, timeout_seconds),
        feature=feature,
        surface=surface or feature,
        timeout_seconds=timeout_seconds,
        chain_deadline_seconds=effective_deadline,
        request_id=request_id,
        db_client=db_client,
    )


async def async_generate_with_fallback(
    client: Any,
    models: Iterable[str],
    **kwargs: Any,
) -> Any:
    """Non-blocking asyncio.to_thread wrapper around generate_with_fallback for async FastAPI routes."""
    return await asyncio.to_thread(generate_with_fallback, client, models, **kwargs)
