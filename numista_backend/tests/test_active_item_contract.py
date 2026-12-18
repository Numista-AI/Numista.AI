import json
from pathlib import Path
from unittest.mock import MagicMock, patch

from fastapi.testclient import TestClient


def _repo_root() -> Path:
    return Path(__file__).resolve().parents[2]


def test_kma3_shared_contract_vectors_match_dart_and_python():
    from services.item_state import (
        active_collection_docs,
        is_excluded_from_active_collection,
        is_inactive_item,
        unsold_docs,
    )

    fixture_path = _repo_root() / "numista_tests" / "fixtures" / "active_item_contract_vectors.json"
    assert fixture_path.exists(), f"Missing shared fixture: {fixture_path}"
    fixture = json.loads(fixture_path.read_text(encoding="utf-8"))

    class _FakeDoc:
        def __init__(self, doc_id, data):
            self.id = doc_id
            self._data = data

        def to_dict(self):
            return dict(self._data)

    active_coins = 0
    active_total = 0
    fake_docs = []

    for vec in fixture["vectors"]:
        name = vec["name"]
        col = vec["collection"]
        doc = dict(vec["doc"])
        expected_inactive = vec["expected_inactive"]
        expected_excluded = vec["expected_excluded"]

        assert is_inactive_item(doc) is expected_inactive, f"is_inactive_item failed on {name}"
        assert (
            is_excluded_from_active_collection(doc) is expected_excluded
        ), f"is_excluded_from_active_collection failed on {name}"

        fake_docs.append(_FakeDoc(doc["id"], doc))
        if not expected_excluded:
            active_total += 1
            if col == "coins":
                active_coins += 1

    assert active_coins == fixture["expected_active_coins"]
    assert active_total == fixture["expected_active_total"]

    expected_unsold_ids = [v["doc"]["id"] for v in fixture["vectors"] if not v["expected_inactive"]]
    expected_active_ids = [v["doc"]["id"] for v in fixture["vectors"] if not v["expected_excluded"]]
    assert [d.id for d in unsold_docs(fake_docs)] == expected_unsold_ids
    assert [d.id for d in active_collection_docs(fake_docs)] == expected_active_ids


def test_kma3_collection_count_excludes_supplies_and_transferred_for_331_parity():
    import main

    class _FakeDoc:
        def __init__(self, doc_id, data):
            self.id = doc_id
            self._data = data

        def to_dict(self):
            return dict(self._data)

    class _FakeCollection:
        def __init__(self, docs):
            self._docs = docs

        def stream(self):
            return iter(self._docs)

    class _FakeUserDoc:
        def __init__(self, cols):
            self._cols = cols

        def collection(self, name):
            return _FakeCollection(self._cols.get(name, []))

    coins_docs = [
        _FakeDoc(f"c_{i}", {"Year": "1921", "Denomination": "Dollar", "item_type": "coin"})
        for i in range(326)
    ] + [
        _FakeDoc(f"set_{i}", {"Year": "2026", "Denomination": "Set", "is_set": True, "item_type": "set"})
        for i in range(3)
    ] + [
        _FakeDoc("void_1", {"Year": "1899", "status": "voided", "transferStatus": "none"}),
        _FakeDoc("void_2", {"Year": "1899", "status": "undone"}),
        _FakeDoc("sup_1", {"Denomination": "Tube", "item_type": "supply", "transferStatus": "none"}),
        _FakeDoc("sup_2", {"Denomination": "Album", "is_supply": True}),
        _FakeDoc("sold_1", {"Year": "1922", "status": "sold"}),
        _FakeDoc("tr_1", {"Year": "1904", "transferStatus": "transferred"}),
    ]
    world_docs = [
        _FakeDoc("w_1", {"Country": "World", "Title": "Silver Medal 1", "item_type": "medal"}),
        _FakeDoc("w_2", {"Country": "World", "Title": "Silver Medal 2", "item_type": "other"}),
        _FakeDoc("w_sup", {"Country": "World", "Title": "Supply Case", "item_type": "supply"}),
    ]

    mock_db = MagicMock()
    mock_db.collection.return_value.document.return_value = _FakeUserDoc({
        "coins": coins_docs,
        "currency": [],
        "world_items": world_docs,
    })

    app = main.app
    app.dependency_overrides[main.get_current_user] = lambda: {"email": "grokbot@numista.ai", "uid": "test-uid"}
    try:
        with patch.object(main, "db", mock_db):
            client = TestClient(app)
            r = client.get("/api/collection/count", headers={"Authorization": "Bearer fake-token"})
            assert r.status_code == 200, r.text
            data = r.json()
            assert data["lots"] == 329
            assert data["sets"] == 3
            assert data["currency"] == 0
            assert data["world_items"] == 2
            assert data["active_items"] == 331
            assert data["excluded_supplies"] == 2
    finally:
        app.dependency_overrides.clear()
