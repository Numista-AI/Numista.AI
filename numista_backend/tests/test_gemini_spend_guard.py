"""
Spend-guard unit tests reconciled to AI Daily Spend Stop v4 (`3aa76e14` / `70af5fe0` / `dffcf19a` §1.5):
- $20.00 daily alert / $25.00 daily hard cap (America/New_York `days_et/{YYYY-MM-DD}`)
- $200.00 monthly alert / $250.00 monthly hard cap (`months_et/{YYYY-MM}`, evaluated before daily!)
- Strict hard-max clamps (`GEMINI_SPEND_CAP_USD=999` -> `25.0`, `GEMINI_SPEND_MONTHLY_CAP_USD=999` -> `250.0`)
- Accurate `_RATE_PER_MILLION` pricing including thinking tokens
- E7 post-call fail-open memo (`GEMINI_SPEND_GUARD_WRITE_FAILED` without losing caller's answer)
"""

from __future__ import annotations

import logging
from datetime import datetime, timezone

import pytest

from services.gemini_spend_guard import (
    GeminiSpendCapExceeded,
    MemorySpendBackend,
    alert_usd,
    assert_under_cap,
    cap_usd,
    monthly_alert_usd,
    monthly_cap_usd,
    price_usd,
    record_usage,
    reset_spend_warn_memos_for_testing,
    today_et,
    use_backend,
    valuation_spend_preview,
)


@pytest.fixture(autouse=True)
def _reset_memos():
    reset_spend_warn_memos_for_testing()
    yield
    reset_spend_warn_memos_for_testing()


def _now():
    return datetime(2026, 12, 12, 16, 0, 0, tzinfo=timezone.utc)


def test_price_neon_hydrogen_carbon_lite_includes_thinking_tokens():
    usd = price_usd("gemini-4-neon", 1_000_000, 0, 1_000_000)
    assert usd == pytest.approx(18.0)
    assert price_usd("gemini-4-hydrogen", 1_000_000, 1_000_000, 0) == pytest.approx(9.0)
    assert price_usd("gemini-4-carbon", 1_000_000, 1_000_000, 0) == pytest.approx(24.0)
    assert price_usd("gemini-3.5-flash-lite", 1_000_000, 1_000_000, 0) == pytest.approx(2.8)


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
    doc = backend.read_day(today_et(moment))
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


def test_default_thresholds_and_hard_clamps(monkeypatch):
    monkeypatch.delenv("GEMINI_SPEND_ALERT_USD", raising=False)
    monkeypatch.delenv("GEMINI_SPEND_CAP_USD", raising=False)
    monkeypatch.delenv("GEMINI_SPEND_MONTHLY_ALERT_USD", raising=False)
    monkeypatch.delenv("GEMINI_SPEND_MONTHLY_CAP_USD", raising=False)
    assert alert_usd() == 20.0
    assert cap_usd() == 25.0
    assert monthly_alert_usd() == 200.0
    assert monthly_cap_usd() == 250.0

    # Superseded $40/$50 or 999 env vars MUST hard-clamp to $20/$25 and $200/$250 (D12)
    monkeypatch.setenv("GEMINI_SPEND_ALERT_USD", "40")
    monkeypatch.setenv("GEMINI_SPEND_CAP_USD", "999")
    monkeypatch.setenv("GEMINI_SPEND_MONTHLY_CAP_USD", "999")
    assert alert_usd() == 20.0
    assert cap_usd() == 25.0
    assert monthly_cap_usd() == 250.0


def test_alert_logs_when_crossing_twenty_dollar_threshold(caplog, monkeypatch):
    monkeypatch.delenv("GEMINI_SPEND_ALERT_USD", raising=False)
    monkeypatch.delenv("GEMINI_SPEND_CAP_USD", raising=False)
    backend = MemorySpendBackend()
    moment = _now()
    # 1,400,000 output tokens at $15 / 1M = $21.00, between $20 alert and $25 cap.
    with caplog.at_level(logging.CRITICAL):
        record_usage(
            model_id="gemini-4-neon",
            feature="chat",
            input_tokens=0,
            output_tokens=1_400_000,
            thinking_tokens=0,
            backend=backend,
            now=moment,
            prior_spent_usd=0,
        )
    assert any("GEMINI_SPEND_GUARD_ALERT" in rec.message for rec in caplog.records)


def test_hard_stop_when_spend_is_at_cap_and_monthly_precedence():
    backend = MemorySpendBackend()
    moment = _now()
    day_key = today_et(moment)
    month_key = day_key[:7]

    backend.days[day_key] = {"total_usd": 25.0}
    with pytest.raises(GeminiSpendCapExceeded) as exc:
        assert_under_cap(backend, now=moment)
    assert exc.value.status_code == 429
    assert exc.value.scope == "daily"
    assert exc.value.detail == "daily AI spend cap"

    # Monthly $250 cap evaluated BEFORE daily $25 cap
    backend.months[month_key] = {"total_usd": 250.0}
    with pytest.raises(GeminiSpendCapExceeded) as exc_m:
        assert_under_cap(backend, now=moment)
    assert exc_m.value.status_code == 429
    assert exc_m.value.scope == "monthly"
    assert exc_m.value.detail == "monthly AI spend cap"


def test_read_failure_fails_closed(monkeypatch):
    monkeypatch.setenv("GEMINI_SPEND_GUARD_ENABLED", "true")
    backend = MemorySpendBackend()
    backend.fail_read = True
    with pytest.raises(GeminiSpendCapExceeded) as exc:
        assert_under_cap(backend, now=_now())
    assert exc.value.status_code == 429
    assert exc.value.reason == "meter_unavailable"


def test_e7_post_call_write_failure_fails_open_with_memo_then_trips_cap(caplog):
    backend = MemorySpendBackend()
    backend.fail_write = True
    moment = _now()
    # 2,000,000 output tokens at $15/1M = $30.00 (> $25 cap)
    with caplog.at_level(logging.CRITICAL):
        usd = record_usage(
            model_id="gemini-4-neon",
            feature="pro",
            input_tokens=0,
            output_tokens=2_000_000,
            backend=backend,
            now=moment,
        )
    assert usd == pytest.approx(30.0)
    assert "event=GEMINI_SPEND_GUARD_WRITE_FAILED" in caplog.text

    # Next pre-call check sees the unrecorded $30 in memo and fails closed!
    clean_backend = MemorySpendBackend()
    with pytest.raises(GeminiSpendCapExceeded) as exc:
        assert_under_cap(clean_backend, now=moment)
    assert exc.value.scope == "daily"


def test_valuation_preview_refuses_when_high_band_passes_twenty_five_cap():
    backend = MemorySpendBackend()
    moment = _now()
    # 1,500 coins * $0.019 = $28.50 > $25.00 daily cap
    blocked = valuation_spend_preview(1500, backend=backend, now=moment)
    assert blocked["usd_low"] == pytest.approx(10.5)
    assert blocked["usd_high"] == pytest.approx(28.5)
    assert blocked["allowed"] is False
    assert blocked["needs_override"] is True

    allowed = valuation_spend_preview(100, backend=backend, now=moment)
    assert allowed["allowed"] is True
    assert allowed["usd_high"] == pytest.approx(1.9)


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
