"""Import-quality helpers for CSV and invoice commits.

User notes stay in their own field. A dollar sign in a denomination or name
is kept. Placeholder invoice dashes are stored as null.
"""

from __future__ import annotations

import re
from typing import Any, Dict, Optional

_NOTE_KEYS = (
    "notes",
    "personal_notes",
    "personal notes",
    "personal notes i",
    "user_notes",
)

_INVOICE_KEYS = (
    "invoice_number",
    "retailer invoice #",
    "retailer_invoice_num",
    "retailerinvoiceno",
    "invoice number",
)

_NAME_KEYS = (
    "name",
    "denomination",
    "theme_subject",
    "theme/subject",
    "description",
    "program_series",
)


def _norm_key(key: str) -> str:
    return str(key).strip().lower().replace("_", " ")


def blank_invoice_placeholder(value: Any) -> Optional[str]:
    """Return None for empty values and for stored dash placeholders."""
    if value is None:
        return None
    text = str(value).strip()
    if not text:
        return None
    compact = re.sub(r"\s+", "", text).lower()
    if compact in {"&mdash;", "&amp;mdash;"}:
        return None
    if text in {"\u2014", "\u2013"}:
        return None
    return text


def preserve_dollar_text(original: Any, current: Any = None) -> str:
    """Keep a dollar sign that was in the user's text."""
    raw = "" if original is None else str(original)
    now = raw if current is None else str(current)
    if "$" in raw and "$" not in now:
        return raw.strip()
    return now


def preserve_user_notes(coin: Dict[str, Any]) -> Dict[str, Any]:
    """Copy the user's notes into user_notes and do not append generated text."""
    out = dict(coin)
    user_notes = ""
    for key, value in list(out.items()):
        if _norm_key(key) in {k.replace("_", " ") for k in _NOTE_KEYS} or _norm_key(key) in _NOTE_KEYS:
            text = "" if value is None else str(value).strip()
            if text and not user_notes:
                user_notes = text
    if user_notes:
        out["user_notes"] = user_notes
        out["personal_notes"] = user_notes
    return out


def sanitize_invoice_fields(coin: Dict[str, Any]) -> Dict[str, Any]:
    out = dict(coin)
    for key in list(out.keys()):
        folded = _norm_key(key).replace(" ", "")
        spaced = _norm_key(key)
        if folded in {k.replace(" ", "").replace("_", "") for k in _INVOICE_KEYS} or spaced in _INVOICE_KEYS or key in _INVOICE_KEYS:
            cleaned = blank_invoice_placeholder(out.get(key))
            if cleaned is None:
                out.pop(key, None)
            else:
                out[key] = cleaned
    return out


def keep_dollars_in_names(coin: Dict[str, Any], raw: Optional[Dict[str, Any]] = None) -> Dict[str, Any]:
    out = dict(coin)
    source = raw or coin
    for key in list(out.keys()):
        if _norm_key(key) in {k.replace("_", " ") for k in _NAME_KEYS} or key in _NAME_KEYS:
            original = source.get(key, out.get(key))
            out[key] = preserve_dollar_text(original, out.get(key))
    return out


def finalize_import_coin(coin: Dict[str, Any], raw: Optional[Dict[str, Any]] = None) -> Dict[str, Any]:
    """Last step before a spreadsheet row is staged or committed."""
    out = keep_dollars_in_names(coin, raw)
    out = preserve_user_notes(out)
    out = sanitize_invoice_fields(out)
    return out


def import_destination(item_type: Any) -> str:
    """Which collection a new import belongs in. Does not move old records."""
    kind = str(item_type or "coin").strip().lower()
    if kind == "paper_currency":
        return "currency"
    if kind in {"medal", "token", "bar", "exonumia", "other"}:
        return "world_items"
    return "coins"
