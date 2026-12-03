"""Bundled catalog API, alias-canonical collection adds, and the Firestore escape hatch."""
import os
import sys

import pytest

sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), "..")))

import catalog_service  # noqa: E402
from catalog_nac1 import build_nac1, validate_nac1  # noqa: E402
from catalog_service import (  # noqa: E402
    CatalogError,
    add_catalog_item_in_txn,
    load_catalog,
    reset_guest_rate_limits,
)
from catalog_store import clear_cache, get_index  # noqa: E402
from tests.test_catalog_collection_routing import FakeTx, count  # noqa: E402

MORGAN = "NAC1.CN.US.1D.MORGANDOLL.1896.P.BASE.A"
ALIAS = "NAC1.BN.US.D1.NOTE.2001.BEP.BASE.5"
ALIAS_CANON = "NAC1.BN.US.FRN1.FED.2001.BEP.BASE.0"
LEGACY = "NAC1.CN.US.1CENT.X.2004.XX.BASE.6"
SLUG = "1896-p-morgan-dollar"


class UserDb:
    """User-document store only. The bundled catalog is not seeded here."""

    def __init__(self):
        self.store = {}

    def collection(self, name):
        return _Col(self.store, name)


class _Col:
    def __init__(self, store, path):
        self.store, self.path = store, path

    def document(self, doc_id=None):
        doc_id = doc_id or f"auto{len(self.store)}"
        return _Ref(self.store, f"{self.path}/{doc_id}")


class _Ref:
    def __init__(self, store, path):
        self.store, self.path = store, path
        self.id = path.rsplit("/", 1)[-1]

    def collection(self, name):
        return _Col(self.store, f"{self.path}/{name}")


@pytest.fixture(autouse=True)
def _bundled(monkeypatch):
    monkeypatch.setenv("CATALOG_SOURCE", "bundled")
    monkeypatch.delenv("CATALOG_DEV_FIXTURE", raising=False)
    monkeypatch.delenv("CATALOG_MANIFEST_PATH", raising=False)
    clear_cache()
    catalog_service._cache.update(at=0.0, items=[])
    reset_guest_rate_limits()
    yield
    clear_cache()
    reset_guest_rate_limits()


@pytest.fixture(scope="module")
def client():
    from fastapi.testclient import TestClient
    from main import app

    return TestClient(app)


def _add(db, nac, limit=250, new=False, idempotency_key=None):
    tx = FakeTx(db)
    return add_catalog_item_in_txn(
        tx, db, "u1", nac, limit, count(db), new, idempotency_key=idempotency_key
    ), tx


def test_pagination_sort_filters_and_bounds(client):
    default = client.get("/api/v1/catalog")
    assert default.status_code == 200, default.text
    body = default.json()
    assert body["limit"] == 100
    assert body["offset"] == 0
    assert body["count"] == 5339
    assert len(body["items"]) == 100

    for params in ({"limit": 0}, {"limit": 501}, {"offset": -1}):
        rejected = client.get("/api/v1/catalog", params=params)
        assert rejected.status_code == 422, params

    wide = client.get("/api/v1/catalog", params={"limit": 500})
    assert wide.status_code == 200
    assert len(wide.json()["items"]) == 500

    seen = []
    offset = 0
    previous = set()
    while True:
        page = client.get("/api/v1/catalog", params={"limit": 500, "offset": offset})
        assert page.status_code == 200
        payload = page.json()
        assert payload["count"] == 5339
        rows = payload["items"]
        nacs = [row["nac_code"] for row in rows]
        assert previous.isdisjoint(nacs)
        previous = set(nacs)
        seen.extend(nacs)
        if offset + 500 >= payload["count"]:
            break
        offset += 500
    index = get_index()
    expected = [row["nac_code"] for row in index.rows]
    assert seen == expected
    assert len(set(seen)) == 5339

    morgan = client.get("/api/v1/catalog", params={"q": "morgan", "limit": 5})
    assert morgan.status_code == 200
    assert morgan.json()["count"] >= 100
    assert len(morgan.json()["items"]) == 5

    for kind, expected_count in (("CN", 4705), ("BN", 556), ("MD", 78)):
        response = client.get("/api/v1/catalog", params={"kind": kind, "limit": 1})
        assert response.status_code == 200
        assert response.json()["count"] == expected_count
    us = client.get("/api/v1/catalog", params={"cc": "US", "limit": 1})
    assert us.status_code == 200
    assert us.json()["count"] == sum(1 for row in index.rows if row["cc"] == "US")


def test_detail_resolve_legacy_and_guest_image_download(client):
    detail = client.get(f"/api/v1/catalog/{MORGAN}")
    assert detail.status_code == 200, detail.text
    body = detail.json()
    assert body["canonical_nac_code"] == MORGAN
    assert body["canonical_slug"] == SLUG
    assert body["item"]["seo_slug"] == SLUG
    assert body["item"]["nac_code"] == MORGAN
    assert "search_text" not in body["item"]
    assert len(__import__("json").dumps(body).encode("utf-8")) < 20_000

    alias = client.get(f"/api/v1/catalog/{ALIAS}")
    assert alias.status_code == 200
    assert alias.json()["canonical_nac_code"] == ALIAS_CANON

    legacy = client.get(f"/api/v1/catalog/{LEGACY}")
    assert legacy.status_code == 200, legacy.text
    assert legacy.json()["canonical_nac_code"] == LEGACY
    assert validate_nac1(LEGACY) is False

    bad = client.get("/api/v1/catalog/NAC1.CN.US.1D.MORGANDOLL.1896.P.BASE.B")
    assert bad.status_code == 400

    missing = build_nac1("NAC1.CN.US.1D.GHOST.1999.P.BASE")
    assert client.get(f"/api/v1/catalog/{missing}").status_code == 404

    resolved = client.get("/api/v1/catalog/resolve", params={"slug": SLUG})
    assert resolved.status_code == 200
    assert resolved.json()["canonical_nac_code"] == MORGAN
    legacy_resolve = client.get("/api/v1/catalog/resolve", params={"slug": LEGACY})
    assert legacy_resolve.status_code == 200
    assert legacy_resolve.json()["canonical_nac_code"] == LEGACY
    assert client.get("/api/v1/catalog/resolve", params={"slug": "2024-w-american-silver-eagle"}).status_code == 404

    download = client.get(f"/api/v1/catalog/{MORGAN}/image-download")
    assert download.status_code == 403
    assert download.json()["detail"]["error"] == "IMAGE_DOWNLOAD_REQUIRES_ACCOUNT"


def test_alias_and_canonical_slots_dedupe_and_routes():
    index = get_index()
    by_kind = {}
    for row in index.rows:
        if row["kind"] not in by_kind and validate_nac1(row["nac_code"]):
            by_kind[row["kind"]] = row["nac_code"]
    assert {"CN", "BN", "MD"} <= set(by_kind)

    db = UserDb()
    created, tx = _add(db, ALIAS)
    assert created["created"] is True
    assert created["collection"] == "currency"
    assert created["doc_id"] == f"{ALIAS_CANON}_SLOT1"
    assert f"users/u1/currency/{ALIAS_CANON}_SLOT1" in db.store
    assert f"users/u1/catalog_slot_counters/{ALIAS_CANON}" in db.store
    assert not any(ALIAS in path for path in db.store)
    assert not any(path.startswith("us_numismatics_catalog/") for path in tx.creates)

    again, _ = _add(db, ALIAS_CANON)
    assert again["created"] is False
    assert again["doc_id"] == f"{ALIAS_CANON}_SLOT1"

    db2 = UserDb()
    first, _ = _add(db2, ALIAS_CANON)
    second, _ = _add(db2, ALIAS)
    assert first["created"] is True and second["created"] is False
    assert second["doc_id"] == first["doc_id"]

    specimen, _ = _add(db, ALIAS, new=True)
    assert specimen["created"] is True
    assert specimen["doc_id"] == f"{ALIAS_CANON}_SLOT2"

    db3 = UserDb()
    original, _ = _add(db3, ALIAS, idempotency_key="replay-1")
    replay, _ = _add(db3, ALIAS_CANON, idempotency_key="replay-1")
    assert replay["created"] is False
    assert replay["idempotent_replay"] is True
    assert replay["doc_id"] == original["doc_id"]
    assert replay["doc"]["nac_code"] == ALIAS_CANON

    coins, _ = _add(UserDb(), MORGAN)
    assert coins["collection"] == "coins" and coins["doc_id"] == f"{MORGAN}_SLOT1"
    note, _ = _add(UserDb(), by_kind["BN"])
    assert note["collection"] == "currency"
    medal, _ = _add(UserDb(), by_kind["MD"])
    assert medal["collection"] == "world_items"

    limited = UserDb()
    _add(limited, MORGAN, limit=1)
    with pytest.raises(CatalogError) as quota:
        _add(limited, by_kind["BN"], limit=1)
    assert quota.value.status_code == 403 and quota.value.code == "QUOTA_EXCEEDED"

    with pytest.raises(CatalogError) as legacy_add:
        _add(UserDb(), LEGACY)
    assert legacy_add.value.status_code == 400 and legacy_add.value.code == "INVALID_NAC1_CHECKSUM"


def test_http_alias_then_canonical_is_already_in_collection(monkeypatch):
    from unittest.mock import MagicMock, patch

    from fastapi.testclient import TestClient
    from main import app
    from routes.deps import get_current_user
    import routes.catalog_routes as catalog_routes

    db = UserDb()
    route_db = MagicMock(name="route_db")
    route_db.transaction.return_value = FakeTx(db)
    app.dependency_overrides[get_current_user] = lambda: {
        "uid": "u1",
        "email": "u1@example.com",
        "firebase": {"sign_in_provider": "password"},
    }

    def _run(_tx, uid, nac, limit, new_specimen, idem=None):
        return add_catalog_item_in_txn(
            FakeTx(db), db, uid, nac, limit, count(db), new_specimen, idempotency_key=idem
        )

    client = TestClient(app)
    try:
        with patch.object(catalog_routes, "db", route_db), \
             patch.object(catalog_routes, "_run_add", side_effect=_run), \
             patch("tier_gatekeeper.get_user_profile", return_value={}), \
             patch("tier_gatekeeper.get_user_allowance", return_value={"coins": 250}):
            first = client.post("/api/v1/collection/catalog-add", json={"nac_code": ALIAS})
            second = client.post("/api/v1/collection/catalog-add", json={"nac_code": ALIAS_CANON})
    finally:
        app.dependency_overrides.clear()

    assert first.status_code == 201, first.text
    assert second.status_code == 200, second.text
    assert second.json()["created"] is False
    assert second.json()["message"] == "Already in Collection"
    assert f"users/u1/currency/{ALIAS_CANON}_SLOT1" in db.store


def test_idempotency_key_conflict_on_different_canonical():
    db = UserDb()
    original, _ = _add(db, MORGAN, idempotency_key="shared-key")
    with pytest.raises(CatalogError) as conflict:
        _add(db, ALIAS_CANON, idempotency_key="shared-key")
    assert conflict.value.status_code == 409
    assert conflict.value.code == "IDEMPOTENCY_KEY_CONFLICT"

    saved = db.store["users/u1/catalog_idempotency/shared-key"]
    assert saved["nac_code"] == MORGAN
    saved.pop("nac_code")
    assert saved["doc"]["nac_code"] == MORGAN
    replay, _ = _add(db, MORGAN, idempotency_key="shared-key")
    assert replay["created"] is False
    assert replay["doc_id"] == original["doc_id"]
    with pytest.raises(CatalogError) as fallback:
        _add(db, ALIAS_CANON, idempotency_key="shared-key")
    assert fallback.value.status_code == 409
    assert fallback.value.code == "IDEMPOTENCY_KEY_CONFLICT"


def test_firestore_resolve_uses_db_on_cold_cache(monkeypatch):
    monkeypatch.setenv("CATALOG_SOURCE", "firestore")
    monkeypatch.delenv("CATALOG_DEV_FIXTURE", raising=False)
    catalog_service._cache.update(at=0.0, items=[])
    seeded = {
        "nac_code": "NAC1.CN.US.1D.MORGAN.1881.S.BASE.E",
        "year": 1881,
        "kind": "CN",
        "title": "1881-S Morgan Silver Dollar",
        "seo_slug": "coins/morgan-dollar/1881-s",
    }

    class _Doc:
        def to_dict(self):
            return dict(seeded)

    class _Col:
        def stream(self):
            return [_Doc()]

    class _Db:
        def collection(self, name):
            assert name == "us_numismatics_catalog"
            return _Col()

    import routes.catalog_routes as catalog_routes
    from fastapi.testclient import TestClient
    from main import app

    monkeypatch.setattr(catalog_routes, "db", _Db())
    response = TestClient(app, raise_server_exceptions=False).get(
        "/api/v1/catalog/resolve",
        params={"slug": "coins/morgan-dollar/1881-s"},
    )
    assert response.status_code == 200, response.text
    assert response.json()["nac_code"] == seeded["nac_code"]


def test_missing_manifest_is_an_error_not_an_empty_catalog(monkeypatch, tmp_path):
    monkeypatch.setenv("CATALOG_MANIFEST_PATH", str(tmp_path / "absent.json"))
    clear_cache()
    with pytest.raises(catalog_service.catalog_store.CatalogSourceError, match="not found"):
        load_catalog(db=None, force=True)


def test_firestore_source_serves_seeded_rows(monkeypatch):
    monkeypatch.setenv("CATALOG_SOURCE", "firestore")
    catalog_service._cache.update(at=0.0, items=[])
    seeded = {"nac_code": "NAC1.CN.US.1D.MORGAN.1881.S.BASE.E", "year": 1881, "kind": "CN", "title": "seed"}

    class _Doc:
        def __init__(self, data):
            self._data = data

        def to_dict(self):
            return dict(self._data)

    class _Stream:
        def stream(self):
            return [_Doc(seeded)]

    class _Db:
        def collection(self, name):
            assert name == "us_numismatics_catalog"
            return _Stream()

    rows = load_catalog(_Db(), force=True)
    assert [row["nac_code"] for row in rows] == [seeded["nac_code"]]
    assert rows[0]["title"] == "seed"
