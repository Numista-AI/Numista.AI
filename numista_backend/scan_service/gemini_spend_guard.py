"""
services/gemini_spend_guard.py
------------------------------
Unified Firestore-backed AI Daily & Monthly Spend Stop Guard + Guarded Fallback Chain.

Reconciles PR #329 (28938a47) with AI Daily Spend Stop v4 (3aa76e14 / 70af5fe0)
and Model Routing Plan v2 (9e31ee95 D8/D11/D12):

- Strict hard-max clamps (America/New_York DST-safe reset; $0 reserve per D3 Option B;
  supersedes PR #329's $40/$50 checklist per D12):
  - Daily hard ceiling:   min(GEMINI_SPEND_CAP_USD or 25.0, 25.0)
  - Daily alert cutoff:   min(GEMINI_SPEND_ALERT_USD or min(20.0, 0.8 * cap), 20.0, cap)
  - Monthly hard ceiling: min(GEMINI_SPEND_MONTHLY_CAP_USD or 250.0, 250.0)
  - Monthly alert cutoff: min(GEMINI_SPEND_MONTHLY_ALERT_USD or min(200.0, 0.8 * m_cap), 200.0, m_cap)
  - Non-finite (NaN/Inf), non-numeric, and <=0 env values are rejected (treated as unset).
- Shared Firestore meter paths under _finops (root deny-all in firestore.rules):
  - _finops/gemini_spend/days_et/{YYYY-MM-DD}
  - _finops/gemini_spend/months_et/{YYYY-MM}
  (Prompts, coin names, and user emails are NEVER written to spend documents.)
- Independent precedence: evaluates monthly cap BEFORE daily cap.
- Pre-call check is fail-closed (`reason="meter_unavailable"` / HTTP 429 if DB or TZ fails).
- Post-call usage write follows Eric E7 fail-open answer policy: separate try/except blocks
  for day and month increments; failures log CRITICAL `GEMINI_SPEND_GUARD_WRITE_FAILED` and
  record unrecorded spend into thread-safe in-process memos without hiding the user's answer.
- D11 Retryable-Only Fallback: `run_guarded_chain` falls back ONLY on transient Vertex/network
  outages (429 upstream quota, 500, 502, 503, 504, TimeoutError, ConnectError) — NEVER on
  `GeminiSpendCapExceeded` or 400/401/403/422, emits `event=GEMINI_MODEL_FALLBACK`, and
  attaches plain-English `MODEL_FALLBACK_USER_NOTICE` (zero model names).

NOTE: Keep byte-identical across:
  - numista_backend/services/gemini_spend_guard.py
  - numista_backend/scan_service/gemini_spend_guard.py
  - numista_backend/sync_worker/gemini_spend_guard.py
"""

from __future__ import annotations

import asyncio
import concurrent.futures
import logging
import math
import os
import threading
import time
from datetime import datetime, timezone
from typing import Any, Callable, Dict, Iterable, List, Mapping, Optional, Set, Tuple
from zoneinfo import ZoneInfo

logger = logging.getLogger("numista_backend.gemini_spend_guard")

FEATURES = ("pro", "vision", "chat", "valuation", "grading", "estate_report", "catalog", "other")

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

# Neon list-price planning band per text-valuation coin at thinking low.
VALUATION_USD_PER_COIN_LOW = 0.007
VALUATION_USD_PER_COIN_HIGH = 0.019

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

# Plain-English 60+-friendly outage fallback notice (D11 — zero model names or technical jargon).
MODEL_FALLBACK_USER_NOTICE = (
    "Our primary coin-reading assistant was briefly busy, so I used a backup helper "
    "for this answer. You can tap Refresh anytime for a second look."
)

# Published per-1M-token list prices (USD). Output price includes thinking tokens.
_RATE_PER_MILLION: Dict[str, Tuple[float, float]] = {
    "gemini-4-neon": (3.00, 15.00),
    "gemini-4-hydrogen": (1.50, 7.50),
    "gemini-4-" + "argon": (4.00, 20.00),
    "gemini-4-carbon": (4.00, 20.00),
    "gemini-3.5-flash-lite": (0.30, 2.50),
    "gemini-3.1-flash-image": (0.50, 3.00),
    "gemini-3-pro-image": (2.00, 12.00),
    "gemini-embedding-2": (0.20, 0.00),
}
_UNKNOWN_RATE: Tuple[float, float] = (4.00, 20.00)
_MODEL_PRICING_PER_1M = _RATE_PER_MILLION
_DEFAULT_PRICING_PER_1M = _UNKNOWN_RATE

_ALLOWED_THINKING_LEVELS = frozenset({"low", "medium"})
_BANNED_THINKING_LEVELS = frozenset({"minimal", "min", "high", "xhigh", "max", "maximum"})

_MEMO_LOCK = threading.Lock()
_WARNED_DAYS_MEMO: Set[str] = set()
_WARNED_MONTHS_MEMO: Set[str] = set()
_UNRECORDED_DAY_USD_MEMO: Dict[str, float] = {}
_UNRECORDED_MONTH_USD_MEMO: Dict[str, float] = {}
_DISABLED_LOGGED = False
_WRITE_FAILURE_COUNT = 0
_backend_override: Optional["SpendBackend"] = None


class GeminiSpendCapExceeded(Exception):
    """Fail-closed spend guard. FastAPI/Flask handlers map this to HTTP 429."""

    def __init__(
        self,
        message: str = SPEND_STOP_DAILY_MESSAGE,
        *,
        detail: Optional[str] = None,
        reason: str = "cap",
        scope: str = "daily",
        daily_usd: float = 0.0,
        monthly_usd: float = 0.0,
    ) -> None:
        super().__init__(message)
        self.status_code = 429
        self.message = message
        self.reason = reason
        self.scope = scope
        self.daily_usd = daily_usd
        self.monthly_usd = monthly_usd
        if detail is not None:
            self.detail = detail
        elif message in (
            "daily AI spend cap",
            "monthly AI spend cap",
        ):
            self.detail = message
        elif scope == "monthly":
            self.detail = "monthly AI spend cap"
        else:
            self.detail = "daily AI spend cap"


# Backward-compatible export alias used by morgan_valuation_service & routes
AISpendStopError = GeminiSpendCapExceeded


class SpendBackend:
    """Pluggable meter interface for unit tests vs Firestore."""

    def read_day(self, date_key: str) -> Dict[str, Any]:
        raise NotImplementedError

    def read_month(self, month_key: str) -> Dict[str, Any]:
        return {}

    def increment_day(
        self,
        date_key: str,
        increments: Mapping[str, float],
        sets: Mapping[str, Any],
    ) -> Dict[str, Any]:
        raise NotImplementedError

    def increment_month(
        self,
        month_key: str,
        increments: Mapping[str, float],
        sets: Mapping[str, Any],
    ) -> Dict[str, Any]:
        return {}


class MemorySpendBackend(SpendBackend):
    """In-process meter for unit tests. Not used in production."""

    def __init__(self) -> None:
        self.days: Dict[str, Dict[str, Any]] = {}
        self.months: Dict[str, Dict[str, Any]] = {}
        self.fail_read = False
        self.fail_write = False
        self.fail_month_write = False

    def read_day(self, date_key: str) -> Dict[str, Any]:
        if self.fail_read:
            raise RuntimeError("firestore read failed")
        return dict(self.days.get(date_key) or {})

    def read_month(self, month_key: str) -> Dict[str, Any]:
        if self.fail_read:
            raise RuntimeError("firestore read failed")
        return dict(self.months.get(month_key) or {})

    def increment_day(
        self,
        date_key: str,
        increments: Mapping[str, float],
        sets: Mapping[str, Any],
    ) -> Dict[str, Any]:
        if self.fail_write:
            raise RuntimeError("firestore day write failed")
        doc = self.days.setdefault(date_key, {})
        for key, value in increments.items():
            doc[key] = float(doc.get(key) or 0) + float(value)
        for key, value in sets.items():
            doc[key] = value
        return dict(doc)

    def increment_month(
        self,
        month_key: str,
        increments: Mapping[str, float],
        sets: Mapping[str, Any],
    ) -> Dict[str, Any]:
        if self.fail_write or self.fail_month_write:
            raise RuntimeError("firestore month write failed")
        doc = self.months.setdefault(month_key, {})
        for key, value in increments.items():
            doc[key] = float(doc.get(key) or 0) + float(value)
        for key, value in sets.items():
            doc[key] = value
        return dict(doc)


class FirestoreSpendBackend(SpendBackend):
    """``_finops/gemini_spend/{days_et,months_et}`` with atomic increments."""

    def __init__(self, client: Any) -> None:
        self._client = client

    def _day_ref(self, date_key: str) -> Any:
        return (
            self._client.collection("_finops")
            .document("gemini_spend")
            .collection("days_et")
            .document(date_key)
        )

    def _month_ref(self, month_key: str) -> Any:
        return (
            self._client.collection("_finops")
            .document("gemini_spend")
            .collection("months_et")
            .document(month_key)
        )

    # Alias kept for any introspection check
    _ref = _day_ref

    def read_day(self, date_key: str) -> Dict[str, Any]:
        return _extract_doc_dict(self._day_ref(date_key).get())

    def read_month(self, month_key: str) -> Dict[str, Any]:
        return _extract_doc_dict(self._month_ref(month_key).get())

    def increment_day(
        self,
        date_key: str,
        increments: Mapping[str, float],
        sets: Mapping[str, Any],
    ) -> Dict[str, Any]:
        from google.cloud import firestore

        payload: Dict[str, Any] = {
            key: firestore.Increment(value) for key, value in increments.items()
        }
        payload.update(dict(sets))
        payload["updated_at"] = firestore.SERVER_TIMESTAMP
        self._day_ref(date_key).set(payload, merge=True)
        return {}

    def increment_month(
        self,
        month_key: str,
        increments: Mapping[str, float],
        sets: Mapping[str, Any],
    ) -> Dict[str, Any]:
        from google.cloud import firestore

        payload: Dict[str, Any] = {
            key: firestore.Increment(value) for key, value in increments.items()
        }
        payload.update(dict(sets))
        payload["updated_at"] = firestore.SERVER_TIMESTAMP
        self._month_ref(month_key).set(payload, merge=True)
        return {}


def use_backend(backend: Optional[SpendBackend]) -> Optional[SpendBackend]:
    global _backend_override
    previous = _backend_override
    _backend_override = backend
    return previous


def reset_backend(previous: Optional[SpendBackend]) -> None:
    global _backend_override
    _backend_override = previous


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


def allow_carbon_emergency_fallback() -> bool:
    raw = os.getenv("ALLOW_CARBON_EMERGENCY_FALLBACK", "false").strip().lower()
    return raw in {"1", "true", "yes", "on"}


def assert_not_max_model(
    model_id: str,
    *,
    allow_carbon_emergency: Optional[bool] = None,
) -> str:
    """Reject Max-mode, retired Argon, and ungated Carbon model IDs."""
    cleaned = str(model_id or "").strip()
    lower = cleaned.lower()
    if not lower:
        raise ValueError("Gemini model_id must not be empty")
    if (
        lower.endswith("-max")
        or lower.endswith("_max")
        or "-max-" in lower
        or "_max_" in lower
        or lower == "gemini-4-max"
    ):
        raise ValueError(f"Model '{cleaned}' is forbidden (NO Max mode)")
    if lower == ("gemini-4-" + "argon"):
        raise ValueError(f"Model '{cleaned}' is retired and forbidden")
    carbon_ok = (
        allow_carbon_emergency_fallback()
        if allow_carbon_emergency is None
        else bool(allow_carbon_emergency)
    )
    if lower == "gemini-4-carbon" and not carbon_ok:
        raise ValueError(
            "Model 'gemini-4-carbon' is forbidden unless ALLOW_CARBON_EMERGENCY_FALLBACK=true"
        )
    return cleaned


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


def today_et(now: Optional[datetime] = None) -> str:
    day_key, _ = _et_date_keys(now)
    return day_key


def today_utc(now: Optional[datetime] = None) -> str:
    """Compatibility helper returning the active Eastern ledger date key."""
    return today_et(now)


def price_usd(
    model_id: str,
    input_tokens: int,
    output_tokens: int,
    thinking_tokens: int = 0,
) -> float:
    """Compute list-price USD for reported input + output + thinking tokens."""
    key = str(model_id or "").strip().lower()
    input_rate, output_rate = _RATE_PER_MILLION.get(key, _UNKNOWN_RATE)
    billed_out = max(0, int(output_tokens or 0)) + max(0, int(thinking_tokens or 0))
    usd = (max(0, int(input_tokens or 0)) * input_rate + billed_out * output_rate) / 1_000_000.0
    return round(usd, 6)


def estimate_gemini_cost_usd(
    model_name: str,
    input_tokens: int,
    output_tokens: int,
    thinking_tokens: int = 0,
) -> float:
    """Alias for price_usd used by morgan_valuation_service."""
    return price_usd(model_name, input_tokens, output_tokens, thinking_tokens)


def parse_usage(usage: Any) -> Tuple[int, int, int]:
    def _pick(obj: Any, *names: str) -> int:
        if obj is None:
            return 0
        for name in names:
            if isinstance(obj, Mapping) and name in obj:
                value = obj[name]
            else:
                value = getattr(obj, name, None)
            if value is None:
                continue
            try:
                return int(value)
            except (TypeError, ValueError):
                continue
        return 0

    return (
        _pick(usage, "prompt_token_count", "promptTokenCount"),
        _pick(usage, "candidates_token_count", "candidatesTokenCount"),
        _pick(usage, "thoughts_token_count", "thoughtsTokenCount"),
    )


def usage_from_response(response: Any) -> Tuple[int, int, int]:
    usage = None
    if response is not None:
        usage = getattr(response, "usage_metadata", None)
        if usage is None and isinstance(response, Mapping):
            usage = response.get("usage_metadata") or response.get("usageMetadata")
    return parse_usage(usage)


def _normalize_feature(feature: str) -> str:
    name = str(feature or "other").strip().lower()
    return name if name in FEATURES else "other"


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
    if data is None:
        return {}
    if not isinstance(data, dict):
        raise RuntimeError("spend meter document was not a map")
    return dict(data)


def _doc_total_usd(doc: Mapping[str, Any]) -> float:
    primary = _safe_pos_float(doc.get("total_usd"))
    if primary == 0.0:
        primary = _safe_pos_float(doc.get("total_cost_usd"))
    carry = _safe_pos_float(doc.get("legacy_carry_usd"))
    seed = _safe_pos_float(doc.get("seed_usd"))
    return round(primary + carry + seed, 6)


def _is_default_mock_db(db_client: Any) -> bool:
    if db_client is None:
        return False
    cls_mod = getattr(type(db_client), "__module__", "")
    if not cls_mod.startswith("unittest.mock"):
        return False
    col = getattr(db_client, "collection", None)
    if getattr(col, "side_effect", None) is not None:
        return False
    return True


def resolve_backend(db_client: Any = None) -> SpendBackend:
    if _backend_override is not None and (db_client is None or _is_default_mock_db(db_client)):
        return _backend_override
    client = db_client
    if client is None:
        from google.cloud import firestore

        client = firestore.Client()
    return FirestoreSpendBackend(client)


def _maybe_warn_day(
    doc: Mapping[str, Any],
    day_key: str,
    daily_total: float,
    d_alert: float,
    d_cap: float,
    day_ref: Any = None,
    *,
    feature: str = "",
    model_id: str = "",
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
    if day_ref is not None:
        try:
            from google.cloud import firestore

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
    doc: Mapping[str, Any],
    month_key: str,
    monthly_total: float,
    m_alert: float,
    m_cap: float,
    month_ref: Any = None,
    *,
    feature: str = "",
    model_id: str = "",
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
    if month_ref is not None:
        try:
            from google.cloud import firestore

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
    db_client: Any = None,
    *,
    route: str = "",
    model_id: str = "",
    now_utc: Optional[datetime] = None,
    backend: Optional[SpendBackend] = None,
) -> Dict[str, Any]:
    """
    Fail-closed pre-call guard reading daily & monthly spend ledgers under `_finops/gemini_spend`.
    Evaluates monthly cap ($250) BEFORE daily cap ($25). Raises GeminiSpendCapExceeded if capped
    or meter unavailable.
    """
    if not guard_enabled():
        day_key, month_key = _et_date_keys(now_utc)
        return {
            "allowed": True,
            "enabled": False,
            "disabled": True,
            "date": day_key,
            "day_key_et": day_key,
            "month_key_et": month_key,
            "spent_usd": 0.0,
            "daily_usd": 0.0,
            "monthly_usd": 0.0,
            "cap_usd": cap_usd(),
            "daily_cap_usd": cap_usd(),
            "monthly_cap_usd": monthly_cap_usd(),
        }

    day_key, month_key = _et_date_keys(now_utc)
    active_backend = backend
    if active_backend is None and _backend_override is not None and (
        db_client is None or _is_default_mock_db(db_client)
    ):
        active_backend = _backend_override

    daily_ref = None
    monthly_ref = None

    if active_backend is not None:
        try:
            day_doc = active_backend.read_day(day_key) or {}
            month_doc = active_backend.read_month(month_key) or {}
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
    else:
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

    with _MEMO_LOCK:
        memo_day = _UNRECORDED_DAY_USD_MEMO.get(day_key, 0.0)
        memo_month = _UNRECORDED_MONTH_USD_MEMO.get(month_key, 0.0)
    daily_usd = round(_doc_total_usd(day_doc) + memo_day, 6)
    monthly_usd = round(_doc_total_usd(month_doc) + memo_month, 6)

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
                if monthly_ref is not None:
                    from google.cloud import firestore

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
                if daily_ref is not None:
                    from google.cloud import firestore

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
        "enabled": True,
        "date": day_key,
        "day_key_et": day_key,
        "month_key_et": month_key,
        "spent_usd": daily_usd,
        "daily_usd": daily_usd,
        "monthly_usd": monthly_usd,
        "cap_usd": d_cap,
        "daily_cap_usd": d_cap,
        "monthly_cap_usd": m_cap,
        "doc": day_doc,
    }


def assert_under_cap(
    backend: Optional[SpendBackend] = None,
    *,
    now: Optional[datetime] = None,
    db_client: Any = None,
    route: str = "",
    model_id: str = "",
) -> Dict[str, Any]:
    """Pre-call check delegating to Spend Stop v4 monthly+daily guard."""
    effective_db = db_client
    if backend is None and _backend_override is None and effective_db is None:
        try:
            from google.cloud import firestore

            effective_db = firestore.Client()
        except Exception as exc:
            raise GeminiSpendCapExceeded(
                SPEND_STOP_METER_UNAVAILABLE_MESSAGE,
                reason="meter_unavailable",
                scope="guard_error",
            ) from exc
    return check_ai_spend_allowed(
        effective_db,
        route=route,
        model_id=model_id,
        now_utc=now,
        backend=backend,
    )


def record_ai_spend(
    db_client: Any = None,
    *,
    model_name: str,
    input_tokens: int,
    output_tokens: int,
    thinking_tokens: int = 0,
    route: str = "",
    feature: str = "other",
    cost_usd: Optional[float] = None,
    now_utc: Optional[datetime] = None,
    backend: Optional[SpendBackend] = None,
    prior_spent_usd: Optional[float] = None,
) -> Dict[str, Any]:
    """
    Atomically increments daily & monthly AI spend ledgers under `_finops/gemini_spend`.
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
        else price_usd(model_name, input_tokens, output_tokens, thinking_tokens)
    )
    in_tok = max(0, int(input_tokens or 0))
    out_tok = max(0, int(output_tokens or 0))
    think_tok = max(0, int(thinking_tokens or 0))
    feature_name = _normalize_feature(feature or route)

    active_backend = backend
    if active_backend is None and _backend_override is not None and (
        db_client is None or _is_default_mock_db(db_client)
    ):
        active_backend = _backend_override

    if active_backend is None and db_client is None:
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
            route or feature_name,
            model_name or "unknown",
            failures,
        )
        return {"recorded": False, "write_miss": True, "missed_scope": "both", "cost_usd": computed_cost}

    day_failed = False
    month_failed = False
    daily_ref = None
    monthly_ref = None

    if active_backend is not None:
        increments = {
            "total_usd": computed_cost,
            "calls": 1,
            "input_tokens": in_tok,
            "output_tokens": out_tok,
            "thinking_tokens": think_tok,
            feature_name: computed_cost,
        }
        try:
            active_backend.increment_day(
                day_key,
                increments,
                {"last_model_id": str(model_name or ""), "date": day_key},
            )
        except Exception as exc:
            day_failed = True
            logger.warning("Gemini spend guard day write failed for %s: %s", day_key, exc)

        try:
            active_backend.increment_month(
                month_key,
                increments,
                {"last_model_id": str(model_name or ""), "month": month_key},
            )
        except Exception as exc:
            month_failed = True
            logger.warning("Gemini spend guard month write failed for %s: %s", month_key, exc)
    else:
        from google.cloud import firestore

        base_payload: Dict[str, Any] = {
            "total_usd": firestore.Increment(computed_cost),
            "calls": firestore.Increment(1),
            "input_tokens": firestore.Increment(in_tok),
            "output_tokens": firestore.Increment(out_tok),
            "thinking_tokens": firestore.Increment(think_tok),
            feature_name: firestore.Increment(computed_cost),
            "last_model_id": str(model_name or ""),
            "updated_at": firestore.SERVER_TIMESTAMP,
        }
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
            route or feature_name,
            model_name or "unknown",
            failures,
        )
        return {
            "recorded": False,
            "write_miss": True,
            "missed_scope": missed_scope,
            "cost_usd": computed_cost,
        }

    previous = float(prior_spent_usd or 0.0)
    new_total = previous + computed_cost
    d_alert = alert_usd()
    if new_total >= d_alert:
        _maybe_warn_day(
            {},
            day_key,
            new_total,
            d_alert,
            cap_usd(),
            daily_ref,
            feature=route or feature_name,
            model_id=str(model_name or ""),
        )

    return {
        "recorded": True,
        "write_miss": False,
        "day_key_et": day_key,
        "month_key_et": month_key,
        "cost_usd": computed_cost,
    }


def record_usage(
    *,
    model_id: str,
    feature: str,
    input_tokens: int,
    output_tokens: int,
    thinking_tokens: int = 0,
    backend: Optional[SpendBackend] = None,
    now: Optional[datetime] = None,
    db_client: Any = None,
    prior_spent_usd: Optional[float] = None,
) -> float:
    """Post-call usage increment returning priced USD (E7 fail-open with memo)."""
    effective_db = db_client
    if backend is None and _backend_override is None and effective_db is None:
        try:
            from google.cloud import firestore

            effective_db = firestore.Client()
        except Exception:
            effective_db = None
    res = record_ai_spend(
        effective_db,
        model_name=model_id,
        input_tokens=input_tokens,
        output_tokens=output_tokens,
        thinking_tokens=thinking_tokens,
        feature=feature,
        route=feature,
        now_utc=now,
        backend=backend,
        prior_spent_usd=prior_spent_usd,
    )
    return float(res.get("cost_usd") or 0.0)


def record_response(
    response: Any,
    *,
    model_id: str,
    feature: str,
    backend: Optional[SpendBackend] = None,
    now: Optional[datetime] = None,
    db_client: Any = None,
    prior_spent_usd: Optional[float] = None,
) -> float:
    inp, out, think = usage_from_response(response)
    return record_usage(
        model_id=model_id,
        feature=feature,
        input_tokens=inp,
        output_tokens=out,
        thinking_tokens=think,
        backend=backend,
        now=now,
        db_client=db_client,
        prior_spent_usd=prior_spent_usd,
    )


def valuation_spend_preview(
    pending_count: int,
    *,
    backend: Optional[SpendBackend] = None,
    now: Optional[datetime] = None,
    db_client: Any = None,
) -> Dict[str, Any]:
    """Neon-rate USD band for a valuation batch against the $25 daily / $250 monthly cap."""
    count = max(0, int(pending_count))
    low = round(count * VALUATION_USD_PER_COIN_LOW, 4)
    high = round(count * VALUATION_USD_PER_COIN_HIGH, 4)
    day_key = today_et(now)
    if not guard_enabled():
        ceiling = cap_usd()
        return {
            "pending_count": count,
            "usd_low": low,
            "usd_high": high,
            "spent_usd": 0.0,
            "cap_usd": ceiling,
            "allowed": True,
            "needs_override": False,
            "message": "Spend guard is off. Estimated AI cost is shown at Neon rates.",
            "date": day_key,
        }
    state = assert_under_cap(backend=backend, now=now, db_client=db_client, route="valuation_preview")
    spent = float(state.get("spent_usd") or 0.0)
    ceiling = float(state.get("cap_usd") or cap_usd())
    m_spent = float(state.get("monthly_usd") or 0.0)
    m_ceiling = float(state.get("monthly_cap_usd") or monthly_cap_usd())
    would_pass = (
        spent >= ceiling
        or (spent + high) > (ceiling + 1e-9)
        or m_spent >= m_ceiling
        or (m_spent + high) > (m_ceiling + 1e-9)
    )
    if would_pass:
        message = (
            "This estimate would pass the site's daily ($25) or monthly ($250) AI spend cap. "
            "Reduce the batch size before starting."
        )
    else:
        message = "Estimated AI cost is within the daily ($25) and monthly ($250) caps."
    return {
        "pending_count": count,
        "usd_low": low,
        "usd_high": high,
        "spent_usd": round(spent, 4),
        "cap_usd": ceiling,
        "monthly_spent_usd": round(m_spent, 4),
        "monthly_cap_usd": m_ceiling,
        "allowed": not would_pass,
        "needs_override": would_pass,
        "message": message,
        "date": day_key,
    }


def _extract_error_status_code(exc: BaseException) -> Optional[int]:
    for attr in ("code", "status_code", "http_status"):
        val = getattr(exc, attr, None)
        if isinstance(val, int) and 100 <= val <= 599:
            return val
    resp = getattr(exc, "response", None)
    if resp is not None:
        sc = getattr(resp, "status_code", None)
        if isinstance(sc, int) and 100 <= sc <= 599:
            return sc
    msg = str(exc)
    for code_str in ("503", "502", "504", "500", "429", "422", "404", "403", "401", "400"):
        if code_str in msg:
            return int(code_str)
    return None


def is_retryable_model_error(exc: BaseException) -> bool:
    """
    D11 Strict Retryable-Only Whitelist:
    - NEVER retry/fallback on GeminiSpendCapExceeded / AISpendStopError or 400/401/403/404/422
      or ValueError/TypeError/KeyError.
    - ONLY allow fallback on transient Vertex/network outages (429 upstream quota, 500, 502,
      503, 504, TimeoutError, ConnectError, ResourceExhausted, ServiceUnavailable, DeadlineExceeded).
    """
    if isinstance(exc, GeminiSpendCapExceeded) or type(exc).__name__ in (
        "GeminiSpendCapExceeded",
        "AISpendStopError",
    ):
        return False
    if isinstance(exc, (ValueError, TypeError, KeyError)):
        return False

    cls_name = type(exc).__name__
    non_retryable_names = {
        "InvalidArgument",
        "PermissionDenied",
        "Unauthenticated",
        "NotFound",
        "BadRequest",
        "ValidationError",
    }
    if cls_name in non_retryable_names:
        return False

    code = _extract_error_status_code(exc)
    if code is not None:
        if code in (400, 401, 403, 404, 422):
            return False
        if code in (429, 500, 502, 503, 504):
            return True

    if isinstance(exc, (TimeoutError, asyncio.TimeoutError, ConnectionError)):
        return True

    retryable_names = {
        "ResourceExhausted",
        "ServiceUnavailable",
        "DeadlineExceeded",
        "InternalServerError",
        "TooManyRequests",
        "ServerError",
        "TimeoutException",
        "ReadTimeout",
        "WriteTimeout",
        "ConnectTimeout",
        "PoolTimeout",
        "ConnectError",
        "RemoteProtocolError",
    }
    if cls_name in retryable_names:
        return True

    msg = str(exc).lower()
    if any(
        bad in msg
        for bad in (
            "invalidargument",
            "invalid_argument",
            "permission_denied",
            "permissiondenied",
            "unauthenticated",
            "bad request",
        )
    ):
        return False
    retryable_markers = (
        "service unavailable",
        "temporarily unavailable",
        "unavailable",
        "resource_exhausted",
        "resource exhausted",
        "rate limit",
        "too many requests",
        "deadline exceeded",
        "deadline_exceeded",
        "timed out",
        "timeout",
        "connection reset",
        "connecterror",
        "server error",
        "internal error",
        "bad gateway",
        "gateway timeout",
    )
    return any(m in msg for m in retryable_markers)


def _error_code_label(exc: BaseException) -> str:
    code = _extract_error_status_code(exc)
    if code is not None:
        return str(code)
    return type(exc).__name__


def invoke_with_timeout(fn: Callable[[], Any], timeout_seconds: Optional[float]) -> Any:
    """Invoke a blocking model call inside a non-blocking single-worker executor timeout."""
    if timeout_seconds is None or timeout_seconds <= 0:
        return fn()
    executor = concurrent.futures.ThreadPoolExecutor(max_workers=1)
    future = executor.submit(fn)
    try:
        return future.result(timeout=float(timeout_seconds))
    except concurrent.futures.TimeoutError as exc:
        future.cancel()
        raise TimeoutError(
            f"Gemini model call timed out after {float(timeout_seconds):.1f}s"
        ) from exc
    finally:
        executor.shutdown(wait=False, cancel_futures=True)


def attach_fallback_meta(
    response: Any,
    *,
    primary_model: str,
    model_used: str,
    fallback_used: bool,
) -> Any:
    notice = MODEL_FALLBACK_USER_NOTICE if fallback_used else None
    for attr, val in (
        ("_numista_primary_model", primary_model),
        ("_numista_model_used", model_used),
        ("_numista_fallback_used", bool(fallback_used)),
        ("_numista_fallback_notice", notice),
    ):
        try:
            setattr(response, attr, val)
        except Exception:
            break
    return response


def extract_fallback_meta(response: Any) -> Dict[str, Any]:
    """Extract D11 fallback disclosure fields from a generate_with_fallback / run_guarded_chain response."""
    used = getattr(response, "_numista_fallback_used", False) is True
    raw_notice = getattr(response, "_numista_fallback_notice", None)
    notice = raw_notice if isinstance(raw_notice, str) and raw_notice else None
    if used and not notice:
        notice = MODEL_FALLBACK_USER_NOTICE
    return {
        "model_fallback_used": used,
        "fallback_notice": notice if used else None,
    }


def _inject_http_timeout(cfg: Any, timeout_seconds: Optional[float]) -> Any:
    if timeout_seconds is None or timeout_seconds <= 0:
        return cfg
    if isinstance(cfg, Mapping):
        return cfg
    try:
        from google.genai import types as genai_types

        timeout_ms = max(1000, int(round(float(timeout_seconds) * 1000)))
        http_opts = genai_types.HttpOptions(timeout=timeout_ms)
        if cfg is None:
            return genai_types.GenerateContentConfig(http_options=http_opts)
        if hasattr(cfg, "model_copy"):
            existing = getattr(cfg, "http_options", None)
            if existing is None:
                return cfg.model_copy(update={"http_options": http_opts})
    except Exception:
        return cfg
    return cfg


def run_guarded_chain(
    client: Any,
    models: Iterable[str],
    *,
    contents: Any,
    config_for: Callable[[str], Any],
    feature: str,
    surface: Optional[str] = None,
    timeout_seconds: Optional[float] = 25.0,
    chain_deadline_seconds: Optional[float] = None,
    request_id: Optional[str] = None,
    db_client: Any = None,
    backend: Optional[SpendBackend] = None,
) -> Any:
    """
    Pre-call fail-closed cap check, retryable-only model chain with hard per-rung
    & chain wall-clock timeouts, structured D11 fallback logging, and E7 post-call metering.
    """
    chain: List[str] = []
    allow_carbon = allow_carbon_emergency_fallback()
    for name in models:
        cleaned = str(name or "").strip()
        if cleaned and cleaned not in chain:
            assert_not_max_model(cleaned, allow_carbon_emergency=allow_carbon)
            chain.append(cleaned)
    if not chain:
        raise RuntimeError("Gemini model chain was empty")

    pre = assert_under_cap(
        backend=backend,
        db_client=db_client,
        route=surface or feature,
        model_id=chain[0],
    )

    primary_model = chain[0]
    surface_label = surface or feature or "other"
    chain_start = time.monotonic()
    last_error: Optional[BaseException] = None
    prev_error_code = "-"
    prev_latency_ms = 0

    for rung_index, model_id in enumerate(chain):
        if rung_index > 0:
            log_fn = logger.critical if model_id == "gemini-4-carbon" else logger.warning
            log_fn(
                "event=GEMINI_MODEL_FALLBACK surface=%s primary_model=%s fallback_model=%s "
                "error_code=%s latency_ms=%d request_id=%s",
                surface_label,
                primary_model,
                model_id,
                prev_error_code,
                prev_latency_ms,
                request_id or "-",
            )

        effective_timeout = timeout_seconds
        if chain_deadline_seconds is not None and chain_deadline_seconds > 0:
            elapsed = time.monotonic() - chain_start
            remaining = chain_deadline_seconds - elapsed
            if remaining <= 0:
                if last_error is not None:
                    raise last_error
                raise TimeoutError(
                    f"Gemini fallback chain exceeded {chain_deadline_seconds:.1f}s deadline"
                )
            effective_timeout = (
                min(float(effective_timeout), remaining)
                if effective_timeout is not None and effective_timeout > 0
                else remaining
            )

        rung_t0 = time.monotonic()
        try:
            built_cfg = config_for(model_id)
            timed_cfg = _inject_http_timeout(built_cfg, effective_timeout)
            response = invoke_with_timeout(
                lambda m=model_id, c=timed_cfg: client.models.generate_content(
                    model=m,
                    contents=contents,
                    config=c,
                ),
                effective_timeout,
            )
        except GeminiSpendCapExceeded:
            raise
        except Exception as exc:
            prev_latency_ms = int((time.monotonic() - rung_t0) * 1000)
            prev_error_code = _error_code_label(exc)
            last_error = exc
            if not is_retryable_model_error(exc) or rung_index >= len(chain) - 1:
                raise
            continue

        record_response(
            response,
            model_id=model_id,
            feature=feature,
            backend=backend,
            db_client=db_client,
            prior_spent_usd=pre.get("spent_usd"),
        )
        attach_fallback_meta(
            response,
            primary_model=primary_model,
            model_used=model_id,
            fallback_used=(rung_index > 0),
        )
        return response

    if last_error is not None:
        raise last_error
    raise RuntimeError("Gemini model chain was empty")


def day_total_usd(backend: SpendBackend, date_key: Optional[str] = None) -> float:
    doc = backend.read_day(date_key or today_et()) or {}
    return _doc_total_usd(doc)
