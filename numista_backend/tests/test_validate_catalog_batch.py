"""
Comprehensive unit tests for numista_backend/scripts/validate_catalog_batch.py
covering TRK-002 PLAN.md v4.3 §2a, §2b, §3, §4 W4, §6, §7 and CR_INPUT §C3/§D/§E.
"""

from __future__ import annotations

import csv
import json
import sys
from pathlib import Path
from typing import Any, Dict, List

import pytest

BACKEND_DIR = Path(__file__).resolve().parent.parent
SCRIPTS_DIR = BACKEND_DIR / "scripts"
sys.path.insert(0, str(BACKEND_DIR))
sys.path.insert(0, str(SCRIPTS_DIR))

import catalog_nac1  # noqa: E402
import validate_catalog_batch as vcb  # noqa: E402


# =============================================================================
# Fixtures & Helpers
# =============================================================================


def write_jsonl(path: Path, rows: List[Any]) -> Path:
    lines = [json.dumps(r) if not isinstance(r, str) else r for r in rows]
    path.write_text("\n".join(lines) + "\n", encoding="utf-8", newline="\n")
    return path


def make_valid_coin(**overrides: Any) -> Dict[str, Any]:
    row: Dict[str, Any] = {
        "nac_code": "NAC1.CN.US.1D.MORGAN.1881.S.BASE.E",
        "class": "coin",
        "denomination": "1 Dollar",
        "series": "Morgan Dollar",
        "year": 1881,
        "year_display": "1881",
        "mint": "S",
        "display_name": "1881-S Morgan Silver Dollar",
        "subtitle": "San Francisco Mint · Liberty Head / Eagle",
        "mintage": {
            "official": 12760000,
            "display": "12,760,000",
            "source_url": "https://www.usmint.gov/learn/coin-and-medal-programs/morgan-dollar",
        },
        "sources": [
            {
                "url": "https://www.usmint.gov/learn/coin-and-medal-programs/morgan-dollar",
                "label": "United States Mint Morgan Dollar Program",
                "tier": "A",
            }
        ],
        "primary_image": {
            "url": "https://ids.si.edu/ids/deliveryService?id=NMAH-AC012345",
            "license": "CC0",
            "credit": "Smithsonian Institution, National Numismatic Collection",
            "side": "reverse",
            "unique_side": True,
        },
        "secondary_image": {
            "url": "https://ids.si.edu/ids/deliveryService?id=NMAH-AC012346",
            "license": "CC0",
            "credit": "Smithsonian Institution, National Numismatic Collection",
            "side": "obverse",
            "unique_side": True,
        },
        "record_status": "PREVIEW_DRAFT",
    }
    row.update(overrides)
    return row


def make_valid_banknote(**overrides: Any) -> Dict[str, Any]:
    row: Dict[str, Any] = {
        "nac_code": "NAC1.BN.US.FRN1.FED.2017A.BEP.BASE.6",
        "class": "banknote",
        "denomination": "$1",
        "series": "Series 2017A Federal Reserve Note",
        "year": "2017A",
        "display_name": "Series 2017A $1 Federal Reserve Note",
        "sources": [
            {
                "url": "https://www.bep.gov/currency/circulating-currency/1-note",
                "label": "Bureau of Engraving and Printing $1 Note",
                "tier": "A",
            }
        ],
        "primary_image": {
            "url": "https://www.bep.gov/sites/default/files/2021-01/1-dollar-front.png",
            "license": "US government work",
            "credit": "Bureau of Engraving and Printing",
            "side": "obverse",
            "unique_side": True,
        },
    }
    row.update(overrides)
    return row


def make_valid_medal(**overrides: Any) -> Dict[str, Any]:
    row: Dict[str, Any] = {
        "nac_code": "NAC1.MD.US.PRES.PRES.1923.P.COOL.W",
        "class": "medal",
        "series": "Presidential Medals",
        "year": 1923,
        "display_name": "1923 Calvin Coolidge Presidential Bronze Medal",
        "sources": [
            {
                "url": "https://www.usmint.gov/coins/coin-medal-programs/medals/presidential",
                "label": "United States Mint Presidential Medals",
                "tier": "A",
            }
        ],
        "primary_image": {
            "url": "https://www.usmint.gov/wordpress/wp-content/uploads/coolidge-obv.jpg",
            "license": "USMINT",
            "source_url": "https://www.usmint.gov/calvin-coolidge-bronze-medal",
            "credit": "Image: United States Mint — https://www.usmint.gov/calvin-coolidge-bronze-medal",
            "side": "obverse",
            "unique_side": True,
        },
    }
    row.update(overrides)
    return row


def finding_codes(report: Dict[str, Any]) -> List[str]:
    return [f["code"] for f in report["findings"]]


# =============================================================================
# 1. NAC1 Check-Character Parity & Validation
# =============================================================================


CANONICAL_VECTORS = [
    ("NAC1.CN.CO.1C.FUGIO.1787.XX.BASE", "K"),
    ("NAC1.CN.US.G5.LIBCAP.1838.DD.BASE", "3"),
    ("NAC1.CN.US.1D.MORGAN.1881.S.BASE", "E"),
    ("NAC1.CN.US.1D.MORGAN.1921.P.BASE", "4"),
    ("NAC1.CN.US.5C.BUFFALO.1937.D.3LEG", "3"),
    ("NAC1.CN.US.25C.AWQ.2022.P.MAYA", "Z"),
    ("NAC1.CN.US.1D.ASE.2024.W.PRF", "S"),
    ("NAC1.BN.US.FRN1.FED.2017A.BEP.BASE", "6"),
    ("NAC1.BN.US.TN1000.TREAS.1890.BEP.WM", "C"),
    ("NAC1.MD.US.PRES.PRES.1923.P.COOL", "W"),
    ("NAC1.CN.PF.1P.PHL1P.1903.S.BASE", "3"),
    ("NAC1.CN.FS.1D.SPAN8R.1798.MO.BASE", "P"),
    ("NAC1.MD.US.PRV.CWT.1863.XX.BASE", "H"),
    ("NAC1.TK.US.PRV.CWT.1863.XX.BASE", "T"),
    ("NAC1.CN.CO.1C.CT.1787.XX.DRAPED", "V"),
    ("NAC1.BN.US.SC5.SILV.1899.BEP.BASE", "A"),
]


@pytest.mark.parametrize("payload,chk", CANONICAL_VECTORS)
def test_nac1_exact_parity_with_backend_module(payload: str, chk: str):
    code = f"{payload}.{chk}"
    assert vcb.compute_nac1_chk(payload) == catalog_nac1.compute_nac1_chk(payload) == chk
    ok, err, parsed = vcb.validate_nac1(code)
    assert ok is True
    assert err is None
    assert parsed is not None
    assert catalog_nac1.validate_nac1(code) is True


def test_nac1_wrong_check_character_and_excluded_crockford(tmp_path: Path):
    bad_chk = make_valid_coin(nac_code="NAC1.CN.US.1D.MORGAN.1881.S.BASE.F")
    p = write_jsonl(tmp_path / "bad_chk.jsonl", [bad_chk])
    rep = vcb.validate_catalog(p, mode="batch")
    assert rep["verdict"] == "FAIL"
    assert "INVALID_NAC1" in finding_codes(rep)
    assert any("expected 'E'" in f["message"] for f in rep["findings"])

    for excluded in ("I", "L", "O", "U"):
        ok, _, _ = vcb.validate_nac1(f"NAC1.CN.US.1D.MORGAN.1881.S.BASE.{excluded}")
        assert ok is False


def test_nac1_class_mismatch_and_invalid_alias(tmp_path: Path):
    row = make_valid_coin(
        **{
            "class": "banknote",
            "nac_aliases": ["NAC1.CN.US.1D.MORGAN.1881.S.BASE.Z"],
        }
    )
    p = write_jsonl(tmp_path / "mismatch.jsonl", [row])
    rep = vcb.validate_catalog(p, mode="batch")
    assert rep["verdict"] == "FAIL"
    codes = finding_codes(rep)
    assert "NAC1_CLASS_MISMATCH" in codes
    assert "INVALID_NAC1_ALIAS" in codes


# =============================================================================
# 2. Schema & Structural (Required Fields, snake_case, Forbidden Price Keys, Batch Cap)
# =============================================================================


def test_valid_batch_all_three_classes_pass(tmp_path: Path):
    p = write_jsonl(
        tmp_path / "valid_all_classes.jsonl",
        [make_valid_coin(), make_valid_banknote(), make_valid_medal()],
    )
    rep = vcb.validate_catalog(p, mode="batch")
    assert rep["verdict"] == "PASS_OFFLINE_ONLY", rep["findings"]
    assert rep["ready_list_eligible"] is False
    assert rep["p10_display_scan"]["verdict"] == "PASS"
    assert rep["summary"]["error_count"] == 0
    assert rep["input_file"]["class_counts"] == {"banknote": 1, "coin": 1, "medal": 1}


def test_missing_required_fields_per_class(tmp_path: Path):
    coin_no_mint = make_valid_coin()
    del coin_no_mint["mint"]

    note_no_denom = make_valid_banknote()
    del note_no_denom["denomination"]

    medal_no_series = make_valid_medal()
    del medal_no_series["series"]

    p = write_jsonl(tmp_path / "missing_fields.jsonl", [coin_no_mint, note_no_denom, medal_no_series])
    rep = vcb.validate_catalog(p, mode="batch")
    assert rep["verdict"] == "FAIL"
    missing = [f for f in rep["findings"] if f["code"] == "MISSING_REQUIRED_FIELD"]
    assert len(missing) == 3
    assert {f["field"] for f in missing} == {"mint", "denomination", "series"}


def test_non_snake_case_keys_recursive_and_forbidden_price_fields(tmp_path: Path):
    row = make_valid_coin(
        camelCaseField="oops",
        greysheet_price=125.00,
        nested_meta={"BadKey": "x", "kebab-key": "y"},
    )
    p = write_jsonl(tmp_path / "bad_keys.jsonl", [row])
    rep = vcb.validate_catalog(p, mode="batch")
    assert rep["verdict"] == "FAIL"
    codes = finding_codes(rep)
    assert codes.count("NON_SNAKE_CASE_KEY") == 3
    assert "FORBIDDEN_PRICE_FIELD" in codes


def test_malformed_jsonl_and_batch_size_limit(tmp_path: Path):
    p = write_jsonl(tmp_path / "malformed.jsonl", [make_valid_coin(), "{not-json", "[1, 2, 3]"])
    rep = vcb.validate_catalog(p, mode="batch")
    assert rep["verdict"] == "FAIL"
    codes = finding_codes(rep)
    assert "INVALID_JSONL_LINE" in codes
    assert "JSONL_LINE_NOT_OBJECT" in codes

    # Batch max rows guard (PLAN.md §3 step 1)
    p2 = write_jsonl(tmp_path / "oversize.jsonl", [make_valid_coin(), make_valid_banknote(), make_valid_medal()])
    rep2 = vcb.validate_catalog(p2, mode="batch", max_batch_rows=2)
    assert rep2["verdict"] == "FAIL"
    assert "BATCH_EXCEEDS_MAX_ROWS" in finding_codes(rep2)


# =============================================================================
# 3. Duplicate Detection (Intra-Batch & Cross-Master)
# =============================================================================


def test_duplicate_detection_intra_batch_and_master(tmp_path: Path):
    coin1 = make_valid_coin()
    coin2 = make_valid_coin(display_name="1881-S Morgan Silver Dollar Second Copy")
    p_dup = write_jsonl(tmp_path / "dup_batch.jsonl", [coin1, coin2])
    rep = vcb.validate_catalog(p_dup, mode="batch")
    assert rep["verdict"] == "FAIL"
    assert "DUPLICATE_NAC_CODE_IN_FILE" in finding_codes(rep)

    # Cross-master duplicate in new-row batch vs allowed target in patch batch
    master_path = write_jsonl(tmp_path / "master.jsonl", [make_valid_coin()])
    batch_path = write_jsonl(tmp_path / "new_collision.jsonl", [make_valid_coin()])

    rep_new = vcb.validate_catalog(batch_path, mode="batch", batch_type="new", master_path=master_path)
    assert rep_new["verdict"] == "FAIL"
    assert "DUPLICATE_NAC_CODE_IN_MASTER" in finding_codes(rep_new)

    rep_patch_ok = vcb.validate_catalog(batch_path, mode="batch", batch_type="patch", master_path=master_path)
    assert rep_patch_ok["verdict"] == "PASS_OFFLINE_ONLY"
    assert rep_patch_ok["ready_list_eligible"] is False

    patch_missing = write_jsonl(tmp_path / "patch_missing.jsonl", [make_valid_medal()])
    rep_patch_bad = vcb.validate_catalog(patch_missing, mode="batch", batch_type="patch", master_path=master_path)
    assert rep_patch_bad["verdict"] == "FAIL"
    assert "PATCH_TARGET_NOT_IN_MASTER" in finding_codes(rep_patch_bad)


# =============================================================================
# 4. Primary Source, Banned Sources, Secrets, Smithsonian Mintage Ban
# =============================================================================


@pytest.mark.parametrize(
    "bad_source",
    [
        {"url": "https://www." + "grey" + "sheet.com/synthetic-test", "label": "Synthetic Guide"},
        {"url": "https://www.usmint.gov/test", "label": "Red Book 2026 Yeoman"},
        {"url": "https://www." + "cdn" + "exchange.com/synthetic-test", "label": "CDN Publishing"},
        {"url": "https://www.usmint.gov/test", "label": "CDN Coin Dealer Newsletter"},
        {"url": "https://www.usmint.gov/test", "label": "Synthetic " + "GS" + "ID 00000"},
    ],
)
def test_banned_public_sources_rejected(tmp_path: Path, bad_source: Dict[str, str]):
    row = make_valid_coin(sources=[bad_source])
    p = write_jsonl(tmp_path / "banned_src.jsonl", [row])
    rep = vcb.validate_catalog(p, mode="batch")
    assert rep["verdict"] == "FAIL"
    assert any(
        c in finding_codes(rep)
        for c in ("BANNED_PUBLIC_SOURCE", "BANNED_GREYSHEET_URL", "BANNED_GSID_REFERENCE")
    )


def test_collector_reference_only_and_missing_url_rejected(tmp_path: Path):
    row_pcgs = make_valid_coin(
        sources=[{"url": "https://www.pcgs.com/coinfacts/coin/1881-s-1/7130", "label": "PCGS CoinFacts"}]
    )
    p1 = write_jsonl(tmp_path / "pcgs.jsonl", [row_pcgs])
    rep1 = vcb.validate_catalog(p1, mode="batch")
    assert rep1["verdict"] == "FAIL"
    assert "NO_TIER_A_OR_B_PRIMARY_SOURCE" in finding_codes(rep1)

    row_no_url = make_valid_coin(sources=[{"label": "Text-only citation with no link"}])
    p2 = write_jsonl(tmp_path / "no_url.jsonl", [row_no_url])
    rep2 = vcb.validate_catalog(p2, mode="batch")
    assert rep2["verdict"] == "FAIL"
    assert "MISSING_PRIMARY_SOURCE_URL" in finding_codes(rep2)


def test_secrets_and_smithsonian_mintage_rejected(tmp_path: Path):
    row_secret = make_valid_coin(
        sources=[
            {
                "url": "https://api.si.edu/openaccess/api/v1.0/content/123?api_key=SUPERSECRET12345",
                "label": "Smithsonian Open Access",
                "tier": "A",
            }
        ]
    )
    p1 = write_jsonl(tmp_path / "secret.jsonl", [row_secret])
    rep1 = vcb.validate_catalog(p1, mode="batch")
    assert rep1["verdict"] == "FAIL"
    assert "SECRET_OR_TOKEN_DETECTED" in finding_codes(rep1)

    row_si_mintage = make_valid_coin(
        mintage={
            "official": 12760000,
            "display": "12,760,000",
            "source_url": "https://americanhistory.si.edu/collections/nmah_12345",
        }
    )
    p2 = write_jsonl(tmp_path / "si_mintage.jsonl", [row_si_mintage])
    rep2 = vcb.validate_catalog(p2, mode="batch")
    assert rep2["verdict"] == "FAIL"
    assert "SMITHSONIAN_MINTAGE_FORBIDDEN" in finding_codes(rep2)


# =============================================================================
# 5. Image Licence Whitelist, Unique-Side / Both-Sides, and AI Rules
# =============================================================================


@pytest.mark.parametrize(
    "img_obj",
    [
        {"url": "https://upload.wikimedia.org/a.jpg", "license": "Public domain", "side": "obverse", "unique_side": True},
        {"url": "https://ids.si.edu/a.jpg", "license": "CC0", "side": "obverse", "unique_side": True},
        {"url": "https://ikmk.smb.museum/a.jpg", "license": "PDM", "side": "obverse", "unique_side": True},
        {"url": "https://example.org/a.jpg", "license": "NoC-US", "side": "obverse", "unique_side": True},
        {"url": "https://www.bep.gov/a.png", "license": "US government work", "side": "obverse", "unique_side": True},
        {
            "url": "https://www.usmint.gov/img/a.jpg",
            "license": "USMINT",
            "source_url": "https://www.usmint.gov/product/123",
            "credit": "Image: United States Mint",
            "side": "obverse",
            "unique_side": True,
        },
        {
            "url": "https://storage.googleapis.com/numista-stage/owner_photo_01.jpg",
            "license": "OWNER_ERIC_SEAMAN",
            "credit": "Photo: Numista.Ai",
            "side": "obverse",
            "unique_side": True,
        },
        {
            "url": "https://upload.wikimedia.org/ccby.jpg",
            "license": "CC BY-SA 4.0",
            "credit": "Jane Numismatist (CC BY-SA 4.0)",
            "source_url": "https://commons.wikimedia.org/wiki/File:Example.jpg",
            "side": "obverse",
            "unique_side": True,
        },
        {
            "url": "https://numismatics.org/collection/1944.100.1.jpg",
            "license": "ANS",
            "whitelist_license": "CC0",
            "credit": "American Numismatic Society",
            "side": "obverse",
            "unique_side": True,
        },
    ],
)
def test_image_licence_whitelist_valid_cases(tmp_path: Path, img_obj: Dict[str, Any]):
    row = make_valid_coin(primary_image=img_obj, secondary_image=None)
    p = write_jsonl(tmp_path / "img_ok.jsonl", [row])
    rep = vcb.validate_catalog(p, mode="batch")
    assert rep["verdict"] == "PASS_OFFLINE_ONLY", rep["findings"]
    assert rep["summary"]["error_count"] == 0


@pytest.mark.parametrize(
    "img_obj,expected_code",
    [
        (
            {"url": "https://storage.googleapis.com/bucket/u.jpg", "license": "UNKNOWN"},
            "IMAGE_LICENSE_NOT_WHITELISTED",
        ),
        (
            {"url": "https://gallica.bnf.fr/iiif/ark:/12148/btv1b12345.jpg", "license": "BNF_GALLICA_NONCOMMERCIAL"},
            "IMAGE_LICENSE_NOT_WHITELISTED",
        ),
        (
            {"url": "https://upload.wikimedia.org/nc.jpg", "license": "CC BY-NC-SA 4.0", "credit": "A", "source_url": "https://commons.wikimedia.org/x"},
            "IMAGE_LICENSE_NOT_WHITELISTED",
        ),
        (
            {"url": "https://storage.googleapis.com/bucket/unmatched.jpg", "license": "USMINT"},
            "USMINT_LICENSE_UNMATCHED",
        ),
        (
            {
                "url": "https://www.usmint.gov/img/a.jpg",
                "license": "USMINT",
                "source_url": "https://www.usmint.gov/p",
                "credit": "Photo courtesy of United States Mint",
            },
            "USMINT_FORBIDDEN_COURTESY_CREDIT",
        ),
        (
            {
                "url": "https://storage.googleapis.com/bucket/users/aunt/gcs_usmint_official_1.jpg",
                "license": "OWNER_ERIC_SEAMAN",
                "credit": "Photo: Numista.Ai",
            },
            "OWNER_LICENSE_ON_APP_STOCK_COPY",
        ),
        (
            {
                "url": "https://storage.googleapis.com/bucket/owner1.jpg",
                "license": "OWNER_ERIC_SEAMAN",
                "credit": "Photo by collector@example.com",
            },
            "IMAGE_CREDIT_CONTAINS_PII",
        ),
        (
            {"url": "https://upload.wikimedia.org/ccby.jpg", "license": "CC BY 4.0"},
            "CC_BY_MISSING_ATTRIBUTION",
        ),
        (
            {"url": "https://numismatics.org/collection/1.jpg", "license": "ANS"},
            "MUSEUM_MISSING_WHITELIST_LICENSE",
        ),
    ],
)
def test_image_licence_whitelist_rejected_cases(tmp_path: Path, img_obj: Dict[str, Any], expected_code: str):
    row = make_valid_coin(primary_image=img_obj, secondary_image=None)
    p = write_jsonl(tmp_path / "img_bad.jsonl", [row])
    rep = vcb.validate_catalog(p, mode="batch")
    assert rep["verdict"] == "FAIL"
    assert expected_code in finding_codes(rep)


def test_ai_image_label_and_never_primary_when_real_exists(tmp_path: Path):
    # Valid AI render with exact label (restricted reference in image_candidates is allowed)
    ai_ok = make_valid_coin(
        primary_image={
            "url": "https://storage.googleapis.com/numista-stage/ai_morgan_1881s.png",
            "is_ai": True,
            "ai_label": "AI-generated image of the coin in pristine condition",
            "side": "obverse",
            "unique_side": True,
        },
        secondary_image=None,
        image_candidates=[
            {
                "url": "https://gallica.bnf.fr/ref.jpg",
                "license": "BNF_GALLICA_NONCOMMERCIAL",
                "reference_only": True,
            }
        ],
    )
    p_ok = write_jsonl(tmp_path / "ai_ok.jsonl", [ai_ok])
    rep_ok = vcb.validate_catalog(p_ok, mode="batch")
    assert rep_ok["verdict"] == "PASS_OFFLINE_ONLY", rep_ok["findings"]
    assert rep_ok["summary"]["error_count"] == 0

    # Missing exact AI label -> FAIL
    ai_bad_label = make_valid_coin(
        primary_image={
            "url": "https://storage.googleapis.com/numista-stage/ai_morgan.png",
            "is_ai": True,
            "ai_label": "AI render of coin",
        },
        secondary_image=None,
    )
    p_bad_label = write_jsonl(tmp_path / "ai_bad_label.jsonl", [ai_bad_label])
    rep_bad_label = vcb.validate_catalog(p_bad_label, mode="batch")
    assert rep_bad_label["verdict"] == "FAIL"
    assert "AI_IMAGE_MISSING_EXACT_LABEL" in finding_codes(rep_bad_label)

    # AI primary when a valid real photo exists -> FAIL
    ai_over_real = make_valid_coin(
        primary_image={
            "url": "https://storage.googleapis.com/numista-stage/ai_morgan.png",
            "is_ai": True,
            "ai_label": "AI-generated image of the coin in pristine condition",
        },
        secondary_image={
            "url": "https://ids.si.edu/ids/deliveryService?id=REAL_PHOTO",
            "license": "CC0",
        },
    )
    p_over_real = write_jsonl(tmp_path / "ai_over_real.jsonl", [ai_over_real])
    rep_over_real = vcb.validate_catalog(p_over_real, mode="batch")
    assert rep_over_real["verdict"] == "FAIL"
    assert "AI_PRIMARY_WHEN_REAL_PHOTO_EXISTS" in finding_codes(rep_over_real)


def test_unique_side_and_both_sides_rules_emit_muse_exceptions(tmp_path: Path):
    r1 = make_valid_coin(
        primary_image={
            "url": "https://ids.si.edu/shared_obv.jpg",
            "license": "CC0",
            "side": "shared_series",
            "unique_side": False,
        },
        secondary_image=None,
        year_and_mint_opposite_sides=True,
    )
    r2 = make_valid_banknote(
        primary_image={"url": "https://www.bep.gov/same.png", "license": "US government work"},
        secondary_image={"url": "https://www.bep.gov/same.png", "license": "US government work"},
    )
    p = write_jsonl(tmp_path / "side_rules.jsonl", [r1, r2])
    rep = vcb.validate_catalog(p, mode="batch")
    assert rep["verdict"] == "FAIL"
    codes = finding_codes(rep)
    assert "IMAGE_SIDE_RULE_VIOLATION" in codes
    assert "IMAGE_SHARED_SERIES_PRIMARY" in codes
    assert "BOTH_SIDES_REQUIRED" in codes
    assert "DUPLICATE_OBVERSE_REVERSE_URL" in codes
    assert rep["muse_exception_count"] >= 4
    assert all(e["exception_type"] == "IMAGE_SIDE_RULE" for e in rep["muse_exceptions"])


# =============================================================================
# 6. Rule P10 All-Rows Display Scan (All 4 Checks + False-Positive Exclusions)
# =============================================================================


def test_p10_raw_booleans_in_display(tmp_path: Path):
    r_bool_type = make_valid_coin(mint_display=True)
    r_bool_str = make_valid_banknote(subtitle="Star Note: false")
    r_bool_prose = make_valid_medal(description="Certified: False; struck in bronze.")
    # Clean prose containing English word "true" should NOT false-positive
    r_clean_prose = make_valid_coin(
        nac_code="NAC1.CN.US.1D.MORGAN.1921.P.BASE.4",
        year=1921,
        mint="P",
        display_name="1921 Morgan Silver Dollar",
        description="A true landmark of American coinage struck at Philadelphia.",
    )
    p = write_jsonl(tmp_path / "p10_bool.jsonl", [r_bool_type, r_bool_str, r_bool_prose, r_clean_prose])
    rep = vcb.validate_catalog(p, mode="batch")
    assert rep["verdict"] == "FAIL"
    assert rep["ready_list_eligible"] is False
    assert rep["p10_display_scan"]["verdict"] == "FAIL"
    assert rep["p10_display_scan"]["counts"]["raw_boolean_in_display"] == 3


def test_p10_internal_ids_in_display_labels(tmp_path: Path):
    r_nac = make_valid_coin(display_name="1881-S Morgan (NAC1.CN.US.1D.MORGAN.1881.S.BASE.E)")
    r_uuid = make_valid_banknote(subtitle="Item 550e8400-e29b-41d4-a716-446655440000")
    r_ref = make_valid_medal(series_display="ref_coin_type_presidential")
    r_doc = make_valid_coin(
        nac_code="NAC1.CN.US.1D.MORGAN.1921.P.BASE.4",
        year=1921,
        mint="P",
        display_name="1921 Morgan Dollar doc_id_99",
    )
    r_snake = make_valid_coin(
        nac_code="NAC1.CN.US.5C.BUFFALO.1937.D.3LEG.3",
        year=1937,
        mint="D",
        display_name="1937-D buffalo_nickel",
    )
    p = write_jsonl(tmp_path / "p10_ids.jsonl", [r_nac, r_uuid, r_ref, r_doc, r_snake])
    rep = vcb.validate_catalog(p, mode="batch")
    assert rep["verdict"] == "FAIL"
    assert rep["p10_display_scan"]["counts"]["internal_id_in_label"] == 5


def test_p10_missing_or_literal_null_none_nan(tmp_path: Path):
    r_missing = make_valid_coin(display_name="")
    r_null = make_valid_banknote(subtitle="Series null")
    r_none = make_valid_medal(mintage_display="None")
    r_nan = make_valid_coin(
        nac_code="NAC1.CN.US.1D.MORGAN.1921.P.BASE.4",
        year=1921,
        mint="P",
        display_name="1921 Morgan Dollar",
        mintage_display="Weight: NaN g",
    )
    p = write_jsonl(tmp_path / "p10_null.jsonl", [r_missing, r_null, r_none, r_nan])
    rep = vcb.validate_catalog(p, mode="batch")
    assert rep["verdict"] == "FAIL"
    assert rep["p10_display_scan"]["counts"]["missing_or_null_display"] == 4


def test_p10_numbers_missing_commas_and_exclusions(tmp_path: Path):
    # Should flag unformatted counts: 12760000, 1500, 2500, and raw integer display 400000
    r_bad_1 = make_valid_coin(mintage={"official": 12760000, "display": "Mintage: 12760000"})
    r_bad_2 = make_valid_banknote(mintage_display="1500 sheets printed")
    r_bad_3 = make_valid_medal(mintage_display="2500 struck")
    r_bad_4 = make_valid_coin(
        nac_code="NAC1.CN.US.1D.MORGAN.1921.P.BASE.4",
        year=1921,
        mint="P",
        display_name="1921 Morgan Silver Dollar",
        mintage_display=400000,
    )
    p_bad = write_jsonl(tmp_path / "p10_nums_bad.jsonl", [r_bad_1, r_bad_2, r_bad_3, r_bad_4])
    rep_bad = vcb.validate_catalog(p_bad, mode="batch")
    assert rep_bad["verdict"] == "FAIL"
    assert rep_bad["p10_display_scan"]["counts"]["number_missing_commas"] == 4

    # Should EXCLUDE 4-digit years 1600-2099, dates, denominations, decimals, catalog refs, and comma numbers
    r_clean = make_valid_banknote(
        nac_code="NAC1.BN.US.TN1000.TREAS.1890.BEP.WM.C",
        year=1890,
        display_name="1890 $1000 Treasury Note (Watermelon)",
        subtitle="Authorized 1890-07-14 · Series 1890–1891 · 1000 Dollars · Fr-1220 · W-6640 · 0.9999",
        description="Verified 11/23/2026. Total issued: 12,760,000 notes; $5000 and $10000 denominations compared.",
        mintage_display="1,500 known; 1600 to 2099 span",
    )
    p_clean = write_jsonl(tmp_path / "p10_nums_clean.jsonl", [r_clean])
    rep_clean = vcb.validate_catalog(p_clean, mode="batch")
    assert rep_clean["p10_display_scan"]["verdict"] == "PASS", rep_clean["findings"]
    assert rep_clean["p10_display_scan"]["counts"]["number_missing_commas"] == 0


def test_p10_catches_real_boolean_leak_and_zero_false_positives_on_dev_fixture(tmp_path: Path):
    fixture_path = BACKEND_DIR / "data" / "catalog_dev_fixture.json"
    if not fixture_path.exists():
        pytest.skip("catalog_dev_fixture.json not present")
    items = json.loads(fixture_path.read_text(encoding="utf-8"))
    jsonl_path = write_jsonl(tmp_path / "fixture.jsonl", items)
    rep = vcb.validate_catalog(jsonl_path, mode="master")
    p10_findings = [f for f in rep["findings"] if f["category"] == "P10_DISPLAY"]
    # The fixture contains one genuine raw boolean leak ("mint_mark_on_coin=false" in facility_note);
    # all other rows must produce zero false positives.
    assert len(p10_findings) == 1
    assert p10_findings[0]["code"] == "P10_RAW_BOOLEAN_IN_DISPLAY"
    assert p10_findings[0]["field"] == "facility_note"
    assert "mint_mark_on_coin=false" in (p10_findings[0]["sample_value"] or "")


# =============================================================================
# 7. Mocked Network Checks (HTTP 200, image/* MIME, Quoted-Line Matching)
# =============================================================================


def test_network_checks_image_http_200_mime_and_head_fallback(tmp_path: Path):
    responses = {
        ("https://ids.si.edu/ok.jpg", "HEAD"): vcb.HttpResult(
            url="https://ids.si.edu/ok.jpg", status=200, content_type="image/jpeg", body_text=""
        ),
        ("https://ids.si.edu/fallback.png", "HEAD"): vcb.HttpResult(
            url="https://ids.si.edu/fallback.png", status=405, content_type="", body_text="", error="HTTP 405"
        ),
        ("https://ids.si.edu/fallback.png", "GET"): vcb.HttpResult(
            url="https://ids.si.edu/fallback.png", status=206, content_type="image/png", body_text=""
        ),
        ("https://ids.si.edu/notfound.jpg", "HEAD"): vcb.HttpResult(
            url="https://ids.si.edu/notfound.jpg", status=404, content_type="text/html", body_text="", error="HTTP 404"
        ),
        ("https://ids.si.edu/html_page.jpg", "HEAD"): vcb.HttpResult(
            url="https://ids.si.edu/html_page.jpg", status=200, content_type="text/html", body_text=""
        ),
    }

    def fake_transport(url: str, method: str) -> vcb.HttpResult:
        return responses[(url, method)]

    client = vcb.SafeHttpClient(transport=fake_transport)

    # Passing row (200 image/jpeg + 405->206 image/png)
    ok_row = make_valid_coin(
        primary_image={"url": "https://ids.si.edu/ok.jpg", "license": "CC0", "unique_side": True},
        secondary_image={"url": "https://ids.si.edu/fallback.png", "license": "CC0", "unique_side": True},
    )
    p_ok = write_jsonl(tmp_path / "net_ok.jsonl", [ok_row])
    rep_ok = vcb.validate_catalog(p_ok, mode="batch", check_network=True, http_client=client)
    assert rep_ok["verdict"] == "PASS", rep_ok["findings"]
    assert rep_ok["ready_list_eligible"] is True
    assert rep_ok["muse_exception_count"] == 0

    # Failing rows (404 + text/html MIME)
    bad_row = make_valid_coin(
        primary_image={"url": "https://ids.si.edu/notfound.jpg", "license": "CC0", "unique_side": True},
        secondary_image={"url": "https://ids.si.edu/html_page.jpg", "license": "CC0", "unique_side": True},
    )
    p_bad = write_jsonl(tmp_path / "net_bad.jsonl", [bad_row])
    rep_bad = vcb.validate_catalog(p_bad, mode="batch", check_network=True, http_client=client)
    assert rep_bad["verdict"] == "FAIL"
    codes = finding_codes(rep_bad)
    assert "IMAGE_HTTP_NOT_200" in codes
    assert "IMAGE_NON_IMAGE_MIME" in codes
    assert rep_bad["muse_exception_count"] == 2
    assert all(e["exception_type"] == "IMAGE_HTTP_ERROR" for e in rep_bad["muse_exceptions"])


def test_sources_csv_and_inline_quoted_line_matching_with_muse_exceptions(tmp_path: Path):
    mint_url = "https://www.usmint.gov/learn/coin-and-medal-programs/morgan-dollar"
    bep_url = "https://www.bep.gov/currency/circulating-currency/1-note"

    def fake_transport(url: str, method: str) -> vcb.HttpResult:
        if url.endswith(".jpg") or url.endswith(".png") or "deliveryService" in url:
            return vcb.HttpResult(url=url, status=200, content_type="image/jpeg", body_text="")
        if url == mint_url:
            return vcb.HttpResult(
                url=url,
                status=200,
                content_type="text/html",
                body_text="<html><body><h1>Morgan Dollar</h1><p>Struck from 1878 &ndash; 1904 and again in 1921.</p></body></html>",
            )
        if url == bep_url:
            return vcb.HttpResult(url=url, status=500, content_type="text/html", body_text="", error="HTTP 500")
        return vcb.HttpResult(url=url, status=404, content_type="text/html", body_text="", error="HTTP 404")

    client = vcb.SafeHttpClient(transport=fake_transport)

    batch_path = write_jsonl(tmp_path / "batch.jsonl", [make_valid_coin(), make_valid_banknote()])
    csv_path = tmp_path / "AG_SOURCES_A_BATCH1_20261123.csv"
    with csv_path.open("w", encoding="utf-8", newline="") as f:
        w = csv.writer(f)
        w.writerow(["candidate", "fact", "value", "primary_source_url", "quoted_line", "tier"])
        # Match (tests HTML entity &ndash; -> '-' and whitespace normalization)
        w.writerow(["1881-S Morgan Silver Dollar", "series_years", "1878-1904, 1921", mint_url, "Struck from 1878 - 1904 and again in 1921.", "A"])
        # Mismatch -> Muse exception
        w.writerow(["1881-S Morgan Silver Dollar", "mintage", "999", mint_url, "This exact sentence does not appear on the page.", "A"])
        # HTTP 500 -> Muse exception
        w.writerow(["Series 2017A $1 Federal Reserve Note", "series", "2017A", bep_url, "Series 2017A", "A"])

    rep = vcb.validate_catalog(
        batch_path,
        mode="batch",
        sources_csv_path=csv_path,
        check_network=True,
        http_client=client,
    )
    assert rep["verdict"] == "FAIL"
    assert rep["sources_csv_stats"]["csv_rows_checked"] == 3
    assert rep["sources_csv_stats"]["network_quotes_checked"] == 3
    assert rep["sources_csv_stats"]["network_quotes_matched"] == 1
    assert rep["sources_csv_stats"]["network_quotes_failed"] == 2
    exc_types = {e["exception_type"] for e in rep["muse_exceptions"]}
    assert "QUOTED_LINE_MISMATCH" in exc_types
    assert "SOURCE_HTTP_ERROR" in exc_types


# =============================================================================
# 8. Master Mode, C3 Varieties/Errors Recount, CR_WRITTEN Block & CLI E2E
# =============================================================================


def test_master_mode_c3_counts_and_cli_lf_outputs(tmp_path: Path):
    err_cat_nac = catalog_nac1.build_nac1("NAC1.CN.US.ERR.CLIPPED.XXXX.XX.BASE")
    err_cat_row = {
        "nac_code": err_cat_nac,
        "class": "coin",
        "catalog_section": "mint_error_categories",
        "display_name": "Clipped Planchet Mint Error Category",
        "series": "Mint Errors",
        "year": "XXXX",
        "denomination": "Various",
        "mint": "XX",
        "sources": [],
    }
    var_row = make_valid_coin(
        display_name="1881-S Morgan Silver Dollar Overdate",
        varieties=[
            {"name": "1881/0 Overdate", "status": "PRIMARY_SOURCED", "visibility": "public", "held_from_live": False},
            {"name": "VAM-1001 Internal", "status": "SAG_PROPOSED", "visibility": "internal", "held_from_live": True},
            "Proof strikings footnote",
        ],
    )
    master_path = write_jsonl(tmp_path / "entries_master_test.jsonl", [err_cat_row, var_row, make_valid_medal()])
    leads_path = write_jsonl(
        tmp_path / "ERROR_LEADS_PUBLIC_20261117.jsonl",
        [
            {"nac_code": err_cat_nac, "display_name": "Clipped Planchet Mint Error Category"},
            {"display_name": "1955 Lincoln Cent Doubled Die Obverse"},
        ],
    )

    json_out = tmp_path / "report.json"
    md_out = tmp_path / "report.md"
    muse_out = tmp_path / "muse.json"

    rc = vcb.main(
        [
            str(master_path),
            "--mode",
            "master",
            "--offline",
            "--error-leads",
            str(leads_path),
            "--date",
            "20261123",
            "--json-out",
            str(json_out),
            "--md-out",
            str(md_out),
            "--muse-exceptions-out",
            str(muse_out),
        ]
    )
    assert rc == 0

    # Verify pure LF (0 CR, no BOM) on all written outputs
    for out_p in (json_out, md_out, muse_out):
        raw = out_p.read_bytes()
        assert b"\r" not in raw
        assert not raw.startswith(b"\xef\xbb\xbf")

    rep = json.loads(json_out.read_text(encoding="utf-8"))
    assert rep["verdict"] == "PASS_OFFLINE_ONLY"
    assert rep["ready_list_eligible"] is False
    assert rep["p10_display_scan"]["verdict"] == "PASS"
    c3 = rep["c3_varieties_and_errors"]
    assert c3["generic_category_rows"] == 1
    assert c3["generic_err_nac_rows"] == 1
    assert c3["rows_with_nonempty_varieties"] == 1
    assert c3["variety_subentries_total"] == 3
    assert c3["variety_subentries_objects"] == 2
    assert c3["variety_subentries_strings"] == 1
    assert c3["variety_held_from_live"] == 1
    assert c3["named_error_or_variety_rows"] == 2
    assert c3["error_leads_rematch"]["represented_in_master"] == 1
    assert c3["error_leads_rematch"]["remaining_leads"] == 1

    md_text = md_out.read_text(encoding="utf-8")
    assert "CR_WRITTEN_20261123" in md_text
    assert "C3 Varieties & Errors Recount" in md_text
    assert "P10 Display Check (100% of Rows)" in md_text


def test_cli_exit_codes_fail_and_missing_file(tmp_path: Path):
    bad_p = write_jsonl(tmp_path / "fail.jsonl", [make_valid_coin(mintage_display="12760000")])
    assert vcb.main([str(bad_p), "--mode", "batch", "--offline"]) == 1
    assert vcb.main([str(tmp_path / "does_not_exist.jsonl")]) == 2


# =============================================================================
# 9. Code Reviewer Fix-Batch Regression Tests (M1-M3 + m1-m5, m8, m9)
# =============================================================================


@pytest.mark.parametrize(
    "field_patch",
    [
        {"history": "Mintage was 400000 pieces; value null; flag=false"},
        {"series": "Mintage was 400000 pieces; value null; flag=false"},
        {"era": "Mintage was 400000 pieces; value null; flag=false"},
        {"designer": "Mintage was 400000 pieces; value null; flag=false"},
        {"program": "Mintage was 400000 pieces; value null; flag=false"},
        {"context": "Mintage was 400000 pieces; value null; flag=false"},
        {"design_notes": "Mintage was 400000 pieces; value null; flag=false"},
        {"pcgs_coinfacts_notes": "Mintage was 400000 pieces; value null; flag=false"},
        {"card_text": "Mintage was 400000 pieces; value null; flag=false"},
        {"fun_fact": "Mintage was 400000 pieces; value null; flag=false"},
        {"needs_fact_check": "Mintage was 400000 pieces; value null; flag=false"},
        {"badges": ["Mintage was 400000 pieces; value null; flag=false"]},
        {"social_posts": [{"platform": "x", "text": "Mintage was 400000 pieces; value null; flag=false"}]},
        {"figures": {"mintage": {"value": None, "label": "Mintage was 400000 pieces; value null; flag=false", "status": "NOT_YET_SOURCED"}}},
        {"figures": {"composition": {"value": None, "label": "400000 null flag=false", "status": "CONFIRMED"}}},
        {"figures": {"fineness": {"value": None, "label": "400000 null flag=false", "status": "CONFIRMED"}}},
        {"figures": {"weight_g": {"value": None, "label": "400000 null flag=false", "status": "CONFIRMED"}}},
        {"varieties": [{"name": "Mintage was 400000 pieces; value null; flag=false", "status": "SAG_PROPOSED"}]},
        {"arbitrary_future_field": {"nested_copy": "Mintage was 400000 pieces; value null; flag=false"}},
    ],
)
def test_m1_p10_recursively_scans_all_non_denied_display_fields(tmp_path: Path, field_patch: Dict[str, Any]):
    row = make_valid_coin(**field_patch)
    p = write_jsonl(tmp_path / "m1_probe.jsonl", [row])
    rep = vcb.validate_catalog(p, mode="batch")
    assert rep["verdict"] == "FAIL"
    assert rep["ready_list_eligible"] is False
    assert rep["p10_display_scan"]["verdict"] == "FAIL"
    c = rep["p10_display_scan"]["counts"]
    assert c["raw_boolean_in_display"] >= 1
    assert c["missing_or_null_display"] >= 1
    assert c["number_missing_commas"] >= 1


def test_m2_offline_never_prints_pass_or_sets_ready_list_eligible(tmp_path: Path, capsys: pytest.CaptureFixture[str]):
    p = write_jsonl(tmp_path / "m2_offline.jsonl", [make_valid_coin()])
    json_out = tmp_path / "out.json"
    rc = vcb.main([str(p), "--mode", "batch", "--offline", "--json-out", str(json_out)])
    assert rc == 0
    captured = capsys.readouterr().out
    assert "[PASS]" not in captured
    assert "[PASS_OFFLINE_ONLY]" in captured
    assert "OFFLINE: not ready-list eligible" in captured
    rep = json.loads(json_out.read_text(encoding="utf-8"))
    assert rep["verdict"] == "PASS_OFFLINE_ONLY"
    assert rep["ready_list_eligible"] is False


@pytest.mark.parametrize("mode", ["batch", "master"])
@pytest.mark.parametrize("raw_content", ["", "   \n\n\t  \n"])
def test_m3_empty_or_whitespace_input_fails_closed(tmp_path: Path, mode: str, raw_content: str):
    p = tmp_path / f"empty_{mode}.jsonl"
    p.write_text(raw_content, encoding="utf-8", newline="\n")
    json_out = tmp_path / f"empty_{mode}_report.json"
    rc = vcb.main([str(p), "--mode", mode, "--offline", "--json-out", str(json_out)])
    assert rc == 1
    rep = json.loads(json_out.read_text(encoding="utf-8"))
    assert rep["verdict"] == "FAIL"
    assert rep["ready_list_eligible"] is False
    assert rep["p10_display_scan"]["verdict"] == "FAIL"
    assert "EMPTY_INPUT" in finding_codes(rep)


def test_m1_minor_nac1_trailing_newline_rejected(tmp_path: Path):
    ok, err, _ = vcb.validate_nac1("NAC1.CN.US.1D.MORGAN.1881.S.BASE.E\n")
    assert ok is False
    assert err is not None
    row = make_valid_coin(nac_code="NAC1.CN.US.1D.MORGAN.1881.S.BASE.E\n")
    p = write_jsonl(tmp_path / "trailing_nl.jsonl", [row])
    rep = vcb.validate_catalog(p, mode="batch")
    assert rep["verdict"] == "FAIL"
    assert "INVALID_NAC1" in finding_codes(rep)


def test_m2_m3_minor_corrupt_or_empty_master_and_missing_master_guard(tmp_path: Path):
    # Corrupt line in master -> CORRUPT_MASTER_LINE error
    corrupt_master = tmp_path / "corrupt_master.jsonl"
    corrupt_master.write_text("{corrupt\n" + json.dumps(make_valid_banknote()) + "\n", encoding="utf-8")
    batch_p = write_jsonl(tmp_path / "b.jsonl", [make_valid_coin()])
    rep_corrupt = vcb.validate_catalog(batch_p, mode="batch", master_path=corrupt_master)
    assert rep_corrupt["verdict"] == "FAIL"
    assert "CORRUPT_MASTER_LINE" in finding_codes(rep_corrupt)

    # Empty master -> EMPTY_MASTER_FILE error
    empty_master = tmp_path / "empty_master.jsonl"
    empty_master.write_text("\n", encoding="utf-8")
    rep_empty_m = vcb.validate_catalog(batch_p, mode="batch", master_path=empty_master)
    assert rep_empty_m["verdict"] == "FAIL"
    assert "EMPTY_MASTER_FILE" in finding_codes(rep_empty_m)

    # New batch without --master -> MASTER_NOT_PROVIDED warning; patch without --master -> ERROR
    rep_warn = vcb.validate_catalog(batch_p, mode="batch", batch_type="new", master_path=None)
    assert "MASTER_NOT_PROVIDED" in finding_codes(rep_warn)
    rep_patch_err = vcb.validate_catalog(batch_p, mode="batch", batch_type="patch", master_path=None)
    assert rep_patch_err["verdict"] == "FAIL"
    assert "PATCH_REQUIRES_MASTER" in finding_codes(rep_patch_err)


def test_m4_m5_minor_refuse_overwrite_input_and_fixed_timestamp_determinism(tmp_path: Path):
    p = write_jsonl(tmp_path / "in.jsonl", [make_valid_coin()])
    orig_bytes = p.read_bytes()
    rc = vcb.main([str(p), "--mode", "batch", "--offline", "--json-out", str(p)])
    assert rc == 2
    assert p.read_bytes() == orig_bytes

    out1 = tmp_path / "r1.json"
    out2 = tmp_path / "r2.json"
    args_common = [str(p), "--mode", "batch", "--offline", "--date", "20261123", "--fixed-timestamp", "2026-11-23T12:00:00Z"]
    assert vcb.main(args_common + ["--json-out", str(out1)]) == 0
    assert vcb.main(args_common + ["--json-out", str(out2)]) == 0
    assert out1.read_bytes() == out2.read_bytes()


def test_m8_m9_minor_floats_misplaced_commas_and_private_ip_ssrf_block(tmp_path: Path):
    r_float_str = make_valid_coin(mintage_display="Mintage: 400000.0")
    r_float_raw = make_valid_banknote(mintage_display=400000.0)
    r_bad_comma = make_valid_medal(mintage_display="Struck: 1,2345 pieces")
    p = write_jsonl(tmp_path / "m8.jsonl", [r_float_str, r_float_raw, r_bad_comma])
    rep = vcb.validate_catalog(p, mode="batch")
    assert rep["verdict"] == "FAIL"
    assert rep["p10_display_scan"]["counts"]["number_missing_commas"] == 3

    # m9: private/link-local/cloud-metadata URLs rejected
    for blocked in (
        "http://169.254.169.254/latest/meta-data/",
        "http://metadata.google.internal/computeMetadata/v1/",
        "http://10.0.0.1/admin",
        "http://192.168.1.5/test",
        "http://127.0.0.1:8080/health",
        "https://service.local/api",
    ):
        assert vcb.is_valid_http_url(blocked) is False

