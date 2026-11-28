from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MAIN_PY = ROOT / "numista_backend" / "main.py"
US_MINT_SVC = ROOT / "numista_backend" / "services" / "us_mint_catalog_service.py"
ADD_COINS_HTML = ROOT / "numista_mobile" / "web" / "add_coins.html"


def test_ai6_26rg_official_catalog_entry():
    src = US_MINT_SVC.read_text(encoding="utf-8")
    assert '"26RG":' in src
    assert "2026 Semiquincentennial (250th Anniversary) 10-Coin Proof Set" in src
    assert "26rg_b.webp" in src


def test_ai7_personal_notes_preserved_and_unmapped_metadata_separated():
    src = MAIN_PY.read_text(encoding="utf-8")
    assert '"personal notes": "Personal Notes"' in src
    assert 'doc["import_source_metadata"] = " | ".join(unmapped_notes)' in src
    html = ADD_COINS_HTML.read_text(encoding="utf-8")
    assert "renderCsvPreview" in html
    assert "CSV Preview" in html


def test_aig_group_photo_prompt_includes_strike_type_and_privy_mark():
    src = MAIN_PY.read_text(encoding="utf-8")
    assert '"strike_type": "Business Strike"' in src
    assert '"privy_mark": ""' in src
    assert '"program_series": "Kennedy Half Dollars"' in src
    assert '"theme_subject": "John F. Kennedy"' in src
