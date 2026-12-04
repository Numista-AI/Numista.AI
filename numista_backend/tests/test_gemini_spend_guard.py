"""Spend-guard unit tests for PLAN_GEMINI-NEON v1.2 §6.3, including D1 and D2."""

from __future__ import annotations

import logging
from datetime import datetime, timedelta, timezone

import pytest

from services.gemini_spend_guard import (
    GeminiSpendCapExceeded,
    MemorySpendBackend,
    alert_usd,
    assert_under_cap,
    cap_usd,
    price_usd,
    record_usage,
    today_utc,
    use_backend,
    valuation_spend_preview,
)


def _now():
    return datetime.now(timezone.utc)


def test_price_neon_includes_thinking_tokens():
    usd = price_usd("gemini-4-neon", 1_000_000, 0, 1_000_000)
    assert usd == pytest.approx(18.0)
    assert price_usd("gemini-4-hydrogen", 1_000_000, 1_000_000, 0) == pytest.approx(9.0)


def test_increment_and_valuation_feature_at_neon_rates():
    backend = MemorySpendBackend()
    moment = _now()
    record_usage(
        model_id="gemini-4-neon",
        feature="valuation",
        input_tokens=400,
        output_tokens=50,
        thinking_tokens=200,
        backend=backend,
        now=moment,
    )
    doc = backend.read_day(today_utc(moment))
    expected = price_usd("gemini-4-neon", 400, 50, 200)
    assert doc["total_usd"] == pytest.approx(expected)
    assert doc["valuation"] == pytest.approx(expected)
    assert doc["last_model_id"] == "gemini-4-neon"
    assert "email" not in doc
    assert set(doc) <= {
        "total_usd",
        "calls",
        "input_tokens",
        "output_tokens",
        "thinking_tokens",
        "valuation",
        "last_model_id",
        "date",
    }


def test_alert_logs_when_crossing_threshold(caplog, monkeypatch):
    monkeypatch.setenv("GEMINI_SPEND_ALERT_USD", "40")
    monkeypatch.setenv("GEMINI_SPEND_CAP_USD", "50")
    backend = MemorySpendBackend()
    moment = _now()
    # 3,000,000 output tokens at $15 / 1M = $45, between the alert and the cap.
    with caplog.at_level(logging.CRITICAL):
        record_usage(
            model_id="gemini-4-neon",
            feature="chat",
            input_tokens=0,
            output_tokens=3_000_000,
            thinking_tokens=0,
            backend=backend,
            now=moment,
            prior_spent_usd=0,
        )
    assert any("GEMINI_SPEND_GUARD_ALERT" in rec.message for rec in caplog.records)
    assert alert_usd() == 40


def test_hard_stop_when_spend_is_at_cap(monkeypatch):
    monkeypatch.setenv("GEMINI_SPEND_CAP_USD", "50")
    backend = MemorySpendBackend()
    moment = _now()
    backend.days[today_utc(moment)] = {"total_usd": 50.0}
    with pytest.raises(GeminiSpendCapExceeded) as exc:
        assert_under_cap(backend, now=moment)
    assert exc.value.status_code == 429
    assert exc.value.detail == "daily AI spend cap"


def test_read_failure_fails_closed(monkeypatch):
    monkeypatch.setenv("GEMINI_SPEND_GUARD_ENABLED", "true")
    backend = MemorySpendBackend()
    backend.fail_read = True
    with pytest.raises(GeminiSpendCapExceeded) as exc:
        assert_under_cap(backend, now=_now())
    assert exc.value.status_code == 429


def test_write_failure_fails_closed():
    backend = MemorySpendBackend()
    backend.fail_write = True
    with pytest.raises(GeminiSpendCapExceeded):
        record_usage(
            model_id="gemini-4-neon",
            feature="pro",
            input_tokens=10,
            output_tokens=10,
            backend=backend,
            now=_now(),
        )


def test_env_override_expires_when_date_is_not_today(monkeypatch):
    monkeypatch.setenv("GEMINI_SPEND_CAP_USD", "50")
    monkeypatch.setenv("GEMINI_SPEND_GUARD_OVERRIDE_USD", "100")
    yesterday = (_now() - timedelta(days=1)).date().isoformat()
    monkeypatch.setenv("GEMINI_SPEND_GUARD_OVERRIDE_DATE", yesterday)
    backend = MemorySpendBackend()
    moment = _now()
    backend.days[today_utc(moment)] = {"total_usd": 50.0}
    with pytest.raises(GeminiSpendCapExceeded):
        assert_under_cap(backend, now=moment)


def test_env_override_applies_only_for_today(monkeypatch):
    monkeypatch.setenv("GEMINI_SPEND_CAP_USD", "50")
    monkeypatch.setenv("GEMINI_SPEND_GUARD_OVERRIDE_USD", "80")
    moment = _now()
    monkeypatch.setenv("GEMINI_SPEND_GUARD_OVERRIDE_DATE", today_utc(moment))
    backend = MemorySpendBackend()
    backend.days[today_utc(moment)] = {"total_usd": 60.0}
    state = assert_under_cap(backend, now=moment)
    assert state["cap_usd"] == 80


def test_firestore_override_requires_matching_date(monkeypatch):
    monkeypatch.delenv("GEMINI_SPEND_GUARD_OVERRIDE_USD", raising=False)
    monkeypatch.delenv("GEMINI_SPEND_GUARD_OVERRIDE_DATE", raising=False)
    monkeypatch.setenv("GEMINI_SPEND_CAP_USD", "50")
    moment = _now()
    backend = MemorySpendBackend()
    backend.days[today_utc(moment)] = {
        "total_usd": 60.0,
        "override_usd": 90,
        "override_date": today_utc(moment),
    }
    state = assert_under_cap(backend, now=moment)
    assert state["cap_usd"] == 90

    backend.days[today_utc(moment)]["override_date"] = (
        moment - timedelta(days=1)
    ).date().isoformat()
    with pytest.raises(GeminiSpendCapExceeded):
        assert_under_cap(backend, now=moment)


def test_valuation_preview_refuses_only_when_high_band_passes_cap(monkeypatch):
    monkeypatch.setenv("GEMINI_SPEND_CAP_USD", "50")
    monkeypatch.delenv("GEMINI_SPEND_GUARD_OVERRIDE_USD", raising=False)
    monkeypatch.delenv("GEMINI_SPEND_GUARD_OVERRIDE_DATE", raising=False)
    backend = MemorySpendBackend()
    moment = _now()
    blocked = valuation_spend_preview(4500, backend=backend, now=moment)
    assert blocked["usd_low"] == pytest.approx(31.5)
    assert blocked["usd_high"] == pytest.approx(85.5)
    assert blocked["allowed"] is False
    assert blocked["needs_override"] is True
    assert "founder override" in blocked["message"]

    allowed = valuation_spend_preview(100, backend=backend, now=moment)
    assert allowed["allowed"] is True
    assert allowed["usd_high"] == pytest.approx(1.9)

    monkeypatch.setenv("GEMINI_SPEND_GUARD_OVERRIDE_USD", "100")
    monkeypatch.setenv("GEMINI_SPEND_GUARD_OVERRIDE_DATE", today_utc(moment))
    raised = valuation_spend_preview(4500, backend=backend, now=moment)
    assert raised["allowed"] is True
    assert raised["cap_usd"] == 100


def test_default_thresholds_are_forty_and_fifty(monkeypatch):
    monkeypatch.delenv("GEMINI_SPEND_ALERT_USD", raising=False)
    monkeypatch.delenv("GEMINI_SPEND_CAP_USD", raising=False)
    assert alert_usd() == 40
    assert cap_usd() == 50


def test_backend_override_does_not_leak_between_tests():
    first = MemorySpendBackend()
    previous = use_backend(first)
    try:
        record_usage(
            model_id="gemini-4-neon",
            feature="other",
            input_tokens=1,
            output_tokens=1,
            now=_now(),
        )
        assert first.days
    finally:
        use_backend(previous)
