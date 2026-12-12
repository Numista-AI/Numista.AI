"""Unit tests for services/sd_lot_grouping_service.py (state machine, mutations, domain guards, exports)."""

import pytest

from services.sd_lot_grouping_service import (
    Stage2ExtractedItem,
    apply_lot_mutation,
    build_batch_export_csv,
    build_batch_export_json,
    clean_csv_cell_hardened,
    group_photos_into_lots,
    index_to_sub_item,
    infer_currency_type,
    is_unassigned_lot,
    normalize_lot_number,
    parse_stage1_response,
    post_validate_extracted_items,
    recompute_lot_warnings,
    rotated_180_number,
    sanitize_condition_grade,
    sanitize_mint_fields,
)


def _photo(
    seq: int,
    fn: str,
    *,
    has_card: bool = False,
    lot: str = "",
    conf: float = 0.0,
    ambig: bool = False,
    alt: str = "",
    multi: bool = False,
    dropped: bool = False,
):
    return {
        "seq_index": seq,
        "source_filename": fn,
        "display_source_filename": fn,
        "gcs_display_uri": f"gs://numista-uploads-studio-9101802118-8c9a8/users/test@example.com/sd_batches/sdb_20261211_12345678/display/{seq:04d}_{fn}",
        "gcs_original_uri": f"gs://numista-uploads-studio-9101802118-8c9a8/users/test@example.com/sd_batches/sdb_20261211_12345678/originals/{seq:04d}_{fn}",
        "has_lot_card": has_card,
        "detected_lot_number": lot,
        "lot_card_confidence": conf,
        "card_orientation_ambiguous": ambig,
        "alternative_lot_number": alt,
        "multiple_cards_in_frame": multi,
        "dropped": dropped,
        "stage1_status": "done",
        "photo_role": "lot_anchor_overview" if has_card else "item_reverse",
    }


def test_normalize_lot_number_and_rotation_and_sub_item():
    assert normalize_lot_number("LOT 04") == "4"
    assert normalize_lot_number("#12") == "12"
    assert normalize_lot_number("No. 000") == "0"
    assert normalize_lot_number("Lot 4a") == "4A"
    assert normalize_lot_number("../../bad") == ""

    assert rotated_180_number("9") == "6"
    assert rotated_180_number("6") == "9"
    assert rotated_180_number("16") == "91"
    assert rotated_180_number("68") == "89"
    assert rotated_180_number("88") is None
    assert rotated_180_number("4A") is None

    assert index_to_sub_item(0) == "a"
    assert index_to_sub_item(2) == "c"
    assert index_to_sub_item(25) == "z"
    assert index_to_sub_item(26) == "aa"
    assert index_to_sub_item(27) == "ab"


def test_grouping_state_machine_unassigned_repeat_card_skipped_and_anti_false_positive():
    photos = [
        _photo(0, "IMG_9998.JPG"),  # accidental leading shot
        _photo(1, "IMG_9999.JPG", has_card=True, lot="1", conf=0.96),
        _photo(2, "IMG_0001.JPG"),  # coin date 1881 ignored -> has_card=False
        _photo(3, "IMG_0002.JPG", has_card=True, lot="2", conf=0.95),
        _photo(4, "IMG_0003.JPG", has_card=True, lot="2", conf=0.91),  # repeated LOT 2 card
        _photo(5, "IMG_0004.JPG", has_card=True, lot="4", conf=0.94),  # skipped Lot 3
        _photo(6, "IMG_0005.JPG"),  # $5 bill printed '5' ignored -> stays in Lot 4
    ]
    lots = group_photos_into_lots(photos)
    assert [l["lot_number"] for l in lots] == ["UNASSIGNED", "1", "2", "4"]
    assert lots[0]["lot_doc_id"] == "lot_unassigned"
    assert lots[0]["needs_boundary_review"] is True
    assert "leading_unassigned_photos" in lots[0]["sequence_warnings"]

    assert lots[1]["photo_seqs"] == [1, 2]
    assert lots[2]["photo_seqs"] == [3, 4]  # repeated card did NOT split Lot 2
    assert lots[3]["photo_seqs"] == [5, 6]
    assert "skipped_lot_number" in lots[3]["sequence_warnings"]
    assert lots[3]["needs_boundary_review"] is False


def test_upside_down_6_9_detection_flags_only_rotated_lot():
    photos = [
        _photo(0, "IMG_0001.JPG", has_card=True, lot="4", conf=0.95),
        _photo(1, "IMG_0002.JPG", has_card=True, lot="5", conf=0.95),
        _photo(2, "IMG_0003.JPG", has_card=True, lot="9", conf=0.93),
        _photo(3, "IMG_0004.JPG", has_card=True, lot="7", conf=0.95),
        _photo(4, "IMG_0005.JPG", has_card=True, lot="8", conf=0.95),
    ]
    lots = group_photos_into_lots(photos)
    lot_9 = lots[2]
    lot_7 = lots[3]
    assert lot_9["lot_number"] == "9"
    assert "possible_upside_down_6_or_9" in lot_9["sequence_warnings"]
    assert lot_9["suggested_lot_number"] == "6"
    assert lot_9["needs_boundary_review"] is True
    # Lot 7 must NOT be falsely marked out_of_order when Lot 9 is suggested as 6
    assert "out_of_order_lot_number" not in lot_7["sequence_warnings"]
    assert lot_7["needs_boundary_review"] is False


def test_non_adjacent_duplicate_alphanumeric_and_all_7_lot_mutations():
    photos = [
        _photo(0, "IMG_0001.JPG", has_card=True, lot="1", conf=0.95),
        _photo(1, "IMG_0002.JPG"),
        _photo(2, "IMG_0003.JPG", has_card=True, lot="4A", conf=0.95),
        _photo(3, "IMG_0004.JPG", has_card=True, lot="5", conf=0.95),
        _photo(4, "IMG_0005.JPG", has_card=True, lot="4A", conf=0.95),
    ]
    lots = group_photos_into_lots(photos)
    assert [l["lot_number"] for l in lots] == ["1", "4A", "5", "4A"]
    assert "non_adjacent_duplicate_lot" in lots[3]["sequence_warnings"]

    # 1. merge_lots (non-adjacent 4A into first 4A)
    lots, photos, undo1, inv = apply_lot_mutation(
        lots,
        photos,
        "merge_lots",
        {"source_lot_doc_id": lots[3]["lot_doc_id"], "target_lot_doc_id": lots[1]["lot_doc_id"]},
    )
    assert len(lots) == 3
    assert sorted(lots[1]["photo_seqs"]) == [2, 4]
    assert undo1 is not None and len(inv) == 2

    # 2. split_at_seq
    lots, photos, undo2, _ = apply_lot_mutation(
        lots, photos, "split_at_seq", {"lot_doc_id": lots[0]["lot_doc_id"], "seq_index": 1, "new_lot_number": "2"}
    )
    assert [l["lot_number"] for l in lots] == ["1", "2", "4A", "5"]

    # 3. rename_lot
    lots, photos, undo3, _ = apply_lot_mutation(
        lots, photos, "rename_lot", {"lot_doc_id": lots[1]["lot_doc_id"], "new_lot_number": "LOT 3"}
    )
    assert lots[1]["lot_number"] == "3"

    # 4. merge_with_prev
    lots, photos, undo4, _ = apply_lot_mutation(
        lots, photos, "merge_with_prev", {"lot_doc_id": lots[1]["lot_doc_id"]}
    )
    assert [l["lot_number"] for l in lots] == ["1", "4A", "5"]

    # 5. drop_photo + 6. restore_photo
    lots, photos, undo5, _ = apply_lot_mutation(lots, photos, "drop_photo", {"seq_index": 1})
    assert photos[1]["dropped"] is True
    assert 1 not in lots[0]["photo_seqs"]

    lots, photos, undo6, _ = apply_lot_mutation(lots, photos, "restore_photo", {"seq_index": 1})
    assert photos[1]["dropped"] is False
    assert 1 in lots[0]["photo_seqs"]

    # 7. undo
    lots_u, photos_u, undo_after, _ = apply_lot_mutation(lots, photos, "undo", {}, undo_snapshot=undo6)
    assert photos_u[1]["dropped"] is True
    assert undo_after is None

    # Committed lot guard raises PermissionError
    with pytest.raises(PermissionError):
        apply_lot_mutation(
            lots_u,
            photos_u,
            "rename_lot",
            {"lot_doc_id": lots_u[0]["lot_doc_id"], "new_lot_number": "99"},
            committed_lot_ids={lots_u[0]["lot_doc_id"]},
        )


def test_parse_stage1_fenced_json():
    raw = '```json\n{"photos": [{"seq_index": 0, "has_lot_card": true, "detected_lot_number": "LOT 04", "lot_card_confidence": 0.94, "photo_role": "lot_anchor_overview"}]}\n```'
    parsed = parse_stage1_response(raw, [0])
    assert 0 in parsed
    assert parsed[0].detected_lot_number == "4"
    assert parsed[0].has_lot_card is True


def test_blank_mint_pre_1980_p_and_scoped_raw_grade_guards():
    # Unverified coin -> blank mint + flag
    fac, mm, flag = sanitize_mint_fields(
        category="coin",
        country_origin="United States",
        year_or_era="1881",
        denomination="Dollar",
        program_series="Morgan Dollar",
        variety="",
        grading_service="",
        raw_mint_mark="",
        raw_mint="Philadelphia",
        mint_mark_visible_in_photo=False,
    )
    assert (fac, mm, flag) == ("", "", True)

    # Pre-1980 hallucinated "P" on raw US coin -> forced blank
    fac, mm, flag = sanitize_mint_fields(
        category="coin",
        country_origin="United States",
        year_or_era="1921",
        denomination="Dollar",
        program_series="Morgan Dollar",
        variety="",
        grading_service="",
        raw_mint_mark="P",
        raw_mint="Philadelphia",
        mint_mark_visible_in_photo=True,
    )
    assert (fac, mm, flag) == ("", "", True)

    # 1943 Jefferson War Nickel with visible P -> allowed
    fac, mm, flag = sanitize_mint_fields(
        category="coin",
        country_origin="United States",
        year_or_era="1943",
        denomination="5 Cents",
        program_series="Jefferson Nickel",
        variety="",
        grading_service="",
        raw_mint_mark="P",
        raw_mint="Philadelphia",
        mint_mark_visible_in_photo=True,
    )
    assert (fac, mm, flag) == ("Philadelphia", "P", False)

    # 1979 SBA Dollar with visible P -> allowed
    fac, mm, flag = sanitize_mint_fields(
        category="coin",
        country_origin="United States",
        year_or_era="1979",
        denomination="Dollar",
        program_series="Susan B. Anthony Dollar",
        variety="",
        grading_service="",
        raw_mint_mark="P",
        raw_mint="Philadelphia",
        mint_mark_visible_in_photo=True,
    )
    assert (fac, mm, flag) == ("Philadelphia", "P", False)

    # Certified NGC 1921-P -> allowed
    fac, mm, flag = sanitize_mint_fields(
        category="coin",
        country_origin="United States",
        year_or_era="1921",
        denomination="Dollar",
        program_series="Morgan Dollar",
        variety="",
        grading_service="NGC",
        raw_mint_mark="P",
        raw_mint="Philadelphia",
        mint_mark_visible_in_photo=True,
    )
    assert (fac, mm, flag) == ("Philadelphia", "P", False)

    # Scoped raw grade guard
    assert sanitize_condition_grade(category="coin", grading_service="", raw_condition="MS-65") == ("Uncirculated", True)
    assert sanitize_condition_grade(category="coin", grading_service="", raw_condition="VF-20") == ("Circulated", True)
    assert sanitize_condition_grade(category="currency", grading_service="", raw_condition="EPQ65") == ("Uncirculated", True)
    assert sanitize_condition_grade(category="coin", grading_service="PCGS", raw_condition="MS-65") == ("MS-65", False)
    # Non-coin/currency untouched (e.g. Depression glass pattern code G-12)
    assert sanitize_condition_grade(category="depression_glass", grading_service="", raw_condition="Pattern G-12 Mint") == (
        "Pattern G-12 Mint",
        False,
    )


def test_post_validate_multi_piece_set_filename_allowlist_and_owner_photos_safety():
    lot_photos = [
        _photo(5, "IMG_0005.JPG", has_card=True, lot="4", conf=0.95),
        _photo(6, "IMG_0006.JPG"),
        _photo(7, "IMG_0007.JPG"),
        _photo(8, "IMG_0008.JPG"),
    ]
    raw_items = [
        Stage2ExtractedItem(
            title="1930s Green Depression Glass Bowl",
            category="depression_glass",
            year_or_era="1930s",
            condition="Pattern G-12 Very Good",
            source_filenames=["IMG_0005.JPG", "HALLUCINATED_999.JPG"],
            obverse_filename="IMG_0005.JPG",
        ),
        Stage2ExtractedItem(
            title="1934 $5 Silver Certificate",
            category="currency",
            year_or_era="1934",
            denomination="$5",
            condition="EPQ65",
            source_filenames=["IMG_0006.JPG"],
            obverse_filename="IMG_0006.JPG",
        ),
        Stage2ExtractedItem(
            title="1921-S Morgan Silver Dollar",
            category="coin",
            year_or_era="1921",
            denomination="Dollar",
            program_series="Morgan Dollar",
            mint_mark_visible_in_photo=True,
            mint_mark="S",
            mint="San Francisco",
            condition="MS-64",
            source_filenames=["IMG_0007.JPG", "IMG_0008.JPG"],
            obverse_filename="IMG_0007.JPG",
            reverse_filename="IMG_0008.JPG",
        ),
    ]
    items = post_validate_extracted_items(
        lot_number="4",
        lot_doc_id="lot_44444444",
        sd_batch_id="sdb_20261211_12345678",
        raw_items=raw_items,
        lot_photos=lot_photos,
        is_multi_item_lot=True,
    )
    assert [it["lot_item_id"] for it in items] == ["4a", "4b", "4c"]
    # Hallucinated filename stripped!
    assert items[0]["source_filenames"] == ["IMG_0005.JPG"]
    assert "check_uv_uranium_glow" in items[0]["needs_physical_verification"]
    assert items[0]["condition"] == "Pattern G-12 Very Good"
    assert items[1]["condition"] == "Uncirculated"
    assert infer_currency_type(items[1]["title"]) == "silver_certificate"
    assert items[2]["mint"] == "San Francisco"
    assert items[2]["mint_mark"] == "S"
    assert items[2]["condition"] == "Uncirculated"
    assert "verify_grade_physically" in items[2]["needs_physical_verification"]
    # owner_photos MUST omit storage_path & original_storage_path
    for it in items:
        for ph in it["owner_photos"]:
            assert "storage_path" not in ph
            assert "original_storage_path" not in ph


def test_csv_formula_injection_hardened_and_greysheet_stripped():
    assert clean_csv_cell_hardened(" =CMD|' /C calc'!A0") == "' =CMD|' /C calc'!A0"
    assert clean_csv_cell_hardened("\n+1+1") == "' +1+1"
    assert clean_csv_cell_hardened("\t@SUM(A1:A2)") == "'\t@SUM(A1:A2)"
    assert clean_csv_cell_hardened("-2+3") == "'-2+3"

    batch = {"batch_id": "sdb_20261211_12345678", "session_label": " =EVIL()", "location_label": "Dining Room", "uploaded_photo_count": 2}
    items = [
        {
            "lot_number": "+1",
            "lot_item_id": "+1",
            "source_filenames": ["IMG_0001.JPG", "IMG_0002.JPG"],
            "category": "coin",
            "title": "\n=HYPERLINK(\"http://bad\")",
            "country_origin": "United States",
            "year_or_era": "1881",
            "denomination": "Dollar",
            "program_series": "Morgan Dollar",
            "mint": "",
            "mint_mark": "",
            "maker_or_artist": "",
            "grading_service": "",
            "cert_number": "",
            "material_or_color": "90% Silver",
            "condition": "Circulated",
            "confidence_level": "High",
            "needs_physical_verification": ["verify_mint_mark"],
            "condition_notes": "-check rim",
            "estimated_collector_notes": "",
            "owner_photos": [{"url": "gs://bucket/users/a/sd_batches/b/display/0000.jpg"}],
            "greysheetBid": 999.99,
            "greysheet_ask": 1200.0,
            "created_at": "2026-12-11T15:00:00Z",
        }
    ]
    json_pkg = build_batch_export_json(batch, [], items)
    assert json_pkg["schemaVersion"] == "sd_lot_v1"
    assert "greysheetBid" not in json_pkg["items"][0]
    assert "greysheet_ask" not in json_pkg["items"][0]

    csv_text = build_batch_export_csv(batch, items)
    assert csv_text.startswith("\ufeffSession Label,Lot Number,Lot Item ID,Source Filenames,")
    assert "gs://" not in csv_text
    assert "' =EVIL()" in csv_text
    assert "'+1" in csv_text
    assert "' =HYPERLINK" in csv_text
    assert "'-check rim" in csv_text


def test_prefixed_lot_normalization_and_same_prefix_monotonicity():
    # Single-letter L prefix and LB prefix MUST NOT be stripped by _LOT_PREFIX_RE!
    assert normalize_lot_number("L1") == "L1"
    assert normalize_lot_number("LB12") == "LB12"
    assert normalize_lot_number("LOT AJ004") == "AJ4"
    assert normalize_lot_number("#aj1000") == "AJ1000"

    photos = [
        _photo(0, "IMG_0001.JPG", has_card=True, lot="AJ1", conf=0.99),
        _photo(1, "IMG_0002.JPG"),
        _photo(2, "IMG_0003.JPG", has_card=True, lot="AJ2", conf=0.99),
        _photo(3, "IMG_0004.JPG", has_card=True, lot="AJ4", conf=0.99),
    ]
    lots = group_photos_into_lots(photos)
    assert [l["lot_number"] for l in lots] == ["AJ1", "AJ2", "AJ4"]
    assert "skipped_lot_number" in lots[2]["sequence_warnings"]
    assert lots[1]["sequence_warnings"] == []


def test_mid_sequence_unassigned_sort_key_lands_between_neighbors():
    """
    SAG residual + GEM M1: an unreadable or 2-QR card mid-sequence MUST NOT
    merge into the prior Lot; it opens lot_unassigned_<uuid8> sorted strictly between
    neighbors by first_seq_index, and rename_lot re-keys it to lot_<uuid8>.
    """
    photos = [
        _photo(0, "IMG_0001.JPG", has_card=True, lot="AJ1", conf=0.99),
        _photo(1, "IMG_0002.JPG"),
        _photo(2, "IMG_0003.JPG", has_card=True, lot="", conf=0.0),  # glared/unreadable card!
        _photo(3, "IMG_0004.JPG"),  # item under unreadable card
        _photo(4, "IMG_0005.JPG", has_card=True, lot="AJ3", conf=0.99),
        _photo(5, "IMG_0006.JPG"),
    ]
    lots = group_photos_into_lots(photos)
    assert [l["lot_number"] for l in lots] == ["AJ1", "UNASSIGNED", "AJ3"]
    mid = lots[1]
    assert mid["lot_doc_id"].startswith("lot_unassigned_")
    assert is_unassigned_lot(mid) is True
    assert mid["photo_seqs"] == [2, 3]
    assert mid["sort_order"] == 1
    assert mid["needs_boundary_review"] is True
    assert "unreadable_lot_card" in mid["sequence_warnings"]

    # GEM M1: rename_lot re-keys lot_unassigned_<uuid8> -> lot_<uuid8> and clears user_edited warnings
    renamed_lots, _, _, inv = apply_lot_mutation(
        lots,
        photos,
        "rename_lot",
        {"lot_doc_id": mid["lot_doc_id"], "new_lot_number": "AJ2"},
    )
    assert [l["lot_number"] for l in renamed_lots] == ["AJ1", "AJ2", "AJ3"]
    fixed = renamed_lots[1]
    assert fixed["lot_doc_id"].startswith("lot_")
    assert not fixed["lot_doc_id"].startswith("lot_unassigned_")
    assert is_unassigned_lot(fixed) is False
    assert fixed["needs_boundary_review"] is False
    assert fixed["sequence_warnings"] == []
    assert fixed["lot_doc_id"] in inv


def test_problem_photo_isolation_group_a_split_and_5digit_monotonicity():
    # 5-digit sequence normalization & continuity
    assert normalize_lot_number("AJ10000") == "AJ10000"
    assert normalize_lot_number("AJ99999") == "AJ99999"
    seq_lots = group_photos_into_lots(
        [
            _photo(0, "IMG_0001.JPG", has_card=True, lot="AJ9999", conf=0.99),
            _photo(1, "IMG_0002.JPG", has_card=True, lot="AJ10000", conf=0.99),
        ]
    )
    assert [l["lot_number"] for l in seq_lots] == ["AJ9999", "AJ10000"]
    assert seq_lots[1]["sequence_warnings"] == []

    # Requirement 2a: smudged unreadable photo + AJ2/AJ3 multi-card conflict MUST NOT merge
    photos = [
        _photo(0, "IMG_0001.JPG", has_card=True, lot="AJ1", conf=0.99),
        _photo(1, "IMG_0002.JPG", has_card=True, lot="", conf=0.0),  # smudged unreadable
        _photo(2, "IMG_0003.JPG", has_card=True, lot="", conf=0.0, multi=True),  # AJ2+AJ3 conflict
        _photo(3, "IMG_0004.JPG", has_card=True, lot="4", conf=0.98),
    ]
    lots = group_photos_into_lots(photos)
    assert [l["lot_number"] for l in lots] == ["AJ1", "UNASSIGNED", "UNASSIGNED", "4"]
    assert lots[1]["photo_seqs"] == [1]
    assert lots[1]["sequence_warnings"] == ["unreadable_lot_card"]
    assert lots[2]["photo_seqs"] == [2]
    assert lots[2]["sequence_warnings"] == ["multiple_cards_in_frame"]

    # Defense-in-depth: even if merged into one group, renaming to AJ5 keeps conflict warning & review flag!
    merged, _, _, _ = apply_lot_mutation(
        lots,
        photos,
        "merge_with_prev",
        {"lot_doc_id": lots[2]["lot_doc_id"]},
    )
    assert merged[1]["photo_seqs"] == [1, 2]
    renamed_multi, _, _, _ = apply_lot_mutation(
        merged,
        photos,
        "rename_lot",
        {"lot_doc_id": merged[1]["lot_doc_id"], "new_lot_number": "AJ5"},
    )
    multi_lot = renamed_multi[1]
    assert multi_lot["lot_number"] == "AJ5"
    assert multi_lot["needs_boundary_review"] is True
    assert "multiple_cards_in_frame" in multi_lot["sequence_warnings"]
    assert "unreadable_lot_card" in multi_lot["sequence_warnings"]

    # Requirement 2b: Split without new_lot_number names the new bucket "Group A" (NEVER "1")
    # and preserves the conflict warning until individually resolved!
    after_split, _, _, _ = apply_lot_mutation(
        renamed_multi,
        photos,
        "split_at_seq",
        {"lot_doc_id": multi_lot["lot_doc_id"], "seq_index": 2},
    )
    assert [l["lot_number"] for l in after_split] == ["AJ1", "AJ5", "UNASSIGNED", "4"]
    split_bucket = after_split[2]
    assert split_bucket["display_group_name"] == "Group A"
    assert split_bucket["lot_doc_id"].startswith("lot_unassigned_")
    assert split_bucket["needs_boundary_review"] is True
    assert "multiple_cards_in_frame" in split_bucket["sequence_warnings"]

    # Now resolving the individual split bucket clears its flag cleanly
    resolved_split, _, _, _ = apply_lot_mutation(
        after_split,
        photos,
        "rename_lot",
        {"lot_doc_id": split_bucket["lot_doc_id"], "new_lot_number": "AJ6"},
    )
    assert resolved_split[2]["lot_number"] == "AJ6"
    assert resolved_split[2]["display_group_name"] == ""
    assert resolved_split[2]["needs_boundary_review"] is False
    assert "multiple_cards_in_frame" not in resolved_split[2]["sequence_warnings"]


