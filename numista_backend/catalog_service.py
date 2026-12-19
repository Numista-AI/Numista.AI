"""
catalog_service.py
------------------
Catalog read helpers, guest anti-scraping guards, personal photo toggle, and the
transactional collection-add contract (Plan.v2.1 3.1-3.3).

`add_catalog_item_in_txn` and `toggle_personal_photo_in_txn` are deliberately written
against a minimal transaction/db interface (`tx.get`, `tx.create`, `tx.update`,
`db.collection(...)`), so the exact same logic is unit-tested with an in-memory fake
and executed in production under `google.cloud.firestore.transactional`.
"""

import json
import os
import time
from datetime import datetime, timezone
from typing import Any, Callable, Dict, List, Optional

import catalog_store
from catalog_models import build_catalog_snapshot
from catalog_nac1 import KIND_TO_COLLECTION, validate_nac1

CATALOG_COLLECTION = "us_numismatics_catalog"
USER_COLLECTIONS = ("coins", "currency", "world_items")
# Free-tier item limit (Guest tier retired 25 Nov 2026; Free tier cap = 10 items).
FREE_TRIAL_ITEM_LIMIT = 10  # = TIER_COIN_LIMITS["free"]
_FIXTURE_PATH = os.path.join(os.path.dirname(__file__), "data", "catalog_dev_fixture.json")

# In-memory unauthenticated public-browse search sliding-window rate limiter
_guest_search_buckets: Dict[str, List[float]] = {}
GUEST_SEARCH_LIMIT_PER_MIN = 30


class CatalogError(Exception):
    """Business-rule failure carrying an HTTP status + machine-readable code."""

    def __init__(self, status_code: int, code: str, extra: Optional[dict] = None):
        super().__init__(code)
        self.status_code = status_code
        self.code = code
        self.extra = extra or {}


def reset_guest_rate_limits() -> None:
    """Clear guest rate-limit buckets (used by unit tests)."""
    _guest_search_buckets.clear()


def check_guest_search_rate_limit(
    client_id: str,
    limit: int = GUEST_SEARCH_LIMIT_PER_MIN,
    window_sec: float = 60.0,
    now_ts: Optional[float] = None,
) -> None:
    """Enforce guest search rate limit (Founder Q4: Guest search rate-limited)."""
    now = now_ts if now_ts is not None else time.time()
    key = (client_id or "anonymous").strip() or "anonymous"
    bucket = [t for t in _guest_search_buckets.get(key, []) if now - t < window_sec]
    if len(bucket) >= limit:
        _guest_search_buckets[key] = bucket
        raise CatalogError(429, "GUEST_SEARCH_RATE_LIMIT_EXCEEDED", {"limit_per_min": limit})
    bucket.append(now)
    _guest_search_buckets[key] = bucket


def verify_image_download_allowed(user: Optional[dict], nac_code: str) -> Dict[str, Any]:
    """
    Public catalog browse policy: Unauthenticated visitors can browse and view the catalog,
    but NO raw image download is permitted without a registered account.
    """
    if not validate_nac1(nac_code):
        raise CatalogError(400, "INVALID_NAC1_CHECKSUM")
    if not user or not user.get("uid"):
        raise CatalogError(403, "IMAGE_DOWNLOAD_REQUIRES_ACCOUNT")
    return {"allowed": True, "nac_code": nac_code, "uid": user["uid"]}


def verify_banknote_ai_download_allowed(item: Dict[str, Any]) -> None:
    """
    31 CFR § 411.1 / 18 U.S.C. § 504 statutory compliance guard (Wave 2 Component F):
    Raw image download is strictly disabled (HTTP 403) for any AI-generated banknote
    illustration, even for authenticated accounts.
    """
    is_note = (
        str(item.get("type") or "").lower() == "note"
        or str(item.get("kind") or "").upper() == "BN"
        or str(item.get("nac_code") or "").startswith("NAC1.BN.")
    )
    if not is_note:
        return
    primary = item.get("primary_image") if isinstance(item.get("primary_image"), dict) else {}
    type_img = item.get("type_image") if isinstance(item.get("type_image"), dict) else {}
    if (
        item.get("ai_generated") is True
        or primary.get("ai_generated") is True
        or type_img.get("ai_generated") is True
    ):
        raise CatalogError(403, "AI_BANKNOTE_DOWNLOAD_DISABLED")


# ── Reads ─────────────────────────────────────────────────────────────────────

_cache: Dict[str, Any] = {"at": 0.0, "items": []}
_CACHE_TTL = 300


def _load_fixture() -> List[dict]:
    with open(_FIXTURE_PATH, "r", encoding="utf-8") as f:
        return json.load(f)


def catalog_mode() -> str:
    """``fixture`` wins, then ``firestore`` when CATALOG_SOURCE=firestore, else ``bundled``."""
    if os.environ.get("CATALOG_DEV_FIXTURE") == "1":
        return "fixture"
    source = (os.environ.get("CATALOG_SOURCE") or "bundled").strip().lower()
    if source == "firestore":
        return "firestore"
    return "bundled"


def _sort_key(item: dict):
    return (item.get("year") or 0, item.get("nac_code") or "")


def load_catalog(db=None, force: bool = False) -> List[dict]:
    """Catalog rows sorted by (year or 0, nac_code).

    CATALOG_DEV_FIXTURE=1 uses the dev fixture. CATALOG_SOURCE=firestore keeps the
    Firestore stream. The default, bundled, serves the in-image sharded JSON.
    """
    mode = catalog_mode()
    if mode == "fixture":
        return sorted(_load_fixture(), key=_sort_key)
    if mode == "bundled":
        return list(catalog_store.get_index(force=force).rows)
    now = time.time()
    if not force and _cache["items"] and now - _cache["at"] < _CACHE_TTL:
        return _cache["items"]
    items = [d.to_dict() for d in db.collection(CATALOG_COLLECTION).stream()]
    items.sort(key=_sort_key)
    _cache.update(at=now, items=items)
    return items


def _find_in_items(items: List[dict], nac_code: str) -> Optional[dict]:
    key = (nac_code or "").strip().upper()
    if not key:
        return None
    for item in items:
        if str(item.get("nac_code") or "").strip().upper() == key:
            return item
        aliases = item.get("nac_aliases") or []
        if any(str(alias).strip().upper() == key for alias in aliases if isinstance(alias, str)):
            return item
    return None


def get_catalog_item_for_add(tx, db, nac_code: str) -> dict:
    """Canonical catalog row for collection-add, or CatalogError 404.

    Bundled mode does not read the catalog collection. Firestore mode keeps the
    transactional document read. The dev fixture wins when it is enabled.
    """
    mode = catalog_mode()
    if mode == "bundled":
        item = catalog_store.get_catalog_item(nac_code)
    elif mode == "fixture":
        item = _find_in_items(_load_fixture(), nac_code)
    else:
        catalog_snap = tx.get(db.collection(CATALOG_COLLECTION).document(nac_code))
        item = catalog_snap.to_dict() if catalog_snap.exists else None
    if not item or not item.get("nac_code"):
        raise CatalogError(404, "CATALOG_ITEM_NOT_FOUND")
    return item


def resolve_catalog_query(value: str, db=None) -> Optional[dict]:
    """Resolve a slug. Fixture and Firestore keep find_by_slug; bundled uses the index.

    Firestore mode must receive ``db``. A cold cache calls ``load_catalog(db)``;
    calling it with no database raises AttributeError.
    """
    mode = catalog_mode()
    if mode == "bundled":
        return catalog_store.resolve_slug(value)
    items = _load_fixture() if mode == "fixture" else load_catalog(db)
    return find_by_slug(items, value)


def lookup_catalog_item_for_image(nac_code: str, db=None) -> Optional[dict]:
    """Item used by image-download. Fixture wins, then bundled vs Firestore."""
    mode = catalog_mode()
    if mode == "bundled":
        return catalog_store.get_catalog_item(nac_code)
    return _find_in_items(load_catalog(db), nac_code)


def filter_catalog(
    items: List[dict],
    kind: Optional[str] = None,
    era: Optional[str] = None,
    facility: Optional[str] = None,
    state: Optional[str] = None,
    max_year: Optional[int] = None,
    q: Optional[str] = None,
    cc: Optional[str] = None,
) -> List[dict]:
    out = []
    ql = (q or "").lower().strip()
    for it in items:
        if kind and it.get("kind") != kind:
            continue
        if cc and it.get("cc") != cc:
            continue
        if era and it.get("country_era") != era:
            continue
        if facility and it.get("facility_code") != facility:
            continue
        if state and it.get("state_or_entity") != state:
            continue
        if max_year and it.get("year", 0) > max_year:
            continue
        if ql:
            search_aliases = it.get("search_aliases") or []
            alias_text = " ".join(str(a) for a in search_aliases if isinstance(a, str))
            nac_aliases = it.get("nac_aliases") or []
            nac_alias_text = " ".join(str(a) for a in nac_aliases if isinstance(a, str))
            hay = " ".join(
                [
                    *(
                        str(it.get(k, ""))
                        for k in (
                            "name",
                            "title",
                            "subtitle",
                            "nac_code",
                            "year_display",
                            "year",
                            "series",
                            "denomination",
                            "denomination_class",
                        )
                    ),
                    alias_text,
                    nac_alias_text,
                    str(it.get("search_text") or ""),
                ]
            ).lower()
            if ql not in hay:
                tokens = [t for t in ql.split() if t]
                if not tokens or not all(t in hay for t in tokens):
                    continue
        out.append(it)
    return out


def find_by_slug(items: List[dict], slug: str) -> Optional[dict]:
    slug = "/" + slug.strip("/")
    for it in items:
        if "/" + it.get("seo_slug", "").strip("/") == slug:
            return it
    return None


# ── Transactional collection add & personal photo toggle ─────────────────────

def add_catalog_item_in_txn(
    tx,
    db,
    uid: str,
    nac_code: str,
    tier_limit: float,
    count_fn: Callable[[Any, str], int],
    new_specimen: bool = False,
    now: Optional[datetime] = None,
    idempotency_key: Optional[str] = None,
) -> Dict[str, Any]:
    """
    Returns {"created": bool, "doc_id": str, "collection": str, "doc": dict}.
    Raises CatalogError(400 INVALID_NAC1_CHECKSUM | 404 CATALOG_ITEM_NOT_FOUND | 403 QUOTA_EXCEEDED).
    All reads happen before writes; no merge writes ever.
    Supports optional Idempotency-Key and per-(uid, nac_code) atomic slot counter (Plan.v2.2 3.2).
    """
    nac_code = (nac_code or "").strip().upper()
    if not validate_nac1(nac_code):
        raise CatalogError(400, "INVALID_NAC1_CHECKSUM")

    item = get_catalog_item_for_add(tx, db, nac_code)
    nac_code = item["nac_code"]
    if not validate_nac1(nac_code):
        raise CatalogError(400, "INVALID_NAC1_CHECKSUM")

    user_ref = db.collection("users").document(uid)
    idem_ref = None
    if idempotency_key:
        idem_ref = user_ref.collection("catalog_idempotency").document(idempotency_key)
        idem_snap = tx.get(idem_ref)
        if idem_snap.exists:
            saved = idem_snap.to_dict() or {}
            saved_doc = saved.get("doc") if isinstance(saved.get("doc"), dict) else {}
            saved_nac = str(saved.get("nac_code") or saved_doc.get("nac_code") or "").strip().upper()
            if saved_nac and saved_nac != nac_code:
                raise CatalogError(409, "IDEMPOTENCY_KEY_CONFLICT")
            return {
                "created": False,
                "idempotent_replay": True,
                "doc_id": saved["doc_id"],
                "collection": saved["collection"],
                "slot": saved["slot"],
                "doc": saved["doc"],
            }

    target_col = KIND_TO_COLLECTION[item["kind"]]  # BN/MD/TK/ST can never resolve to "coins"
    col_ref = user_ref.collection(target_col)
    counter_ref = user_ref.collection("catalog_slot_counters").document(nac_code)
    counter_snap = tx.get(counter_ref)

    ref1 = col_ref.document(f"{nac_code}_SLOT1")
    existing1 = tx.get(ref1)
    if existing1.exists and not new_specimen and not idempotency_key:
        return {"created": False, "doc_id": ref1.id, "collection": target_col, "doc": existing1.to_dict()}

    if counter_snap.exists:
        last_slot = int((counter_snap.to_dict() or {}).get("last_slot", 0))
    elif existing1.exists:
        last_slot = 1
    else:
        last_slot = 0

    slot = last_slot + 1
    ref = ref1 if slot == 1 else col_ref.document(f"{nac_code}_SLOT{slot}")
    existing = existing1 if slot == 1 else tx.get(ref)
    while existing.exists:
        slot += 1
        ref = col_ref.document(f"{nac_code}_SLOT{slot}")
        existing = tx.get(ref)

    total = sum(count_fn(tx, c) for c in USER_COLLECTIONS)
    if total >= tier_limit:
        raise CatalogError(403, "QUOTA_EXCEEDED", {"count": total, "limit": tier_limit})

    now = now or datetime.now(timezone.utc)
    doc = {
        "nac_code": nac_code,
        "kind": item["kind"],
        "cc": item.get("cc", "US"),
        "slot": slot,
        "source": "us_catalog",
        "quantity": 1,
        "title": item.get("title"),
        "year": item.get("year"),
        "mint_mark": item.get("mint_mark"),
        "denomination_class": item.get("denomination_class"),
        "series": item.get("series"),
        "use_personal_photo": False,
        "custom_obverse_image_url": None,
        "custom_reverse_image_url": None,
        "catalog_snapshot": build_catalog_snapshot(item),
        "added_at": now.isoformat(),
    }
    tx.create(ref, doc)
    counter_payload = {"nac_code": nac_code, "last_slot": slot, "updated_at": now.isoformat()}
    if counter_snap.exists and hasattr(tx, "update"):
        tx.update(counter_ref, counter_payload)
    else:
        tx.create(counter_ref, counter_payload)
    if idem_ref is not None:
        tx.create(
            idem_ref,
            {
                "doc_id": ref.id,
                "collection": target_col,
                "slot": slot,
                "nac_code": nac_code,
                "doc": doc,
                "created_at": now.isoformat(),
            },
        )
    audit_ref = user_ref.collection("collection_audit_log").document()
    tx.create(
        audit_ref,
        {
            "action": "ADD",
            "nac_code": nac_code,
            "collection": target_col,
            "doc_id": ref.id,
            "at": now.isoformat(),
        },
    )
    return {"created": True, "doc_id": ref.id, "collection": target_col, "slot": slot, "doc": doc}


def toggle_personal_photo_in_txn(
    tx,
    db,
    uid: str,
    collection: str,
    doc_id: str,
    use_personal_photo: bool,
) -> Dict[str, Any]:
    """
    Founder Q3: Toggle between the user's personal specimen photo and the stock
    catalog image without mutating the public catalog or overwriting custom photo URLs.
    """
    if collection not in USER_COLLECTIONS:
        raise CatalogError(400, "INVALID_COLLECTION")
    ref = db.collection("users").document(uid).collection(collection).document(doc_id)
    snap = tx.get(ref)
    if not snap.exists:
        raise CatalogError(404, "COLLECTION_ITEM_NOT_FOUND")
    doc = snap.to_dict()
    if hasattr(tx, "update"):
        tx.update(ref, {"use_personal_photo": use_personal_photo})
    doc["use_personal_photo"] = use_personal_photo

    snapshot = doc.get("catalog_snapshot") or {}
    stock_obv = snapshot.get("obverse_image_url_at_acquire")
    stock_rev = snapshot.get("reverse_image_url_at_acquire")
    custom_obv = doc.get("custom_obverse_image_url")
    custom_rev = doc.get("custom_reverse_image_url")

    active_obv = custom_obv if (use_personal_photo and custom_obv) else stock_obv
    active_rev = custom_rev if (use_personal_photo and custom_rev) else stock_rev
    return {
        "collection": collection,
        "doc_id": doc_id,
        "use_personal_photo": use_personal_photo,
        "active_obverse_image_url": active_obv,
        "active_reverse_image_url": active_rev,
    }
