"""
services/gemini_spend_guard.py
------------------------------
Real Firestore-backed AI Daily & Monthly Spend Stop Guard, aligned 1:1 with
AI Daily Spend Stop v4 (3aa76e14) and VALUE-ANSWER-FIX v1.1 (02b9c1d6):

- Strict hard-max clamps (America/New_York DST-safe reset; $0 reserve per D3 Option B):
  - Daily hard ceiling:   min(GEMINI_SPEND_CAP_USD or 25.0, 25.0)
  - Daily alert cutoff:   min(GEMINI_SPEND_ALERT_USD or min(20.0, 0.8 * cap), 20.0, cap)
  - Monthly hard ceiling: min(GEMINI_SPEND_MONTHLY_CAP_USD or 250.0, 250.0)
  - Monthly alert cutoff: min(GEMINI_SPEND_MONTHLY_ALERT_USD or min(200.0, 0.8 * m_cap), 200.0, m_cap)
  - Non-finite (NaN/Inf), non-numeric, and <=0 env values are rejected (treated as unset).
- Shared Firestore meter paths under _finops (root deny-all in firestore.rules):
  - _finops/gemini_spend/days_et/{YYYY-MM-DD}
  - _finops/gemini_spend/months_et/{YYYY-MM}
- Independent precedence: evaluates monthly cap BEFORE daily cap.
- Pre-call check is fail-closed (`reason="meter_unavailable"` if DB or TZ fails).
- Post-call usage write follows Eric E7 fail-open answer policy: separate try/except blocks
  for day and month increments; failures log CRITICAL `GEMINI_SPEND_GUARD_WRITE_FAILED` and
  record unrecorded spend into thread-safe in-process memos without hiding the user's answer.
"""

from __future__ import annotations

import logging
import math
import os
import threading
from datetime import datetime, timezone
from typing import Any, Dict, Optional, Set, Tuple
from zoneinfo import ZoneInfo

from google.cloud import firestore

logger = logging.getLogger("numista_backend.gemini_spend_guard")

ALERT_USD_DEFAULT = 20.0
ALERT_USD_HARD_MAX = 20.0
ALERT_RATIO = 0.8

CAP_USD_DEFAULT = 25.0
CAP_USD_HARD_MAX = 25.0

MONTHLY_ALERT_USD_DEFAULT = 200.0
MONTHLY_ALERT_USD_HARD_MAX = 200.0
MONTHLY_CAP_USD_DEFAULT = 250.0
MONTHLY_CAP_USD_HARD_MAX = 250.0

AI_DAILY_HARD_CAP_USD = CAP_USD_HARD_MAX
AI_DAILY_WARN_USD = ALERT_USD_HARD_MAX
AI_MONTHLY_HARD_CAP_USD = MONTHLY_CAP_USD_HARD_MAX
AI_MONTHLY_WARN_USD = MONTHLY_ALERT_USD_HARD_MAX

SPEND_STOP_DAILY_MESSAGE = (
    "Morgan has reached today's AI limit for the site. Your collection is safe "
    "and everything else still works. AI features (photo ID, Morgan questions, "
    "valuations) come back after midnight Eastern."
)
SPEND_STOP_MONTHLY_MESSAGE = (
    "Morgan has reached this month's AI limit for the site. Your collection is "
    "safe and everything else still works. AI features (photo ID, Morgan questions, "
    "valuations) come back on the 1st of next month after midnight Eastern."
)
SPEND_STOP_METER_UNAVAILABLE_MESSAGE = (
    "Morgan's AI is taking a short break. Your collection is safe and everything "
    "else still works. Please try again in a few minutes."
)
SPEND_STOP_MESSAGE = SPEND_STOP_DAILY_MESSAGE

# Per-1M-token cost table (USD) — conservative estimates aligned with Gemini 4 tiers
_MODEL_PRICING_PER_1M: Dict[str, Tuple[float, float]] = {
    "gemini-4-neon": (0.30, 1.20),
    "gemini-4-hydrogen": (0.10, 0.40),
    "gemini-4-argon": (1.25, 5.00),
    "gemini-3.5-flash-lite": (0.075, 0.30),
}
_DEFAULT_PRICING_PER_1M: Tuple[float, float] = (0.30, 1.20)

_MEMO_LOCK = threading.Lock()
_WARNED_DAYS_MEMO: Set[str] = set()
_WARNED_MONTHS_MEMO: Set[str] = set()
_UNRECORDED_DAY_USD_MEMO: Dict[str, float] = {}
_UNRECORDED_MONTH_USD_MEMO: Dict[str, float] = {}
_DISABLED_LOGGED = False
_WRITE_FAILURE_COUNT = 0


class GeminiSpendCapExceeded(Exception):
    """Raised when global daily/monthly AI spend cap is reached or meter is unavailable."""

    def __init__(
        self,
        message: str = SPEND_STOP_DAILY_MESSAGE,
        *,
        reason: str = "cap",
        scope: str = "daily",
        daily_usd: float = 0.0,
        monthly_usd: float = 0.0,
    ):
        super().__init__(message)
        self.message = message
        self.reason = reason
        self.scope = scope
        self.daily_usd = daily_usd
        self.monthly_usd = monthly_usd


# Backward-compatible export alias
AISpendStopError = GeminiSpendCapExceeded


def reset_spend_warn_memos_for_testing() -> None:
    """Clears in-memory once-per-period warning & unrecorded-spend memos (unit tests only)."""
    global _DISABLED_LOGGED, _WRITE_FAILURE_COUNT
    with _MEMO_LOCK:
        _WARNED_DAYS_MEMO.clear()
        _WARNED_MONTHS_MEMO.clear()
        _UNRECORDED_DAY_USD_MEMO.clear()
        _UNRECORDED_MONTH_USD_MEMO.clear()
        _DISABLED_LOGGED = False
        _WRITE_FAILURE_COUNT = 0


def _env_float(name: str) -> Optional[float]:
    raw = os.getenv(name)
    if raw is None or not str(raw).strip():
        return None
    try:
        val = float(str(raw).strip())
    except (TypeError, ValueError):
        return None
    if math.isnan(val) or math.isinf(val) or val <= 0.0:
        return None
    return val


def cap_usd() -> float:
    val = _env_float("GEMINI_SPEND_CAP_USD")
    return min(val if val is not None else CAP_USD_DEFAULT, CAP_USD_HARD_MAX)


def alert_usd() -> float:
    c = cap_usd()
    default_alert = min(ALERT_USD_HARD_MAX, round(ALERT_RATIO * c, 6))
    val = _env_float("GEMINI_SPEND_ALERT_USD")
    return min(val if val is not None else default_alert, ALERT_USD_HARD_MAX, c)


def monthly_cap_usd() -> float:
    val = _env_float("GEMINI_SPEND_MONTHLY_CAP_USD")
    return min(val if val is not None else MONTHLY_CAP_USD_DEFAULT, MONTHLY_CAP_USD_HARD_MAX)


def monthly_alert_usd() -> float:
    mc = monthly_cap_usd()
    default_alert = min(MONTHLY_ALERT_USD_HARD_MAX, round(ALERT_RATIO * mc, 6))
    val = _env_float("GEMINI_SPEND_MONTHLY_ALERT_USD")
    return min(val if val is not None else default_alert, MONTHLY_ALERT_USD_HARD_MAX, mc)


def guard_enabled() -> bool:
    global _DISABLED_LOGGED
    raw = os.getenv("GEMINI_SPEND_GUARD_ENABLED", "true").strip().lower()
    if raw in ("false", "0", "no", "off"):
        with _MEMO_LOCK:
            if not _DISABLED_LOGGED:
                _DISABLED_LOGGED = True
                logger.critical("event=GEMINI_SPEND_GUARD_DISABLED")
        return False
    return True


def _eastern_tz() -> ZoneInfo:
    try:
        return ZoneInfo("America/New_York")
    except Exception as exc:
        logger.critical("event=GEMINI_SPEND_GUARD_TZ_FAILED err=%s", exc)
        raise GeminiSpendCapExceeded(
            SPEND_STOP_METER_UNAVAILABLE_MESSAGE,
            reason="meter_unavailable",
            scope="guard_error",
        ) from exc


def _et_date_keys(now_utc: Optional[datetime] = None) -> Tuple[str, str]:
    """Returns (YYYY-MM-DD, YYYY-MM) in America/New_York (DST-safe)."""
    tz = _eastern_tz()
    dt = now_utc or datetime.now(timezone.utc)
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    dt_et = dt.astimezone(tz)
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


def _safe_pos_float(raw: Any) -> float:
    if raw is None or isinstance(raw, bool):
        return 0.0
    try:
        val = float(raw)
        if math.isnan(val) or math.isinf(val) or val <= 0.0:
            return 0.0
        return val
    except (TypeError, ValueError):
        return 0.0


def _extract_doc_dict(snap: Any) -> Dict[str, Any]:
    if snap is None or getattr(snap, "exists", False) is not True:
        return {}
    data = snap.to_dict()
    return dict(data) if isinstance(data, dict) else {}


def _doc_total_usd(doc: Dict[str, Any]) -> float:
    primary = _safe_pos_float(doc.get("total_usd"))
    if primary == 0.0:
        primary = _safe_pos_float(doc.get("total_cost_usd"))
    carry = _safe_pos_float(doc.get("legacy_carry_usd"))
    seed = _safe_pos_float(doc.get("seed_usd"))
    return round(primary + carry + seed, 6)


def _maybe_warn_day(
    doc: Dict[str, Any],
    day_key: str,
    daily_total: float,
    d_alert: float,
    d_cap: float,
    day_ref: Any,
    *,
    feature: str,
    model_id: str,
) -> None:
    if daily_total < d_alert:
        return
    with _MEMO_LOCK:
        if day_key in _WARNED_DAYS_MEMO or bool(doc.get("warned_at")):
            _WARNED_DAYS_MEMO.add(day_key)
            return
        _WARNED_DAYS_MEMO.add(day_key)
        if len(_WARNED_DAYS_MEMO) > 14:
            for old_k in sorted(_WARNED_DAYS_MEMO)[:-7]:
                _WARNED_DAYS_MEMO.discard(old_k)
    logger.critical(
        "event=GEMINI_SPEND_GUARD_ALERT date=%s total_cost_usd=%.4f threshold=%.2f cap_usd=%.2f feature=%s model_id=%s",
        day_key,
        daily_total,
        d_alert,
        d_cap,
        feature or "unknown",
        model_id or "unknown",
    )
    try:
        day_ref.set(
            {
                "warned_at": firestore.SERVER_TIMESTAMP,
                "warned_total_usd": round(daily_total, 6),
            },
            merge=True,
        )
    except Exception as exc:
        logger.warning("Gemini spend guard day warned_at write failed for %s: %s", day_key, exc)


def _maybe_warn_month(
    doc: Dict[str, Any],
    month_key: str,
    monthly_total: float,
    m_alert: float,
    m_cap: float,
    month_ref: Any,
    *,
    feature: str,
    model_id: str,
) -> None:
    if monthly_total < m_alert:
        return
    with _MEMO_LOCK:
        if month_key in _WARNED_MONTHS_MEMO or bool(doc.get("warned_at")):
            _WARNED_MONTHS_MEMO.add(month_key)
            return
        _WARNED_MONTHS_MEMO.add(month_key)
        if len(_WARNED_MONTHS_MEMO) > 14:
            for old_k in sorted(_WARNED_MONTHS_MEMO)[:-7]:
                _WARNED_MONTHS_MEMO.discard(old_k)
    logger.critical(
        "event=GEMINI_SPEND_GUARD_MONTHLY_ALERT month=%s total_cost_usd=%.4f threshold=%.2f cap_usd=%.2f feature=%s model_id=%s",
        month_key,
        monthly_total,
        m_alert,
        m_cap,
        feature or "unknown",
        model_id or "unknown",
    )
    try:
        month_ref.set(
            {
                "warned_at": firestore.SERVER_TIMESTAMP,
                "warned_total_usd": round(monthly_total, 6),
            },
            merge=True,
        )
    except Exception as exc:
        logger.warning("Gemini spend guard month warned_at write failed for %s: %s", month_key, exc)


def check_ai_spend_allowed(
    db_client: Any,
    *,
    route: str = "",
    model_id: str = "",
    now_utc: Optional[datetime] = None,
) -> Dict[str, Any]:
    """
    Fail-closed pre-call guard reading Firestore daily & monthly spend ledgers under `_finops/gemini_spend`.
    Evaluates monthly cap BEFORE daily cap. Raises GeminiSpendCapExceeded if capped or meter unavailable.
    """
    if not guard_enabled():
        day_key, month_key = _et_date_keys(now_utc)
        return {
            "allowed": True,
            "disabled": True,
            "day_key_et": day_key,
            "month_key_et": month_key,
            "daily_usd": 0.0,
            "monthly_usd": 0.0,
        }

    day_key, month_key = _et_date_keys(now_utc)
    if db_client is None:
        logger.critical("event=AI_SPEND_GUARD_UNAVAILABLE reason=missing_db route=%s", route)
        raise GeminiSpendCapExceeded(
            SPEND_STOP_METER_UNAVAILABLE_MESSAGE,
            reason="meter_unavailable",
            scope="guard_error",
        )

    try:
        base_doc = db_client.collection("_finops").document("gemini_spend")
        daily_ref = base_doc.collection("days_et").document(day_key)
        monthly_ref = base_doc.collection("months_et").document(month_key)
        day_doc = _extract_doc_dict(daily_ref.get())
        month_doc = _extract_doc_dict(monthly_ref.get())
        with _MEMO_LOCK:
            memo_day = _UNRECORDED_DAY_USD_MEMO.get(day_key, 0.0)
            memo_month = _UNRECORDED_MONTH_USD_MEMO.get(month_key, 0.0)
        daily_usd = round(_doc_total_usd(day_doc) + memo_day, 6)
        monthly_usd = round(_doc_total_usd(month_doc) + memo_month, 6)
    except GeminiSpendCapExceeded:
        raise
    except Exception as exc:
        logger.critical(
            "event=AI_SPEND_GUARD_READ_FAILED route=%s day=%s err=%s",
            route,
            day_key,
            exc,
        )
        raise GeminiSpendCapExceeded(
            SPEND_STOP_METER_UNAVAILABLE_MESSAGE,
            reason="meter_unavailable",
            scope="guard_error",
        ) from exc

    d_cap = cap_usd()
    d_alert = alert_usd()
    m_cap = monthly_cap_usd()
    m_alert = monthly_alert_usd()

    _maybe_warn_month(
        month_doc,
        month_key,
        monthly_usd,
        m_alert,
        m_cap,
        monthly_ref,
        feature=route,
        model_id=model_id,
    )
    _maybe_warn_day(
        day_doc,
        day_key,
        daily_usd,
        d_alert,
        d_cap,
        daily_ref,
        feature=route,
        model_id=model_id,
    )

    if monthly_usd >= m_cap:
        exc_m = GeminiSpendCapExceeded(
            SPEND_STOP_MONTHLY_MESSAGE,
            reason="monthly_cap",
            scope="monthly",
            daily_usd=daily_usd,
            monthly_usd=monthly_usd,
        )
        try:
            prev_trip_cap = _safe_pos_float(month_doc.get("tripped_cap_usd"))
            if not month_doc.get("tripped_at") or m_cap > prev_trip_cap:
                monthly_ref.set(
                    {
                        "tripped_at": firestore.SERVER_TIMESTAMP,
                        "tripped_total_usd": monthly_usd,
                        "tripped_cap_usd": m_cap,
                    },
                    merge=True,
                )
                logger.critical(
                    "event=GEMINI_SPEND_GUARD_MONTHLY_TRIPPED month=%s total_cost_usd=%.4f cap_usd=%.2f",
                    month_key,
                    monthly_usd,
                    m_cap,
                )
        except Exception as exc:
            logger.warning("Monthly tripped marker write failed for %s: %s", month_key, exc)
        raise exc_m

    if daily_usd >= d_cap:
        exc_d = GeminiSpendCapExceeded(
            SPEND_STOP_DAILY_MESSAGE,
            reason="cap",
            scope="daily",
            daily_usd=daily_usd,
            monthly_usd=monthly_usd,
        )
        try:
            prev_trip_cap = _safe_pos_float(day_doc.get("tripped_cap_usd"))
            if not day_doc.get("tripped_at") or d_cap > prev_trip_cap:
                daily_ref.set(
                    {
                        "tripped_at": firestore.SERVER_TIMESTAMP,
                        "tripped_total_usd": daily_usd,
                        "tripped_cap_usd": d_cap,
                    },
                    merge=True,
                )
                logger.critical(
                    "event=GEMINI_SPEND_GUARD_TRIPPED date=%s total_cost_usd=%.4f cap_usd=%.2f",
                    day_key,
                    daily_usd,
                    d_cap,
                )
        except Exception as exc:
            logger.warning("Daily tripped marker write failed for %s: %s", day_key, exc)
        raise exc_d

    return {
        "allowed": True,
        "day_key_et": day_key,
        "month_key_et": month_key,
        "daily_usd": daily_usd,
        "monthly_usd": monthly_usd,
        "daily_cap_usd": d_cap,
        "monthly_cap_usd": m_cap,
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
    Atomically increments Firestore daily & monthly AI spend ledgers under `_finops/gemini_spend`.
    Per Eric's v4 E7 ruling: attempts day and month writes in separate try/except blocks;
    if either fails after a successful Gemini call, records into in-process memo and logs CRITICAL
    `GEMINI_SPEND_GUARD_WRITE_FAILED` without blocking or failing the caller's answer.
    """
    global _WRITE_FAILURE_COUNT
    if not guard_enabled():
        return {"recorded": False, "write_miss": False, "disabled": True, "cost_usd": 0.0}

    day_key, month_key = _et_date_keys(now_utc)
    computed_cost = (
        round(max(0.0, float(cost_usd)), 6)
        if cost_usd is not None
        else estimate_gemini_cost_usd(model_name, input_tokens, output_tokens)
    )
    in_tok = max(0, int(input_tokens or 0))
    out_tok = max(0, int(output_tokens or 0))

    if db_client is None:
        with _MEMO_LOCK:
            _WRITE_FAILURE_COUNT += 1
            failures = _WRITE_FAILURE_COUNT
            _UNRECORDED_DAY_USD_MEMO[day_key] = round(
                _UNRECORDED_DAY_USD_MEMO.get(day_key, 0.0) + computed_cost, 6
            )
            _UNRECORDED_MONTH_USD_MEMO[month_key] = round(
                _UNRECORDED_MONTH_USD_MEMO.get(month_key, 0.0) + computed_cost, 6
            )
        logger.critical(
            "event=GEMINI_SPEND_GUARD_WRITE_FAILED scope=both date=%s month=%s missed_usd=%.6f feature=%s model_id=%s consecutive_failures=%d",
            day_key,
            month_key,
            computed_cost,
            route or "unknown",
            model_name or "unknown",
            failures,
        )
        return {"recorded": False, "write_miss": True, "missed_scope": "both", "cost_usd": computed_cost}

    base_payload = {
        "total_usd": firestore.Increment(computed_cost),
        "calls": firestore.Increment(1),
        "input_tokens": firestore.Increment(in_tok),
        "output_tokens": firestore.Increment(out_tok),
        "last_model_id": str(model_name or ""),
        "updated_at": firestore.SERVER_TIMESTAMP,
    }
    day_failed = False
    month_failed = False
    try:
        daily_ref = (
            db_client.collection("_finops")
            .document("gemini_spend")
            .collection("days_et")
            .document(day_key)
        )
        daily_ref.set({"date": day_key, **base_payload}, merge=True)
    except Exception as exc:
        day_failed = True
        logger.warning("Gemini spend guard day write failed for %s: %s", day_key, exc)

    try:
        monthly_ref = (
            db_client.collection("_finops")
            .document("gemini_spend")
            .collection("months_et")
            .document(month_key)
        )
        monthly_ref.set({"month": month_key, **base_payload}, merge=True)
    except Exception as exc:
        month_failed = True
        logger.warning("Gemini spend guard month write failed for %s: %s", month_key, exc)

    if day_failed or month_failed:
        missed_scope = "both" if (day_failed and month_failed) else ("day" if day_failed else "month")
        with _MEMO_LOCK:
            _WRITE_FAILURE_COUNT += 1
            failures = _WRITE_FAILURE_COUNT
            if day_failed:
                _UNRECORDED_DAY_USD_MEMO[day_key] = round(
                    _UNRECORDED_DAY_USD_MEMO.get(day_key, 0.0) + computed_cost, 6
                )
            if month_failed:
                _UNRECORDED_MONTH_USD_MEMO[month_key] = round(
                    _UNRECORDED_MONTH_USD_MEMO.get(month_key, 0.0) + computed_cost, 6
                )
        logger.critical(
            "event=GEMINI_SPEND_GUARD_WRITE_FAILED scope=%s date=%s month=%s missed_usd=%.6f feature=%s model_id=%s consecutive_failures=%d",
            missed_scope,
            day_key,
            month_key,
            computed_cost,
            route or "unknown",
            model_name or "unknown",
            failures,
        )
        return {
            "recorded": False,
            "write_miss": True,
            "missed_scope": missed_scope,
            "cost_usd": computed_cost,
        }

    return {
        "recorded": True,
        "write_miss": False,
        "day_key_et": day_key,
        "month_key_et": month_key,
        "cost_usd": computed_cost,
    }
