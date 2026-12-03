"""Project-level Gemini USD spend guard.

Daily aggregate path: ``_finops/gemini_spend/days/{YYYY-MM-DD}`` (UTC).
The document stores counts, feature, model id, and USD only.
Prompts, coin names, and user emails are never written.

Pre-call: fail closed with HTTP 429 when today's spend is at or above the
effective cap, or when the Firestore read fails while the guard is enabled.
Post-call: atomic ``firestore.Increment`` of the priced USD.

A founder override expires at UTC midnight. It is honored only when a
Firestore day flag (``override_usd`` + ``override_date == today_utc``) or the
env pair ``GEMINI_SPEND_GUARD_OVERRIDE_USD`` + ``GEMINI_SPEND_GUARD_OVERRIDE_DATE``
matches today. The override raises the daily ceiling (max 100) and never
lowers the configured cap.
"""

from __future__ import annotations

import logging
import os
from datetime import datetime, timezone
from typing import Any, Dict, Mapping, MutableMapping, Optional

logger = logging.getLogger("numista_backend.gemini_spend_guard")

FEATURES = ("pro", "vision", "chat", "valuation", "catalog", "other")

# List price per 1M tokens. Output price includes thinking tokens.
# Text rates are the plan table. Image text/thinking rates and the embedding
# text-input rate are the published paid-tier list prices (image-output tokens
# are higher; this meter prices reported output+thinking at the text rate
# unless a caller passes image output tokens separately).
_RATE_PER_MILLION = {
    "gemini-4-neon": (3.00, 15.00),
    "gemini-4-hydrogen": (1.50, 7.50),
    "gemini-4-" + "argon": (4.00, 20.00),
    "gemini-4-carbon": (4.00, 20.00),
    "gemini-3.5-flash-lite": (0.30, 2.50),
    "gemini-3.1-flash-image": (0.50, 3.00),
    "gemini-3-pro-image": (2.00, 12.00),
    "gemini-embedding-2": (0.20, 0.00),
}
_UNKNOWN_RATE = (4.00, 20.00)

ALERT_USD_DEFAULT = 40.0
CAP_USD_DEFAULT = 50.0
OVERRIDE_USD_MAX = 100.0

# Neon list-price planning band per text-valuation coin at thinking low.
VALUATION_USD_PER_COIN_LOW = 0.007
VALUATION_USD_PER_COIN_HIGH = 0.019

_backend_override: Optional["SpendBackend"] = None


class GeminiSpendCapExceeded(Exception):
    """Fail-closed spend guard. FastAPI/Flask handlers map this to HTTP 429."""

    def __init__(self, detail: str = "daily AI spend cap") -> None:
        super().__init__(detail)
        self.status_code = 429
        self.detail = detail


class SpendBackend:
    def read_day(self, date_key: str) -> Dict[str, Any]:
        raise NotImplementedError

    def increment_day(
        self,
        date_key: str,
        increments: Mapping[str, float],
        sets: Mapping[str, Any],
    ) -> Dict[str, Any]:
        raise NotImplementedError


class MemorySpendBackend(SpendBackend):
    """In-process meter for unit tests. Not used in production."""

    def __init__(self) -> None:
        self.days: Dict[str, Dict[str, Any]] = {}
        self.fail_read = False
        self.fail_write = False

    def read_day(self, date_key: str) -> Dict[str, Any]:
        if self.fail_read:
            raise RuntimeError("firestore read failed")
        return dict(self.days.get(date_key) or {})

    def increment_day(
        self,
        date_key: str,
        increments: Mapping[str, float],
        sets: Mapping[str, Any],
    ) -> Dict[str, Any]:
        if self.fail_write:
            raise RuntimeError("firestore write failed")
        doc = self.days.setdefault(date_key, {})
        for key, value in increments.items():
            doc[key] = float(doc.get(key) or 0) + float(value)
        for key, value in sets.items():
            doc[key] = value
        return dict(doc)


class FirestoreSpendBackend(SpendBackend):
    """``_finops/gemini_spend/days/{YYYY-MM-DD}`` with atomic increments."""

    def __init__(self, client: Any) -> None:
        self._client = client

    def _ref(self, date_key: str) -> Any:
        return (
            self._client.collection("_finops")
            .document("gemini_spend")
            .collection("days")
            .document(date_key)
        )

    def read_day(self, date_key: str) -> Dict[str, Any]:
        snap = self._ref(date_key).get()
        if not getattr(snap, "exists", False):
            return {}
        data = snap.to_dict() or {}
        if not isinstance(data, dict):
            raise RuntimeError("spend meter document was not a map")
        return data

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
        self._ref(date_key).set(payload, merge=True)
        return {}


def use_backend(backend: Optional[SpendBackend]) -> Optional[SpendBackend]:
    global _backend_override
    previous = _backend_override
    _backend_override = backend
    return previous


def reset_backend(previous: Optional[SpendBackend]) -> None:
    global _backend_override
    _backend_override = previous


def guard_enabled() -> bool:
    raw = os.getenv("GEMINI_SPEND_GUARD_ENABLED", "true").strip().lower()
    return raw not in {"0", "false", "no", "off"}


def today_utc(now: Optional[datetime] = None) -> str:
    moment = now or datetime.now(timezone.utc)
    if moment.tzinfo is None:
        moment = moment.replace(tzinfo=timezone.utc)
    return moment.astimezone(timezone.utc).date().isoformat()


def _env_float(name: str, default: float) -> float:
    raw = os.getenv(name)
    if raw is None or str(raw).strip() == "":
        return default
    return float(raw)


def alert_usd() -> float:
    return _env_float("GEMINI_SPEND_ALERT_USD", ALERT_USD_DEFAULT)


def cap_usd() -> float:
    return _env_float("GEMINI_SPEND_CAP_USD", CAP_USD_DEFAULT)


def _parse_override_amount(raw: Any) -> Optional[float]:
    if raw is None or raw == "":
        return None
    try:
        value = float(raw)
    except (TypeError, ValueError):
        return None
    if value <= 0:
        return None
    return min(value, OVERRIDE_USD_MAX)


def env_override_usd(date_key: str) -> Optional[float]:
    """Env override counts only when its date is today UTC."""
    amount = _parse_override_amount(os.getenv("GEMINI_SPEND_GUARD_OVERRIDE_USD"))
    bound = os.getenv("GEMINI_SPEND_GUARD_OVERRIDE_DATE", "").strip()
    if amount is None or bound != date_key:
        return None
    return amount


def doc_override_usd(doc: Mapping[str, Any], date_key: str) -> Optional[float]:
    if str(doc.get("override_date") or "").strip() != date_key:
        return None
    return _parse_override_amount(doc.get("override_usd"))


def effective_cap_usd(doc: Optional[Mapping[str, Any]], date_key: str) -> float:
    base = cap_usd()
    overrides = [
        value
        for value in (
            env_override_usd(date_key),
            doc_override_usd(doc or {}, date_key),
        )
        if value is not None
    ]
    if not overrides:
        return base
    return min(OVERRIDE_USD_MAX, max([base, *overrides]))


def price_usd(
    model_id: str,
    input_tokens: int,
    output_tokens: int,
    thinking_tokens: int = 0,
) -> float:
    key = str(model_id or "").strip().lower()
    input_rate, output_rate = _RATE_PER_MILLION.get(key, _UNKNOWN_RATE)
    billed_out = max(0, int(output_tokens)) + max(0, int(thinking_tokens))
    usd = (max(0, int(input_tokens)) * input_rate + billed_out * output_rate) / 1_000_000
    return round(usd, 6)


def parse_usage(usage: Any) -> tuple:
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


def usage_from_response(response: Any) -> tuple:
    usage = None
    if response is not None:
        usage = getattr(response, "usage_metadata", None)
        if usage is None and isinstance(response, Mapping):
            usage = response.get("usage_metadata") or response.get("usageMetadata")
    return parse_usage(usage)


def resolve_backend(db_client: Any = None) -> SpendBackend:
    if _backend_override is not None:
        return _backend_override
    client = db_client
    if client is None:
        from google.cloud import firestore

        client = firestore.Client()
    return FirestoreSpendBackend(client)


def _normalize_feature(feature: str) -> str:
    name = str(feature or "other").strip().lower()
    return name if name in FEATURES else "other"


def assert_under_cap(
    backend: Optional[SpendBackend] = None,
    *,
    now: Optional[datetime] = None,
    db_client: Any = None,
) -> Dict[str, Any]:
    """Read today's meter. Raise HTTP-429 class error on cap or read failure."""
    if not guard_enabled():
        return {"enabled": False, "spent_usd": 0.0, "cap_usd": cap_usd()}
    meter = backend or resolve_backend(db_client)
    date_key = today_utc(now)
    try:
        doc = meter.read_day(date_key) or {}
    except GeminiSpendCapExceeded:
        raise
    except Exception as exc:
        raise GeminiSpendCapExceeded("daily AI spend cap") from exc
    spent = float(doc.get("total_usd") or 0)
    ceiling = effective_cap_usd(doc, date_key)
    if spent >= ceiling:
        raise GeminiSpendCapExceeded("daily AI spend cap")
    return {
        "enabled": True,
        "date": date_key,
        "spent_usd": spent,
        "cap_usd": ceiling,
        "doc": doc,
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
    """Atomic post-call increment. Write failure fails closed."""
    if not guard_enabled():
        return 0.0
    meter = backend or resolve_backend(db_client)
    date_key = today_utc(now)
    usd = price_usd(model_id, input_tokens, output_tokens, thinking_tokens)
    feature_name = _normalize_feature(feature)
    increments = {
        "total_usd": usd,
        "calls": 1,
        "input_tokens": int(input_tokens),
        "output_tokens": int(output_tokens),
        "thinking_tokens": int(thinking_tokens),
        feature_name: usd,
    }
    sets = {"last_model_id": str(model_id or ""), "date": date_key}
    try:
        meter.increment_day(date_key, increments, sets)
    except GeminiSpendCapExceeded:
        raise
    except Exception as exc:
        raise GeminiSpendCapExceeded("daily AI spend cap") from exc

    previous = float(prior_spent_usd or 0)
    total = previous + usd
    threshold = alert_usd()
    if total >= threshold and previous < threshold:
        logger.critical(
            "event=GEMINI_SPEND_GUARD_ALERT date=%s total_cost_usd=%.4f threshold=%.2f feature=%s model_id=%s",
            date_key,
            total,
            threshold,
            feature_name,
            str(model_id or ""),
        )
    return usd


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
    """Neon-rate USD band for a valuation batch. Refuse when the high end would pass the cap."""
    count = max(0, int(pending_count))
    low = round(count * VALUATION_USD_PER_COIN_LOW, 4)
    high = round(count * VALUATION_USD_PER_COIN_HIGH, 4)
    date_key = today_utc(now)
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
        }
    meter = backend or resolve_backend(db_client)
    try:
        doc = meter.read_day(date_key) or {}
    except GeminiSpendCapExceeded:
        raise
    except Exception as exc:
        raise GeminiSpendCapExceeded("daily AI spend cap") from exc
    spent = float(doc.get("total_usd") or 0)
    ceiling = effective_cap_usd(doc, date_key)
    would_pass = spent >= ceiling or (spent + high) > (ceiling + 1e-9)
    if would_pass:
        message = (
            "This estimate would pass the daily AI spend cap. "
            "A founder override is required before this run can start."
        )
    else:
        message = "Estimated AI cost is within the daily cap."
    return {
        "pending_count": count,
        "usd_low": low,
        "usd_high": high,
        "spent_usd": round(spent, 4),
        "cap_usd": ceiling,
        "allowed": not would_pass,
        "needs_override": would_pass,
        "message": message,
        "date": date_key,
    }


def run_guarded_chain(
    client,
    models,
    *,
    contents,
    config_for,
    feature: str,
    db_client: Any = None,
    backend: Optional[SpendBackend] = None,
):
    """Pre-call fail-closed cap check, model chain, then atomic post-call increment.

    ``GeminiSpendCapExceeded`` is not a model failure and is never swallowed.
    ``config_for(model_id)`` builds the generate config for that rung.
    """
    pre = assert_under_cap(backend=backend, db_client=db_client)
    chain = []
    for name in models:
        cleaned = str(name or "").strip()
        if cleaned and cleaned not in chain:
            chain.append(cleaned)
    last_error = None
    for model_id in chain:
        try:
            response = client.models.generate_content(
                model=model_id,
                contents=contents,
                config=config_for(model_id),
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
            backend=backend,
            db_client=db_client,
            prior_spent_usd=pre.get("spent_usd"),
        )
        return response
    if last_error is not None:
        raise last_error
    raise RuntimeError("Gemini model chain was empty")


def day_total_usd(backend: SpendBackend, date_key: Optional[str] = None) -> float:
    doc = backend.read_day(date_key or today_utc()) or {}
    return float(doc.get("total_usd") or 0)
