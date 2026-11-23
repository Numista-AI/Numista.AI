"""
tests/test_beta_cutoff_v11.py
-----------------------------
Real-path P5 / P5a verification suite for Beta Cutoff v1.1 (PLAN_BETA-CUTOFF-15DEC_v1.1_AG_20261122.md,
plan SHA8 3ad50354) + CoS/Gemini/SAG build notes N1-N3.

Real-path harness guarantees (§4.1):
- TestClient(app) with app.dependency_overrides EMPTY (never overriding get_current_user)
- ALLOW_UNAUTHENTICATED explicitly UNSET
- Only firebase_auth.verify_id_token is patched (below verify_firebase_bearer_token at routes/deps.py:54)
"""

from unittest.mock import MagicMock, patch

import pytest
from fastapi.testclient import TestClient

import routes.admin_beta_routes as admin_beta_routes
import routes.analytics_routes as analytics_routes
import routes.payment_routes as payment_routes
import routes.subaccount_routes as subaccount_routes
import tier_gatekeeper
from main import app
from tier_gatekeeper import (
    BETA_CUTOFF_UTC,
    BETA_SIGNUP_CUTOFF_MS,
    get_user_allowance,
    get_user_profile,
    get_user_tier,
    has_estate_access,
    is_lifetime_beta_entitled,
)


# ── Helpers ──────────────────────────────────────────────────────────────────

class _FakeDocSnap:
    def __init__(self, doc_id: str, data=None):
        self.id = doc_id
        self._data = dict(data) if data is not None else None
        self.exists = data is not None

    def to_dict(self):
        return dict(self._data) if self._data is not None else None


class _FakeQuery:
    def __init__(self, docs):
        self._docs = list(docs)

    def limit(self, n):
        return _FakeQuery(self._docs[:n])

    def stream(self):
        return iter(self._docs)


class _FakeSubCollection:
    def __init__(self, store: dict):
        self._store = store  # dict[doc_id, dict]

    def stream(self):
        return iter([_FakeDocSnap(k, v) for k, v in self._store.items()])

    def document(self, doc_id: str):
        store = self._store

        class _Ref:
            def get(self):
                return _FakeDocSnap(doc_id, store.get(doc_id))

            def set(self, payload, merge=False):
                if merge and doc_id in store:
                    store[doc_id].update(payload)
                else:
                    store[doc_id] = dict(payload)

            def delete(self):
                store.pop(doc_id, None)

        return _Ref()


class _FakeUsersCollection:
    def __init__(self, users_store: dict, subaccounts_store=None, coins_store=None):
        self._users = users_store
        self._subs = subaccounts_store if subaccounts_store is not None else {}
        self._coins = coins_store if coins_store is not None else {}

    def document(self, doc_id: str):
        users = self._users
        subs = self._subs
        coins = self._coins

        class _UserDocRef:
            def get(self):
                return _FakeDocSnap(doc_id, users.get(doc_id))

            def set(self, payload, merge=False):
                if merge and doc_id in users:
                    users[doc_id].update(payload)
                else:
                    users[doc_id] = dict(payload)

            def collection(self, name: str):
                if name == "subaccounts":
                    return _FakeSubCollection(subs.setdefault(doc_id, {}))
                if name == "coins":
                    return _FakeSubCollection(coins.setdefault(doc_id, {}))
                return _FakeSubCollection({})

        return _UserDocRef()

    def where(self, field: str, op: str, value):
        matches = []
        if op == "==":
            for doc_id, data in self._users.items():
                if data.get(field) == value:
                    matches.append(_FakeDocSnap(doc_id, data))
        return _FakeQuery(matches)


class _FakeFirestoreDB:
    def __init__(self, users=None, stripe_events=None, subaccounts=None, coins=None):
        self.users = dict(users or {})
        self.stripe_events = dict(stripe_events or {})
        self.subaccounts = dict(subaccounts or {})
        self.coins = dict(coins or {})

    def collection(self, name: str):
        if name == "users":
            return _FakeUsersCollection(self.users, self.subaccounts, self.coins)
        if name == "stripe_events":
            return _FakeSubCollection(self.stripe_events)
        return _FakeSubCollection({})


def _auth_record(uid: str, created_ms: int, email: str = None, providers: int = 1):
    rec = MagicMock(name=f"UserRecord({uid})")
    rec.uid = uid
    rec.email = email
    rec.user_metadata.creation_timestamp = created_ms
    rec.provider_data = [MagicMock() for _ in range(providers)]
    return rec


def _decoded_token(uid: str, email: str = None, admin: bool = False, provider: str = "password"):
    tok = {
        "uid": uid,
        "user_id": uid,
        "admin": admin,
        "firebase": {"sign_in_provider": provider},
    }
    if email is not None:
        tok["email"] = email
    return tok


@pytest.fixture(autouse=True)
def _strict_p5a_isolation(monkeypatch):
    """Enforce §4.1 real-path harness: empty dependency_overrides and ALLOW_UNAUTHENTICATED unset."""
    monkeypatch.delenv("ALLOW_UNAUTHENTICATED", raising=False)
    monkeypatch.delenv("STRIPE_WEBHOOK_SECRET", raising=False)
    tier_gatekeeper._auth_facts_by_uid.cache_clear()
    app.dependency_overrides.clear()
    assert app.dependency_overrides == {}
    yield
    tier_gatekeeper._auth_facts_by_uid.cache_clear()
    app.dependency_overrides.clear()


# ==============================================================================
# T1: Unit tests — get_user_profile email/uid merge (D3) + N2/G2 + §3.2 matrix
# ==============================================================================

def test_t1_email_uid_merge_beta_tester_all_three_placements():
    """T1: beta_tester: true on users/{email} only, users/{uid} only, or both -> founding_beta + estate."""
    post_cutoff_ms = 1797768000000  # 20 Dec 2026
    cases = [
        {"friend@example.com": {"beta_tester": True}},
        {"uid_friend": {"beta_tester": True}},
        {"friend@example.com": {"beta_tester": True}, "uid_friend": {"beta_tester": True}},
    ]
    for store in cases:
        tier_gatekeeper._auth_facts_by_uid.cache_clear()
        fdb = _FakeFirestoreDB(users=store)
        with patch.object(tier_gatekeeper, "db", fdb), \
             patch("tier_gatekeeper.firebase_auth.get_user",
                   return_value=_auth_record("uid_friend", post_cutoff_ms, email="friend@example.com")):
            profile = get_user_profile(
                "uid_friend",
                uid_for_auth="uid_friend",
                sign_in_provider="password",
                email_for_profile="friend@example.com",
            )
            assert get_user_tier(profile) == "founding_beta"
            assert has_estate_access(profile) is True
            assert is_lifetime_beta_entitled(profile) is True
            assert get_user_allowance(profile) == {"coins": None, "deepdive": 1500, "invoice_scan": 750}


def test_t1_n2_non_boolean_tier_overlay_preserves_higher_paid_tier():
    """N2/G2: stale stripe_tier='free' on users/{uid} must NOT hide paid stripe_tier='estate' on users/{email}."""
    post_cutoff_ms = 1797768000000
    fdb = _FakeFirestoreDB(users={
        "paid@example.com": {"stripe_tier": "estate"},
        "uid_paid": {"stripe_tier": "free"},
    })
    with patch.object(tier_gatekeeper, "db", fdb), \
         patch("tier_gatekeeper.firebase_auth.get_user",
               return_value=_auth_record("uid_paid", post_cutoff_ms, email="paid@example.com")):
        profile = get_user_profile(
            "uid_paid",
            uid_for_auth="uid_paid",
            sign_in_provider="password",
            email_for_profile="paid@example.com",
        )
    assert get_user_tier(profile) == "estate"
    assert has_estate_access(profile) is True
    assert get_user_allowance(profile)["coins"] == 1000


def test_t1_n2_power_user_boolean_flag_ignored_tier_honored():
    """N2/G2: boolean power_user=True does NOT elevate limits or never_prompt_payment; tier='power_user' does."""
    flag_only = {"power_user": True}
    assert get_user_tier(flag_only) == "free"
    assert is_lifetime_beta_entitled(flag_only) is False
    assert has_estate_access(flag_only) is False

    tier_named = {"stripe_tier": "power_user"}
    assert get_user_tier(tier_named) == "power_user"
    assert is_lifetime_beta_entitled(tier_named) is True
    assert has_estate_access(tier_named) is True
    assert get_user_allowance(tier_named) == {"coins": None, "deepdive": None, "invoice_scan": None}


def test_t1_per_tier_entitlement_matrix():
    """Verify §3.2 per-tier table for estate_access and never_prompt_payment."""
    expected = [
        ({"stripe_tier": "free"}, False, False),
        ({"stripe_tier": "pro"}, True, False),
        ({"stripe_tier": "numismatist"}, False, False),
        ({"stripe_tier": "dealer"}, False, False),
        ({"stripe_tier": "estate"}, True, False),
        ({"stripe_tier": "family_estate"}, True, False),
        ({"is_lifetime_family_estate": True}, True, True),
        ({"is_ai_qc_account": True}, True, True),
        ({"beta_tester": True}, True, True),
        ({"_auth_created_ms": 1797310799999, "_auth_is_anonymous": False}, True, True),
        ({"stripe_tier": "sovereign"}, True, False),
        ({"stripe_tier": "power_user"}, True, True),
    ]
    for profile, exp_estate, exp_never_prompt in expected:
        assert has_estate_access(profile) is exp_estate, f"estate_access mismatch for {profile}"
        assert is_lifetime_beta_entitled(profile) is exp_never_prompt, f"never_prompt mismatch for {profile}"


# ==============================================================================
# T2-T6: Exact-Request P5a — GET /api/stripe/subscription-status
# ==============================================================================

def test_t2_subscription_status_unauthenticated_and_invalid_token_returns_401():
    """T2: GET /api/stripe/subscription-status?uid=u1 without header or invalid token -> 401."""
    client = TestClient(app, raise_server_exceptions=False)

    resp_no_header = client.get("/api/stripe/subscription-status?uid=u1")
    assert resp_no_header.status_code == 401

    with patch("routes.deps.firebase_auth.verify_id_token", side_effect=Exception("invalid token")):
        resp_bad = client.get(
            "/api/stripe/subscription-status?uid=u1",
            headers={"Authorization": "Bearer bad-token"},
        )
    assert resp_bad.status_code == 401


def test_t3_subscription_status_14_dec_235959_999_et_founding_beta():
    """T3: 14 Dec 2026 23:59:59.999 ET (1797310799999 ms) -> founding_beta, estate_access, never_prompt."""
    fdb = _FakeFirestoreDB()
    client = TestClient(app, raise_server_exceptions=False)
    tok = _decoded_token("uid_t3", "t3@example.com")
    with patch("routes.deps.firebase_auth.verify_id_token", return_value=tok), \
         patch.object(tier_gatekeeper, "db", fdb), \
         patch("routes.payment_routes.get_coin_count", return_value=42), \
         patch("tier_gatekeeper.firebase_auth.get_user",
               return_value=_auth_record("uid_t3", 1797310799999, email="t3@example.com")):
        resp = client.get(
            "/api/stripe/subscription-status?uid=uid_t3",
            headers={"Authorization": "Bearer valid-t3-token"},
        )
    assert resp.status_code == 200
    body = resp.json()
    assert body["stripe_tier"] == "founding_beta"
    assert body["estate_access"] is True
    assert body["is_beta_tester"] is True
    assert body["never_prompt_payment"] is True
    assert body["unlimited"] is True
    assert body["coin_limit"] is None
    assert body["beta_cutoff_utc"] == BETA_CUTOFF_UTC
    assert body["daily_ai_allowance"] == {"deepdive": 1500, "invoice_scan": 750}


def test_t4_subscription_status_15_dec_000000_et_free():
    """T4: 15 Dec 2026 00:00:00 ET (1797310800000 ms), no flag -> free, coin_limit=10."""
    fdb = _FakeFirestoreDB()
    client = TestClient(app, raise_server_exceptions=False)
    tok = _decoded_token("uid_t4", "t4@example.com")
    with patch("routes.deps.firebase_auth.verify_id_token", return_value=tok), \
         patch.object(tier_gatekeeper, "db", fdb), \
         patch("routes.payment_routes.get_coin_count", return_value=3), \
         patch("tier_gatekeeper.firebase_auth.get_user",
               return_value=_auth_record("uid_t4", BETA_SIGNUP_CUTOFF_MS, email="t4@example.com")):
        resp = client.get(
            "/api/stripe/subscription-status?uid=uid_t4",
            headers={"Authorization": "Bearer valid-t4-token"},
        )
    assert resp.status_code == 200
    body = resp.json()
    assert body["stripe_tier"] == "free"
    assert body["estate_access"] is False
    assert body["is_beta_tester"] is False
    assert body["never_prompt_payment"] is False
    assert body["unlimited"] is False
    assert body["coin_limit"] == 10
    assert body["beta_cutoff_utc"] == "2026-12-15T05:00:00Z"


def test_t5_subscription_status_post_cutoff_with_beta_tester_flag_is_founding_beta():
    """T5: 20 Dec 2026 (1797768000000 ms) + beta_tester: true (on users/{email}) -> founding_beta."""
    fdb = _FakeFirestoreDB(users={"t5@example.com": {"beta_tester": True}})
    client = TestClient(app, raise_server_exceptions=False)
    tok = _decoded_token("uid_t5", "t5@example.com")
    with patch("routes.deps.firebase_auth.verify_id_token", return_value=tok), \
         patch.object(tier_gatekeeper, "db", fdb), \
         patch("routes.payment_routes.get_coin_count", return_value=0), \
         patch("tier_gatekeeper.firebase_auth.get_user",
               return_value=_auth_record("uid_t5", 1797768000000, email="t5@example.com")):
        resp = client.get(
            "/api/stripe/subscription-status?uid=uid_t5",
            headers={"Authorization": "Bearer valid-t5-token"},
        )
    assert resp.status_code == 200
    body = resp.json()
    assert body["stripe_tier"] == "founding_beta"
    assert body["estate_access"] is True
    assert body["is_beta_tester"] is True
    assert body["never_prompt_payment"] is True
    assert body["unlimited"] is True


def test_t6_subscription_status_auth_failure_returns_503():
    """T6: firebase_auth.get_user raises -> HTTP 503."""
    fdb = _FakeFirestoreDB()
    client = TestClient(app, raise_server_exceptions=False)
    tok = _decoded_token("uid_t6", "t6@example.com")
    with patch("routes.deps.firebase_auth.verify_id_token", return_value=tok), \
         patch.object(tier_gatekeeper, "db", fdb), \
         patch("tier_gatekeeper.firebase_auth.get_user", side_effect=RuntimeError("auth down")):
        resp = client.get(
            "/api/stripe/subscription-status?uid=uid_t6",
            headers={"Authorization": "Bearer valid-t6-token"},
        )
    assert resp.status_code == 503


# ==============================================================================
# T7: Exact-Request P5a — POST /api/v1/family/subaccounts
# ==============================================================================

def test_t7_subaccounts_founding_beta_unlimited_and_free_capped_and_503():
    """T7: founding_beta allowed with 1+ existing; post-cutoff free blocked at 1; 503 on AuthFactsUnavailable;
    admin acting for another parent resolves parent uid via get_user_by_email."""
    client = TestClient(app, raise_server_exceptions=False)
    payload = {
        "parent_email": "beta_parent@example.com",
        "child_alias": "Heir Two",
        "relationship": "Daughter",
        "permission_level": "VIEW_ONLY",
        "bequest_percentage": 50.0,
    }

    # (a) Founding Beta with 2 existing subaccounts -> 200 (unlimited, no 403)
    fdb_beta = _FakeFirestoreDB(
        subaccounts={"beta_parent@example.com": {"sub_1": {"child_id": "sub_1"}, "sub_2": {"child_id": "sub_2"}}}
    )
    tok_beta = _decoded_token("uid_beta_parent", "beta_parent@example.com")
    with patch("routes.deps.firebase_auth.verify_id_token", return_value=tok_beta), \
         patch.object(tier_gatekeeper, "db", fdb_beta), \
         patch.object(subaccount_routes, "get_db", return_value=fdb_beta), \
         patch("tier_gatekeeper.firebase_auth.get_user",
               return_value=_auth_record("uid_beta_parent", 1797310799999, email="beta_parent@example.com")):
        resp = client.post(
            "/api/v1/family/subaccounts",
            headers={"Authorization": "Bearer valid-beta-token"},
            json=payload,
        )
    assert resp.status_code == 200
    assert resp.json()["child_alias"] == "Heir Two"

    # (b) Post-cutoff free user with 1 existing subaccount -> 403
    tier_gatekeeper._auth_facts_by_uid.cache_clear()
    fdb_free = _FakeFirestoreDB(
        subaccounts={"free_parent@example.com": {"sub_1": {"child_id": "sub_1"}}}
    )
    tok_free = _decoded_token("uid_free_parent", "free_parent@example.com")
    with patch("routes.deps.firebase_auth.verify_id_token", return_value=tok_free), \
         patch.object(tier_gatekeeper, "db", fdb_free), \
         patch.object(subaccount_routes, "get_db", return_value=fdb_free), \
         patch("tier_gatekeeper.firebase_auth.get_user",
               return_value=_auth_record("uid_free_parent", 1797310800000, email="free_parent@example.com")):
        resp_free = client.post(
            "/api/v1/family/subaccounts",
            headers={"Authorization": "Bearer valid-free-token"},
            json={**payload, "parent_email": "free_parent@example.com"},
        )
    assert resp_free.status_code == 403
    assert "Free tier allows 1 family sub-account" in resp_free.json()["detail"]

    # (c) Admin acting for another parent resolves parent's UID (never passes admin's own uid)
    tier_gatekeeper._auth_facts_by_uid.cache_clear()
    fdb_adm = _FakeFirestoreDB(
        subaccounts={"other_parent@example.com": {"sub_1": {"child_id": "sub_1"}}}
    )
    tok_admin = _decoded_token("uid_admin_self", "admin@numista.ai", admin=True)
    parent_rec = _auth_record("uid_other_parent", 1797310799999, email="other_parent@example.com")
    with patch("routes.deps.firebase_auth.verify_id_token", return_value=tok_admin), \
         patch.object(tier_gatekeeper, "db", fdb_adm), \
         patch.object(subaccount_routes, "get_db", return_value=fdb_adm), \
         patch("routes.subaccount_routes.firebase_auth.get_user_by_email", return_value=parent_rec) as by_email, \
         patch("tier_gatekeeper.firebase_auth.get_user", return_value=parent_rec) as by_uid:
        resp_adm = client.post(
            "/api/v1/family/subaccounts",
            headers={"Authorization": "Bearer valid-admin-token"},
            json={**payload, "parent_email": "other_parent@example.com"},
        )
    assert resp_adm.status_code == 200
    by_email.assert_called_once_with("other_parent@example.com")
    by_uid.assert_called_once_with("uid_other_parent")

    # (d) AuthFactsUnavailable -> 503
    tier_gatekeeper._auth_facts_by_uid.cache_clear()
    with patch("routes.deps.firebase_auth.verify_id_token", return_value=tok_beta), \
         patch.object(tier_gatekeeper, "db", fdb_beta), \
         patch.object(subaccount_routes, "get_db", return_value=fdb_beta), \
         patch("tier_gatekeeper.firebase_auth.get_user", side_effect=RuntimeError("auth down")):
        resp_503 = client.post(
            "/api/v1/family/subaccounts",
            headers={"Authorization": "Bearer valid-beta-token"},
            json=payload,
        )
    assert resp_503.status_code == 503


# ==============================================================================
# T8: Exact-Request P5a — POST /api/analytics/morgan
# ==============================================================================

def test_t8_morgan_analytics_founding_beta_exempt_free_capped_and_503():
    """T8: founding_beta exempt from ANALYTICS_FREE_MONTHLY_CAP (200); free over cap -> 429; Auth down -> 503."""
    client = TestClient(app, raise_server_exceptions=False)
    fdb = _FakeFirestoreDB()
    tok_beta = _decoded_token("uid_morgan_beta", "mbeta@example.com")

    # (a) Founding Beta bypasses rate cap entirely -> 200
    with patch("routes.deps.firebase_auth.verify_id_token", return_value=tok_beta), \
         patch.object(tier_gatekeeper, "db", fdb), \
         patch.object(analytics_routes, "db", fdb), \
         patch.object(analytics_routes, "genai_client", None), \
         patch.object(analytics_routes, "check_and_increment_dual_rate_cap") as cap_spy, \
         patch("tier_gatekeeper.firebase_auth.get_user",
               return_value=_auth_record("uid_morgan_beta", 1797310799999, email="mbeta@example.com")):
        resp = client.post(
            "/api/analytics/morgan",
            headers={"Authorization": "Bearer valid-mbeta-token"},
            json={"query": "total value"},
        )
    assert resp.status_code == 200
    cap_spy.assert_not_called()

    # (b) Post-cutoff free user over cap -> 429
    from fastapi import HTTPException as _HTTPException
    tier_gatekeeper._auth_facts_by_uid.cache_clear()
    tok_free = _decoded_token("uid_morgan_free", "mfree@example.com")
    with patch("routes.deps.firebase_auth.verify_id_token", return_value=tok_free), \
         patch.object(tier_gatekeeper, "db", fdb), \
         patch.object(analytics_routes, "db", fdb), \
         patch.object(analytics_routes, "genai_client", None), \
         patch.object(
             analytics_routes,
             "check_and_increment_dual_rate_cap",
             side_effect=_HTTPException(status_code=429, detail="limit"),
         ) as cap_spy_free, \
         patch("tier_gatekeeper.firebase_auth.get_user",
               return_value=_auth_record("uid_morgan_free", 1797310800000, email="mfree@example.com")):
        resp_429 = client.post(
            "/api/analytics/morgan",
            headers={"Authorization": "Bearer valid-mfree-token"},
            json={"query": "total value"},
        )
    assert resp_429.status_code == 429
    assert "Upgrade to Pro" in resp_429.json()["detail"]
    cap_spy_free.assert_called_once()

    # (c) AuthFactsUnavailable -> 503
    tier_gatekeeper._auth_facts_by_uid.cache_clear()
    with patch("routes.deps.firebase_auth.verify_id_token", return_value=tok_beta), \
         patch.object(tier_gatekeeper, "db", fdb), \
         patch("tier_gatekeeper.firebase_auth.get_user", side_effect=RuntimeError("auth down")):
        resp_503 = client.post(
            "/api/analytics/morgan",
            headers={"Authorization": "Bearer valid-mbeta-token"},
            json={"query": "total value"},
        )
    assert resp_503.status_code == 503


# ==============================================================================
# T9: Exact-Request P5a — POST /api/stripe/create-checkout-session (D5)
# ==============================================================================

def test_t9_create_checkout_session_guest_403_and_signed_in_200():
    """T9: anonymous or empty-email user -> 403; signed-in user (voluntary checkout) -> 200."""
    client = TestClient(app, raise_server_exceptions=False)

    # (a) Anonymous user -> 403
    anon_tok = _decoded_token("uid_guest", email=None, provider="anonymous")
    with patch("routes.deps.firebase_auth.verify_id_token", return_value=anon_tok):
        resp_anon = client.post(
            "/api/stripe/create-checkout-session",
            headers={"Authorization": "Bearer guest-token"},
            json={"tier": "pro"},
        )
    assert resp_anon.status_code == 403
    assert "Guests must sign in" in resp_anon.json()["detail"]

    # (b) Empty email (non-anonymous) -> 403
    no_email_tok = _decoded_token("uid_no_email", email="", provider="password")
    with patch("routes.deps.firebase_auth.verify_id_token", return_value=no_email_tok):
        resp_no_email = client.post(
            "/api/stripe/create-checkout-session",
            headers={"Authorization": "Bearer no-email-token"},
            json={"tier": "pro"},
        )
    assert resp_no_email.status_code == 403

    # (c) Signed-in user -> 200 and subscription_data.metadata populated
    signed_tok = _decoded_token("uid_buyer", email="buyer@example.com", provider="password")
    mock_session = MagicMock()
    mock_session.url = "https://checkout.stripe.com/c/pay/cs_test_123"
    mock_session.id = "cs_test_123"
    with patch("routes.deps.firebase_auth.verify_id_token", return_value=signed_tok), \
         patch.object(payment_routes.stripe, "api_key", "sk_test_fake"), \
         patch("routes.payment_routes.stripe.checkout.Session.create", return_value=mock_session) as create_mock:
        resp_ok = client.post(
            "/api/stripe/create-checkout-session",
            headers={"Authorization": "Bearer buyer-token"},
            json={"tier": "estate"},
        )
    assert resp_ok.status_code == 200
    assert resp_ok.json() == {
        "checkout_url": "https://checkout.stripe.com/c/pay/cs_test_123",
        "session_id": "cs_test_123",
    }
    kwargs = create_mock.call_args.kwargs
    assert kwargs["subscription_data"]["metadata"]["user_uid"] == "uid_buyer"
    assert kwargs["subscription_data"]["metadata"]["user_email"] == "buyer@example.com"


# ==============================================================================
# T10: Exact-Request P5a — POST /api/stripe/webhook (D6 + N3/G3 real Stripe shape)
# ==============================================================================

def _real_subscription_deleted_event(event_id: str, customer_id: str) -> dict:
    """Real Stripe customer.subscription.deleted payload: Subscription object has `customer`
    (cus_...) and NO `client_reference_id` or `customer_email` (N3/G3)."""
    return {
        "id": event_id,
        "object": "event",
        "type": "customer.subscription.deleted",
        "data": {
            "object": {
                "id": f"sub_{event_id}",
                "object": "subscription",
                "customer": customer_id,
                "status": "canceled",
                "metadata": {},
            }
        },
    }


def test_t10_webhook_subscription_deleted_real_stripe_shapes():
    """T10 (a)-(e) with real Stripe Subscription payloads resolved via stripe_customer_id (N3/G3)."""
    client = TestClient(app, raise_server_exceptions=False)

    # (a) uid doc matched via stripe_customer_id; pre-cutoff founding_beta -> NO coin lock
    fdb_a = _FakeFirestoreDB(users={
        "uid_beta_a": {"stripe_customer_id": "cus_beta_a", "stripe_tier": "pro", "email": "a@example.com"}
    })
    with patch.object(payment_routes, "db", fdb_a), \
         patch.object(tier_gatekeeper, "db", fdb_a), \
         patch("routes.payment_routes.lock_overflow_coins") as lock_a, \
         patch("tier_gatekeeper.firebase_auth.get_user",
               return_value=_auth_record("uid_beta_a", 1797310799999, email="a@example.com")):
        resp_a = client.post(
            "/api/stripe/webhook",
            json=_real_subscription_deleted_event("evt_t10a", "cus_beta_a"),
        )
    assert resp_a.status_code == 200
    lock_a.assert_not_called()
    assert fdb_a.users["uid_beta_a"]["subscription_status"] == "canceled"

    # (b) email doc matched via stripe_customer_id; pre-cutoff founding_beta -> NO coin lock
    tier_gatekeeper._auth_facts_by_uid.cache_clear()
    fdb_b = _FakeFirestoreDB(users={
        "b@example.com": {"stripe_customer_id": "cus_beta_b", "stripe_tier": "pro"}
    })
    rec_b = _auth_record("uid_beta_b", 1797310799999, email="b@example.com")
    with patch.object(payment_routes, "db", fdb_b), \
         patch.object(tier_gatekeeper, "db", fdb_b), \
         patch("routes.payment_routes.lock_overflow_coins") as lock_b, \
         patch("routes.payment_routes.firebase_auth.get_user_by_email", return_value=rec_b), \
         patch("tier_gatekeeper.firebase_auth.get_user", return_value=rec_b):
        resp_b = client.post(
            "/api/stripe/webhook",
            json=_real_subscription_deleted_event("evt_t10b", "cus_beta_b"),
        )
    assert resp_b.status_code == 200
    lock_b.assert_not_called()

    # (c) AuthFactsUnavailable on cancel -> 200 and NO coin lock (fail safe)
    tier_gatekeeper._auth_facts_by_uid.cache_clear()
    fdb_c = _FakeFirestoreDB(users={
        "uid_down_c": {"stripe_customer_id": "cus_down_c", "stripe_tier": "pro"}
    })
    with patch.object(payment_routes, "db", fdb_c), \
         patch.object(tier_gatekeeper, "db", fdb_c), \
         patch("routes.payment_routes.lock_overflow_coins") as lock_c, \
         patch("tier_gatekeeper.firebase_auth.get_user", side_effect=RuntimeError("auth down")):
        resp_c = client.post(
            "/api/stripe/webhook",
            json=_real_subscription_deleted_event("evt_t10c", "cus_down_c"),
        )
    assert resp_c.status_code == 200
    lock_c.assert_not_called()

    # (c2) Unresolved customer (neither Firestore nor Stripe Customer has uid/email) -> 200, NO coin lock
    fdb_c2 = _FakeFirestoreDB(users={})
    with patch.object(payment_routes, "db", fdb_c2), \
         patch.object(tier_gatekeeper, "db", fdb_c2), \
         patch.object(payment_routes.stripe, "api_key", None), \
         patch("routes.payment_routes.lock_overflow_coins") as lock_c2:
        resp_c2 = client.post(
            "/api/stripe/webhook",
            json=_real_subscription_deleted_event("evt_t10c2", "cus_unknown"),
        )
    assert resp_c2.status_code == 200
    lock_c2.assert_not_called()

    # (d) Post-cutoff user with beta_tester: True cancels -> 200, NO coin lock
    tier_gatekeeper._auth_facts_by_uid.cache_clear()
    fdb_d = _FakeFirestoreDB(users={
        "uid_flag_d": {"stripe_customer_id": "cus_flag_d", "stripe_tier": "pro", "beta_tester": True}
    })
    with patch.object(payment_routes, "db", fdb_d), \
         patch.object(tier_gatekeeper, "db", fdb_d), \
         patch("routes.payment_routes.lock_overflow_coins") as lock_d, \
         patch("tier_gatekeeper.firebase_auth.get_user",
               return_value=_auth_record("uid_flag_d", 1797768000000, email="d@example.com")):
        resp_d = client.post(
            "/api/stripe/webhook",
            json=_real_subscription_deleted_event("evt_t10d", "cus_flag_d"),
        )
    assert resp_d.status_code == 200
    lock_d.assert_not_called()

    # (e) Post-cutoff free user (no beta flag) cancels -> 200 AND lock_overflow_coins(target_id, 10) called
    tier_gatekeeper._auth_facts_by_uid.cache_clear()
    fdb_e = _FakeFirestoreDB(users={
        "uid_free_e": {"stripe_customer_id": "cus_free_e", "stripe_tier": "pro"}
    })
    with patch.object(payment_routes, "db", fdb_e), \
         patch.object(tier_gatekeeper, "db", fdb_e), \
         patch("routes.payment_routes.lock_overflow_coins") as lock_e, \
         patch("tier_gatekeeper.firebase_auth.get_user",
               return_value=_auth_record("uid_free_e", 1797768000000, email="e@example.com")):
        resp_e = client.post(
            "/api/stripe/webhook",
            json=_real_subscription_deleted_event("evt_t10e", "cus_free_e"),
        )
    assert resp_e.status_code == 200
    lock_e.assert_called_once_with("uid_free_e", 10)

    # (f) Fallback Stripe Customer.retrieve when stripe_customer_id is not stored in Firestore yet
    tier_gatekeeper._auth_facts_by_uid.cache_clear()
    fdb_f = _FakeFirestoreDB(users={"uid_stripe_f": {"stripe_tier": "pro"}})
    with patch.object(payment_routes, "db", fdb_f), \
         patch.object(tier_gatekeeper, "db", fdb_f), \
         patch.object(payment_routes.stripe, "api_key", "sk_test_fake"), \
         patch(
             "routes.payment_routes.stripe.Customer.retrieve",
             return_value={"id": "cus_stripe_f", "email": "f@example.com", "metadata": {"uid": "uid_stripe_f"}},
         ), \
         patch("routes.payment_routes.lock_overflow_coins") as lock_f, \
         patch("tier_gatekeeper.firebase_auth.get_user",
               return_value=_auth_record("uid_stripe_f", 1797768000000, email="f@example.com")):
        resp_f = client.post(
            "/api/stripe/webhook",
            json=_real_subscription_deleted_event("evt_t10f", "cus_stripe_f"),
        )
    assert resp_f.status_code == 200
    lock_f.assert_called_once_with("uid_stripe_f", 10)


# ==============================================================================
# T11: Exact-Request P5a — POST /api/admin/beta-tester (D4)
# ==============================================================================

def test_t11_admin_beta_tester_401_403_200():
    """T11: no token -> 401; non-admin -> 403; admin -> 200 and writes beta_tester via Admin SDK."""
    client = TestClient(app, raise_server_exceptions=False)
    body = {"email": "friend@example.com", "enabled": True}

    # (a) No token -> 401
    resp_401 = client.post("/api/admin/beta-tester", json=body)
    assert resp_401.status_code == 401

    # (b) Non-admin token -> 403
    non_admin_tok = _decoded_token("uid_user", "user@example.com", admin=False)
    with patch("routes.deps.firebase_auth.verify_id_token", return_value=non_admin_tok):
        resp_403 = client.post(
            "/api/admin/beta-tester",
            headers={"Authorization": "Bearer non-admin-token"},
            json=body,
        )
    assert resp_403.status_code == 403

    # (c) Admin token -> 200; writes beta_tester: True to users/{uid} AND existing users/{email}
    fdb = _FakeFirestoreDB(users={"friend@example.com": {"display_name": "Friend"}})
    admin_tok = _decoded_token("uid_admin", "admin@numista.ai", admin=True)
    friend_rec = _auth_record("uid_friend_11", 1797768000000, email="friend@example.com")
    with patch("routes.deps.firebase_auth.verify_id_token", return_value=admin_tok), \
         patch.object(admin_beta_routes, "db", fdb), \
         patch("routes.admin_beta_routes.firebase_auth.get_user_by_email", return_value=friend_rec):
        resp_200 = client.post(
            "/api/admin/beta-tester",
            headers={"Authorization": "Bearer admin-token"},
            json=body,
        )
    assert resp_200.status_code == 200
    data = resp_200.json()
    assert data["status"] == "ok"
    assert data["uid"] == "uid_friend_11"
    assert data["email"] == "friend@example.com"
    assert data["beta_tester"] is True
    assert data["updated_email_doc"] is True
    assert fdb.users["uid_friend_11"]["beta_tester"] is True
    assert fdb.users["friend@example.com"]["beta_tester"] is True

    # (d) Revoking (enabled: false) works cleanly
    with patch("routes.deps.firebase_auth.verify_id_token", return_value=admin_tok), \
         patch.object(admin_beta_routes, "db", fdb), \
         patch("routes.admin_beta_routes.firebase_auth.get_user_by_email", return_value=friend_rec):
        resp_revoke = client.post(
            "/api/admin/beta-tester",
            headers={"Authorization": "Bearer admin-token"},
            json={"email": "friend@example.com", "enabled": False},
        )
    assert resp_revoke.status_code == 200
    assert fdb.users["uid_friend_11"]["beta_tester"] is False
    assert fdb.users["friend@example.com"]["beta_tester"] is False
