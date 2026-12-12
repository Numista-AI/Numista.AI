"""Route-level spend-cap tests and vendored-meter parity (Spend Stop v4 $20/$25 daily, $200/$250 monthly)."""

from __future__ import annotations

import importlib.util
import io
import sys
from pathlib import Path
from unittest.mock import MagicMock

import pytest
from fastapi.testclient import TestClient

BACKEND_ROOT = Path(__file__).resolve().parents[1]
if str(BACKEND_ROOT) not in sys.path:
    sys.path.insert(0, str(BACKEND_ROOT))

from services.gemini_spend_guard import (  # noqa: E402
    GeminiSpendCapExceeded,
    MemorySpendBackend,
    reset_spend_warn_memos_for_testing,
    run_guarded_chain,
    today_et,
)

CANONICAL = BACKEND_ROOT / "services" / "gemini_spend_guard.py"
VENDORED = (
    BACKEND_ROOT / "scan_service" / "gemini_spend_guard.py",
    BACKEND_ROOT / "sync_worker" / "gemini_spend_guard.py",
)


@pytest.fixture(autouse=True)
def _clean_memos():
    reset_spend_warn_memos_for_testing()
    yield
    reset_spend_warn_memos_for_testing()


def _load_vendored(path: Path, name: str):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def test_vendored_spend_guards_are_byte_identical():
    canonical = CANONICAL.read_bytes()
    assert canonical
    for path in VENDORED:
        assert path.read_bytes() == canonical, path.name


def test_vendored_chain_uses_same_doc_and_stops_at_cap():
    for path, name in zip(VENDORED, ("scan_spend_copy", "sync_spend_copy")):
        module = _load_vendored(path, name)
        backend = module.MemorySpendBackend()
        moment_key = module.today_et()
        backend.days[moment_key] = {"total_usd": 25.0}
        client = MagicMock()
        with pytest.raises(module.GeminiSpendCapExceeded) as exc:
            module.run_guarded_chain(
                client,
                ["gemini-4-neon", "gemini-4-hydrogen"],
                contents="ping",
                config_for=lambda _model: None,
                feature="vision",
                backend=backend,
            )
        assert exc.value.status_code == 429
        client.models.generate_content.assert_not_called()
        ref_source = Path(module.__file__).read_text(encoding="utf-8")
        assert "_finops" in ref_source
        assert "gemini_spend" in ref_source
        assert "days_et" in ref_source
        assert "months_et" in ref_source
        assert "ALERT_USD_DEFAULT = 20.0" in ref_source
        assert "CAP_USD_DEFAULT = 25.0" in ref_source
        assert "MONTHLY_ALERT_USD_DEFAULT = 200.0" in ref_source
        assert "MONTHLY_CAP_USD_DEFAULT = 250.0" in ref_source


def test_run_guarded_chain_increments_same_day_key():
    backend = MemorySpendBackend()
    calls = []

    class _Models:
        def generate_content(self, **kwargs):
            calls.append(kwargs["model"])
            if kwargs["model"] != "gemini-4-hydrogen":
                raise RuntimeError("503 Service Unavailable")
            response = MagicMock()
            response.usage_metadata = None
            return response

    client = MagicMock()
    client.models = _Models()
    run_guarded_chain(
        client,
        ["gemini-4-neon", "gemini-4-hydrogen", "gemini-3.5-flash-lite"],
        contents="ping",
        config_for=lambda _model: {"model": _model},
        feature="catalog",
        backend=backend,
    )
    assert calls == ["gemini-4-neon", "gemini-4-hydrogen"]
    doc = backend.read_day(today_et())
    assert doc["calls"] == 1
    assert doc["last_model_id"] == "gemini-4-hydrogen"
    assert "catalog" in doc


def _cap_backend(spend_backend):
    spend_backend.days[today_et()] = {"total_usd": 25.0}
    return spend_backend


def test_estimate_value_text_returns_429_when_capped(monkeypatch, _gemini_spend_memory_backend):
    import main

    _cap_backend(_gemini_spend_memory_backend)
    monkeypatch.setattr(
        main,
        "_enforce_valuation_rate_cap",
        lambda _user: {"is_unlimited": True, "is_admin": True},
    )
    client = TestClient(main.app)
    response = client.post(
        "/api/estimate_value_text",
        json={"year": "1921", "denomination": "Dollar", "mint_mark": "S"},
    )
    assert response.status_code == 429
    assert response.json()["detail"] == "daily AI spend cap"


def test_estimate_value_general_returns_429_when_capped(monkeypatch, _gemini_spend_memory_backend):
    import main

    _cap_backend(_gemini_spend_memory_backend)
    monkeypatch.setattr(
        main,
        "_enforce_valuation_rate_cap",
        lambda _user: {"is_unlimited": True, "is_admin": True},
    )
    client = TestClient(main.app)
    response = client.post(
        "/api/estimate_value_general",
        json={"item_type": "coin", "name": "Morgan Dollar"},
    )
    assert response.status_code == 429
    assert response.json()["detail"] == "daily AI spend cap"


def test_grade_coin_returns_429_when_capped(monkeypatch, _gemini_spend_memory_backend):
    import main

    _cap_backend(_gemini_spend_memory_backend)
    monkeypatch.setattr(main, "_enforce_vision_rate_cap", lambda *args, **kwargs: None)
    client = TestClient(main.app)
    response = client.post(
        "/api/analyze/grade-coin",
        files={
            "obverse": ("obv.jpg", io.BytesIO(b"obverse-bytes"), "image/jpeg"),
            "reverse": ("rev.jpg", io.BytesIO(b"reverse-bytes"), "image/jpeg"),
        },
    )
    assert response.status_code == 429, response.text
    assert response.json()["detail"] == "daily AI spend cap"


def test_chat_route_returns_429_when_capped(monkeypatch, _gemini_spend_memory_backend):
    import main
    from routes import ai_routes

    _cap_backend(_gemini_spend_memory_backend)
    monkeypatch.setattr(ai_routes, "genai_client", MagicMock())
    client = TestClient(main.app)
    response = client.post("/api/ai/chat", json={"query": "What is a Morgan dollar?"})
    assert response.status_code == 429, response.text
    assert response.json()["detail"] == "daily AI spend cap"


def test_scan_vision_three_rung_and_cap(monkeypatch, _gemini_spend_memory_backend):
    from routes import scan_routes

    captured = []

    class _Models:
        def generate_content(self, **kwargs):
            captured.append(kwargs["model"])
            if len(captured) < 3:
                raise RuntimeError("503 Service Unavailable")
            response = MagicMock()
            response.text = '{"document_type":"checklist","confidence":0.9}'
            response.usage_metadata = None
            return response

    client = MagicMock()
    client.models = _Models()
    monkeypatch.setattr(scan_routes, "genai_client", client)
    result = scan_routes.generate_scan_vision(["page"])
    assert captured == [
        "gemini-4-neon",
        "gemini-4-hydrogen",
        "gemini-3.5-flash-lite",
    ]
    assert result.text.startswith("{")
    doc = _gemini_spend_memory_backend.read_day(today_et())
    assert doc["vision"] >= 0
    assert doc["last_model_id"] == "gemini-3.5-flash-lite"

    _cap_backend(_gemini_spend_memory_backend)
    with pytest.raises(GeminiSpendCapExceeded):
        scan_routes.generate_scan_vision(["page"])
