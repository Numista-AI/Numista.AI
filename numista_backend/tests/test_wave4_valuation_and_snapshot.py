"""Offline mock-only unit tests for Wave 4 Fix 1 (/api/greysheet/refresh) & Fix 3 (/api/portfolio/snapshot/daily + indexes)."""
import json
import os
from unittest.mock import MagicMock
import pytest
from fastapi.testclient import TestClient

import main
from routes.deps import get_current_user, require_admin_user
import services.greysheet_service as gs_module

client = TestClient(main.app)


def _setup_mock_db(coins_list, currency_list=None, prev_snap=None):
    currency_list = currency_list or []
    mock_db = MagicMock()
    written = {"coin_set": [], "coin_update": [], "snap": {}, "history": {}, "quarantine": {}}

    coin_doc_ref = MagicMock()
    if coins_list:
        first_snap = MagicMock()
        first_snap.exists = True
        first_snap.to_dict.return_value = dict(coins_list[0])
        coin_doc_ref.get.return_value = first_snap
    coin_doc_ref.set.side_effect = lambda d, merge=False: written["coin_set"].append((dict(d), merge))
    coin_doc_ref.update.side_effect = lambda d: written["coin_update"].append(dict(d))

    coin_snaps = []
    for c in coins_list:
        s = MagicMock()
        s.to_dict.return_value = dict(c)
        coin_snaps.append(s)

    cur_snaps = []
    for n in currency_list:
        s = MagicMock()
        s.to_dict.return_value = dict(n)
        cur_snaps.append(s)

    coins_col = MagicMock()
    coins_col.document.return_value = coin_doc_ref
    coins_col.get.return_value = coin_snaps

    cur_col = MagicMock()
    cur_col.get.return_value = cur_snaps

    snaps_col = MagicMock()
    snap_q = MagicMock()
    snap_q.limit.return_value = snap_q
    if prev_snap is not None:
        ps = MagicMock()
        ps.to_dict.return_value = dict(prev_snap)
        snap_q.get.return_value = [ps]
    else:
        snap_q.get.return_value = []
    snaps_col.order_by.return_value = snap_q

    def _snap_doc(did):
        ref = MagicMock()
        ref.set.side_effect = lambda d: written["snap"].__setitem__(did, dict(d))
        return ref

    snaps_col.document.side_effect = _snap_doc

    hist_col = MagicMock()
    def _hist_doc(did):
        ref = MagicMock()
        ref.set.side_effect = lambda d: written["history"].__setitem__(did, dict(d))
        return ref
    hist_col.document.side_effect = _hist_doc

    quar_col = MagicMock()
    def _quar_doc(did):
        ref = MagicMock()
        ref.set.side_effect = lambda d: written["quarantine"].__setitem__(did, dict(d))
        return ref
    quar_col.document.side_effect = _quar_doc

    user_doc = MagicMock()
    def _user_subcol(name):
        return {
            "coins": coins_col,
            "currency": cur_col,
            "portfolio_snapshots": snaps_col,
            "portfolio_history": hist_col,
            "portfolio_snapshots_quarantine": quar_col,
        }.get(name, MagicMock())
    user_doc.collection.side_effect = _user_subcol

    users_col = MagicMock()
    users_col.document.return_value = user_doc
    mock_db.collection.return_value = users_col
    return mock_db, written


def test_refresh_strips_bid_ask_from_firestore_and_response(monkeypatch):
    coin = {
        "Quantity": 1,
        "greysheetGsid": "429",
        "cpgRetail": 120.0,
        "AI Estimated Value": "$120.00",
        "item_type": "coin",
        "Year": "1881",
        "Denomination": "Dollar",
        "Country": "USA",
        "Condition": "MS-64",
    }
    mock_db, written = _setup_mock_db([coin])
    monkeypatch.setattr(main, "db", mock_db)
    monkeypatch.setattr(main, "_authenticate_request", lambda auth, body_email=None, current_user=None: "u@example.com")
    monkeypatch.setattr(gs_module.GreysheetService, "validate_match", lambda *a, **k: (True, "ok"))
    monkeypatch.setattr(
        gs_module.GreysheetService,
        "get_pricing",
        lambda self, gsid: [{"CollectableId": 429, "PricingData": [{"Grade": 64, "GradeLabel": "MS-64", "CpgVal": "120.00", "GreyVal": "95.00", "GreyAskVal": "110.00"}]}],
    )

    main.app.dependency_overrides[get_current_user] = lambda: {"email": "u@example.com", "uid": "u1"}
    try:
        resp = client.post("/api/greysheet/refresh", json={"user_id": "u@example.com", "coin_id": "c1"})
    finally:
        main.app.dependency_overrides.pop(get_current_user, None)

    assert resp.status_code == 200
    body = resp.json()
    for fk in ("greysheet_bid", "greysheetBid", "greysheet_ask", "greysheetAsk"):
        assert fk not in body
        assert fk not in written["coin_update"][0]
    assert written["coin_update"][0]["valuation_source"] == "greysheet_cdn_cpg"
    assert written["coin_update"][0]["estimated_value"] == 120.0


def test_three_tier_floor_and_disclaimer_wording():
    # Branch A: CPG clamped to >= face value ($0.60 on Silver Dollar -> $1.00)
    a = main.compute_three_tier_valuation({"Denomination": "Dollar", "Country": "USA"}, 0.60)
    assert a["valuation_source"] == "greysheet_cdn_cpg"
    assert a["estimated_value"] == 1.00 and a["face_value"] == 1.00 and a["ai_value_basis"] == ""

    # Branch B: Unconfirmed with AI estimate > face
    b = main.compute_three_tier_valuation({"Denomination": "Quarter Dollar", "Country": "USA", "AI Estimated Value": "$14.50"}, 0.0)
    assert b["valuation_source"] == "ai_estimate_unconfirmed"
    assert b["estimated_value"] == 14.50
    assert b["ai_value_basis"] == "Unique Item, AI Estimate is $14.50 dollars, but we are unable to confirm from official databases"

    # Branch C1: Legal tender face-value floor must NEVER say "AI Estimate"
    c1 = main.compute_three_tier_valuation({"Denomination": "Half Dollar", "Country": "USA", "AI Estimated Value": "$0.10"}, 0.0)
    assert c1["valuation_source"] == "face_value_floor"
    assert c1["estimated_value"] == 0.50 and c1["AI Estimated Value"] == "$0.50"
    assert "AI Estimate" not in c1["ai_value_basis"]
    assert c1["ai_value_basis"].startswith("Legal-tender face value floor ($0.50)")

    # Branch C2: $0 face value -> Pending & appraisal disclaimer
    c2 = main.compute_three_tier_valuation({"Denomination": "10 Dollars", "Description": "Confederate States Note", "Country": "USA", "AI Estimated Value": ""}, 0.0)
    assert c2["valuation_source"] == "unconfirmed_appraisal_required"
    assert c2["estimated_value"] == 0.0 and c2["AI Estimated Value"] == "Pending"
    assert "AI Estimate" not in c2["ai_value_basis"]


def test_unconfirmed_coin_returns_defined_200_schema(monkeypatch):
    coin = {"Quantity": 1, "Denomination": "Dollar", "Country": "USA", "AI Estimated Value": ""}
    mock_db, written = _setup_mock_db([coin])
    monkeypatch.setattr(main, "db", mock_db)
    monkeypatch.setattr(main, "_authenticate_request", lambda auth, body_email=None, current_user=None: "u@example.com")
    monkeypatch.setattr(gs_module.GreysheetService, "resolve_gsid_hybrid", lambda *a, **k: None)

    main.app.dependency_overrides[get_current_user] = lambda: {"email": "u@example.com", "uid": "u1"}
    try:
        resp = client.post("/api/greysheet/refresh", json={"user_id": "u@example.com", "coin_id": "c_unconf"})
    finally:
        main.app.dependency_overrides.pop(get_current_user, None)

    assert resp.status_code == 200
    data = resp.json()
    assert data["status"] == "unconfirmed_fallback"
    assert data["cpg_retail"] == 0.0 and data["cpgRetail"] == 0.0
    assert data["estimated_value"] == 1.00 and data["face_value"] == 1.00
    assert data["valuation_source"] == "face_value_floor"
    assert data["greysheetGrade"] is None and data["greysheetName"] is None and data["gradeMatched"] is None
    assert len(written["coin_set"]) == 1 and written["coin_set"][0][1] is True


def test_snapshot_golden_schema_currency_below_face_and_guards(monkeypatch):
    coins = [
        {"Quantity": 2, "Denomination": "Dollar", "Country": "USA", "cpgRetail": 0.0, "estimated_value": 0.0, "melt_value": 24.0, "Cost": "$30.00", "Metal Content": "90% Silver"},
        {"Quantity": 1, "Denomination": "Cent", "Country": "USA", "cpgRetail": 5.0, "melt_value": 0.0, "Cost": "$1.00"},
    ]
    currency = [{"Quantity": 1, "Denomination": "$5", "Country": "USA", "estimated_value": 0.0, "Cost": "$5.00"}]
    mock_db, written = _setup_mock_db(coins, currency_list=currency, prev_snap=None)
    monkeypatch.setattr(main, "db", mock_db)
    main.app.dependency_overrides[require_admin_user] = lambda: {"role": "admin"}
    try:
        resp = client.post("/api/portfolio/snapshot/daily", json={"user_id": "u@example.com"})
    finally:
        main.app.dependency_overrides.pop(require_admin_user, None)

    assert resp.status_code == 200
    snap = next(iter(written["snap"].values()))
    # 2 * $1.00 face floor + 1 * $5.00 coin + 1 * $5.00 note = $12.00
    assert snap["coinsValue"] == 7.00
    assert snap["currencyValue"] == 5.00
    assert snap["portfolioValue"] == 12.00
    assert snap["meltValue"] == 48.00
    assert snap["acquisitionCost"] == 66.00
    assert snap["faceValue"] == 7.01


def test_snapshot_baseline_spike_drop_quarantine_and_override(monkeypatch):
    def _make_coins(val_each, n=12):
        return [{"Quantity": 1, "Denomination": "Dollar", "Country": "USA", "cpgRetail": val_each} for _ in range(n)]

    main.app.dependency_overrides[require_admin_user] = lambda: {"role": "admin"}
    try:
        # 1. Small baseline (< $500) bypasses outlier guard
        db_small, w_small = _setup_mock_db(_make_coins(200.0, 12), prev_snap={"portfolioValue": 300.0, "totalCoins": 12, "totalCurrency": 0})
        monkeypatch.setattr(main, "db", db_small)
        r_small = client.post("/api/portfolio/snapshot/daily", json={"user_id": "u"})
        assert r_small.json()["status"] == "success" and len(w_small["snap"]) == 1

        # 2. >5x spike quarantined without overwriting portfolio_snapshots
        db_spike, w_spike = _setup_mock_db(_make_coins(1000.0, 12), prev_snap={"portfolioValue": 1200.0, "totalCoins": 12, "totalCurrency": 0})
        monkeypatch.setattr(main, "db", db_spike)
        r_spike = client.post("/api/portfolio/snapshot/daily", json={"user_id": "u"})
        assert r_spike.json()["status"] == "quarantined_outlier"
        assert r_spike.json()["outlier_reason"] == "spike"
        assert len(w_spike["snap"]) == 0 and len(w_spike["quarantine"]) == 1

        # 3. >80% drop quarantined
        db_drop, w_drop = _setup_mock_db(_make_coins(10.0, 12), prev_snap={"portfolioValue": 2000.0, "totalCoins": 12, "totalCurrency": 0})
        monkeypatch.setattr(main, "db", db_drop)
        r_drop = client.post("/api/portfolio/snapshot/daily", json={"user_id": "u"})
        assert r_drop.json()["status"] == "quarantined_outlier" and r_drop.json()["outlier_reason"] == "drop"
        assert len(w_drop["snap"]) == 0 and len(w_drop["quarantine"]) == 1

        # 4. allow_outlier_override=True bypasses quarantine cleanly
        db_ov, w_ov = _setup_mock_db(_make_coins(1000.0, 12), prev_snap={"portfolioValue": 1200.0, "totalCoins": 12, "totalCurrency": 0})
        monkeypatch.setattr(main, "db", db_ov)
        r_ov = client.post("/api/portfolio/snapshot/daily", json={"user_id": "u", "allow_outlier_override": True})
        assert r_ov.json()["status"] == "success"
        snap_doc = next(iter(w_ov["snap"].values()))
        assert snap_doc["outlier_override_applied"] is True
    finally:
        main.app.dependency_overrides.pop(require_admin_user, None)


def test_firestore_indexes_contains_portfolio_snapshots():
    root = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
    for rel in ("numista_backend/firestore.indexes.json", "numista_mobile/firestore.indexes.json"):
        obj = json.load(open(os.path.join(root, rel), encoding="utf-8"))
        matches = [
            idx for idx in obj["indexes"]
            if idx.get("collectionGroup") == "portfolio_snapshots"
            and idx.get("fields") == [
                {"fieldPath": "is_outlier", "order": "ASCENDING"},
                {"fieldPath": "date", "order": "DESCENDING"},
            ]
        ]
        assert len(matches) == 1, f"Missing portfolio_snapshots index in {rel}"
