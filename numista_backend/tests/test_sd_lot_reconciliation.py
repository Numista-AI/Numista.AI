"""
Tests for 5-tier SD Lot reconciliation, normalized cert matching, link_existing
idempotency, gemini-4-neon Stage 2 model policy, and 2x2 Pillow quadrant crops.
"""
import io
import json
from types import SimpleNamespace

from PIL import Image

from services.sd_lot_grouping_service import (
    STAGE2_LOT_EXTRACTION_PROMPT,
    generate_quadrant_crops_bytes,
)
from services.sd_lot_reconciliation_service import (
    RECONCILIATION_ADD_TO_COLLECTION,
    RECONCILIATION_CONFIRMED,
    RECONCILIATION_POSSIBLE_MATCH,
    RECONCILIATION_PROBABLE_MATCH,
    RECONCILIATION_UNKNOWN,
    build_link_existing_update,
    extract_cert_lookup_tokens,
    reconcile_extracted_item,
    score_to_reconciliation_tier,
)


def test_5_tier_boundaries_and_unreadable_guardrail():
    # Exact threshold boundaries: 95 / 80-94 / 65-79 / 0-64
    s, sc, act = score_to_reconciliation_tier(
        best_match_score=95,
        ai_confidence=0.90,
        photo_read_quality="clear",
        needs_verification=[],
        category="coin",
        year_or_era="1921",
        denomination="Dollar",
        title="1921 Morgan Dollar",
    )
    assert (s, sc, act) == (RECONCILIATION_CONFIRMED, 95, "link_existing")

    s, sc, act = score_to_reconciliation_tier(
        best_match_score=94,
        ai_confidence=0.90,
        photo_read_quality="clear",
        needs_verification=[],
        category="coin",
        year_or_era="1921",
        denomination="Dollar",
        title="1921 Morgan Dollar",
    )
    assert (s, sc, act) == (RECONCILIATION_PROBABLE_MATCH, 94, "skip_hold")

    s, sc, act = score_to_reconciliation_tier(
        best_match_score=80,
        ai_confidence=0.90,
        photo_read_quality="clear",
        needs_verification=[],
        category="coin",
        year_or_era="1921",
        denomination="Dollar",
        title="1921 Morgan Dollar",
    )
    assert (s, sc, act) == (RECONCILIATION_PROBABLE_MATCH, 80, "skip_hold")

    s, sc, act = score_to_reconciliation_tier(
        best_match_score=79,
        ai_confidence=0.90,
        photo_read_quality="clear",
        needs_verification=[],
        category="coin",
        year_or_era="1921",
        denomination="Dollar",
        title="1921 Morgan Dollar",
    )
    assert (s, sc, act) == (RECONCILIATION_POSSIBLE_MATCH, 79, "skip_hold")

    s, sc, act = score_to_reconciliation_tier(
        best_match_score=65,
        ai_confidence=0.90,
        photo_read_quality="clear",
        needs_verification=[],
        category="coin",
        year_or_era="1921",
        denomination="Dollar",
        title="1921 Morgan Dollar",
    )
    assert (s, sc, act) == (RECONCILIATION_POSSIBLE_MATCH, 65, "skip_hold")

    # High-confidence NEW item with legible reverse -> ADD_TO_COLLECTION
    s, sc, act = score_to_reconciliation_tier(
        best_match_score=0,
        ai_confidence=0.96,
        photo_read_quality="clear",
        needs_verification=[],
        category="coin",
        year_or_era="1923",
        denomination="Dollar",
        title="1923-S Peace Dollar",
    )
    assert (s, sc, act) == (RECONCILIATION_ADD_TO_COLLECTION, 96, "add_new")

    # Unreadable / needs_review guardrail: NEVER auto-add even at ai_confidence=0.99
    s, sc, act = score_to_reconciliation_tier(
        best_match_score=0,
        ai_confidence=0.99,
        photo_read_quality="needs_review",
        needs_verification=[],
        category="coin",
        year_or_era="1923",
        denomination="Dollar",
        title="1923 Peace Dollar",
    )
    assert s == RECONCILIATION_UNKNOWN and sc <= 64 and act == "skip_hold"

    # Missing reverse mint verification flag -> UNKNOWN guardrail
    s, sc, act = score_to_reconciliation_tier(
        best_match_score=0,
        ai_confidence=0.98,
        photo_read_quality="clear",
        needs_verification=["verify_mint_mark"],
        category="coin",
        year_or_era="1922",
        denomination="Dollar",
        title="1922 Peace Dollar",
    )
    assert s == RECONCILIATION_UNKNOWN and sc <= 64 and act == "skip_hold"


def test_cert_token_extraction_pcgs_and_ngc():
    p22, toks22 = extract_cert_lookup_tokens("0100888201650025651776")
    assert p22 == "25651776"
    assert "25651776" in toks22

    _, toks_slash = extract_cert_lookup_tokens("8882.65/25651776")
    assert "25651776" in toks_slash

    _, toks_url = extract_cert_lookup_tokens("https://www.pcgs.com/cert/25651776")
    assert "25651776" in toks_url

    p_ngc, toks_ngc = extract_cert_lookup_tokens("1234567-003")
    assert p_ngc == "1234567-003"
    assert "1234567003" in toks_ngc


def test_reconcile_item_and_cross_batch_duplicate_and_link_existing():
    snapshot = {
        "coins": [
            (
                "coin_pcgs_01",
                {
                    "Year": "1922",
                    "Denomination": "Dollar",
                    "Program/Series": "Peace Dollar",
                    "Title": "1922-D Peace Dollar",
                    "Grading Service": "PCGS",
                    "Certification Number": "25651776",
                    "Storage Location": "Safe #1",
                    "owner_photos": [
                        {
                            "id": "old_1",
                            "url": "gs://numista-uploads-studio-9101802118-8c9a8/users/grokbot@numista.ai/coins/old.jpg",
                        }
                    ],
                },
            )
        ],
        "currency": [],
        "world_items": [],
    }
    item = {
        "id": "it_01",
        "sd_batch_id": "sdb_20261214_11111111",
        "lot_number": "AJ1",
        "lot_item_id": "AJ1",
        "category": "coin",
        "title": "1922-D Peace Dollar",
        "year_or_era": "1922",
        "denomination": "Dollar",
        "program_series": "Peace Dollar",
        "mint_mark": "D",
        "grading_service": "PCGS",
        "cert_number": "0100888201650025651776",
        "photo_read_quality": "clear",
        "ai_confidence": 0.98,
        "needs_physical_verification": [],
        "source_filenames": ["IMG_0001.JPG", "IMG_0002.JPG"],
    }
    open_batches = [
        {
            "sd_batch_id": "sdb_20261213_99999999",
            "category": "coin",
            "cert_number": "25651776",
            "year_or_era": "1922",
            "denomination": "Dollar",
            "mint_mark": "D",
        }
    ]
    rec = reconcile_extracted_item(
        item,
        snapshot,
        open_batch_items=open_batches,
        current_batch_id="sdb_20261214_11111111",
    )
    assert rec["reconciliation_status"] == RECONCILIATION_CONFIRMED
    assert rec["match_score"] == 99
    assert rec["matched_doc_id"] == "coin_pcgs_01"
    assert rec["recommended_action"] == "link_existing"
    assert rec["already_staged_in_batch_id"] == "sdb_20261213_99999999"

    # Build link_existing update -> idempotent, strips storage_path, preserves non-blank Storage Location, zero greysheet
    clean_photos = [
        {
            "id": "old_1",
            "url": "gs://numista-uploads-studio-9101802118-8c9a8/users/grokbot@numista.ai/coins/old.jpg",
            "storage_path": "SHOULD_NOT_LEAK",
        },
        {
            "id": "sd_new_01",
            "url": "gs://numista-uploads-studio-9101802118-8c9a8/users/grokbot@numista.ai/sd_batches/sdb_20261214_11111111/display/0000.jpg",
            "storage_path": "SHOULD_NOT_LEAK",
        },
    ]
    upd = build_link_existing_update(
        snapshot["coins"][0][1],
        clean_photos=clean_photos,
        item=item,
        batch_id="sdb_20261214_11111111",
        location_label="New Unwanted Shelf",
        target_collection="coins",
        apply_session_location_if_blank=True,
    )
    assert len(upd["owner_photos"]) == 2
    assert all("storage_path" not in p for p in upd["owner_photos"])
    assert "Storage Location" not in upd  # non-blank Safe #1 preserved!
    assert len(upd["sd_lot_links"]) == 1
    assert upd["sd_lot_links"][0]["lot_item_id"] == "AJ1"

    # Repeat call -> no duplicate sd_lot_links entry
    upd2 = build_link_existing_update(
        {**snapshot["coins"][0][1], **upd},
        clean_photos=clean_photos,
        item=item,
        batch_id="sdb_20261214_11111111",
        location_label="New Unwanted Shelf",
        target_collection="coins",
    )
    assert len(upd2["sd_lot_links"]) == 1
    assert len(upd2["owner_photos"]) == 2


def test_quadrant_crops_and_prompt_no_rollup_rules():
    img = Image.new("RGB", (400, 300), color=(210, 210, 210))
    buf = io.BytesIO()
    img.save(buf, format="JPEG", quality=90)
    crops = generate_quadrant_crops_bytes(buf.getvalue(), overlap=0.10, max_dim=1024)
    assert len(crops) == 4
    for c in crops:
        with Image.open(io.BytesIO(c)) as tile:
            assert tile.size[0] >= 180 and tile.size[1] >= 135

    assert "NEVER roll up" in STAGE2_LOT_EXTRACTION_PROMPT
    assert '"AW"' in STAGE2_LOT_EXTRACTION_PROMPT
    assert "Marketing_Holder" in STAGE2_LOT_EXTRACTION_PROMPT


def test_stage2_extraction_uses_neon_primary_and_hydrogen_retry_only(monkeypatch):
    from routes import sd_lot_batch_routes as sd_routes

    assert sd_routes._resolve_stage2_models(True) == ["gemini-4-neon", "gemini-4-hydrogen"]
    assert sd_routes._resolve_stage2_models(False) == ["gemini-4-hydrogen"]
    for m in sd_routes._resolve_stage2_models(True) + sd_routes._resolve_stage2_models(False):
        assert "argon" not in m
        assert "3.5" not in m
        assert "lite" not in m
