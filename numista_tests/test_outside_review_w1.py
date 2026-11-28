import ast
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MAIN_PY = ROOT / "numista_backend" / "main.py"
IMPORT_ROUTES_PY = ROOT / "numista_backend" / "routes" / "import_routes.py"


def _load_main_source() -> str:
    return MAIN_PY.read_text(encoding="utf-8")


def test_ai1_photo_id_fast_save_and_size_guard_exist():
    src = _load_main_source()
    assert '@app.post("/api/photo_id/save")' in src
    assert "def _guard_firestore_doc_size(" in src
    assert "def _make_jpeg_thumbnail_b64(" in src
    assert "check_and_enforce_coin_limit(user_email)" in src

    # Extract and execute _guard_firestore_doc_size in isolation
    tree = ast.parse(src)
    fn_src = None
    for node in tree.body:
        if isinstance(node, ast.FunctionDef) and node.name == "_guard_firestore_doc_size":
            fn_src = ast.get_source_segment(src, node)
            break
    assert fn_src is not None
    ns = {"json": json}
    exec(fn_src, ns)
    guard = ns["_guard_firestore_doc_size"]

    huge_doc = {
        "Year": "2026",
        "Denomination": "Silver Eagle",
        "image_url_obverse": "data:image/jpeg;base64," + ("A" * 900_000),
        "image_url_reverse": "data:image/jpeg;base64," + ("B" * 200_000),
        "image_url_obverse_gcs": "gs://bucket/obv.jpg",
        "image_url_reverse_gcs": "gs://bucket/rev.jpg",
    }
    trimmed = guard(huge_doc, max_bytes=850_000)
    assert trimmed["image_url_obverse"] == ""
    assert trimmed["image_url_reverse"] == ""
    assert trimmed["image_url_obverse_gcs"] == "gs://bucket/obv.jpg"
    assert len(json.dumps(trimmed).encode("utf-8")) < 850_000


def test_ai2_no_hardcoded_cardboard_holder_default():
    src = _load_main_source()
    assert 'storage_location or "Cardboard Holder / Binder"' not in src
    assert 'storage_location or ""' in src


def test_ai3_collection_routing_and_dollar_sign_preserved():
    main_src = _load_main_source()
    imp_src = IMPORT_ROUTES_PY.read_text(encoding="utf-8")

    # Denomination must NOT be stripped of leading '$'
    assert "for fld in ('Cost', 'Denomination'):" not in main_src
    assert "for fld in ('Cost',):" in main_src

    # commit_reviews & spreadsheet ingest route paper_currency -> currency and medal/other -> world_items
    assert "currency_ref = user_ref.collection('currency')" in main_src
    assert "world_ref = user_ref.collection('world_items')" in main_src
    assert "users/{owner_key}/currency" in main_src
    assert "users/{owner_key}/world_items" in main_src

    # commit_batch routes by item_type
    assert 'if _it == "paper_currency":' in imp_src
    assert "users/{owner}/currency" in imp_src
    assert "users/{owner}/world_items" in imp_src


def test_ai4_spreadsheet_accumulates_total_purchase_value():
    src = _load_main_source()
    assert 'summary["total_purchase_value"]' in src
