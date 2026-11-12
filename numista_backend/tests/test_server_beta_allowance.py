"""Server Beta Allowance + Free 10 (plan v1.2 §6.1): 53 mocked tests.
No network, no Firestore, no Stripe: tier_gatekeeper.db is replaced by fake_db and
firebase_auth.get_user is patched in every test that could reach it."""
import math
from datetime import datetime, timedelta, timezone

from fastapi import HTTPException

import pytest
from unittest.mock import MagicMock, patch
from fastapi.testclient import TestClient
import tier_gatekeeper
from tier_gatekeeper import AuthFactsUnavailable
from main import app                              # as tests/test_idor_fixes.py:18
from routes.deps import get_current_user          # as tests/test_idor_fixes.py:19


@pytest.fixture(autouse=True)
def _isolate():
    tier_gatekeeper._auth_facts_by_uid.cache_clear()
    app.dependency_overrides.clear()
    yield
    tier_gatekeeper._auth_facts_by_uid.cache_clear()
    app.dependency_overrides.clear()


@pytest.fixture
def fake_db():
    """Replaces tier_gatekeeper.db with an explicit fake: users/{id} does NOT exist
    unless a test sets snap.exists = True and snap.to_dict.return_value = <a real dict>."""
    db = MagicMock(name="fake_db")
    snap = MagicMock(name="snap")
    snap.exists = False
    snap.to_dict.return_value = None
    db.collection.return_value.document.return_value.get.return_value = snap
    with patch.object(tier_gatekeeper, "db", db):
        yield db, snap


@pytest.fixture
def no_count():
    # payment_routes.py:147 get_coin_count reads count().get()[0][0].value, which a MagicMock can't supply.
    with patch("routes.payment_routes.get_coin_count", return_value=0) as m:
        yield m


def _rec(created_ms, providers=1):
    rec = MagicMock(name="UserRecord")
    rec.user_metadata.creation_timestamp = created_ms
    rec.provider_data = [MagicMock() for _ in range(providers)]
    return rec


def _tok(uid, email, admin=False, provider="password"):
    return {"uid": uid, "email": email, "admin": admin, "firebase": {"sign_in_provider": provider}}


from tier_gatekeeper import (
    get_user_tier, get_user_allowance, get_user_profile, auth_beta_facts,
    within_limit, check_and_enforce_coin_limit, check_and_increment_daily_usage,
    _bigger, BETA_SIGNUP_CUTOFF_MS, TIER_COIN_LIMITS, TIER_DAILY_ALLOWANCES,
)

GET_USER = "tier_gatekeeper.firebase_auth.get_user"
B = {'_auth_created_ms': 1700000000000, '_auth_is_anonymous': False}
FB = {'coins': None, 'deepdive': 1500, 'invoice_scan': 750}


def NET827():
    return patch.dict(tier_gatekeeper.TIER_COIN_LIMITS,
                      {"estate": None, "sovereign": None, "power_user": None, "numismatist": 249})


def T(p):
    return get_user_tier(p)


def A(p):
    return get_user_allowance(p)


def _status(tok, query):
    app.dependency_overrides[get_current_user] = lambda: tok
    client = TestClient(app, raise_server_exceptions=False)
    return client.get(f"/api/stripe/subscription-status?uid={query}")


# ── Tier rule (U) ────────────────────────────────────────────────────────────

def test_U1_one_ms_before_cutoff():
    assert T({'_auth_created_ms': 1797310799999, '_auth_is_anonymous': False}) == 'founding_beta'


def test_U2_last_whole_second():
    assert T({'_auth_created_ms': 1797310799000, '_auth_is_anonymous': False}) == 'founding_beta'


def test_U3_at_cutoff():
    assert T({'_auth_created_ms': 1797310800000, '_auth_is_anonymous': False}) == 'free'


def test_U4_after_cutoff():
    assert T({'_auth_created_ms': 1797310800001, '_auth_is_anonymous': False}) == 'free'


def test_U5_anonymous_never_beta_by_date():
    assert T({'_auth_created_ms': 1700000000000, '_auth_is_anonymous': True}) == 'free'


def test_U6_anonymous_flag_missing():
    assert T({'_auth_created_ms': 1700000000000}) == 'free'


def test_U7_bool_and_string_created_ms():
    assert T({'_auth_created_ms': True, '_auth_is_anonymous': False}) == 'free'
    assert T({'_auth_created_ms': '1', '_auth_is_anonymous': False}) == 'free'


def test_U8_firestore_creation_timestamp_ignored():
    assert T({'creation_timestamp': 0}) == 'free'


def test_U9_beta_tester_flag():
    assert T({'beta_tester': True}) == 'founding_beta'


def test_U10_lifetime_family_estate():
    assert T({'is_lifetime_family_estate': True}) == 'family_estate'


# ── Precedence (P), item by item ─────────────────────────────────────────────

def test_P1_founding_plus_gold_this_plan():
    p = {**B, 'stripe_tier': 'estate'}
    assert T(p) == 'founding_beta'
    assert A(p) == FB


def test_P2_founding_plus_gold_net827():
    p = {**B, 'stripe_tier': 'estate'}
    with NET827():
        assert T(p) == 'estate'
        assert A(p) == FB


def test_P3_founding_plus_silver_both_limit_sets():
    p = {**B, 'stripe_tier': 'numismatist'}
    for ctx in (None, NET827):
        if ctx is None:
            t, a = T(p), A(p)
        else:
            with ctx():
                t, a = T(p), A(p)
        assert t == 'founding_beta'
        assert a['coins'] is None
        assert a['deepdive'] == 1500
        assert a['invoice_scan'] == 750


def test_P4_founding_plus_sovereign():
    p = {**B, 'stripe_tier': 'sovereign'}
    assert T(p) == 'sovereign'
    assert A(p) == {'coins': None, 'deepdive': 5000, 'invoice_scan': 2500}


def test_P5_founding_plus_power_user():
    p = {**B, 'stripe_tier': 'power_user'}
    assert T(p) == 'power_user'
    assert A(p) == {'coins': None, 'deepdive': None, 'invoice_scan': None}


def test_P6_beta_tester_plus_gold_net827():
    p = {'beta_tester': True, 'stripe_tier': 'estate'}
    with NET827():
        assert T(p) == 'estate'
        assert A(p) == FB


def test_P7_founding_plus_free_pro_dealer():
    for t in ('free', 'pro', 'dealer'):
        p = {**B, 'stripe_tier': t}
        assert T(p) == 'founding_beta', t
        assert A(p) == FB, t


def test_P8_lifetime_combinations():
    p = {'is_lifetime_family_estate': True, 'stripe_tier': 'sovereign'}
    assert T(p) == 'sovereign'
    assert A(p) == {'coins': None, 'deepdive': 5000, 'invoice_scan': 2500}
    p = {'is_lifetime_family_estate': True, **B}
    assert T(p) == 'founding_beta'
    assert A(p) == FB
    p = {'is_lifetime_family_estate': True}
    assert T(p) == 'family_estate'
    assert A(p) == {'coins': 2500, 'deepdive': 1500, 'invoice_scan': 750}


def test_P9_post_cutoff_gold():
    p = {'_auth_created_ms': 1797310800000, '_auth_is_anonymous': False, 'stripe_tier': 'estate'}
    assert T(p) == 'estate'
    assert A(p) == {'coins': 1000, 'deepdive': 500, 'invoice_scan': 250}
    with NET827():
        assert T(p) == 'estate'
        assert A(p) == {'coins': None, 'deepdive': 500, 'invoice_scan': 250}


def test_P10_unknown_paid_string():
    p = {**B, 'stripe_tier': 'hobbyist'}
    assert T(p) == 'founding_beta'
    assert A(p) == FB
    p = {'stripe_tier': 'hobbyist'}
    assert T(p) == 'hobbyist'
    assert A(p) == {'coins': TIER_COIN_LIMITS['free'], 'deepdive': 3, 'invoice_scan': 1}


def test_P11_items_compared_separately():
    with patch.dict(tier_gatekeeper.TIER_DAILY_ALLOWANCES, {"dealer": {"deepdive": 2000, "invoice_scan": 10}}):
        assert A({**B, 'stripe_tier': 'dealer'}) == {'coins': None, 'deepdive': 2000, 'invoice_scan': 750}


def test_P12_bigger():
    assert _bigger(None, 5) is None
    assert _bigger(5, None) is None
    assert _bigger(3, 7) == 7
    assert _bigger(None, None) is None


def test_P13_empty_profile():
    assert T({}) == 'free'
    assert A({}) == {'coins': TIER_COIN_LIMITS['free'], 'deepdive': 3, 'invoice_scan': 1}


# ── Limits (L) ───────────────────────────────────────────────────────────────

def test_L1_free_is_10():
    assert TIER_COIN_LIMITS['free'] == 10


def test_L2_unlimited_is_none():
    assert TIER_COIN_LIMITS['founding_beta'] is None
    assert TIER_COIN_LIMITS['sovereign'] is None
    assert TIER_COIN_LIMITS['power_user'] is None


def test_L3_daily_tables_and_no_float_inf():
    assert TIER_DAILY_ALLOWANCES['founding_beta'] == {'deepdive': 1500, 'invoice_scan': 750}
    assert TIER_DAILY_ALLOWANCES['power_user'] == {'deepdive': None, 'invoice_scan': None}
    values = list(TIER_COIN_LIMITS.values())
    for row in TIER_DAILY_ALLOWANCES.values():
        values.extend(row.values())
    assert not any(isinstance(v, (int, float)) and math.isinf(v) for v in values)


def test_L4_within_limit():
    assert within_limit('free', 10) is True
    assert within_limit('free', 11) is False
    assert within_limit('founding_beta', 10**6) is True


def test_L5_enforce_coin_limit():
    with patch('tier_gatekeeper.get_user_profile', return_value={'beta_tester': True}), \
         patch('tier_gatekeeper.get_coin_count', return_value=5000):
        assert check_and_enforce_coin_limit('u1') is True
    with patch('tier_gatekeeper.get_user_profile', return_value={}), \
         patch('tier_gatekeeper.get_coin_count', return_value=11), \
         patch('tier_gatekeeper.create_upgrade_checkout_session', return_value=None):
        with pytest.raises(HTTPException) as ei:
            check_and_enforce_coin_limit('u1')
    assert ei.value.status_code == 403
    assert ei.value.detail['stats']['limit'] == 10


def test_L6_cutoff_constant():
    est = timezone(timedelta(hours=-5))
    assert int(datetime(2026, 12, 15, tzinfo=est).timestamp() * 1000) == BETA_SIGNUP_CUTOFF_MS


def test_L7_daily_none_guard(fake_db):
    with patch.dict(tier_gatekeeper.TIER_DAILY_ALLOWANCES, {"pro": {"deepdive": None, "invoice_scan": None}}), \
         patch('tier_gatekeeper.get_user_profile', return_value={'stripe_tier': 'pro'}):
        assert check_and_increment_daily_usage('u1', 'deepdive') is True


# ── Auth facts (F) ───────────────────────────────────────────────────────────

def test_F1_facts_signed_in():
    with patch(GET_USER, return_value=_rec(1797310799999)):
        assert auth_beta_facts('u1') == {'_auth_created_ms': 1797310799999, '_auth_is_anonymous': False}


def test_F2_no_providers_is_anonymous():
    with patch(GET_USER, return_value=_rec(1797310799999, providers=0)):
        assert auth_beta_facts('u1')['_auth_is_anonymous'] is True


def test_F3_token_anonymous_overrides():
    with patch(GET_USER, return_value=_rec(1797310799999, providers=1)):
        assert auth_beta_facts('u1', sign_in_provider='anonymous')['_auth_is_anonymous'] is True


def test_F4_cached_per_uid():
    with patch(GET_USER, return_value=_rec(1797310799999)) as gu:
        auth_beta_facts('u1')
        auth_beta_facts('u1')
        assert gu.call_count == 1


def test_F5_failure_not_cached():
    with patch(GET_USER, side_effect=[Exception('down'), _rec(1797310799999)]) as gu:
        with pytest.raises(AuthFactsUnavailable):
            auth_beta_facts('u1')
        assert auth_beta_facts('u1') == {'_auth_created_ms': 1797310799999, '_auth_is_anonymous': False}
        assert gu.call_count == 2


def test_F6_no_creation_time():
    with patch(GET_USER, return_value=_rec(None)):
        with pytest.raises(AuthFactsUnavailable):
            auth_beta_facts('u1')


def test_F7_email_is_refused_without_lookup():
    with patch(GET_USER) as gu:
        with pytest.raises(AuthFactsUnavailable):
            auth_beta_facts('a@b.c')
        gu.assert_not_called()


# ── Profile loader (G) ───────────────────────────────────────────────────────

def test_G1_stored_auth_keys_discarded(fake_db):
    _, snap = fake_db
    snap.exists = True
    snap.to_dict.return_value = {'_auth_created_ms': 1, '_auth_is_anonymous': False}
    p = get_user_profile('u1')
    assert '_auth_created_ms' not in p and '_auth_is_anonymous' not in p
    assert get_user_tier(p) == 'free'


def test_G2_auth_failure_propagates(fake_db):
    with patch(GET_USER, side_effect=Exception('down')):
        with pytest.raises(AuthFactsUnavailable):
            get_user_profile('u1', uid_for_auth='u1')


def test_G3_real_dict_with_facts(fake_db):
    _, snap = fake_db
    snap.exists = True
    snap.to_dict.return_value = {'stripe_tier': 'pro'}
    with patch(GET_USER, return_value=_rec(1700000000000)):
        p = get_user_profile('u1', uid_for_auth='u1')
    assert type(p) is dict
    assert p['stripe_tier'] == 'pro'
    assert p['_auth_created_ms'] == 1700000000000 and p['_auth_is_anonymous'] is False
    assert get_user_tier(p) == 'founding_beta'


# ── Route (R): GET /api/stripe/subscription-status ───────────────────────────

def test_R1_own_uid(fake_db, no_count):
    with patch(GET_USER, return_value=_rec(1797310799999)) as gu:
        r = _status(_tok('user_A', 'user_a@example.com'), 'user_A')
    assert r.status_code == 200
    j = r.json()
    assert j['stripe_tier'] == 'founding_beta'
    assert j['coin_limit'] is None
    assert j['unlimited'] is True
    assert j['daily_ai_allowance'] == {'deepdive': 1500, 'invoice_scan': 750}
    gu.assert_called_once_with('user_A')


def test_R2_own_email_uses_token_uid(fake_db, no_count):
    with patch(GET_USER, return_value=_rec(1797310799999)) as gu:
        r = _status(_tok('user_A', 'user_a@example.com'), 'USER_A@example.com')
    assert r.status_code == 200
    assert r.json()['stripe_tier'] == 'founding_beta'
    gu.assert_called_once_with('user_A')


def test_R3_admin_email_key_no_lookup(fake_db, no_count):
    with patch(GET_USER) as gu:
        r = _status(_tok('admin_uid', 'admin@numista.ai', admin=True), 'someone@example.com')
    assert r.status_code == 200
    j = r.json()
    assert j['stripe_tier'] == 'free'
    assert j['coin_limit'] == TIER_COIN_LIMITS['free']
    assert j['unlimited'] is False
    gu.assert_not_called()


def test_R4_guest_token_anonymous(fake_db, no_count):
    with patch(GET_USER, return_value=_rec(1700000000000, providers=1)) as gu:
        r = _status(_tok('guest_1', None, provider='anonymous'), 'guest_1')
    assert r.status_code == 200
    j = r.json()
    assert j['stripe_tier'] == 'free'
    assert j['coin_limit'] == TIER_COIN_LIMITS['free']
    gu.assert_called_once_with('guest_1')


def test_R5_negative_control_post_cutoff(fake_db, no_count):
    with patch(GET_USER, return_value=_rec(1797310800000)):
        r = _status(_tok('user_A', 'user_a@example.com'), 'user_A')
    assert r.status_code == 200
    j = r.json()
    assert j['stripe_tier'] == 'free'
    assert j['coin_limit'] == TIER_COIN_LIMITS['free']


def test_R6_auth_down_503(fake_db, no_count):
    with patch(GET_USER, side_effect=Exception('down')):
        r = _status(_tok('user_A', 'user_a@example.com'), 'user_A')
    assert r.status_code == 503
    no_count.assert_not_called()


def test_R7_loader_raises_503(fake_db, no_count):
    with patch('routes.payment_routes.get_user_profile', side_effect=AuthFactsUnavailable('x')):
        r = _status(_tok('user_A', 'user_a@example.com'), 'user_A')
    assert r.status_code == 503


def test_R8_admin_uid_key(fake_db, no_count):
    with patch(GET_USER, return_value=_rec(1797310800001)) as gu:
        r = _status(_tok('admin_uid', 'admin@numista.ai', admin=True), 'user_B')
    assert r.status_code == 200
    assert r.json()['stripe_tier'] == 'free'
    gu.assert_called_once_with('user_B')


def test_R9_non_admin_other_uid_403(fake_db, no_count):
    with patch(GET_USER) as gu:
        r = _status(_tok('user_A', 'user_a@example.com'), 'user_B')
    assert r.status_code == 403
    assert r.json()['detail'] == 'Forbidden'
    gu.assert_not_called()


def test_R10_sovereign_serializes(fake_db, no_count):
    _, snap = fake_db
    snap.exists = True
    snap.to_dict.return_value = {'beta_tester': True, 'stripe_tier': 'sovereign'}
    with patch(GET_USER, return_value=_rec(1797310800001)):
        r = _status(_tok('user_A', 'user_a@example.com'), 'user_A')
    assert r.status_code == 200
    j = r.json()
    assert j['stripe_tier'] == 'sovereign'
    assert j['coin_limit'] is None
    assert j['unlimited'] is True
    assert j['daily_ai_allowance'] == {'deepdive': 5000, 'invoice_scan': 2500}


def test_R11_power_user_serializes(fake_db, no_count):
    _, snap = fake_db
    snap.exists = True
    snap.to_dict.return_value = {'stripe_tier': 'power_user'}
    with patch(GET_USER, return_value=_rec(1797310800001)):
        r = _status(_tok('user_A', 'user_a@example.com'), 'user_A')
    assert r.status_code == 200
    j = r.json()
    assert j['coin_limit'] is None
    assert j['unlimited'] is True
    assert j['daily_ai_allowance'] == {'deepdive': None, 'invoice_scan': None}


def test_R12_eric_gold(fake_db, no_count):
    _, snap = fake_db
    snap.exists = True
    snap.to_dict.return_value = {'stripe_tier': 'estate'}
    for net827, expected_name in ((False, 'founding_beta'), (True, 'estate')):
        tier_gatekeeper._auth_facts_by_uid.cache_clear()
        with patch(GET_USER, return_value=_rec(1797310799999)):
            if net827:
                with NET827():
                    r = _status(_tok('user_A', 'user_a@example.com'), 'user_A')
            else:
                r = _status(_tok('user_A', 'user_a@example.com'), 'user_A')
        assert r.status_code == 200
        j = r.json()
        assert j['coin_limit'] is None
        assert j['daily_ai_allowance'] == {'deepdive': 1500, 'invoice_scan': 750}
        assert j['stripe_tier'] == expected_name


def test_R13_eric_silver(fake_db, no_count):
    _, snap = fake_db
    snap.exists = True
    snap.to_dict.return_value = {'stripe_tier': 'numismatist'}
    with patch(GET_USER, return_value=_rec(1797310799999)):
        r = _status(_tok('user_A', 'user_a@example.com'), 'user_A')
    assert r.status_code == 200
    j = r.json()
    assert j['coin_limit'] is None
    assert j['unlimited'] is True
    assert j['daily_ai_allowance'] == {'deepdive': 1500, 'invoice_scan': 750}
