"""
test_meta_ads_path4_v26.py
Comprehensive tests for Meta Ads Plan v2.6 (SHA8 cb0d67cd) — Local Build Only.

Covers:
- Section 5a P5/P5a exact-request contracts: P5-CR-01..04 and P5-RN-01..03.
- Case 5 static HTML / CSP SHA-256 / Firebase Hosting isolation / Firestore rules / Privacy parity.
- Decision 6 retention cleanup (90-day marker, 24h nonce) & account deletion cleanup.
- S1 1799 $5 recode hold intact.
- Read-only Stripe price ID mismatch audit against tier_gatekeeper.py.
"""

import base64
import copy
import hashlib
import json
import os
import re
import sys
from datetime import datetime, timedelta, timezone
from unittest.mock import MagicMock, patch

import pytest
from fastapi.testclient import TestClient

REPO_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
BACKEND_DIR = os.path.join(REPO_ROOT, "numista_backend")
if BACKEND_DIR not in sys.path:
    sys.path.insert(0, BACKEND_DIR)


# ── Minimal transactional in-memory Firestore fake ─────────────────────────────
class _FakeSnapshot:
    def __init__(self, doc_id, ref, data):
        self.id = doc_id
        self.reference = ref
        self._data = copy.deepcopy(data) if data is not None else None
        self.exists = self._data is not None

    def to_dict(self):
        return copy.deepcopy(self._data) if self._data is not None else None


class _FakeDocumentRef:
    def __init__(self, db_root, path_parts):
        self._db = db_root
        self._parts = tuple(path_parts)
        self.id = self._parts[-1]

    def collection(self, name):
        return _FakeCollectionRef(self._db, self._parts + (name,))

    def get(self, transaction=None):
        data = self._db._store.get(self._parts)
        return _FakeSnapshot(self.id, self, data)

    def set(self, data):
        self._db._store[self._parts] = copy.deepcopy(data)

    def update(self, updates):
        existing = self._db._store.get(self._parts)
        if existing is None:
            raise RuntimeError(f"Document does not exist: {self._parts}")
        for k, v in updates.items():
            if getattr(v, "__class__", None).__name__ == "Sentinel" or str(v) == "Sentinel: DELETE_FIELD":
                existing.pop(k, None)
            else:
                existing[k] = copy.deepcopy(v)

    def delete(self):
        self._db._store.pop(self._parts, None)


class _FakeCollectionRef:
    def __init__(self, db_root, path_parts):
        self._db = db_root
        self._parts = tuple(path_parts)

    def document(self, doc_id):
        return _FakeDocumentRef(self._db, self._parts + (doc_id,))

    def stream(self):
        depth = len(self._parts) + 1
        seen = []
        # Include synthetic user docs if subcollections exist for Decision 6 cleanup scans
        candidate_doc_keys = set()
        for key in list(self._db._store.keys()):
            if len(key) >= depth and key[: len(self._parts)] == self._parts:
                candidate_doc_keys.add(key[:depth])
        for doc_parts in sorted(candidate_doc_keys):
            ref = _FakeDocumentRef(self._db, doc_parts)
            data = self._db._store.get(doc_parts) or {}
            seen.append(_FakeSnapshot(ref.id, ref, data))
        return seen


class _FakeTransaction:
    def set(self, doc_ref, data):
        doc_ref.set(data)

    def update(self, doc_ref, updates):
        doc_ref.update(updates)


class _FakeFirestoreDB:
    def __init__(self):
        self._store = {}

    def collection(self, name):
        return _FakeCollectionRef(self, (name,))

    def transaction(self):
        return _FakeTransaction()


@pytest.fixture
def path4_env(monkeypatch):
    fake_db = _FakeFirestoreDB()
    deploy_utc = datetime(2026, 11, 24, 12, 0, 0, tzinfo=timezone.utc)
    now_holder = {"now": datetime(2026, 11, 24, 15, 0, 0, tzinfo=timezone.utc)}

    import main as backend_main
    from routes import auth_measurement_routes as amr

    monkeypatch.setenv("K_SERVICE", "numista-backend-test")
    monkeypatch.setenv("PATH4_DEPLOY_UTC", deploy_utc.isoformat())
    monkeypatch.setenv("META_PATH4_ENABLED", "true")
    monkeypatch.setattr(amr, "_get_firestore_db", lambda: fake_db)
    monkeypatch.setattr(amr, "_utc_now", lambda: now_holder["now"])

    user_creation_map = {
        "uid_new": deploy_utc + timedelta(minutes=10),
        "uid_legacy": deploy_utc - timedelta(days=5),
    }
    monkeypatch.setattr(
        amr,
        "_get_user_creation_utc",
        lambda uid, tok: user_creation_map.get(uid),
    )

    token_map = {
        "new_user_token": {
            "uid": "uid_new",
            "user_id": "uid_new",
            "email": "Collector@Example.com",
            "firebase": {"sign_in_provider": "password"},
        },
        "legacy_user_token": {
            "uid": "uid_legacy",
            "user_id": "uid_legacy",
            "email": "legacy@example.com",
            "firebase": {"sign_in_provider": "password"},
        },
        "anon_user_token": {
            "uid": "uid_anon",
            "user_id": "uid_anon",
            "firebase": {"sign_in_provider": "anonymous"},
        },
        "guest_dev_token": {
            "uid": "dev_guest_uid",
            "user_id": "dev_guest_uid",
            "email": "dev_guest@numista.ai",
            "firebase": {"sign_in_provider": "password"},
        },
        "no_email_token": {
            "uid": "uid_no_email",
            "user_id": "uid_no_email",
            "firebase": {"sign_in_provider": "password"},
        },
        "admin_user_token": {
            "uid": "uid_admin",
            "user_id": "uid_admin",
            "email": "admin@example.com",
            "admin": True,
            "firebase": {"sign_in_provider": "password"},
        },
    }

    def _fake_verify(token):
        if token not in token_map:
            raise ValueError("Invalid token")
        return token_map[token]

    client = TestClient(backend_main.app, raise_server_exceptions=False)
    with patch("routes.deps.firebase_auth.verify_id_token", side_effect=_fake_verify):
        yield {
            "client": client,
            "db": fake_db,
            "now": now_holder,
            "amr": amr,
            "app": backend_main.app,
        }


def test_p5_cr_01_02_03_04_complete_registration(path4_env):
    client = path4_env["client"]
    db = path4_env["db"]

    # Pre-populate existing users root doc for uid_new (non-destructive guard check!)
    existing_root = {
        "uid": "uid_new",
        "email": "collector@example.com",
        "tier": "gold",
        "is_beta_tester": True,
        "is_lifetime_family_estate": True,
    }
    db.collection("users").document("collector@example.com").set(existing_root)

    # P5-CR-04: missing auth or anonymous caller must fail 401/403 with zero writes
    r_no_auth = client.post("/api/auth/complete-registration", json={"consent_given": True})
    assert r_no_auth.status_code == 401

    r_anon = client.post(
        "/api/auth/complete-registration",
        headers={"Authorization": "Bearer anon_user_token"},
        json={"consent_given": True},
    )
    assert r_anon.status_code == 403
    assert ("users", "uid_anon", "settings", "registration_receipt") not in db._store

    for bad_tok in ("guest_dev_token", "no_email_token"):
        r_bad = client.post(
            "/api/auth/complete-registration",
            headers={"Authorization": f"Bearer {bad_tok}"},
            json={"consent_given": True},
        )
        assert r_bad.status_code == 403

    # P5-CR-02: payload.gpc_active=True alone (without Sec-GPC header) forces should_measure=False
    r_gpc_body = client.post(
        "/api/auth/complete-registration",
        headers={"Authorization": "Bearer new_user_token"},
        json={"consent_given": True, "gpc_active": True, "meta_ad_landing_marker": True},
    )
    assert r_gpc_body.status_code == 200
    assert r_gpc_body.json() == {
        "is_new_registration": True,
        "should_measure": False,
        "measurement_nonce": None,
    }
    db.collection("users").document("collector@example.com").collection("settings").document("registration_receipt").delete()

    # P5-CR-02: Sec-GPC: 1 hard overrides consent_given=True
    r_gpc = client.post(
        "/api/auth/complete-registration",
        headers={"Authorization": "Bearer new_user_token", "Sec-GPC": "1"},
        json={"consent_given": True, "gpc_active": False, "meta_ad_landing_marker": True},
    )
    assert r_gpc.status_code == 200
    assert r_gpc.json() == {
        "is_new_registration": True,
        "should_measure": False,
        "measurement_nonce": None,
    }
    # Clear receipt to test P5-CR-01 happy path on same fixture
    db.collection("users").document("collector@example.com").collection("settings").document("registration_receipt").delete()

    # P5-CR-01: consented post-deploy signup without GPC -> 200 + 64-hex nonce
    r_ok = client.post(
        "/api/auth/complete-registration",
        headers={"Authorization": "Bearer new_user_token", "Content-Type": "application/json"},
        json={"consent_given": True, "gpc_active": False, "meta_ad_landing_marker": True},
    )
    assert r_ok.status_code == 200
    body = r_ok.json()
    assert body["is_new_registration"] is True
    assert body["should_measure"] is True
    nonce = body["measurement_nonce"]
    assert isinstance(nonce, str) and re.fullmatch(r"[a-f0-9]{64}", nonce)

    # Canonical email key + yes/no flag + non-destructive root guard preserved entitlements
    root_after = db.collection("users").document("collector@example.com").get().to_dict()
    assert root_after == existing_root
    receipt = (
        db.collection("users")
        .document("collector@example.com")
        .collection("settings")
        .document("registration_receipt")
        .get()
        .to_dict()
    )
    assert receipt["meta_ad_landing_marker"] is True
    assert receipt["measurement_eligible"] is True
    assert receipt["legacy_backfill"] is False

    # Replay on existing receipt -> is_new_registration=False, should_measure=False, nonce=None
    r_dup = client.post(
        "/api/auth/complete-registration",
        headers={"Authorization": "Bearer new_user_token"},
        json={"consent_given": True, "gpc_active": False},
    )
    assert r_dup.status_code == 200
    assert r_dup.json() == {
        "is_new_registration": False,
        "should_measure": False,
        "measurement_nonce": None,
    }

    # P5-CR-03: legacy pre-PATH4_DEPLOY_UTC user -> silent backfill, should_measure=False
    r_leg = client.post(
        "/api/auth/complete-registration",
        headers={"Authorization": "Bearer legacy_user_token"},
        json={"consent_given": True, "gpc_active": False},
    )
    assert r_leg.status_code == 200
    assert r_leg.json() == {
        "is_new_registration": False,
        "should_measure": False,
        "measurement_nonce": None,
    }
    leg_receipt = (
        db.collection("users")
        .document("legacy@example.com")
        .collection("settings")
        .document("registration_receipt")
        .get()
        .to_dict()
    )
    assert leg_receipt["legacy_backfill"] is True
    assert leg_receipt["measurement_eligible"] is False


def test_complete_registration_fails_closed_when_deploy_utc_invalid(path4_env, monkeypatch):
    client = path4_env["client"]
    for bad_val in ("", "not-a-timestamp", "2026-11-24"):
        monkeypatch.setenv("PATH4_DEPLOY_UTC", bad_val)
        r = client.post(
            "/api/auth/complete-registration",
            headers={"Authorization": "Bearer new_user_token"},
            json={"consent_given": True, "gpc_active": False},
        )
        assert r.status_code == 200
        assert r.json() == {
            "is_new_registration": False,
            "should_measure": False,
            "measurement_nonce": None,
        }


def test_p5_rn_01_02_03_redeem_nonce_cors_single_use_ttl_gpc_killswitch(path4_env, monkeypatch):
    client = path4_env["client"]
    now_holder = path4_env["now"]

    # P5-RN-01: OPTIONS preflight strict CORS (exact allowlist, exact methods & headers, no credentials)
    for allowed_origin in ("https://go.numista.ai", "https://numista.ai"):
        opt_ok = client.options(
            "/api/auth/redeem-measurement-nonce",
            headers={
                "Origin": allowed_origin,
                "Access-Control-Request-Method": "POST",
                "Access-Control-Request-Headers": "Content-Type, Sec-GPC",
            },
        )
        assert opt_ok.status_code == 204
        assert opt_ok.headers.get("access-control-allow-origin") == allowed_origin
        assert opt_ok.headers.get("access-control-allow-methods") == "POST, OPTIONS"
        assert opt_ok.headers.get("access-control-allow-headers") == "Content-Type, Sec-GPC"
        assert "access-control-allow-credentials" not in opt_ok.headers

    for blocked_origin in (
        "https://evil.example.com",
        "https://numista-vault.web.app",
        "https://www.numista.ai",
    ):
        opt_bad = client.options(
            "/api/auth/redeem-measurement-nonce",
            headers={
                "Origin": blocked_origin,
                "Access-Control-Request-Method": "POST",
            },
        )
        assert opt_bad.status_code == 204
        assert "access-control-allow-origin" not in opt_bad.headers
        assert "access-control-allow-credentials" not in opt_bad.headers

        post_bad = client.post(
            "/api/auth/redeem-measurement-nonce",
            headers={"Origin": blocked_origin},
            json={"nonce": "0" * 64},
        )
        assert post_bad.status_code == 200
        assert "access-control-allow-origin" not in post_bad.headers
        assert "access-control-allow-credentials" not in post_bad.headers

    # Malformed non-64-hex nonce fails closed
    r_malformed = client.post(
        "/api/auth/redeem-measurement-nonce",
        headers={"Origin": "https://go.numista.ai"},
        json={"nonce": "not-a-64-hex-nonce"},
    )
    assert r_malformed.status_code == 200
    assert r_malformed.json() == {"allow": False}
    assert r_malformed.headers.get("access-control-allow-origin") == "https://go.numista.ai"
    assert "access-control-allow-credentials" not in r_malformed.headers

    # Issue a nonce
    r_issue = client.post(
        "/api/auth/complete-registration",
        headers={"Authorization": "Bearer new_user_token"},
        json={"consent_given": True, "gpc_active": False, "meta_ad_landing_marker": True},
    )
    nonce1 = r_issue.json()["measurement_nonce"]

    # P5-RN-03: Sec-GPC: 1 -> allow=False without consuming nonce
    r_gpc = client.post(
        "/api/auth/redeem-measurement-nonce",
        headers={"Origin": "https://go.numista.ai", "Sec-GPC": "1"},
        json={"nonce": nonce1},
    )
    assert r_gpc.status_code == 200
    assert r_gpc.json() == {"allow": False}

    # P5-RN-02 (i): META_PATH4_ENABLED=false kill-switch -> allow=False
    monkeypatch.setenv("META_PATH4_ENABLED", "false")
    r_kill = client.post(
        "/api/auth/redeem-measurement-nonce",
        headers={"Origin": "https://go.numista.ai"},
        json={"nonce": nonce1},
    )
    assert r_kill.status_code == 200
    assert r_kill.json() == {"allow": False}

    # Re-enable and redeem ONCE -> allow=True, then replay -> allow=False
    monkeypatch.setenv("META_PATH4_ENABLED", "true")
    r_first = client.post(
        "/api/auth/redeem-measurement-nonce",
        headers={"Origin": "https://go.numista.ai"},
        json={"nonce": nonce1},
    )
    assert r_first.status_code == 200
    assert r_first.json() == {"allow": True}
    assert r_first.headers.get("access-control-allow-origin") == "https://go.numista.ai"

    r_replay = client.post(
        "/api/auth/redeem-measurement-nonce",
        headers={"Origin": "https://go.numista.ai"},
        json={"nonce": nonce1},
    )
    assert r_replay.status_code == 200
    assert r_replay.json() == {"allow": False}

    # P5-RN-02 (ii): Expired (> 5 min) nonce -> allow=False
    path4_env["db"].collection("users").document("collector@example.com").collection("settings").document("registration_receipt").delete()
    r_issue2 = client.post(
        "/api/auth/complete-registration",
        headers={"Authorization": "Bearer new_user_token"},
        json={"consent_given": True, "gpc_active": False},
    )
    nonce2 = r_issue2.json()["measurement_nonce"]
    now_holder["now"] = now_holder["now"] + timedelta(minutes=6)
    r_exp = client.post(
        "/api/auth/redeem-measurement-nonce",
        headers={"Origin": "https://go.numista.ai"},
        json={"nonce": nonce2},
    )
    assert r_exp.status_code == 200
    assert r_exp.json() == {"allow": False}


def test_decision6_retention_cleanup_and_account_deletion(path4_env):
    client = path4_env["client"]
    db = path4_env["db"]
    amr = path4_env["amr"]
    now_holder = path4_env["now"]

    r = client.post(
        "/api/auth/complete-registration",
        headers={"Authorization": "Bearer new_user_token"},
        json={"consent_given": True, "gpc_active": False, "meta_ad_landing_marker": True},
    )
    assert r.json()["should_measure"] is True

    # Before 24h: nothing expired for cleanup
    early = amr.cleanup_expired_measurement_data(db, now_utc=now_holder["now"] + timedelta(hours=12))
    assert early == {"nonces_deleted": 0, "markers_cleared": 0}

    # After 25h via admin endpoint: 401/403 guard + admin 200 clears nonce, retains 90-day marker
    assert client.post("/api/auth/cleanup-measurement-data").status_code == 401
    assert client.post(
        "/api/auth/cleanup-measurement-data",
        headers={"Authorization": "Bearer new_user_token"},
    ).status_code == 403

    now_holder["now"] = now_holder["now"] + timedelta(hours=25)
    r_cleanup = client.post(
        "/api/auth/cleanup-measurement-data",
        headers={"Authorization": "Bearer admin_user_token"},
    )
    assert r_cleanup.status_code == 200
    assert r_cleanup.json() == {"nonces_deleted": 1, "markers_cleared": 0}

    # After 91 days: meta_ad_landing_marker removed while lifetime registration_receipt remains
    day91 = amr.cleanup_expired_measurement_data(db, now_utc=now_holder["now"] + timedelta(days=91))
    assert day91 == {"nonces_deleted": 0, "markers_cleared": 1}
    receipt_ref = db.collection("users").document("collector@example.com").collection("settings").document("registration_receipt")
    snap = receipt_ref.get()
    assert snap.exists
    assert "meta_ad_landing_marker" not in snap.to_dict()

    # Delete user measurement records on account deletion
    del_res = amr.delete_user_measurement_records(db, "Collector@Example.com")
    assert del_res["receipts_deleted"] == 1
    assert not receipt_ref.get().exists


def test_case5_static_artifacts_csp_hashes_rules_and_s1_hold():
    # 1. Domain verification tag in web/index.html, zero Meta Pixel on main site
    index_html = open(os.path.join(REPO_ROOT, "numista_mobile", "web", "index.html"), "r", encoding="utf-8").read()
    assert '<meta name="facebook-domain-verification" content="1lgf1v2gv2hhm69pdmix1rp4k2pg4l" />' in index_html
    assert "fbevents.js" not in index_html
    assert "connect.facebook.net" not in index_html

    # 2. Completion page LDU ON, zero PageView, zero noscript img, CSP Base64 SHA-256 exact match
    sc_bytes = open(os.path.join(REPO_ROOT, "numista_mobile", "web_go", "signup-complete.html"), "rb").read()
    assert b"\r" not in sc_bytes, "signup-complete.html must use LF line endings for deterministic CSP hashes"
    sc_html = sc_bytes.decode("utf-8")
    style_inner = re.search(r"<style>(.*?)</style>", sc_html, re.S).group(1).encode("utf-8")
    script_inner = re.search(r"<script>(.*?)</script>", sc_html, re.S).group(1).encode("utf-8")
    sc_no_comments = re.sub(r"<!--.*?-->", "", sc_html, flags=re.S)
    assert "fbq('dataProcessingOptions', ['LDU'], 0, 0);" in sc_html
    assert "fbq('set', 'autoConfig', false, PIXEL_ID);" in sc_html
    assert "fbq('track', 'CompleteRegistration');" in sc_html
    assert "PageView" not in script_inner.decode("utf-8")
    assert "PageView" not in sc_no_comments
    assert "'PageView'" not in sc_html
    assert "<noscript" not in sc_no_comments.lower()
    assert "We do not send your collection, photos, or estate information." in sc_html

    expected_style_hash = "sha256-" + base64.b64encode(hashlib.sha256(style_inner).digest()).decode("ascii")
    expected_script_hash = "sha256-" + base64.b64encode(hashlib.sha256(script_inner).digest()).decode("ascii")

    firebase_cfg = json.load(open(os.path.join(REPO_ROOT, "numista_mobile", "firebase.json"), "r", encoding="utf-8"))
    hosting_list = firebase_cfg["hosting"]
    assert isinstance(hosting_list, list) and len(hosting_list) == 2

    vault_cfg = next(h for h in hosting_list if h.get("site") == "numista-vault")
    vault_csp = json.dumps(vault_cfg)
    assert "facebook.com" not in vault_csp
    assert "connect.facebook.net" not in vault_csp

    go_cfg = next(h for h in hosting_list if h.get("target") == "numista-go")
    assert go_cfg["public"] == "web_go"
    go_headers = {h["key"]: h["value"] for h in go_cfg["headers"][0]["headers"]}
    assert expected_style_hash in go_headers["Content-Security-Policy"]
    assert expected_script_hash in go_headers["Content-Security-Policy"]

    # 3. Both firestore.rules files lock down measurement_nonces and users/{email}/settings
    for rel in ("numista_mobile/firestore.rules", "numista_backend/firestore.rules"):
        rules = open(os.path.join(REPO_ROOT, rel), "r", encoding="utf-8").read()
        assert "match /measurement_nonces/{nonceHash}" in rules
        assert "match /users/{email}/settings/{doc}" in rules
        assert "allow read, write: if false;" in rules

    # 4. Privacy Policy parity (Decision 2)
    priv_html = open(os.path.join(REPO_ROOT, "numista_mobile", "web", "privacy.html"), "r", encoding="utf-8").read()
    priv_dart = open(os.path.join(REPO_ROOT, "numista_mobile", "lib", "screens", "privacy_screen.dart"), "r", encoding="utf-8").read()
    for doc in (priv_html, priv_dart):
        assert "We do not place a Meta advertising tracker on our regular website pages." in doc
        assert "Advertising measurement (Meta)" in doc
        assert "Your privacy choices and U.S. state rights" in doc
        assert "support@numista.ai" in doc
        assert "No data is shared with third-party advertisers" not in doc
        assert "eric@numista.ai" not in doc

    # 5. Read-only Stripe tier_gatekeeper check confirms known mock mismatches recorded (no mutation)
    gk = open(os.path.join(BACKEND_DIR, "tier_gatekeeper.py"), "r", encoding="utf-8").read()
    assert "price_1ProMockID" in gk

    # 6. S1 check: 1799 $5 recode hold intact (zero 1799 GD5 in public catalog)
    cat = json.load(open(os.path.join(REPO_ROOT, "numista_mobile", "assets", "catalog", "catalog_public_v1.json"), "r", encoding="utf-8"))
    assert [c.get("nac_code") for c in cat if "1799" in (c.get("nac_code") or "") and "GD5" in (c.get("nac_code") or "")] == []
