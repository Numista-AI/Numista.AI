"""Unit and Firestore Emulator round-trip tests for scripts/photo_inventory."""

from __future__ import annotations

import csv
import datetime
import hashlib
import io
import json
import os
import tempfile
import zipfile
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import MagicMock

import cv2
import fitz
import numpy as np
import pytest
import qrcode
from PIL import Image

from config import GEMINI_FLASH_MODEL, GEMINI_PRO_MODEL
from scripts.photo_inventory.apply_inventory import apply_inventory_manifest
from scripts.photo_inventory.archive_box import build_box_archive_zip, upload_box_archive_gcs
from scripts.photo_inventory.extract_box import extract_box_items
from scripts.photo_inventory.labels_pdf import generate_box_labels_pdf
from scripts.photo_inventory.match_account import match_box_items
from scripts.photo_inventory.normalizers import (
    build_notes_update,
    build_storage_location_update,
    canonicalize_box_id,
    disambiguate_design,
    extract_skus_from_doc,
    normalize_grade,
    normalize_mint_for_match,
    split_year_mint,
)
from scripts.photo_inventory.restore_inventory import restore_from_backup
from scripts.photo_inventory.schemas import BoxExtractionResult, ExtractedBoxItem
from scripts.photo_inventory.segment_inbox import segment_inbox_folder
from scripts.photo_inventory.stage_manifest import stage_box_outputs


def _make_qr_photo(
    path: Path,
    payloads: list[str],
    *,
    exif_dt: str | None = None,
    gps: bool = False,
    size: tuple[int, int] = (1200, 900),
) -> None:
    canvas = Image.new("RGB", size, (240, 240, 240))
    for i, payload in enumerate(payloads):
        qr = qrcode.QRCode(error_correction=qrcode.constants.ERROR_CORRECT_H, box_size=8, border=4)
        qr.add_data(payload)
        qr.make(fit=True)
        qimg = qr.make_image(fill_color="black", back_color="white").convert("RGB")
        canvas.paste(qimg, (80 + i * 480, 120))

    exif = canvas.getexif()
    if exif_dt:
        exif[306] = exif_dt
        exif[36867] = exif_dt
    if gps:
        from PIL.TiffImagePlugin import IFDRational
        # Exif GPSInfo IFD pointer stub (tag 34853)
        exif[34853] = {1: "N", 2: (IFDRational(40, 1), IFDRational(42, 1), IFDRational(46, 1))}
    canvas.save(path, format="JPEG", quality=92, exif=exif.tobytes() if (exif_dt or gps) else b"")


# ── 1. Normalizers & GEM Minor #1 (empty-string Notes shadowing) ─────────────


def test_normalizers_and_blank_mint_equivalence():
    assert canonicalize_box_id("NUMISTA:BOX:001") == ("1", "Box 1")
    assert canonicalize_box_id("NUMISTA:BOX:1") == ("1", "Box 1")
    assert canonicalize_box_id("Box 07") == ("7", "Box 7")

    assert split_year_mint("2016S") == ("2016", "S")
    assert split_year_mint("1776-1976D") == ("1776-1976", "D")
    assert split_year_mint("1885", "") == ("1885", "")

    assert normalize_mint_for_match("", "Philadelphia") == "P"
    assert normalize_mint_for_match("P", "") == "P"
    assert normalize_mint_for_match("CC", "") == "CC"

    assert normalize_grade("Uncirculated-60") == "UNC_60_BAND"
    assert normalize_grade("UNC") == "UNC_60_BAND"
    assert normalize_grade("MS60") == "UNC_60_BAND"
    assert normalize_grade("MS63") == "MS63"

    assert disambiguate_design("Dollar", "American Silver Eagle Walking Liberty") == "american_silver_eagle"
    assert disambiguate_design("Half Dollar", "Walking Liberty") == "walking_liberty_half"
    assert disambiguate_design("Dollar", "America the Beautiful") == "atb_quarter"

    doc = {
        "Retailer Item No.": None,
        "Retailer/Website": "Littleton Coin Company (Item # ST609)",
        "Storage Location": "Littleton Box ST609",
        "Personal Notes": "Littleton Item # ST609 | 1880-1882 S Mint",
    }
    assert "ST609" in extract_skus_from_doc(doc)


def test_storage_location_and_notes_empty_string_shadowing():
    doc = {"Storage Location": "Littleton Box ST609", "Personal Notes": "Existing prose"}
    loc1 = build_storage_location_update(doc, "Box 1")
    assert loc1 == {
        "Storage Location": "Box 1 | Littleton Box ST609",
        "storage_location": "Box 1 | Littleton Box ST609",
    }
    # Idempotent second call
    loc2 = build_storage_location_update(loc1, "Box 1")
    assert loc2 == loc1

    # GEM Minor #1: Notes: "" or notes: "" must NOT shadow Personal Notes under Dart ??
    shadow_doc = {
        "Notes": "",
        "Personal Notes": "Littleton Item # ST639",
        "Personal Notes I": "Littleton Item # ST639",
    }
    upd = build_notes_update(shadow_doc, "Dec 2026", "Box 1")
    assert upd["Notes"] == "Littleton Item # ST639 | [Inventoried Dec 2026 - Box 1]"
    assert upd["Personal Notes"] == "Littleton Item # ST639 | [Inventoried Dec 2026 - Box 1]"
    assert upd["Personal Notes I"] == "Littleton Item # ST639 | [Inventoried Dec 2026 - Box 1]"

    # Lowercase notes: "" shadowing case
    shadow_lower = {"notes": "", "Personal Notes": "Keep me"}
    upd_lower = build_notes_update(shadow_lower, "Dec 2026", "Box 2")
    assert upd_lower["notes"] == "Keep me | [Inventoried Dec 2026 - Box 2]"
    assert build_notes_update(upd_lower, "Dec 2026", "Box 2") == upd_lower


# ── 2. Printable Avery QR Labels PDF round-trip ──────────────────────────────


def test_labels_pdf_generation_and_qr_roundtrip(tmp_path: Path):
    pdf_path = tmp_path / "labels_1_12.pdf"
    generate_box_labels_pdf(1, 12, pdf_path, prefix="BOX", zero_pad=3)
    assert pdf_path.is_file()

    doc = fitz.open(str(pdf_path))
    assert doc.page_count == 2  # 10 per Avery 5163 page -> 2 pages for 12 labels
    pix = doc[0].get_pixmap(dpi=200)
    arr = np.frombuffer(pix.samples, dtype=np.uint8).reshape(pix.height, pix.width, pix.n)
    bgr = cv2.cvtColor(arr, cv2.COLOR_RGB2BGR)
    ok, decoded, _, _ = cv2.QRCodeDetector().detectAndDecodeMulti(bgr)
    assert ok
    found = {s for s in decoded if s}
    assert "NUMISTA:BOX:001" in found
    assert "NUMISTA:BOX:010" in found


# ── 3. Flat-Inbox QR Segmentation & 4 Safety Guards ──────────────────────────


def test_segment_inbox_all_guards_and_canonical_equivalence(tmp_path: Path):
    inbox = tmp_path / "inbox"
    out = tmp_path / "out"
    inbox.mkdir()

    # Leading orphan before any QR
    _make_qr_photo(inbox / "01_orphan.jpg", [], exif_dt="2026:12:11 10:00:00")
    # Box 1 marker with BOTH NUMISTA:BOX:001 and NUMISTA:BOX:1 -> SAME canonical box!
    _make_qr_photo(inbox / "02_box1_start.jpg", ["NUMISTA:BOX:001", "NUMISTA:BOX:1"], exif_dt="2026:12:11 10:01:00")
    _make_qr_photo(inbox / "03_box1_coin.jpg", [], exif_dt="2026:12:11 10:02:00")
    # > 15-minute gap inside Box 1 -> GAP_WARNING
    _make_qr_photo(inbox / "04_box1_late.jpg", [], exif_dt="2026:12:11 10:25:00")
    # Multi-QR conflict: Box 1 + Box 2 in same frame -> AMBIGUOUS_BOUNDARY pauses auto-assignment
    _make_qr_photo(inbox / "05_conflict.jpg", ["NUMISTA:BOX:001", "NUMISTA:BOX:002"], exif_dt="2026:12:11 10:26:00")
    _make_qr_photo(inbox / "06_paused.jpg", [], exif_dt="2026:12:11 10:27:00")
    # Unambiguous Box 2 marker resumes cleanly
    _make_qr_photo(inbox / "07_box2_start.jpg", ["NUMISTA:BOX:002"], exif_dt="2026:12:11 10:28:00")
    _make_qr_photo(inbox / "08_box2_coin.jpg", [], exif_dt="2026:12:11 10:29:00")

    plan, json_p, csv_p = segment_inbox_folder(inbox, out_dir=out, gap_warn_minutes=15.0)
    assert plan.total_photos == 8
    assert json_p is not None and b"\r\n" not in json_p.read_bytes()
    assert csv_p is not None and csv_p.is_file()

    by_name = {p.filename: p for p in plan.photos}
    assert by_name["01_orphan.jpg"].assigned_box_key == "UNASSIGNED_PRE_MARKER"
    assert by_name["02_box1_start.jpg"].assigned_box_key == "1"
    assert "AMBIGUOUS_BOUNDARY" not in by_name["02_box1_start.jpg"].flags
    assert by_name["03_box1_coin.jpg"].assigned_box_key == "1"
    assert "GAP_WARNING" in by_name["04_box1_late.jpg"].flags
    assert "AMBIGUOUS_BOUNDARY" in by_name["05_conflict.jpg"].flags
    assert by_name["06_paused.jpg"].assigned_box_key == "AMBIGUOUS_BOUNDARY_UNRESOLVED"
    assert by_name["07_box2_start.jpg"].assigned_box_key == "2"
    assert by_name["08_box2_coin.jpg"].assigned_box_key == "2"
    # Non-destructive: all 8 originals remain in inbox
    assert len(list(inbox.iterdir())) == 8


# ── 4. Two-Pass Extraction (Mocked Gemini Vision) ────────────────────────────


def test_extract_box_two_pass_and_count_guard(tmp_path: Path):
    box_dir = tmp_path / "1"
    box_dir.mkdir()
    _make_qr_photo(box_dir / "IMG_1.JPG", ["NUMISTA:BOX:001"])
    _make_qr_photo(box_dir / "IMG_2.JPG", [])

    calls = []

    class FakeModels:
        def generate_content(self, model, contents, config):
            calls.append(model)
            if model == GEMINI_FLASH_MODEL:
                return SimpleNamespace(
                    text=json.dumps({
                        "kind": "coin",
                        "year": "1885",
                        "mint_mark": "",
                        "mint_source": "unknown",
                        "denomination": "Morgan Dollar",
                        "series": "Morgan Silver Dollars",
                        "raw_summary": "1885 Morgan Dollar obverse",
                    })
                )
            assert model == GEMINI_PRO_MODEL
            return SimpleNamespace(
                text=json.dumps({
                    "manifest_declared_count": 3,
                    "needs_count_review": False,
                    "items": [
                        {
                            "item_index": 1,
                            "asset_class": "coin",
                            "year": "1885",
                            "mint_mark": "",
                            "mint_source": "unknown",
                            "denomination": "Morgan Dollar",
                            "series": "Morgan Silver Dollars",
                            "evidence_photos": ["IMG_1.JPG", "IMG_2.JPG"],
                        }
                    ],
                })
            )

    fake_client = SimpleNamespace(models=FakeModels())
    res = extract_box_items(box_dir, box_id="1", genai_client=fake_client)
    assert calls.count(GEMINI_FLASH_MODEL) == 2
    assert calls.count(GEMINI_PRO_MODEL) == 1
    assert res.needs_count_review is True  # declared 3 vs extracted 1
    assert len(res.items) == 1
    assert res.items[0].mint_mark == ""


# ── 5. Box 1 Fixture Matching (12/12 + 6 Decoy 1883-CCs), Ambiguity, Routing ──


def _build_box1_fixture_records():
    coins = []
    specs = [
        ("8bbb8461-523e-4af7-b7e5-c661349356ad", "1880", "S", "San Francisco", "UNC", "ST609"),
        ("12dc4c3e-e86b-47aa-a623-4c5593e55ead", "1881", "S", "San Francisco", "UNC", "ST609"),
        ("1cb54531-f3c4-4ac4-9d46-6c22c54314f1", "1882", "S", "San Francisco", "UNC", "ST609"),
        ("8e0431a7-1ef5-4272-bc72-e5a0727329a1", "1882", "CC", "Carson City", "UNC", "ST646A"),
        ("ae88570b-de48-4f3d-b158-dca826e27e82", "1883", "CC", "Carson City", "UNC", "ST646A"),
        ("1cdbe068-cb89-4d88-9b3d-7a5185c03a1d", "1884", "CC", "Carson City", "UNC", "ST646A"),
        ("7d324688-5958-44d6-a6f3-7bd5328c61ab", "1883", "O", "New Orleans", "UNC", "ST78"),
        ("829d113d-a2b0-4ad1-b937-2e15df528f94", "1884", "O", "New Orleans", "UNC", "ST78"),
        ("d4751df9-c36c-463b-9426-8c7ab25f4de3", "1885", "O", "New Orleans", "UNC", "ST78"),
        ("eb509379-3ec3-43f8-ab89-a5d7564b993a", "1885", "", "Philadelphia", "MS60", "ST639"),
        ("86ced921-7dd5-4295-ac9d-b8f5dc3e8ee2", "1886", "", "Philadelphia", "MS60", "ST639"),
        ("44f6667b-5247-4450-8511-b51fb1046a4f", "1887", "", "Philadelphia", "MS60", "ST639"),
    ]
    for doc_id, yr, mm, mfac, cond, sku in specs:
        coins.append((
            doc_id,
            {
                "Year": yr,
                "Mint Mark": mm,
                "mint_mark": mm,
                "mint": mfac,
                "Denomination": "Morgan Dollar",
                "Program/Series": "Morgan Silver Dollars",
                "Condition": cond,
                "Quantity": "1",
                "Retailer/Website": f"Littleton Coin Company (Item # {sku})",
                "Retailer Item No.": None,
                "Storage Location": f"Littleton Box {sku}",
                "storage_location": f"Littleton Box {sku}",
                "Personal Notes": f"Littleton Item # {sku}",
                "Personal Notes I": f"Littleton Item # {sku}",
                "Notes": None,
                "inventoryStatus": None,
            },
        ))
    # Add 6 decoy 1883-CC Morgans to prove multi-point disambiguation
    for i in range(6):
        coins.append((
            f"decoy_1883cc_{i}",
            {
                "Year": "1883",
                "Mint Mark": "CC",
                "mint_mark": "CC",
                "Denomination": "Dollar",
                "Program/Series": "Morgan Silver Dollar",
                "Condition": "NGC MS64",
                "Retailer/Website": "PCS Stamps & Coins",
                "Storage Location": "",
                "inventoryStatus": "UNCHECKED",
            },
        ))
    return {"coins": coins, "currency": [], "world_items": [], "stamps": []}


def test_box1_12_exact_matches_with_decoys_and_blank_mint_rule():
    records = _build_box1_fixture_records()
    box1_items = [
        ("1880", "S", "UNC", "ST609"),
        ("1881", "S", "UNC", "ST609"),
        ("1882", "S", "UNC", "ST609"),
        ("1882", "CC", "UNC", "ST646A"),
        ("1883", "CC", "UNC", "ST646A"),
        ("1884", "CC", "UNC", "ST646A"),
        ("1883", "O", "UNC", "ST78"),
        ("1884", "O", "UNC", "ST78"),
        ("1885", "O", "UNC", "ST78"),
        ("1885", "P", "MS60", "ST639"),
        ("1886", "P", "MS60", "ST639"),
        ("1887", "P", "MS60", "ST639"),
    ]
    extraction = BoxExtractionResult(
        box_key="1",
        box_label="Box 1",
        source_photos=["IMG_1454.JPG"],
        manifest_declared_count=12,
        items=[
            ExtractedBoxItem(
                item_index=i,
                asset_class="coin",
                year=yr,
                mint_mark=mm,
                mint_source="printed_label",
                denomination="Morgan Dollar",
                series="Morgan Silver Dollars",
                grade=cond,
                retailer="Littleton Coin Co.",
                sku=sku,
                holder_type="Littleton Display Case",
                evidence_photos=["IMG_1454.JPG"],
            )
            for i, (yr, mm, cond, sku) in enumerate(box1_items, start=1)
        ],
    )
    decisions = match_box_items(
        extraction,
        records,
        batch_label="Dec 2026",
        archive_gcs_uri="inventory_archives/2026-12/box_1_abc.zip",
        archive_sha256="a" * 64,
    )
    assert len(decisions) == 12
    assert all(d.bucket == "EXACT_MATCH" for d in decisions)
    st639 = [d for d in decisions if d.item.sku == "ST639"]
    assert len(st639) == 3
    for d in st639:
        assert "mint_philadelphia_equiv" in d.agree_points
        # Blank-mint rule: never write or invent Mint Mark / mint in proposed_diff
        assert "Mint Mark" not in d.proposed_diff
        assert "mint_mark" not in d.proposed_diff
        assert "mint" not in d.proposed_diff


def test_ambiguous_tie_routing_new_collections_and_historical_ref(tmp_path: Path):
    hist_dir = tmp_path / "hist"
    hist_dir.mkdir()
    (hist_dir / "structured_rows.json").write_text(
        json.dumps([
            {
                "Year": "1921",
                "Denomination": "Morgan Dollar",
                "Series": "Morgan Silver Dollars",
                "Invoice": "INV-99",
                "Purchase Date": "2020-05-01",
                "Retailer": "Heritage",
                "Cost": "$45.00",
            }
        ]),
        encoding="utf-8",
    )

    records = {
        "coins": [
            ("dup_a", {"Year": "1921", "Mint Mark": "S", "Denomination": "Morgan Dollar", "Program/Series": "Morgan"}),
            ("dup_b", {"Year": "1921", "Mint Mark": "S", "Denomination": "Morgan Dollar", "Program/Series": "Morgan"}),
        ],
        "currency": [],
        "world_items": [],
        "stamps": [],
    }
    extraction = BoxExtractionResult(
        box_key="2",
        box_label="Box 2",
        source_photos=["P1.JPG"],
        items=[
            ExtractedBoxItem(item_index=1, asset_class="coin", year="1921", mint_mark="S", mint_source="coin_visible", denomination="Morgan Dollar", series="Morgan"),
            ExtractedBoxItem(item_index=2, asset_class="medal", year="1969", denomination="Apollo 11 Medal", series="NASA Medals"),
            ExtractedBoxItem(item_index=3, asset_class="banknote", year="1934", denomination="$20 Silver Certificate", serial_or_catalog_no="A12345678B"),
            ExtractedBoxItem(item_index=4, asset_class="stamp", year="1918", denomination="24c Jenny Invert", scott_number="C3a"),
        ],
    )
    decisions = match_box_items(
        extraction,
        records,
        batch_label="Dec 2026",
        archive_gcs_uri="inventory_archives/2026-12/box_2_abc.zip",
        archive_sha256="b" * 64,
        historical_ref_dir=hist_dir,
    )
    assert decisions[0].bucket == "CLOSE_OR_AMBIGUOUS"
    assert len(decisions[0].top3_candidates) == 2
    assert len(decisions[0].historical_refs) == 1

    assert decisions[1].bucket == "NOT_FOUND" and decisions[1].target_collection_for_new == "coins"
    assert decisions[2].bucket == "NOT_FOUND" and decisions[2].target_collection_for_new == "currency"
    assert decisions[3].bucket == "NOT_FOUND" and decisions[3].target_collection_for_new == "stamps"
    for d in decisions[1:]:
        assert d.proposed_new_doc["is_demo"] is False
        assert d.proposed_new_doc["is_demo_cleared"] is False


# ── 6. Deterministic EXIF-Stripped ZIP Archive & GCS Gate ────────────────────


def test_deterministic_zip_strips_exif_and_gates_gcs_upload(tmp_path: Path):
    box_dir = tmp_path / "box1"
    box_dir.mkdir()
    _make_qr_photo(box_dir / "IMG_1.JPG", ["NUMISTA:BOX:001"], exif_dt="2026:12:11 11:43:15", gps=True, size=(3000, 2000))

    z1, idx1, sha1 = build_box_archive_zip(box_dir, "1", "Dec 2026", tmp_path / "zout1")
    z2, idx2, sha2 = build_box_archive_zip(box_dir, "1", "Dec 2026", tmp_path / "zout2")
    assert sha1 == sha2
    assert idx1.exif_stripped is True
    assert idx1.photos[0].resized_width == 2048

    # Verify resized JPEG inside ZIP has zero EXIF/GPS tags while index preserves captured_at
    with zipfile.ZipFile(z1, "r") as zf:
        jpg_bytes = zf.read("photos/IMG_1.jpg")
        with Image.open(io.BytesIO(jpg_bytes)) as im:
            assert len(im.getexif()) == 0
    assert idx1.photos[0].captured_at.startswith("2026-12-11T11:43:15")

    mock_gcs = MagicMock()
    assert upload_box_archive_gcs(z1, "gs://bkt/users/u/a.zip", sha1, write=False, storage_client=mock_gcs) == "DRY_RUN_SKIPPED"
    mock_gcs.bucket.assert_not_called()


# ── 7. Apply CLI Refusal Gates & Real Firestore Emulator Round-Trip ──────────


def test_apply_refusal_gates(tmp_path: Path):
    box_dir = tmp_path / "box1"
    box_dir.mkdir()
    _make_qr_photo(box_dir / "IMG_1.JPG", ["NUMISTA:BOX:001"])
    zpath, idx, zsha = build_box_archive_zip(box_dir, "1", "Dec 2026", tmp_path / "stage")

    extraction = BoxExtractionResult(box_key="1", box_label="Box 1", source_photos=["IMG_1.JPG"], items=[])
    _, mp, rp, _, sha8 = stage_box_outputs(
        "collector@example.com", extraction, [], zpath, idx, zsha, "Dec 2026", tmp_path / "stage"
    )

    with pytest.raises(ValueError, match="--sha8"):
        apply_inventory_manifest(mp, "collector@example.com", approved_csv=rp, sha8="00000000", deploy_card="DEC-999", write=True)

    with pytest.raises(ValueError, match="--deploy-card"):
        apply_inventory_manifest(mp, "collector@example.com", approved_csv=rp, sha8=sha8, deploy_card="BAD", write=True)

    with pytest.raises(ValueError, match="--approved-csv"):
        apply_inventory_manifest(mp, "collector@example.com", sha8=sha8, deploy_card="DEC-999", write=True)

    bad_csv = tmp_path / "bad.csv"
    bad_csv.write_text(
        "row_id,Reviewer verdict (APPROVE/REJECT/SELECT_DOC_ID/ADD_NEW),selected_doc_id\nBOX1_ITEM1,BOGUS,\n",
        encoding="utf-8",
    )
    with pytest.raises(ValueError, match="unknown verdict"):
        apply_inventory_manifest(mp, "collector@example.com", approved_csv=bad_csv, sha8=sha8, deploy_card="DEC-999", write=True)


def test_firestore_emulator_apply_idempotent_and_restore_roundtrip(tmp_path: Path):
    emu_host = os.environ.get("FIRESTORE_EMULATOR_HOST")
    if not emu_host:
        pytest.fail("FIRESTORE_EMULATOR_HOST must be set (run under firebase emulators:exec)")

    # Bypass local HTTP_PROXY when talking to localhost Firestore Emulator
    for k in ("HTTP_PROXY", "HTTPS_PROXY", "http_proxy", "https_proxy", "ALL_PROXY", "all_proxy"):
        os.environ.pop(k, None)
    os.environ["NO_PROXY"] = "127.0.0.1,localhost"
    os.environ["no_proxy"] = "127.0.0.1,localhost"

    from google.api_core.datetime_helpers import DatetimeWithNanoseconds
    from google.auth.credentials import AnonymousCredentials
    from google.cloud import firestore
    from google.cloud.firestore_v1.client import Client as RealFirestoreClient

    # numista_backend/conftest.py replaces firestore.Client with MagicMock for unit tests;
    # instantiate the real Firestore Client against FIRESTORE_EMULATOR_HOST here.
    db = RealFirestoreClient(project="demo-photo-inventory", credentials=AnonymousCredentials())
    email = "collector@example.com"
    uref = db.collection("users").document(email)
    uref.set({"role": "emulator_test"})

    orig_ts = DatetimeWithNanoseconds(2026, 12, 10, 20, 3, 4, 424000, tzinfo=datetime.timezone.utc)
    meta_ref = uref.collection("meta").document("valuation_state")
    meta_ref.set({"ok": True})

    st609_orig = {
        "Year": "1881",
        "Mint Mark": "S",
        "mint_mark": "S",
        "mint": "San Francisco",
        "Denomination": "Morgan Dollar",
        "Program/Series": "Morgan Silver Dollars",
        "Condition": "UNC",
        "Retailer/Website": "Littleton Coin Company (Item # ST609)",
        "Storage Location": "Littleton Box ST609",
        "storage_location": "Littleton Box ST609",
        "Personal Notes": "Littleton Item # ST609",
        "Personal Notes I": "Littleton Item # ST609",
        "created_at": orig_ts,
        "geo": firestore.GeoPoint(42.0, -71.0),
        "raw_sig": b"\x01\x02\x03",
        "meta_ref": meta_ref,
    }
    st639_orig = {
        "Year": "1885",
        "Mint Mark": "",
        "mint_mark": "",
        "mint": "Philadelphia",
        "Denomination": "Morgan Dollar",
        "Program/Series": "Morgan Silver Dollars",
        "Condition": "MS60",
        "Retailer/Website": "Littleton Coin Company (Item # ST639)",
        "Storage Location": "Littleton Box ST639",
        "storage_location": "Littleton Box ST639",
        "Notes": "",  # GEM Minor #1 empty-string shadowing check
        "Personal Notes": "Littleton Item # ST639",
        "Personal Notes I": "Littleton Item # ST639",
    }
    uref.collection("coins").document("emu_st609_1881s").set(st609_orig)
    uref.collection("coins").document("emu_st639_1885p").set(st639_orig)

    # Snapshot exact pre-write dicts from emulator
    pre_st609 = uref.collection("coins").document("emu_st609_1881s").get().to_dict()
    pre_st639 = uref.collection("coins").document("emu_st639_1885p").get().to_dict()

    box_dir = tmp_path / "box1"
    box_dir.mkdir()
    _make_qr_photo(box_dir / "IMG_1454.JPG", ["NUMISTA:BOX:001"])
    zpath, idx, zsha = build_box_archive_zip(box_dir, "1", "Dec 2026", tmp_path / "stage")

    extraction = BoxExtractionResult(
        box_key="1",
        box_label="Box 1",
        source_photos=["IMG_1454.JPG"],
        items=[
            ExtractedBoxItem(
                item_index=1, asset_class="coin", year="1881", mint_mark="S", mint_source="printed_label",
                denomination="Morgan Dollar", series="Morgan Silver Dollars", grade="UNC", retailer="Littleton", sku="ST609",
                evidence_photos=["IMG_1454.JPG"],
            ),
            ExtractedBoxItem(
                item_index=2, asset_class="coin", year="1885", mint_mark="P", mint_source="printed_label",
                denomination="Morgan Dollar", series="Morgan Silver Dollars", grade="MS60", retailer="Littleton", sku="ST639",
                evidence_photos=["IMG_1454.JPG"],
            ),
            ExtractedBoxItem(
                item_index=3, asset_class="stamp", year="1918", denomination="24c Jenny Invert",
                scott_number="C3a", evidence_photos=["IMG_1454.JPG"],
            ),
        ],
    )
    records = {
        "coins": [("emu_st609_1881s", pre_st609), ("emu_st639_1885p", pre_st639)],
        "currency": [],
        "world_items": [],
        "stamps": [],
    }
    decisions = match_box_items(
        extraction, records, batch_label="Dec 2026",
        archive_gcs_uri=f"inventory_archives/2026-12/box_1_{zsha[:8]}.zip",
        archive_sha256=zsha,
    )
    manifest, mp, rp, _, sha8 = stage_box_outputs(
        email, extraction, decisions, zpath, idx, zsha, "Dec 2026", tmp_path / "stage"
    )
    assert manifest.counts["EXACT_MATCH"] == 2
    assert manifest.counts["NOT_FOUND"] == 1

    # Approve the ADD_NEW stamp row in review CSV
    rows = list(csv.DictReader(open(rp, encoding="utf-8-sig")))
    for r in rows:
        if r["action_type"] == "ADD_NEW":
            r["Reviewer verdict (APPROVE/REJECT/SELECT_DOC_ID/ADD_NEW)"] = "ADD_NEW"
    approved_rp = tmp_path / "stage" / f"INVENTORY_REVIEW_BOX1_{sha8}_APPROVED.csv"
    with open(approved_rp, "w", newline="\n", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=list(rows[0].keys()), lineterminator="\n")
        w.writeheader()
        w.writerows(rows)

    res1 = apply_inventory_manifest(
        mp, email, approved_csv=approved_rp, sha8=sha8, deploy_card="DEC-999",
        write=True, skip_gcs=True, db=db,
    )
    assert res1["applied_updates"] == 2
    assert res1["applied_creates"] == 1
    assert res1["failed"] == 0

    after_609 = uref.collection("coins").document("emu_st609_1881s").get().to_dict()
    after_639 = uref.collection("coins").document("emu_st639_1885p").get().to_dict()
    assert after_609["Storage Location"] == "Box 1 | Littleton Box ST609"
    assert after_609["inventoryStatus"] == "INVENTORIED"
    # Blank-mint rule & GEM Minor #1
    assert after_639["Mint Mark"] == ""
    assert after_639["mint"] == "Philadelphia"
    assert after_639["Notes"] == "Littleton Item # ST639 | [Inventoried Dec 2026 - Box 1]"

    stamps = list(uref.collection("stamps").stream())
    assert len(stamps) == 1
    s_doc = stamps[0].to_dict()
    assert s_doc["is_demo"] is False
    assert s_doc["is_demo_cleared"] is False
    assert s_doc["scott_number"] == "C3a"

    assert uref.collection("inventory_boxes").document("box_1").get().exists

    # Idempotent second apply
    res2 = apply_inventory_manifest(
        mp, email, approved_csv=approved_rp, sha8=sha8, deploy_card="DEC-999",
        write=True, skip_gcs=True, db=db,
    )
    assert res2["applied_creates"] == 0
    assert res2["backup_preserved_existing"] is True
    after_609_again = uref.collection("coins").document("emu_st609_1881s").get().to_dict()
    assert after_609_again["Storage Location"] == "Box 1 | Littleton Box ST609"
    assert after_609_again["Personal Notes"].count("[Inventoried Dec 2026 - Box 1]") == 1

    # Restore from backup -> exact lossless equality
    rest = restore_from_backup(
        res1["backup_path"], email, deploy_card="DEC-999", write=True, db=db
    )
    assert rest["restored"] == 2
    assert rest["deleted"] == 1
    assert rest["ledger_restored"] is True

    restored_609 = uref.collection("coins").document("emu_st609_1881s").get().to_dict()
    restored_639 = uref.collection("coins").document("emu_st639_1885p").get().to_dict()
    assert restored_609 == pre_st609
    assert restored_639 == pre_st639
    assert len(list(uref.collection("stamps").stream())) == 0
    assert not uref.collection("inventory_boxes").document("box_1").get().exists
