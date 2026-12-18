"""item_state.py: item-state helpers shared by the readers of users/{uid}/coins (PLAN v1.2, R3).

Mark Sold, never delete: a sold item keeps its doc with status == "sold". The doc is a record, not part of
the owned collection, so every reader that counts, values, de-duplicates, reports on or clears the
collection must skip it. Sold is keyed on `status` (never `transferStatus`, which moves to "pending"
while a buyer transfer is open).

Kept free of heavy imports so it can be imported anywhere.
"""
from typing import Any, Dict, Iterable, Iterator


def is_sold_item(data: Dict[str, Any]) -> bool:
    return str((data or {}).get("status") or "").strip().lower() == "sold"


def is_voided_item(data: Dict[str, Any]) -> bool:
    """True when a document was voided or undone and must be excluded from active views/counts."""
    d = data or {}
    status = str(d.get("status") or "").strip().lower()
    if status in ("voided", "undone"):
        return True
    return bool(
        d.get("voided") is True
        or d.get("is_voided") is True
        or d.get("undone") is True
    )


def is_transferred_item(data: Dict[str, Any]) -> bool:
    """True only after a transfer completes ('transferred'). 'pending' stays active per R3."""
    return str((data or {}).get("transferStatus") or "").strip().lower() == "transferred"


def is_supply_item(data: Dict[str, Any]) -> bool:
    """True when a document is collector supplies rather than an owned collectible."""
    d = data or {}
    if d.get("is_supply") is True:
        return True
    item_type = str(d.get("item_type") or d.get("Item Type") or "").strip().lower()
    return item_type == "supply"


def is_inactive_item(data: Dict[str, Any]) -> bool:
    """True for Sold, voided, undone, or transferred items that are not active inventory."""
    return is_sold_item(data) or is_voided_item(data) or is_transferred_item(data)


def is_excluded_from_active_collection(data: Dict[str, Any]) -> bool:
    """Canonical KMA3 exclusion predicate matching Dart isExcludedFromActiveCollection."""
    return is_inactive_item(data) or is_supply_item(data)


def unsold_docs(docs: Iterable[Any]) -> Iterator[Any]:
    """Filter Firestore snapshots, dropping Sold, voided, undone, and transferred items."""
    for doc in docs:
        if not is_inactive_item(doc.to_dict() or {}):
            yield doc


def active_collection_docs(docs: Iterable[Any]) -> Iterator[Any]:
    """Filter Firestore snapshots using the full canonical KMA3 active-collection contract."""
    for doc in docs:
        if not is_excluded_from_active_collection(doc.to_dict() or {}):
            yield doc
