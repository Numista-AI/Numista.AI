from datetime import datetime, timezone
import os
import sys

sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), "..")))

from services import sba_vetcert_config as svc


def test_coin_query_never_receives_sba_prompt_block():
    block = svc.build_morgan_w8_prompt_block(
        "Tell me about a 1921 Morgan dollar",
        params_override=svc.DEFAULT_PARAMS,
    )
    assert block == ""


def test_company_origin_query_when_active_injects_verbatim_w8_and_w5():
    now = datetime(2026, 12, 8, 12, 0, tzinfo=timezone.utc)
    block = svc.build_morgan_w8_prompt_block(
        "Who makes Numista.Ai?",
        now_utc=now,
        params_override=svc.DEFAULT_PARAMS,
    )
    assert svc.W2_VO in block
    assert svc.W5_NON_ENDORSEMENT in block
    assert "NEVER include SBA icons" in block
    assert "SGroup, LLC" not in block


def test_company_origin_query_when_flag_off_has_zero_sba_claim_and_guardrail():
    off_params = dict(svc.DEFAULT_PARAMS, sba_vetcert_display_enabled=False)
    block = svc.build_morgan_w8_prompt_block(
        "Who runs Numista.Ai?",
        params_override=off_params,
    )
    assert svc.W2_VO not in block
    assert "Do NOT state any SBA certification" in block


def test_company_origin_query_when_lapsed_or_past_sunset_has_zero_sba_claim():
    lapsed_params = dict(svc.DEFAULT_PARAMS, sba_vetcert_lapsed=True)
    block_lapsed = svc.build_morgan_w8_prompt_block(
        "Who owns Numista.Ai?",
        params_override=lapsed_params,
    )
    assert svc.W2_VO not in block_lapsed
    assert "Do NOT state any SBA certification" in block_lapsed

    past = datetime(2029, 12, 6, 0, 0, tzinfo=timezone.utc)
    block_past = svc.build_morgan_w8_prompt_block(
        "Who runs Numista.Ai?",
        now_utc=past,
        params_override=svc.DEFAULT_PARAMS,
    )
    assert svc.W2_VO not in block_past
    assert "Do NOT state any SBA certification" in block_past


def test_endpoints_wire_sba_vetcert_helper():
    root = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
    main_src = open(os.path.join(root, "main.py"), "r", encoding="utf-8").read()
    morgan_src = open(
        os.path.join(root, "routes", "morgan_routes.py"), "r", encoding="utf-8"
    ).read()
    assert "build_morgan_w8_prompt_block" in main_src
    assert "build_morgan_w8_prompt_block" in morgan_src
