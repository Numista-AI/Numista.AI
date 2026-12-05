"""P5 Real-Path Firestore Emulator Integration Tests (D2, D3, D4, D5, D6, D9, D12).

Must run inside `firebase emulators:exec --only firestore --project demo-wave4-test ...`.
Uses a REAL google.cloud.firestore.Client connected to FIRESTORE_EMULATOR_HOST
with ZERO mocks of Firestore or backend service routes.
"""

from __future__ import annotations

import importlib.util
import json
import os
import sys
import uuid
from datetime import datetime, timezone
from pathlib import Path
from unittest.mock import MagicMock, patch

import pytest
from fastapi.testclient import TestClient
from google.auth.credentials import AnonymousCredentials
from google.cloud import firestore
from google.cloud.firestore_v1.client import Client as RealFirestoreClient

REPO_ROOT = Path(__file__).resolve().parents[2]
BACKEND_ROOT = REPO_ROOT / "numista_backend"
SCAN_ROOT = BACKEND_ROOT / "scan_service"
if str(BACKEND_ROOT) not in sys.path:
    sys.path.insert(0, str(BACKEND_ROOT))
if str(SCAN_ROOT) not in sys.path:
    sys.path.append(str(SCAN_ROOT))

if not os.environ.get("FIRESTORE_EMULATOR_HOST"):
    pytest.fail(
        "FIRESTORE_EMULATOR_HOST must be set (run under firebase emulators:exec --only firestore)"
    )

import main  # noqa: E402
from routes.deps import get_current_user, require_admin_user  # noqa: E402
import services.greysheet_service as gs_module  # noqa: E402

_scan_spec = importlib.util.spec_from_file_location(
    "scan_service_main_wave4_p5", str(SCAN_ROOT / "main.py")
)
scan_main = importlib.util.module_from_spec(_scan_spec)
_scan_spec.loader.exec_module(scan_main)

FORBIDDEN_WHOLESALE_KEYS = {
    "greysheetbid",
    "greysheetask",
    "greysheet_bid",
    "greysheet_ask",
    "greyval",
    "greyaskval",
    "gs_ask",
    "net_margin",
}


def _assert_no_bid_ask_keys(doc_dict: dict) -> None:
    lowered = {str(k).lower() for k in doc_dict.keys()}
    overlap = lowered & FORBIDDEN_WHOLESALE_KEYS
    assert not overlap, f"Wholesale bid/ask keys found in user document: {overlap}"


@pytest.fixture()
def emu_db():
    client = RealFirestoreClient(project="demo-wave4-test", credentials=AnonymousCredentials())
    assert isinstance(client, RealFirestoreClient) and not isinstance(client, MagicMock)
    uid = f"emu_user_{uuid.uuid4().hex[:8]}@numista.ai"
    orig_main_db = main.db
    orig_scan_db = scan_main.db
    main.db = client
    scan_main.db = client
    main.app.dependency_overrides[get_current_user] = lambda: {"uid": "emu_uid", "email": uid}
    main.app.dependency_overrides[require_admin_user] = lambda: {
        "uid": "emu_uid",
        "email": uid,
        "admin": True,
    }
    try:
        yield client, uid
    finally:
        main.db = orig_main_db
        scan_main.db = orig_scan_db
        main.app.dependency_overrides.clear()


def test_p5_refresh_full_backup_rollback_and_no_bid_ask(emu_db, monkeypatch):
    """D2 + D4 + D5 + D6: /api/greysheet/refresh creates full backup, scrubs bid/ask, preserves AI range, and rollback restores exact doc."""
    db_client, uid = emu_db
    coin_id = "coin_refresh_01"
    coin_ref = db_client.collection("users").document(uid).collection("coins").document(coin_id)
    original_doc = {
        "Year": "1921",
        "Mint Mark": "P",
        "Denomination": "Quarter Eagle",
        "Condition": "MS-63",
        "greysheetGsid": "429",
        "greysheetName": "Quarter Eagle Gold",
        "greysheetBid": 200.0,
        "greysheetAsk": 230.0,
        "greysheet_bid": 200.0,
        "greysheet_ask": 230.0,
        "AI Estimated Value": "$300.00 - $420.00",
        "customNote": "heirloom",
    }
    coin_ref.set(original_doc)

    monkeypatch.setattr(gs_module.GreysheetService, "get_collectible", lambda self, gsid: None)
    monkeypatch.setattr(gs_module.GreysheetService, "validate_match", lambda self, *a, **kw: (True, "ok"))
    monkeypatch.setattr(
        gs_module.GreysheetService,
        "get_pricing",
        lambda self, gsid: [
            {
                "CollectableId": gsid,
                "PricingData": [
                    {
                        "Grade": 63,
                        "GradeLabel": "MS-63",
                        "CpgVal": "365.00",
                        "GreyVal": "285.00",
                        "GreyAskVal": "315.00",
                        "PcgsVal": "370.00",
                        "NgcVal": "360.00",
                        "BlueBookVal": "240.00",
                        "IsCac": False,
                    }
                ],
            }
        ],
    )

    api_client = TestClient(main.app)
    resp = api_client.post(
        "/api/greysheet/refresh",
        json={"user_id": uid, "coin_id": coin_id},
        headers={"Authorization": "Bearer emu-token"},
    )
    assert resp.status_code == 200
    body = resp.json()
    _assert_no_bid_ask_keys(body)
    assert body["cpgRetail"] == 365.0
    backup_id = body["backup_id"]
    assert backup_id

    updated = coin_ref.get().to_dict()
    _assert_no_bid_ask_keys(updated)
    assert updated["cpgRetail"] == 365.0
    assert updated["cpg_retail"] == 365.0
    # D4: AI range untouched & D3: Quarter Eagle face_value == 2.50
    assert updated["AI Estimated Value"] == "$300.00 - $420.00"
    assert updated["face_value"] == 2.50

    # D2: Rollback restores original coin document fields completely
    restore_res = main.restore_coin_from_valuation_backup(uid, backup_id, target_db=db_client)
    assert restore_res["status"] == "restored"
    restored = coin_ref.get().to_dict()
    assert restored == original_doc


def test_p5_refresh_set_aggregate_and_batch_refresh_no_bid_ask(emu_db, monkeypatch):
    """D2 + D4 + D5 + D6: Set-aggregate branch & batch-refresh create backups and never write bid/ask or relabel AI Estimate."""
    db_client, uid = emu_db
    db_client.collection("coin_set_index").document("test-set-2026").set({
        "coins": [{"denomination": "1c"}, {"denomination": "25c"}, {"denomination": "1d"}]
    })

    set_ref = db_client.collection("users").document(uid).collection("coins").document("set_coin_1")
    set_ref.set({
        "name": "2026 Mint Set",
        "is_set": True,
        "set_id": "test-set-2026",
        "greysheetBid": 1.0,
        "greysheetAsk": 2.0,
    })

    batch_coin_ref = db_client.collection("users").document(uid).collection("coins").document("batch_coin_1")
    batch_coin_ref.set({
        "Year": "1921",
        "Denomination": "Dollar",
        "Condition": "MS-64",
        "greysheetGsid": "429",
        "greysheetBid": 40.0,
        "greysheetAsk": 45.0,
        "AI Estimated Value": "$50.00 - $70.00",
    })

    monkeypatch.setattr(
        gs_module.GreysheetService,
        "get_pricing",
        lambda self, gsid: [
            {
                "CollectableId": gsid,
                "PricingData": [
                    {
                        "Grade": 64,
                        "GradeLabel": "MS-64",
                        "CpgVal": "62.00",
                        "GreyVal": "48.00",
                        "GreyAskVal": "54.00",
                        "PcgsVal": "65.00",
                        "NgcVal": "60.00",
                    }
                ],
            }
        ],
    )

    api_client = TestClient(main.app)

    # Set-aggregate refresh
    r_set = api_client.post(
        "/api/greysheet/refresh",
        json={"user_id": uid, "coin_id": "set_coin_1"},
        headers={"Authorization": "Bearer emu-token"},
    )
    assert r_set.status_code == 200
    set_after = set_ref.get().to_dict()
    _assert_no_bid_ask_keys(set_after)
    assert set_after["cpgRetail"] == pytest.approx(5.85, abs=1e-6)
    assert "AI Estimated Value" not in set_after  # D4: never relabel retail as AI Estimate

    # Batch refresh
    r_batch = api_client.post(
        "/api/greysheet/batch-refresh",
        json={"user_id": uid},
        headers={"Authorization": "Bearer emu-token"},
    )
    assert r_batch.status_code == 200
    batch_after = batch_coin_ref.get().to_dict()
    _assert_no_bid_ask_keys(batch_after)
    assert batch_after["cpgRetail"] == 62.0
    assert batch_after["AI Estimated Value"] == "$50.00 - $70.00"

    backups = list(db_client.collection("users").document(uid).collection("coin_valuation_backups").get())
    assert len(backups) >= 2


def test_p5_refresh_unmapped_ai_range_and_face_floor_rules(emu_db, monkeypatch):
    """D3 + D4 + D6: Unmapped AI range kept intact with Eric disclaimer; face-value floor never says AI Estimate and never writes face_value=0.0."""
    db_client, uid = emu_db
    ai_coin_ref = db_client.collection("users").document(uid).collection("coins").document("unmapped_ai")
    ai_coin_ref.set({
        "Year": "1889",
        "Denomination": "Quarter around 1889",
        "AI Estimated Value": "$15.00 - $25.00",
    })
    face_coin_ref = db_client.collection("users").document(uid).collection("coins").document("unmapped_face")
    face_coin_ref.set({
        "Year": "1911",
        "Denomination": "Quarter Eagle",
        "face_value": 0.25,  # stale wrong value must not override 2.50
    })
    zero_coin_ref = db_client.collection("users").document(uid).collection("coins").document("unmapped_medal")
    zero_coin_ref.set({
        "Year": "2020",
        "Denomination": "Silver Round",
        "face_value": 5.0,  # D4: never overwrite existing face_value with 0.0
    })

    monkeypatch.setattr(gs_module.GreysheetService, "resolve_gsid_hybrid", lambda self, **kw: None)
    api_client = TestClient(main.app)

    r1 = api_client.post("/api/greysheet/refresh", json={"user_id": uid, "coin_id": "unmapped_ai"}, headers={"Authorization": "Bearer t"})
    assert r1.status_code == 200
    d1 = ai_coin_ref.get().to_dict()
    assert d1["AI Estimated Value"] == "$15.00 - $25.00"
    assert d1["face_value"] == 0.25
    assert "Unique Item, AI Estimate is $15.00 - $25.00 dollars, but we are unable to confirm from official databases" in d1["ai_value_basis"]

    r2 = api_client.post("/api/greysheet/refresh", json={"user_id": uid, "coin_id": "unmapped_face"}, headers={"Authorization": "Bearer t"})
    assert r2.status_code == 200
    d2 = face_coin_ref.get().to_dict()
    assert d2["face_value"] == 2.50
    assert d2["valuation_source"] == "face_value_floor"
    assert "ai estimate" not in d2["ai_value_basis"].lower()

    r3 = api_client.post("/api/greysheet/refresh", json={"user_id": uid, "coin_id": "unmapped_medal"}, headers={"Authorization": "Bearer t"})
    assert r3.status_code == 200
    d3 = zero_coin_ref.get().to_dict()
    assert d3["face_value"] == 5.0  # preserved, NOT overwritten with 0.0


def test_p5_daily_snapshot_outlier_quarantine_and_backfill(emu_db):
    """D6 + D9: Real /api/portfolio/snapshot/daily against Firestore Emulator quarantines >3x spike and respects allow_outlier_backfill."""
    db_client, uid = emu_db
    user_ref = db_client.collection("users").document(uid)
    user_ref.collection("portfolio_snapshots").document("2026-12-01").set({
        "date": "2026-12-01",
        "portfolioValue": 200.0,
        "totalCoins": 1,
    })
    # Spike item worth 1500 (> 3 * 200 = 600)
    user_ref.collection("coins").document("spike_1").set({
        "Denomination": "Dollar",
        "cpgRetail": 1500.0,
        "Quantity": 1,
    })

    api_client = TestClient(main.app)
    r_quarantine = api_client.post(
        "/api/portfolio/snapshot/daily",
        json={"user_id": uid},
        headers={"Authorization": "Bearer t"},
    )
    assert r_quarantine.status_code == 200
    assert r_quarantine.json()["status"] == "quarantined"
    assert r_quarantine.json()["outlier_reason"] == "spike"

    today_str = datetime.now(timezone.utc).strftime("%Y-%m-%d")
    assert not user_ref.collection("portfolio_snapshots").document(today_str).get().exists
    q_doc = user_ref.collection("portfolio_snapshots_quarantine").document(today_str).get()
    assert q_doc.exists and q_doc.to_dict()["is_outlier"] is True

    # Explicit backfill override writes active snapshot
    r_override = api_client.post(
        "/api/portfolio/snapshot/daily",
        json={"user_id": uid, "allow_outlier_backfill": True},
        headers={"Authorization": "Bearer t"},
    )
    assert r_override.status_code == 200
    assert r_override.json()["status"] == "success"
    s_doc = user_ref.collection("portfolio_snapshots").document(today_str).get()
    assert s_doc.exists and s_doc.to_dict()["outlier_override"] is True


def test_p5_estate_report_emulator_no_test_writes_for_live_account(emu_db):
    """D6 + D12: Real /generate_estate_report against Firestore Emulator blocks is_test on live UID and leaves estate_reports empty."""
    db_client, uid = emu_db
    scan_main.app.config["TESTING"] = True
    scan_main.limiter.enabled = False
    flask_client = scan_main.app.test_client()

    with patch.object(scan_main.fb_auth, "verify_id_token", return_value={"email": uid, "uid": "emu_uid"}):
        resp = flask_client.post(
            "/generate_estate_report",
            headers={"Authorization": "Bearer t", "Content-Type": "application/json"},
            data=json.dumps({
                "mode": "living_inventory",
                "state": "NY",
                "owner_name": "Live Collector",
                "report_date": "2026-12-05",
                "is_test": True,
            }),
        )
    assert resp.status_code == 400
    reports = list(db_client.collection("users").document(uid).collection("estate_reports").get())
    assert reports == []
