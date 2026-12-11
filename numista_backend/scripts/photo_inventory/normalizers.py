"""Deterministic normalizers and Firestore field update builders."""

from __future__ import annotations

import re
from typing import Any, Dict, List, Optional, Set, Tuple

from . import QR_PAYLOAD_RE

# Precedence mirrors CoinModel.fromMap (numista_mobile/lib/models/coin_model.dart:201-208)
NOTES_PRECEDENCE_KEYS: Tuple[str, ...] = (
    "Notes",
    "notes",
    "Personal Notes",
    "Personal Notes I",
    "personalNotes",
)

_SKU_FIELDS: Tuple[str, ...] = (
    "Retailer Item No.",
    "retailer_item_num",
    "item_number",
    "retailerItemNo",
    "Retailer/Website",
    "retailer",
    "Storage Location",
    "storage_location",
    "Personal Notes",
    "Personal Notes I",
    "Notes",
    "notes",
    "Original Description from source",
    "originalDescription",
    "import_source_metadata",
)

_SKU_PATTERNS: Tuple[re.Pattern[str], ...] = (
    re.compile(r"\bItem\s*#?:?\s*([A-Z]{1,4}\d+[A-Z0-9.-]*)", re.I),
    re.compile(r"\bBox\s+([A-Z]{1,4}\d+[A-Z0-9.-]*)", re.I),
    re.compile(r"\b(ST\d+[A-Z]?)\b", re.I),
    re.compile(r"\b(\d{3,5}\.[0-9A-Z]{2})\b", re.I),
)

_YEAR_MINT_RE = re.compile(r"^(\d{4}(?:-\d{4})?)\s*([A-WY-Z])$", re.I)

_MINT_MAP: Dict[str, str] = {
    "": "P",
    "P": "P",
    "PHILADELPHIA": "P",
    "PHILA": "P",
    "NONE": "P",
    "NO MINT MARK": "P",
    "S": "S",
    "SAN FRANCISCO": "S",
    "O": "O",
    "NEW ORLEANS": "O",
    "D": "D",
    "DENVER": "D",
    "CC": "CC",
    "CARSON CITY": "CC",
    "W": "W",
    "WEST POINT": "W",
}

_GRADE_MAP: Dict[str, str] = {
    "UNC": "UNC_60_BAND",
    "UNCIRCULATED": "UNC_60_BAND",
    "UNCIRCULATED60": "UNC_60_BAND",
    "MS60": "UNC_60_BAND",
    "BU": "UNC_60_BAND",
    "CHBU": "UNC_60_BAND",
    "CHOICEUNCIRCULATED": "MS63",
    "CHOICEUNCIRCULATED63": "MS63",
    "MS63": "MS63",
    "MS64": "MS64",
    "MS65": "MS65",
    "MS61": "MS61",
    "MS62": "MS62",
    "MS66": "MS66",
    "MS67": "MS67",
    "AU": "AU",
    "AU50": "AU50",
    "ABOUTUNCIRCULATED50": "AU50",
    "AU55": "AU55",
    "AU58": "AU58",
    "XF": "XF",
    "EF": "XF",
    "EXTREMELYFINE": "XF",
    "VF": "VF",
    "VERYFINE": "VF",
    "F": "F",
    "FINE": "F",
    "VG": "VG",
    "VERYGOOD": "VG",
    "G": "G",
    "GOOD": "G",
}

_RETAILER_ALIASES: Tuple[Tuple[str, str], ...] = (
    ("littleton", "littleton"),
    ("pcs", "pcs"),
    ("govmint", "govmint"),
    ("danbury", "danbury"),
    ("jp capital", "jp_capital"),
    ("us coin depot", "us_coin_depot"),
    ("nycc", "nycc"),
    ("new york coin", "nycc"),
    ("bradford", "bradford"),
    ("american historic", "american_historic"),
    ("premier", "premier"),
)


def canonicalize_box_id(raw: str) -> Tuple[str, str]:
    """
    Normalize any QR payload or folder/box string to (box_key, box_label).

    Examples:
        "NUMISTA:BOX:001" -> ("1", "Box 1")
        "NUMISTA:BOX:1"   -> ("1", "Box 1")
        "Box 007"         -> ("7", "Box 7")
        "004A"            -> ("004A", "Box 004A")
    """
    text = str(raw or "").strip()
    m = QR_PAYLOAD_RE.match(text.upper())
    if m:
        token = m.group(1)
    else:
        token = re.sub(r"^(?:NUMISTA:BOX:|BOX[\s_-]*)", "", text, flags=re.I).strip().upper()
    if not token:
        raise ValueError(f"Empty box identifier: {raw!r}")
    if token.isdigit():
        norm_num = str(int(token))
        return norm_num, f"Box {norm_num}"
    return token, f"Box {token}"


def split_year_mint(raw_year: Any, raw_mint: Any = "") -> Tuple[str, str]:
    """
    Split combined Year+Mint strings such as '2016S' -> ('2016', 'S'),
    matching CoinModel._splitYearMint (coin_model.dart:152-160).
    """
    year = str(raw_year or "").strip()
    mint = str(raw_mint or "").strip().upper()
    if mint:
        return year, mint
    m = _YEAR_MINT_RE.match(year)
    if m:
        return m.group(1), m.group(2).upper()
    return year, mint


def normalize_mint_for_match(mint_mark: Any, mint_facility: Any = "") -> str:
    """
    Comparison-only canonical mint code.
    NEVER use this return value to overwrite or invent a coin's Mint Mark / mint fields.
    """
    mm = str(mint_mark or "").strip().upper()
    mf = str(mint_facility or "").strip().upper()
    if mm in _MINT_MAP and mm != "":
        return _MINT_MAP[mm]
    if mf in _MINT_MAP:
        return _MINT_MAP[mf]
    if mm == "" and mf == "":
        return "P"
    return mm or mf


def extract_skus_from_text(text: Any) -> Set[str]:
    """Extract normalized SKU tokens from free text or retailer strings."""
    s = str(text or "").strip()
    if not s:
        return set()
    hits: Set[str] = set()
    for pat in _SKU_PATTERNS:
        for m in pat.finditer(s):
            tok = m.group(1).strip().upper().rstrip(".,;:")
            if tok:
                hits.add(tok)
    return hits


def extract_skus_from_doc(doc: Dict[str, Any]) -> Set[str]:
    """Collect all candidate SKUs across structured and prose fields of a Firestore doc."""
    skus: Set[str] = set()
    for field in _SKU_FIELDS:
        val = doc.get(field)
        if val is None:
            continue
        s = str(val).strip()
        if not s:
            continue
        if field in ("Retailer Item No.", "retailer_item_num", "item_number", "retailerItemNo"):
            clean = s.upper().rstrip(".,;:")
            if clean and clean not in ("NULL", "NONE", "N/A"):
                skus.add(clean)
        skus.update(extract_skus_from_text(s))
    return skus


def normalize_grade(raw: Any) -> str:
    """Normalize common grading strings into comparable bands without collapsing distinct MS tiers."""
    s = str(raw or "").strip()
    if not s or s.lower() in ("ungraded", "unknown", "none", "null", "raw"):
        return ""
    # Strip grading service prefix if embedded (e.g. "NGC MS 63" -> "MS63")
    cleaned = re.sub(r"^(?:PCGS|NGC|ANACS|ICG)\s+", "", s, flags=re.I)
    compact = re.sub(r"[^A-Z0-9]", "", cleaned.upper())
    return _GRADE_MAP.get(compact, compact)


def normalize_retailer(raw: Any) -> str:
    """Normalize retailer names (e.g. 'Littleton Coin Co. LLC' -> 'littleton')."""
    s = str(raw or "").strip().lower()
    if not s:
        return ""
    for substr, canonical in _RETAILER_ALIASES:
        if substr in s:
            return canonical
    return re.sub(r"\W+", "", s)


def normalize_holder(doc_or_text: Any) -> str:
    """Detect common holder / set / slab packaging descriptors."""
    if isinstance(doc_or_text, dict):
        parts = [
            str(doc_or_text.get("Holder Type", "") or ""),
            str(doc_or_text.get("holderType", "") or ""),
            str(doc_or_text.get("Storage Location", "") or ""),
            str(doc_or_text.get("Personal Notes", "") or ""),
            str(doc_or_text.get("import_source_metadata", "") or ""),
        ]
        s = " ".join(parts).lower()
    else:
        s = str(doc_or_text or "").lower()
    if not s.strip():
        return ""
    if "littleton" in s and ("box" in s or "display case" in s or "set" in s):
        return "littleton_box_set"
    if "gsa" in s:
        return "gsa_holder"
    if "slab" in s or "pcgs" in s or "ngc" in s or "anacs" in s:
        return "slab"
    if "2x2" in s or "flip" in s:
        return "flip"
    return ""


def disambiguate_design(
    denomination: Any = "",
    series: Any = "",
    description: Any = "",
    theme: Any = "",
    notes: Any = "",
) -> str:
    """
    Canonicalize coin/note/medal/stamp design key while preventing known collisions:
      - 'Walking Liberty' appears on American Silver Eagles AND Half Dollars.
      - 'America the Beautiful' items sometimes carry Denomination='Dollar'.
    """
    blob = " ".join(
        str(x or "") for x in (denomination, series, description, theme, notes)
    ).lower()
    if not blob.strip():
        return ""
    # Check Silver Eagle BEFORE Walking Liberty half dollar (HANDOFF §6)
    if "silver eagle" in blob or "american eagle" in blob or "ase" in re.findall(r"\b[a-z]+\b", blob):
        return "american_silver_eagle"
    if "america the beautiful" in blob or "national park" in blob or "atb" in re.findall(r"\b[a-z]+\b", blob):
        return "atb_quarter"
    if "morgan" in blob:
        return "morgan_dollar"
    if "peace" in blob and ("dollar" in blob or "$1" in blob):
        return "peace_dollar"
    if "walking liberty" in blob:
        return "walking_liberty_half"
    if "franklin" in blob:
        return "franklin_half"
    if "kennedy" in blob:
        return "kennedy_half"
    if "mercury" in blob or "winged liberty" in blob:
        return "mercury_dime"
    if "roosevelt" in blob:
        return "roosevelt_dime"
    if "buffalo" in blob or "indian head" in blob and "nickel" in blob:
        return "buffalo_nickel"
    if "silver certificate" in blob:
        return "silver_certificate"
    if "federal reserve note" in blob:
        return "federal_reserve_note"
    if "united states note" in blob or "legal tender" in blob:
        return "united_states_note"
    return re.sub(r"\W+", "_", f"{series}_{denomination}".strip().lower()).strip("_")


def build_storage_location_update(doc: Dict[str, Any], box_label: str) -> Dict[str, str]:
    """
    Idempotently prepend '<box_label> | ' to existing Storage Location (dual-write),
    preserving existing location strings such as 'Littleton Box ST609'.
    """
    existing = str(
        doc.get("Storage Location")
        if doc.get("Storage Location") not in (None, "", "null")
        else (doc.get("storage_location") or "")
    ).strip()
    if existing == "null":
        existing = ""

    prefix = f"{box_label} |"
    if not existing:
        new_loc = box_label
    elif existing == box_label or existing.startswith(prefix):
        new_loc = existing
    else:
        new_loc = f"{box_label} | {existing}"

    return {
        "Storage Location": new_loc,
        "storage_location": new_loc,
    }


def _append_tag_idempotent(existing_text: str, tag: str) -> str:
    clean = existing_text.strip()
    if tag in clean:
        return clean
    if not clean:
        return tag
    return f"{clean} | {tag}"


def build_notes_update(doc: Dict[str, Any], batch_label: str, box_label: str) -> Dict[str, str]:
    """
    Idempotently append '[Inventoried <batch_label> - <box_label>]' while respecting
    CoinModel.fromMap precedence (coin_model.dart:201-208):
        Notes -> notes -> Personal Notes -> Personal Notes I -> personalNotes

    CRITICAL (GEM Minor #1): Check `key in doc and doc[key] is not None` instead of
    truthiness so an empty-string `Notes: ""` or `notes: ""` cannot shadow
    `Personal Notes` under Dart's `??` operator.
    """
    tag = f"[Inventoried {batch_label} - {box_label}]"

    # Find highest-precedence non-null key that Dart's `??` will read first
    active_key: Optional[str] = None
    for key in NOTES_PRECEDENCE_KEYS:
        if key in doc and doc[key] is not None:
            active_key = key
            break

    # Resolve best existing prose to preserve if active_key was empty string ""
    base_prose = ""
    if active_key is not None and str(doc[active_key]).strip():
        base_prose = str(doc[active_key]).strip()
    else:
        for key in NOTES_PRECEDENCE_KEYS:
            val = doc.get(key)
            if val is not None and str(val).strip():
                base_prose = str(val).strip()
                break

    updated_prose = _append_tag_idempotent(base_prose, tag)

    updates: Dict[str, str] = {
        "Personal Notes": updated_prose,
        "Personal Notes I": updated_prose,
    }
    if active_key is not None and active_key not in ("Personal Notes", "Personal Notes I"):
        # Update the shadowing key directly (e.g., Notes="" or notes="") so Dart reads it!
        updates[active_key] = updated_prose
    return updates
