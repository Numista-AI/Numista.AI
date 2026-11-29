"""
Unit tests for preventive ATB / ASE / Quarter-fallback classification guards:
1. normalize_denomination("Walking Liberty Silver Eagle") -> "Dollar"
2. normalize_denomination("Native American Dollar Ely Samuel Parker") & Presidential Dollar checks
3. normalize_denomination("1943 Walking Liberty Half Dollar") -> "Half Dollar"
4. normalize_denomination("American Gold Eagle $50") != "Dollar" (Gemini edge case)
5. resolve_coin_catalog_metadata(year="2021", denomination="", program_series="American Silver Eagle") -> "Dollar"
6. resolve_coin_catalog_metadata(year="2021", denomination="", program_series="") preserves "" (Gemini edge case)
7. fix_generic_quarter_metadata.is_quarter_denomination & --live opt-in flag guard
"""

import os
import subprocess
import sys
import pytest

BACKEND_DIR = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
if BACKEND_DIR not in sys.path:
    sys.path.insert(0, BACKEND_DIR)

from main import normalize_denomination
from services.mint_nomenclature_service import resolve_coin_catalog_metadata
from _scripts.fix_generic_quarter_metadata import is_quarter_denomination


def test_normalize_denomination_walking_liberty_silver_eagle_is_dollar():
    assert normalize_denomination("Walking Liberty Silver Eagle") == "Dollar"
    assert normalize_denomination("American Eagle 1 oz Silver") == "Dollar"
    assert normalize_denomination("2021 ASE") == "Dollar"


def test_normalize_denomination_parker_and_presidential_dollars_not_quarters():
    assert normalize_denomination("Native American Dollar Ely Samuel Parker") == "Dollar"
    assert normalize_denomination("George Washington Presidential Dollar") == "Dollar"
    assert normalize_denomination("Abraham Lincoln Presidential Dollar") == "Dollar"
    assert normalize_denomination("Thomas Jefferson Presidential Dollar") == "Dollar"
    assert normalize_denomination("Franklin D. Roosevelt Presidential Dollar") == "Dollar"
    assert normalize_denomination("National Park Quarter") == "Quarter Dollar"


def test_normalize_denomination_walking_liberty_half_dollar():
    assert normalize_denomination("1943 Walking Liberty Half Dollar") == "Half Dollar"
    assert normalize_denomination("Walking Liberty") == "Half Dollar"


def test_normalize_denomination_gold_platinum_palladium_eagles_not_dollar():
    assert normalize_denomination("American Gold Eagle $50") != "Dollar"
    assert normalize_denomination("American Platinum Eagle $100") != "Dollar"
    assert normalize_denomination("American Palladium Eagle $25") != "Dollar"


def test_resolve_coin_catalog_metadata_infers_ase_dollar_never_quarter():
    res = resolve_coin_catalog_metadata(
        year="2021",
        denomination="",
        program_series="American Silver Eagle",
    )
    assert res["denomination"] == "Dollar"

    res_explicit = resolve_coin_catalog_metadata(
        year="2021",
        denomination="Silver Eagle",
        program_series="American Silver Eagle",
    )
    assert res_explicit["denomination"] == "Dollar"


def test_resolve_coin_catalog_metadata_blank_denom_and_series_preserves_empty():
    res = resolve_coin_catalog_metadata(
        year="2021",
        denomination="",
        program_series="",
    )
    assert res["denomination"] in ("", "Unmapped")
    assert res["denomination"] != "Quarter Dollar"


def test_fix_generic_quarter_metadata_guard_and_live_flag_lock():
    assert is_quarter_denomination("Quarter Dollar") is True
    assert is_quarter_denomination("Quarter") is True
    assert is_quarter_denomination("Dollar") is False
    assert is_quarter_denomination("Dime") is False
    assert is_quarter_denomination("American Silver Eagle Dollar") is False
    assert is_quarter_denomination("Quarter Eagle") is False
    assert is_quarter_denomination("") is False

    script_path = os.path.join(BACKEND_DIR, "_scripts", "fix_generic_quarter_metadata.py")
    proc = subprocess.run(
        [sys.executable, script_path, "--live"],
        capture_output=True,
        text=True,
        check=False,
    )
    assert proc.returncode != 0
    assert "--allow-legacy-quarter-repair" in (proc.stderr + proc.stdout)
