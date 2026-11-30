"""
numista_backend/tests/test_valuation_cap.py
-------------------------------------------
Unit tests for AI valuation rate capping and anonymous user block (DEC-013 amended ladder):
1. Anonymous token -> 403 Forbidden
2. Valid free-tier token, 251st call -> 429 Daily limit reached (rate cap enforced)
3. Valid free-tier token, first call -> 200 (mocked Gemini client)
"""

import json
from unittest.mock import patch, MagicMock
import pytest
from fastapi import HTTPException
from fastapi.testclient import TestClient

from main import app
from routes.deps import get_current_user

_FREE_PROFILE = {"tier": "free", "_auth_created_ms": 1800000000000, "_auth_is_anonymous": False}


@pytest.fixture(autouse=True)
def clean_deps():
    app.dependency_overrides.clear()
    yield
    app.dependency_overrides.clear()


def test_estimate_value_text_anonymous_blocked():
    """Anonymous token -> 403 for estimate_value_text."""
    app.dependency_overrides[get_current_user] = lambda: {
        "uid": "anon_guest",
        "firebase": {"sign_in_provider": "anonymous"},
    }
    client = TestClient(app, raise_server_exceptions=False)
    resp = client.post(
        "/api/estimate_value_text",
        json={"year": "1921", "denomination": "Morgan Dollar"},
    )
    assert resp.status_code == 403
    assert "Anonymous users cannot use AI valuation" in resp.json()["detail"]


def test_estimate_value_general_anonymous_blocked():
    """Anonymous token -> 403 for estimate_value_general."""
    app.dependency_overrides[get_current_user] = lambda: {
        "uid": "anon_guest",
        "firebase": {"sign_in_provider": "anonymous"},
    }
    client = TestClient(app, raise_server_exceptions=False)
    resp = client.post(
        "/api/estimate_value_general",
        json={"item_type": "coin", "name": "1921 Morgan Dollar"},
    )
    assert resp.status_code == 403
    assert "Anonymous users cannot use AI valuation" in resp.json()["detail"]


def test_estimate_value_text_valid_token_first_call_returns_200():
    """Valid free-tier token, first call -> 200 with mocked Gemini client and 250/day cap."""
    app.dependency_overrides[get_current_user] = lambda: {
        "uid": "user_free",
        "email": "user@numista.ai",
        "firebase": {"sign_in_provider": "password"},
    }
    client = TestClient(app, raise_server_exceptions=False)

    mock_resp = MagicMock()
    mock_resp.text = json.dumps({
        "estimated_value": "$25 - $35",
        "confidence": "HIGH",
        "basis": "Common date Morgan Dollar in VF/XF condition",
    })

    with patch("tier_gatekeeper.get_user_profile", return_value=dict(_FREE_PROFILE)), \
         patch("main._check_and_increment_rate_cap") as mock_cap, \
         patch("main.genai_client.models.generate_content", return_value=mock_resp):
        resp = client.post(
            "/api/estimate_value_text",
            json={"year": "1921", "denomination": "Dollar", "program_series": "Morgan"},
        )
        assert resp.status_code == 200
        mock_cap.assert_called_once()
        args, kwargs = mock_cap.call_args
        assert args[:3] == ("user_free", "estimate_value", 250)
        assert kwargs.get("is_admin") is False
        data = resp.json()
        assert data["estimated_value"] == "$25 - $35"
        assert data["confidence"] == "HIGH"


def test_estimate_value_general_valid_token_first_call_returns_200():
    """Valid free-tier token, first call -> 200 with mocked Gemini client for estimate_value_general."""
    app.dependency_overrides[get_current_user] = lambda: {
        "uid": "user_free",
        "email": "user@numista.ai",
        "firebase": {"sign_in_provider": "password"},
    }
    client = TestClient(app, raise_server_exceptions=False)

    mock_resp = MagicMock()
    mock_resp.text = json.dumps({
        "estimated_value": "$100 - $150",
        "confidence": "MEDIUM",
        "basis": "Historic commemorative medal in pristine condition",
    })

    with patch("tier_gatekeeper.get_user_profile", return_value=dict(_FREE_PROFILE)), \
         patch("main._check_and_increment_rate_cap") as mock_cap, \
         patch("main.genai_client.models.generate_content", return_value=mock_resp):
        resp = client.post(
            "/api/estimate_value_general",
            json={"item_type": "medal", "name": "1892 Columbian Exposition Medal"},
        )
        assert resp.status_code == 200
        mock_cap.assert_called_once()
        args, kwargs = mock_cap.call_args
        assert args[:3] == ("user_free", "estimate_value", 250)
        assert kwargs.get("is_admin") is False
        data = resp.json()
        assert data["estimated_value"] == "$100 - $150"


def test_estimate_value_text_rate_cap_exceeded_returns_429():
    """Valid free-tier token, 251st call -> 429 when 250/day rate cap is reached."""
    app.dependency_overrides[get_current_user] = lambda: {
        "uid": "user_active",
        "email": "active@numista.ai",
        "firebase": {"sign_in_provider": "password"},
    }
    client = TestClient(app, raise_server_exceptions=False)

    call_count = [0]

    def _mock_rate_cap(uid, endpoint, daily_limit, is_admin=False, amount=1, detail_message=None):
        call_count[0] += 1
        if call_count[0] > daily_limit:
            raise HTTPException(status_code=429, detail=detail_message or "Daily limit reached")

    with patch("tier_gatekeeper.get_user_profile", return_value=dict(_FREE_PROFILE)), \
         patch("main._check_and_increment_rate_cap", side_effect=_mock_rate_cap), \
         patch("main.genai_client.models.generate_content") as mock_gen:
        mock_resp = MagicMock()
        mock_resp.text = json.dumps({
            "estimated_value": "$15 - $25",
            "confidence": "MEDIUM",
            "basis": "Standard circulated coin",
        })
        mock_gen.return_value = mock_resp

        # Simulate 250 calls under limit
        for _ in range(250):
            res = client.post(
                "/api/estimate_value_text",
                json={"year": "1964", "denomination": "Half Dollar"},
            )
            assert res.status_code == 200

        # 251st call triggers 429 with structured payload
        res_251 = client.post(
            "/api/estimate_value_text",
            json={"year": "1964", "denomination": "Half Dollar"},
        )
        assert res_251.status_code == 429
        detail = res_251.json()["detail"]
        assert detail["error"] == "daily_valuation_cap_reached"
        assert detail["daily_limit"] == 250
        assert detail["remaining_today"] == 0
