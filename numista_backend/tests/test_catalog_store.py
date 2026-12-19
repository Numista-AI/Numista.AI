"""Offline tests for the bundled catalog index (plan sections 5.1, 5.2, 5.4, 5.7)."""
import builtins
import copy
import gzip
import json
import os
import random
import re
import sys

import pytest

sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), "..")))

import catalog_store  # noqa: E402
from catalog_nac1 import validate_nac1  # noqa: E402
from catalog_store import (  # noqa: E402
    FIGURE_KEYS,
    FIGURE_VALUE_KEYS,
    IMAGE_KEYS,
    MINTAGE_KEYS,
    PUBLIC_CATALOG_FIELDS,
    SET_MEMBER_KEYS,
    SOURCE_KEYS,
    VARIETY_KEYS,
    CatalogSourceError,
    build_catalog_index,
    clear_cache,
    get_catalog_item,
    get_index,
    load_index_from_manifest,
    project_public,
    resolve_manifest_path,
    resolve_slug,
)

DATA = os.path.join(os.path.dirname(__file__), "..", "data")
MANIFEST = os.path.join(DATA, "catalog_manifest_v1.json")
MORGAN = "NAC1.CN.US.1D.MORGANDOLL.1896.P.BASE.A"
LIBERTY = "NAC1.CN.US.1D.MORGANDOLL.1878.S.LIBERTYHEA.X"
ALIAS = "NAC1.BN.US.D1.NOTE.2001.BEP.BASE.5"
ALIAS_CANON = "NAC1.BN.US.FRN1.FED.2001.BEP.BASE.0"
LEGACY = "NAC1.CN.US.1CENT.X.2004.XX.BASE.6"
COLLIDING_BASE = "2024-w-american-silver-eagle"

KEY_DENY = re.compile(
    r"(?i)greysheet|grey_sheet|cpg|wholesale|price_guide|gs_id|^bid$|^ask$|pricing|cost|purchase"
)
VALUE_DENY = re.compile(r"greysheet|grey sheet", re.IGNORECASE)
PRIVATE_KEYS = {
    "search_text",
    "search_aliases",
    "social_posts",
    "packaging_images",
    "is_interleaved_checklist_only",
    "pre_federal",
}


@pytest.fixture(scope="module")
def index():
    clear_cache()
    loaded = get_index(force=True)
    yield loaded
    clear_cache()


@pytest.fixture(scope="module")
def raw_rows():
    with open(MANIFEST, encoding="utf-8") as handle:
        manifest = json.load(handle)
    rows = []
    for chunk in manifest["chunks"]:
        with open(os.path.join(DATA, chunk["path"]), encoding="utf-8") as handle:
            rows.extend(json.load(handle))
    return rows


def test_manifest_counts_and_kinds(index):
    assert index.master_sha8 == "b79e2b09"
    assert len(index.rows) == 5339
    assert len({row["nac_code"] for row in index.rows}) == 5339
    kinds = {}
    for row in index.rows:
        kinds[row["kind"]] = kinds.get(row["kind"], 0) + 1
    assert kinds == {"CN": 4705, "BN": 556, "MD": 78}
    legacy = [row for row in index.rows if not validate_nac1(row["nac_code"])]
    assert len(legacy) == 164
    assert all(row["cc"] == "US" for row in legacy)


def test_lookups_are_dict_membership_and_copies_are_isolated(index):
    assert MORGAN in index.by_nac
    assert ALIAS in index.by_nac
    assert index.by_nac[ALIAS] is index.by_nac[ALIAS_CANON]
    first = get_catalog_item(MORGAN.lower())
    assert first is not None and first["nac_code"] == MORGAN
    first["nac_aliases"].append("MUTATED-ALIAS")
    first["primary_image"] = {"url": "https://example.invalid/mutated"}
    if isinstance(first["primary_image"], dict):
        first["primary_image"]["side"] = "reverse"
    second = get_catalog_item(MORGAN)
    assert "MUTATED-ALIAS" not in (second["nac_aliases"] or [])
    assert second.get("primary_image") != first["primary_image"]
    cached = index.by_nac[MORGAN]
    assert "MUTATED-ALIAS" not in (cached.get("nac_aliases") or [])
    assert cached.get("primary_image") != {"url": "https://example.invalid/mutated"}


def test_slug_assignment_is_independent_of_input_order(index, raw_rows):
    shuffled = copy.deepcopy(raw_rows)
    random.Random(1896).shuffle(shuffled)
    rebuilt = build_catalog_index(shuffled, index.master_sha8)
    assert [row["seo_slug"] for row in rebuilt.rows] == [row["seo_slug"] for row in index.rows]
    assert [row["nac_code"] for row in rebuilt.rows] == [row["nac_code"] for row in index.rows]
    assert rebuilt.rows == tuple(sorted(rebuilt.rows, key=lambda row: (row.get("year") or 0, row["nac_code"])))


def test_pinned_slugs_and_uniqueness(index):
    by_nac = {row["nac_code"]: row for row in index.rows}
    assert by_nac[MORGAN]["seo_slug"] == "1896-p-morgan-dollar"
    assert by_nac[LIBERTY]["seo_slug"] == "1878-s-morgan-dollar-liberty-head-eagle"
    slugs = [row["seo_slug"] for row in index.rows]
    assert len(set(slugs)) == 5339
    assert len(index.by_slug) == len(index.rows)
    for slug in slugs:
        assert re.fullmatch(r"[a-z0-9-]+", slug)
        assert len(slug) <= 200
    holders = [row for row in index.rows if row["seo_slug"].startswith(COLLIDING_BASE + "-")]
    assert len(holders) == 2
    assert all(row["seo_slug"] != COLLIDING_BASE for row in index.rows)
    assert not hasattr(index, "by_slug_base")


def test_resolve_nac_alias_legacy_and_reject_colliding_base(index):
    by_slug = resolve_slug("1896-P-Morgan-Dollar")
    assert by_slug["nac_code"] == MORGAN
    by_nac = resolve_slug(MORGAN.lower())
    assert by_nac["nac_code"] == MORGAN
    by_alias = resolve_slug(ALIAS.lower())
    assert by_alias["nac_code"] == ALIAS_CANON
    by_legacy = resolve_slug(LEGACY.lower())
    assert by_legacy["nac_code"] == LEGACY
    assert not validate_nac1(LEGACY)
    assert resolve_slug(COLLIDING_BASE) is None
    assert COLLIDING_BASE not in index.by_slug


def test_reverse_and_obverse_image_derivation(index):
    secondary_reverse = []
    primary_reverse = []
    for row in index.rows:
        secondary = row.get("secondary_image")
        primary = row.get("primary_image")
        if isinstance(secondary, dict) and secondary.get("side") == "reverse" and secondary.get("url"):
            secondary_reverse.append(row)
        if isinstance(primary, dict) and primary.get("side") == "reverse" and primary.get("url"):
            primary_reverse.append(row)
    assert len(secondary_reverse) == 2
    for row in secondary_reverse:
        assert row["obverse_image_url"]
        assert row["reverse_image_url"]
    assert len(primary_reverse) == 61
    for row in primary_reverse:
        assert row["reverse_image_url"]


def test_cache_is_keyed_by_manifest_path_and_force_reloads(tmp_path, monkeypatch):
    monkeypatch.delenv("CATALOG_MANIFEST_PATH", raising=False)
    clear_cache()
    first = get_index()
    path = resolve_manifest_path()
    catalog_store._cache[path] = first
    assert get_index() is first
    stale = object()
    catalog_store._cache[path] = stale
    assert get_index() is stale
    reloaded = get_index(force=True)
    assert reloaded is not stale
    assert reloaded.master_sha8 == "b79e2b09"
    missing = tmp_path / "missing.json"
    monkeypatch.setenv("CATALOG_MANIFEST_PATH", str(missing))
    with pytest.raises(CatalogSourceError, match="not found"):
        get_index(force=True)
    monkeypatch.delenv("CATALOG_MANIFEST_PATH")
    assert get_index() is reloaded
    clear_cache()
    assert get_index() is not reloaded


def test_manifest_validation_rejects_bad_sha_and_count(tmp_path):
    chunk = tmp_path / "chunk.json"
    chunk.write_text(json.dumps([{"nac_code": "NAC1.CN.US.1D.X.2000.P.BASE.A", "name": "One"}]), encoding="utf-8")
    missing_sha = {
        "schema_version": "catalog_sharded_v1",
        "public_row_count": 1,
        "chunks": [{"path": "chunk.json"}],
    }
    path = tmp_path / "manifest.json"
    path.write_text(json.dumps(missing_sha), encoding="utf-8")
    with pytest.raises(CatalogSourceError, match="master_sha8"):
        load_index_from_manifest(str(path))
    bad_count = dict(missing_sha, master_sha8="abc", public_row_count=9)
    path.write_text(json.dumps(bad_count), encoding="utf-8")
    with pytest.raises(CatalogSourceError, match="public_row_count"):
        load_index_from_manifest(str(path))


def _walk_keys(value, found):
    if isinstance(value, dict):
        for key, child in value.items():
            found.append(str(key))
            _walk_keys(child, found)
    elif isinstance(value, list):
        for child in value:
            _walk_keys(child, found)


def test_public_projection_allowlists_and_fresh_containers(index):
    assert "name" in VARIETY_KEYS
    assert {"nac_code", "name", "quantity"} <= SET_MEMBER_KEYS
    projected = [project_public(row) for row in index.rows]
    for row, public in zip(index.rows, projected):
        assert set(public) <= PUBLIC_CATALOG_FIELDS
        for key in PRIVATE_KEYS:
            assert key not in public
        for field, allowed in (
            ("primary_image", IMAGE_KEYS),
            ("secondary_image", IMAGE_KEYS),
            ("type_image", IMAGE_KEYS),
            ("mintage", MINTAGE_KEYS),
        ):
            value = public.get(field)
            if isinstance(value, dict):
                assert set(value) <= allowed
                assert value is not row.get(field)
        figures = public.get("figures")
        if isinstance(figures, dict):
            assert set(figures) <= FIGURE_KEYS
            assert figures is not row.get("figures")
            for child in figures.values():
                if isinstance(child, dict):
                    assert set(child) <= FIGURE_VALUE_KEYS
        for field, allowed in (
            ("extra_images", IMAGE_KEYS),
            ("sources", SOURCE_KEYS),
            ("varieties", VARIETY_KEYS),
            ("set_members", SET_MEMBER_KEYS),
        ):
            value = public.get(field)
            if isinstance(value, list):
                assert value is not row.get(field)
                for item in value:
                    assert isinstance(item, dict)
                    assert set(item) <= allowed
        keys = []
        _walk_keys(public, keys)
        assert not any(KEY_DENY.search(key) for key in keys)
        blob = json.dumps(public)
        assert VALUE_DENY.search(blob) is None

    sample = project_public(
        {
            "nac_code": "X",
            "set_members": [{"nac_code": "Y", "name": "member", "quantity": 2, "search_text": "no"}],
            "varieties": [{"name": "var", "reference_work": "ref", "attribution": "att", "pre_federal": True}],
            "search_text": "hidden",
            "search_aliases": ["hidden"],
            "social_posts": [],
            "packaging_images": [],
            "is_interleaved_checklist_only": True,
            "pre_federal": True,
        }
    )
    assert sample["set_members"] == [{"nac_code": "Y", "name": "member", "quantity": 2}]
    assert sample["varieties"] == [{"name": "var", "reference_work": "ref", "attribution": "att"}]
    for key in PRIVATE_KEYS:
        assert key not in sample
    again = project_public(index.by_nac[MORGAN])
    again["nac_aliases"].append("NOPE")
    if isinstance(again.get("mintage"), dict):
        again["mintage"]["label"] = "mutated"
    fresh = project_public(index.by_nac[MORGAN])
    assert "NOPE" not in (fresh.get("nac_aliases") or [])
    if isinstance(fresh.get("mintage"), dict):
        assert fresh["mintage"].get("label") != "mutated"


def test_loader_reads_only_manifest_and_chunks(monkeypatch):
    opened = []
    real_open = builtins.open

    def wrapped(file, *args, **kwargs):
        opened.append(os.fspath(file))
        return real_open(file, *args, **kwargs)

    monkeypatch.setattr(builtins, "open", wrapped)
    monkeypatch.delenv("CATALOG_MANIFEST_PATH", raising=False)
    clear_cache()
    loaded = get_index(force=True)
    assert loaded.master_sha8 == "b79e2b09"
    catalog_opens = [path for path in opened if "/data/" in path.replace("\\", "/")]
    assert any(path.endswith("catalog_manifest_v1.json") for path in catalog_opens)
    chunk_opens = [path for path in catalog_opens if "/chunks/" in path.replace("\\", "/")]
    assert len(chunk_opens) == 9
    for path in opened:
        lowered = path.replace("\\", "/").lower()
        assert "/children/" not in lowered
        assert "mint_product_fields" not in lowered
        assert "greysheet" not in lowered
        assert "varieties_v1" not in lowered


def test_payload_size_bounds(index):
    projected = [project_public(row) for row in index.rows]
    ranked = sorted(projected, key=lambda row: len(json.dumps(row)), reverse=True)
    worst = {"count": 500, "limit": 500, "offset": 0, "items": ranked[:500]}
    worst_raw = json.dumps(worst).encode("utf-8")
    assert len(worst_raw) < 2_500_000
    assert len(gzip.compress(worst_raw)) < 400_000
    default_page = {"count": len(projected), "limit": 100, "offset": 0, "items": projected[:100]}
    assert len(json.dumps(default_page).encode("utf-8")) < 600_000
    detail = {
        "item": project_public(index.by_nac[MORGAN]),
        "canonical_slug": index.by_nac[MORGAN]["seo_slug"],
        "canonical_nac_code": MORGAN,
    }
    assert len(json.dumps(detail).encode("utf-8")) < 20_000
    largest = max(projected, key=lambda row: len(json.dumps(row)))
    largest_body = {"item": largest, "canonical_slug": largest.get("seo_slug"), "canonical_nac_code": largest.get("nac_code")}
    assert len(json.dumps(largest_body).encode("utf-8")) < 20_000


def test_parity_with_morgan_loader():
    from morgan_knowledge import load_public_catalog_index, reset_public_catalog_cache

    reset_public_catalog_cache()
    morgan = load_public_catalog_index()
    store = get_index(force=True)
    assert len(morgan["entries"]) == len(store.rows) == 5339
    canonical = {row["nac_code"] for row in store.rows}
    assert set(morgan["by_nac"]) == canonical
    store_aliases = set(store.by_nac) - canonical
    assert set(morgan["by_alias"]) == store_aliases
    assert len(store_aliases) == 75
    for alias, morgan_row in morgan["by_alias"].items():
        assert store.by_nac[alias]["nac_code"] == str(morgan_row.get("nac_code") or "").strip().upper()
    assert store.master_sha8 == "b79e2b09"
    with open(MANIFEST, encoding="utf-8") as handle:
        assert json.load(handle)["master_sha8"] == store.master_sha8
