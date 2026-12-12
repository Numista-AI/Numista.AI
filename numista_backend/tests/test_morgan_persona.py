"""
Unit & wiring tests for Morgan's Smooth-Chill-Owl Concierge Persona
(`services/morgan_persona.py`, Plan dffcf19a §3.1–§3.2).
"""

from __future__ import annotations

import sys
from pathlib import Path
from unittest.mock import MagicMock

from fastapi.testclient import TestClient

BACKEND_ROOT = Path(__file__).resolve().parents[1]
if str(BACKEND_ROOT) not in sys.path:
    sys.path.insert(0, str(BACKEND_ROOT))

from config import MODEL_FALLBACK_USER_NOTICE  # noqa: E402
from services.gemini_spend_guard import (  # noqa: E402
    SPEND_STOP_DAILY_MESSAGE,
    SPEND_STOP_METER_UNAVAILABLE_MESSAGE,
    SPEND_STOP_MONTHLY_MESSAGE,
)
from services.morgan_persona import (  # noqa: E402
    MORGAN_EXAMPLE_LINES,
    MORGAN_SCENARIO_KEYS,
    build_morgan_system_prompt,
    get_brand_display_name,
    get_morgan_example_line,
    validate_morgan_copy,
)
from services.morgan_valuation_service import NEON_HYDROGEN_FALLBACK_DISCLOSURE  # noqa: E402


def test_smooth_chill_owl_system_prompt_enforces_voice_and_no_guess_rules(monkeypatch):
    monkeypatch.delenv("BRAND_DISPLAY_NAME", raising=False)
    prompt = build_morgan_system_prompt(collector_name="Bob")

    assert "You are Morgan, the concierge owl for Numista.AI." in prompt
    assert "Smooth, chill, warm, confident, and charming" in prompt
    assert "make your momma proud" in prompt
    assert "60 and older" in prompt
    assert "2-4 sentences" in prompt
    assert "NEVER guess a coin's value, grade, mint mark, or historical fact" in prompt
    assert "Rule E2" in prompt
    assert "Rule E1" in prompt
    assert '"NMM (P)"' in prompt
    assert "Collector you are assisting: Bob." in prompt

    # Dynamic Wave 3 brand override in 1 env var / constant
    monkeypatch.setenv("BRAND_DISPLAY_NAME", "AJ's Collections")
    assert get_brand_display_name() == "AJ's Collections"
    rebranded_prompt = build_morgan_system_prompt()
    assert "You are Morgan, the concierge owl for AJ's Collections." in rebranded_prompt
    assert "Numista.AI" not in rebranded_prompt


def test_all_ten_canonical_example_lines_present_and_clean():
    assert len(MORGAN_SCENARIO_KEYS) == 10
    assert tuple(MORGAN_EXAMPLE_LINES.keys()) == MORGAN_SCENARIO_KEYS

    for key in MORGAN_SCENARIO_KEYS:
        line = get_morgan_example_line(key)
        assert len(line) >= 80, f"Scenario {key} unexpectedly short"
        violations = validate_morgan_copy(line)
        assert violations == [], f"Scenario {key} had violations: {violations}"

    # Verify E2, E1, NMM (P), and "momma raised me better" anchors
    assert "1885 NMM (P) Morgan Silver Dollar" in MORGAN_EXAMPLE_LINES["raw_coin_condition_first"]
    assert "well-worn, light wear" in MORGAN_EXAMPLE_LINES["raw_coin_condition_first"]
    assert "rough retail range" in MORGAN_EXAMPLE_LINES["signed_out_rough_range"]
    assert "momma raised me better" in MORGAN_EXAMPLE_LINES["honest_uncertainty"]
    assert "NMM (P)" in MORGAN_EXAMPLE_LINES["cert_vam_search"]
    assert "10 coins free for life" in MORGAN_EXAMPLE_LINES["free_signup"]

    # Brand substitution helper works cleanly
    live_greeting = get_morgan_example_line("landing_greeting", brand_name="Numista.AI")
    assert "welcome to Numista.AI" in live_greeting


def test_collector_notices_have_zero_jargon_or_crude_terms():
    for collector_msg in (
        MODEL_FALLBACK_USER_NOTICE,
        NEON_HYDROGEN_FALLBACK_DISCLOSURE,
        SPEND_STOP_DAILY_MESSAGE,
        SPEND_STOP_MONTHLY_MESSAGE,
        SPEND_STOP_METER_UNAVAILABLE_MESSAGE,
    ):
        assert validate_morgan_copy(collector_msg) == []

    # Validator catches forbidden tech jargon (including 'model'/'models'), crude words, and robotic phrases
    assert any(
        v == "tech_jargon:model"
        for v in validate_morgan_copy(
            "Our primary coin-reading model was briefly busy, so I used a backup model."
        )
    )
    assert any(
        v.startswith("tech_jargon:")
        for v in validate_morgan_copy("The Gemini API returned invalid JSON from Firestore.")
    )
    assert any(
        v.startswith("crude_term:")
        for v in validate_morgan_copy("That coin looks like crap.")
    )
    assert any(
        v.startswith("robotic_phrase:")
        for v in validate_morgan_copy("As an AI language model, I cannot see coins.")
    )


def test_ai_routes_and_morgan_copilot_wire_smooth_chill_owl_persona(monkeypatch):
    import main
    from routes import ai_routes, morgan_routes

    seen_prompts = []

    def _fake_chat(system_prompt: str, user_query: str) -> str:
        seen_prompts.append(system_prompt)
        return "Glad you stopped by — let's check that coin together."

    monkeypatch.setattr(ai_routes, "call_chat_model_with_fallback", _fake_chat)
    tc = TestClient(main.app)
    r_chat = tc.post("/api/ai/chat", json={"query": "How do I organize my halves?"})
    assert r_chat.status_code == 200
    assert seen_prompts, "Expected /api/ai/chat to pass Smooth-Chill-Owl system prompt"
    assert "Smooth, chill, warm, confident" in seen_prompts[0]
    assert '"NMM (P)"' in seen_prompts[0]

    # Verify /api/morgan/copilot LLM path also injects Smooth-Chill-Owl persona
    copilot_contents = []
    fake_resp = MagicMock()
    fake_resp.text = '{"response": "Easy does it — tap Add Coins to get started.", "actions": []}'
    fake_resp.usage_metadata = MagicMock(
        prompt_token_count=20, candidates_token_count=12, thoughts_token_count=4
    )

    def _fake_gen(client, models, *, contents, **kwargs):
        copilot_contents.append(contents)
        return fake_resp

    monkeypatch.setattr(morgan_routes, "genai_client", MagicMock())
    monkeypatch.setattr(morgan_routes, "generate_with_fallback", _fake_gen)
    monkeypatch.setattr(morgan_routes, "_check_and_increment_rate_cap", lambda *a, **kw: None)
    monkeypatch.setattr(morgan_routes, "_record_copilot_telemetry", lambda *a, **kw: None)

    r_cop = tc.post(
        "/api/morgan/copilot",
        json={"query": "Can you tell me an interesting fact about the 1794 Flowing Hair dollar?"},
    )
    assert r_cop.status_code == 200
    prompt_sent = str(copilot_contents[0][0].text)
    assert "Smooth, chill, warm, confident" in prompt_sent
    assert "make your momma proud" in prompt_sent
