"""Unit tests for Wave 4 preventive fixes (D2, D3, D4, D5, D9, D10, D12)."""

from __future__ import annotations

import importlib.util
import json
import sys
from pathlib import Path
from unittest.mock import MagicMock, patch

import pytest
from fastapi.testclient import TestClient

REPO_ROOT = Path(__file__).resolve().parents[2]
BACKEND_ROOT = REPO_ROOT / "numista_backend"
SCAN_ROOT = BACKEND_ROOT / "scan_service"
if str(BACKEND_ROOT) not in sys.path:
    sys.path.insert(0, str(BACKEND_ROOT))
if str(SCAN_ROOT) not in sys.path:
    sys.path.append(str(SCAN_ROOT))

import main  # noqa: E402
from routes.deps import get_current_user, require_admin_user  # noqa: E402

_scan_spec = importlib.util.spec_from_file_location(
    "scan_service_main_wave4_unit", str(SCAN_ROOT / "main.py")
)
scan_main = importlib.util.module_from_spec(_scan_spec)
_scan_spec.loader.exec_module(scan_main)


# ── D3: Word-boundary face-value parser & client/backend override order ───────


@pytest.mark.parametrize(
    "denom,expected",
    [
        ("25 cent", 0.25),
        ("25 cents", 0.25),
        ("Twenty-Five Cents", 0.25),
        ("25c", 0.25),
        ("Quarter Eagle", 2.50),
        ("Quarter", 0.25),
        ("Quarter Dollar", 0.25),
        ("Half Eagle", 5.00),
        ("Double Eagle", 20.00),
        ("Eagle", 10.00),
        ("$50", 50.0),
        ("$100", 100.0),
        ("Gold $50", 50.0),
        ("$2.50", 2.50),
        ("$1", 1.0),
        ("Dollar", 1.0),
        ("Half Dollar", 0.50),
        ("Dime", 0.10),
        ("Five Cents", 0.05),
        ("Half Dime", 0.05),
        ("Three Cent Nickel", 0.03),
        ("Two Cents", 0.02),
        ("Half Cent", 0.005),
        ("Cent", 0.01),
        # D3 regression: 'around' contains 'round' and 'mint mark' contains 'mark'
        ("Quarter around 1964", 0.25),
        ("Dime with D mint mark", 0.10),
        ("25 cent with around rim toning and S mint mark", 0.25),
        # Non-legal-tender & foreign remain 0.0
        ("Silver Round", 0.0),
        ("1 oz Silver Bar", 0.0),
        ("Commemorative Medal", 0.0),
        ("50 Centimes", 0.0),
        ("1 Deutsche Mark", 0.0),
        ("1 Reichsmark", 0.0),
        ("Mint Set", 0.0),
    ],
)
def test_d3_face_value_parser_cases(denom: str, expected: float):
    assert main._parse_denomination_face_value(denom) == pytest.approx(expected, abs=1e-6)


def test_d3_foreign_origin_zeroed_even_on_cent_or_dollar():
    assert main._parse_denomination_face_value("1 Cent", country="Canada") == 0.0
    assert main._parse_denomination_face_value("1 Dollar", is_foreign=True) == 0.0
    assert (
        main._resolve_item_face_value(
            {"Denomination": "1 Cent", "Country": "Canada", "face_value": 0.01}
        )
        == 0.0
    )


def test_d3_stored_face_value_never_overrides_denomination_lookup():
    item = {
        "Country": "USA",
        "Denomination": "Quarter Eagle",
        "face_value": 0.25,  # wrong stored face_value from prior bug
    }
    assert main._resolve_item_face_value(item) == pytest.approx(2.50, abs=1e-6)

    dollar_item = {
        "Country": "United States",
        "Denomination": "$100",
        "face_value": 1.0,
    }
    assert main._resolve_item_face_value(dollar_item) == pytest.approx(100.0, abs=1e-6)


# ── D4: AI Estimate range preservation ───────────────────────────────────────


def test_d4_extract_ai_estimate_range_preserves_low_and_high():
    res = main._extract_ai_estimate_range({"AI Estimated Value": "$15.00 - $25.00"})
    assert res == ("$15.00 - $25.00", 15.0, 25.0)

    res2 = main._extract_ai_estimate_range({"ai_estimated_value": "12 – 18"})
    assert res2 == ("$12.00 - $18.00", 12.0, 18.0)

    assert main._extract_ai_estimate_range({"AI Estimated Value": "Pending"}) is None
    assert main._extract_ai_estimate_range({"AI Estimated Value": "$0.00"}) is None


# ── D9: Outlier guard MUST fail closed ───────────────────────────────────────


def test_d9_snapshot_outlier_guard_fails_closed_on_baseline_read_error(monkeypatch):
    writes = []

    class BrokenQuery:
        def order_by(self, *args, **kwargs):
            return self

        def limit(self, *args, **kwargs):
            return self

        def get(self):
            raise RuntimeError("simulated Firestore index/network error")

    class SubCol:
        def __init__(self, name: str):
            self.name = name

        def get(self):
            return []

        def order_by(self, *args, **kwargs):
            if self.name == "portfolio_snapshots":
                return BrokenQuery()
            return self

        def limit(self, *args, **kwargs):
            return self

        def document(self, doc_id: str):
            ref = MagicMock()
            ref.set.side_effect = lambda data, **kw: writes.append((self.name, doc_id, data))
            return ref

    class FakeUserRef:
        def collection(self, name: str):
            return SubCol(name)

    fake_db = MagicMock()
    fake_db.collection.return_value.document.return_value = FakeUserRef()
    monkeypatch.setattr(main, "db", fake_db)
    main.app.dependency_overrides[require_admin_user] = lambda: {
        "uid": "admin1",
        "email": "admin@numista.ai",
        "admin": True,
    }
    try:
        client = TestClient(main.app, raise_server_exceptions=False)
        resp = client.post(
            "/api/portfolio/snapshot/daily",
            json={"user_id": "collector@example.org"},
        )
        assert resp.status_code == 503
        assert "failed closed" in resp.json()["detail"].lower()
        assert writes == [], "Fail-closed guard must never write portfolio_snapshots or portfolio_history"
    finally:
        main.app.dependency_overrides.pop(require_admin_user, None)


# ── D10: Unused composite index removed ──────────────────────────────────────


def test_d10_no_unused_portfolio_snapshots_outlier_index():
    for rel in (
        REPO_ROOT / "numista_backend" / "firestore.indexes.json",
        REPO_ROOT / "numista_mobile" / "firestore.indexes.json",
    ):
        data = json.loads(rel.read_text(encoding="utf-8"))
        for idx in data.get("indexes", []):
            assert idx.get("collectionGroup") != "portfolio_snapshots", (
                f"Unused portfolio_snapshots composite index found in {rel}"
            )


# ── D12: Scoped is_test & synthetic identity guard in scan_service/main.py ──


def test_d12_estate_test_guard_live_vs_allowlisted_test_account():
    scan_main.app.config["TESTING"] = True
    scan_main.limiter.enabled = False
    client = scan_main.app.test_client()

    # 1. Live account with is_test=true -> strictly rejected 400
    with patch.object(
        scan_main.fb_auth,
        "verify_id_token",
        return_value={"email": "real_collector@numista.ai", "uid": "real_1"},
    ):
        r1 = client.post(
            "/generate_estate_report",
            headers={"Authorization": "Bearer t1", "Content-Type": "application/json"},
            data=json.dumps({
                "mode": "living_inventory",
                "state": "NY",
                "owner_name": "Real Collector",
                "report_date": "2026-12-05",
                "is_test": True,
            }),
        )
        assert r1.status_code == 400
        assert "is_test=true" in r1.get_json()["error"]

    # 2. Live account with synthetic owner_name / attorney_email -> rejected 400
    with patch.object(
        scan_main.fb_auth,
        "verify_id_token",
        return_value={"email": "real_collector@numista.ai", "uid": "real_1"},
    ):
        r2 = client.post(
            "/generate_estate_report",
            headers={"Authorization": "Bearer t2", "Content-Type": "application/json"},
            data=json.dumps({
                "mode": "living_inventory",
                "state": "NY",
                "owner_name": "John Doe",
                "report_date": "2026-12-05",
            }),
        )
        assert r2.status_code == 400

        r3 = client.post(
            "/generate_estate_report",
            headers={"Authorization": "Bearer t3", "Content-Type": "application/json"},
            data=json.dumps({
                "mode": "living_inventory",
                "state": "NY",
                "owner_name": "Real Owner",
                "attorney_email": "lawyer@example.com",
                "report_date": "2026-12-05",
            }),
        )
        assert r3.status_code == 400

    # 3. Allowlisted test UID with is_test=true -> 200 PDF + ephemeral header + 0 Firestore writes
    mock_db = MagicMock()

    async def fake_generate(**kwargs):
        return {
            "pdf_bytes": b"%PDF-1.4\n%test",
            "report_metadata": {
                "report_id": "ephem_001",
                "total_coins": 5,
                "total_fmv": 250.0,
                "mode": "living_inventory",
                "state": "NY",
            },
        }

    with patch.object(
        scan_main.fb_auth,
        "verify_id_token",
        return_value={"email": "runner@test.numista.ai", "uid": "qa_uid"},
    ), patch.object(scan_main, "db", mock_db), patch(
        "estate_report_generator.generate_estate_report", side_effect=fake_generate
    ):
        r4 = client.post(
            "/generate_estate_report",
            headers={"Authorization": "Bearer t4", "Content-Type": "application/json"},
            data=json.dumps({
                "mode": "living_inventory",
                "state": "NY",
                "owner_name": "QA Test Collector",
                "report_date": "2026-12-05",
                "is_test": True,
            }),
        )
        assert r4.status_code == 200
        assert r4.headers.get("X-Estate-Test-Mode") == "true"
        mock_db.collection.return_value.document.return_value.collection.return_value.document.return_value.set.assert_not_called()


def test_fix3b_item_state_excludes_voided_and_undone():
    from services.item_state import is_sold_item, is_voided_item, is_inactive_item, unsold_docs
    from services.allowance_service import is_eligible_item

    class _FakeDoc:
        def __init__(self, doc_id, data):
            self.id = doc_id
            self._data = data

        def to_dict(self):
            return dict(self._data)

    docs = [
        _FakeDoc("c1", {"Year": "1921", "status": "staged"}),
        _FakeDoc("c2", {"Year": "1922", "status": "sold"}),
        _FakeDoc("c3", {"Program/Series": "FT-TEST 1899 Morgan Dollar CC", "status": "voided"}),
        _FakeDoc("c4", {"Program/Series": "Undone Coin", "status": "undone"}),
        _FakeDoc("c5", {"Program/Series": "Flag Voided", "voided": True}),
        _FakeDoc("c6", {"Program/Series": "Active Coin"}),
    ]

    assert is_sold_item({"status": "voided"}) is False
    assert is_voided_item({"status": "voided"}) is True
    assert is_voided_item({"status": "undone"}) is True
    assert is_voided_item({"is_voided": True}) is True
    assert is_inactive_item({"status": "voided"}) is True
    assert is_eligible_item({"status": "voided"}) is False
    assert is_eligible_item({"status": "undone"}) is False
    assert is_eligible_item({"status": "staged"}) is True

    kept = [d.id for d in unsold_docs(docs)]
    assert kept == ["c1", "c6"]


def test_fix3b_collection_count_includes_sets_and_world_items_for_331_parity():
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
            return self._cols.get(name, _FakeCollection([]))

    class _FakeDb:
        def __init__(self, users_map):
            self._users = users_map

        def collection(self, name):
            assert name == "users"
            return self

        def document(self, owner):
            return self._users[owner]

    coins_docs = [
        _FakeDoc(f"c_{i}", {"Year": "1921", "Denomination": "Dollar", "item_type": "coin"})
        for i in range(326)
    ] + [
        _FakeDoc(
            f"set_{s}",
            {
                "Year": "2026",
                "Denomination": "Set",
                "Theme/Subject": "2026 US Mint Silver Proof Set",
                "item_type": "set",
                "set_contents": [],
            },
        )
        for s in range(3)
    ] + [
        _FakeDoc("sold_1", {"Year": "1922", "status": "sold"}),
        _FakeDoc("voided_1", {"Year": "1899", "status": "voided"}),
        _FakeDoc("undone_1", {"Year": "1898", "status": "undone"}),
    ]
    world_docs = [
        _FakeDoc("w_0", {"Title": "Medal 1", "item_type": "medal"}),
        _FakeDoc("w_1", {"Title": "Medal 2", "item_type": "medal"}),
        _FakeDoc("w_void", {"Title": "Voided Medal", "status": "voided"}),
    ]

    fake_db = _FakeDb(
        {
            "grokbot@numista.ai": _FakeUserDoc(
                {
                    "coins": _FakeCollection(coins_docs),
                    "currency": _FakeCollection([]),
                    "world_items": _FakeCollection(world_docs),
                }
            )
        }
    )

    main.app.dependency_overrides[get_current_user] = lambda: {
        "email": "grokbot@numista.ai",
        "uid": "uid_grokbot",
    }
    try:
        client = TestClient(main.app, raise_server_exceptions=False)
        with patch.object(main, "db", fake_db):
            resp = client.get("/api/collection/count?user_email=grokbot@numista.ai")
        assert resp.status_code == 200
        body = resp.json()
        assert body["coins"] == 326
        assert body["sets"] == 3
        assert body["lots"] == 329
        assert body["currency"] == 0
        assert body["world_items"] == 2
        assert body["active_items"] == 331
    finally:
        main.app.dependency_overrides.clear()


