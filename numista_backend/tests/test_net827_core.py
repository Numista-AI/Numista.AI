"""NET-827 CORE (webhook / entitlement) tests, plan v1.1.1 §9 (SHA-256 73d55380…c229).
All mocked: no network, Firestore, Stripe or Firebase. tier_gatekeeper.db and
routes.payment_routes.db are one in-memory FakeFirestore (§9.1); tier_gatekeeper._run_txn is
replaced by fake_run_txn (versioned docs, read set, commit-time check, Aborted retry up to 5)."""
import copy
import hashlib
import os
import subprocess
import threading
import time
from datetime import datetime, timedelta, timezone
from unittest.mock import MagicMock, patch

import pytest
import stripe
from fastapi.testclient import TestClient
from google.api_core import exceptions as gexc
from google.cloud.firestore_v1.transforms import Increment

import tier_gatekeeper
from tier_gatekeeper import (
    AuthFactsUnavailable, TIER_COIN_LIMITS, TIER_DAILY_ALLOWANCES, PURCHASABLE_TIERS,
    PURCHASE_MODE, LIFETIME_PRICE_CENTS, _bigger, _item_limit, count_unique_coins,
    effective_limit, entitlement_ok, get_user_allowance, load_entitlement_profile,
    revoke_paid_tier, to_epoch, RevokeEmailUnresolved, RevokeResult,
)
from main import app                              # as tests/test_idor_fixes.py:18
from routes.deps import get_current_user          # as tests/test_idor_fixes.py:19

BACKEND = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MAX_ATTEMPTS = 5                                   # google-cloud-firestore base_transaction.py:44


# ─── Fakes (§9.1) ────────────────────────────────────────────────────────────

def _apply_merge(dst, src):
    """Firestore set(merge=True): nested maps merged key by key; present None kept;
    Increment applied."""
    for k, v in src.items():
        if isinstance(v, Increment):
            dst[k] = (dst.get(k) or 0) + v.value
        elif isinstance(v, dict) and isinstance(dst.get(k), dict) and v:
            _apply_merge(dst[k], v)
        else:
            dst[k] = copy.deepcopy(v)


class FakeSnap:
    def __init__(self, ref, data):
        self.reference = ref
        self.id = ref.id
        self.exists = data is not None
        self._d = data

    def to_dict(self):
        return copy.deepcopy(self._d) if self._d is not None else None

    def get(self, field):
        return (self._d or {}).get(field)


class FakeRef:
    def __init__(self, db, path):
        self._db = db
        self.path = path
        self.id = path.rsplit("/", 1)[-1]

    def collection(self, name):
        return FakeCollection(self._db, f"{self.path}/{name}")

    def get(self, transaction=None):
        if transaction is not None:
            return transaction._read(self)
        return self._db._plain_get(self)

    def set(self, data, merge=False):
        self._db._check("set", self.path)
        with self._db.lock:
            self._db._apply("set", self.path, data, merge)

    def update(self, data):
        self._db._check("update", self.path)
        with self._db.lock:
            if self.path not in self._db.docs:
                raise gexc.NotFound(self.path)
            self._db._apply("update", self.path, data, True)

    def delete(self):
        self._db._check("delete", self.path)
        with self._db.lock:
            self._db._apply("delete", self.path, None, False)


class FakeQuery:
    def __init__(self, db, coll_path, flt):
        self._db, self._coll, self._flt = db, coll_path, flt

    def stream(self):
        f = self._flt
        assert f.op_string == "==", f.op_string        # FieldFilter public attrs (base_query.py:187+)
        self._db._check("where", self._coll)
        self._db._record("where", f"{self._coll}?{f.field_path}=={f.value}")
        return iter([s for s in self._db._children(self._coll)
                     if (s.to_dict() or {}).get(f.field_path) == f.value])


class FakeCollection:
    def __init__(self, db, path):
        self._db = db
        self.path = path

    def document(self, doc_id):
        return FakeRef(self._db, f"{self.path}/{doc_id}")

    def stream(self):
        self._db._check("stream", self.path)
        self._db._record("stream", self.path)
        return iter(self._db._children(self.path))

    def where(self, field_path=None, op_string=None, value=None, *, filter=None):
        assert filter is not None, "use where(filter=FieldFilter(...))"
        return FakeQuery(self._db, self.path, filter)


class FakeFirestore:
    def __init__(self):
        self.docs = {}
        self.versions = {}
        self.ops = []
        self.fail_on = {}
        self.fail_commit = None          # callable(txn) -> Exception or None
        self.after_read = None           # callable(kind, path, txn_or_None)
        self.aborts = 0
        self.txn_count = 0
        self.lock = threading.RLock()

    # API
    def collection(self, name):
        return FakeCollection(self, name)

    def document(self, path):
        return FakeRef(self, path)

    # internals
    def _check(self, op, path):
        for key in ((op, path), op, path):
            exc = self.fail_on.get(key)
            if exc is not None:
                raise exc

    def _record(self, op, path):
        with self.lock:
            self.ops.append((op, path))

    def _children(self, coll_path):
        with self.lock:
            out = []
            for p in sorted(self.docs):
                if p.startswith(coll_path + "/") and "/" not in p[len(coll_path) + 1:]:
                    out.append(FakeSnap(FakeRef(self, p), copy.deepcopy(self.docs[p])))
            return out

    def _plain_get(self, ref):
        self._check("get", ref.path)
        with self.lock:
            data = copy.deepcopy(self.docs.get(ref.path))
        self._record("get", ref.path)
        if self.after_read:
            self.after_read("plain", ref.path, None)
        return FakeSnap(ref, data)

    def _apply(self, op, path, data, merge):
        if op == "delete":
            self.docs.pop(path, None)
        elif op == "set" and not merge:
            d = {}
            _apply_merge(d, data)
            self.docs[path] = d
        else:
            d = self.docs.setdefault(path, {})
            _apply_merge(d, data)
        self.versions[path] = self.versions.get(path, 0) + 1
        self.ops.append((op, path))

    # test helpers
    def seed(self, path, data):
        with self.lock:
            self.docs[path] = copy.deepcopy(data)
            self.versions[path] = self.versions.get(path, 0) + 1

    def doc(self, path):
        return copy.deepcopy(self.docs.get(path))

    def writes(self, prefix=""):
        return [(op, p) for op, p in self.ops if op in ("set", "update", "delete") and p.startswith(prefix)]

    def seed_coins(self, owner, n, start=0, base_ts=1_700_000_000, prefix="c", folder="users"):
        for i in range(start, start + n):
            self.seed(f"{folder}/{owner}/coins/{prefix}{i:05d}",
                      {"name": f"coin {i}", "created_at": base_ts + i})

    def coin_ids(self, owner, folder="users"):
        return sorted(s.id for s in self._children(f"{folder}/{owner}/coins"))


class FakeTxn:
    def __init__(self, db, attempt):
        self.db = db
        self.attempt = attempt
        self.reads = {}
        self.buffer = []

    def _read(self, ref):
        if self.buffer:
            raise AssertionError(f"read after write in one transaction: {ref.path}")
        self.db._check("get", ref.path)
        with self.db.lock:
            data = copy.deepcopy(self.db.docs.get(ref.path))
            self.reads[ref.path] = self.db.versions.get(ref.path, 0)
        self.db._record("txn_get", ref.path)
        if self.db.after_read:
            self.db.after_read("txn", ref.path, self)
        return FakeSnap(ref, data)

    def get(self, ref):
        return self._read(ref)

    def set(self, ref, data, merge=False):
        self.buffer.append(("set", ref.path, copy.deepcopy(data), merge))

    def update(self, ref, data):
        self.buffer.append(("update", ref.path, copy.deepcopy(data), True))

    def delete(self, ref):
        self.buffer.append(("delete", ref.path, None, False))

    def commit(self):
        db = self.db
        with db.lock:
            if db.fail_commit is not None:
                exc = db.fail_commit(self)
                if exc is not None:
                    if isinstance(exc, gexc.Aborted):
                        db.aborts += 1
                    raise exc
            for path, ver in self.reads.items():
                if db.versions.get(path, 0) != ver:
                    db.aborts += 1
                    raise gexc.Aborted(f"contention on {path}")
            for op, path, data, merge in self.buffer:
                if op == "update" and path not in db.docs:
                    raise gexc.NotFound(path)
                db._apply(op, path, data, merge)


def fake_run_txn(db, fn):
    """Mirrors firestore.transactional (transaction.py:306, :311): re-run on Aborted up to
    MAX_ATTEMPTS, then ValueError. If fn raises, nothing from that attempt is applied."""
    last = None
    for attempt in range(MAX_ATTEMPTS):
        t = FakeTxn(db, attempt)
        with db.lock:
            db.txn_count += 1
        result = fn(t)
        try:
            t.commit()
            return result
        except gexc.Aborted as e:
            last = e
    raise ValueError(f"Failed to commit transaction in {MAX_ATTEMPTS} attempts.") from last


# ─── Auth fakes ──────────────────────────────────────────────────────────────

FOUNDER_MS = 1797310799999
POST_MS = 1797310800001


def _rec(created_ms, providers=1, email=None):
    rec = MagicMock(name="UserRecord")
    rec.user_metadata.creation_timestamp = created_ms
    rec.provider_data = [MagicMock() for _ in range(providers)]
    rec.email = email
    return rec


def FOUNDER(email=None):
    return _rec(FOUNDER_MS, email=email)


def POST(email=None):
    return _rec(POST_MS, email=email)


def GUEST(email=None):
    return _rec(FOUNDER_MS, providers=0, email=email)


# ─── Fixtures ────────────────────────────────────────────────────────────────

@pytest.fixture(autouse=True)
def _isolate():
    tier_gatekeeper._auth_facts_by_uid.cache_clear()
    app.dependency_overrides.clear()
    yield
    tier_gatekeeper._auth_facts_by_uid.cache_clear()
    app.dependency_overrides.clear()


@pytest.fixture
def fdb():
    db = FakeFirestore()
    with patch.object(tier_gatekeeper, "db", db), \
         patch("routes.payment_routes.db", db), \
         patch("tier_gatekeeper._run_txn", fake_run_txn):
        yield db


@pytest.fixture
def recs():
    """RECS[uid] = UserRecord or an Exception to raise; unknown uid -> Exception('not found')."""
    table = {}

    def _get(uid):
        r = table.get(uid)
        if r is None:
            raise Exception("not found")
        if isinstance(r, Exception):
            raise r
        return r

    with patch("tier_gatekeeper.firebase_auth.get_user", side_effect=_get) as m:
        table["_mock"] = m
        yield table


NOW = 1_800_000_000.0


def _git_grep_count(pattern, path, fixed=True, extended=False):
    args = ["git", "grep", "-c"]
    if fixed:
        args.append("-F")
    if extended:
        args.append("-E")
    args += ["-e", pattern, "--", path]
    r = subprocess.run(args, cwd=BACKEND, capture_output=True, text=True)
    if r.returncode == 1:
        return 0
    assert r.returncode == 0, r.stderr
    return sum(int(line.rsplit(":", 1)[-1]) for line in r.stdout.splitlines() if line.strip())


# ═════════════════════════════════════════════════════════════════════════════
# C1 — tier_gatekeeper core helpers (§6.2, §6.3, §9.4 C1)
# ═════════════════════════════════════════════════════════════════════════════

def test_T1_single_definitions_c1():
    for pat in ("def revoke_paid_tier", "def load_entitlement_profile",
                "BETA_SIGNUP_CUTOFF_MS =", "def get_user_allowance"):
        assert _git_grep_count(pat, "tier_gatekeeper.py") == 1, pat


def test_T21_revoke_guard_other_subscription(fdb, recs):
    fdb.seed("users/uid_X", {"stripe_tier": "estate", "stripe_customer_id": "cus_1"})
    fdb.seed("entitlements/uid_X", {"stripe_subscription_id": "sub_other", "email": "x@x.com"})
    res = revoke_paid_tier(fdb, "uid_X", None, customer_id="cus_1", revoked_subscription_id="sub_1")
    assert isinstance(res, RevokeResult)
    assert res.guard_skipped is True
    assert "uid_X" not in res.revoked_owner_keys
    assert fdb.doc("users/uid_X")["stripe_tier"] == "estate"


def test_T22_revoke_legacy_sweep(fdb):
    fdb.seed("users/legacy@x.com", {"stripe_tier": "pro", "stripe_customer_id": "cus_L"})
    res = revoke_paid_tier(fdb, None, None, customer_id="cus_L", revoked_subscription_id="sub_L")
    assert res.revoked_owner_keys == ["legacy@x.com"]
    assert res.guard_skipped is False
    d = fdb.doc("users/legacy@x.com")
    assert "stripe_tier" in d and d["stripe_tier"] is None          # present null
    assert d["subscription_status"] == "canceled" and d["grace_period_until"] is None


def test_T23_nothing_to_revoke(fdb):
    res = revoke_paid_tier(fdb, None, None, customer_id="cus_none", revoked_subscription_id="sub_1")
    assert res == RevokeResult([], False)
    assert fdb.writes() == []


def test_T24_revoke_never_creates(fdb, recs):
    fdb.seed("users/uid_P", {"stripe_tier": "pro"})
    res = revoke_paid_tier(fdb, "uid_P", "p@x.com")
    assert res.revoked_owner_keys == ["uid_P"]
    assert fdb.doc("users/p@x.com") is None
    assert ("set", "users/p@x.com") not in fdb.ops


def test_T25_revoke_chunking(fdb):
    for i in range(401):
        fdb.seed(f"users/legacy{i:03d}@x.com", {"stripe_tier": "pro", "stripe_customer_id": "cus_M"})
    before = fdb.txn_count
    res = revoke_paid_tier(fdb, None, None, customer_id="cus_M", revoked_subscription_id="sub_M")
    assert fdb.txn_count - before == 2
    assert len(res.revoked_owner_keys) == 401
    # commit failure on chunk 2 -> chunk 1 stays committed, exception propagates
    db2 = FakeFirestore()
    for i in range(401):
        db2.seed(f"users/legacy{i:03d}@x.com", {"stripe_tier": "pro", "stripe_customer_id": "cus_M"})
    calls = {"n": 0}

    def _fail(t):
        calls["n"] += 1
        return RuntimeError("commit failed") if calls["n"] == 2 else None
    db2.fail_commit = _fail
    with patch("tier_gatekeeper._run_txn", fake_run_txn):
        with pytest.raises(RuntimeError):
            revoke_paid_tier(db2, None, None, customer_id="cus_M", revoked_subscription_id="sub_M")
    nulled = [p for p, d in db2.docs.items() if d.get("stripe_tier") is None]
    assert len(nulled) == 400


def test_T26_email_unresolved(fdb, recs):
    recs["uid_P"] = Exception("auth down")
    fdb.seed("users/uid_P", {"stripe_tier": "pro"})
    fdb.seed("users/swept@x.com", {"stripe_tier": "pro", "stripe_customer_id": "cus_1"})
    with pytest.raises(RevokeEmailUnresolved):
        revoke_paid_tier(fdb, "uid_P", None, customer_id="cus_1", revoked_subscription_id="sub_1")
    assert fdb.doc("users/uid_P")["stripe_tier"] is None
    assert fdb.doc("users/swept@x.com")["stripe_tier"] is None


def test_T34_forged_auth_key(fdb, recs):
    recs["uid_P"] = POST("p@x.com")
    fdb.seed("users/uid_P", {"_auth_created_ms": 0, "_auth_is_anonymous": False})
    profile, ent = load_entitlement_profile(fdb, "uid_P", "p@x.com")
    assert profile["_auth_created_ms"] == POST_MS
    assert effective_limit(profile, ent, NOW) == 10


def test_T36_count_fails_closed(fdb):
    fdb.seed_coins("uid_P", 3)
    fdb.fail_on["stream"] = RuntimeError("firestore down")
    with pytest.raises(RuntimeError):
        count_unique_coins(fdb, "uid_P", "p@x.com")


def test_T37_locked_counts_once(fdb):
    fdb.seed_coins("uid_P", 50, start=0)                 # c00000..c00049
    fdb.seed_coins("p@x.com", 41, start=49)              # c00049..c00089 (c00049 in both)
    fdb.seed_coins("uid_P", 20, start=0, prefix="L", folder="locked_coins")
    assert count_unique_coins(fdb, "uid_P", "p@x.com", include_locked=False) == 90
    assert count_unique_coins(fdb, "uid_P", "p@x.com", include_locked=True) == 110


def test_T40_ladder_estate_at_least_gold():
    assert TIER_COIN_LIMITS["estate"] is None
    assert TIER_COIN_LIMITS["numismatist"] == 249
    assert TIER_COIN_LIMITS["family_estate"] is None
    for item in ("coins", "deepdive", "invoice_scan"):
        assert _bigger(_item_limit("family_estate", item), _item_limit("estate", item)) == \
            _item_limit("family_estate", item), item
    post_gold = {"_auth_created_ms": POST_MS, "_auth_is_anonymous": False, "stripe_tier": "estate"}
    assert effective_limit(post_gold, {}, NOW) is None


def test_T41_beta_tester_unlimited(fdb, recs):
    recs["uid_P"] = POST("p@x.com")
    fdb.seed("users/p@x.com", {"beta_tester": True})
    profile, ent = load_entitlement_profile(fdb, "uid_P", "p@x.com")
    assert effective_limit(profile, ent, NOW) is None
    assert effective_limit(profile, ent, NOW, "deepdive") == 1500
    assert effective_limit(profile, ent, NOW, "invoice_scan") == 750


def test_T42_item_by_item(fdb, recs):
    recs["uid_F"] = FOUNDER("f@x.com")
    fdb.seed("users/uid_F", {"stripe_tier": "dealer"})
    profile, ent = load_entitlement_profile(fdb, "uid_F", "f@x.com")
    assert effective_limit(profile, ent, NOW) is None
    assert effective_limit(profile, ent, NOW, "deepdive") == 1500
    assert effective_limit(profile, ent, NOW, "invoice_scan") == 750


@pytest.mark.parametrize("where", ["uid", "email"])
def test_T55_power_user_flag_ignored(fdb, recs, where):
    """AMEND-A + C1-PU: client-writable `power_user` bool on either doc is ignored;
    post-cutoff Free account gets limit 10."""
    recs["uid_P"] = POST("p@x.com")
    fdb.seed("users/uid_P" if where == "uid" else "users/p@x.com", {"power_user": True})
    fdb.seed_coins("p@x.com", 30)
    profile, ent = load_entitlement_profile(fdb, "uid_P", "p@x.com")
    assert effective_limit(profile, ent, NOW) == 10


def test_T_FREE_1_free_limit_is_10_everywhere():
    import pathlib
    import re
    import catalog_service
    assert TIER_COIN_LIMITS["free"] == 10 == catalog_service.FREE_TRIAL_ITEM_LIMIT
    root = pathlib.Path(__file__).resolve().parents[1]
    pat = re.compile(r'"free": (5|20)\b|FREE_TRIAL_ITEM_LIMIT = (5|20)\b')
    for py in root.rglob("*.py"):
        parts = set(py.relative_to(root).parts)
        if "_archive" in parts or "tests" in parts:
            continue
        txt = py.read_text(encoding="utf-8", errors="ignore")
        assert not pat.search(txt), f"stale free limit in {py}"


def test_T_GOLD_1_gold_unlimited_silver_249():
    gold = {
        "stripe_tier": "estate",
        "_auth_created_ms": 1_800_000_000_000,
        "_auth_is_anonymous": False,
    }
    assert tier_gatekeeper.get_user_allowance(gold)["coins"] is None
    silver = {
        "stripe_tier": "numismatist",
        "_auth_created_ms": 1_800_000_000_000,
        "_auth_is_anonymous": False,
    }
    assert tier_gatekeeper.get_user_allowance(silver)["coins"] == 249


def test_T_PRICE_0_price_ladder_and_modes():
    assert tier_gatekeeper.PRICE_CENTS == {
        "pro": {"month": 499, "year": 4999},
        "numismatist": {"month": 899, "year": 8999},
        "dealer": {"month": 1099, "year": 10900},
        "estate": {"month": 1599, "year": 15000},
    }
    assert set(tier_gatekeeper.PRICE_CENTS) == {
        t for t, m in PURCHASE_MODE.items() if m == "subscription"
    }


def test_T74_purchasable_set_equality():
    assert set(PURCHASE_MODE) == set(PURCHASABLE_TIERS)
    assert PURCHASE_MODE["family_estate"] == "payment"
    for t in ("pro", "numismatist", "dealer", "estate"):
        assert PURCHASE_MODE[t] == "subscription"
    assert LIFETIME_PRICE_CENTS == {"family_estate": 50000}


def test_to_epoch_and_entitlement_ok():
    assert to_epoch(None) is None
    assert to_epoch(1_700_000_000_000) == 1_700_000_000.0
    assert to_epoch("garbage") == 0.0
    assert entitlement_ok(None, 10**9) is True and entitlement_ok(10, 11) is False
