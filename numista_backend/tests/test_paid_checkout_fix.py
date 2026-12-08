"""
PAID-CHECKOUT-FIX Plan A (c5329a9d) + GEM Polish Items 1-5 Backend Tests.

Covers:
- T-PCF-01: exclude_from_founding_beta allowlist/dry-run/execute/audit & beta preservation
- T-PCF-02: Platinum ($9.99/mo, $99.00/yr) Checkout Session + custom_text + STRIPE_EXPECTED_MODE + STRIPE_RETURN_ORIGIN
- T-PCF-04: Manage Billing 200 no_billing_account + paying portal regression + error codes
- T-PCF-11: All 3 backend limit gates (vault 403, deepdive 429, invoice_scan 429)
- GEM Polish #3: MorganAllowedRoute.PRICING + deterministic pricing copilot plan
- GEM Polish #4: ANALYTICS_FREE_MONTHLY_CAP (10/month) free cap vs paid/Founding Beta unlimited
- Backwards test: Founding Beta keeps unlimited coins + Estate Suite; Free stays capped at 10 coins
"""

import os
import sys
from unittest.mock import MagicMock, patch
import pytest
from fastapi import FastAPI, HTTPException
from fastapi.testclient import TestClient

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import tier_gatekeeper
from routes import payment_routes, morgan_routes, analytics_routes
from routes.deps import get_current_user
from scripts.set_test_checkout_account import (
    parse_allowlist,
    parse_bool_flag,
    set_exclude_from_founding_beta,
)

PRE_CUTOFF_MS = tier_gatekeeper.BETA_SIGNUP_CUTOFF_MS - 86_400_000
POST_CUTOFF_MS = tier_gatekeeper.BETA_SIGNUP_CUTOFF_MS + 86_400_000


class _FakeSnap:
    def __init__(self, data=None):
        self._data = dict(data) if data is not None else None
        self.exists = data is not None

    def to_dict(self):
        return dict(self._data) if self._data is not None else None


class _FakeDocRef:
    def __init__(self, store, path):
        self._store = store
        self._path = path

    def get(self, transaction=None):
        return _FakeSnap(self._store.get(self._path))

    def set(self, payload, merge=False):
        if merge and self._path in self._store:
            cur = dict(self._store[self._path])
            cur.update(payload)
            self._store[self._path] = cur
        else:
            self._store[self._path] = dict(payload)


class _FakeCollection:
    def __init__(self, store, name, audit_log):
        self._store = store
        self._name = name
        self._audit_log = audit_log

    def document(self, doc_id):
        return _FakeDocRef(self._store, f"{self._name}/{doc_id}")

    def add(self, payload):
        self._audit_log.append(dict(payload))
        return None, None


class _FakeDB:
    def __init__(self, seed=None):
        self.store = dict(seed or {})
        self.audit_log = []

    def collection(self, name):
        return _FakeCollection(self.store, name, self.audit_log)


def _payment_client(fake_db, uid="uid_test_buyer", email="buyer@example.com"):
    app = FastAPI()
    app.include_router(payment_routes.router)
    app.dependency_overrides[get_current_user] = lambda: {
        "uid": uid,
        "email": email,
        "firebase": {"sign_in_provider": "password"},
    }
    return TestClient(app), app


# ── T-PCF-01: exclude_from_founding_beta + allowlisted audited script ────────

def test_T_PCF_01_exclude_flag_and_real_beta_untouched():
    pre_beta_real = {
        "_auth_created_ms": PRE_CUTOFF_MS,
        "_auth_is_anonymous": False,
    }
    pre_beta_excluded = {
        "_auth_created_ms": PRE_CUTOFF_MS,
        "_auth_is_anonymous": False,
        "exclude_from_founding_beta": True,
    }
    assert tier_gatekeeper.is_founding_beta(pre_beta_real) is True
    assert tier_gatekeeper.is_founding_beta(pre_beta_excluded) is False
    assert tier_gatekeeper.get_user_tier(pre_beta_excluded) == "free"
    assert tier_gatekeeper.get_user_allowance(pre_beta_excluded)["coins"] == 10
    # Backwards check: real Founding Beta keeps unlimited coins + Estate Suite
    assert tier_gatekeeper.get_user_tier(pre_beta_real) == "founding_beta"
    assert tier_gatekeeper.get_user_allowance(pre_beta_real)["coins"] is None
    assert tier_gatekeeper.estate_access(pre_beta_real) is True


def test_T_PCF_01_set_test_checkout_account_guards_and_audit():
    fdb = _FakeDB({"users/uid_qa_1": {"email": "qa@example.com"}})
    assert parse_allowlist("uid_qa_1, uid_qa_2") == {"uid_qa_1", "uid_qa_2"}
    assert parse_bool_flag("true") is True
    assert parse_bool_flag("false") is False

    # Non-allowlisted UID is refused
    with pytest.raises(PermissionError):
        set_exclude_from_founding_beta(
            fdb,
            uid="uid_real_beta",
            value=True,
            reason="unauthorized",
            actor="admin",
            allowlist_uids=["uid_qa_1"],
            execute=True,
            confirm_uid="uid_real_beta",
        )
    assert "users/uid_real_beta" not in fdb.store

    # Dry-run writes nothing
    dry = set_exclude_from_founding_beta(
        fdb,
        uid="uid_qa_1",
        value=True,
        reason="review 5 retest",
        actor="admin",
        allowlist_uids=["uid_qa_1"],
        execute=False,
    )
    assert dry["written"] is False
    assert fdb.store["users/uid_qa_1"].get("exclude_from_founding_beta") is None
    assert len(fdb.audit_log) == 0

    # Execute without matching confirm_uid fails
    with pytest.raises(ValueError):
        set_exclude_from_founding_beta(
            fdb,
            uid="uid_qa_1",
            value=True,
            reason="review 5 retest",
            actor="admin",
            allowlist_uids=["uid_qa_1"],
            execute=True,
            confirm_uid="wrong_uid",
        )

    # Execute with allowlisted UID + confirm_uid writes flag + audit entry
    res = set_exclude_from_founding_beta(
        fdb,
        uid="uid_qa_1",
        value=True,
        reason="review 5 retest",
        actor="admin",
        allowlist_uids=["uid_qa_1"],
        execute=True,
        confirm_uid="uid_qa_1",
    )
    assert res["written"] is True
    assert fdb.store["users/uid_qa_1"]["exclude_from_founding_beta"] is True
    assert len(fdb.audit_log) == 1
    assert fdb.audit_log[0]["target_uid"] == "uid_qa_1"
    assert fdb.audit_log[0]["new_value"] is True

    # Reversible back to False
    rev = set_exclude_from_founding_beta(
        fdb,
        uid="uid_qa_1",
        value=False,
        reason="cleanup",
        actor="admin",
        allowlist_uids=["uid_qa_1"],
        execute=True,
        confirm_uid="uid_qa_1",
    )
    assert rev["written"] is True
    assert fdb.store["users/uid_qa_1"]["exclude_from_founding_beta"] is False
    assert len(fdb.audit_log) == 2


# ── T-PCF-02: Platinum Checkout + custom_text + STRIPE_EXPECTED_MODE ─────────

@pytest.mark.parametrize("interval,expected_cents,period_phrase", [
    ("month", 999, "every month"),
    ("year", 9900, "every year"),
])
def test_T_PCF_02_platinum_checkout_session_and_custom_text(interval, expected_cents, period_phrase, monkeypatch):
    fdb = _FakeDB()
    client, app = _payment_client(fdb)
    monkeypatch.setenv("STRIPE_EXPECTED_MODE", "test")
    monkeypatch.setenv("STRIPE_RETURN_ORIGIN", "https://numista-vault--paid-checkout-test.web.app")
    try:
        with patch.object(payment_routes, "db", fdb), \
             patch.object(payment_routes.stripe, "api_key", "sk_test_fake"), \
             patch("routes.payment_routes.stripe.checkout.Session.create",
                   return_value=MagicMock(url="https://checkout.stripe.com/c/pay/cs_test_1", id="cs_test_1")) as spy:
            r = client.post("/api/stripe/create-checkout-session", json={"tier": "dealer", "interval": interval})
        assert r.status_code == 200, r.text
        kw = spy.call_args.kwargs
        item = kw["line_items"][0]["price_data"]
        assert item["product_data"]["name"] == "Numista.AI Platinum"
        assert "500 items" in item["product_data"]["description"]
        assert item["unit_amount"] == expected_cents
        assert item["recurring"]["interval"] == interval
        assert item["tax_behavior"] == "exclusive"
        assert kw["automatic_tax"] == {"enabled": True}
        submit_msg = kw["custom_text"]["submit"]["message"]
        assert f"Renews automatically {period_phrase} until canceled." in submit_msg
        assert "Settings -> Manage Billing" in submit_msg
        assert kw["success_url"] == "https://numista-vault--paid-checkout-test.web.app/#/settings?stripe=success"
        assert kw["cancel_url"] == "https://numista-vault--paid-checkout-test.web.app/#/settings?stripe=cancel"
    finally:
        app.dependency_overrides.clear()


def test_T_PCF_02_mode_guard_blocks_live_key_when_test_expected(monkeypatch):
    fdb = _FakeDB()
    client, app = _payment_client(fdb)
    monkeypatch.setenv("STRIPE_EXPECTED_MODE", "test")
    try:
        with patch.object(payment_routes, "db", fdb), \
             patch.object(payment_routes.stripe, "api_key", "sk_live_should_block"), \
             patch("routes.payment_routes.stripe.checkout.Session.create") as spy:
            r = client.post("/api/stripe/create-checkout-session", json={"tier": "dealer", "interval": "month"})
        assert r.status_code == 502
        spy.assert_not_called()
    finally:
        app.dependency_overrides.clear()


def test_T_PCF_02_mode_guard_blocks_test_key_when_live_expected(monkeypatch):
    fdb = _FakeDB()
    client, app = _payment_client(fdb)
    monkeypatch.setenv("STRIPE_EXPECTED_MODE", "live")
    try:
        with patch.object(payment_routes, "db", fdb), \
             patch.object(payment_routes.stripe, "api_key", "sk_test_should_block"), \
             patch("routes.payment_routes.stripe.checkout.Session.create") as spy:
            r = client.post("/api/stripe/create-checkout-session", json={"tier": "dealer", "interval": "month"})
        assert r.status_code == 502
        spy.assert_not_called()
    finally:
        app.dependency_overrides.clear()


# ── T-PCF-04: Manage Billing 200 no_billing_account + paying portal ──────────

def test_T_PCF_04_portal_no_billing_account_returns_200_structured(monkeypatch):
    fdb = _FakeDB()
    client, app = _payment_client(fdb)
    monkeypatch.setenv("STRIPE_EXPECTED_MODE", "test")
    try:
        with patch.object(payment_routes, "db", fdb), \
             patch.object(payment_routes.stripe, "api_key", "sk_test_fake"), \
             patch("routes.payment_routes.stripe.billing_portal.Session.create") as spy:
            r = client.post("/api/stripe/create-customer-portal")
        assert r.status_code == 200
        body = r.json()
        assert body["has_billing_account"] is False
        assert body["status"] == "no_billing_account"
        assert body["portal_url"] is None
        spy.assert_not_called()
    finally:
        app.dependency_overrides.clear()


def test_T_PCF_04_portal_paying_user_regression_and_return_origin(monkeypatch):
    fdb = _FakeDB({
        "entitlements/uid_test_buyer": {"stripe_customer_id": "cus_pay_1"},
        "stripe_customers/cus_pay_1": {"uid": "uid_test_buyer"},
    })
    client, app = _payment_client(fdb)
    monkeypatch.setenv("STRIPE_EXPECTED_MODE", "test")
    monkeypatch.setenv("STRIPE_RETURN_ORIGIN", "https://numista-vault--paid-checkout-test.web.app")
    try:
        with patch.object(payment_routes, "db", fdb), \
             patch.object(payment_routes.stripe, "api_key", "sk_test_fake"), \
             patch("routes.payment_routes.stripe.billing_portal.Session.create",
                   return_value=MagicMock(url="https://billing.stripe.com/session/test")) as spy:
            r = client.post("/api/stripe/create-customer-portal")
        assert r.status_code == 200
        body = r.json()
        assert body["has_billing_account"] is True
        assert body["portal_url"] == "https://billing.stripe.com/session/test"
        assert spy.call_args.kwargs["return_url"] == (
            "https://numista-vault--paid-checkout-test.web.app/?route=Settings%20%26%20Backup"
        )
    finally:
        app.dependency_overrides.clear()


# ── T-PCF-11: All 3 backend limit gates (vault 403, deepdive 429, invoice 429) ─

def test_T_PCF_11_all_three_limit_gates():
    import main as backend_main

    # 1. Vault coin limit (403 tier_limit_exceeded) — Free stays capped at 10 coins
    with patch.object(
        tier_gatekeeper,
        "load_entitlement_profile",
        return_value=({"stripe_tier": "free", "_auth_created_ms": POST_CUTOFF_MS, "_auth_is_anonymous": False}, {}),
    ), patch.object(tier_gatekeeper, "get_coin_count", return_value=11):
        with pytest.raises(HTTPException) as exc:
            tier_gatekeeper.check_and_enforce_coin_limit("uid_free_1")
        assert exc.value.status_code == 403
        assert exc.value.detail["error"] == "tier_limit_exceeded"
        assert exc.value.detail["stats"]["limit"] == 10

    # 2. Daily deepdive limit (429 daily_limit_exceeded)
    with patch.object(backend_main, "check_and_increment_daily_usage", return_value=False), \
         patch.object(
             backend_main,
             "load_entitlement_profile",
             return_value=({"stripe_tier": "free", "_auth_created_ms": POST_CUTOFF_MS, "_auth_is_anonymous": False}, {}),
         ):
        with pytest.raises(HTTPException) as exc_dd:
            backend_main._enforce_tier_daily_limit("uid_free_1", "free@example.com", "deepdive", is_admin=False)
        assert exc_dd.value.status_code == 429
        assert exc_dd.value.detail["error"] == "daily_limit_exceeded"
        assert exc_dd.value.detail["feature"] == "deepdive"
        assert exc_dd.value.detail["limit"] == 3

    # 3. Daily invoice_scan limit (429 daily_limit_exceeded)
    with patch.object(backend_main, "check_and_increment_daily_usage", return_value=False), \
         patch.object(
             backend_main,
             "load_entitlement_profile",
             return_value=({"stripe_tier": "free", "_auth_created_ms": POST_CUTOFF_MS, "_auth_is_anonymous": False}, {}),
         ):
        with pytest.raises(HTTPException) as exc_inv:
            backend_main._enforce_tier_daily_limit("uid_free_1", "free@example.com", "invoice_scan", is_admin=False)
        assert exc_inv.value.status_code == 429
        assert exc_inv.value.detail["error"] == "daily_limit_exceeded"
        assert exc_inv.value.detail["feature"] == "invoice_scan"
        assert exc_inv.value.detail["limit"] == 1

    # Admin bypasses daily limit
    with patch.object(backend_main, "check_and_increment_daily_usage", return_value=False) as spy:
        backend_main._enforce_tier_daily_limit("uid_admin", "admin@example.com", "invoice_scan", is_admin=True)
        spy.assert_not_called()


# ── GEM Polish #3: MorganAllowedRoute.PRICING & deterministic copilot route ──

def test_GEM_polish_3_morgan_pricing_route_and_copilot():
    assert morgan_routes.MorganAllowedRoute.PRICING.value == "Pricing"
    plan = morgan_routes._deterministic_copilot_plan("How do I upgrade to Platinum?", {"current_route": "Home Dashboard"})
    assert plan is not None
    assert "Platinum" in plan["response"]
    assert plan["actions"] == [{"action": "navigate_to", "route": "Pricing"}]


# ── GEM Polish #4: ANALYTICS_FREE_MONTHLY_CAP (10/month) ─────────────────────

def test_GEM_polish_4_analytics_free_monthly_cap_10():
    assert analytics_routes.ANALYTICS_FREE_MONTHLY_CAP == 10
    app = FastAPI()
    app.include_router(analytics_routes.analytics_router)
    app.dependency_overrides[get_current_user] = lambda: {"uid": "uid_free_ana", "email": "free@example.com"}
    client = TestClient(app)
    try:
        with patch("tier_gatekeeper.get_user_profile",
                   return_value={"stripe_tier": "free", "_auth_created_ms": POST_CUTOFF_MS, "_auth_is_anonymous": False}), \
             patch.object(analytics_routes, "check_and_increment_dual_rate_cap", return_value=(False, 0)):
            r = client.post("/api/analytics/morgan", json={"query": "break down my vault"})
        assert r.status_code == 429
        detail = r.json()["detail"]
        assert detail["limit"] == 10
        assert detail["feature"] == "morgan_analytics"
        assert "10" in detail["message"]
    finally:
        app.dependency_overrides.clear()


# ── R5-07: Active subscriber cannot create duplicate subscription (409) ──────

def test_R5_07_active_platinum_blocks_duplicate_checkout_409(monkeypatch):
    fdb = _FakeDB({
        "entitlements/uid_test_buyer": {"stripe_tier": "dealer", "stripe_customer_id": "cus_plat_1"},
        "users/uid_test_buyer": {"stripe_tier": "dealer", "subscription_status": "active"},
    })
    client, app = _payment_client(fdb)
    monkeypatch.setenv("STRIPE_EXPECTED_MODE", "test")
    try:
        with patch.object(payment_routes, "db", fdb), \
             patch.object(payment_routes.stripe, "api_key", "sk_test_fake"), \
             patch("routes.payment_routes.stripe.checkout.Session.create") as spy:
            r = client.post("/api/stripe/create-checkout-session", json={"tier": "dealer", "interval": "month"})
        assert r.status_code == 409
        detail = r.json()["detail"]
        assert detail["error"] == "already_subscribed"
        assert detail["current_tier"] == "dealer"
        assert "Manage Subscription & Receipts" in detail["message"]
        spy.assert_not_called()
    finally:
        app.dependency_overrides.clear()
