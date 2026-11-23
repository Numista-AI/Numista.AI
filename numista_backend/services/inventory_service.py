"""
services/inventory_service.py
-----------------------------
Plan B Cyclic Inventory v1.2 — Core selection, entitlement, QR decoding,
privacy-enforced Document AI + Vertex/Gemini scan reading, and reminder email helpers.

Key Standing Rules & Security Invariants:
- D1: Founding Beta Lifetime & Estate entitlement uses bigger-wins helpers
      from tier_gatekeeper (never stripe_tier alone).
- D2 / §2.8: Private GCS only, owner-scoped paths, zero PII in OCR/AI payloads
      or logs, explicit Document AI & Vertex/Gemini non-training / zero-retention
      request flags (N1).
- B-A1: Strict hierarchical whole-group selection (storageLocation -> programSeries
      -> denomination -> year decade), keeping boxes/albums intact when practical,
      0 in-year repeats, high-value weighting (never Greysheet wholesale).
- B-A2: Granular skips (item / group / cycle) stay in uncounted pool and carry over first.
- B-A4 / N1: High-confidence (>= 0.85) reads STILL become Morgan proposals and
      are NEVER auto-applied to users/{email}/coins.
"""

from __future__ import annotations

import io
import json
import logging
import math
import os
import re
import uuid
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, List, Optional, Sequence, Tuple

from fastapi import HTTPException
from google.cloud import documentai
from google.genai import types as genai_types
from PIL import Image, ImageOps

from config import GEMINI_FLASH_MODEL, gemini4_thinking_config
from tier_gatekeeper import _tier_candidates, get_user_tier
from wishlist_email_service import (
    EmailProviderNotConfiguredError,
    send_wishlist_email,
)

logger = logging.getLogger("numista_backend.inventory")

# ── Constants ─────────────────────────────────────────────────────────────────

VALID_SCHEDULE_TYPES = {
    "monthly_10",
    "quarterly_25",
    "both_hv_monthly_rest_quarterly",
}
VALID_CYCLE_STATUSES = {"open", "in_progress", "completed", "skipped"}
VALID_ITEM_STATUSES = {"pending", "found", "not_found", "moved", "skipped"}
VALID_SKIP_SCOPES = {"item", "group", "cycle"}
VALID_DISCREPANCY_STATUSES = {"not_found", "condition_changed", "moved"}
VALID_RESOLUTION_STATUSES = {
    "open",
    "resolved_found",
    "resolved_location_updated",
    "resolved_condition_noted",
    "still_missing",
}

DEFAULT_HIGH_VALUE_THRESHOLD_USD = 500.0
ITEMS_PER_PAGE = 6
MAX_SCAN_UPLOAD_BYTES = 15 * 1024 * 1024
ALLOWED_SCAN_MIME_TYPES = {
    "image/jpeg",
    "image/png",
    "application/pdf",
}
ALLOWED_SCAN_EXTENSIONS = {"jpg", "jpeg", "png", "pdf"}

HIGH_CONFIDENCE_THRESHOLD = 0.85
MEDIUM_CONFIDENCE_THRESHOLD = 0.65

# Document AI & Vertex/Gemini non-training / zero-retention settings (N1)
DOCUMENT_AI_API_ENDPOINT = "us-documentai.googleapis.com"
DEFAULT_INVENTORY_OCR_PROCESSOR = os.getenv(
    "DOCUMENT_AI_INVENTORY_OCR_PROCESSOR",
    "projects/568985927038/locations/us/processors/261d6897c84ca28b/processorVersions/5d758c133d6114a0",
)
DOCUMENT_AI_TIMEOUT_SECONDS = 25.0
GEMINI_TIMEOUT_MS = 25000

NO_TRAIN_LABELS: Dict[str, str] = {
    "data_training": "disabled",
    "data_retention": "zero",
    "feature": "cyclic_inventory",
}
NO_TRAIN_API_CLIENT_TAG = "numista-cyclic-inventory/1.2 data-training=disabled"
NO_TRAIN_HTTP_HEADERS: Dict[str, str] = {
    "X-Goog-Api-Client": NO_TRAIN_API_CLIENT_TAG,
    "X-Data-Training": "disabled",
    "X-Disable-Data-Logging": "true",
}

CYCLIC_INVENTORY_FULL_TIERS = {
    "pro",
    "numismatist",
    "dealer",
    "estate",
    "family_estate",
    "founding_beta",
    "sovereign",
    "power_user",
}
CYCLIC_INVENTORY_ESTATE_TIERS = {
    "estate",
    "family_estate",
    "founding_beta",
    "sovereign",
    "power_user",
}
MONTHLY_SCAN_CAP_PRO = 30
MONTHLY_SCAN_CAP_ESTATE = 100

DEFAULT_SCAN_BUCKET = os.getenv(
    "INVENTORY_SCAN_BUCKET",
    "numista-uploads-studio-9101802118-8c9a8",
)

_EMAIL_RE = re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}")
_QR_COMPACT_RE = re.compile(
    r"^numista:inv:v1:(?P<cid>[A-Za-z0-9_\-]+):p(?P<page>\d+)$"
)

# Standard US face values for floor valuation fallback (never Greysheet wholesale)
_US_FACE_VALUES: Dict[str, float] = {
    "half cent": 0.005,
    "cent": 0.01,
    "small cent": 0.01,
    "large cent": 0.01,
    "two cent": 0.02,
    "three cent": 0.03,
    "nickel": 0.05,
    "five cents": 0.05,
    "half dime": 0.05,
    "dime": 0.10,
    "twenty cent": 0.20,
    "quarter": 0.25,
    "quarter dollar": 0.25,
    "half dollar": 0.50,
    "dollar": 1.00,
    "silver dollar": 1.00,
    "gold dollar": 1.00,
    "quarter eagle": 2.50,
    "half eagle": 5.00,
    "eagle": 10.00,
    "double eagle": 20.00,
}


# ── Entitlements (D1 Standing Rule) ───────────────────────────────────────────

def has_cyclic_inventory_access(user_profile: Dict[str, Any]) -> bool:
    """Standing Rule (D1): Founding Beta Lifetime & Estate access automatically included.

    Gates via bigger-wins helpers (_tier_candidates / get_user_tier) including
    founding_beta, family_estate, is_lifetime_family_estate, is_ai_qc_account,
    beta_tester, and pre-cutoff Auth signup date — NEVER stripe_tier alone.
    """
    if not isinstance(user_profile, dict):
        return False
    if (
        user_profile.get("is_lifetime_family_estate") is True
        or user_profile.get("is_ai_qc_account") is True
        or user_profile.get("beta_tester") is True
    ):
        return True
    candidates = set(_tier_candidates(user_profile))
    resolved = get_user_tier(user_profile)
    candidates.add(resolved)
    return bool(candidates & CYCLIC_INVENTORY_FULL_TIERS)


def get_monthly_scan_page_limit(user_profile: Dict[str, Any]) -> int:
    """Returns monthly scan-back page cap: 100 Estate/Founding Beta, 30 Pro, 0 Free."""
    if not has_cyclic_inventory_access(user_profile):
        return 0
    if (
        user_profile.get("is_lifetime_family_estate") is True
        or user_profile.get("is_ai_qc_account") is True
        or user_profile.get("beta_tester") is True
    ):
        return MONTHLY_SCAN_CAP_ESTATE
    candidates = set(_tier_candidates(user_profile))
    candidates.add(get_user_tier(user_profile))
    if candidates & CYCLIC_INVENTORY_ESTATE_TIERS:
        return MONTHLY_SCAN_CAP_ESTATE
    return MONTHLY_SCAN_CAP_PRO


# ── Valuation Resolution (Never Greysheet Wholesale) ──────────────────────────

def _parse_money(value: Any) -> float:
    """Parses currency numbers or ranges ('$450 - $550' -> 500.0). Returns 0.0 on failure."""
    if value is None or isinstance(value, bool):
        return 0.0
    if isinstance(value, (int, float)):
        return max(0.0, float(value))
    text = str(value).strip()
    if not text or text.lower() in {"n/a", "pending", "none", "null", "-", "—"}:
        return 0.0
    range_match = re.match(
        r"^\$?\s*([\d,]+(?:\.\d+)?)\s*[-–]\s*\$?\s*([\d,]+(?:\.\d+)?)$", text
    )
    if range_match:
        v1 = float(range_match.group(1).replace(",", ""))
        v2 = float(range_match.group(2).replace(",", ""))
        return max(0.0, (v1 + v2) / 2.0)
    cleaned = re.sub(r"[^0-9.]", "", text)
    if not cleaned:
        return 0.0
    try:
        return max(0.0, float(cleaned))
    except ValueError:
        return 0.0


def resolve_coin_effective_value_usd(coin: Dict[str, Any]) -> float:
    """Mirrors CollectionCardValuationRow (collection_card_valuation_row.dart:189-223).

    Precedence:
      1. CPG Retail (never Greysheet Bid/Ask wholesale!)
      2. AI Estimated Value
      3. max(Melt Value, Face Value)
    """
    cpg = _parse_money(
        coin.get("cpgRetail")
        or coin.get("cpg_retail")
        or coin.get("CPG Retail")
        or coin.get("greysheet_cpg_retail")
    )
    if cpg > 0:
        return cpg

    ai_val = _parse_money(
        coin.get("aiEstimatedValue")
        or coin.get("ai_estimated_value")
        or coin.get("AI Estimated Value")
    )
    if ai_val > 0:
        return ai_val

    melt = _parse_money(
        coin.get("meltValue")
        or coin.get("melt_value")
        or coin.get("Melt Value")
    )
    denom = str(
        coin.get("denomination") or coin.get("Denomination") or ""
    ).strip().lower()
    face = _US_FACE_VALUES.get(denom, 0.0)
    return max(melt, face)


# ── Coin Field Normalization & Logical Grouping (B-A1) ────────────────────────

def _coin_str(coin: Dict[str, Any], *keys: str) -> str:
    for k in keys:
        val = coin.get(k)
        if val is not None:
            s = str(val).strip()
            if s:
                return s
    return ""


def _decade_bucket(year_raw: str) -> str:
    m = re.search(r"(\d{4})", year_raw or "")
    if not m:
        return "Undated"
    yr = int(m.group(1))
    start = (yr // 10) * 10
    return f"{start}–{start + 9}"


def build_coin_title_snapshot(coin: Dict[str, Any]) -> str:
    year = _coin_str(coin, "year", "Year")
    mint_mark = _coin_str(coin, "mintMark", "mint_mark", "Mint Mark")
    series = _coin_str(coin, "programSeries", "program_series", "Program/Series")
    denom = _coin_str(coin, "denomination", "Denomination")
    variety = _coin_str(coin, "variety", "Variety")
    condition = _coin_str(coin, "condition", "Condition")

    date_part = f"{year}-{mint_mark}" if (year and mint_mark) else year
    parts = [p for p in [date_part, series or denom, variety] if p]
    if condition and condition.lower() != "ungraded":
        parts.append(f"({condition})")
    return " ".join(parts) if parts else _coin_str(coin, "title", "originalDescription") or "Coin"


def _primary_group_info(coin: Dict[str, Any]) -> Tuple[str, str, str, str]:
    """Returns (group_key, group_label, fallback_kind, secondary_subkey).

    Strict fallback order (B-A1):
      1. storageLocation
      2. programSeries
      3. denomination
      4. year decade
    """
    loc = _coin_str(coin, "storageLocation", "storage_location", "Storage Location")
    series = _coin_str(coin, "programSeries", "program_series", "Program/Series")
    denom = _coin_str(coin, "denomination", "Denomination")
    decade = _decade_bucket(_coin_str(coin, "year", "Year"))

    if loc:
        norm_loc = re.sub(r"\s+", " ", loc).strip()
        sub = series or denom or decade
        return f"loc:{norm_loc.lower()}", norm_loc, "location", sub
    if series:
        norm_series = re.sub(r"\s+", " ", series).strip()
        return f"series:{norm_series.lower()}", norm_series, "series", denom or decade
    if denom:
        norm_denom = re.sub(r"\s+", " ", denom).strip()
        return f"denom:{norm_denom.lower()}", norm_denom, "denomination", decade
    return f"decade:{decade.lower()}", decade, "decade", decade


def _format_pick_reason(
    label: str,
    fallback_kind: str,
    count: int,
    *,
    dominant_series: str = "",
    is_carried_over: bool = False,
    is_high_value: bool = False,
    threshold_usd: float = DEFAULT_HIGH_VALUE_THRESHOLD_USD,
) -> str:
    noun = "coin" if count == 1 else "coins"
    if is_carried_over:
        return f"Carried over from last checkup — {label} ({count} {noun} skipped previously)"
    if is_high_value:
        return f"High-Value Check — {label} ({count} {noun} ≥ ${threshold_usd:,.0f})"
    if fallback_kind == "location":
        if dominant_series and dominant_series.lower() not in label.lower():
            return f"{label} — {dominant_series} ({count} {noun}, stored together)"
        return f"{label} ({count} {noun}, stored together)"
    if fallback_kind == "series":
        return f"No location listed — {label} ({count} {noun}, grouped by series)"
    if fallback_kind == "denomination":
        return f"No location listed — {label} ({count} {noun}, grouped by denomination)"
    return f"No location listed — {label} ({count} {noun}, grouped by decade)"


def _subdivide_large_group(
    group_key: str,
    group_label: str,
    fallback_kind: str,
    members: List[Dict[str, Any]],
    max_chunk: int,
) -> List[Tuple[str, str, str, str, List[Dict[str, Any]]]]:
    """Sub-groups an oversized storage location by programSeries -> denomination -> decade."""
    if len(members) <= max_chunk:
        dom_series = _dominant_series(members)
        return [(group_key, group_label, fallback_kind, dom_series, members)]

    buckets: Dict[str, List[Dict[str, Any]]] = {}
    bucket_labels: Dict[str, str] = {}
    for c in members:
        sub = (
            _coin_str(c, "programSeries", "program_series", "Program/Series")
            or _coin_str(c, "denomination", "Denomination")
            or _decade_bucket(_coin_str(c, "year", "Year"))
        )
        sub_key = f"{group_key}::{sub.lower()}"
        buckets.setdefault(sub_key, []).append(c)
        bucket_labels[sub_key] = sub

    out: List[Tuple[str, str, str, str, List[Dict[str, Any]]]] = []
    for sub_key in sorted(buckets.keys()):
        sub_members = buckets[sub_key]
        sub_label = bucket_labels[sub_key]
        if len(sub_members) <= max_chunk:
            out.append((sub_key, group_label, fallback_kind, sub_label, sub_members))
        else:
            # Final deterministic chunking by year ascending so huge homogeneous boxes stay coherent
            sub_sorted = sorted(
                sub_members,
                key=lambda x: (
                    _coin_str(x, "year", "Year"),
                    _coin_str(x, "mintMark", "mint_mark", "Mint Mark"),
                    str(x.get("id") or x.get("coin_id") or ""),
                ),
            )
            part_idx = 1
            for start in range(0, len(sub_sorted), max_chunk):
                chunk = sub_sorted[start : start + max_chunk]
                chunk_key = f"{sub_key}#p{part_idx}"
                chunk_label = f"{group_label} (Part {part_idx})"
                out.append((chunk_key, chunk_label, fallback_kind, sub_label, chunk))
                part_idx += 1
    return out


def _dominant_series(members: List[Dict[str, Any]]) -> str:
    counts: Dict[str, int] = {}
    for c in members:
        s = _coin_str(c, "programSeries", "program_series", "Program/Series")
        if s:
            counts[s] = counts.get(s, 0) + 1
    if not counts:
        return ""
    return sorted(counts.items(), key=lambda kv: (-kv[1], kv[0]))[0][0]


def _make_cycle_item(
    coin: Dict[str, Any],
    group_key: str,
    is_high_value: bool,
    carried_over: bool = False,
) -> Dict[str, Any]:
    cid = str(coin.get("id") or coin.get("coin_id") or "")
    return {
        "coin_id": cid,
        "group_key": group_key,
        "title_snapshot": build_coin_title_snapshot(coin),
        "year": _coin_str(coin, "year", "Year"),
        "mint_mark": _coin_str(coin, "mintMark", "mint_mark", "Mint Mark"),
        "denomination": _coin_str(coin, "denomination", "Denomination"),
        "program_series": _coin_str(coin, "programSeries", "program_series", "Program/Series"),
        "variety": _coin_str(coin, "variety", "Variety"),
        "condition": _coin_str(coin, "condition", "Condition") or "Ungraded",
        "storage_location": _coin_str(coin, "storageLocation", "storage_location", "Storage Location"),
        "cert_number": _coin_str(coin, "certificationNumber", "certification_number", "Certification Number"),
        "image_url_obverse": _coin_str(coin, "imageUrlObverse", "image_url_obverse", "Image_URL_Obverse"),
        "is_high_value": is_high_value,
        "carried_over": carried_over,
        "status": "pending",
        "condition_changed": False,
        "note": "",
        "scan_confidence": None,
        "needs_confirmation": False,
        "skip_reason": None,
        "photo_gcs_path": None,
        "checked_at": None,
    }


def select_cycle_items(
    coins: Sequence[Dict[str, Any]],
    config: Dict[str, Any],
    *,
    cycle_id: Optional[str] = None,
    cycle_year: Optional[int] = None,
    now_utc: Optional[datetime] = None,
) -> Dict[str, Any]:
    """Deterministic Plan B v1.2 hierarchical whole-group cycle generator (B-A1 + B-A2).

    Returns a complete cycle dictionary ready to store at
    users/{email}/inventory_cycles/{cycle_id}.
    """
    now = now_utc or datetime.now(timezone.utc)
    resolved_year = cycle_year or now.year
    resolved_cycle_id = cycle_id or f"cyc_{now.strftime('%Y%m%d')}_{uuid.uuid4().hex[:8]}"

    schedule_type = str(config.get("schedule_type") or "quarterly_25").strip()
    if schedule_type not in VALID_SCHEDULE_TYPES:
        schedule_type = "quarterly_25"

    threshold = float(config.get("high_value_threshold_usd", DEFAULT_HIGH_VALUE_THRESHOLD_USD))
    if threshold < 0:
        threshold = DEFAULT_HIGH_VALUE_THRESHOLD_USD

    counted_ids = set(str(x) for x in (config.get("counted_item_ids") or []) if x)
    skipped_ids = set(str(x) for x in (config.get("skipped_item_ids") or []) if x)
    hv_counted_period = set(str(x) for x in (config.get("high_value_counted_this_period") or []) if x)

    # Filter out demo coins or items without an ID
    eligible: List[Dict[str, Any]] = []
    for raw in coins:
        if not isinstance(raw, dict):
            continue
        if raw.get("is_demo") is True or raw.get("_demo") is True:
            continue
        cid = str(raw.get("id") or raw.get("coin_id") or "").strip()
        if not cid:
            continue
        item = dict(raw)
        item["id"] = cid
        eligible.append(item)

    total_eligible = len(eligible)
    if total_eligible == 0:
        return {
            "cycle_id": resolved_cycle_id,
            "cycle_year": resolved_year,
            "schedule_type": schedule_type,
            "status": "completed",
            "year_complete": True,
            "completion_message": "Your collection has no coins to check yet.",
            "created_at": now.isoformat(),
            "completed_at": now.isoformat(),
            "total_collection_size_at_start": 0,
            "selected_count": 0,
            "checked_count": 0,
            "found_count": 0,
            "discrepancy_count": 0,
            "skipped_count": 0,
            "groups": [],
            "pages": [],
            "attached_scans": [],
            "items": [],
        }

    # Partition high-value items when schedule is 'both_hv_monthly_rest_quarterly'
    hv_ids = {
        c["id"]
        for c in eligible
        if resolve_coin_effective_value_usd(c) >= threshold
    }

    selected_groups: List[Dict[str, Any]] = []
    selected_items: List[Dict[str, Any]] = []
    selected_coin_ids: set[str] = set()

    # 1. Under 'both_hv_monthly_rest_quarterly', select due high-value items monthly
    if schedule_type == "both_hv_monthly_rest_quarterly":
        due_hv = [
            c for c in eligible
            if c["id"] in hv_ids and c["id"] not in hv_counted_period
        ]
        hv_grouped: Dict[str, Tuple[str, str, List[Dict[str, Any]]]] = {}
        for c in due_hv:
            gk, glabel, fkind, _ = _primary_group_info(c)
            if gk not in hv_grouped:
                hv_grouped[gk] = (glabel, fkind, [])
            hv_grouped[gk][2].append(c)

        for gk in sorted(hv_grouped.keys()):
            glabel, fkind, members = hv_grouped[gk]
            hv_gk = f"hv::{gk}"
            reason = _format_pick_reason(
                glabel, fkind, len(members),
                is_high_value=True, threshold_usd=threshold,
            )
            coin_ids = [m["id"] for m in members]
            selected_groups.append({
                "group_key": hv_gk,
                "group_label": glabel,
                "pick_reason": reason,
                "skipped": False,
                "skip_reason": None,
                "is_high_value_group": True,
                "carried_over": False,
                "coin_ids": coin_ids,
            })
            for m in members:
                selected_items.append(_make_cycle_item(m, hv_gk, is_high_value=True))
                selected_coin_ids.add(m["id"])

    # 2. Standard rotation pool (excludes already counted in this cycle year)
    if schedule_type == "both_hv_monthly_rest_quarterly":
        std_eligible = [c for c in eligible if c["id"] not in hv_ids]
        rate = 0.25
    elif schedule_type == "monthly_10":
        std_eligible = eligible
        rate = 0.10
    else:
        std_eligible = eligible
        rate = 0.25

    uncounted_std = [
        c for c in std_eligible
        if c["id"] not in counted_ids and c["id"] not in selected_coin_ids
    ]

    if not uncounted_std and not selected_items:
        return {
            "cycle_id": resolved_cycle_id,
            "cycle_year": resolved_year,
            "schedule_type": schedule_type,
            "status": "completed",
            "year_complete": True,
            "completion_message": f"All {total_eligible} coins verified for this cycle year!",
            "created_at": now.isoformat(),
            "completed_at": now.isoformat(),
            "total_collection_size_at_start": total_eligible,
            "selected_count": 0,
            "checked_count": 0,
            "found_count": 0,
            "discrepancy_count": 0,
            "skipped_count": 0,
            "groups": [],
            "pages": [],
            "attached_scans": [],
            "items": [],
        }

    if uncounted_std:
        target = min(len(uncounted_std), max(1, math.ceil(len(std_eligible) * rate)))
        tolerance = min(5, math.ceil(target * 0.25))
        max_allowed = target + tolerance

        # 2a. Prioritize carried-over skipped items first (B-A2), grouped logically
        carried_coins = [c for c in uncounted_std if c["id"] in skipped_ids]
        regular_coins = [c for c in uncounted_std if c["id"] not in skipped_ids]

        std_picked_count = 0

        if carried_coins:
            carried_buckets: Dict[str, Tuple[str, str, List[Dict[str, Any]]]] = {}
            for c in carried_coins:
                gk, glabel, fkind, _ = _primary_group_info(c)
                if gk not in carried_buckets:
                    carried_buckets[gk] = (glabel, fkind, [])
                carried_buckets[gk][2].append(c)

            for gk in sorted(carried_buckets.keys()):
                glabel, fkind, members = carried_buckets[gk]
                sub_groups = _subdivide_large_group(gk, glabel, fkind, members, max_allowed)
                for s_gk, s_label, s_kind, s_dom, s_members in sub_groups:
                    if std_picked_count > 0 and std_picked_count + len(s_members) > max_allowed:
                        break
                    cg_key = f"carry::{s_gk}"
                    reason = _format_pick_reason(
                        s_label, s_kind, len(s_members),
                        dominant_series=s_dom, is_carried_over=True,
                    )
                    selected_groups.append({
                        "group_key": cg_key,
                        "group_label": s_label,
                        "pick_reason": reason,
                        "skipped": False,
                        "skip_reason": None,
                        "is_high_value_group": False,
                        "carried_over": True,
                        "coin_ids": [m["id"] for m in s_members],
                    })
                    for m in s_members:
                        selected_items.append(
                            _make_cycle_item(
                                m, cg_key,
                                is_high_value=(m["id"] in hv_ids),
                                carried_over=True,
                            )
                        )
                        selected_coin_ids.add(m["id"])
                    std_picked_count += len(s_members)

        # 2b. Fill remaining target using whole logical groups (B-A1)
        if std_picked_count < target and regular_coins:
            raw_buckets: Dict[str, Tuple[str, str, List[Dict[str, Any]]]] = {}
            for c in regular_coins:
                gk, glabel, fkind, _ = _primary_group_info(c)
                if gk not in raw_buckets:
                    raw_buckets[gk] = (glabel, fkind, [])
                raw_buckets[gk][2].append(c)

            candidate_groups: List[Tuple[str, str, str, str, List[Dict[str, Any]]]] = []
            for gk in sorted(raw_buckets.keys()):
                glabel, fkind, members = raw_buckets[gk]
                candidate_groups.extend(
                    _subdivide_large_group(gk, glabel, fkind, members, max_allowed)
                )

            # Sort: high-value groups first if high_value_enabled, then smallest fitting / deterministic
            hv_priority = bool(config.get("high_value_enabled", False))
            candidate_groups.sort(
                key=lambda g: (
                    0 if (hv_priority and any(m["id"] in hv_ids for m in g[4])) else 1,
                    len(g[4]),
                    g[0],
                )
            )

            used_group_indices: set[int] = set()
            while std_picked_count < target:
                remaining_needed = target - std_picked_count
                best_idx: Optional[int] = None
                best_score: Optional[Tuple[int, int, str]] = None

                for idx, (s_gk, s_label, s_kind, s_dom, s_members) in enumerate(candidate_groups):
                    if idx in used_group_indices:
                        continue
                    g_len = len(s_members)
                    if std_picked_count + g_len <= max_allowed:
                        # Prefer whole group closest to remaining_needed without exceeding max_allowed
                        fit_dist = abs(g_len - remaining_needed)
                        hv_rank = 0 if (hv_priority and any(m["id"] in hv_ids for m in s_members)) else 1
                        score = (hv_rank, fit_dist, s_gk)
                        if best_score is None or score < best_score:
                            best_score = score
                            best_idx = idx

                if best_idx is not None:
                    used_group_indices.add(best_idx)
                    s_gk, s_label, s_kind, s_dom, s_members = candidate_groups[best_idx]
                    reason = _format_pick_reason(
                        s_label, s_kind, len(s_members),
                        dominant_series=s_dom,
                    )
                    selected_groups.append({
                        "group_key": s_gk,
                        "group_label": s_label,
                        "pick_reason": reason,
                        "skipped": False,
                        "skip_reason": None,
                        "is_high_value_group": False,
                        "carried_over": False,
                        "coin_ids": [m["id"] for m in s_members],
                    })
                    for m in s_members:
                        selected_items.append(
                            _make_cycle_item(m, s_gk, is_high_value=(m["id"] in hv_ids))
                        )
                        selected_coin_ids.add(m["id"])
                    std_picked_count += len(s_members)
                else:
                    # If nothing picked yet (e.g., single indivisible group > max_allowed), take a slice of target
                    if std_picked_count == 0:
                        for idx, (s_gk, s_label, s_kind, s_dom, s_members) in enumerate(candidate_groups):
                            if idx in used_group_indices:
                                continue
                            slice_members = s_members[:target]
                            reason = _format_pick_reason(
                                s_label, s_kind, len(slice_members),
                                dominant_series=s_dom,
                            )
                            selected_groups.append({
                                "group_key": s_gk,
                                "group_label": s_label,
                                "pick_reason": reason,
                                "skipped": False,
                                "skip_reason": None,
                                "is_high_value_group": False,
                                "carried_over": False,
                                "coin_ids": [m["id"] for m in slice_members],
                            })
                            for m in slice_members:
                                selected_items.append(
                                    _make_cycle_item(m, s_gk, is_high_value=(m["id"] in hv_ids))
                                )
                                selected_coin_ids.add(m["id"])
                            std_picked_count += len(slice_members)
                            break
                    break

    # 3. Paginate with per-page compact QR tokens (B-A3)
    pages: List[Dict[str, Any]] = []
    if selected_items:
        total_pages = math.ceil(len(selected_items) / ITEMS_PER_PAGE)
        for p_idx in range(total_pages):
            page_num = p_idx + 1
            chunk = selected_items[p_idx * ITEMS_PER_PAGE : (p_idx + 1) * ITEMS_PER_PAGE]
            pages.append({
                "page_number": page_num,
                "total_pages": total_pages,
                "qr_token": f"numista:inv:v1:{resolved_cycle_id}:p{page_num}",
                "coin_ids": [it["coin_id"] for it in chunk],
            })

    return {
        "cycle_id": resolved_cycle_id,
        "cycle_year": resolved_year,
        "schedule_type": schedule_type,
        "status": "open",
        "year_complete": False,
        "completion_message": None,
        "created_at": now.isoformat(),
        "completed_at": None,
        "total_collection_size_at_start": total_eligible,
        "selected_count": len(selected_items),
        "checked_count": 0,
        "found_count": 0,
        "discrepancy_count": 0,
        "skipped_count": 0,
        "groups": selected_groups,
        "pages": pages,
        "attached_scans": [],
        "items": selected_items,
    }


# ── Skip Logic (B-A2) ─────────────────────────────────────────────────────────

def apply_cycle_skip(
    cycle: Dict[str, Any],
    config: Dict[str, Any],
    *,
    scope: str,
    target_id: Optional[str] = None,
    reason: Optional[str] = None,
) -> Tuple[Dict[str, Any], Dict[str, Any], List[str]]:
    """Applies single-item, whole-group, or whole-cycle skip without deleting coins.

    Skipped items are NOT added to counted_item_ids; they remain in skipped_item_ids
    with skip_count incremented so they carry over first on the next cycle.
    """
    if scope not in VALID_SKIP_SCOPES:
        raise HTTPException(
            status_code=400,
            detail=f"Invalid skip scope '{scope}'. Must be one of: item, group, cycle.",
        )

    clean_reason = (reason or "").strip()[:300] or None
    items = [dict(it) for it in (cycle.get("items") or [])]
    groups = [dict(g) for g in (cycle.get("groups") or [])]

    skipped_now: List[str] = []

    if scope == "item":
        if not target_id or not target_id.strip():
            raise HTTPException(status_code=400, detail="target_id (coin_id) is required for item skip.")
        tid = target_id.strip()
        found = False
        for it in items:
            if str(it.get("coin_id")) == tid:
                it["status"] = "skipped"
                it["skip_reason"] = clean_reason
                skipped_now.append(tid)
                found = True
                break
        if not found:
            raise HTTPException(status_code=404, detail="Coin not found in this checkup cycle.")

    elif scope == "group":
        if not target_id or not target_id.strip():
            raise HTTPException(status_code=400, detail="target_id (group_key) is required for group skip.")
        gkey = target_id.strip()
        matched_group = False
        for g in groups:
            if str(g.get("group_key")) == gkey:
                g["skipped"] = True
                g["skip_reason"] = clean_reason
                matched_group = True
        for it in items:
            if str(it.get("group_key")) == gkey and it.get("status") in (None, "", "pending", "skipped"):
                it["status"] = "skipped"
                it["skip_reason"] = clean_reason
                skipped_now.append(str(it.get("coin_id")))
        if not matched_group and not skipped_now:
            raise HTTPException(status_code=404, detail="Group not found in this checkup cycle.")

    elif scope == "cycle":
        for g in groups:
            g["skipped"] = True
            if clean_reason:
                g["skip_reason"] = clean_reason
        for it in items:
            if it.get("status") in (None, "", "pending", "skipped"):
                it["status"] = "skipped"
                it["skip_reason"] = clean_reason
                skipped_now.append(str(it.get("coin_id")))
        cycle["status"] = "skipped"

    # Update cycle counters
    cycle["items"] = items
    cycle["groups"] = groups
    cycle["skipped_count"] = sum(1 for it in items if it.get("status") == "skipped")

    # Update config: NEVER add skipped items to counted_item_ids; keep in skipped_item_ids
    counted_ids = [
        x for x in (config.get("counted_item_ids") or [])
        if str(x) not in set(skipped_now)
    ]
    skipped_list = list(config.get("skipped_item_ids") or [])
    existing_skipped = set(str(x) for x in skipped_list)
    for cid in skipped_now:
        if cid not in existing_skipped:
            skipped_list.append(cid)
            existing_skipped.add(cid)

    skip_counts = dict(config.get("skip_counts") or {})
    for cid in skipped_now:
        skip_counts[cid] = int(skip_counts.get(cid, 0) or 0) + 1

    config["counted_item_ids"] = counted_ids
    config["skipped_item_ids"] = skipped_list
    config["skip_counts"] = skip_counts

    return cycle, config, skipped_now


# ── QR Parsing, Auto-Orientation & Scan Validation (B-A4) ─────────────────────

def validate_scan_file(
    file_bytes: bytes,
    filename: Optional[str],
    content_type: Optional[str],
) -> Tuple[str, str]:
    """Validates scan size (<= 15 MB) and magic bytes; returns (mime_type, ext)."""
    if not file_bytes:
        raise HTTPException(status_code=400, detail="Uploaded scan file is empty.")
    if len(file_bytes) > MAX_SCAN_UPLOAD_BYTES:
        raise HTTPException(
            status_code=413,
            detail="Uploaded scan exceeds the 15 MB limit.",
        )

    # Magic-byte sniff first (authoritative, immune to spoofed headers)
    if file_bytes[:4] == b"%PDF":
        return "application/pdf", "pdf"
    if file_bytes[:8] == b"\x89PNG\r\n\x1a\n":
        return "image/png", "png"
    if file_bytes[:3] == b"\xff\xd8\xff":
        return "image/jpeg", "jpg"

    raise HTTPException(
        status_code=400,
        detail="Unsupported file format. Please upload a JPEG photo, PNG image, or PDF scan.",
    )


def parse_qr_payload(raw_qr: Optional[str]) -> Optional[Dict[str, Any]]:
    """Parses compact ('numista:inv:v1:<cid>:p<n>') or JSON QR payloads."""
    if not raw_qr or not isinstance(raw_qr, str):
        return None
    text = raw_qr.strip()
    m = _QR_COMPACT_RE.match(text)
    if m:
        return {
            "v": 1,
            "cid": m.group("cid"),
            "p": int(m.group("page")),
            "raw": text,
        }
    if text.startswith("{"):
        try:
            obj = json.loads(text)
            if isinstance(obj, dict) and obj.get("cid") and obj.get("p"):
                return {
                    "v": int(obj.get("v", 1)),
                    "cid": str(obj["cid"]),
                    "p": int(obj["p"]),
                    "tp": int(obj["tp"]) if obj.get("tp") else None,
                    "rows": list(obj.get("rows") or []),
                    "raw": text,
                }
        except Exception:
            return None
    return None


def decode_qr_and_orient(
    file_bytes: bytes,
    mime_type: str,
) -> Tuple[bytes, Optional[Dict[str, Any]], int]:
    """Detects per-page QR code, auto-rotating 0/90/180/270° if phone photo is rotated.

    Returns (oriented_bytes, parsed_qr_or_none, rotation_degrees_applied).
    """
    try:
        import cv2
        import numpy as np
    except Exception:
        return file_bytes, None, 0

    pil_img: Optional[Image.Image] = None
    is_pdf = mime_type == "application/pdf"
    if is_pdf:
        try:
            import fitz  # PyMuPDF

            doc = fitz.open(stream=file_bytes, filetype="pdf")
            if len(doc) > 0:
                pix = doc[0].get_pixmap(dpi=150)
                pil_img = Image.frombytes("RGB", [pix.width, pix.height], pix.samples)
            doc.close()
        except Exception:
            return file_bytes, None, 0
    else:
        try:
            pil_img = Image.open(io.BytesIO(file_bytes))
            pil_img = ImageOps.exif_transpose(pil_img).convert("RGB")
        except Exception:
            return file_bytes, None, 0

    if pil_img is None:
        return file_bytes, None, 0

    detector = cv2.QRCodeDetector()
    for angle in (0, 90, 180, 270):
        candidate = pil_img if angle == 0 else pil_img.rotate(angle, expand=True)
        arr = np.array(candidate)
        bgr = cv2.cvtColor(arr, cv2.COLOR_RGB2BGR)
        try:
            data, _, _ = detector.detectAndDecode(bgr)
        except Exception:
            data = ""
        parsed = parse_qr_payload(data)
        if parsed is not None:
            if is_pdf or angle == 0:
                return file_bytes, parsed, angle
            buf = io.BytesIO()
            fmt = "PNG" if mime_type == "image/png" else "JPEG"
            candidate.save(buf, format=fmt)
            return buf.getvalue(), parsed, angle

    return file_bytes, None, 0


# ── Privacy & Non-Training Enforcement (N1 + §2.8) ────────────────────────────

def strip_pii_text(text: str) -> str:
    """Scrubs any email address before sending OCR hints to Gemini or logging."""
    if not text:
        return ""
    return _EMAIL_RE.sub("[redacted]", text)


def classify_confidence(score: float) -> str:
    if score >= HIGH_CONFIDENCE_THRESHOLD:
        return "High"
    if score >= MEDIUM_CONFIDENCE_THRESHOLD:
        return "Medium"
    return "Low"


def _map_upstream_ai_error(exc: Exception, service_name: str) -> HTTPException:
    """Maps upstream Document AI / Vertex errors to deterministic HTTP status codes."""
    if isinstance(exc, HTTPException):
        return exc
    if isinstance(exc, TimeoutError) or "DeadlineExceeded" in type(exc).__name__ or "timeout" in str(exc).lower():
        return HTTPException(
            status_code=504,
            detail=f"{service_name} timed out while reading the count sheet. Please try again.",
        )
    status_code = getattr(exc, "code", None) or getattr(exc, "status_code", None)
    if callable(status_code):
        try:
            status_code = status_code()
        except Exception:
            status_code = None
    if status_code == 429 or "ResourceExhausted" in type(exc).__name__:
        return HTTPException(
            status_code=429,
            detail=f"{service_name} is temporarily busy. Please try again in a moment.",
        )
    if isinstance(status_code, int) and 400 <= status_code < 500:
        return HTTPException(
            status_code=502,
            detail=f"{service_name} rejected the scan payload (upstream {status_code}).",
        )
    return HTTPException(
        status_code=502,
        detail=f"{service_name} encountered an error reading the count sheet.",
    )


def call_document_ai_inventory_ocr(
    page_bytes: bytes,
    mime_type: str,
    *,
    docai_client: Any = None,
    processor_path: Optional[str] = None,
) -> str:
    """Calls GCP Document AI Enterprise OCR with explicit N1 non-training/zero-retention flags.

    - skip_human_review=True (never sends customer scans to human review queues)
    - imageless_mode=True (zero embedded image retention in Document AI output)
    - labels={"data_training": "disabled", "data_retention": "zero", "feature": "cyclic_inventory"}
    - metadata carries explicit no-train x-goog-api-client & x-goog-data-training markers
    - Bounded timeout (DOCUMENT_AI_TIMEOUT_SECONDS)
    - Zero PII in request, labels, metadata, or logs.
    """
    resolved_processor = processor_path or DEFAULT_INVENTORY_OCR_PROCESSOR
    client = docai_client or documentai.DocumentProcessorServiceClient(
        client_options={"api_endpoint": DOCUMENT_AI_API_ENDPOINT},
    )
    raw_doc = documentai.RawDocument(content=page_bytes, mime_type=mime_type)
    request = documentai.ProcessRequest(
        name=resolved_processor,
        raw_document=raw_doc,
        skip_human_review=True,
        imageless_mode=True,
        labels=dict(NO_TRAIN_LABELS),
    )
    metadata = (
        ("x-goog-api-client", NO_TRAIN_API_CLIENT_TAG),
        ("x-goog-data-training", "disabled"),
    )
    try:
        result = client.process_document(
            request=request,
            timeout=DOCUMENT_AI_TIMEOUT_SECONDS,
            metadata=metadata,
        )
        doc = getattr(result, "document", None)
        raw_text = getattr(doc, "text", "") or ""
        return strip_pii_text(raw_text)
    except Exception as exc:
        logger.warning("Document AI inventory OCR error: %s", type(exc).__name__)
        raise _map_upstream_ai_error(exc, "Document AI OCR") from exc


def call_gemini_inventory_reader(
    page_bytes: bytes,
    mime_type: str,
    *,
    page_number: int,
    row_tokens: List[str],
    ocr_text_hint: str,
    genai_client: Any,
    model_id: Optional[str] = None,
) -> List[Dict[str, Any]]:
    """Calls Vertex AI Gemini Flash with minimal payload and explicit N1 non-training flags.

    - Requires Vertex AI enterprise client (never consumer Gemini API where data could train)
    - Sends ONLY page bytes + minimal page/row layout hints + PII-scrubbed OCR text
    - ZERO email, name, address, or account IDs in prompt or logs
    - Sets cached_content=None, labels=NO_TRAIN_LABELS, and HttpOptions(timeout, NO_TRAIN_HTTP_HEADERS)
    """
    if genai_client is None:
        raise HTTPException(
            status_code=503,
            detail="AI scan reader is temporarily unavailable.",
        )

    # Enforce Vertex AI enterprise mode (N1): reject consumer API-key clients
    api_client = getattr(genai_client, "_api_client", None)
    vertexai_flag = getattr(genai_client, "vertexai", None)
    if vertexai_flag is None and api_client is not None:
        vertexai_flag = getattr(api_client, "vertexai", None)
    if vertexai_flag is False:
        raise HTTPException(
            status_code=500,
            detail="Scan reader requires Vertex AI enterprise mode (no-training guarantee).",
        )

    resolved_model = model_id or GEMINI_FLASH_MODEL
    safe_ocr_hint = strip_pii_text(ocr_text_hint)[:4000]

    # Minimal layout prompt — ONLY page number, opaque row tokens, and sanitized OCR text
    minimal_prompt = (
        "Read this filled physical count sheet page and return strict JSON.\n"
        f"Page number: {page_number}\n"
        f"Expected rows in order: {json.dumps(row_tokens)}\n"
        "For each row token return an object with:\n"
        '  {"row_token": "row_1", "status": "found"|"not_found"|"moved"|"", '
        '"conflicting_marks": bool, "condition_changed": bool, '
        '"handwritten_note": string, "confidence": 0.0-1.0}\n'
        "Return JSON: {\"rows\": [...]}.\n"
        "Rules:\n"
        "- If two status boxes are checked or crossed out ambiguously, set conflicting_marks=true and confidence<=0.40.\n"
        "- If handwriting is messy or unclear, set confidence<0.75.\n"
        "- Never invent values for blank rows.\n"
        f"OCR layout hint:\n{safe_ocr_hint}"
    )

    page_part = genai_types.Part.from_bytes(data=page_bytes, mime_type=mime_type)
    config_kwargs: Dict[str, Any] = {
        "temperature": 0.0,
        "response_mime_type": "application/json",
        "cached_content": None,
        "labels": dict(NO_TRAIN_LABELS),
        "http_options": genai_types.HttpOptions(
            timeout=GEMINI_TIMEOUT_MS,
            headers=dict(NO_TRAIN_HTTP_HEADERS),
        ),
    }
    thinking_cfg = gemini4_thinking_config(resolved_model, level="low")
    if thinking_cfg is not None:
        config_kwargs["thinking_config"] = thinking_cfg

    gen_config = genai_types.GenerateContentConfig(**config_kwargs)

    try:
        response = genai_client.models.generate_content(
            model=resolved_model,
            contents=[page_part, minimal_prompt],
            config=gen_config,
        )
        raw_text = (getattr(response, "text", None) or "").strip()
        if raw_text.startswith("```"):
            raw_text = re.sub(r"^```(?:json)?\s*|\s*```$", "", raw_text, flags=re.S)
        parsed = json.loads(raw_text) if raw_text else {}
        rows = parsed.get("rows") if isinstance(parsed, dict) else []
        if not isinstance(rows, list):
            return []
        return rows
    except json.JSONDecodeError:
        return []
    except Exception as exc:
        logger.warning("Vertex Gemini inventory reader error: %s", type(exc).__name__)
        raise _map_upstream_ai_error(exc, "Vertex AI Gemini reader") from exc


def normalize_extracted_rows(
    raw_rows: Sequence[Dict[str, Any]],
    page_coin_ids: Sequence[str],
) -> List[Dict[str, Any]]:
    """Aligns OCR/AI output to known page coin_ids and enforces confirmation flags."""
    by_token: Dict[str, Dict[str, Any]] = {}
    for idx, row in enumerate(raw_rows):
        if not isinstance(row, dict):
            continue
        tok = str(row.get("row_token") or f"row_{idx + 1}").strip()
        by_token[tok] = row

    results: List[Dict[str, Any]] = []
    for idx, coin_id in enumerate(page_coin_ids):
        tok = f"row_{idx + 1}"
        row = by_token.get(tok) or (raw_rows[idx] if idx < len(raw_rows) and isinstance(raw_rows[idx], dict) else {})
        raw_status = str(row.get("status") or "").strip().lower()
        if raw_status not in {"found", "not_found", "moved"}:
            raw_status = ""
        conflicting = bool(row.get("conflicting_marks", False))
        cond_changed = bool(row.get("condition_changed", False))
        note = strip_pii_text(str(row.get("handwritten_note") or "").strip())[:500]
        try:
            confidence = float(row.get("confidence", 0.0))
        except (TypeError, ValueError):
            confidence = 0.0
        confidence = max(0.0, min(1.0, confidence))

        if conflicting:
            confidence = min(confidence, 0.40)

        unreadable = any(
            marker in note.lower()
            for marker in ("[unreadable]", "[illegible]", "???")
        )
        if unreadable:
            confidence = min(confidence, 0.55)

        needs_confirmation = (
            confidence < HIGH_CONFIDENCE_THRESHOLD
            or conflicting
            or not raw_status
            or unreadable
        )

        # Determine proposed Morgan action type (high-confidence STILL becomes a proposal!)
        if raw_status == "not_found":
            proposed_action = "log_discrepancy_missing"
        elif raw_status == "moved":
            proposed_action = "update_storage_location"
        elif cond_changed:
            proposed_action = "update_condition_and_photo_retake"
        elif note:
            proposed_action = "update_personal_notes"
        else:
            proposed_action = "verify_found"

        results.append({
            "row_index": idx + 1,
            "row_token": tok,
            "coin_id": coin_id,
            "status": raw_status or "unreadable",
            "condition_changed": cond_changed,
            "handwritten_note": note,
            "confidence": round(confidence, 3),
            "confidence_label": classify_confidence(confidence),
            "conflicting_marks": conflicting,
            "needs_confirmation": needs_confirmation,
            "proposed_action_type": proposed_action,
            # Standing invariant: even high-confidence reads require explicit Accept!
            "requires_explicit_accept": True,
        })

    return results


def compute_missing_pages(
    cycle: Dict[str, Any],
    uploaded_page_numbers: Sequence[int],
) -> List[int]:
    """Returns sorted list of page numbers in cycle.pages not yet scanned."""
    expected = sorted(
        int(p.get("page_number"))
        for p in (cycle.get("pages") or [])
        if p.get("page_number") is not None
    )
    uploaded_set = {int(n) for n in uploaded_page_numbers if n is not None}
    return [p for p in expected if p not in uploaded_set]


# ── Shared Transactional Email Helper (§2.7) ──────────────────────────────────

async def dispatch_transactional_email(
    *,
    recipient_email: str,
    subject: str,
    html_body: str,
    text_body: str,
) -> Dict[str, Any]:
    """Shared transactional email helper reusing wishlist_email_service (fail-closed)."""
    provider = await send_wishlist_email(
        recipient_email=recipient_email,
        subject=subject,
        html_body=html_body,
        text_body=text_body,
    )
    return {
        "status": "sent",
        "provider": provider,
        "message_id": f"inv_{uuid.uuid4().hex[:12]}",
    }


def build_checkup_reminder_email(
    *,
    schedule_label: str,
    item_count: int,
    group_summary: str,
    app_url: str = "https://numista.ai/#/inventory",
) -> Tuple[str, str, str]:
    """Builds calm, 60+ friendly subject/HTML/text for opt-in checkup reminder."""
    subject = f"Time for your {schedule_label} — Numista.AI Collection Checkup"
    safe_group = group_summary or "your next scheduled group of coins"
    html_body = f"""<!DOCTYPE html>
<html><body style="margin:0;padding:24px;background:#F4F6F9;font-family:Arial,Helvetica,sans-serif;color:#0B1A2E;">
  <div style="max-width:620px;margin:0 auto;background:#FFFFFF;border:1px solid #D5DEEA;border-radius:12px;padding:28px;">
    <h1 style="margin:0 0 12px 0;font-size:24px;color:#0B1A2E;">Your {schedule_label} is Ready</h1>
    <p style="font-size:18px;line-height:1.5;margin:0 0 16px 0;">
      A small, easy checkup of <strong>{item_count}</strong> coin(s) ({safe_group}) is ready whenever you have a few calm minutes.
    </p>
    <p style="font-size:16px;line-height:1.5;margin:0 0 20px 0;color:#334155;">
      You can check items on screen, print a large-print Count Sheet, or snooze/skip this checkup anytime. Nothing in your collection is ever changed without your OK.
    </p>
    <p style="margin:24px 0;">
      <a href="{app_url}" style="display:inline-block;padding:14px 24px;background:#1D4F91;color:#FFFFFF;text-decoration:none;font-size:18px;font-weight:bold;border-radius:10px;">
        Open Collection Checkup
      </a>
    </p>
    <p style="font-size:14px;color:#64748B;margin-top:24px;">
      You are receiving this because you opted into Collection Checkup reminders in Numista.AI Settings.
    </p>
  </div>
</body></html>"""
    text_body = (
        f"Your {schedule_label} is ready in Numista.AI.\n"
        f"Items ready to verify: {item_count} ({safe_group}).\n"
        f"Open Collection Checkup: {app_url}\n\n"
        "You can snooze or skip anytime. Nothing in your collection ever changes without your OK."
    )
    return subject, html_body, text_body
