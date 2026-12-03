"""
catalog_store.py
----------------
In-process index of the sharded public catalog bundled under ``data/``.

This module does not import ``morgan_knowledge`` and does not read Firestore.
``CATALOG_MANIFEST_PATH`` overrides the manifest path (same name Morgan uses).
A missing or invalid manifest raises ``CatalogSourceError`` rather than
returning an empty catalog.
"""

from __future__ import annotations

import copy
import json
import os
import threading
import unicodedata
from dataclasses import dataclass
from typing import Any, Dict, Iterable, List, Mapping, Optional, Sequence, Tuple

SCHEMA_VERSION = "catalog_sharded_v1"

PUBLIC_CATALOG_FIELDS = frozenset(
    {
        "nac_code",
        "canonical_nac_code",
        "nac_aliases",
        "name",
        "title",
        "type",
        "kind",
        "cc",
        "year",
        "denomination",
        "denomination_class",
        "series",
        "mint_facility",
        "facility_code",
        "mint_mark",
        "mint_mark_on_coin",
        "composition",
        "era",
        "country_era",
        "state_or_entity",
        "designer",
        "weight_g",
        "diameter_mm",
        "history",
        "display_label",
        "note_size",
        "mintage",
        "figures",
        "sources",
        "primary_image",
        "type_image",
        "secondary_image",
        "extra_images",
        "set_members",
        "varieties",
        "status_badge",
        "is_placeholder",
        "is_pre_federal",
        "pre_federal_state",
        "seo_slug",
        "obverse_image_url",
        "reverse_image_url",
        "catalog_version",
    }
)

# Per-field nested allowlists. These are not one union: varieties keep ``name``
# and set members keep ``nac_code``, which a single image/mintage union would drop.
IMAGE_KEYS = frozenset(
    {
        "url",
        "full_url",
        "side",
        "unique_side",
        "license",
        "credit",
        "source_url",
        "resolution",
        "file",
        "source",
        "role",
        "note",
        "ai_generated",
    }
)
MINTAGE_KEYS = frozenset({"value", "label", "source_url"})
FIGURE_KEYS = frozenset({"mintage", "weight_g", "fineness", "diameter_mm", "composition"})
FIGURE_VALUE_KEYS = frozenset({"value", "unit", "label", "source_url"})
SOURCE_KEYS = frozenset({"label", "url", "title"})
VARIETY_KEYS = frozenset({"name", "reference_work", "attribution"})
SET_MEMBER_KEYS = frozenset({"nac_code", "name", "quantity"})

_DICT_FIELDS = {
    "primary_image": (IMAGE_KEYS, None),
    "secondary_image": (IMAGE_KEYS, None),
    "type_image": (IMAGE_KEYS, None),
    "mintage": (MINTAGE_KEYS, None),
    "figures": (FIGURE_KEYS, FIGURE_VALUE_KEYS),
}
_LIST_FIELDS = {
    "extra_images": IMAGE_KEYS,
    "sources": SOURCE_KEYS,
    "varieties": VARIETY_KEYS,
    "set_members": SET_MEMBER_KEYS,
}
_SCALAR_LIST_FIELDS = frozenset({"nac_aliases"})

_OBVERSE_SIDES = frozenset({None, "obverse", "both sides", "obverse_sheet", "obverse_pair"})
_OBVERSE_SLOTS = ("primary_image", "secondary_image", "extra_images", "type_image")
_REVERSE_SLOTS = ("secondary_image", "primary_image", "extra_images")

_DEFAULT_MANIFEST = os.path.join(os.path.dirname(os.path.abspath(__file__)), "data", "catalog_manifest_v1.json")

_lock = threading.Lock()
_cache: Dict[str, "CatalogIndex"] = {}


class CatalogSourceError(RuntimeError):
    """The bundled catalog manifest is missing or failed validation."""


@dataclass(frozen=True)
class CatalogIndex:
    rows: Tuple[Dict[str, Any], ...]
    by_nac: Dict[str, Dict[str, Any]]
    by_slug: Dict[str, Dict[str, Any]]
    master_sha8: str
    manifest_path: str


def clear_cache() -> None:
    """Drop every cached index. The next load reads the manifest again."""
    with _lock:
        _cache.clear()


def resolve_manifest_path() -> str:
    override = (os.environ.get("CATALOG_MANIFEST_PATH") or "").strip()
    if override:
        return os.path.abspath(override)
    return _DEFAULT_MANIFEST


def get_index(force: bool = False) -> CatalogIndex:
    """Return the index for the resolved manifest path, building it once under a lock."""
    path = resolve_manifest_path()
    with _lock:
        if not force and path in _cache:
            return _cache[path]
        index = load_index_from_manifest(path)
        _cache[path] = index
        return index


def get_catalog_item(nac_code: str) -> Optional[Dict[str, Any]]:
    """Deep copy of the internal row for a canonical NAC or alias, or None."""
    if not isinstance(nac_code, str) or not nac_code.strip():
        return None
    index = get_index()
    row = index.by_nac.get(nac_code.strip().upper())
    if row is None:
        return None
    return copy.deepcopy(row)


def resolve_slug(value: str) -> Optional[Dict[str, Any]]:
    """NAC (any case, including legacy-format codes) first, then seo_slug. No base-slug index."""
    if not isinstance(value, str) or not value.strip():
        return None
    index = get_index()
    row = index.by_nac.get(value.strip().upper())
    if row is None:
        row = index.by_slug.get(value.strip().lower())
    if row is None:
        return None
    return copy.deepcopy(row)


def project_public(row: Mapping[str, Any]) -> Dict[str, Any]:
    """Fresh public dict. Nested containers are new objects limited to their own key set."""
    if not isinstance(row, Mapping):
        return {}
    out: Dict[str, Any] = {}
    for key in row:
        if key not in PUBLIC_CATALOG_FIELDS:
            continue
        value = row[key]
        if key in _DICT_FIELDS:
            allowed, nested = _DICT_FIELDS[key]
            out[key] = None if value is None else _project_mapping(value, allowed, nested)
        elif key in _LIST_FIELDS:
            out[key] = None if value is None else _project_dict_list(value, _LIST_FIELDS[key])
        elif key in _SCALAR_LIST_FIELDS:
            out[key] = None if value is None else _project_scalar_list(value)
        elif isinstance(value, (str, int, float, bool)) or value is None:
            out[key] = value
    return out


def slugify(text: str) -> str:
    """NFKD, ASCII, lowercase, hyphenated, collapsed, truncated to 120."""
    norm = unicodedata.normalize("NFKD", text or "")
    ascii_text = norm.encode("ascii", "ignore").decode("ascii").lower()
    chars: List[str] = []
    prev_dash = False
    for ch in ascii_text:
        if ("a" <= ch <= "z") or ("0" <= ch <= "9"):
            chars.append(ch)
            prev_dash = False
        elif not prev_dash:
            chars.append("-")
            prev_dash = True
    return "".join(chars).strip("-")[:120].strip("-")


def load_index_from_manifest(manifest_path: str) -> CatalogIndex:
    path = os.path.abspath(manifest_path)
    if not os.path.isfile(path):
        raise CatalogSourceError(f"Bundled catalog manifest not found: {path}")
    base_dir = os.path.dirname(path)
    with open(path, "r", encoding="utf-8") as handle:
        manifest = json.load(handle)
    if not isinstance(manifest, dict) or manifest.get("schema_version") != SCHEMA_VERSION:
        raise CatalogSourceError(f"Unsupported catalog manifest schema at {path}")
    master_sha8 = manifest.get("master_sha8")
    if not isinstance(master_sha8, str) or not master_sha8.strip():
        raise CatalogSourceError(f"Catalog manifest is missing master_sha8: {path}")
    master_sha8 = master_sha8.strip()

    raw_rows: List[Dict[str, Any]] = []
    for chunk in manifest.get("chunks") or []:
        if not isinstance(chunk, dict) or not chunk.get("path"):
            raise CatalogSourceError(f"Catalog manifest chunk is missing path: {path}")
        chunk_path = os.path.join(base_dir, chunk["path"])
        with open(chunk_path, "r", encoding="utf-8") as handle:
            chunk_rows = json.load(handle)
        if not isinstance(chunk_rows, list):
            raise CatalogSourceError(f"Catalog chunk is not a list: {chunk_path}")
        for item in chunk_rows:
            if not isinstance(item, dict):
                raise CatalogSourceError(f"Catalog chunk row is not an object: {chunk_path}")
            raw_rows.append(item)

    expected = manifest.get("public_row_count")
    if expected != len(raw_rows):
        raise CatalogSourceError(
            f"Catalog public_row_count {expected} != loaded rows {len(raw_rows)} ({path})"
        )
    return build_catalog_index(raw_rows, master_sha8, manifest_path=path)


def build_catalog_index(
    raw_rows: Sequence[Mapping[str, Any]],
    master_sha8: str,
    manifest_path: str = "",
) -> CatalogIndex:
    """Adapt rows, assign order-independent slugs, and index NAC, alias, and slug."""
    if not isinstance(master_sha8, str) or not master_sha8.strip():
        raise CatalogSourceError("master_sha8 is required")
    internal = [to_internal_row(raw) for raw in raw_rows]
    seen = set()
    for row in internal:
        nac = row["nac_code"]
        if nac in seen:
            raise CatalogSourceError(f"Duplicate nac_code in bundled catalog: {nac}")
        seen.add(nac)

    bases = [_base_slug(row) for row in internal]
    counts: Dict[str, int] = {}
    for base in bases:
        counts[base] = counts.get(base, 0) + 1
    by_slug: Dict[str, Dict[str, Any]] = {}
    for row, base in zip(internal, bases):
        if counts[base] == 1:
            slug = base
        else:
            slug = f"{base}-{slugify(row['nac_code'][5:])}"
        if not slug or slug in by_slug:
            raise CatalogSourceError(f"seo_slug collision or empty slug for {row['nac_code']}: {slug!r}")
        row["seo_slug"] = slug
        by_slug[slug] = row

    internal.sort(key=lambda row: (row.get("year") or 0, row["nac_code"]))
    by_nac: Dict[str, Dict[str, Any]] = {}
    for row in internal:
        by_nac[row["nac_code"]] = row
        for alias in row.get("nac_aliases") or []:
            if not isinstance(alias, str) or not alias.strip():
                continue
            key = alias.strip().upper()
            if key in by_nac:
                raise CatalogSourceError(f"Duplicate catalog alias: {key}")
            by_nac[key] = row

    rows = tuple(internal)
    if len(by_slug) != len(rows):
        raise CatalogSourceError(f"seo_slug index {len(by_slug)} != rows {len(rows)}")
    return CatalogIndex(
        rows=rows,
        by_nac=by_nac,
        by_slug=by_slug,
        master_sha8=master_sha8.strip(),
        manifest_path=manifest_path,
    )


def to_internal_row(raw: Mapping[str, Any]) -> Dict[str, Any]:
    """Copy one bundled row and derive the fields the API and collection-add use."""
    row = dict(raw)
    nac = str(row.get("nac_code") or "").strip().upper()
    parts = nac.split(".")
    kind = parts[1] if len(parts) > 1 else ""
    cc = parts[2] if len(parts) > 2 else ""
    fac = parts[6] if len(parts) > 6 else ""
    name = row.get("name")
    aliases = row.get("nac_aliases")
    if isinstance(aliases, list):
        row["nac_aliases"] = [str(alias).strip().upper() for alias in aliases if isinstance(alias, str) and alias.strip()]
    else:
        row["nac_aliases"] = []
    row["nac_code"] = nac
    row["canonical_nac_code"] = nac
    row["kind"] = kind
    row["cc"] = cc
    row["title"] = name
    row["denomination_class"] = row.get("denomination")
    row["mint_mark"] = fac if row.get("mint_mark_on_coin") is True and fac else None
    row["country_era"] = row.get("era")
    row["facility_code"] = row.get("mint_facility")
    row["state_or_entity"] = row.get("pre_federal_state")
    row["catalog_version"] = 1
    row["obverse_image_url"] = _first_image_url(row, _OBVERSE_SLOTS, reverse=False)
    row["reverse_image_url"] = _first_image_url(row, _REVERSE_SLOTS, reverse=True)
    row["search_text"] = _search_text(row)
    return row


def _base_slug(row: Mapping[str, Any]) -> str:
    base = slugify(str(row.get("name") or ""))
    if not base:
        base = slugify(str(row.get("nac_code") or "")[5:])
    return base


def _search_text(row: Mapping[str, Any]) -> str:
    parts: List[str] = []
    for key in ("name", "nac_code", "series", "denomination", "year"):
        value = row.get(key)
        if value is not None and value != "":
            parts.append(str(value))
    for key in ("nac_aliases", "search_aliases"):
        values = row.get(key) or []
        if isinstance(values, list):
            parts.extend(str(item) for item in values if isinstance(item, str) and item.strip())
    return " ".join(parts).lower()


def _image_dicts(row: Mapping[str, Any], slots: Sequence[str]) -> Iterable[Mapping[str, Any]]:
    for slot in slots:
        if slot == "extra_images":
            extra = row.get("extra_images") or []
            if isinstance(extra, list):
                for image in extra:
                    if isinstance(image, dict):
                        yield image
            continue
        image = row.get(slot)
        if isinstance(image, dict):
            yield image


def _first_image_url(row: Mapping[str, Any], slots: Sequence[str], reverse: bool) -> Optional[str]:
    for image in _image_dicts(row, slots):
        url = image.get("url")
        if not isinstance(url, str) or not url.strip():
            continue
        side = image.get("side")
        if reverse:
            if side == "reverse":
                return url
        elif side in _OBVERSE_SIDES:
            return url
    return None


def _project_mapping(
    src: Any,
    allowed: frozenset,
    nested_allow: Optional[frozenset],
) -> Dict[str, Any]:
    if not isinstance(src, dict):
        return {}
    out: Dict[str, Any] = {}
    for key, value in src.items():
        if key not in allowed:
            continue
        if isinstance(value, dict):
            if nested_allow is None:
                continue
            out[key] = _project_mapping(value, nested_allow, None)
        elif isinstance(value, list):
            continue
        else:
            out[key] = value
    return out


def _project_dict_list(src: Any, allowed: frozenset) -> List[Dict[str, Any]]:
    if not isinstance(src, list):
        return []
    projected = []
    for item in src:
        if isinstance(item, dict):
            projected.append(_project_mapping(item, allowed, None))
    return projected


def _project_scalar_list(src: Any) -> List[Any]:
    if not isinstance(src, list):
        return []
    return [item for item in src if isinstance(item, (str, int, float, bool)) or item is None]
