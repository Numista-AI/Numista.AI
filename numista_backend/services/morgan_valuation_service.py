"""
services/morgan_valuation_service.py
------------------------------------
Shared grounded valuation pipeline for Ask Morgan (both signed-in & signed-out E1 preview,
typed copilot & photo identification).

Enforces:
- V1: Value FIRST (range, assumed grade, source, as-of date, melt), "Add to collection" AFTER.
- V2: Slab label details (PCGS/NGC/CAC/CACG, grade, designation e.g. First Day of Delivery).
- V3 / E2: Raw coins without stated condition ask condition FIRST + show live silver/gold melt NOW;
  reverse-only coins ask for obverse photo without inventing a year or collector value.
- V4 / V5: Zero LLM-invented dollar figures; precious-metal melt always computed & labeled.
- V6: Gemini Neon primary with logged/disclosed Hydrogen fallback (D11) + real Firestore Spend Stop.
- GEM Advisory #1: Explicit disclosure ("Estimated ±10% band around guide retail") when derived
  from a single-point guide retail row.
"""

from __future__ import annotations

import concurrent.futures
import logging
import re
from typing import Any, Dict, List, Literal, Optional, Tuple

from pydantic import BaseModel, Field, model_validator

from config import GEMINI_HYDROGEN_MODEL, GEMINI_NEON_MODEL, gemini4_thinking_config
from routes.valuation_routes import (
    SpotPricesUnavailableError,
    get_live_spot_prices_with_meta,
)
from services.gemini_spend_guard import (
    AISpendStopError,
    check_ai_spend_allowed,
    is_retryable_model_error,
    record_ai_spend,
)
from services.greysheet_service import GreysheetService, parse_sheldon_grade

logger = logging.getLogger("numista_backend.morgan_valuation_service")

CONDITION_OPTIONS: List[str] = [
    "Worn / Circulated",
    "Light Wear (AU)",
    "Shiny / Uncirculated",
    "Not sure — give rough range",
]

NEON_HYDROGEN_FALLBACK_DISCLOSURE = (
    "Our primary coin-reading assistant was briefly busy, so I used a backup helper "
    "for this answer. You can tap Refresh anytime for a second look."
)

PRICE_GUIDE_SOURCE_LABEL = "Numista Market Price Guide (Retail)"

_DOLLAR_AMOUNT_RE = re.compile(r"\$\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?)")


class CollectorValueBlock(BaseModel):
    low_usd: float
    high_usd: float
    assumed_grade: str
    grade_match_type: Literal[
        "exact_slab", "exact_grade", "raw_grade_band", "cac_base_with_note"
    ]
    range_basis: Literal[
        "published_grade_band", "adjacent_grade_rows", "estimated_band_from_single_point"
    ]
    range_disclosure: Optional[str] = None
    source_label: str = PRICE_GUIDE_SOURCE_LABEL
    as_of_utc: str
    designation_note: Optional[str] = None


class MeltValueBlock(BaseModel):
    amount_usd: float
    metal: Literal["Silver", "Gold", "Platinum", "Palladium"]
    troy_oz: float
    spot_price_usd: float
    spot_as_of_utc: str
    is_stale_cache: bool = False
    source_label: str


class ValueAnswerPayload(BaseModel):
    status: Literal[
        "valued",
        "melt_only",
        "unconfirmed",
        "needs_info",
        "needs_condition",
        "cap_reached",
        "spend_stopped",
    ]
    coin_label: str
    slab_details: Optional[Dict[str, Any]] = None
    collector_value: Optional[CollectorValueBlock] = None
    melt_value: Optional[MeltValueBlock] = None
    unconfirmed: bool = False
    price_service_note: Optional[str] = None
    spot_unavailable_note: Optional[str] = None
    follow_up_question: Optional[str] = None
    condition_options: List[str] = Field(default_factory=list)
    model_fallback_disclosure: Optional[str] = None
    can_add_to_collection: bool = True
    is_signed_out_preview: bool = False
    remaining_anonymous_previews: Optional[int] = None
    coin_context: Dict[str, Any] = Field(default_factory=dict)


class CoinValueQuery(BaseModel):
    year: str = ""
    denomination: str = ""
    mint_mark: str = ""
    program_series: str = ""
    theme_subject: str = ""
    grade: str = ""
    grading_service: str = ""
    has_cac: bool = False
    designation: str = ""
    cert_number: str = ""
    is_slabbed: bool = False
    condition: str = ""
    metal_content: str = ""
    is_silver: bool = False
    is_gold: bool = False
    side_visible: Literal["obverse", "reverse", "both", "unknown"] = "unknown"
    user_message: str = ""
    uses_prior_coin_context: bool = False

    @model_validator(mode="before")
    @classmethod
    def _normalize_gemini_payload(cls, data: Any) -> Any:
        """Coerce raw Gemini JSON scalars (e.g. int year=2025) and nulls into field defaults."""
        if not isinstance(data, dict):
            return data
        out = dict(data)
        str_fields = (
            "year",
            "denomination",
            "mint_mark",
            "program_series",
            "theme_subject",
            "grade",
            "grading_service",
            "designation",
            "cert_number",
            "condition",
            "metal_content",
            "user_message",
        )
        bool_fields = (
            "has_cac",
            "is_slabbed",
            "is_silver",
            "is_gold",
            "uses_prior_coin_context",
        )
        for field in str_fields:
            if field in out:
                v = out[field]
                if v is None or isinstance(v, bool):
                    out[field] = ""
                elif isinstance(v, float) and v.is_integer():
                    out[field] = str(int(v))
                elif isinstance(v, (int, float)):
                    out[field] = str(v)
                elif isinstance(v, str):
                    s = v.strip()
                    out[field] = "" if s.lower() in {"none", "null", "n/a"} else s
                else:
                    out[field] = str(v).strip()
        for field in bool_fields:
            if field in out:
                v = out[field]
                if v is None:
                    out[field] = False
                elif isinstance(v, bool):
                    out[field] = v
                elif isinstance(v, (int, float)):
                    out[field] = bool(v)
                elif isinstance(v, str):
                    out[field] = v.strip().lower() in {"true", "1", "yes"}
                else:
                    out[field] = bool(v)
        if "side_visible" in out:
            sv = str(out["side_visible"] or "").strip().lower()
            out["side_visible"] = sv if sv in ("obverse", "reverse", "both", "unknown") else "unknown"
        return out


def infer_precious_metal_spec(
    metal_content: str,
    denomination: str,
    series: str = "",
    year: str = "",
    *,
    is_silver: bool = False,
    is_gold: bool = False,
) -> Optional[Tuple[Literal["Silver", "Gold", "Platinum", "Palladium"], float]]:
    """
    Returns (metal, pure_troy_oz) for US/bullion precious-metal coins, or None if base/clad.
    Consolidates the standard weights previously duplicated in main.py.
    """
    mc = str(metal_content or "").strip().lower()
    denom = str(denomination or "").strip().lower()
    ser = str(series or "").strip().lower()
    yr_match = re.search(r"\b(1[789]\d{2}|20\d{2})\b", str(year or ""))
    yr_int = int(yr_match.group(1)) if yr_match else None

    if "copper" in mc and "silver" not in mc and "gold" not in mc and not is_silver and not is_gold:
        return None
    if "clad" in mc and "40%" not in mc and "silver" not in mc and not is_silver:
        return None

    # American Silver Eagle: 1.0000 oz Ag
    if "silver eagle" in ser or "silver eagle" in denom or (
        "eagle" in ser and ("silver" in mc or is_silver) and "dollar" in denom
    ):
        return ("Silver", 1.0)
    if "silver (99" in mc or "99.9%" in mc or ".999 silver" in mc or "999 silver" in mc:
        return ("Silver", 1.0)

    # 90% Silver US coinage
    is_90_silver = (
        "90% silver" in mc
        or ("morgan" in ser and ("dollar" in denom or not denom))
        or ("peace" in ser and ("dollar" in denom or not denom))
        or ("franklin" in ser)
        or ("walking liberty" in ser)
        or ("mercury" in ser)
        or ("barber" in ser)
        or (
            (is_silver or "silver" in mc)
            and yr_int is not None
            and yr_int <= 1964
            and any(k in denom for k in ("dime", "quarter", "half", "dollar", "10c", "25c", "50c", "$1"))
        )
    )
    if is_90_silver:
        if "dime" in denom or "10c" in denom:
            return ("Silver", 0.07234)
        if "quarter" in denom or "25c" in denom:
            return ("Silver", 0.18084)
        if "half" in denom or "50c" in denom:
            return ("Silver", 0.36169)
        if "dollar" in denom or "$1" in denom or "1$" in denom or "morgan" in ser or "peace" in ser:
            return ("Silver", 0.77344)

    # 40% Silver Kennedy half (1965-1970)
    if "40% silver" in mc or (
        ("half" in denom or "50c" in denom)
        and yr_int is not None
        and 1965 <= yr_int <= 1970
        and ("silver" in mc or "kennedy" in ser or is_silver)
    ):
        if "half" in denom or "50c" in denom:
            return ("Silver", 0.14792)

    # 35% Silver War Nickel (1942-1945)
    if "35% silver" in mc:
        if "nickel" in denom or "5c" in denom or "five cents" in denom:
            return ("Silver", 0.05626)

    # Pre-1933 90% Gold US coins
    if "90% gold" in mc or (
        ("gold" in mc or is_gold)
        and yr_int is not None
        and yr_int <= 1933
        and any(k in denom or k in ser for k in ("eagle", "dollar"))
    ):
        face = 0.0
        combined = f"{denom} {ser}"
        if "double eagle" in combined or "twenty" in combined or "$20" in combined:
            face = 20.0
        elif "half eagle" in combined or "five dollar" in combined or "five dollars" in combined or "$5" in combined:
            face = 5.0
        elif "quarter eagle" in combined or "two and half" in combined or "$2.5" in combined:
            face = 2.5
        elif "three dollar" in combined or "$3" in combined:
            face = 3.0
        elif "eagle" in combined or "ten dollar" in combined or "ten dollars" in combined or "$10" in combined:
            face = 10.0
        elif "1" in combined or "one dollar" in combined:
            face = 1.0
        au_weights = {
            1.0: 0.04837,
            2.5: 0.12094,
            3.0: 0.14513,
            5.0: 0.24188,
            10.0: 0.48375,
            20.0: 0.96750,
        }
        if face in au_weights:
            return ("Gold", au_weights[face])

    # American Gold Eagle (.9167 gold)
    if "91.67% gold" in mc or "gold eagle" in denom or "gold eagle" in ser:
        combined = f"{denom} {ser}"
        if "50" in combined or "1 oz" in combined or "one ounce" in combined:
            return ("Gold", 1.0)
        if "25" in combined or "1/2" in combined:
            return ("Gold", 0.5)
        if "10" in combined or "1/4" in combined:
            return ("Gold", 0.25)
        if "5" in combined or "1/10" in combined:
            return ("Gold", 0.1)

    # American Gold Buffalo (.9999 gold)
    if "99.99% gold" in mc or "buffalo" in ser or "gold buffalo" in denom:
        return ("Gold", 1.0)

    return None


def compute_melt_value(
    metal_content: str,
    denomination: str,
    spot_meta: Optional[Dict[str, Any]],
    *,
    series: str = "",
    year: str = "",
    is_silver: bool = False,
    is_gold: bool = False,
) -> Optional[MeltValueBlock]:
    """Computes labeled MeltValueBlock using live or explicitly stale-cached spot prices."""
    if not spot_meta:
        return None
    spec = infer_precious_metal_spec(
        metal_content,
        denomination,
        series=series,
        year=year,
        is_silver=is_silver,
        is_gold=is_gold,
    )
    if not spec:
        return None
    metal, troy_oz = spec
    try:
        spot_usd = float(spot_meta.get(metal) or 0.0)
    except (TypeError, ValueError):
        spot_usd = 0.0
    if spot_usd <= 0:
        return None

    is_stale = bool(spot_meta.get("is_fallback")) or spot_meta.get("status") == "stale_cache"
    as_of_utc = str(spot_meta.get("as_of_utc") or "")
    as_of_short = as_of_utc[:10] if len(as_of_utc) >= 10 else "today"
    source_label = (
        f"Cached {metal} Melt Value ({as_of_short})"
        if is_stale
        else f"Live {metal} Melt Value"
    )
    return MeltValueBlock(
        amount_usd=round(spot_usd * troy_oz, 2),
        metal=metal,
        troy_oz=troy_oz,
        spot_price_usd=round(spot_usd, 2),
        spot_as_of_utc=as_of_utc,
        is_stale_cache=is_stale,
        source_label=source_label,
    )


def compute_melt_amount_usd(
    metal_content: str,
    denomination: str,
    spot_meta: Optional[Dict[str, Any]],
    *,
    series: str = "",
    year: str = "",
) -> float:
    """Numeric helper for backend save/refresh enrichment paths."""
    block = compute_melt_value(
        metal_content,
        denomination,
        spot_meta,
        series=series,
        year=year,
    )
    return block.amount_usd if block else 0.0


def _is_transient_model_outage(exc: Exception) -> bool:
    return is_retryable_model_error(exc)


def _invoke_with_timeout(fn: Any, timeout_seconds: Optional[float]) -> Any:
    """Invoke a blocking model call with a non-blocking executor timeout."""
    if timeout_seconds is None or timeout_seconds <= 0:
        return fn()
    executor = concurrent.futures.ThreadPoolExecutor(max_workers=1)
    future = executor.submit(fn)
    try:
        return future.result(timeout=timeout_seconds)
    except concurrent.futures.TimeoutError as exc:
        future.cancel()
        raise TimeoutError(
            f"Gemini model call timed out after {timeout_seconds:.1f}s"
        ) from exc
    finally:
        executor.shutdown(wait=False, cancel_futures=True)


def call_neon_with_hydrogen_fallback(
    genai_client: Any,
    contents: Any,
    *,
    db_client: Any = None,
    route: str = "",
    thinking_level: str = "low",
    response_mime_type: Optional[str] = None,
    max_output_tokens: int = 4096,
    prefer_fast_model: bool = False,
    timeout_seconds: Optional[float] = None,
    fallback_timeout_seconds: Optional[float] = None,
) -> Tuple[Any, str, Optional[str]]:
    """
    Invokes Gemini Neon (gemini-4-neon) or fast Hydrogen (gemini-4-hydrogen)
    protected by AI Daily/Monthly Spend Stop and optional non-blocking timeouts.
    On Neon outage (5xx/429/timeout), falls back once to gemini-4-hydrogen (D11),
    logs structured fallback event, and returns model_fallback_disclosure.
    """
    from google.genai import types as genai_types

    check_ai_spend_allowed(db_client, route=route)
    if genai_client is None:
        raise RuntimeError("Vertex AI Gemini client is unavailable.")

    def _invoke(model_id: str, rung_timeout: Optional[float] = None):
        cfg_kwargs: Dict[str, Any] = {
            "max_output_tokens": max_output_tokens,
        }
        if response_mime_type:
            cfg_kwargs["response_mime_type"] = response_mime_type
        tcfg = gemini4_thinking_config(model_id, thinking_level)
        if tcfg is not None:
            cfg_kwargs["thinking_config"] = tcfg
        if rung_timeout is not None and rung_timeout > 0:
            cfg_kwargs["http_options"] = genai_types.HttpOptions(
                timeout=max(1000, int(round(float(rung_timeout) * 1000)))
            )
        return genai_client.models.generate_content(
            model=model_id,
            contents=contents,
            config=genai_types.GenerateContentConfig(**cfg_kwargs),
        )

    import time as _time
    used_model = GEMINI_HYDROGEN_MODEL if prefer_fast_model else GEMINI_NEON_MODEL
    fallback_disclosure: Optional[str] = None
    if prefer_fast_model:
        resp = _invoke_with_timeout(
            lambda: _invoke(GEMINI_HYDROGEN_MODEL, timeout_seconds),
            timeout_seconds,
        )
    else:
        _t0 = _time.monotonic()
        try:
            resp = _invoke_with_timeout(
                lambda: _invoke(GEMINI_NEON_MODEL, timeout_seconds),
                timeout_seconds,
            )
        except AISpendStopError:
            raise
        except Exception as neon_err:
            if not (isinstance(neon_err, TimeoutError) or _is_transient_model_outage(neon_err)):
                raise
            _lat_ms = int((_time.monotonic() - _t0) * 1000)
            logger.warning(
                "event=GEMINI_MODEL_FALLBACK surface=valuation primary_model=%s fallback_model=%s "
                "error_code=%s latency_ms=%d request_id=-",
                GEMINI_NEON_MODEL,
                GEMINI_HYDROGEN_MODEL,
                type(neon_err).__name__,
                _lat_ms,
            )
            logger.warning(
                "event=neon_to_hydrogen_fallback route=%s primary=%s fallback=%s reason=%s",
                route,
                GEMINI_NEON_MODEL,
                GEMINI_HYDROGEN_MODEL,
                neon_err,
            )
            used_model = GEMINI_HYDROGEN_MODEL
            fallback_disclosure = NEON_HYDROGEN_FALLBACK_DISCLOSURE
            fb_timeout = fallback_timeout_seconds if fallback_timeout_seconds is not None else timeout_seconds
            resp = _invoke_with_timeout(
                lambda: _invoke(GEMINI_HYDROGEN_MODEL, fb_timeout),
                fb_timeout,
            )

    usage = getattr(resp, "usage_metadata", None)
    in_tok = int(getattr(usage, "prompt_token_count", 0) or 0)
    out_tok = int(getattr(usage, "candidates_token_count", 0) or 0)
    record_ai_spend(
        db_client,
        model_name=used_model,
        input_tokens=in_tok,
        output_tokens=out_tok,
        route=route,
    )
    return resp, used_model, fallback_disclosure


def has_stated_condition(
    condition: str,
    grade: str,
    user_message: str = "",
) -> bool:
    """
    Returns True iff the coin has a numeric grade OR an explicit condition rating
    from the user (E2: raw coins without stated condition ask condition first).
    """
    num_g, _ = parse_sheldon_grade(grade)
    if num_g is not None:
        return True
    num_c, _ = parse_sheldon_grade(condition)
    if num_c is not None:
        return True

    combined = f"{condition} {user_message}".strip().lower()
    if not combined:
        return False
    # Ignore generic default labels from vision prompts unless user stated condition
    if str(condition or "").strip().lower() in ("ungraded", "raw", "unknown", "unspecified", ""):
        combined = str(user_message or "").strip().lower()

    explicit_terms = (
        "worn",
        "circulated",
        "light wear",
        "about uncirculated",
        "almost uncirculated",
        "shiny",
        "uncirculated",
        "mint state",
        "extremely fine",
        "very fine",
        "very good",
        "heavy wear",
        "not sure",
        "rough range",
        "proof",
        "bu",
    )
    if any(term in combined for term in explicit_terms):
        return True
    # Word-boundary short grade codes
    if re.search(r"\b(au|xf|ef|vf|vg|f|g|ag|ms|pr|pf)\b", combined):
        return True
    return False


def _build_coin_label(q: CoinValueQuery) -> str:
    parts: List[str] = []
    yr = str(q.year or "").strip()
    mm = str(q.mint_mark or "").strip()
    if mm.lower() in ("none", "none (p)", "unknown"):
        mm = ""
    if yr:
        parts.append(f"{yr}-{mm}" if mm else yr)
    ser = str(q.program_series or "").strip()
    denom = str(q.denomination or "").strip()
    if ser and denom and denom.lower() not in ser.lower():
        parts.append(f"{ser} ({denom})" if "silver eagle" in ser.lower() else f"{ser} {denom}")
    elif ser:
        parts.append(ser)
    elif denom:
        parts.append(denom)
    label = " ".join(p for p in parts if p).strip() or "Coin"
    if q.is_slabbed and (q.grading_service or q.grade):
        slab_bits = " ".join(b for b in (q.grading_service, q.grade) if b).strip()
        if q.designation:
            slab_bits = f"{slab_bits} • {q.designation}" if slab_bits else q.designation
        if slab_bits:
            label = f"{label} ({slab_bits})"
    return label


def value_coin(
    query: CoinValueQuery,
    *,
    db_client: Any = None,
    gs_service: Optional[GreysheetService] = None,
    spot_meta: Optional[Dict[str, Any]] = None,
    spot_error: Optional[str] = None,
    is_signed_out_preview: bool = False,
    remaining_anonymous_previews: Optional[int] = None,
    model_fallback_disclosure: Optional[str] = None,
) -> ValueAnswerPayload:
    """
    Core deterministic valuation entry point.
    Enforces E2 condition-first, V3 reverse-only, V4 zero invented prices, V5 melt always shown.
    """
    coin_label = _build_coin_label(query)

    # Fetch live/cached spot prices if caller didn't pre-supply them
    if spot_meta is None and spot_error is None:
        try:
            spot_meta = get_live_spot_prices_with_meta(db_client=db_client)
        except SpotPricesUnavailableError as spe:
            spot_error = str(spe)
        except Exception as spe:
            logger.warning(f"[morgan_valuation_service] Spot lookup failed: {spe}")
            spot_error = "Live metal spot prices are temporarily unavailable."

    melt_block = compute_melt_value(
        query.metal_content,
        query.denomination,
        spot_meta,
        series=query.program_series,
        year=query.year,
        is_silver=query.is_silver,
        is_gold=query.is_gold,
    )
    is_precious = melt_block is not None or (
        infer_precious_metal_spec(
            query.metal_content,
            query.denomination,
            series=query.program_series,
            year=query.year,
            is_silver=query.is_silver,
            is_gold=query.is_gold,
        )
        is not None
    )
    spot_note = spot_error if (is_precious and melt_block is None and spot_error) else None

    slab_details = (
        {
            "grading_service": query.grading_service,
            "grade": query.grade,
            "designation": query.designation,
            "has_cac": query.has_cac,
            "cert_present": bool(query.cert_number),
            "cert_display": query.cert_number,
        }
        if (query.is_slabbed or query.grading_service or query.designation)
        else None
    )

    compact_context = {
        "year": query.year,
        "denomination": query.denomination,
        "mint_mark": query.mint_mark,
        "program_series": query.program_series,
        "theme_subject": query.theme_subject,
        "grade": query.grade,
        "grading_service": query.grading_service,
        "has_cac": query.has_cac,
        "designation": query.designation,
        "is_slabbed": query.is_slabbed,
        "condition": query.condition,
        "metal_content": query.metal_content,
        "is_silver": query.is_silver,
        "is_gold": query.is_gold,
        "side_visible": query.side_visible,
    }

    # V3: Reverse-only without date -> NEVER guess date or collector value
    if query.side_visible == "reverse" and not str(query.year or "").strip():
        return ValueAnswerPayload(
            status="melt_only" if melt_block else "needs_info",
            coin_label=f"{coin_label} (Reverse Only)",
            slab_details=slab_details,
            collector_value=None,
            melt_value=melt_block,
            unconfirmed=True,
            price_service_note="The date is on the front (obverse), so collector value cannot be confirmed from the back alone.",
            spot_unavailable_note=spot_note,
            follow_up_question="Please upload a photo of the front (obverse) so I can read the date and give you a collector value range.",
            model_fallback_disclosure=model_fallback_disclosure,
            can_add_to_collection=not is_signed_out_preview,
            is_signed_out_preview=is_signed_out_preview,
            remaining_anonymous_previews=remaining_anonymous_previews,
            coin_context=compact_context,
        )

    # E2: Raw/uncertified coin without stated condition -> ask condition FIRST + show melt NOW
    if not query.is_slabbed and not has_stated_condition(query.condition, query.grade, query.user_message):
        return ValueAnswerPayload(
            status="needs_condition",
            coin_label=coin_label,
            slab_details=None,
            collector_value=None,
            melt_value=melt_block,
            unconfirmed=False,
            spot_unavailable_note=spot_note,
            follow_up_question=(
                f"Nice pick — before I quote a collector range on your {coin_label}, "
                "how does it look: worn from circulation, light wear on the high spots, or shiny and uncirculated?"
            ),
            condition_options=list(CONDITION_OPTIONS),
            model_fallback_disclosure=model_fallback_disclosure,
            can_add_to_collection=not is_signed_out_preview,
            is_signed_out_preview=is_signed_out_preview,
            remaining_anonymous_previews=remaining_anonymous_previews,
            coin_context=compact_context,
        )

    # Grade-aware Greysheet lookup (never row[0] on numeric grade miss!)
    service = gs_service or GreysheetService(db=db_client)
    gs_res: Optional[Dict[str, Any]] = None
    try:
        gs_res = service.resolve_coin_with_timeout(
            year=query.year,
            denom=query.denomination,
            series=query.program_series,
            subject=query.theme_subject,
            mint=query.mint_mark,
            timeout_ms=20000,
            grade=query.grade,
            grading_service=query.grading_service,
            has_cac=query.has_cac,
            designation=query.designation,
            condition=query.condition or query.user_message,
        )
    except Exception as gs_err:
        logger.warning(f"[morgan_valuation_service] Greysheet lookup failed: {gs_err}")
        gs_res = None

    if gs_res and float(gs_res.get("high_usd") or 0.0) > 0:
        collector_block = CollectorValueBlock(
            low_usd=float(gs_res["low_usd"]),
            high_usd=float(gs_res["high_usd"]),
            assumed_grade=str(gs_res.get("assumed_grade") or query.grade or query.condition or "Verified"),
            grade_match_type=gs_res.get("grade_match_type") or "exact_grade",
            range_basis=gs_res.get("range_basis") or "published_grade_band",
            range_disclosure=gs_res.get("range_disclosure"),
            source_label=PRICE_GUIDE_SOURCE_LABEL,
            as_of_utc=str(gs_res.get("as_of_utc") or ""),
            designation_note=gs_res.get("designation_note"),
        )
        return ValueAnswerPayload(
            status="valued",
            coin_label=coin_label,
            slab_details=slab_details,
            collector_value=collector_block,
            melt_value=melt_block,
            unconfirmed=False,
            spot_unavailable_note=spot_note,
            model_fallback_disclosure=model_fallback_disclosure,
            can_add_to_collection=not is_signed_out_preview,
            is_signed_out_preview=is_signed_out_preview,
            remaining_anonymous_previews=remaining_anonymous_previews,
            coin_context={
                **compact_context,
                "last_assumed_grade": collector_block.assumed_grade,
                "last_status": "valued",
            },
        )

    # V4 / V5: Guide unavailable or unmatched -> zero invented collector figures, show melt if precious
    return ValueAnswerPayload(
        status="melt_only" if melt_block else "unconfirmed",
        coin_label=coin_label,
        slab_details=slab_details,
        collector_value=None,
        melt_value=melt_block,
        unconfirmed=True,
        price_service_note="Our market price guide did not have a verified match for this coin right now.",
        spot_unavailable_note=spot_note,
        model_fallback_disclosure=model_fallback_disclosure,
        can_add_to_collection=not is_signed_out_preview,
        is_signed_out_preview=is_signed_out_preview,
        remaining_anonymous_previews=remaining_anonymous_previews,
        coin_context=compact_context,
    )


def _format_usd(val: float) -> str:
    return f"${val:,.2f}"


def compose_value_first_reply(
    payloads: List[ValueAnswerPayload],
    *,
    user_asked_to_add: bool = False,
    is_signed_out_preview: bool = False,
) -> str:
    """
    Deterministic Value-First plain-English reply builder (V1–V5, E1, E2, GEM Advisory #1).
    """
    if not payloads:
        return "I couldn't identify a coin clearly enough to value it yet. Please try another photo or tell me the year and denomination."

    blocks: List[str] = []
    for p in payloads[:5]:
        lines: List[str] = []
        if p.slab_details and (p.slab_details.get("grading_service") or p.slab_details.get("grade")):
            svc = str(p.slab_details.get("grading_service") or "").strip()
            grd = str(p.slab_details.get("grade") or "").strip()
            desig = str(p.slab_details.get("designation") or "").strip()
            slab_read = " ".join(x for x in (svc, grd) if x)
            if desig:
                slab_read = f"{slab_read}, {desig}" if slab_read else desig
            lines.append(f"{p.coin_label} — read from your slab label: {slab_read}.")
        else:
            lines.append(f"{p.coin_label}:")

        if p.status == "needs_condition":
            lines.append(p.follow_up_question or "What condition is this coin in so I can give you an accurate collector value range?")
            if p.condition_options:
                lines.append("Quick options: " + " | ".join(p.condition_options))
        elif p.collector_value is not None:
            cv = p.collector_value
            rng = (
                _format_usd(cv.low_usd)
                if abs(cv.low_usd - cv.high_usd) < 0.005
                else f"{_format_usd(cv.low_usd)} – {_format_usd(cv.high_usd)}"
            )
            as_of_short = cv.as_of_utc[:10] if len(cv.as_of_utc) >= 10 else "today"
            val_line = f"Estimated Collector Value: {rng} (Grade used: {cv.assumed_grade}; Source: {cv.source_label}, as of {as_of_short})."
            if cv.range_disclosure:
                val_line += f" ({cv.range_disclosure}.)"
            if cv.designation_note:
                val_line += f" {cv.designation_note}"
            lines.append(val_line)
        else:
            lines.append(
                p.price_service_note
                or "Collector market price: Unconfirmed right now (I won't guess a collector price)."
            )

        if p.melt_value is not None:
            mv = p.melt_value
            lines.append(
                f"{mv.metal} Melt Value: {_format_usd(mv.amount_usd)} "
                f"({mv.troy_oz:.4f} oz at {_format_usd(mv.spot_price_usd)}/oz — {mv.source_label}; "
                f"intrinsic melt floor — {mv.metal.lower()} coins generally won't sell below melt)."
            )
        elif p.spot_unavailable_note:
            lines.append(p.spot_unavailable_note)

        if p.status != "needs_condition" and p.follow_up_question:
            lines.append(p.follow_up_question)
        if p.model_fallback_disclosure:
            lines.append(p.model_fallback_disclosure)
        blocks.append("\n".join(lines))

    if len(payloads) > 5:
        blocks.append(f"Showing values for the first 5 of {len(payloads)} coins. Tap any coin to see its value.")

    if is_signed_out_preview:
        rem = payloads[0].remaining_anonymous_previews
        rem_text = f" ({rem} free previews left today)" if rem is not None else ""
        blocks.append(f"Sign in free to save coins and unlock unlimited collection tools{rem_text}.")
    elif payloads[0].can_add_to_collection and payloads[0].status != "needs_condition":
        blocks.append("Would you like to add this coin to your collection?" if len(payloads) == 1 else "Would you like to add these coins to your collection?")

    return "\n\n".join(blocks)


def _allowed_dollar_values(payloads: List[ValueAnswerPayload]) -> set[float]:
    allowed: set[float] = set()
    for p in payloads:
        if p.collector_value is not None:
            allowed.add(round(p.collector_value.low_usd, 2))
            allowed.add(round(p.collector_value.high_usd, 2))
        if p.melt_value is not None:
            allowed.add(round(p.melt_value.amount_usd, 2))
            allowed.add(round(p.melt_value.spot_price_usd, 2))
    return allowed


def sanitize_value_reply_text(
    reply_text: str,
    payloads: List[ValueAnswerPayload],
    *,
    is_signed_out_preview: bool = False,
) -> str:
    """
    V4 LLM Output Sanitizer: guarantees zero LLM-invented dollar figures reach the user.
    If any `$amount` in reply_text is not in the server-computed set, substitutes
    deterministic compose_value_first_reply(...).
    """
    allowed = _allowed_dollar_values(payloads)
    for m in _DOLLAR_AMOUNT_RE.finditer(reply_text or ""):
        try:
            amt = round(float(m.group(1).replace(",", "")), 2)
        except ValueError:
            return compose_value_first_reply(payloads, is_signed_out_preview=is_signed_out_preview)
        if amt not in allowed:
            logger.warning("[morgan_valuation_service] Substituted ungrounded LLM dollar amount $%s", m.group(1))
            return compose_value_first_reply(payloads, is_signed_out_preview=is_signed_out_preview)
    return reply_text


def value_identified_coins(
    coins: List[Dict[str, Any]],
    *,
    user_message: str = "",
    db_client: Any = None,
    gs_service: Optional[GreysheetService] = None,
    spot_meta: Optional[Dict[str, Any]] = None,
    spot_error: Optional[str] = None,
    is_signed_out_preview: bool = False,
    remaining_anonymous_previews: Optional[int] = None,
    model_fallback_disclosure: Optional[str] = None,
) -> Tuple[List[ValueAnswerPayload], str, Dict[str, Any]]:
    """
    Values up to 5 identified coins from photo identification and returns
    (payloads, morgan_reply, coin_context_summary).
    """
    if spot_meta is None and spot_error is None:
        try:
            spot_meta = get_live_spot_prices_with_meta(db_client=db_client)
        except SpotPricesUnavailableError as spe:
            spot_error = str(spe)
        except Exception as spe:
            logger.warning(f"[morgan_valuation_service] Spot lookup failed: {spe}")
            spot_error = "Live metal spot prices are temporarily unavailable."

    payloads: List[ValueAnswerPayload] = []
    for raw_coin in (coins or [])[:5]:
        svc = str(raw_coin.get("grading_service") or "").strip()
        if svc.lower() in ("none", "ungraded", "raw"):
            svc = ""
        has_cac = bool(raw_coin.get("has_cac")) or svc.upper() in ("CAC", "CACG")
        grade = str(raw_coin.get("grade") or "").strip()
        is_slabbed = bool(raw_coin.get("is_slabbed")) or bool(svc and parse_sheldon_grade(grade)[0] is not None)
        side_raw = str(raw_coin.get("side_visible") or "unknown").strip().lower()
        if side_raw not in ("obverse", "reverse", "both", "unknown"):
            side_raw = "unknown"

        # E2: For raw/uncertified coins in photos, ignore Vision-guessed grade/condition
        # so Morgan always asks condition first (with 4 chips) unless the user stated condition.
        effective_grade = grade if is_slabbed else ""
        effective_condition = str(raw_coin.get("condition") or "").strip() if is_slabbed else ""

        q = CoinValueQuery(
            year=str(raw_coin.get("year") or "").strip(),
            denomination=str(raw_coin.get("denomination") or "").strip(),
            mint_mark=str(raw_coin.get("mint_mark") or "").strip(),
            program_series=str(raw_coin.get("program_series") or "").strip(),
            theme_subject=str(raw_coin.get("theme_subject") or "").strip(),
            grade=effective_grade,
            grading_service=svc,
            has_cac=has_cac,
            designation=str(raw_coin.get("designation") or "").strip(),
            cert_number=str(raw_coin.get("cert_number") or "").strip(),
            is_slabbed=is_slabbed,
            condition=effective_condition,
            metal_content=str(raw_coin.get("metal_content") or "").strip(),
            is_silver=bool(raw_coin.get("is_silver")),
            is_gold=bool(raw_coin.get("is_gold")),
            side_visible=side_raw,  # type: ignore[arg-type]
            user_message=user_message,
        )
        payloads.append(
            value_coin(
                q,
                db_client=db_client,
                gs_service=gs_service,
                spot_meta=spot_meta,
                spot_error=spot_error,
                is_signed_out_preview=is_signed_out_preview,
                remaining_anonymous_previews=remaining_anonymous_previews,
                model_fallback_disclosure=model_fallback_disclosure,
            )
        )

    morgan_reply = compose_value_first_reply(
        payloads,
        is_signed_out_preview=is_signed_out_preview,
    )
    summary_ctx = payloads[0].coin_context if payloads else {}
    return payloads, morgan_reply, summary_ctx
