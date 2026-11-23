"""
Coin Nicknames System-Wide Plan v1.1 — Phase 1 Verification Suite.

Covers Plan v1.1 §1–§7, CoS 100 PASS notes, Gemini 98 PASS notes, SAG 98 PASS notes:
  - D4 shared canonical registry (`collector_search_aliases.json`) & generated client bundle
  - Legacy retirement (`COIN_NICKNAMES`, `NICKNAME_DICT`, `_community_cache` bypass removed)
  - Holds intact: `1799 $5` recode hold, `nac_aliases` untouched, `1795 $5 CAPBUST` unmutated
  - Phase 1 `Capped Bust Right` rename coupled in the same build + inclusion of all 18 master rows
  - Mandatory negative tests: `1807 Capped Bust $5` isolation & `TR $1` vs `TR NP quarter` isolation
  - Rule 3 multi-denomination clarifying choices computed programmatically from pinned master
  - Rule 4 official `title`/`name`/`series` ranking strictly above alias-only + `nac_code` dedup
  - Rule 5 zero-alias-display check + P10 All-Rows Display Scan
  - Rule 7 Morgan system context & assistant-vs-dollar disambiguation
  - P5 / P5a exact-request verification on `/api/epn/normalize-search` Gemini fallback
"""

from __future__ import annotations

import hashlib
import json
import os
import pathlib
import re
import sys
from unittest.mock import MagicMock, patch

import pytest

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
BACKEND_DIR = REPO_ROOT / "numista_backend"
MOBILE_DIR = REPO_ROOT / "numista_mobile"
TOOLS_CAT_DIR = REPO_ROOT / "tools" / "catalog"

if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))
if str(TOOLS_CAT_DIR) not in sys.path:
    sys.path.insert(0, str(TOOLS_CAT_DIR))

from catalog_models import CatalogItem  # noqa: E402
from catalog_service import filter_catalog, filter_catalog_with_meta  # noqa: E402
from services.denomination_normalizer import infer_denomination_from_program  # noqa: E402
from services.morgan_knowledge import get_morgan_system_knowledge_context  # noqa: E402
from services.search_alias_resolver import (  # noqa: E402
    HELD_1799_5D_NAC,
    assert_1799_5d_hold_intact,
    build_morgan_alias_context,
    check_1799_5d_hold,
    expand_series_safe,
    find_recoded_1799_5d_nacs_in_text,
    get_phase1_capped_bust_right_nacs,
    load_alias_registry,
    normalize_alias_query,
    resolve_alias_query,
    search_catalog_items,
    strip_search_aliases_for_display,
)

BACKEND_ALIASES_PATH = BACKEND_DIR / "data" / "collector_search_aliases.json"
CLIENT_ALIASES_PATH = MOBILE_DIR / "assets" / "catalog" / "collector_search_aliases.json"
CLIENT_DART_ALIASES_PATH = MOBILE_DIR / "lib" / "constants" / "generated_collector_aliases.dart"
PUBLIC_CATALOG_PATH = MOBILE_DIR / "assets" / "catalog" / "catalog_public_v1.json"
DEV_FIXTURE_PATH = BACKEND_DIR / "data" / "catalog_dev_fixture.json"
RECODED_1799_5D_NAC = "NAC1.CN.US.GD5.TURBANHEAD.1799.P.HERALDICEA.C"

_DEFAULT_MASTER_SNAPSHOT = pathlib.Path(
    os.environ.get(
        "MASTER_SNAPSHOT_PATH",
        r"C:\Users\ericd\.gemini\antigravity\brain\f7cc712a-f500-4179-bb0f-4bcfe35bac7d\scratch\MASTER_SNAPSHOT_d51e88d8.jsonl",
    )
)


def _load_master_rows() -> list[dict]:
    if _DEFAULT_MASTER_SNAPSHOT.exists():
        return [
            json.loads(line)
            for line in _DEFAULT_MASTER_SNAPSHOT.read_text(encoding="utf-8").splitlines()
            if line.strip()
        ]
    # Portable fallback if run without local snapshot file
    return json.loads(PUBLIC_CATALOG_PATH.read_text(encoding="utf-8"))


# ── 1. Shared Registry (D4), Legacy Retirement & Holds ───────────────────────


def test_shared_registry_schema_and_client_bundle_parity():
    assert BACKEND_ALIASES_PATH.exists()
    assert CLIENT_ALIASES_PATH.exists()

    backend_reg = json.loads(BACKEND_ALIASES_PATH.read_text(encoding="utf-8"))
    client_reg = json.loads(CLIENT_ALIASES_PATH.read_text(encoding="utf-8"))

    # Strict snake_case top-level and entry keys
    snake_re = re.compile(r"^[a-z][a-z0-9_]*$")
    for k in backend_reg.keys():
        assert snake_re.match(k), f"Non-snake_case top key: {k}"
    for entry in backend_reg["entries"]:
        for ek in entry.keys():
            assert snake_re.match(ek), f"Non-snake_case entry key: {ek}"

    # Parity between backend canonical file and generated client bundle
    assert client_reg["entries"] == backend_reg["entries"]
    assert client_reg["short_tokens_exact_only"] == backend_reg["short_tokens_exact_only"]
    assert client_reg["denomination_colloquials"] == backend_reg["denomination_colloquials"]
    assert client_reg["master_pin_sha256"] == backend_reg["master_pin_sha256"]

    # All 17 non-held Phase 1 Capped Bust Right NACs present in registry & client nac_search_aliases
    # (recoded 1799 $5 NAC1.CN.US.GD5.TURBANHEAD.1799.P.HERALDICEA.C is strictly excluded under D1 hold)
    p1_nacs = get_phase1_capped_bust_right_nacs()
    assert len(p1_nacs) == 17
    assert RECODED_1799_5D_NAC not in p1_nacs
    if client_reg.get("nac_search_aliases"):
        assert RECODED_1799_5D_NAC not in client_reg["nac_search_aliases"]
        for nac in p1_nacs:
            assert nac in client_reg["nac_search_aliases"], f"Missing Phase 1 NAC in client bundle: {nac}"


def test_legacy_dictionaries_retired_and_nac_aliases_untouched():
    main_py = (BACKEND_DIR / "main.py").read_text(encoding="utf-8")
    assert "COIN_NICKNAMES: dict[str, str] = {" not in main_py
    assert "NICKNAME_DICT = {" not in main_py
    assert "def _community_nicknames(" not in main_py
    assert "_community_cache: dict" not in main_py

    # Rule 6: nac_aliases code in catalog_routes.py remains untouched
    routes_py = (BACKEND_DIR / "routes" / "catalog_routes.py").read_text(encoding="utf-8")
    assert 'if it.get("nac_code") == nac_code or nac_code in (it.get("nac_aliases") or []):' in routes_py

    # CatalogItem supports search_aliases alongside untouched nac_aliases
    assert "search_aliases" in CatalogItem.model_fields
    assert "nac_aliases" in CatalogItem.model_fields

    # DenominationCanon.colloquialMap retired to generated constant
    canon_dart = (MOBILE_DIR / "lib" / "constants" / "denomination_canon.dart").read_text(encoding="utf-8")
    assert "static const Map<String, String> colloquialMap = kGeneratedDenominationColloquials;" in canon_dart


def test_holds_preserved_1799_and_1795_capbust():
    backend_reg = json.loads(BACKEND_ALIASES_PATH.read_text(encoding="utf-8"))
    client_reg = json.loads(CLIENT_ALIASES_PATH.read_text(encoding="utf-8"))

    # (a) Guard unit verification: MUST PASS when snapshot retains the held NAC intact and registry is clean
    compliant_snapshot = [
        {"nac_code": HELD_1799_5D_NAC, "year": 1799, "denomination": "$5 half eagle", "series": "Capped Bust Right"},
    ]
    assert_1799_5d_hold_intact(
        snapshot_rows=compliant_snapshot,
        registry_payloads=[("backend", backend_reg), ("client", client_reg)],
    )

    # (a1) Guard MUST FAIL if the held NAC is missing from a snapshot
    missing_held_snapshot = [
        {"nac_code": "NAC1.CN.US.GD5.TURBANHEAD.1798.P.HERALDICEA.F", "year": 1798, "denomination": "$5 half eagle"},
    ]
    with pytest.raises(AssertionError, match=r"SNAPSHOT_HOLD_VIOLATION.*DRAPEDBUST\.1799\.P\.BASE\.2.*missing"):
        assert_1799_5d_hold_intact(snapshot_rows=missing_held_snapshot)

    # (a2) Guard MUST FAIL if the held NAC was replaced by a recoded 1799 $5 code or carries a recode_note
    recoded_snapshot = [
        {"nac_code": RECODED_1799_5D_NAC, "year": 1799, "denomination": "$5 half eagle", "nac_aliases": [HELD_1799_5D_NAC]},
    ]
    with pytest.raises(AssertionError, match=r"SNAPSHOT_HOLD_VIOLATION.*TURBANHEAD\.1799\.P\.HERALDICEA\.C"):
        assert_1799_5d_hold_intact(snapshot_rows=recoded_snapshot)

    mutated_held_snapshot = [
        {"nac_code": HELD_1799_5D_NAC, "year": 1799, "recode_note": "Recoded in violation of hold"},
    ]
    with pytest.raises(AssertionError, match=r"SNAPSHOT_HOLD_VIOLATION.*recode_note"):
        assert_1799_5d_hold_intact(snapshot_rows=mutated_held_snapshot)

    # (b) Guard MUST FAIL if ANY 1799 $5 code other than the held NAC appears in any alias registry
    tainted_registry = {**backend_reg, "phase1_capped_bust_right_nacs": [*backend_reg["phase1_capped_bust_right_nacs"], RECODED_1799_5D_NAC]}
    with pytest.raises(AssertionError, match=r"REGISTRY_HOLD_VIOLATION.*TURBANHEAD\.1799\.P\.HERALDICEA\.C"):
        assert_1799_5d_hold_intact(registry_payloads=[("tainted_backend", tainted_registry)])

    # (c) Live built artifacts check: ZERO recoded 1799 $5 codes anywhere in backend/client registries, generated Dart, or public catalog
    assert_1799_5d_hold_intact(
        registry_payloads=[("backend", backend_reg), ("client", client_reg)],
    )
    assert find_recoded_1799_5d_nacs_in_text(BACKEND_ALIASES_PATH.read_text(encoding="utf-8")) == []
    assert find_recoded_1799_5d_nacs_in_text(CLIENT_ALIASES_PATH.read_text(encoding="utf-8")) == []
    assert find_recoded_1799_5d_nacs_in_text(CLIENT_DART_ALIASES_PATH.read_text(encoding="utf-8")) == []
    assert find_recoded_1799_5d_nacs_in_text(PUBLIC_CATALOG_PATH.read_text(encoding="utf-8")) == []

    # (d) Live pinned snapshot check: MASTER_SNAPSHOT_d51e88d8.jsonl is KNOWN to have recoded the 1799 $5 on
    # 22 Nov 2026 12:42 PM ET (recode_note citing Code Reviewer chat t163u); confirm the hold guard FAILS on d51e88d8
    # instead of falsely reporting the snapshot hold as intact.
    if _DEFAULT_MASTER_SNAPSHOT.exists():
        master_rows = _load_master_rows()
        violations = check_1799_5d_hold(
            snapshot_rows=master_rows,
            registry_payloads=[("backend", backend_reg), ("client", client_reg)],
        )
        # Registry itself has 0 violations; snapshot triggers the exact expected SNAPSHOT_HOLD_VIOLATION
        assert not any(v.startswith("REGISTRY_HOLD_VIOLATION") for v in violations), f"Registry violated hold: {violations}"
        assert any(
            v.startswith("SNAPSHOT_HOLD_VIOLATION")
            and HELD_1799_5D_NAC in v
            and RECODED_1799_5D_NAC in v
            for v in violations
        ), f"Hold guard failed to detect missing held NAC in MASTER_SNAPSHOT_d51e88d8.jsonl: {violations}"

    # (e) Two 1795 $5 CAPBUST rows must NOT be silently mutated
    pub_rows = json.loads(PUBLIC_CATALOG_PATH.read_text(encoding="utf-8"))
    by_nac = {r["nac_code"]: r for r in pub_rows}
    for cap1795 in ("NAC1.CN.US.5D.CAPBUST.1795.P.BASE.M", "NAC1.CN.US.5D.CAPBUST.1795.P.V2.4"):
        assert cap1795 in by_nac
        assert by_nac[cap1795]["series"] == "CAPBUST"
        assert not by_nac[cap1795].get("search_aliases")


# ── 2. Mandatory Negative Tests (Plan v1.1 §7.1) ─────────────────────────────


def test_negative_1807_capped_bust_left_5_isolated():
    rows = _load_master_rows()
    neg_nac = "NAC1.CN.US.GD5.CAPPEDBUST.1807.P.BASE.A"
    assert any(r.get("nac_code") == neg_nac for r in rows), "1807 Capped Bust $5 must exist in test dataset"

    for query in (
        "Turban Head",
        "turbin head",
        "turbanhead",
        "turban-head",
        "Capped Bust to Right",
        "Capped Bust Right",
        "$5 Turban Head",
    ):
        matched, _ = search_catalog_items(rows, query)
        matched_nacs = {r["nac_code"] for r in matched}
        assert neg_nac not in matched_nacs, f"1807 Capped Bust Left $5 leaked into query={query!r}"


def test_negative_theodore_roosevelt_dollar_vs_np_quarter():
    rows = _load_master_rows()

    for dollar_q in ("TR $1", "Theodore Roosevelt $1", "Theodore Roosevelt dollar"):
        items, res = search_catalog_items(rows, dollar_q)
        assert not res.ambiguous
        assert len(items) >= 1, f"Expected >=1 Dollar match for {dollar_q!r}"
        for it in items:
            nac = it["nac_code"]
            denom = str(it.get("denomination") or "").lower()
            assert ".1D." in nac or "dollar" in denom, f"Non-dollar leaked into {dollar_q!r}: {nac}"
            assert ".25C." not in nac and "quarter" not in denom and "national park" not in str(it.get("name") or "").lower()

    for quarter_q in ("TR NP quarter", "Theodore Roosevelt quarter", "Theodore Roosevelt National Park quarter"):
        items, res = search_catalog_items(rows, quarter_q)
        assert not res.ambiguous
        assert len(items) >= 1, f"Expected >=1 Quarter match for {quarter_q!r}"
        for it in items:
            nac = it["nac_code"]
            denom = str(it.get("denomination") or "").lower()
            assert ".25C." in nac or "quarter" in denom, f"Non-quarter leaked into {quarter_q!r}: {nac}"
            assert ".1D." not in nac and "presidential" not in str(it.get("series") or "").lower()


def test_short_token_exact_guard_blocks_false_positives():
    for non_alias in ("bike", "strike", "tramp", "commercial", "trading", "mermaid", "vampire"):
        res = resolve_alias_query(non_alias)
        assert not res.matched_entries, f"Short-token guard falsely matched {non_alias!r}"


# ── 3. Rule 3 & Master-Derived Positive Tests (Plan v1.1 §7.2) ───────────────


def test_rule3_ambiguous_queries_and_phase1_inclusion_from_master():
    if not _DEFAULT_MASTER_SNAPSHOT.exists():
        pytest.skip("Pinned MASTER_SNAPSHOT_d51e88d8.jsonl not present on this host")

    master = _load_master_rows()
    assert len(master) == 4602

    # Compute non-held Phase 1 Capped Bust Right sets programmatically from pinned master (never hard-typed).
    # Explicitly exclude the recoded 1799 $5 (NAC1.CN.US.GD5.TURBANHEAD.1799.P.HERALDICEA.C) per standing 1799 $5 hold (CoS D1).
    cbr_all = {
        r["nac_code"]
        for r in master
        if r.get("series") == "Capped Bust Right" and r["nac_code"] != RECODED_1799_5D_NAC
    }
    cbr_small_eagle = {
        r["nac_code"]
        for r in master
        if r.get("series") == "Capped Bust Right"
        and r["nac_code"] != RECODED_1799_5D_NAC
        and "Small Eagle" in (r.get("search_aliases") or [])
    }
    cbr_heraldic_eagle = {
        r["nac_code"]
        for r in master
        if r.get("series") == "Capped Bust Right"
        and r["nac_code"] != RECODED_1799_5D_NAC
        and "Heraldic Eagle" in (r.get("search_aliases") or [])
    }
    assert len(cbr_all) == 17  # 17 non-held rows (3 Small Eagle $5 + 9 non-held Heraldic $5 + 5 Heraldic $10)
    assert len(cbr_small_eagle) == 3
    assert len(cbr_heraldic_eagle) == 14

    # Programmatically compute official multi-denomination sets from master
    official_draped_bust = {
        r["nac_code"]
        for r in master
        if "draped bust" in normalize_alias_query(f"{r.get('title') or ''} {r.get('name') or ''} {r.get('series') or ''}")
        or "drapedbust" in normalize_alias_query(f"{r.get('title') or ''} {r.get('name') or ''} {r.get('series') or ''}").replace(" ", "")
    }
    official_barber = {
        r["nac_code"]
        for r in master
        if "barber" in normalize_alias_query(f"{r.get('title') or ''} {r.get('name') or ''} {r.get('series') or ''}")
    }
    official_seated = {
        r["nac_code"]
        for r in master
        if "seated" in normalize_alias_query(f"{r.get('title') or ''} {r.get('name') or ''} {r.get('series') or ''}")
    }

    # Ambiguous queries MUST return clarifying choices AND include EVERY official subtype + Phase 1 CBR rows
    cases = [
        ("Draped Bust", official_draped_bust | cbr_all, len(cbr_all)),
        ("Small Eagle", cbr_small_eagle, len(cbr_small_eagle)),
        ("Heraldic Eagle", cbr_heraldic_eagle, len(cbr_heraldic_eagle)),
        ("Barber", official_barber, 0),
        ("Seated", official_seated, 0),
        ("Turban Head", cbr_all, 0),
        ("Capped Bust to Right", cbr_all, 0),
    ]
    for q, must_include, min_exclusive_baseline in cases:
        items, res = search_catalog_items(master, q)
        nacs = {r["nac_code"] for r in items}
        assert res.ambiguous is True, f"{q!r} must return ambiguous=True (Rule 3)"
        assert len(res.clarification_choices) >= 2, f"{q!r} must provide clarification_choices"
        assert len(nacs) == len(items), f"{q!r} returned duplicate nac_codes (Rule 4)"
        assert must_include.issubset(nacs), f"{q!r} missing expected rows: {must_include - nacs}"
        if min_exclusive_baseline > 0:
            assert len(nacs) > min_exclusive_baseline, (
                f"{q!r} must include official non-Phase-1 subtypes (got {len(nacs)}, Phase 1 subset={min_exclusive_baseline})"
            )


def test_section5_collector_registry_queries_and_misspellings():
    unambiguous_cases = [
        ("Merc dime", "Dime", "Winged Liberty Head (Mercury)"),
        ("mercery dime", "Dime", "Winged Liberty Head (Mercury)"),
        ("Buffalo nickel", "Five Cents", "Buffalo (Indian Head)"),
        ("bufflo", "Five Cents", "Buffalo (Indian Head)"),
        ("Walker", "Half Dollar", "Walking Liberty"),
        ("walkng liberty", "Half Dollar", "Walking Liberty"),
        ("Franklin", "Half Dollar", "Franklin"),
        ("franklyn", "Half Dollar", "Franklin"),
        ("Ike", "Dollar", "Eisenhower"),
        ("isenhower", "Dollar", "Eisenhower"),
        ("SBA", "Dollar", "Susan B. Anthony"),
        ("susie b", "Dollar", "Susan B. Anthony"),
        ("Wheatie", "Cent", "Lincoln (Wheat Reverse)"),
        ("Steelie", "Cent", "Lincoln (1943 Zinc-Coated Steel)"),
        ("steely", "Cent", "Lincoln (1943 Zinc-Coated Steel)"),
        ("Trade dollar", "Dollar", "Trade Dollar"),
        ("Kennedy half", "Half Dollar", "Kennedy"),
        ("kenedy", "Half Dollar", "Kennedy"),
        ("war nickel", "Five Cents", "Jefferson (1942-1945 35% Silver)"),
        ("Morgan", "Dollar", "Morgan"),
        ("morgon", "Dollar", "Morgan"),
        ("Peace", "Dollar", "Peace"),
        ("peice dollar", "Dollar", "Peace"),
    ]
    for query, exp_denom, exp_series in unambiguous_cases:
        res = resolve_alias_query(query)
        assert not res.ambiguous, f"{query!r} should be unambiguous"
        assert res.canonical_denomination == exp_denom, f"{query!r}: got denom={res.canonical_denomination}"
        assert res.canonical_series == exp_series, f"{query!r}: got series={res.canonical_series}"

    # Ambiguous Rule 3 terms must never resolve to a single silent guess
    for amb in ("Liberty Head", "Draped Bust", "drapped bust", "Seated", "Barber", "barbour", "Small Eagle", "sm eagle", "Heraldic Eagle", "heraldic", "VAM", "DDO", "DDR", "TR"):
        res = resolve_alias_query(amb)
        assert res.ambiguous is True, f"{amb!r} must be ambiguous"
        assert len(res.clarification_choices) >= 1
        assert expand_series_safe(amb) == amb, f"expand_series_safe guessed on ambiguous {amb!r}"
        assert infer_denomination_from_program(amb) is None, f"infer_denomination_from_program guessed on {amb!r}"


def test_rule4_official_name_ranks_strictly_above_alias_only_and_deduplicates():
    synthetic = [
        {
            "nac_code": "NAC1.CN.US.GD5.TURBANHEAD.1797.P.HERALDICEA.J",
            "name": "1797 Capped Bust Right (heraldic eagle) $5 half eagle",
            "series": "Capped Bust Right",
            "denomination": "$5 half eagle",
            "search_aliases": ["Turban Head", "Draped Bust", "Capped Bust to Right", "Heraldic Eagle"],
        },
        {
            "nac_code": "NAC1.CN.US.1D.DRAPEDBUST.1798.P.BASE.X",
            "name": "1798 Draped Bust Dollar",
            "series": "Draped Bust",
            "denomination": "Dollar",
            "search_aliases": [],
        },
        # Duplicate nac_code to verify Rule 4 deduplication
        {
            "nac_code": "NAC1.CN.US.1D.DRAPEDBUST.1798.P.BASE.X",
            "name": "1798 Draped Bust Dollar",
            "series": "Draped Bust",
            "denomination": "Dollar",
            "search_aliases": [],
        },
    ]
    items, res = filter_catalog_with_meta(synthetic, q="Draped Bust")
    assert res.ambiguous is True
    assert len(items) == 2  # deduplicated by nac_code
    # Official Draped Bust match MUST rank strictly above alias-only Capped Bust Right row
    assert items[0]["nac_code"] == "NAC1.CN.US.1D.DRAPEDBUST.1798.P.BASE.X"
    assert items[1]["nac_code"] == "NAC1.CN.US.GD5.TURBANHEAD.1797.P.HERALDICEA.J"


def test_phase1_capped_bust_right_rename_in_public_catalog():
    pub = json.loads(PUBLIC_CATALOG_PATH.read_text(encoding="utf-8"))
    by_nac = {r["nac_code"]: r for r in pub}
    for nac in (
        "NAC1.CN.US.GD10.TURBANHEAD.1797.P.HERALDICEA.P",
        "NAC1.CN.US.GD5.TURBANHEAD.1797.P.HERALDICEA.J",
    ):
        row = by_nac[nac]
        assert row["series"] == "Capped Bust Right"
        assert "Capped Bust Right" in row["name"]
        assert "Turban Head" not in row["name"]
        assert "Turban Head" not in row["series"]
        assert "Turban Head" in (row.get("search_aliases") or [])

    # Searching public catalog for "Turban Head" finds both renamed rows & returns Rule 3 choices
    found, res = search_catalog_items(pub, "Turban Head")
    found_nacs = {r["nac_code"] for r in found}
    assert "NAC1.CN.US.GD10.TURBANHEAD.1797.P.HERALDICEA.P" in found_nacs
    assert "NAC1.CN.US.GD5.TURBANHEAD.1797.P.HERALDICEA.J" in found_nacs
    assert "NAC1.CN.US.GD5.CAPPEDBUST.1807.P.BASE.A" not in found_nacs
    assert res.ambiguous is True


# ── 4. Rule 7 Morgan Context & Disambiguation (Surface (b)) ──────────────────


def test_rule7_morgan_context_and_assistant_disambiguation():
    ctx_turban = build_morgan_alias_context("Tell me about a 1797 Turban Head")
    assert "Capped Bust Right" in ctx_turban
    assert "RULE 3" in ctx_turban
    assert "RULE 7" in ctx_turban

    ctx_merc = build_morgan_alias_context("What is a Merc dime worth?")
    assert "Winged Liberty Head (Mercury)" in ctx_merc
    assert "RULE 7" in ctx_merc

    # Morgan assistant vs Morgan Dollar disambiguation in chat
    ctx_assistant = build_morgan_alias_context("Hey Morgan, can you help me organize?")
    assert "AI assistant" in ctx_assistant and "Morgan Silver Dollar" in ctx_assistant

    ctx_dollar = build_morgan_alias_context("Tell me about an 1881-S Morgan dollar")
    assert "Resolved collector term" in ctx_dollar
    assert "AI assistant" not in ctx_dollar

    # Full get_morgan_system_knowledge_context runs cleanly without live RAG
    with patch("services.vector_rag_service.vector_rag_service.build_rag_prompt_context", return_value=""):
        full_ctx = get_morgan_system_knowledge_context("Barber")
    assert "RULE 3" in full_ctx
    assert "Dime (10c)" in full_ctx


# ── 5. P5 / P5a Exact-Request Verification on /api/epn/normalize-search ──────


def test_epn_normalize_search_shared_resolver_and_p5_gemini_fallback():
    import asyncio
    import main as backend_main

    # 1. Ambiguous 'Barber' MUST NOT guess 'Barber Quarter' and MUST NOT invoke Gemini
    with patch.object(backend_main.genai_client.models, "generate_content") as mock_gen:
        out_barber = asyncio.run(
            backend_main.api_normalize_epn_search(backend_main.EpnNormalizeRequest(query="Barber"))
        )
        assert mock_gen.call_count == 0
        assert out_barber["ambiguous"] is True
        assert out_barber["source"] == "ambiguous_clarification"
        assert out_barber["normalized_query"] == "Barber"
        assert "Barber Quarter" != out_barber["normalized_query"]
        assert len(out_barber["clarification_choices"]) == 3
        assert out_barber["ephemeral_only"] is True

    # 2. Unambiguous 'Wheatie' resolves via shared_registry without Gemini
    with patch.object(backend_main.genai_client.models, "generate_content") as mock_gen:
        out_wheat = asyncio.run(
            backend_main.api_normalize_epn_search(backend_main.EpnNormalizeRequest(query="1943 Wheatie"))
        )
        assert mock_gen.call_count == 0
        assert out_wheat["ambiguous"] is False
        assert out_wheat["source"] == "shared_registry"
        assert "Lincoln (Wheat Reverse)" in out_wheat["normalized_query"]
        assert out_wheat["ephemeral_only"] is True

    # 3. P5 / P5a: Exercise real handler path for unrecognized long-tail query -> exact Gemini call assertion
    fake_resp = MagicMock()
    fake_resp.text = "1936 Oregon Trail Memorial Half Dollar"
    with patch.object(backend_main.genai_client.models, "generate_content", return_value=fake_resp) as mock_gen:
        out_ai = asyncio.run(
            backend_main.api_normalize_epn_search(
                backend_main.EpnNormalizeRequest(query="1936 Oregon Trail wagon coin")
            )
        )
        assert mock_gen.call_count == 1
        call_kwargs = mock_gen.call_args.kwargs
        assert call_kwargs["model"] == backend_main.GEMINI_FLASH_MODEL
        assert "ephemeral eBay search link" in call_kwargs["contents"]
        assert "do NOT guess one series" in call_kwargs["contents"]
        assert "1936 Oregon Trail wagon coin" in call_kwargs["contents"]
        assert out_ai["source"] == "ai"
        assert out_ai["normalized_query"] == "1936 Oregon Trail Memorial Half Dollar"
        assert out_ai["ephemeral_only"] is True


# ── 6. Rule 5 Zero-Alias-Display & P10 All-Rows Display Scan (§7.4) ──────────


def test_rule5_zero_alias_display_and_p10_all_rows_scan():
    # 1. strip_search_aliases_for_display strips search_aliases cleanly
    sample = {"nac_code": "X", "name": "1797 Capped Bust Right", "search_aliases": ["Turban Head"]}
    stripped = strip_search_aliases_for_display(sample)
    assert "search_aliases" not in stripped
    assert "Turban Head" not in json.dumps(stripped)

    # 2. Static SEO / meta generators NEVER reference search_aliases
    for rel_path in (
        MOBILE_DIR / "lib" / "screens" / "catalog" / "web_meta_web.dart",
        MOBILE_DIR / "tool" / "generate_catalog_html.dart",
        MOBILE_DIR / "lib" / "widgets" / "catalog" / "dual_sided_catalog_card.dart",
        MOBILE_DIR / "lib" / "widgets" / "catalog" / "catalog_inspector_panel.dart",
    ):
        if rel_path.exists():
            txt = rel_path.read_text(encoding="utf-8")
            assert "search_aliases" not in txt and "searchAliases" not in txt, (
                f"Rule 5 violation: {rel_path.name} references search_aliases in display/SEO layer!"
            )

    # 3. P10 All-Rows Display Scan on catalog_public_v1.json (3,202 rows) + PII gate
    import pii_gate_validator as pii

    pub_text = PUBLIC_CATALOG_PATH.read_text(encoding="utf-8")
    assert len(pii.scan_text_for_leaks(pub_text)) == 0

    pub_rows = json.loads(pub_text)
    assert len(pub_rows) == 3202
    bad_display_tokens = ("null", "none", "nan", "true", "false")
    # Two pre-existing Nov-3 rows in 89af1bf3 have legacy series='None' (out-of-scope baseline; not mutated by Phase 1)
    preexisting_none_series_nacs = {
        "NAC1.CN.US.5C.NONE.1990.XX.BASE.F",
        "NAC1.CN.US.25C.NONE.2021.D.GENERALGEO.X",
    }
    for idx, row in enumerate(pub_rows):
        nac = row.get("nac_code")
        # Display fields must never contain raw booleans, literal null/None/NaN, or NAC1 IDs
        for field in ("name", "series", "denomination"):
            val = row.get(field)
            if val is None:
                continue
            assert not isinstance(val, bool), f"Row {idx} {field} is raw bool"
            s = str(val).strip()
            if field == "series" and nac in preexisting_none_series_nacs and s == "None":
                continue
            assert s.lower() not in bad_display_tokens, f"Row {idx} ({nac}) {field}={s!r} failed P10"
            assert "NAC1." not in s, f"Row {idx} ({nac}) {field} leaks NAC1 ID: {s!r}"
        # For any row with search_aliases, verify Phase 1 nickname 'Turban Head' does not appear in official display name/series
        if row.get("search_aliases"):
            for alias in row["search_aliases"]:
                if alias == "Turban Head":
                    assert "turban head" not in str(row.get("name") or "").lower()
                    assert "turban head" not in str(row.get("series") or "").lower()
