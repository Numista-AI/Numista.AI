"""GET /api/version is public, minimal, and uncacheable.

Plan PLAN_DEPLOY_BACKEND_HANDSOFF v1.1 section 5.
"""

import os
from unittest.mock import MagicMock, patch

import pytest
from fastapi.testclient import TestClient


@pytest.fixture(scope="module")
def client():
    """Import the app with Firebase mocked and the unauthenticated bypass off."""
    old_k = os.environ.get("K_SERVICE")
    old_allow = os.environ.get("ALLOW_UNAUTHENTICATED")
    os.environ["K_SERVICE"] = "numista-backend-test-env"
    os.environ.pop("ALLOW_UNAUTHENTICATED", None)
    mock_app = MagicMock()
    mock_fs = MagicMock()
    with patch("firebase_admin._apps", {"[DEFAULT]": mock_app, "default": mock_app}), \
         patch("firebase_admin.get_app", return_value=mock_app), \
         patch("firebase_admin.firestore.client", return_value=mock_fs), \
         patch("firebase_admin.auth.verify_id_token", side_effect=Exception("no token")), \
         patch("firebase_admin.credentials.Certificate", MagicMock()), \
         patch("firebase_admin.initialize_app", MagicMock()), \
         patch("google.cloud.firestore.Client", MagicMock()), \
         patch("google.cloud.storage.Client", MagicMock()), \
         patch("google.genai.Client", MagicMock()), \
         patch("stripe.api_key", "sk_test_dummy"):
        import main as main_module
        yield TestClient(main_module.app, raise_server_exceptions=False)
    if old_k is None:
        os.environ.pop("K_SERVICE", None)
    else:
        os.environ["K_SERVICE"] = old_k
    if old_allow is None:
        os.environ.pop("ALLOW_UNAUTHENTICATED", None)
    else:
        os.environ["ALLOW_UNAUTHENTICATED"] = old_allow


def test_version_without_auth_returns_only_sha_and_service(client):
    old = os.environ.get("GIT_SHA")
    os.environ["GIT_SHA"] = "abc123def456"
    try:
        response = client.get("/api/version")
    finally:
        if old is None:
            os.environ.pop("GIT_SHA", None)
        else:
            os.environ["GIT_SHA"] = old

    assert response.status_code == 200
    assert response.json() == {"git_sha": "abc123def456", "service": "numista-backend"}
    assert set(response.json()) == {"git_sha", "service"}
    assert response.headers["cache-control"] == "no-store"


def test_version_unknown_when_git_sha_unset(client):
    old = os.environ.get("GIT_SHA")
    os.environ.pop("GIT_SHA", None)
    try:
        response = client.get("/api/version")
    finally:
        if old is not None:
            os.environ["GIT_SHA"] = old

    assert response.status_code == 200
    assert response.json() == {"git_sha": "unknown", "service": "numista-backend"}
    assert response.headers["cache-control"] == "no-store"


def test_version_path_is_exact_public_entry_not_a_prefix(client):
    import main as main_module

    assert "/api/version" in main_module._PUBLIC_PATHS
    response = client.get("/api/version/extra")
    assert response.status_code == 401
