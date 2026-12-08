"""Fail-closed Firebase Remote Config gate for Morgan SBA VetCert W8 responses."""

from __future__ import annotations

import logging
import os
import re
import threading
import time
from datetime import datetime, timezone
from typing import Any, Dict, Optional

logger = logging.getLogger(__name__)

W2_VO = (
    "SGroup LLC, the company behind Numista.Ai, is an SBA-certified "
    "Veteran-Owned Small Business."
)
W5_NON_ENDORSEMENT = (
    "This certification is for our company, SGroup LLC. It is not an "
    "endorsement of Numista.Ai by the SBA or the U.S. government."
)
W3_DIRECT_URL = "https://search.certifications.sba.gov/profile/XTPVBN1JKY68/283S7"
W9_LISTED_NAME = "SGROUP LLC"
DEFAULT_SUNSET_UTC = "2029-12-05T23:59:59Z"

# Build defaults per AUTH t4138u (flag ON by default; Remote Config or
# SBA_VETCERT_FORCE_OFF can turn OFF within <= 60s without redeploy).
DEFAULT_PARAMS: Dict[str, Any] = {
    "sba_vetcert_display_enabled": True,
    "sba_vetcert_lapsed": False,
    "sba_vetcert_sunset_utc": DEFAULT_SUNSET_UTC,
    "sba_vetcert_listing_url": W3_DIRECT_URL,
    "sba_vetcert_listed_name": W9_LISTED_NAME,
    "sba_vetcert_schema_enabled": False,
}

_CACHE_TTL_SECONDS = 60.0
_cache_lock = threading.Lock()
_cached_params: Optional[Dict[str, Any]] = None
_cache_fetched_at: float = 0.0

_COMPANY_ORIGIN_RE = re.compile(
    r"\b("
    r"who\s+(made|makes|built|builds|created|creates|owns|runs|operates|founded|is\s+behind)"
    r"|company\s+behind"
    r"|who\s+is\s+(numista\.ai|sgroup)"
    r"|about\s+(numista\.ai|sgroup|the\s+founder|the\s+company)"
    r"|veteran[- ]owned|sba\s+certif|sdvosb|vosb"
    r")\b",
    re.IGNORECASE,
)


def _parse_bool(val: Any) -> Optional[bool]:
    if isinstance(val, bool):
        return val
    if isinstance(val, str):
        low = val.strip().lower()
        if low == "true":
            return True
        if low == "false":
            return False
    return None


def parse_strict_utc(raw: Any) -> Optional[datetime]:
    if not isinstance(raw, str):
        return None
    s = raw.strip()
    if not s or (not s.endswith("Z") and not s.endswith("+00:00")):
        return None
    try:
        return datetime.fromisoformat(s.replace("Z", "+00:00")).astimezone(timezone.utc)
    except ValueError:
        return None


def evaluate_sba_vetcert_gate(
    params: Optional[Dict[str, Any]],
    now_utc: Optional[datetime] = None,
) -> bool:
    """Return True only when enabled, un-lapsed, un-forced-off, and before sunset."""
    force_off = os.environ.get("SBA_VETCERT_FORCE_OFF", "").strip().lower()
    if force_off in ("1", "true", "yes"):
        return False
    if not isinstance(params, dict):
        return False

    display_enabled = _parse_bool(params.get("sba_vetcert_display_enabled"))
    lapsed = _parse_bool(params.get("sba_vetcert_lapsed"))
    if display_enabled is not True:
        return False
    if lapsed is True:
        return False

    sunset = parse_strict_utc(params.get("sba_vetcert_sunset_utc"))
    if sunset is None:
        return False

    now = (now_utc or datetime.now(timezone.utc)).astimezone(timezone.utc)
    if now >= sunset:
        return False
    return True


def _extract_rc_value(param_obj: Any, default_val: Any) -> Any:
    if param_obj is None:
        return default_val
    dv = getattr(param_obj, "default_value", None)
    raw = getattr(dv, "value", None) if dv is not None else None
    if raw is None and isinstance(param_obj, dict):
        raw = param_obj.get("defaultValue", {}).get("value")
    if raw is None:
        return default_val
    if isinstance(default_val, bool):
        parsed = _parse_bool(raw)
        return parsed if parsed is not None else False
    return str(raw)


def fetch_remote_config_params(force_refresh: bool = False) -> Dict[str, Any]:
    """Fetch Remote Config parameters with 60s TTL; fail-closed OFF on error."""
    global _cached_params, _cache_fetched_at
    now_mono = time.monotonic()
    with _cache_lock:
        if (
            not force_refresh
            and _cached_params is not None
            and (now_mono - _cache_fetched_at) < _CACHE_TTL_SECONDS
        ):
            return dict(_cached_params)

    try:
        from firebase_admin import remote_config as fb_rc

        template = fb_rc.get_server_template() if hasattr(fb_rc, "get_server_template") else fb_rc.get_template()
        rc_params = getattr(template, "parameters", None) or {}
        resolved: Dict[str, Any] = {}
        for key, default_val in DEFAULT_PARAMS.items():
            if key in rc_params:
                resolved[key] = _extract_rc_value(rc_params[key], default_val)
            else:
                resolved[key] = default_val
        with _cache_lock:
            _cached_params = dict(resolved)
            _cache_fetched_at = time.monotonic()
        return resolved
    except Exception as exc:
        logger.warning("SBA VetCert Remote Config fetch failed closed: %s", exc)
        return {"sba_vetcert_display_enabled": False, "sba_vetcert_lapsed": True}


def clear_cache_for_test() -> None:
    global _cached_params, _cache_fetched_at
    with _cache_lock:
        _cached_params = None
        _cache_fetched_at = 0.0


def is_company_origin_query(query: str) -> bool:
    if not query or not isinstance(query, str):
        return False
    return bool(_COMPANY_ORIGIN_RE.search(query))


def build_morgan_w8_prompt_block(
    query: str,
    now_utc: Optional[datetime] = None,
    params_override: Optional[Dict[str, Any]] = None,
) -> str:
    """Return W8 prompt block only when user asks who makes/runs Numista.Ai."""
    if not is_company_origin_query(query):
        return ""

    params = params_override if params_override is not None else fetch_remote_config_params()
    if evaluate_sba_vetcert_gate(params, now_utc=now_utc):
        return (
            "\nCOMPANY & CERTIFICATION FACTS (ONLY IF ASKED WHO MAKES/RUNS NUMISTA.AI):\n"
            f"- State accurately: {W2_VO}\n"
            f"- Include non-endorsement notice: {W5_NON_ENDORSEMENT}\n"
            "- NEVER include SBA icons, images, or banned phrases such as 'SBA-approved', "
            "'SBA-endorsed', 'SBA-backed', or 'SBA-certified app'.\n"
        )
    return (
        "\nCOMPANY & CERTIFICATION GUARDRAIL:\n"
        "- Do NOT state any SBA certification, Veteran-Owned Small Business, VOSB, or SDVOSB claim.\n"
    )
