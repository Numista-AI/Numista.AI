"""
P5 Wire-Level, Negative, NO-Max-Mode, Hard-Timeout, and D11 Fallback Tests
for Gemini Neon Model Routing v2 (`MR-T1..MR-T6`, Plan dffcf19a §1.2–§1.4 & §5 Wave 1).
"""

from __future__ import annotations

import io
import json
import logging
import re
import sys
import time
from pathlib import Path
from typing import Any, Dict, List
from unittest.mock import MagicMock

import httpx
import pytest
from fastapi.testclient import TestClient

REPO_ROOT = Path(__file__).resolve().parents[2]
BACKEND_ROOT = REPO_ROOT / "numista_backend"
SCAN_ROOT = BACKEND_ROOT / "scan_service"
for p in (str(BACKEND_ROOT), str(SCAN_ROOT)):
    if p not in sys.path:
        sys.path.insert(0, p)

import config as backend_config  # noqa: E402
from services.gemini_spend_guard import (  # noqa: E402
    MODEL_FALLBACK_USER_NOTICE,
    GeminiSpendCapExceeded,
    MemorySpendBackend,
    assert_not_max_model,
    today_et,
    use_backend,
)
from tests.test_hydrogen_p5_requests import (  # noqa: E402
    assert_hydrogen_wire_request,
    make_recording_client,
)


# ── MR-T1 (D1): Greysheet cached-GSID validate_match uses Neon (PRO_MODEL) ────

def test_p5_greysheet_validate_match_uses_neon(monkeypatch):
    import main as app_main

    captured: List[httpx.Request] = []
    client = make_recording_client(
        captured,
        response_sequence=[
            (
                200,
                {
                    "candidates": [
                        {
                            "content": {
                                "role": "model",
                                "parts": [
                                    {"text": '{"match": true, "reason": "Synthetic series match"}'}
                                ],
                            }
                        }
                    ]
                },
            )
        ],
    )
    monkeypatch.setattr(app_main, "genai_client", client)
    monkeypatch.setattr(
        app_main.fb_auth,
        "verify_id_token",
        lambda _tok: {"uid": "u_gs_1", "email": "grokbot@numista.ai", "admin": False},
    )

    coin_doc = MagicMock()
    coin_doc.exists = True
    # Synthetic attributes only — zero real Greysheet prices
    coin_doc.to_dict.return_value = {
        "Year": "1921",
        "MintMark": "S",
        "Denomination": "Dollar",
        "Program/Series": "Morgan Silver Dollars",
        "Condition": "MS63",
        "greysheetGsid": "999001",
        "greysheetName": "1921-S Morgan Dollar",
    }
    coin_ref = MagicMock()
    coin_ref.get.return_value = coin_doc
    coins_col = MagicMock()
    coins_col.document.return_value = coin_ref
    user_doc = MagicMock()
    user_doc.collection.return_value = coins_col
    users_col = MagicMock()
    users_col.document.return_value = user_doc
    monkeypatch.setattr(app_main.db, "collection", lambda _name: users_col)

    from services import greysheet_service as gs_mod

    monkeypatch.setattr(
        gs_mod.GreysheetService,
        "get_collectible",
        lambda self, _gsid: {"Name": "1921-S Morgan Dollar"},
    )
    monkeypatch.setattr(
        gs_mod.GreysheetService,
        "get_prices",
        lambda self, _gsid, **_kw: {},
        raising=False,
    )

    tc = TestClient(app_main.app)
    tc.post(
        "/api/greysheet/refresh",
        json={"user_id": "grokbot@numista.ai", "coin_id": "coin_synth_1"},
        headers={"Authorization": "Bearer synthetic-token"},
    )
    assert len(captured) == 1
    assert_hydrogen_wire_request(
        captured[0],
        expected_model="gemini-4-neon",
        allowed_levels=("LOW", "low"),
    )


# ── MR-T2 (D2): Morgan Analytics uses Neon in both rounds + Hydrogen fallback ─

def test_p5_morgan_analytics_uses_neon_both_rounds_and_fallback(monkeypatch, caplog):
    import main as app_main
    from routes import analytics_routes

    from services.analytics_tools import build_vault_snapshot

    monkeypatch.setattr(
        analytics_routes,
        "_load_vault_snapshot",
        lambda _uid, advanced_mode=False: build_vault_snapshot(
            [("c1", {"Program/Series": "Morgan Dollar", "AI Estimated Value": "$50.00", "Cost": "$30.00"})],
            advanced_mode=advanced_mode,
        ),
    )
    monkeypatch.setattr(
        analytics_routes,
        "check_and_increment_dual_rate_cap",
        lambda **kw: (True, 9),
    )

    captured: List[httpx.Request] = []
    client = make_recording_client(
        captured,
        response_sequence=[
            (
                200,
                {
                    "candidates": [
                        {
                            "content": {
                                "role": "model",
                                "parts": [
                                    {
                                        "functionCall": {
                                            "name": "query_vault_aggregate",
                                            "args": {"group_by": "program_series"},
                                        },
                                        "thoughtSignature": "c2lnX2FuYWx5dGljcw==",
                                    }
                                ],
                            }
                        }
                    ]
                },
            ),
            (
                200,
                {
                    "candidates": [
                        {
                            "content": {
                                "role": "model",
                                "parts": [{"text": "Your vault has 1 Morgan Dollar (1/1 priced)."}],
                            }
                        }
                    ]
                },
            ),
        ],
    )
    monkeypatch.setattr(analytics_routes, "genai_client", client)

    tc = TestClient(app_main.app)
    r_ok = tc.post("/api/analytics/morgan", json={"query": "Break down my vault by series"})
    assert r_ok.status_code == 200
    body_ok = r_ok.json()
    assert body_ok["model_fallback_used"] is False
    assert body_ok["fallback_notice"] is None
    assert len(captured) == 2
    p1 = assert_hydrogen_wire_request(captured[0], expected_model="gemini-4-neon", allowed_levels=("LOW", "low"))
    p2 = assert_hydrogen_wire_request(captured[1], expected_model="gemini-4-neon", allowed_levels=("LOW", "low"))
    assert "maxOutputTokens" not in p1.get("generationConfig", {})
    assert "maxOutputTokens" not in p2.get("generationConfig", {})

    # Now simulate Neon 503 -> falls back to Hydrogen (never Lite because include_lite=False)
    captured_fb: List[httpx.Request] = []
    fb_client = make_recording_client(
        captured_fb,
        response_sequence=[
            (503, {"error": {"code": 503, "message": "Service Unavailable"}}),
            (
                200,
                {
                    "candidates": [
                        {
                            "content": {
                                "role": "model",
                                "parts": [{"text": "Backup check: 1 coin in your vault."}],
                            }
                        }
                    ]
                },
            ),
        ],
    )
    monkeypatch.setattr(analytics_routes, "genai_client", fb_client)
    with caplog.at_level(logging.WARNING):
        r_fb = tc.post("/api/analytics/morgan", json={"query": "Summary please"})
    assert r_fb.status_code == 200
    body_fb = r_fb.json()
    assert body_fb["model_fallback_used"] is True
    assert body_fb["fallback_notice"] == MODEL_FALLBACK_USER_NOTICE
    assert len(captured_fb) == 2
    assert_hydrogen_wire_request(captured_fb[0], expected_model="gemini-4-neon")
    assert_hydrogen_wire_request(captured_fb[1], expected_model="gemini-4-hydrogen")
    assert "event=GEMINI_MODEL_FALLBACK surface=valuation primary_model=gemini-4-neon fallback_model=gemini-4-hydrogen" in caplog.text


# ── MR-T3a/b/c (D7): Zero PRIMARY_MODEL thinking mismatches + JS Neon default ─

def test_static_zero_primary_model_in_neon_thinking_config():
    main_text = (BACKEND_ROOT / "main.py").read_text(encoding="utf-8")
    assert "gemini4_thinking_config(PRIMARY_MODEL" not in main_text
    assert 'Analyze checklist: using Gemini {PRO_MODEL}' in main_text
    assert "Pro rollback is gemini-4-carbon" not in main_text

    # rescore_unscored_suggestions must use ACCURACY_MODEL, not PRIMARY_MODEL
    m = re.search(r"async def rescore_unscored_suggestions.*?(?=\n@app\.|\Z)", main_text, re.DOTALL)
    assert m is not None
    assert "PRIMARY_MODEL" not in m.group(0)
    assert "ACCURACY_MODEL" in m.group(0)

    # integration_service.js defaults to gemini-4-neon
    js_text = (BACKEND_ROOT / "integration_service.js").read_text(encoding="utf-8")
    assert "'gemini-4-neon'" in js_text
    assert "GEMINI_ACCURACY_MODEL" in js_text


def test_p5_neon_thinking_level_survives_flash_rollback(monkeypatch):
    import main as app_main

    monkeypatch.setattr(app_main, "PRIMARY_MODEL", "gemini-3.8-flash")
    captured: List[httpx.Request] = []
    client = make_recording_client(
        captured,
        response_sequence=[
            (
                200,
                {
                    "candidates": [
                        {
                            "content": {
                                "role": "model",
                                "parts": [
                                    {
                                        "text": '{"estimated_value": "$35 - $50", "confidence": "MEDIUM", "basis": "Guide range"}'
                                    }
                                ],
                            }
                        }
                    ]
                },
            )
        ],
    )
    monkeypatch.setattr(app_main, "genai_client", client)
    monkeypatch.setattr(
        app_main,
        "_enforce_valuation_rate_cap",
        lambda _u: {"is_unlimited": True, "is_admin": True},
    )

    tc = TestClient(app_main.app)
    resp = tc.post(
        "/api/estimate_value_text",
        json={"year": "1921", "denomination": "Dollar", "mint_mark": "S"},
    )
    assert resp.status_code == 200
    assert len(captured) == 1
    assert_hydrogen_wire_request(
        captured[0],
        expected_model="gemini-4-neon",
        expect_thinking=True,
        allowed_levels=("LOW", "low"),
    )


# ── NO Max Mode & Location Negative Guards (Plan dffcf19a §1.1 & §1.3) ────────

def test_no_max_mode_and_location_negative_guards(monkeypatch):
    # Banned thinking levels MUST raise ValueError
    for bad_level in ("minimal", "min", "high", "xhigh", "max", "maximum", "ThinkingLevel.HIGH", "MAX"):
        with pytest.raises(ValueError, match="NO Max mode"):
            backend_config.gemini4_thinking_config("gemini-4-neon", bad_level)

    # Allowed levels succeed
    for ok_level in ("low", "medium"):
        cfg = backend_config.gemini4_thinking_config("gemini-4-neon", ok_level)
        assert cfg is not None

    # Max, Argon, and ungated Carbon models MUST raise ValueError
    monkeypatch.delenv("ALLOW_CARBON_EMERGENCY_FALLBACK", raising=False)
    for bad_model in ("gemini-4-max", "gemini-4-neon-max", "gemini_4_max", "gemini-4-" + "argon", "gemini-4-carbon"):
        with pytest.raises(ValueError):
            assert_not_max_model(bad_model)

    # Gated emergency Carbon escalation works ONLY when ALLOW_CARBON_EMERGENCY_FALLBACK=true
    monkeypatch.setenv("ALLOW_CARBON_EMERGENCY_FALLBACK", "true")
    assert assert_not_max_model("gemini-4-carbon") == "gemini-4-carbon"
    chain = backend_config.model_fallback_chain(["gemini-4-neon"])
    assert chain == ["gemini-4-neon", "gemini-4-hydrogen", "gemini-4-carbon"]

    # Vertex location us-central1 MUST raise ValueError
    with pytest.raises(ValueError, match="us-central1"):
        backend_config.assert_neon_location("us-central1")
    assert backend_config.assert_neon_location("global") == "global"


# ── Hard Per-Rung Timeout & Non-Blocking Executor Verification ────────────────

def test_hard_timeout_triggers_hydrogen_fallback(caplog):
    calls: List[str] = []

    class _SlowNeonModels:
        def generate_content(self, *, model, contents, config):
            calls.append(model)
            # Verify HttpOptions timeout (ms) was injected on GenerateContentConfig
            assert config is not None and config.http_options is not None
            assert config.http_options.timeout >= 1000
            if model == "gemini-4-neon":
                time.sleep(0.35)
            resp = MagicMock()
            resp.text = "ok after timeout"
            resp.usage_metadata = None
            return resp

    fake_client = MagicMock()
    fake_client.models = _SlowNeonModels()

    t0 = time.monotonic()
    with caplog.at_level(logging.WARNING):
        resp = backend_config.generate_with_fallback(
            fake_client,
            ["gemini-4-neon"],
            contents="ping",
            feature="chat",
            surface="chat",
            timeout_seconds=0.12,
            chain_deadline_seconds=2.0,
        )
    elapsed = time.monotonic() - t0
    assert elapsed < 1.0  # Non-blocking shutdown(wait=False) did NOT wait for the 0.35s sleep!
    assert calls == ["gemini-4-neon", "gemini-4-hydrogen"]
    assert resp.text == "ok after timeout"
    assert getattr(resp, "_numista_fallback_used", False) is True
    assert "event=GEMINI_MODEL_FALLBACK surface=chat primary_model=gemini-4-neon fallback_model=gemini-4-hydrogen error_code=TimeoutError" in caplog.text


# ── MR-T5a..e (D11): Coin ID, Valuation, Grading, Estate Fallback + Negative ──

def test_p5_fallback_coin_id_and_valuation_surfaces(monkeypatch, caplog):
    import main as app_main
    from PIL import Image

    # 1. Coin ID (`identify_coin_photo`) 503 on Neon -> Hydrogen fallback + notice
    buf = io.BytesIO()
    Image.new("RGB", (32, 32), color=(180, 180, 180)).save(buf, format="JPEG")
    jpg_bytes = buf.getvalue()

    id_captured: List[httpx.Request] = []
    id_client = make_recording_client(
        id_captured,
        response_sequence=[
            (503, {"error": {"code": 503, "message": "Service Unavailable"}}),
            (
                200,
                {
                    "candidates": [
                        {
                            "content": {
                                "role": "model",
                                "parts": [
                                    {
                                        "text": json.dumps(
                                            {
                                                "year": "1921",
                                                "country": "United States",
                                                "denomination": "Dollar",
                                                "program_series": "Morgan Silver Dollars",
                                                "mint_mark": "S",
                                                "grade": "AU-55",
                                                "metal_content": "90% Silver",
                                                "confidence": "HIGH",
                                                "obverse_image": "A",
                                            }
                                        )
                                    }
                                ],
                            }
                        }
                    ]
                },
            ),
            (
                200,
                {
                    "candidates": [
                        {
                            "content": {
                                "role": "model",
                                "parts": [
                                    {
                                        "text": json.dumps(
                                            {
                                                "refined_grade": "AU-55",
                                                "estimated_value_usd": "$35 - $45",
                                                "confidence": "HIGH",
                                            }
                                        )
                                    }
                                ],
                            }
                        }
                    ]
                },
            ),
        ],
    )
    monkeypatch.setattr(app_main, "genai_client", id_client)
    monkeypatch.setattr(app_main, "_extract_cert_with_budget", lambda *a, **kw: _async_dict({}))
    monkeypatch.setattr(
        app_main.fb_auth,
        "verify_id_token",
        lambda _tok: {"uid": "u_id_1", "email": "grokbot@numista.ai", "admin": False},
    )

    tc = TestClient(app_main.app)
    caplog.clear()
    with caplog.at_level(logging.WARNING):
        r_id = tc.post(
            "/api/identify_coin_photo",
            data={"user_email": "grokbot@numista.ai", "save_to_collection": "false"},
            files={"image_a": ("obv.jpg", io.BytesIO(jpg_bytes), "image/jpeg")},
            headers={"Authorization": "Bearer synthetic-token"},
        )
    assert r_id.status_code == 200
    body_id = r_id.json()
    assert body_id["model_fallback_used"] is True
    assert body_id["fallback_notice"] == MODEL_FALLBACK_USER_NOTICE
    for forbidden_word in ("neon", "hydrogen", "carbon", "argon", "gemini"):
        assert forbidden_word not in body_id["fallback_notice"].lower()
    assert "event=GEMINI_MODEL_FALLBACK surface=id primary_model=gemini-4-neon fallback_model=gemini-4-hydrogen error_code=503" in caplog.text

    # 2. Valuation (`/api/estimate_value_text`) 503 on Neon -> Hydrogen fallback + notice
    val_captured: List[httpx.Request] = []
    val_client = make_recording_client(
        val_captured,
        response_sequence=[
            (503, {"error": {"code": 503, "message": "Service Unavailable"}}),
            (
                200,
                {
                    "candidates": [
                        {
                            "content": {
                                "role": "model",
                                "parts": [
                                    {
                                        "text": '{"estimated_value": "$35 - $50", "confidence": "MEDIUM", "basis": "Guide range"}'
                                    }
                                ],
                            }
                        }
                    ]
                },
            ),
        ],
    )
    monkeypatch.setattr(app_main, "genai_client", val_client)
    monkeypatch.setattr(
        app_main,
        "_enforce_valuation_rate_cap",
        lambda _u: {"is_unlimited": True, "is_admin": True},
    )
    caplog.clear()
    with caplog.at_level(logging.WARNING):
        r_val = tc.post(
            "/api/estimate_value_text",
            json={"year": "1921", "denomination": "Dollar", "mint_mark": "S"},
        )
    assert r_val.status_code == 200
    body_val = r_val.json()
    assert body_val["model_fallback_used"] is True
    assert body_val["fallback_notice"] == MODEL_FALLBACK_USER_NOTICE
    assert len(val_captured) == 2
    assert_hydrogen_wire_request(val_captured[0], expected_model="gemini-4-neon")
    assert_hydrogen_wire_request(val_captured[1], expected_model="gemini-4-hydrogen")
    assert "event=GEMINI_MODEL_FALLBACK surface=valuation primary_model=gemini-4-neon fallback_model=gemini-4-hydrogen error_code=503" in caplog.text


async def _async_dict(d: Dict[str, Any]) -> Dict[str, Any]:
    return d


def test_p5_fallback_grading_and_estate_report_surfaces(monkeypatch, caplog):
    from numista_scraper import grading_advisor
    import estate_report_generator
    import estate_pdf_builder

    # 3. Grading Advisor (`grading_advisor.analyze_coin_grade`) — thinkingLevel MEDIUM
    gr_captured: List[httpx.Request] = []
    gr_client = make_recording_client(
        gr_captured,
        response_sequence=[
            (503, {"error": {"code": 503, "message": "Service Unavailable"}}),
            (
                200,
                {
                    "candidates": [
                        {
                            "content": {
                                "role": "model",
                                "parts": [
                                    {
                                        "text": json.dumps(
                                            {
                                                "suggested_grade_range": "AU-50 to AU-55",
                                                "wear_analysis": "Light friction on Liberty cheek.",
                                                "luster_rating": "75% cartwheel luster",
                                                "grading_tips": "Check eagle breast feathers.",
                                                "estimated_value_range": "$40 - $55",
                                                "disclaimer": "This automated evaluation is for inventory mapping and property accountability purposes, not an official tier-one certification.",
                                            }
                                        )
                                    }
                                ],
                            }
                        }
                    ]
                },
            ),
        ],
    )
    monkeypatch.setattr(grading_advisor, "client", gr_client)
    caplog.clear()
    with caplog.at_level(logging.WARNING):
        grade_res = grading_advisor.analyze_coin_grade(b"obv-bytes", b"rev-bytes")
    assert grade_res.model_fallback_used is True
    assert grade_res.fallback_notice == MODEL_FALLBACK_USER_NOTICE
    assert len(gr_captured) == 2
    assert_hydrogen_wire_request(gr_captured[0], expected_model="gemini-4-neon", allowed_levels=("MEDIUM", "medium"))
    assert_hydrogen_wire_request(gr_captured[1], expected_model="gemini-4-hydrogen", allowed_levels=("MEDIUM", "medium"))
    assert "event=GEMINI_MODEL_FALLBACK surface=grading primary_model=gemini-4-neon fallback_model=gemini-4-hydrogen error_code=503" in caplog.text

    # 4. Estate Report (`estate_report_generator.generate_ai_narrative` + PDF Executive Summary box)
    est_captured: List[httpx.Request] = []
    est_client = make_recording_client(
        est_captured,
        response_sequence=[
            (503, {"error": {"code": 503, "message": "Service Unavailable"}}),
            (
                200,
                {
                    "candidates": [
                        {
                            "content": {
                                "role": "model",
                                "parts": [
                                    {
                                        "text": json.dumps(
                                            {
                                                "executive_summary": "This living inventory documents 5 U.S. silver coins.",
                                                "valuation_narrative": "Values reflect market comparables.",
                                                "special_items_narrative": "Broad U.S. diversification.",
                                                "appraiser_guidance": "Consult a PCGS/NGC appraiser.",
                                                "jurisdiction_guidance": "New York estate rules apply.",
                                                "liquidation_playbook": "Never clean coins prior to sale.",
                                            }
                                        )
                                    }
                                ],
                            }
                        }
                    ]
                },
            ),
        ],
    )
    summary_stub = {
        "total_coins": 5,
        "total_fmv": 500.0,
        "total_melt_value": 200.0,
        "total_cost_basis": 300.0,
        "stepped_up_basis_benefit": 200.0,
        "total_coins_needing_appraisal": 0,
        "top_coins": [],
        "fmv_by_denomination": {"Dollar": {"count": 5, "total_fmv": 500.0}},
        "by_metal": {"Silver": {"count": 5, "total_fmv": 500.0, "melt": 200.0}},
        "grading_breakdown": {"Certified": 5},
    }
    state_stub = {
        "display_name": "New York",
        "estate_tax_exemption": 6940000,
        "has_cliff": True,
        "filing_deadline_months": 9,
        "inheritance_tax": False,
        "notes": "NY rules.",
    }
    caplog.clear()
    with caplog.at_level(logging.WARNING):
        narrative = estate_report_generator.generate_ai_narrative(
            est_client,
            "gemini-4-neon",
            summary_stub,
            state_stub,
            "living_inventory",
            {"owner_name": "Test Collector", "report_date": "2026-12-12"},
        )
    assert narrative["model_fallback_used"] is True
    assert narrative["fallback_notice"] == MODEL_FALLBACK_USER_NOTICE
    assert len(est_captured) == 2
    assert_hydrogen_wire_request(est_captured[0], expected_model="gemini-4-neon", allowed_levels=("MEDIUM", "medium"))
    assert_hydrogen_wire_request(est_captured[1], expected_model="gemini-4-hydrogen", allowed_levels=("MEDIUM", "medium"))
    assert "event=GEMINI_MODEL_FALLBACK surface=estate_report primary_model=gemini-4-neon fallback_model=gemini-4-hydrogen error_code=503" in caplog.text

    # Confirm Executive Summary flowables include the bordered plain-English fallback_notice box
    styles = estate_pdf_builder._styles()
    flowables = estate_pdf_builder._executive_summary(
        {
            "summary": summary_stub,
            "narrative": narrative,
            "report_request": {"owner_name": "Test Collector"},
            "state_rules": state_stub,
        },
        styles,
    )
    rendered_repr = " ".join(
        str(getattr(f, "_cellvalues", "")) + " " + repr(f) for f in flowables
    )
    assert "backup helper" in rendered_repr


def test_p5_fallback_never_bypasses_spend_stop_or_400(caplog):
    # (1) Spend cap exceeded -> 0 outbound calls and 0 GEMINI_MODEL_FALLBACK logs
    mem = MemorySpendBackend()
    mem.days[today_et()] = {"total_usd": 25.0}
    prev = use_backend(mem)
    try:
        cap_captured: List[httpx.Request] = []
        cap_client = make_recording_client(cap_captured)
        caplog.clear()
        with pytest.raises(GeminiSpendCapExceeded):
            backend_config.generate_with_fallback(
                cap_client,
                ["gemini-4-neon"],
                contents="ping",
                feature="chat",
                surface="chat",
            )
        assert len(cap_captured) == 0
        assert "GEMINI_MODEL_FALLBACK" not in caplog.text
    finally:
        use_backend(prev)

    # (2) HTTP 400 InvalidArgument -> fails fast after 1 call (Neon) with 0 Hydrogen fallback calls!
    bad_captured: List[httpx.Request] = []
    bad_client = make_recording_client(
        bad_captured,
        response_sequence=[
            (400, {"error": {"code": 400, "status": "INVALID_ARGUMENT", "message": "Bad payload"}}),
            (200, {"candidates": [{"content": {"role": "model", "parts": [{"text": "should never run"}]}}]}),
        ],
    )
    caplog.clear()
    with pytest.raises(Exception):
        backend_config.generate_with_fallback(
            bad_client,
            ["gemini-4-neon"],
            contents="bad",
            feature="chat",
            surface="chat",
        )
    assert len(bad_captured) == 1
    assert "GEMINI_MODEL_FALLBACK" not in caplog.text
