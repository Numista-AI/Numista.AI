"""
numista_backend/tests/test_dec013_valuation_safe.py
---------------------------------------------------
DEC-013 backend tests (B1, B2, B3) enforcing Eric's amended cap ladder
(AUTH 1CspGkf16_ofMssviyiqaY5NYeF11SQf2 / AMEND-1 1vfCjR5S2y8h8kaF58TReBVFApNv2b4gV):
- Unlimited (None): family_estate, founding_beta (flag or date-based), estate (Gold), power_user, admin
- 250 / day: free, pro (Copper), numismatist (Silver), dealer (Platinum), sovereign
- Fail-closed HTTP 503 on AuthFactsUnavailable; anonymous -> HTTP 403
- GET /api/valuation/allowance is strictly read-only (never increments _rate_limits)
- POST /api/portfolio/snapshot/daily includes unsold currency + world_items, excludes sold/supply/demo,
  and reads canonical Cost / Melt Value / Face Value / Denomination.
"""

import json
from unittest.mock import MagicMock, patch
import pytest
from fastapi import HTTPException
from fastapi.testclient import TestClient

import main as app_main
from main import app
from routes.deps import get_current_user, require_admin_user
import tier_gatekeeper


POST_CUTOFF_MS = tier_gatekeeper.BETA_SIGNUP_CUTOFF_MS + 86_400_000
PRE_CUTOFF_MS = tier_gatekeeper.BETA_SIGNUP_CUTOFF_MS - 86_400_000


@pytest.fixture(autouse=True)
def clean_deps():
    app.dependency_overrides.clear()
    yield
    app.dependency_overrides.clear()


def _mock_gemini_resp(val="$25 - $35"):
    m = MagicMock()
    m.text = json.dumps({
        "estimated_value": val,
        "confidence": "HIGH",
        "basis": "Mocked test valuation",
    })
    return m


# ── B1: Per-tier valuation daily cap & fail-closed ────────────────────────────

@pytest.mark.parametrize("tier_name,profile", [
    ("family_estate", {"tier": "family_estate", "is_lifetime_family_estate": True, "_auth_created_ms": POST_CUTOFF_MS, "_auth_is_anonymous": False}),
    ("founding_beta_flag", {"tier": "free", "beta_tester": True, "_auth_created_ms": POST_CUTOFF_MS, "_auth_is_anonymous": False}),
    ("founding_beta_date", {"tier": "free", "_auth_created_ms": PRE_CUTOFF_MS, "_auth_is_anonymous": False}),
    ("estate_gold", {"tier": "estate", "_auth_created_ms": POST_CUTOFF_MS, "_auth_is_anonymous": False}),
    ("power_user", {"tier": "power_user", "_auth_created_ms": POST_CUTOFF_MS, "_auth_is_anonymous": False}),
])
def test_b1_unlimited_tiers_never_429_on_251st_call(tier_name, profile):
    """B1: F&F (family_estate, founding_beta), Gold (estate), and power_user are unlimited."""
    assert tier_gatekeeper.get_valuation_daily_cap(profile) is None

    app.dependency_overrides[get_current_user] = lambda: {
        "uid": f"uid_{tier_name}",
        "email": f"{tier_name}@numista.ai",
        "firebase": {"sign_in_provider": "password"},
    }
    client = TestClient(app, raise_server_exceptions=False)

    with patch("tier_gatekeeper.get_user_profile", return_value=dict(profile)), \
         patch("main._check_and_increment_rate_cap") as mock_cap, \
         patch("main.genai_client.models.generate_content", return_value=_mock_gemini_resp()):
        resp = client.post(
            "/api/estimate_value_text",
            json={"year": "1921", "denomination": "Dollar", "program_series": "Morgan"},
        )
        assert resp.status_code == 200
        # Unlimited tiers bypass _check_and_increment_rate_cap completely (even on call 251+)
        mock_cap.assert_not_called()


def test_b1_admin_is_unlimited():
    """B1: Firebase admin: true is unlimited and bypasses profile cap."""
    app.dependency_overrides[get_current_user] = lambda: {
        "uid": "uid_admin",
        "email": "admin@numista.ai",
        "admin": True,
        "firebase": {"sign_in_provider": "password"},
    }
    client = TestClient(app, raise_server_exceptions=False)
    with patch("main._check_and_increment_rate_cap") as mock_cap, \
         patch("main.genai_client.models.generate_content", return_value=_mock_gemini_resp()):
        resp = client.post(
            "/api/estimate_value_text",
            json={"year": "1921", "denomination": "Dollar"},
        )
        assert resp.status_code == 200
        mock_cap.assert_not_called()


@pytest.mark.parametrize("tier_name", ["free", "pro", "numismatist", "dealer", "sovereign"])
def test_b1_capped_tiers_429_on_251st_call(tier_name):
    """B1: free, pro (Copper), numismatist (Silver), dealer (Platinum), sovereign cap at 250/day."""
    profile = {"tier": tier_name, "_auth_created_ms": POST_CUTOFF_MS, "_auth_is_anonymous": False}
    assert tier_gatekeeper.get_valuation_daily_cap(profile) == 250

    app.dependency_overrides[get_current_user] = lambda: {
        "uid": f"uid_{tier_name}",
        "email": f"{tier_name}@numista.ai",
        "firebase": {"sign_in_provider": "password"},
    }
    client = TestClient(app, raise_server_exceptions=False)

    # Simulate counter already at 250 -> 251st call raises 429
    def _at_limit(uid, endpoint, daily_limit, is_admin=False, amount=1, detail_message=None):
        assert daily_limit == 250
        raise HTTPException(status_code=429, detail=detail_message)

    with patch("tier_gatekeeper.get_user_profile", return_value=dict(profile)), \
         patch("main._check_and_increment_rate_cap", side_effect=_at_limit):
        resp = client.post(
            "/api/estimate_value_text",
            json={"year": "1964", "denomination": "Half Dollar"},
        )
        assert resp.status_code == 429
        detail = resp.json()["detail"]
        assert detail["error"] == "daily_valuation_cap_reached"
        assert detail["daily_limit"] == 250
        assert detail["remaining_today"] == 0
        assert detail["resets_at_utc"].endswith("T00:00:00Z")


def test_b1_auth_facts_unavailable_fails_closed_503():
    """B1: AuthFactsUnavailable must return HTTP 503 and never fall back to unlimited."""
    app.dependency_overrides[get_current_user] = lambda: {
        "uid": "uid_outage",
        "email": "outage@numista.ai",
        "firebase": {"sign_in_provider": "password"},
    }
    client = TestClient(app, raise_server_exceptions=False)

    with patch(
        "tier_gatekeeper.get_user_profile",
        side_effect=tier_gatekeeper.AuthFactsUnavailable("firebase down"),
    ):
        resp = client.post(
            "/api/estimate_value_text",
            json={"year": "1921", "denomination": "Dollar"},
        )
        assert resp.status_code == 503

        resp_allow = client.get("/api/valuation/allowance")
        assert resp_allow.status_code == 503


# ── B2: GET /api/valuation/allowance (read-only) ──────────────────────────────

@pytest.mark.parametrize("label,profile", [
    ("family_estate", {"tier": "family_estate", "is_lifetime_family_estate": True, "_auth_created_ms": POST_CUTOFF_MS, "_auth_is_anonymous": False}),
    ("founding_beta", {"tier": "free", "beta_tester": True, "_auth_created_ms": POST_CUTOFF_MS, "_auth_is_anonymous": False}),
    ("estate_gold", {"tier": "estate", "_auth_created_ms": POST_CUTOFF_MS, "_auth_is_anonymous": False}),
])
def test_b2_allowance_unlimited_tiers(label, profile):
    """B2: family_estate, founding_beta, and estate (Gold) return is_unlimited=True."""
    app.dependency_overrides[get_current_user] = lambda: {
        "uid": f"uid_{label}",
        "email": f"{label}@numista.ai",
        "firebase": {"sign_in_provider": "password"},
    }
    client = TestClient(app, raise_server_exceptions=False)
    with patch("tier_gatekeeper.get_user_profile", return_value=dict(profile)), \
         patch("main.read_rate_cap_count", return_value=12):
        resp = client.get("/api/valuation/allowance")
        assert resp.status_code == 200
        body = resp.json()
        assert body["is_unlimited"] is True
        assert body["daily_limit"] is None
        assert body["remaining_today"] is None
        assert body["used_today"] == 12
        assert body["resets_at_utc"].endswith("T00:00:00Z")


def test_b2_allowance_capped_tier_is_readonly():
    """B2: 250-cap tier returns daily_limit=250, is_unlimited=False, and calling twice never increments."""
    profile = {"tier": "pro", "_auth_created_ms": POST_CUTOFF_MS, "_auth_is_anonymous": False}
    app.dependency_overrides[get_current_user] = lambda: {
        "uid": "uid_copper",
        "email": "copper@numista.ai",
        "firebase": {"sign_in_provider": "password"},
    }
    client = TestClient(app, raise_server_exceptions=False)

    fake_doc = MagicMock()
    fake_snap = MagicMock()
    fake_snap.exists = True
    fake_snap.to_dict.return_value = {"count": 40}
    fake_doc.get.return_value = fake_snap

    fake_db = MagicMock()
    (
        fake_db.collection.return_value
        .document.return_value
        .collection.return_value
        .document.return_value
    ) = fake_doc

    with patch("tier_gatekeeper.get_user_profile", return_value=dict(profile)), \
         patch("routes.deps.db", fake_db):
        r1 = client.get("/api/valuation/allowance")
        r2 = client.get("/api/valuation/allowance")
        assert r1.status_code == 200
        assert r2.status_code == 200
        assert r1.json()["daily_limit"] == 250
        assert r1.json()["is_unlimited"] is False
        assert r1.json()["used_today"] == 40
        assert r1.json()["remaining_today"] == 210
        assert r2.json()["used_today"] == 40
        # Strictly read-only: .set() / .update() never called
        fake_doc.set.assert_not_called()
        fake_doc.update.assert_not_called()


def test_b2_allowance_anonymous_blocked():
    """B2: Anonymous user gets HTTP 403 on GET /api/valuation/allowance."""
    app.dependency_overrides[get_current_user] = lambda: {
        "uid": "anon_1",
        "firebase": {"sign_in_provider": "anonymous"},
    }
    client = TestClient(app, raise_server_exceptions=False)
    resp = client.get("/api/valuation/allowance")
    assert resp.status_code == 403


# ── B3: POST /api/portfolio/snapshot/daily fix (Item 7) ───────────────────────

class _FakeDoc:
    def __init__(self, doc_id, data):
        self.id = doc_id
        self._data = data

    def to_dict(self):
        return dict(self._data)


def test_b3_daily_snapshot_includes_currency_world_canonical_fields_and_excludes_sold_supply():
    """B3: Fixed snapshot/daily reads Cost/Melt Value/Face Value, includes currency + world_items,
    and excludes sold/supply/demo docs."""
    app.dependency_overrides[require_admin_user] = lambda: {
        "uid": "admin_1",
        "email": "admin@numista.ai",
        "admin": True,
    }

    coins = [
        # Owned coin with canonical 'Cost', 'Melt Value', and Denomination (no camelCase fields)
        _FakeDoc("c1", {
            "Year": "1954",
            "Denomination": "Half Dollar",
            "Metal Content": "90% Silver",
            "Cost": "$20.00",
            "Melt Value": "$12.50",
            "cpgRetail": 47.0,
            "Quantity": 2,
        }),
        # Sold coin (must be excluded)
        _FakeDoc("c_sold", {
            "Year": "1921",
            "Denomination": "Dollar",
            "Cost": "$50.00",
            "cpgRetail": 100.0,
            "status": "sold",
        }),
        # Supply item (must be excluded)
        _FakeDoc("c_supply", {
            "Denomination": "Folder",
            "Cost": "$15.00",
            "cpgRetail": 15.0,
            "item_type": "supply",
        }),
        # Demo item (must be excluded)
        _FakeDoc("c_demo", {
            "Denomination": "Dollar",
            "Cost": "$99.00",
            "cpgRetail": 99.0,
            "is_demo": True,
        }),
    ]
    currency = [
        _FakeDoc("cur1", {
            "Year": "1935A",
            "Denomination": "$1",
            "Cost": "$567.00",
            "AI Estimated Value": "$600.00",
            "Quantity": 1,
        }),
        # Sold currency (excluded)
        _FakeDoc("cur_sold", {
            "Denomination": "$20",
            "Cost": "$200.00",
            "status": "sold",
        }),
    ]
    world_items = [
        _FakeDoc("w1", {
            "Denomination": "Medal",
            "purchase_price": "$80.00",
            "estimated_value": "$120.00",
            "spot_value_at_entry": "$30.00",
            "Quantity": 1,
        }),
    ]

    written = {}

    class _FakeSubcol:
        def __init__(self, name, docs=None):
            self._name = name
            self._docs = docs or []

        def get(self):
            return list(self._docs)

        def document(self, doc_id):
            ref = MagicMock()
            def _set(payload):
                written[(self._name, doc_id)] = payload
            ref.set.side_effect = _set
            return ref

    class _FakeUserDoc:
        def collection(self, name):
            if name == "coins":
                return _FakeSubcol("coins", coins)
            if name == "currency":
                return _FakeSubcol("currency", currency)
            if name == "world_items":
                return _FakeSubcol("world_items", world_items)
            return _FakeSubcol(name)

    fake_db = MagicMock()
    fake_db.collection.return_value.document.return_value = _FakeUserDoc()

    client = TestClient(app, raise_server_exceptions=False)
    with patch.object(app_main, "db", fake_db):
        resp = client.post("/api/portfolio/snapshot/daily", json={"user_id": "collector@numista.ai"})
        assert resp.status_code == 200
        body = resp.json()
        assert body["status"] == "success"

        # Expected totals:
        # c1: value = 47*2 = 94, cost = 20*2 = 40, melt = 12.50*2 = 25, face = 0.50*2 = 1.00
        # cur1: value = 600, cost = 567, face = 1.00
        # w1: value = 120, cost = 80, melt = 30, face = 0.0
        # Total value = 814.0, cost = 687.0, melt = 55.0, face = 2.0
        assert body["snapshot"]["totalValue"] == 814.0
        snap_doc = [v for (col, _id), v in written.items() if col == "portfolio_snapshots"][0]
        assert snap_doc["portfolioValue"] == 814.0
        assert snap_doc["acquisitionCost"] == 687.0
        assert snap_doc["meltValue"] == 55.0
        assert snap_doc["faceValue"] == 2.0
        assert snap_doc["currencyCount"] == 1
        assert snap_doc["worldItemsCount"] == 1
