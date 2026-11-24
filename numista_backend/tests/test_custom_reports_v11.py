"""
Plan A Custom Reports v1.1 (d5fb2702) — Backend API, Entitlement, P5 & Rules Tests.
"""

from __future__ import annotations

import logging
import os
import re
import sys
from datetime import datetime
from pathlib import Path
from unittest.mock import MagicMock, patch

import pytest
from fastapi.testclient import TestClient

BACKEND_ROOT = Path(__file__).resolve().parent.parent
REPO_ROOT = BACKEND_ROOT.parent
if str(BACKEND_ROOT) not in sys.path:
    sys.path.insert(0, str(BACKEND_ROOT))

import main as backend_main  # noqa: E402
from tier_gatekeeper import (  # noqa: E402
    BETA_SIGNUP_CUTOFF_MS,
    has_custom_reports_pro_access,
    has_estate_access,
)

client = TestClient(backend_main.app, raise_server_exceptions=False)


# ── 1. Spot Prices Meta & Legacy Regression (§5.2, §7.1) ─────────────────────

def test_spot_prices_meta_public_no_auth_returns_200_and_valid_schema(caplog):
    """GET /api/v1/spot_prices/meta is public (no auth) and returns prices + updated_at + as_of_iso."""
    assert "/api/v1/spot_prices/meta" in backend_main._PUBLIC_PATHS

    fake_doc = MagicMock()
    fake_doc.exists = True
    fake_doc.to_dict.return_value = {
        "prices": {"Gold": 3100.0, "Silver": 35.0, "Platinum": 1000.0, "Palladium": 1000.0},
        "updated_at": 1763931000.0,
    }
    fake_db = MagicMock()
    fake_db.collection.return_value.document.return_value.get.return_value = fake_doc

    with patch("routes.valuation_routes.db", fake_db), patch(
        "routes.valuation_routes.time.time", return_value=1763931100.0
    ):
        with caplog.at_level(logging.DEBUG):
            resp = client.get("/api/v1/spot_prices/meta")

    assert resp.status_code == 200
    assert resp.headers.get("content-type", "").startswith("application/json")
    body = resp.json()
    assert set(body.keys()) == {"prices", "updated_at", "as_of_iso"}
    assert body["prices"]["Silver"] == 35.0
    assert body["prices"]["Gold"] == 3100.0
    assert body["prices"]["Platinum"] == 1000.0
    assert body["prices"]["Palladium"] == 1000.0
    assert isinstance(body["updated_at"], (int, float)) and body["updated_at"] > 0
    # Valid ISO-8601 UTC string
    parsed = datetime.fromisoformat(body["as_of_iso"].replace("Z", "+00:00"))
    assert parsed.year >= 2025


def test_spot_prices_legacy_endpoint_unchanged_and_include_meta_flag():
    """GET /api/spot_prices returns unchanged 4-key dict; ?include_meta=true returns wrapped meta."""
    fake_doc = MagicMock()
    fake_doc.exists = True
    fake_doc.to_dict.return_value = {
        "prices": {"Gold": 3100.0, "Silver": 35.0, "Platinum": 1000.0, "Palladium": 1000.0},
        "updated_at": 1763931000.0,
    }
    fake_db = MagicMock()
    fake_db.collection.return_value.document.return_value.get.return_value = fake_doc

    with patch("routes.valuation_routes.db", fake_db), patch(
        "routes.valuation_routes.time.time", return_value=1763931100.0
    ):
        legacy_resp = client.get("/api/spot_prices")
        meta_resp = client.get("/api/spot_prices?include_meta=true")

    assert legacy_resp.status_code == 200
    legacy_body = legacy_resp.json()
    assert set(legacy_body.keys()) == {"Gold", "Silver", "Platinum", "Palladium"}
    assert legacy_body["Silver"] == 35.0

    assert meta_resp.status_code == 200
    meta_body = meta_resp.json()
    assert set(meta_body.keys()) == {"prices", "updated_at", "as_of_iso"}
    assert meta_body["prices"]["Gold"] == 3100.0
    assert meta_body["updated_at"] == 1763931000.0


# ── 2. Founding Beta Lifetime Standing Rule (§6.1, §7.1) ─────────────────────

@pytest.mark.parametrize(
    "profile",
    [
        {"beta_tester": True},
        {"beta_tester": True, "stripe_tier": "free"},
        {"_auth_created_ms": BETA_SIGNUP_CUTOFF_MS - 1, "_auth_is_anonymous": False},
        {"_auth_created_ms": BETA_SIGNUP_CUTOFF_MS - 1, "_auth_is_anonymous": False, "stripe_tier": "free"},
        {"is_lifetime_family_estate": True},
        {"is_lifetime_family_estate": True, "stripe_tier": "free"},
        {"is_ai_qc_account": True},
        {"is_ai_qc_account": True, "stripe_tier": "free"},
        {"power_user": True, "stripe_tier": "free"},
        {"stripe_tier": "pro"},
        {"stripe_tier": "estate"},
        {"stripe_tier": "family_estate"},
        {"tier": "estate"},
    ],
)
def test_founding_beta_lifetime_and_bigger_wins_entitlement_grants_full_access(profile):
    """Founding Beta Lifetime, Estate, and Pro accounts get full access even when stripe_tier is absent/free."""
    assert has_custom_reports_pro_access(profile) is True


@pytest.mark.parametrize(
    "profile",
    [
        {"beta_tester": True, "stripe_tier": "free"},
        {"_auth_created_ms": BETA_SIGNUP_CUTOFF_MS - 1, "_auth_is_anonymous": False, "stripe_tier": "free"},
        {"is_lifetime_family_estate": True, "stripe_tier": "free"},
        {"is_ai_qc_account": True, "stripe_tier": "free"},
        {"stripe_tier": "estate"},
        {"stripe_tier": "family_estate"},
    ],
)
def test_has_estate_access_includes_founding_beta_and_lifetime(profile):
    assert has_estate_access(profile) is True


@pytest.mark.parametrize(
    "profile",
    [
        {},
        {"stripe_tier": "free"},
        {"_auth_created_ms": BETA_SIGNUP_CUTOFF_MS, "_auth_is_anonymous": False},
        {"_auth_created_ms": BETA_SIGNUP_CUTOFF_MS + 1000, "_auth_is_anonymous": False, "stripe_tier": "free"},
        {"_auth_created_ms": BETA_SIGNUP_CUTOFF_MS - 1000, "_auth_is_anonymous": True},
    ],
)
def test_post_cutoff_free_and_anonymous_accounts_do_not_get_pro_access(profile):
    assert has_custom_reports_pro_access(profile) is False
    assert has_estate_access(profile) is False


# ── 3. P5 Exact-Request & Safe Logging Gate (§7.1) ───────────────────────────

def test_p5_greysheet_refresh_requires_bearer_token_without_auth():
    """POST /api/greysheet/refresh must reject unauthenticated requests with 401."""
    saved_overrides = dict(backend_main.app.dependency_overrides)
    backend_main.app.dependency_overrides.clear()
    try:
        resp = client.post(
            "/api/greysheet/refresh",
            json={"user_id": "collector@example.com", "coin_id": "coin_stale_1"},
        )
    finally:
        backend_main.app.dependency_overrides.update(saved_overrides)

    assert resp.status_code == 401


def test_p5_greysheet_refresh_exact_request_and_zero_sensitive_logging(caplog):
    """P5: Exact contract for manual Refresh CPG (method, URL, headers, body, status)
    plus zero Greysheet wholesale/retail values, API keys, or quota internals in logs."""
    secret_api_key = "GS_TEST_SECRET_KEY_987654"
    secret_bid_sentinel = "7123.45"
    secret_ask_sentinel = "7456.78"
    secret_cpg_sentinel = "8912.34"

    fake_coin_doc = MagicMock()
    fake_coin_doc.exists = True
    fake_coin_doc.to_dict.return_value = {
        "Year": "1921",
        "Denomination": "Dollar",
        "Program/Series": "Morgan Dollar",
        "Condition": "MS64",
        "greysheetGsid": "12345",
        "is_set": False,
    }
    fake_coin_ref = MagicMock()
    fake_coin_ref.get.return_value = fake_coin_doc

    fake_db = MagicMock()
    (
        fake_db.collection.return_value.document.return_value.collection.return_value.document.return_value
    ) = fake_coin_ref

    fake_gs_service = MagicMock()
    fake_gs_service.get_pricing.return_value = [
        {
            "grade": "MS64",
            "bid": float(secret_bid_sentinel),
            "ask": float(secret_ask_sentinel),
            "cpg_retail": float(secret_cpg_sentinel),
        }
    ]
    fake_gs_service.extract_grade_pricing.return_value = {
        "bid": float(secret_bid_sentinel),
        "ask": float(secret_ask_sentinel),
        "cpg_retail": float(secret_cpg_sentinel),
        "grade": "MS64",
    }

    captured_requests = []
    orig_verify = None

    def _fake_verify(request):
        captured_requests.append(
            {
                "method": request.method,
                "path": request.url.path,
                "authorization": request.headers.get("authorization"),
                "content_type": request.headers.get("content-type"),
            }
        )
        return {
            "email": "collector@example.com",
            "uid": "uid_collector_1",
            "firebase": {"sign_in_provider": "password"},
        }

    saved_overrides = dict(backend_main.app.dependency_overrides)
    backend_main.app.dependency_overrides.clear()
    try:
        with patch("routes.deps.verify_firebase_bearer_token", side_effect=_fake_verify), patch(
            "main.db", fake_db
        ), patch("services.greysheet_service.GreysheetService", return_value=fake_gs_service), patch.dict(
            os.environ, {"GREYSHEET_API_KEY": secret_api_key}
        ):
            with caplog.at_level(logging.DEBUG):
                resp = client.post(
                    "/api/greysheet/refresh",
                    headers={
                        "Authorization": "Bearer valid_firebase_token_xyz",
                        "Content-Type": "application/json",
                    },
                    json={"user_id": "collector@example.com", "coin_id": "coin_stale_1"},
                )
    finally:
        backend_main.app.dependency_overrides.update(saved_overrides)

    assert len(captured_requests) == 1
    assert captured_requests[0]["method"] == "POST"
    assert captured_requests[0]["path"] == "/api/greysheet/refresh"
    assert captured_requests[0]["authorization"] == "Bearer valid_firebase_token_xyz"
    assert captured_requests[0]["content_type"] == "application/json"
    assert resp.status_code == 200

    # Zero Greysheet values, API keys, or quota internals in logs
    all_logs = "\n".join(rec.getMessage() for rec in caplog.records)
    assert secret_api_key not in all_logs
    assert secret_bid_sentinel not in all_logs
    assert secret_ask_sentinel not in all_logs
    assert secret_cpg_sentinel not in all_logs
    assert "GreysheetQuotaService" not in all_logs
    assert "quota_remaining" not in all_logs


# ── 4. Firestore Rules Sync & Schema Enforcement (Gemini Advisory 2) ─────────

def test_firestore_rules_custom_reports_block_synced_between_mobile_and_backend():
    """Both numista_mobile/firestore.rules and numista_backend/firestore.rules must
    carry the identical explicit custom_reports block BEFORE the wildcard."""
    mobile_rules = (REPO_ROOT / "numista_mobile" / "firestore.rules").read_text(encoding="utf-8")
    backend_rules = (REPO_ROOT / "numista_backend" / "firestore.rules").read_text(encoding="utf-8")

    # Strip the header comment block from backend mirror before comparing rules body
    mobile_body = mobile_rules[mobile_rules.index("rules_version = '2';"):]
    backend_body = backend_rules[backend_rules.index("rules_version = '2';"):]
    assert mobile_body == backend_body, "numista_mobile/firestore.rules and numista_backend/firestore.rules drifted!"

    # Explicit custom_reports match block exists BEFORE the wildcard match /users/{email}/{sub}/{docId}
    cr_idx = mobile_body.index("match /users/{email}/custom_reports/{reportId}")
    wc_idx = mobile_body.index("match /users/{email}/{sub}/{docId}")
    assert cr_idx < wc_idx, "custom_reports match block must appear BEFORE wildcard block"

    # Required schema validations present
    cr_block = mobile_body[cr_idx:wc_idx]
    assert "allow read, delete: if isOwner(email);" in cr_block
    assert "request.resource.data.name is string" in cr_block
    assert "request.resource.data.name.size() >= 1" in cr_block
    assert "request.resource.data.name.size() <= 100" in cr_block
    assert "request.resource.data.columns is list" in cr_block
    assert "request.resource.data.columns.size() >= 1" in cr_block

    # Wildcard excludes custom_reports so invalid creates cannot bypass validation
    wc_block = mobile_body[wc_idx:wc_idx + 600]
    assert "'custom_reports'" in wc_block

    # Owner helper supports both email and post-migration UID
    assert re.search(r"request\.auth\.token\.email\s*==\s*email\s*\|\|\s*request\.auth\.uid\s*==\s*email", mobile_body)
