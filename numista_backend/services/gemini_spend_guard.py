"""
services/gemini_spend_guard.py
------------------------------
Real Firestore-backed AI Daily & Monthly Spend Stop Guard (v4 / 3aa76e14).

Caps (America/New_York DST-safe midnight reset; zero $5 reserve per D3 Option B):
- Daily hard cap:   $25.00 USD (warn once/day at $20.00 USD)
- Monthly hard cap: $250.00 USD (warn once/month at $200.00 USD)

Pre-call check is fail-closed: if Firestore cannot be read, Gemini is NOT called.
Post-call write follows Eric's v4 ruling: if ledger write fails after a successful
Gemini call, do NOT hide the user's answer — log CRITICAL loudly so it is flagged.
"""

from __future__ import annotations

import logging
import os
from datetime import datetime, timezone
from typing import Any, Dict, Optional, Set, Tuple
from zoneinfo import ZoneInfo

from google.cloud import firestore

logger = logging.getLogger("numista_backend.gemini_spend_guard")

ET_ZONE = ZoneInfo("America/New_York")

AI_DAILY_HARD_CAP_USD = float(os.getenv("AI_DAILY_HARD_CAP_USD", "25.00"))
AI_DAILY_WARN_USD = float(os.getenv("AI_DAILY_WARN_USD", "20.00"))
AI_MONTHLY_HARD_CAP_USD = float(os.getenv("AI_MONTHLY_HARD_CAP_USD", "250.00"))
AI_MONTHLY_WARN_USD = float(os.getenv("AI_MONTHLY_WARN_USD", "200.00"))

SPEND_STOP_MESSAGE = (
    "Morgan's daily AI service limit has been reached for today. "
    "Please try again tomorrow."
)

# Per-1M-token cost table (USD) — conservative estimates aligned with Gemini 4 tiers
_MODEL_PRICING_PER_1M: Dict[str, Tuple[float, float]] = {
    "gemini-4-neon": (0.30, 1.20),
    "gemini-4-hydrogen": (0.10, 0.40),
    "gemini-4-argon": (1.25, 5.00),
    "gemini-3.5-flash-lite": (0.075, 0.30),
}
_DEFAULT_PRICING_PER_1M: Tuple[float, float] = (0.30, 1.20)

# In-memory once-per-period warning memos
_WARNED_DAYS: Set[str] = set()
_WARNED_MONTHS: Set[str] = set()


class AISpendStopError(Exception):
    """Raised when global daily/monthly AI spend cap is reached or guard cannot verify."""

    def __init__(
        self,
        message: str = SPEND_STOP_MESSAGE,
        *,
        scope: str = "daily",
        daily_usd: float = 0.0,
        monthly_usd: float = 0.0,
    ):
        super().__init__(message)
        self.message = message
        self.scope = scope
        self.daily_usd = daily_usd
        self.monthly_usd = monthly_usd


def reset_spend_warn_memos_for_testing() -> None:
    """Clears in-memory once-per-period warning flags (unit tests only)."""
    _WARNED_DAYS.clear()
    _WARNED_MONTHS.clear()


def _et_date_keys(now_utc: Optional[datetime] = None) -> Tuple[str, str]:
    """Returns (YYYY-MM-DD, YYYY-MM) in America/New_York (DST-safe)."""
    dt = now_utc or datetime.now(timezone.utc)
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    dt_et = dt.astimezone(ET_ZONE)
    return dt_et.strftime("%Y-%m-%d"), dt_et.strftime("%Y-%m")


def estimate_gemini_cost_usd(
    model_name: str,
    input_tokens: int,
    output_tokens: int,
) -> float:
    """Computes conservative USD spend from token counts."""
    clean_model = str(model_name or "").strip().lower()
    in_rate, out_rate = _MODEL_PRICING_PER_1M.get(clean_model, _DEFAULT_PRICING_PER_1M)
    in_tok = max(0, int(input_tokens or 0))
    out_tok = max(0, int(output_tokens or 0))
    cost = (in_tok * in_rate / 1_000_000.0) + (out_tok * out_rate / 1_000_000.0)
    return round(cost, 6)


def _extract_float_field(snap: Any, field_name: str) -> float:
    if snap is None or getattr(snap, "exists", False) is not True:
        return 0.0
    data = snap.to_dict()
    if not isinstance(data, dict):
        return 0.0
    try:
        return max(0.0, float(data.get(field_name) or 0.0))
    except (TypeError, ValueError):
        return 0.0


def check_ai_spend_allowed(
    db_client: Any,
    *,
    route: str = "",
    now_utc: Optional[datetime] = None,
) -> Dict[str, Any]:
    """
    Fail-closed pre-call guard reading Firestore daily & monthly spend ledgers.
    Raises AISpendStopError if daily >= $25.00, monthly >= $250.00, or ledger unreadable.
    """
    if db_client is None:
        logger.critical("event=AI_SPEND_GUARD_UNAVAILABLE reason=missing_db route=%s", route)
        raise AISpendStopError(SPEND_STOP_MESSAGE, scope="guard_error")

    day_key, month_key = _et_date_keys(now_utc)
    try:
        daily_ref = (
            db_client.collection("_metrics")
            .document("ai_spend_daily")
            .collection("days")
            .document(day_key)
        )
        monthly_ref = (
            db_client.collection("_metrics")
            .document("ai_spend_monthly")
            .collection("months")
            .document(month_key)
        )
        daily_usd = _extract_float_field(daily_ref.get(), "total_cost_usd")
        monthly_usd = _extract_float_field(monthly_ref.get(), "total_cost_usd")
    except Exception as exc:
        logger.critical(
            "event=AI_SPEND_GUARD_READ_FAILED route=%s day=%s err=%s",
            route,
            day_key,
            exc,
        )
        raise AISpendStopError(SPEND_STOP_MESSAGE, scope="guard_error") from exc

    if daily_usd >= AI_DAILY_WARN_USD and day_key not in _WARNED_DAYS:
        _WARNED_DAYS.add(day_key)
        logger.warning(
            "event=AI_SPEND_DAILY_WARNING day=%s daily_usd=%.4f warn_usd=%.2f cap_usd=%.2f route=%s",
            day_key,
            daily_usd,
            AI_DAILY_WARN_USD,
            AI_DAILY_HARD_CAP_USD,
            route,
        )

    if monthly_usd >= AI_MONTHLY_WARN_USD and month_key not in _WARNED_MONTHS:
        _WARNED_MONTHS.add(month_key)
        logger.warning(
            "event=AI_SPEND_MONTHLY_WARNING month=%s monthly_usd=%.4f warn_usd=%.2f cap_usd=%.2f route=%s",
            month_key,
            monthly_usd,
            AI_MONTHLY_WARN_USD,
            AI_MONTHLY_HARD_CAP_USD,
            route,
        )

    if daily_usd >= AI_DAILY_HARD_CAP_USD:
        logger.critical(
            "event=AI_SPEND_DAILY_HARD_STOP day=%s daily_usd=%.4f cap_usd=%.2f route=%s",
            day_key,
            daily_usd,
            AI_DAILY_HARD_CAP_USD,
            route,
        )
        raise AISpendStopError(
            SPEND_STOP_MESSAGE,
            scope="daily",
            daily_usd=daily_usd,
            monthly_usd=monthly_usd,
        )

    if monthly_usd >= AI_MONTHLY_HARD_CAP_USD:
        logger.critical(
            "event=AI_SPEND_MONTHLY_HARD_STOP month=%s monthly_usd=%.4f cap_usd=%.2f route=%s",
            month_key,
            monthly_usd,
            AI_MONTHLY_HARD_CAP_USD,
            route,
        )
        raise AISpendStopError(
            SPEND_STOP_MESSAGE,
            scope="monthly",
            daily_usd=daily_usd,
            monthly_usd=monthly_usd,
        )

    return {
        "allowed": True,
        "day_key_et": day_key,
        "month_key_et": month_key,
        "daily_usd": daily_usd,
        "monthly_usd": monthly_usd,
    }


def record_ai_spend(
    db_client: Any,
    *,
    model_name: str,
    input_tokens: int,
    output_tokens: int,
    route: str = "",
    cost_usd: Optional[float] = None,
    now_utc: Optional[datetime] = None,
) -> Dict[str, Any]:
    """
    Atomically increments Firestore daily & monthly AI spend ledgers.
    Per Eric's v4 ruling: if ledger write fails after a successful Gemini call,
    log CRITICAL loudly and return write_miss=True without blocking the user's answer.
    """
    day_key, month_key = _et_date_keys(now_utc)
    computed_cost = (
        round(max(0.0, float(cost_usd)), 6)
        if cost_usd is not None
        else estimate_gemini_cost_usd(model_name, input_tokens, output_tokens)
    )
    in_tok = max(0, int(input_tokens or 0))
    out_tok = max(0, int(output_tokens or 0))

    if db_client is None:
        logger.critical(
            "event=AI_SPEND_LEDGER_WRITE_MISS reason=missing_db route=%s model=%s cost_usd=%.6f",
            route,
            model_name,
            computed_cost,
        )
        return {"recorded": False, "write_miss": True, "cost_usd": computed_cost}

    try:
        daily_ref = (
            db_client.collection("_metrics")
            .document("ai_spend_daily")
            .collection("days")
            .document(day_key)
        )
        monthly_ref = (
            db_client.collection("_metrics")
            .document("ai_spend_monthly")
            .collection("months")
            .document(month_key)
        )
        payload = {
            "total_cost_usd": firestore.Increment(computed_cost),
            "total_input_tokens": firestore.Increment(in_tok),
            "total_output_tokens": firestore.Increment(out_tok),
            "total_calls": firestore.Increment(1),
            "updated_at": firestore.SERVER_TIMESTAMP,
        }
        daily_ref.set({"date_et": day_key, **payload}, merge=True)
        monthly_ref.set({"month_et": month_key, **payload}, merge=True)
        return {
            "recorded": True,
            "write_miss": False,
            "day_key_et": day_key,
            "month_key_et": month_key,
            "cost_usd": computed_cost,
        }
    except Exception as exc:
        logger.critical(
            "event=AI_SPEND_LEDGER_WRITE_MISS route=%s model=%s day=%s cost_usd=%.6f err=%s",
            route,
            model_name,
            day_key,
            computed_cost,
            exc,
        )
        return {"recorded": False, "write_miss": True, "cost_usd": computed_cost}
