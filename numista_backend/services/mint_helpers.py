"""
Centralized two-field mint helpers (`mint` facility + `mint_mark` on-coin mark).

Implements the canonical normalization rules and dual-key readers defined in
PLAN_TWO_FIELD_MINT_MODEL_v3.0.md (§2.3, §3.2).
"""

from __future__ import annotations

import re
from typing import Any, Optional

_DIRTY_PLACEHOLDERS = frozenset({"none", "(none)", "null", "n/a", "nan"})
_PHILLY_TEXT_ALIASES = frozenset({"philadelphia"})
_BARE_NMM_TOKENS = frozenset({
    "nmm",
    "no mint mark",
    "no mint mark on coin",
    "no mint mark on specimen",
})
_SYNTHETIC_NMM_TO_FACILITY = {
    "nmm (p)": "Philadelphia",
    "none (p)": "Philadelphia",
    "philadelphia (nmm)": "Philadelphia",
    "philadelphia — nmm (p)": "Philadelphia",
    "philadelphia - nmm (p)": "Philadelphia",
    "nmm (w)": "West Point",
    "west point (nmm)": "West Point",
    "west point — nmm (w)": "West Point",
    "nmm (s)": "San Francisco",
    "san francisco (nmm)": "San Francisco",
    "san francisco — nmm (s)": "San Francisco",
    "nmm (d)": "Denver",
    "denver (nmm)": "Denver",
    "denver — nmm (d)": "Denver",
    "nmm (o)": "New Orleans",
    "new orleans (nmm)": "New Orleans",
    "nmm (cc)": "Carson City",
    "carson city (nmm)": "Carson City",
    "nmm (c)": "Charlotte",
    "charlotte (nmm)": "Charlotte",
    "nmm (d - dahlonega)": "Dahlonega",
    "nmm (m)": "Manila",
    "nmm (m - manila)": "Manila",
}
_TRUSTED_FACILITY_PREFIXES = {
    "philadelphia": ("Philadelphia", "P", "NMM (P)", "NMM (P)"),
    "west point": ("West Point", "W", "NMM (W)", "NMM (W)"),
    "san francisco": ("San Francisco", "S", "NMM (S)", "NMM (S)"),
    "denver": ("Denver", "D", "NMM (D)", "NMM (D)"),
    "new orleans": ("New Orleans", "O", "NMM (O)", "NMM (O)"),
    "carson city": ("Carson City", "CC", "NMM (CC)", "NMM (CC)"),
    "charlotte": ("Charlotte", "C", "NMM (C)", "NMM (C)"),
    "dahlonega": ("Dahlonega", "D", "NMM (D - Dahlonega)", "NMM (D)"),
    "manila": ("Manila", "M", "NMM (M - Manila)", "NMM (M)"),
}
_SINGLE_CHAR_MINT_CODES = frozenset({"p", "d", "s", "o", "w", "c", "m"})
_FACILITY_NAMES = {
    "denver": "Denver",
    "san francisco": "San Francisco",
    "west point": "West Point",
    "new orleans": "New Orleans",
    "carson city": "Carson City",
    "charlotte": "Charlotte",
    "dahlonega": "Dahlonega",
    "manila": "Manila",
}
_US_COUNTRIES = frozenset({"usa", "us", "united states", ""})
_YEAR_RE = re.compile(r"^(\d{4})")


def _is_synthetic_nmm_token(raw: str) -> bool:
    lower = raw.strip().lower()
    return lower in _BARE_NMM_TOKENS or lower in _SYNTHETIC_NMM_TO_FACILITY


def _parse_synthetic_nmm_facility(raw: str) -> str | None:
    return _SYNTHETIC_NMM_TO_FACILITY.get(raw.strip().lower())


def _match_trusted_facility(mint_facility: str) -> tuple[str, str, str, str] | None:
    s = _clean_str(mint_facility).lower()
    if not s:
        return None
    if any(
        bad in s
        for bad in (" and ", " & ", "/", "multiple", "private", "contractor", "confederacy", "assay office")
    ):
        return None
    for k, vals in _TRUSTED_FACILITY_PREFIXES.items():
        if s == k or s == f"{k} mint" or s.startswith(f"{k} (") or s.startswith(f"{k} mint ("):
            return vals
    return None


def trusted_nmm_label_for_facility(mint_facility: str, compact: bool = False) -> str | None:
    """Return 'NMM (<fac>)' if mint_facility is an unambiguous single U.S. Mint, else None."""
    match = _match_trusted_facility(mint_facility)
    if match is None:
        return None
    return match[3] if compact else match[2]


def _clean_str(val: Any) -> str:
    if val is None:
        return ""
    return str(val).strip()


def _parse_int_year(year: Any) -> int | None:
    s = _clean_str(year)
    if not s:
        return None
    m = _YEAR_RE.match(s)
    if not m:
        return None
    try:
        return int(m.group(1))
    except ValueError:
        return None


def read_mint_mark(doc: dict[str, Any] | None) -> str:
    """
    Dual-key reader for on-coin mint mark.
    Priority: `mint_mark` -> `Mint Mark` -> `mintMark` -> `MintMark`.
    Sanitizes dirty placeholder strings ("none", "(none)", "null", "n/a",
    "nmm", "no mint mark", "philadelphia") to "".
    """
    if not doc:
        return ""
    if "mint_mark" in doc and doc["mint_mark"] is not None:
        raw = str(doc["mint_mark"]).strip()
    else:
        raw = ""
        for key in ("Mint Mark", "mintMark", "MintMark"):
            val = doc.get(key)
            if val is not None and str(val).strip() != "":
                raw = str(val).strip()
                break
    if not raw:
        return ""
    lower = raw.lower()
    if (
        lower in _DIRTY_PLACEHOLDERS
        or lower in _PHILLY_TEXT_ALIASES
        or _is_synthetic_nmm_token(lower)
    ):
        return ""
    return raw.upper()


def read_mint_facility(doc: dict[str, Any] | None) -> str:
    """
    Dual-key reader for mint facility.
    Priority: `mint` -> `mint_facility` -> `Mint` -> `Mint Facility`.
    Returns "" if absent or placeholder.
    """
    if not doc:
        return ""
    for key in ("mint", "mint_facility", "Mint", "Mint Facility"):
        val = doc.get(key)
        if val is not None:
            s = str(val).strip()
            if s and s.lower() not in _DIRTY_PLACEHOLDERS:
                return s
    return ""


def is_west_point_nmm(
    year: str = "",
    series: str = "",
    denomination: str = "",
    variety: str = "",
    strike_type: str = "",
    retailer_item_no: str = "",
    country: str = "United States",
) -> bool:
    """Exact programmatic implementation of Table §2.3 Rule 9."""
    is_us = _clean_str(country).lower() in _US_COUNTRIES
    if not is_us:
        return False

    item_no_upper = _clean_str(retailer_item_no).upper()
    if item_no_upper in {"26XE", "26XH"}:
        return True

    year_str = _clean_str(year)
    series_or_denom_lower = f"{_clean_str(series).lower()} {_clean_str(denomination).lower()}"
    strike_lower = _clean_str(strike_type).lower()
    variety_lower = _clean_str(variety).lower()

    return (
        year_str == "2026"
        and ("morgan" in series_or_denom_lower or "peace" in series_or_denom_lower)
        and (
            "enhanced" in strike_lower
            or "enhanced" in variety_lower
            or strike_lower == "eu"
            or variety_lower == "eu"
        )
    )


def resolve_two_field_mint(
    raw_mint_mark: str = "",
    raw_mint: str = "",
    year: str = "",
    series: str = "",
    denomination: str = "",
    country: str = "United States",
    variety: str = "",
    strike_type: str = "",
    metal_content: str = "",
    retailer_item_no: str = "",
    catalog_philly_nmm: bool = False,
) -> tuple[str, str, int]:
    """
    Returns (mint_facility, mint_mark, rule_id) per Table §2.3 (rule_id in 1..11).
    Never invents an on-coin mint mark when none is present.
    """
    country_clean = _clean_str(country)
    is_us = country_clean.lower() in _US_COUNTRIES
    int_year = _parse_int_year(year)

    raw_mm_clean = _clean_str(raw_mint_mark)
    raw_mm_lower = raw_mm_clean.lower()
    raw_mint_clean = _clean_str(raw_mint)
    if raw_mint_clean.lower() in _DIRTY_PLACEHOLDERS:
        raw_mint_clean = ""

    synthetic_facility = _parse_synthetic_nmm_facility(raw_mm_lower)
    if raw_mm_lower in _DIRTY_PLACEHOLDERS:
        mm = ""
    elif raw_mm_lower in _FACILITY_NAMES:
        # Facility name typed into the mark field (e.g. "Denver"): it is a facility,
        # not an on-coin mark.
        mm = ""
        if not raw_mint_clean:
            raw_mint_clean = _FACILITY_NAMES[raw_mm_lower]
    elif synthetic_facility is not None:
        mm = ""
        if is_us and not raw_mint_clean:
            raw_mint_clean = synthetic_facility
    elif raw_mm_lower in _BARE_NMM_TOKENS:
        # Bare NMM never guesses Philadelphia on its own; Rules 9-10 inspect metadata.
        mm = ""
    elif raw_mm_lower in _PHILLY_TEXT_ALIASES:
        mm = ""
        if is_us and not raw_mint_clean:
            raw_mint_clean = "Philadelphia"
    else:
        mm = raw_mm_clean.upper()

    if is_us:
        if mm == "P":
            return ("Philadelphia", "P", 1)
        if mm == "D" and int_year is not None and 1838 <= int_year <= 1861:
            return ("Dahlonega", "D", 2)
        if mm == "D" and (int_year is None or int_year >= 1906):
            return ("Denver", "D", 3)
        if mm == "C" and int_year is not None and 1838 <= int_year <= 1861:
            return ("Charlotte", "C", 4)
        if mm == "S":
            return ("San Francisco", "S", 5)
        if mm == "W":
            return ("West Point", "W", 6)
        if mm == "O":
            return ("New Orleans", "O", 7)
        if mm == "CC":
            return ("Carson City", "CC", 8)

    if mm == "":
        # Rule 9: West Point NMM
        if is_west_point_nmm(
            year=year,
            series=series,
            denomination=denomination,
            variety=variety,
            strike_type=strike_type,
            retailer_item_no=retailer_item_no,
            country=country,
        ):
            return ("West Point", "", 9)

        # Rule 10: Philadelphia NMM
        if is_us:
            series_or_denom_lower = f"{_clean_str(series).lower()} {_clean_str(denomination).lower()}"
            strike_lower = _clean_str(strike_type).lower()
            variety_lower = _clean_str(variety).lower()
            metal_lower = _clean_str(metal_content).lower()
            item_no_upper = _clean_str(retailer_item_no).upper()

            is_war_nickel_ambiguous = (
                int_year is not None
                and 1942 <= int_year <= 1945
                and any(k in series_or_denom_lower for k in ("nickel", "jefferson", "5c", "5 cent"))
                and ("war" in variety_lower or "silver" in metal_lower or int_year >= 1943)
            )
            pre_1980_philly_nmm = (
                int_year is not None and int_year <= 1979 and not is_war_nickel_ambiguous
            )
            strike_or_variety_philly_nmm = (
                any(tok in strike_lower or tok in variety_lower for tok in ("reverse proof", "congratulations"))
                or (
                    strike_lower in {"proof", "pr", "pf"}
                    and (int_year is None or int_year <= 1964 or item_no_upper in {"26XF", "26XL", "26RF"})
                )
            )
            explicit_philly_facility = raw_mint_clean.lower() == "philadelphia"

            if (
                catalog_philly_nmm
                or explicit_philly_facility
                or pre_1980_philly_nmm
                or strike_or_variety_philly_nmm
            ):
                return ("Philadelphia", "", 10)

    # Rule 11: Non-US coin or US coin with insufficient/ambiguous metadata.
    # F1 fix: preserve any facility already on the document (never blank it).
    return (raw_mint_clean, mm, 11)


def build_mint_write_fields(
    raw_mint_mark: str = "",
    raw_mint: str = "",
    **ctx: Any,
) -> dict[str, str]:
    """Transitional dual-write payload for new coin documents (F2).

    Returns ``{"mint", "mint_mark", "Mint Mark"}``. The legacy ``"Mint Mark"`` key
    is kept until Phase 7 prune; remove it from this helper at that point.
    """
    facility, mark, _ = resolve_two_field_mint(
        raw_mint_mark=raw_mint_mark, raw_mint=raw_mint, **ctx
    )
    return {"mint": facility, "mint_mark": mark, "Mint Mark": mark}


def apply_imported_mint_fields(doc: dict[str, Any]) -> dict[str, Any]:
    """Normalize a spreadsheet/CSV import row in place (F2 import mapping).

    A raw ``"Mint"`` column may hold a facility name ("Denver", "Royal Canadian
    Mint") or a mark letter ("D"); route by value so a facility never lands in
    ``Mint Mark``. Writes ``mint`` + ``mint_mark`` and the transitional legacy
    ``Mint Mark`` (remove at Phase 7). Idempotent.
    """
    raw_mint = _clean_str(doc.pop("Mint", ""))
    mark = read_mint_mark(doc)
    facility = read_mint_facility(doc)
    if raw_mint:
        if len(raw_mint) <= 2 and not mark:
            mark = raw_mint.upper()
        elif not facility:
            facility = raw_mint
    new_mint, new_mark, _ = resolve_two_field_mint(
        raw_mint_mark=mark,
        raw_mint=facility,
        year=_clean_str(doc.get("Year") or doc.get("year")),
        series=_clean_str(doc.get("Program/Series") or doc.get("program_series")),
        denomination=_clean_str(doc.get("Denomination") or doc.get("denomination")),
        country=_clean_str(doc.get("Country") or doc.get("country")) or "United States",
        variety=_clean_str(doc.get("Variety") or doc.get("variety")),
        strike_type=_clean_str(doc.get("Strike Type") or doc.get("strike_type")),
        metal_content=_clean_str(doc.get("Metal Content") or doc.get("metal_content")),
        retailer_item_no=_clean_str(doc.get("Retailer Item No.")),
    )
    doc["mint"] = new_mint
    doc["mint_mark"] = new_mark
    doc["Mint Mark"] = new_mark
    return doc

def format_mint_mark_for_display(
    mint: str,
    mint_mark: str,
    compact: bool = False,
    known_no_mint_mark: bool = False,
) -> str:
    """
    Display formatter (1:1 parity with Dart MintHelpers.formatMintMarkForDisplay):
    - Physical mint_mark -> uppercase mark (e.g. 'S', 'D', 'CC', 'P')
    - Empty mint_mark + unambiguous US Mint facility -> 'NMM (<fac>)' (e.g. 'NMM (P)', 'NMM (W)')
    - Empty mint_mark + verified no-mint-mark + unknown/private/multi-mint facility -> 'NMM'
    - Otherwise -> ''
    """
    raw_mm = _clean_str(mint_mark)
    if raw_mm and not _is_synthetic_nmm_token(raw_mm) and raw_mm.lower() not in _DIRTY_PLACEHOLDERS:
        return raw_mm.upper()
    effective_facility = _clean_str(mint) or (_parse_synthetic_nmm_facility(raw_mm) or "")
    facility_nmm = trusted_nmm_label_for_facility(effective_facility, compact=compact)
    if facility_nmm is not None:
        return facility_nmm
    if known_no_mint_mark or _is_synthetic_nmm_token(raw_mm):
        return "NMM"
    return ""


def format_mint_facility_and_mark(
    mint: str,
    mint_mark: str,
    known_no_mint_mark: bool = False,
) -> str:
    """Human-readable combined display, e.g. 'Philadelphia — NMM (P)' or 'Denver (D)'."""
    facility = _clean_str(mint)
    raw_mm = _clean_str(mint_mark)
    is_synth = _is_synthetic_nmm_token(raw_mm)
    mm = "" if (not raw_mm or is_synth or raw_mm.lower() in _DIRTY_PLACEHOLDERS) else raw_mm.upper()
    if facility and mm:
        return f"{facility} ({mm})"
    facility_nmm = trusted_nmm_label_for_facility(facility)
    if facility_nmm is not None:
        return f"{facility} — {facility_nmm}"
    if known_no_mint_mark or is_synth:
        return f"{facility} — NMM" if facility else "NMM"
    if facility:
        return facility
    return mm


def mint_search_tokens(
    mint: str,
    mint_mark: str,
    known_no_mint_mark: bool = False,
) -> set[str]:
    """Normalized lowercase search tokens matching Dart MintHelpers.mintSearchTokens."""
    tokens: set[str] = set()
    raw_mm = _clean_str(mint_mark)
    mm_clean = (
        ""
        if (not raw_mm or _is_synthetic_nmm_token(raw_mm) or raw_mm.lower() in _DIRTY_PLACEHOLDERS)
        else raw_mm.upper()
    )
    fac_match = _match_trusted_facility(mint)

    if mm_clean:
        low = mm_clean.lower()
        tokens.add(low)
        tokens.add(f"({low})")
        if fac_match is not None:
            canon = fac_match[0].lower()
            tokens.add(canon)
            tokens.update(w for w in canon.split(" ") if w)
        return tokens

    if fac_match is not None:
        canon, code, full_disp, compact_disp = fac_match
        code_low = code.lower()
        canon_low = canon.lower()
        tokens.update({
            "nmm",
            "no mint mark",
            full_disp.lower(),
            compact_disp.lower(),
            code_low,
            f"({code_low})",
            canon_low,
            *(w for w in canon_low.split(" ") if w),
        })
        return tokens

    if known_no_mint_mark or _is_synthetic_nmm_token(raw_mm):
        tokens.update({"nmm", "no mint mark"})
    return tokens


def query_docs_by_mint_mark(
    base_query,
    mint_mark: str,
    limit: Optional[int] = None,
) -> list:
    """
    Transitional Firestore query helper for mint_mark (canonical) with fallback
    to legacy 'Mint Mark' so both pre- and post-Phase 7 documents are matched.

    Uses two-step equality queries instead of a cross-field Filter.or_ to avoid
    requiring new multi-field composite Firestore indexes.
    When mint_mark is empty, checks both "" and None on each field.
    """
    mm = _clean_str(mint_mark)
    values = ["", None] if mm == "" else [mm]
    results = []
    seen_ids = set()

    for field_name in ("mint_mark", "Mint Mark"):
        for val in values:
            q = base_query.where(field_name, "==", val)
            if limit is not None:
                remaining = limit - len(results)
                if remaining <= 0:
                    return results
                q = q.limit(remaining)
            for doc in q.get():
                doc_id = getattr(doc, "id", None)
                if doc_id is not None:
                    if doc_id in seen_ids:
                        continue
                    seen_ids.add(doc_id)
                results.append(doc)
                if limit is not None and len(results) >= limit:
                    return results
    return results
