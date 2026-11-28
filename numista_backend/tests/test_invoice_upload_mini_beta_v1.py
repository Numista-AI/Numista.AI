"""
Regression & acceptance tests for Invoice Upload Mini-Beta v1:
- Redacted 2-order US Mint 26RG fixture (zero PII)
- Non-pack-expanded unit_cost_cents idempotency (never divides $107.00 by qty=2 -> $54.75)
- Per-page PDF splitting & strict per-order isolation (shipping/fees/dates never bleed)
- Integer-cent largest-remainder per-unit fee allocation ([498, 497] for $9.95 / 2)
- Arithmetic sanity validator failing closed to Needs review (+/-1 cent)
"""

import io
import json
import re
import sys
from pathlib import Path
from unittest.mock import MagicMock, patch

from pypdf import PdfWriter

BACKEND_DIR = Path(__file__).resolve().parent.parent
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))

import main  # noqa: E402
from services.us_mint_catalog_service import enrich_us_mint_item  # noqa: E402
from tests.test_v8_18_15e_regression import (  # noqa: E402
    InMemoryFirestore,
    MockGCSBlob,
    MockGCSClient,
)

FIXTURE_PATH = Path(__file__).resolve().parent / "fixtures" / "redacted_usmint_two_order_26rg.json"


def _build_blank_two_page_pdf() -> bytes:
    writer = PdfWriter()
    writer.add_blank_page(width=612, height=792)
    writer.add_blank_page(width=612, height=792)
    buf = io.BytesIO()
    writer.write(buf)
    return buf.getvalue()


def test_redacted_fixture_has_zero_pii():
    raw_text = FIXTURE_PATH.read_text(encoding="utf-8")
    assert re.search(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}", raw_text) is None
    assert re.search(r"\b\d{3}[-.\s]?\d{3}[-.\s]?\d{4}\b", raw_text) is None
    assert re.search(r"\b\d{1,5}\s+[A-Z][a-z]+\s+(?:St|Ave|Rd|Dr|Ln|Blvd|Way|Ct)\b", raw_text) is None


def test_redacted_two_order_fixture_normalization_and_fee_isolation():
    payload = json.loads(FIXTURE_PATH.read_text(encoding="utf-8"))
    rows = main.normalize_and_validate_receipt(payload, fname="redacted_two_orders.pdf")

    assert len(rows) == 2
    by_inv = {r["invoice_number"]: r for r in rows}
    assert set(by_inv.keys()) == {"USM25343756", "USM25258130"}

    r1 = by_inv["USM25343756"]
    assert r1["purchase_date"] == "2026-11-19"
    assert r1["Quantity"] == 2
    assert r1["Cost"] == 107.00
    assert r1["Purchase Cost"] == 107.00
    assert r1["unit_cost_cents"] == 10700
    assert r1["line_total"] == 214.00
    assert r1["line_total_cents"] == 21400
    assert r1["allocated_fees"] == 0.0
    assert r1["allocated_fee_cents"] == 0
    assert r1["allocated_fee_per_unit_cents"] == [0, 0]
    assert r1["math_check_passed"] is True
    assert r1["review_needed"] is False

    r2 = by_inv["USM25258130"]
    assert r2["purchase_date"] == "2026-11-18"
    assert r2["Quantity"] == 2
    assert r2["Cost"] == 107.00
    assert r2["Purchase Cost"] == 107.00
    assert r2["unit_cost_cents"] == 10700
    assert r2["line_total"] == 214.00
    assert r2["line_total_cents"] == 21400
    assert r2["allocated_fees"] == 9.95
    assert r2["shipping_fee"] == 9.95
    assert r2["allocated_fee_cents"] == 995
    assert r2["allocated_fee_per_unit_cents"] == [498, 497]
    assert sum(r2["allocated_fee_per_unit_cents"]) == 995
    assert r2["order_landed_total"] == 223.95
    assert r2["math_check_passed"] is True
    assert r2["review_needed"] is False


def test_enrich_26rg_preserves_unit_cost_and_is_idempotent():
    doc = {
        "Retailer Item No.": "26RG",
        "Quantity": 2,
        "Cost": 107.00,
        "unit_price": 107.00,
        "line_total": 214.00,
    }
    first = enrich_us_mint_item(doc)
    assert first["unit_cost_cents"] == 10700
    assert first["unit_cost"] == 107.00
    assert first["line_total_cents"] == 21400
    assert first["line_total"] == 214.00
    assert first["pricing_contract_version"] == "v2_unit_and_line"

    # Simulate commit-time re-enrichment (main.py:3663 / :3914) -> must NOT divide again!
    second = enrich_us_mint_item(first)
    assert second["unit_cost_cents"] == 10700
    assert second["unit_cost"] == 107.00
    assert second["line_total_cents"] == 21400
    assert second["line_total"] == 214.00


def test_multipage_pdf_worker_splits_pages_and_persists_isolated_orders():
    payload = json.loads(FIXTURE_PATH.read_text(encoding="utf-8"))
    pdf_bytes = _build_blank_two_page_pdf()

    mock_db = InMemoryFirestore()
    user_email = "collector@example.com"
    session_id = "sess_two_order_26rg"
    fname = "redacted_26rg_2orders.pdf"
    blob_path = f"{user_email}/imports/{session_id}/raw/{fname}"

    mock_db.document(f"users/{user_email}/import_sessions/{session_id}").set({
        "session_id": session_id,
        "status": "processing",
        "per_file": [{"name": fname, "type": "pdf", "status": "queued"}],
    })

    resp_p1 = MagicMock()
    resp_p1.text = json.dumps(payload[0])
    resp_p2 = MagicMock()
    resp_p2.text = json.dumps(payload[1])
    mock_genai = MagicMock()
    mock_genai.models.generate_content.side_effect = [resp_p1, resp_p2]

    mock_gcs = MockGCSClient({blob_path: MockGCSBlob(content_bytes=pdf_bytes)})

    with patch.object(main, "db", mock_db), \
         patch.object(main, "gcs_client", mock_gcs), \
         patch.object(main, "genai_client", mock_genai), \
         patch.object(main, "classify_document_bytes", return_value={"document_type": "invoice"}):
        main._execute_import_process_worker(user_email, session_id, mask_pii=True)

    assert mock_genai.models.generate_content.call_count == 2

    receipt_paths = sorted(k for k in mock_db.store if k.startswith(f"users/{user_email}/receipts/"))
    assert receipt_paths == [
        f"users/{user_email}/receipts/rec_redacted_26rg_2orders_o1",
        f"users/{user_email}/receipts/rec_redacted_26rg_2orders_o2",
    ]
    rec1 = mock_db.store[receipt_paths[0]]
    rec2 = mock_db.store[receipt_paths[1]]
    assert rec1["invoice_number"] == "USM25343756"
    assert rec1["invoice_date"] == "2026-11-19"
    assert rec1["shipping_fee"] == 0.0
    assert rec1["total_amount"] == 214.00
    assert rec2["invoice_number"] == "USM25258130"
    assert rec2["invoice_date"] == "2026-11-18"
    assert rec2["shipping_fee"] == 9.95
    assert rec2["total_amount"] == 223.95

    queue_rows = [
        v for k, v in mock_db.store.items()
        if k.startswith(f"users/{user_email}/review_queue/")
    ]
    assert len(queue_rows) == 2
    q_by_inv = {q["invoice_number"]: q for q in queue_rows}
    assert q_by_inv["USM25343756"]["purchase_date"] == "2026-11-19"
    assert q_by_inv["USM25343756"]["allocated_fees"] == 0.0
    assert q_by_inv["USM25343756"]["unit_cost_cents"] == 10700
    assert q_by_inv["USM25258130"]["purchase_date"] == "2026-11-18"
    assert q_by_inv["USM25258130"]["allocated_fees"] == 9.95
    assert q_by_inv["USM25258130"]["unit_cost_cents"] == 10700

    sess = mock_db.store[f"users/{user_email}/import_sessions/{session_id}"]
    assert sess["status"] == "done"
    assert sess["summary"]["receipts_parsed"] == 2
    assert sess["summary"]["coins_identified"] == 4


def test_math_guard_flags_line_and_order_mismatches():
    # (a) Deliberate line mismatch: 2 x $54.75 != $214.00
    bad_line = {
        "retailer": "United States Mint",
        "invoice_number": "USM99990001",
        "invoice_date": "2026-11-18",
        "subtotal": 214.00,
        "shipping_fee": 0.00,
        "total_amount": 214.00,
        "line_items": [
            {
                "Program/Series": "Proof Sets",
                "Year": "2026",
                "unit_price": 54.75,
                "Cost": 54.75,
                "line_total": 214.00,
                "qty": 2,
                "item_number": "26RG",
            }
        ],
    }
    res_line = main.normalize_and_validate_receipt(bad_line)
    assert len(res_line) == 1
    assert res_line[0]["math_check_passed"] is False
    assert res_line[0]["review_needed"] is True
    assert res_line[0]["confidence_score"] <= 0.75
    assert "54.75" in res_line[0]["needs_review_reason"]

    # (b) Deliberate order total mismatch: $214.00 + $9.95 != $250.00
    bad_total = {
        "retailer": "United States Mint",
        "invoice_number": "USM99990002",
        "invoice_date": "2026-11-18",
        "subtotal": 214.00,
        "shipping_fee": 9.95,
        "total_amount": 250.00,
        "line_items": [
            {
                "Program/Series": "Proof Sets",
                "Year": "2026",
                "unit_price": 107.00,
                "Cost": 107.00,
                "line_total": 214.00,
                "qty": 2,
                "item_number": "26RG",
            }
        ],
    }
    res_total = main.normalize_and_validate_receipt(bad_total)
    assert len(res_total) == 1
    assert res_total[0]["math_check_passed"] is False
    assert res_total[0]["review_needed"] is True
    assert res_total[0]["confidence_score"] <= 0.75
    assert "250.00" in res_total[0]["needs_review_reason"]


def test_r2_26rg_canonical_enrichment_distinct_fields_and_no_copper():
    """R2 (h), (l), D11, D13: 26RG resolves Mint Mark S, strips leaked '2', distinct fields, non-Copper metal, clean source."""
    payload = {
        "retailer": "United States Mint",
        "invoice_number": "USM25258130",
        "invoice_date": "2026-11-18",
        "subtotal": 214.00,
        "shipping_fee": 9.95,
        "tax_fee": 0.00,
        "total_amount": 223.95,
        "line_items": [
            {
                "Program/Series": "Semiquincentennial Proof Set 2",
                "Theme/Subject": "Semiquincentennial Proof Set",
                "Year": "2026",
                "Mint Mark": "",
                "Denomination": "Set",
                "Condition": "Proof",
                "Strike Type": "Proof",
                "unit_price": 107.00,
                "Cost": 107.00,
                "line_total": 214.00,
                "qty": 2,
                "item_number": "26RG",
                "Personal Notes": "26RG 2026 Semiquincentennial Clad Proof Set",
            }
        ],
    }
    rows = main.normalize_and_validate_receipt(payload, fname="redacted_26rg.pdf")
    assert len(rows) == 1
    row = rows[0]

    assert row["Mint Mark"] == "S"
    assert row["Program/Series"] == "US Mint Annual Proof Sets"
    assert "2" not in row["Program/Series"]
    assert row["Theme/Subject"] == "2026 Semiquincentennial (250th Anniversary) 10-Coin Proof Set"
    assert row["Program/Series"] != row["Theme/Subject"]
    assert row["Condition"] == "Ungraded (OGP)"
    assert row["Strike Type"] == "Proof"
    assert row["Condition"] != row["Strike Type"]
    assert row["Metal Content"] != "Copper"
    assert row["Metal Content"].startswith("Mixed Clad")
    assert row["Original Description from source"]
    assert row["Original Description from source"] != "N/A"
    assert row["source_label"] == "US Mint Invoice"
    assert row["allocated_fee_scope"] == "order_line"
    assert row["math_check_passed"] is True
    assert row["review_needed"] is False


def test_r2_two_order_fixture_paper_trail_linked_units_and_total_purchase_value():
    """R2 (j), D12: Paper Trail shows 2 linked per order and summary.total_purchase_value == 437.95 (never 428.00)."""
    payload = json.loads(FIXTURE_PATH.read_text(encoding="utf-8"))
    pdf_bytes = _build_blank_two_page_pdf()

    mock_db = InMemoryFirestore()
    user_email = "collector@example.com"
    session_id = "sess_r2_two_order"
    fname = "redacted_26rg_2orders.pdf"
    blob_path = f"{user_email}/imports/{session_id}/raw/{fname}"

    mock_db.document(f"users/{user_email}/import_sessions/{session_id}").set({
        "session_id": session_id,
        "status": "processing",
        "per_file": [{"name": fname, "type": "pdf", "status": "queued"}],
    })

    resp_p1 = MagicMock()
    resp_p1.text = json.dumps(payload[0])
    resp_p2 = MagicMock()
    resp_p2.text = json.dumps(payload[1])
    mock_genai = MagicMock()
    mock_genai.models.generate_content.side_effect = [resp_p1, resp_p2]
    mock_gcs = MockGCSClient({blob_path: MockGCSBlob(content_bytes=pdf_bytes)})

    with patch.object(main, "db", mock_db), \
         patch.object(main, "gcs_client", mock_gcs), \
         patch.object(main, "genai_client", mock_genai), \
         patch.object(main, "classify_document_bytes", return_value={"document_type": "invoice"}):
        main._execute_import_process_worker(user_email, session_id, mask_pii=True)

    sess = mock_db.store[f"users/{user_email}/import_sessions/{session_id}"]
    assert sess["summary"]["coins_identified"] == 4
    assert sess["summary"]["receipts_parsed"] == 2
    assert sess["summary"]["total_purchase_value"] == 437.95
    assert sess["summary"]["total_purchase_value"] != 428.00
    assert sess["summary"]["total_items_value"] == 428.00
    assert sess["summary"]["total_shipping_fees"] == 9.95

    rec1 = mock_db.store[f"users/{user_email}/receipts/rec_redacted_26rg_2orders_o1"]
    rec2 = mock_db.store[f"users/{user_email}/receipts/rec_redacted_26rg_2orders_o2"]
    assert rec1["linked_units_count"] == 2
    assert rec2["linked_units_count"] == 2

    # Verify GET /api/receipts handler returns linked_units_count == 2
    with patch.object(main, "db", mock_db), \
         patch.object(main, "_authenticate_request", return_value=user_email):
        api_res = main.list_receipts(user_email=user_email, session_id=session_id, _user={"email": user_email})
    by_inv = {r["invoice_number"]: r for r in api_res["receipts"]}
    assert by_inv["USM25343756"]["linked_units_count"] == 2
    assert by_inv["USM25343756"]["total_amount"] == 214.00
    assert by_inv["USM25258130"]["linked_units_count"] == 2
    assert by_inv["USM25258130"]["total_amount"] == 223.95

    # Verify zero PII keys/strings leaked into Firestore docs (strip GCP project bucket ID before 10-digit check)
    dumped = re.sub(r"studio-\d{10}-[a-z0-9]+", "", json.dumps(mock_db.store, default=str))
    assert re.search(r"\b\d{3}[-.\s]?\d{3}[-.\s]?\d{4}\b", dumped) is None
    assert re.search(r"\b[A-Za-z0-9._%+-]+@(?!example\.com)[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b", dumped) is None


def test_r2_commit_reviews_preserves_single_order_fee():
    """R2 (j), D12: Committing USM25258130 (QTY=2) keeps allocated_fees == 9.95 (never doubled to 19.90)."""
    import asyncio

    mock_db = InMemoryFirestore()
    user_email = "collector@example.com"
    doc_id = "doc_usm25258130_26rg"
    mock_db.document(f"users/{user_email}/review_queue/{doc_id}").set({
        "Year": "2026",
        "Mint Mark": "S",
        "Denomination": "Set",
        "Program/Series": "US Mint Annual Proof Sets",
        "Theme/Subject": "2026 Semiquincentennial (250th Anniversary) 10-Coin Proof Set",
        "Condition": "Ungraded (OGP)",
        "Strike Type": "Proof",
        "Metal Content": "Mixed Clad (Cupronickel / Copper-Plated Zinc / Manganese-Brass)",
        "Cost": 107.00,
        "Purchase Cost": 107.00,
        "Quantity": 2,
        "allocated_fees": 9.95,
        "shipping_fee": 9.95,
        "allocated_fee_cents": 995,
        "allocated_fee_per_unit_cents": [498, 497],
        "allocated_fee_scope": "order_line",
        "retailer_invoice_num": "USM25258130",
        "retailer_item_num": "26RG",
        "status": "pending",
    })

    req = main.CommitReviewsRequest(user_email=user_email, review_ids=[doc_id])
    with patch.object(main, "db", mock_db):
        res = asyncio.run(
            main.commit_reviews(req, background_tasks=None, _user={"email": user_email})
        )

    assert res["committed"] == 1
    committed_coin = mock_db.store[f"users/{user_email}/coins/{doc_id}"]
    assert committed_coin["Quantity"] == 2
    assert committed_coin["Cost"] == 107.00
    assert committed_coin["allocated_fees"] == 9.95
    assert committed_coin["allocated_fee_cents"] == 995
    assert committed_coin["allocated_fees"] != 19.90
    assert committed_coin["allocated_fee_scope"] == "order_line"


def test_r2_confidence_and_data_quality_gates():
    """R2 (k): Blank required Mint Mark, duplicate Series/Theme, and Condition == Strike Type block 100% confidence."""
    # 1. Missing Mint Mark on 2026 Proof Set (non-catalog SKU)
    missing_mm = {
        "retailer": "United States Mint",
        "invoice_number": "INV-QUAL-1",
        "line_items": [{
            "Year": "2026",
            "Mint Mark": "",
            "Denomination": "Set",
            "Program/Series": "US Mint Annual Proof Sets",
            "Theme/Subject": "Custom 2026 Proof Set",
            "Condition": "Ungraded (OGP)",
            "Strike Type": "Proof",
            "unit_price": 50.00,
            "Cost": 50.00,
            "line_total": 50.00,
            "qty": 1,
        }],
    }
    res_mm = main.normalize_and_validate_receipt(missing_mm)
    assert res_mm[0]["review_needed"] is True
    assert res_mm[0]["confidence_score"] <= 0.75
    assert "Mint Mark" in res_mm[0]["needs_review_reason"]

    # 2. Catalog-verified no-mint-mark SKU (26XL) stays exempt from missing-MM penalty
    verified_nmm = {
        "retailer": "United States Mint",
        "invoice_number": "INV-QUAL-2",
        "line_items": [{
            "Year": "2026",
            "Mint Mark": "",
            "Denomination": "Dollar",
            "Program/Series": "Morgan and Peace Silver Dollars",
            "Theme/Subject": "Peace Dollar Reverse Proof",
            "Condition": "PR-70",
            "Strike Type": "Reverse Proof",
            "item_number": "26XL",
            "unit_price": 173.00,
            "Cost": 173.00,
            "line_total": 173.00,
            "qty": 1,
        }],
    }
    res_nmm = main.normalize_and_validate_receipt(verified_nmm)
    assert res_nmm[0]["mint_mark_verified_none"] is True
    assert res_nmm[0]["review_needed"] is False

    # 3. Near-duplicate Program/Series and Theme/Subject (leaked trailing digit)
    dup_series = {
        "retailer": "Example Dealer",
        "invoice_number": "INV-QUAL-3",
        "line_items": [{
            "Year": "2024",
            "Mint Mark": "D",
            "Denomination": "Dollar",
            "Program/Series": "Innovation Dollar 2",
            "Theme/Subject": "Innovation Dollar",
            "Condition": "Ungraded",
            "Strike Type": "Uncirculated",
            "unit_price": 10.00,
            "Cost": 10.00,
            "line_total": 20.00,
            "qty": 2,
        }],
    }
    res_dup = main.normalize_and_validate_receipt(dup_series)
    assert res_dup[0]["review_needed"] is True
    assert res_dup[0]["confidence_score"] <= 0.75

    # 4. Condition == Strike Type ('Proof' == 'Proof')
    dup_cond = {
        "retailer": "Example Dealer",
        "invoice_number": "INV-QUAL-4",
        "line_items": [{
            "Year": "2024",
            "Mint Mark": "S",
            "Denomination": "Half Dollar",
            "Program/Series": "Kennedy Half Dollars",
            "Theme/Subject": "Kennedy Proof",
            "Condition": "Proof",
            "Strike Type": "Proof",
            "unit_price": 15.00,
            "Cost": 15.00,
            "line_total": 15.00,
            "qty": 1,
        }],
    }
    res_cond = main.normalize_and_validate_receipt(dup_cond)
    assert res_cond[0]["review_needed"] is True
    assert res_cond[0]["confidence_score"] <= 0.75

