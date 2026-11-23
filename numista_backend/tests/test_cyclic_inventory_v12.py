"""
tests/test_cyclic_inventory_v12.py
----------------------------------
Comprehensive verification suite for Plan B Cyclic Inventory v1.2 (6c8acacd)
including Reviewer Notes N1, N4, §2.8 Privacy/Ownership, D1 Standing Rule,
B-A1..B-A6, and P5 Exact-Request OCR/AI Non-Training Assertions.
"""

from __future__ import annotations

import io
import json
import pathlib
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, List, Optional
from unittest.mock import MagicMock, patch

import pytest
import qrcode
from fastapi.testclient import TestClient
from PIL import Image

import main as backend_main
from routes import inventory_routes, morgan_routes
from services import inventory_service
from services.inventory_service import (
    DEFAULT_INVENTORY_OCR_PROCESSOR,
    DOCUMENT_AI_TIMEOUT_SECONDS,
    GEMINI_TIMEOUT_MS,
    NO_TRAIN_HTTP_HEADERS,
    NO_TRAIN_LABELS,
    apply_cycle_skip,
    call_document_ai_inventory_ocr,
    call_gemini_inventory_reader,
    decode_qr_and_orient,
    get_monthly_scan_page_limit,
    has_cyclic_inventory_access,
    resolve_coin_effective_value_usd,
    select_cycle_items,
)


# ── In-Memory Firestore & GCS Fakes for Deterministic End-to-End API Tests ────

class _FakeDocSnap:
    def __init__(self, doc_id: str, data: Optional[Dict[str, Any]], ref=None):
        self.id = doc_id
        self._data = dict(data) if data is not None else None
        self.exists = data is not None
        self.reference = ref

    def to_dict(self) -> Optional[Dict[str, Any]]:
        return dict(self._data) if self._data is not None else None


class _FakeCollection:
    def __init__(self, store: Dict[str, Dict[str, Any]], path: str, parent=None):
        self._store = store
        self._path = path
        self.parent = parent

    def document(self, doc_id: Optional[str] = None):
        if not doc_id:
            doc_id = f"auto_{len(self._store) + 1}"
        return _FakeDocRef(self._store, f"{self._path}/{doc_id}", doc_id, parent=self)

    def stream(self):
        prefix = f"{self._path}/"
        out = []
        for k, v in list(self._store.items()):
            if k.startswith(prefix) and "/" not in k[len(prefix):]:
                doc_id = k[len(prefix):]
                out.append(_FakeDocSnap(doc_id, v, ref=self.document(doc_id)))
        return out

    def where(self, field: str, op: str, value: Any):
        return _FakeQuery(self._store, self._path, [(field, op, value)])


class _FakeQuery:
    def __init__(self, store: Dict[str, Dict[str, Any]], coll_name: str, filters: List[tuple], is_group: bool = False):
        self._store = store
        self._coll_name = coll_name
        self._filters = filters
        self._is_group = is_group

    def where(self, field: str, op: str, value: Any):
        return _FakeQuery(self._store, self._coll_name, self._filters + [(field, op, value)], is_group=self._is_group)

    def stream(self):
        out = []
        for k, v in list(self._store.items()):
            parts = k.split("/")
            if self._is_group:
                if len(parts) < 2 or parts[-2] != self._coll_name:
                    continue
                parent_path = "/".join(parts[:-2])
                parent_id = parts[-3] if len(parts) >= 3 else ""
                parent_doc = _FakeDocRef(self._store, parent_path, parent_id)
                parent_coll = _FakeCollection(self._store, "/".join(parts[:-1]), parent=parent_doc)
                ref = _FakeDocRef(self._store, k, parts[-1], parent=parent_coll)
            else:
                prefix = f"{self._coll_name}/"
                if not k.startswith(prefix) or "/" in k[len(prefix):]:
                    continue
                ref = _FakeDocRef(self._store, k, parts[-1])
            ok = True
            for field, op, val in self._filters:
                if op == "==" and v.get(field) != val:
                    ok = False
                    break
            if ok:
                out.append(_FakeDocSnap(parts[-1], v, ref=ref))
        return out


class _FakeDocRef:
    def __init__(self, store: Dict[str, Dict[str, Any]], path: str, doc_id: str, parent=None):
        self._store = store
        self._path = path
        self.id = doc_id
        self.parent = parent

    def collection(self, name: str):
        return _FakeCollection(self._store, f"{self._path}/{name}", parent=self)

    def get(self, transaction=None):
        return _FakeDocSnap(self.id, self._store.get(self._path), ref=self)

    def set(self, data: Dict[str, Any], merge: bool = False):
        if merge and self._path in self._store:
            merged = dict(self._store[self._path])
            merged.update(data)
            self._store[self._path] = merged
        else:
            self._store[self._path] = dict(data)

    def update(self, data: Dict[str, Any]):
        if self._path not in self._store:
            raise KeyError(self._path)
        self._store[self._path].update(data)

    def delete(self):
        self._store.pop(self._path, None)


class _FakeTransaction:
    def __init__(self):
        self._id = b"fake_tx"
        self._max_attempts = 1
        self._read_only = False

    def _begin(self, retry_id=None):
        pass

    def _commit(self):
        pass

    def _rollback(self):
        pass

    def _clean_up(self):
        pass

    @property
    def in_progress(self):
        return False

    def update(self, ref: _FakeDocRef, data: Dict[str, Any]):
        ref.update(data)


class _FakeFirestoreDB:
    def __init__(self):
        self.store: Dict[str, Dict[str, Any]] = {}

    def collection(self, name: str):
        return _FakeCollection(self.store, name)

    def collection_group(self, name: str):
        return _FakeQuery(self.store, name, [], is_group=True)

    def transaction(self):
        return _FakeTransaction()


class _FakeBlob:
    def __init__(self, bucket_store: Dict[str, Dict[str, Any]], name: str):
        self._bucket_store = bucket_store
        self.name = name
        self.made_public = False

    def upload_from_string(self, data: bytes, content_type: str = "application/octet-stream"):
        self._bucket_store[self.name] = {
            "bytes": data,
            "content_type": content_type,
            "public": False,
        }

    def make_public(self):
        self.made_public = True
        if self.name in self._bucket_store:
            self._bucket_store[self.name]["public"] = True

    def delete(self):
        self._bucket_store.pop(self.name, None)


class _FakeBucket:
    def __init__(self, store: Dict[str, Dict[str, Any]]):
        self._store = store

    def blob(self, name: str):
        return _FakeBlob(self._store, name)


class _FakeStorageClient:
    def __init__(self):
        self.buckets: Dict[str, Dict[str, Dict[str, Any]]] = {}

    def bucket(self, name: str):
        return _FakeBucket(self.buckets.setdefault(name, {}))


def _make_qr_png_bytes(payload: str, rotate_deg: int = 0) -> bytes:
    """Generates a real scannable PNG image containing a QR code, optionally rotated."""
    qr = qrcode.QRCode(
        version=2,
        error_correction=qrcode.constants.ERROR_CORRECT_H,
        box_size=8,
        border=4,
    )
    qr.add_data(payload)
    qr.make(fit=True)
    qr_img = qr.make_image(fill_color="black", back_color="white").convert("RGB")
    canvas = Image.new("RGB", (600, 600), "white")
    canvas.paste(qr_img, (120, 120))
    if rotate_deg:
        canvas = canvas.rotate(rotate_deg, expand=True)
    buf = io.BytesIO()
    canvas.save(buf, format="PNG")
    return buf.getvalue()


# ── 1. Grouping, Rounding, Non-Repeat & High-Value Tests (B-A1) ───────────────

def test_hierarchical_grouping_and_whole_box_packing():
    coins = [
        # Whole Box 3 (4 Morgan Dollars)
        {"id": "c1", "storageLocation": "Box 3", "programSeries": "Morgan Dollars", "year": "1881"},
        {"id": "c2", "storageLocation": "Box 3", "programSeries": "Morgan Dollars", "year": "1882"},
        {"id": "c3", "storageLocation": "Box 3", "programSeries": "Morgan Dollars", "year": "1883"},
        {"id": "c4", "storageLocation": "Box 3", "programSeries": "Morgan Dollars", "year": "1884"},
        # Blank location -> fallback 1: programSeries
        {"id": "c5", "storageLocation": "", "programSeries": "Peace Dollars", "year": "1922"},
        {"id": "c6", "storageLocation": "", "programSeries": "Peace Dollars", "year": "1923"},
        # Blank location & series -> fallback 2: denomination
        {"id": "c7", "storageLocation": "", "programSeries": "", "denomination": "Half Dollar", "year": "1942"},
        # Blank location, series & denom -> fallback 3: year decade
        {"id": "c8", "storageLocation": "", "programSeries": "", "denomination": "", "year": "1925"},
    ]
    # Select 25% of 8 = target 2, tolerance = min(5, ceil(0.5)) = 1 -> max 3;
    # run all cycles across year and confirm every group has plain-English pick_reason
    counted: List[str] = []
    seen_groups: List[Dict[str, Any]] = []
    for _ in range(10):
        cyc = select_cycle_items(coins, {"schedule_type": "quarterly_25", "counted_item_ids": counted})
        if cyc["year_complete"]:
            break
        for g in cyc["groups"]:
            assert g["pick_reason"]
            seen_groups.append(g)
        for it in cyc["items"]:
            assert it["coin_id"] not in counted, "Repeat within cycle year!"
            counted.append(it["coin_id"])

    assert set(counted) == {f"c{i}" for i in range(1, 9)}
    reasons = " | ".join(g["pick_reason"] for g in seen_groups)
    assert "Box 3" in reasons
    assert "Peace Dollars" in reasons
    assert "Half Dollar" in reasons
    assert "1920–1929" in reasons


def test_oversized_location_subgroups_by_series():
    # 20 coins all in "Home Safe": 10 Morgans + 10 Eagles, target 25% = 5 -> sub-grouped cleanly
    coins = [
        {"id": f"m{i}", "storageLocation": "Home Safe", "programSeries": "Morgan Dollars", "year": str(1880 + i)}
        for i in range(10)
    ] + [
        {"id": f"e{i}", "storageLocation": "Home Safe", "programSeries": "American Silver Eagles", "year": str(2010 + i)}
        for i in range(10)
    ]
    cyc = select_cycle_items(coins, {"schedule_type": "quarterly_25", "counted_item_ids": []})
    assert cyc["selected_count"] > 0
    # Selected items should come from one coherent sub-group series, not mixed randomly
    series_picked = {it["program_series"] for it in cyc["items"]}
    assert len(series_picked) == 1
    assert "Home Safe" in cyc["groups"][0]["pick_reason"]


def test_small_collection_n7_monthly_10_and_quarterly_25_zero_repeats():
    coins = [
        {"id": f"coin_{i}", "storageLocation": f"Slot {i}", "year": str(1900 + i)}
        for i in range(1, 8)
    ]

    # Monthly 10% on N=7 -> [1,1,1,1,1,1,1], 0 repeats, month 8 = year complete
    counted_m: List[str] = []
    counts_m: List[int] = []
    for _ in range(7):
        cyc = select_cycle_items(coins, {"schedule_type": "monthly_10", "counted_item_ids": counted_m})
        assert not cyc["year_complete"]
        counts_m.append(cyc["selected_count"])
        for it in cyc["items"]:
            assert it["coin_id"] not in counted_m
            counted_m.append(it["coin_id"])
    assert counts_m == [1, 1, 1, 1, 1, 1, 1]
    cyc8 = select_cycle_items(coins, {"schedule_type": "monthly_10", "counted_item_ids": counted_m})
    assert cyc8["year_complete"] is True
    assert "All 7 coins verified for this cycle year!" in cyc8["completion_message"]

    # Quarterly 25% on N=7 -> [2,2,2,1], 0 repeats
    counted_q: List[str] = []
    counts_q: List[int] = []
    for _ in range(4):
        cyc = select_cycle_items(coins, {"schedule_type": "quarterly_25", "counted_item_ids": counted_q})
        assert not cyc["year_complete"]
        counts_q.append(cyc["selected_count"])
        for it in cyc["items"]:
            assert it["coin_id"] not in counted_q
            counted_q.append(it["coin_id"])
    assert counts_q == [2, 2, 2, 1]
    assert len(set(counted_q)) == 7


def test_high_value_both_schedule_and_never_uses_greysheet_wholesale():
    # Coin with high Greysheet Bid ($900) but low CPG/AI ($40) MUST NOT be treated as high-value
    wholesale_only = {"id": "w1", "greysheetBid": 900, "greysheetAsk": 1000, "cpgRetail": 40}
    assert resolve_coin_effective_value_usd(wholesale_only) == 40.0

    coins = [
        {"id": "hv1", "storageLocation": "Safe 1", "cpgRetail": 850.0, "year": "1893"},
        {"id": "std1", "storageLocation": "Box A", "cpgRetail": 35.0, "year": "1921"},
        {"id": "std2", "storageLocation": "Box B", "cpgRetail": 35.0, "year": "1922"},
        {"id": "std3", "storageLocation": "Box C", "cpgRetail": 35.0, "year": "1923"},
        {"id": "std4", "storageLocation": "Box D", "cpgRetail": 35.0, "year": "1924"},
    ]
    cyc1 = select_cycle_items(
        coins,
        {
            "schedule_type": "both_hv_monthly_rest_quarterly",
            "high_value_threshold_usd": 500.0,
            "counted_item_ids": [],
            "high_value_counted_this_period": [],
        },
    )
    ids1 = [it["coin_id"] for it in cyc1["items"]]
    assert "hv1" in ids1
    assert any("High-Value Check" in g["pick_reason"] for g in cyc1["groups"])

    # Next month: high_value_counted_this_period resets for new month, std item from cyc1 stays in counted_item_ids
    std_from_cyc1 = [cid for cid in ids1 if cid != "hv1"]
    cyc2 = select_cycle_items(
        coins,
        {
            "schedule_type": "both_hv_monthly_rest_quarterly",
            "high_value_threshold_usd": 500.0,
            "counted_item_ids": std_from_cyc1,
            "high_value_counted_this_period": [],
        },
    )
    ids2 = [it["coin_id"] for it in cyc2["items"]]
    assert "hv1" in ids2
    for prev_std in std_from_cyc1:
        assert prev_std not in ids2, "Standard coin repeated in same cycle year!"


# ── 2. Skip & Carry-Over Tests (B-A2) ─────────────────────────────────────────

def test_skip_single_item_group_and_cycle_carry_over_first():
    coins = [
        {"id": "a1", "storageLocation": "Tube 1", "year": "1921"},
        {"id": "a2", "storageLocation": "Tube 1", "year": "1922"},
        {"id": "b1", "storageLocation": "Tube 2", "year": "1935"},
        {"id": "b2", "storageLocation": "Tube 2", "year": "1936"},
        {"id": "c1", "storageLocation": "Tube 3", "year": "1950"},
        {"id": "c2", "storageLocation": "Tube 3", "year": "1951"},
    ]
    cfg = {"schedule_type": "quarterly_25", "counted_item_ids": [], "skipped_item_ids": [], "skip_counts": {}}
    cyc = select_cycle_items(coins, cfg)
    first_item_id = cyc["items"][0]["coin_id"]
    first_group_key = cyc["groups"][0]["group_key"]

    # Single-item skip
    cyc, cfg, skipped = apply_cycle_skip(cyc, cfg, scope="item", target_id=first_item_id, reason="At bank")
    assert skipped == [first_item_id]
    assert first_item_id not in cfg["counted_item_ids"]
    assert first_item_id in cfg["skipped_item_ids"]
    assert cfg["skip_counts"][first_item_id] == 1

    # Whole-group skip
    cyc, cfg, skipped_grp = apply_cycle_skip(cyc, cfg, scope="group", target_id=first_group_key, reason="Vault locked")
    assert len(skipped_grp) >= 1
    assert all(cid not in cfg["counted_item_ids"] for cid in skipped_grp)

    # Next cycle prioritizes carried-over skipped items first!
    next_cyc = select_cycle_items(coins, cfg)
    assert next_cyc["groups"][0]["carried_over"] is True
    assert "Carried over from last checkup" in next_cyc["groups"][0]["pick_reason"]
    assert first_item_id in [it["coin_id"] for it in next_cyc["items"]]

    # Whole-cycle skip
    next_cyc, cfg, skipped_all = apply_cycle_skip(next_cyc, cfg, scope="cycle", reason="Traveling")
    assert next_cyc["status"] == "skipped"
    assert len(skipped_all) == len(next_cyc["items"])


# ── 3. Founding Beta Lifetime Standing Rule Tests (D1) ────────────────────────

def test_founding_beta_lifetime_and_estate_entitlement_never_stripe_tier_alone():
    # Pre-cutoff Founding Beta account with NO stripe_tier -> FULL ACCESS + 100 pages/mo
    beta_by_date = {
        "stripe_tier": None,
        "_auth_created_ms": 1700000000000,  # well before 15 Dec 2026
        "_auth_is_anonymous": False,
    }
    assert has_cyclic_inventory_access(beta_by_date) is True
    assert get_monthly_scan_page_limit(beta_by_date) == 100

    # beta_tester=True with stripe_tier="free" -> FULL ACCESS + 100 pages/mo
    beta_flag = {"stripe_tier": "free", "beta_tester": True}
    assert has_cyclic_inventory_access(beta_flag) is True
    assert get_monthly_scan_page_limit(beta_flag) == 100

    # is_lifetime_family_estate=True with stripe_tier="free" -> FULL ACCESS + 100 pages/mo
    lifetime_estate = {"stripe_tier": "free", "is_lifetime_family_estate": True}
    assert has_cyclic_inventory_access(lifetime_estate) is True
    assert get_monthly_scan_page_limit(lifetime_estate) == 100

    # Paid Pro -> FULL ACCESS + 30 pages/mo
    paid_pro = {"stripe_tier": "pro", "_auth_created_ms": 1800000000000, "_auth_is_anonymous": False}
    assert has_cyclic_inventory_access(paid_pro) is True
    assert get_monthly_scan_page_limit(paid_pro) == 30

    # Post-cutoff signed-in Free user -> NO write access (read-only preview only)
    post_cutoff_free = {"stripe_tier": "free", "_auth_created_ms": 1800000000000, "_auth_is_anonymous": False}
    assert has_cyclic_inventory_access(post_cutoff_free) is False
    assert get_monthly_scan_page_limit(post_cutoff_free) == 0


# ── 4. P5 Exact-Request & N1 Non-Training Flags Tests ─────────────────────────

def test_p5_exact_request_document_ai_and_gemini_n1_non_training_flags_and_zero_pii(caplog):
    """P5 + N1: MUST assert exact non-training/zero-retention flags on BOTH Document AI & Vertex/Gemini.
    Fails if any flag is missing or if any PII leaks into payloads or logs!
    """
    sample_png = _make_qr_png_bytes("numista:inv:v1:cyc_p5:p1")
    user_email = "collector.secret@example.com"

    # 1. Capture Document AI ProcessRequest
    captured_docai: Dict[str, Any] = {}

    class _MockDocAI:
        def process_document(self, request=None, timeout=None, metadata=()):
            captured_docai["request"] = request
            captured_docai["timeout"] = timeout
            captured_docai["metadata"] = tuple(metadata)
            res = MagicMock()
            res.document.text = f"Row 1 Found Note: spot on reverse contact {user_email}"
            return res

    ocr_text = call_document_ai_inventory_ocr(
        sample_png,
        "image/png",
        docai_client=_MockDocAI(),
        processor_path=DEFAULT_INVENTORY_OCR_PROCESSOR,
    )

    req = captured_docai["request"]
    assert req.name == DEFAULT_INVENTORY_OCR_PROCESSOR
    assert req.raw_document.mime_type == "image/png"
    assert req.raw_document.content == sample_png
    # N1 REQUIRED FLAGS on Document AI:
    assert req.skip_human_review is True, "N1 FAIL: skip_human_review must be True"
    assert req.imageless_mode is True, "N1 FAIL: imageless_mode must be True"
    assert dict(req.labels)["data_training"] == "disabled", "N1 FAIL: Document AI data_training label missing"
    assert dict(req.labels)["data_retention"] == "zero", "N1 FAIL: Document AI data_retention label missing"
    assert captured_docai["timeout"] == DOCUMENT_AI_TIMEOUT_SECONDS
    meta_dict = dict(captured_docai["metadata"])
    assert "data-training=disabled" in meta_dict.get("x-goog-api-client", "")
    assert meta_dict.get("x-goog-data-training") == "disabled"
    # PII stripped from returned OCR text!
    assert user_email not in ocr_text

    # 2. Capture Vertex/Gemini GenerateContent call
    captured_gemini: Dict[str, Any] = {}

    class _MockModels:
        def generate_content(self, *, model, contents, config):
            captured_gemini["model"] = model
            captured_gemini["contents"] = contents
            captured_gemini["config"] = config
            resp = MagicMock()
            resp.text = json.dumps({
                "rows": [
                    {
                        "row_token": "row_1",
                        "status": "found",
                        "conflicting_marks": False,
                        "condition_changed": False,
                        "handwritten_note": "spot on reverse",
                        "confidence": 0.94,
                    }
                ]
            })
            return resp

    class _MockVertexGenAI:
        vertexai = True
        models = _MockModels()

    with caplog.at_level("DEBUG"):
        rows = call_gemini_inventory_reader(
            sample_png,
            "image/png",
            page_number=1,
            row_tokens=["row_1"],
            ocr_text_hint=ocr_text,
            genai_client=_MockVertexGenAI(),
        )

    assert len(rows) == 1
    cfg = captured_gemini["config"]
    # N1 REQUIRED FLAGS on Vertex/Gemini:
    assert cfg.cached_content is None, "N1 FAIL: cached_content must be None"
    assert dict(cfg.labels)["data_training"] == "disabled", "N1 FAIL: Gemini data_training label missing"
    assert dict(cfg.labels)["data_retention"] == "zero", "N1 FAIL: Gemini data_retention label missing"
    headers = dict(cfg.http_options.headers)
    assert headers.get("X-Data-Training") == "disabled", "N1 FAIL: X-Data-Training header missing"
    assert headers.get("X-Disable-Data-Logging") == "true", "N1 FAIL: X-Disable-Data-Logging header missing"
    assert "data-training=disabled" in headers.get("X-Goog-Api-Client", ""), "N1 FAIL: X-Goog-Api-Client no-train tag missing"
    assert cfg.http_options.timeout == GEMINI_TIMEOUT_MS
    # Zero PII in prompt or logs:
    prompt_str = str(captured_gemini["contents"][1])
    assert user_email not in prompt_str
    assert "row_1" in prompt_str
    assert user_email not in caplog.text

    # 3. Consumer non-Vertex client MUST fail closed!
    class _NonVertexClient:
        vertexai = False
        models = _MockModels()

    with pytest.raises(Exception) as exc_info:
        call_gemini_inventory_reader(
            sample_png,
            "image/png",
            page_number=1,
            row_tokens=["row_1"],
            ocr_text_hint="",
            genai_client=_NonVertexClient(),
        )
    assert getattr(exc_info.value, "status_code", None) == 500


def test_p5_upstream_error_status_mapping():
    sample_png = _make_qr_png_bytes("numista:inv:v1:cyc_err:p1")

    class _TimeoutDocAI:
        def process_document(self, **kwargs):
            raise TimeoutError("upstream timeout")

    with pytest.raises(Exception) as exc_to:
        call_document_ai_inventory_ocr(sample_png, "image/png", docai_client=_TimeoutDocAI())
    assert getattr(exc_to.value, "status_code", None) == 504

    class _RateLimitErr(Exception):
        status_code = 429

    class _RateLimitDocAI:
        def process_document(self, **kwargs):
            raise _RateLimitErr("quota")

    with pytest.raises(Exception) as exc_429:
        call_document_ai_inventory_ocr(sample_png, "image/png", docai_client=_RateLimitDocAI())
    assert getattr(exc_429.value, "status_code", None) == 429

    class _BadReqErr(Exception):
        status_code = 400

    class _BadReqDocAI:
        def process_document(self, **kwargs):
            raise _BadReqErr("bad image")

    with pytest.raises(Exception) as exc_400:
        call_document_ai_inventory_ocr(sample_png, "image/png", docai_client=_BadReqDocAI())
    assert getattr(exc_400.value, "status_code", None) == 502


# ── 5. QR Rotation Fixture Tests (90° & 180°) ─────────────────────────────────

@pytest.mark.parametrize("rotation", [0, 90, 180])
def test_qr_decode_and_auto_orientation_rotated_phone_photos(rotation):
    token = "numista:inv:v1:cyc_rot_test:p2"
    raw_png = _make_qr_png_bytes(token, rotate_deg=rotation)
    oriented_bytes, parsed_qr, applied_rot = decode_qr_and_orient(raw_png, "image/png")
    assert parsed_qr is not None, f"Failed decoding QR at {rotation}° rotation"
    assert parsed_qr["cid"] == "cyc_rot_test"
    assert parsed_qr["p"] == 2
    assert len(oriented_bytes) > 0


# ── 6. Full API, Privacy, Zero-Silent-Mutation, Audit & Scan Deletion Tests ───

@pytest.fixture
def api_env(monkeypatch):
    fake_db = _FakeFirestoreDB()
    fake_storage = _FakeStorageClient()

    # Seed owner (Founding Beta Lifetime — even with stripe_tier="free"!)
    owner_email = "owner@numista.ai"
    owner_uid = "uid_owner_1"
    other_email = "other@numista.ai"
    other_uid = "uid_other_2"
    free_email = "freeuser@numista.ai"
    free_uid = "uid_free_3"

    fake_db.store[f"users/{owner_uid}"] = {"stripe_tier": "free", "beta_tester": True}
    fake_db.store[f"users/{owner_email}"] = {"stripe_tier": "free", "beta_tester": True}
    fake_db.store[f"users/{other_uid}"] = {"stripe_tier": "estate"}
    fake_db.store[f"users/{other_email}"] = {"stripe_tier": "estate"}
    fake_db.store[f"users/{free_uid}"] = {"stripe_tier": "free"}
    fake_db.store[f"users/{free_email}"] = {"stripe_tier": "free"}

    # Seed 8 coins for owner (multi-page cycle: 6 items on Page 1, 2 items on Page 2)
    for i in range(1, 9):
        fake_db.store[f"users/{owner_email}/coins/coin_{i}"] = {
            "Year": str(1880 + i),
            "Mint Mark": "S",
            "Program/Series": "Morgan Dollars",
            "Denomination": "Dollar",
            "Storage Location": "Box 3",
            "Condition": "MS-63",
            "Personal Notes I": f"Original note {i}",
            "is_demo": False,
        }

    # Patch db & storage_client on both inventory_routes and morgan_routes
    monkeypatch.setattr(inventory_routes, "db", fake_db)
    monkeypatch.setattr(inventory_routes, "storage_client", fake_storage)
    monkeypatch.setattr(morgan_routes, "db", fake_db)
    monkeypatch.setattr(
        inventory_routes,
        "get_user_profile",
        lambda ident, uid_for_auth=None, sign_in_provider=None: {
            **(fake_db.store.get(f"users/{ident}", {})),
            "_auth_created_ms": 1800000000000 if ident in (free_uid, free_email) else 1700000000000,
            "_auth_is_anonymous": False,
        },
    )
    monkeypatch.setattr(
        inventory_routes,
        "generate_v4_signed_get_url",
        lambda sc, bucket, blob, expiry_minutes=15: f"https://storage.googleapis.com/{bucket}/{blob}?X-Goog-Expires={expiry_minutes * 60}",
    )
    monkeypatch.setattr(morgan_routes, "_check_and_increment_rate_cap", lambda *a, **kw: None)

    active_user: Dict[str, Any] = {
        "email": owner_email,
        "uid": owner_uid,
        "firebase": {"sign_in_provider": "password"},
    }

    def _override_reg():
        return dict(active_user)

    def _override_curr():
        return dict(active_user)

    backend_main.app.dependency_overrides[inventory_routes.require_registered_user] = _override_reg
    backend_main.app.dependency_overrides[morgan_routes.get_current_user] = _override_curr

    client = TestClient(backend_main.app)
    yield {
        "client": client,
        "db": fake_db,
        "storage": fake_storage,
        "active_user": active_user,
        "owner_email": owner_email,
        "owner_uid": owner_uid,
        "other_email": other_email,
        "other_uid": other_uid,
        "free_email": free_email,
        "free_uid": free_uid,
    }
    backend_main.app.dependency_overrides.clear()


def test_api_config_generate_skip_snooze_and_free_tier_gate(api_env):
    client = api_env["client"]

    # 1. GET config (Founding Beta Lifetime gets entitled=True, 100 pages/mo even with stripe_tier=free!)
    r = client.get("/api/v1/inventory/config")
    assert r.status_code == 200
    body = r.json()
    assert body["entitled"] is True
    assert body["monthly_scan_page_limit"] == 100
    assert body["config"]["enabled"] is False  # Off by default (Q1 Option A)

    # 2. Invalid config -> 400
    assert client.put("/api/v1/inventory/config", json={"schedule_type": "daily_bad"}).status_code == 400
    assert client.put("/api/v1/inventory/config", json={"high_value_threshold_usd": -5}).status_code == 400

    # 3. Valid config -> 200
    r = client.put("/api/v1/inventory/config", json={"enabled": True, "schedule_type": "monthly_10", "high_value_threshold_usd": 500})
    assert r.status_code == 200
    assert r.json()["config"]["enabled"] is True

    # 4. Generate cycle -> 201 Created, second call idempotent -> 200 OK
    r1 = client.post("/api/v1/inventory/cycles/generate", json={})
    assert r1.status_code == 201
    cycle_id = r1.json()["cycle"]["cycle_id"]
    r2 = client.post("/api/v1/inventory/cycles/generate", json={})
    assert r2.status_code == 200
    assert r2.json()["cycle"]["cycle_id"] == cycle_id

    # 5. Snooze -> 200 OK
    rs = client.post(f"/api/v1/inventory/cycles/{cycle_id}/snooze", json={"days": 7})
    assert rs.status_code == 200
    assert "snoozed_until" in rs.json()

    # 6. Skip item -> 200 OK with skipped_overdue_count >= 1
    first_cid = r1.json()["cycle"]["items"][0]["coin_id"]
    rsk = client.post(
        f"/api/v1/inventory/cycles/{cycle_id}/skip",
        json={"scope": "item", "target_id": first_cid, "reason": "At safe deposit box"},
    )
    assert rsk.status_code == 200
    assert rsk.json()["skipped_overdue_count"] >= 1

    # 7. Signed-in Free user gets entitled=False on GET /config and 403 on PUT /config & generate
    api_env["active_user"]["email"] = api_env["free_email"]
    api_env["active_user"]["uid"] = api_env["free_uid"]
    rf_get = client.get("/api/v1/inventory/config")
    assert rf_get.status_code == 200
    assert rf_get.json()["entitled"] is False
    assert client.put("/api/v1/inventory/config", json={"enabled": True}).status_code == 403
    assert client.post("/api/v1/inventory/cycles/generate", json={}).status_code == 403


def test_scan_upload_zero_silent_mutations_high_conf_proposals_confirm_and_delete(api_env, monkeypatch):
    client = api_env["client"]
    fake_db = api_env["db"]
    fake_storage = api_env["storage"]
    owner_email = api_env["owner_email"]
    owner_uid = api_env["owner_uid"]

    # Seed a 3-page cycle directly so we can test clean, messy, missing-page, confirm, and delete
    cycle_id = "cyc_multipage_1"
    fake_db.store[f"users/{owner_email}/inventory_cycles/{cycle_id}"] = {
        "cycle_id": cycle_id,
        "owner_email": owner_email,
        "status": "open",
        "groups": [{"group_key": "loc:box 3", "group_label": "Box 3", "pick_reason": "Box 3 (8 coins)", "coin_ids": [f"coin_{i}" for i in range(1, 9)]}],
        "pages": [
            {"page_number": 1, "total_pages": 3, "qr_token": f"numista:inv:v1:{cycle_id}:p1", "coin_ids": ["coin_1", "coin_2"]},
            {"page_number": 2, "total_pages": 3, "qr_token": f"numista:inv:v1:{cycle_id}:p2", "coin_ids": ["coin_3", "coin_4"]},
            {"page_number": 3, "total_pages": 3, "qr_token": f"numista:inv:v1:{cycle_id}:p3", "coin_ids": ["coin_5"]},
        ],
        "items": [
            {"coin_id": f"coin_{i}", "title_snapshot": f"188{i}-S Morgan Dollar", "storage_location": "Box 3", "condition": "MS-63"}
            for i in range(1, 6)
        ],
        "attached_scans": [],
    }

    # Mock Document AI & Gemini:
    # Page 1: coin_1 = High-Confidence (>= 0.85) clean Found + note; coin_2 = Messy conflicting marks
    monkeypatch.setattr(inventory_routes, "call_document_ai_inventory_ocr", lambda b, m: "Row 1 Found spot on reverse")
    monkeypatch.setattr(
        inventory_routes,
        "call_gemini_inventory_reader",
        lambda *a, **kw: [
            {"row_token": "row_1", "status": "found", "conflicting_marks": False, "condition_changed": False, "handwritten_note": "spot on reverse", "confidence": 0.96},
            {"row_token": "row_2", "status": "not_found", "conflicting_marks": True, "condition_changed": False, "handwritten_note": "[illegible]", "confidence": 0.90},
        ],
    )

    # Snapshot coins BEFORE scan upload
    coin1_before = dict(fake_db.store[f"users/{owner_email}/coins/coin_1"])
    coin2_before = dict(fake_db.store[f"users/{owner_email}/coins/coin_2"])

    # Bad file -> 400; > 15 MB -> 413
    r_bad = client.post(
        f"/api/v1/inventory/cycles/{cycle_id}/scan-upload",
        files={"file": ("evil.txt", b"not an image", "text/plain")},
    )
    assert r_bad.status_code == 400
    r_big = client.post(
        f"/api/v1/inventory/cycles/{cycle_id}/scan-upload",
        files={"file": ("huge.png", b"\x89PNG\r\n\x1a\n" + b"0" * (15 * 1024 * 1024 + 10), "image/png")},
    )
    assert r_big.status_code == 413

    # Upload Page 1 (clean + messy rows)
    qr_p1 = _make_qr_png_bytes(f"numista:inv:v1:{cycle_id}:p1")
    r_up1 = client.post(
        f"/api/v1/inventory/cycles/{cycle_id}/scan-upload",
        files={"file": ("page1.png", qr_p1, "image/png")},
    )
    assert r_up1.status_code == 200
    up1 = r_up1.json()
    assert up1["qr_matched"] is True
    assert up1["page_number"] == 1
    assert up1["zero_coin_mutations"] is True
    assert up1["missing_pages"] == [2, 3]
    assert len(up1["morgan_proposal_ids"]) == 2

    # High-confidence row (0.96 >= 0.85) STILL became a proposal and did NOT mutate coin_1!
    row1, row2 = up1["extracted_values"]
    assert row1["confidence"] >= 0.85
    assert row1["needs_confirmation"] is False
    assert row1["requires_explicit_accept"] is True
    assert row1["proposal_id"] in up1["morgan_proposal_ids"]

    # Messy/conflicting row forced low confidence + needs_confirmation=True!
    assert row2["conflicting_marks"] is True
    assert row2["confidence"] <= 0.40
    assert row2["needs_confirmation"] is True

    # ZERO SILENT MUTATIONS PROOF: both coins byte-identical after scan-upload!
    assert fake_db.store[f"users/{owner_email}/coins/coin_1"] == coin1_before
    assert fake_db.store[f"users/{owner_email}/coins/coin_2"] == coin2_before

    # Upload Page 3 (rotated 90°) -> missing_pages becomes [2], Page 1 preserved!
    monkeypatch.setattr(
        inventory_routes,
        "call_gemini_inventory_reader",
        lambda *a, **kw: [
            {"row_token": "row_1", "status": "found", "conflicting_marks": False, "condition_changed": False, "handwritten_note": "", "confidence": 0.95},
        ],
    )
    qr_p3_rot = _make_qr_png_bytes(f"numista:inv:v1:{cycle_id}:p3", rotate_deg=90)
    r_up3 = client.post(
        f"/api/v1/inventory/cycles/{cycle_id}/scan-upload",
        files={"file": ("page3_rot.png", qr_p3_rot, "image/png")},
    )
    assert r_up3.status_code == 200
    assert r_up3.json()["page_number"] == 3
    assert r_up3.json()["missing_pages"] == [2]

    # Verify GCS object is private (no public ACL) & owner-scoped
    scan1_id = up1["scan_id"]
    bucket_objs = fake_storage.buckets[inventory_routes.DEFAULT_SCAN_BUCKET]
    scan1_keys = [k for k in bucket_objs if scan1_id in k]
    assert len(scan1_keys) == 1
    assert scan1_keys[0].startswith(f"users/{owner_uid}/inventory_scans/{cycle_id}/")
    assert bucket_objs[scan1_keys[0]]["public"] is False

    # Owner gets 15-min signed GET URL
    r_sig = client.post(f"/api/v1/inventory/cycles/{cycle_id}/scans/{scan1_id}/signed-url")
    assert r_sig.status_code == 200
    assert r_sig.json()["expires_in_seconds"] == 900
    assert "X-Goog-Expires=900" in r_sig.json()["signed_url"]

    # Rejecting row2 (simply not confirming) keeps coin_2 byte-identical!
    assert fake_db.store[f"users/{owner_email}/coins/coin_2"] == coin2_before

    # Accepting row1 via POST /api/morgan/confirm updates ONLY Personal Notes I & logs change_log
    r_conf = client.post("/api/morgan/confirm", json={"proposal_id": row1["proposal_id"]})
    assert r_conf.status_code == 200
    assert fake_db.store[f"users/{owner_email}/coins/coin_1"]["Personal Notes I"] == "spot on reverse"
    assert fake_db.store[f"users/{owner_email}/coins/coin_1"]["Condition"] == "MS-63"  # untouched!

    # Verify change_log recorded before_value / after_value
    chg_entries = [
        v for k, v in fake_db.store.items()
        if k.startswith(f"users/{owner_email}/inventory_cycles/{cycle_id}/change_log/")
    ]
    assert len(chg_entries) >= 1
    assert any(
        e["coin_id"] == "coin_1"
        and e["field"] == "Personal Notes I"
        and e["before_value"] == "Original note 1"
        and e["after_value"] == "spot on reverse"
        and e["scan_id"] == scan1_id
        for e in chg_entries
    )

    # User deletes scan1 -> deletes GCS object AND attached_scans entry while PRESERVING change_log!
    r_del = client.delete(f"/api/v1/inventory/cycles/{cycle_id}/scans/{scan1_id}")
    assert r_del.status_code == 200
    assert r_del.json()["change_log_preserved"] is True
    assert scan1_keys[0] not in fake_storage.buckets[inventory_routes.DEFAULT_SCAN_BUCKET]
    remaining_scans = fake_db.store[f"users/{owner_email}/inventory_cycles/{cycle_id}"]["attached_scans"]
    assert all(s["scan_id"] != scan1_id for s in remaining_scans)
    chg_after_del = [
        v for k, v in fake_db.store.items()
        if k.startswith(f"users/{owner_email}/inventory_cycles/{cycle_id}/change_log/")
    ]
    assert len(chg_after_del) == len(chg_entries), "change_log MUST be preserved on scan delete!"


def test_cross_user_scan_idor_blocked_zero_gcs_or_ocr_calls(api_env, monkeypatch):
    client = api_env["client"]
    fake_db = api_env["db"]
    fake_storage = api_env["storage"]
    owner_email = api_env["owner_email"]
    owner_uid = api_env["owner_uid"]

    cycle_id = "cyc_private_owner"
    fake_db.store[f"users/{owner_email}/inventory_cycles/{cycle_id}"] = {
        "cycle_id": cycle_id,
        "owner_email": owner_email,
        "status": "open",
        "pages": [{"page_number": 1, "total_pages": 1, "qr_token": f"numista:inv:v1:{cycle_id}:p1", "coin_ids": ["coin_1"]}],
        "items": [{"coin_id": "coin_1"}],
        "attached_scans": [
            {
                "scan_id": "scan_owner_1",
                "page_number": 1,
                "gcs_path": f"gs://{inventory_routes.DEFAULT_SCAN_BUCKET}/users/{owner_uid}/inventory_scans/{cycle_id}/page_1_scan_owner_1.png",
            }
        ],
    }

    ocr_called = {"count": 0}
    monkeypatch.setattr(
        inventory_routes,
        "call_document_ai_inventory_ocr",
        lambda *a, **kw: ocr_called.__setitem__("count", ocr_called["count"] + 1) or "",
    )

    # Switch caller to OTHER user (attacker)
    api_env["active_user"]["email"] = api_env["other_email"]
    api_env["active_user"]["uid"] = api_env["other_uid"]

    qr_p1 = _make_qr_png_bytes(f"numista:inv:v1:{cycle_id}:p1")
    r_attack_upload = client.post(
        f"/api/v1/inventory/cycles/{cycle_id}/scan-upload",
        files={"file": ("attack.png", qr_p1, "image/png")},
    )
    assert r_attack_upload.status_code in (403, 404)
    assert ocr_called["count"] == 0, "OCR MUST NOT run on cross-user cycle_id!"
    assert not fake_storage.buckets.get(inventory_routes.DEFAULT_SCAN_BUCKET), "GCS write MUST NOT happen on cross-user cycle_id!"

    # Even if attacker somehow had a scan entry pointing to owner's GCS path, signed-url MUST refuse 403!
    fake_db.store[f"users/{api_env['other_email']}/inventory_cycles/cyc_evil"] = {
        "cycle_id": "cyc_evil",
        "owner_email": api_env["other_email"],
        "status": "open",
        "attached_scans": [
            {
                "scan_id": "stolen",
                "page_number": 1,
                "gcs_path": f"gs://{inventory_routes.DEFAULT_SCAN_BUCKET}/users/{owner_uid}/inventory_scans/{cycle_id}/page_1_scan_owner_1.png",
            }
        ],
    }
    r_attack_sig = client.post("/api/v1/inventory/cycles/cyc_evil/scans/stolen/signed-url")
    assert r_attack_sig.status_code == 403


def test_reminders_fail_closed_503_and_scheduler_auth(api_env, monkeypatch):
    client = api_env["client"]
    monkeypatch.delenv("RESEND_API_KEY", raising=False)
    monkeypatch.delenv("SENDGRID_API_KEY", raising=False)
    monkeypatch.delenv("SMTP_HOST", raising=False)
    monkeypatch.setattr(inventory_routes, "check_and_increment_rate_cap", lambda *a, **kw: None)

    # Unconfigured email provider -> 503 fail closed
    r_test = client.post("/api/v1/inventory/reminders/test-send", json={})
    assert r_test.status_code == 503

    # Non-admin regular user -> 403
    api_env["active_user"]["admin"] = False
    r_non_admin = client.post("/api/v1/inventory/reminders/dispatch")
    assert r_non_admin.status_code == 403

    # Admin SA / Cloud Scheduler OIDC -> 200 OK
    api_env["active_user"]["admin"] = True
    r_sched = client.post("/api/v1/inventory/reminders/dispatch")
    assert r_sched.status_code == 200
    assert set(r_sched.json().keys()) >= {"checked", "sent", "skipped"}
    api_env["active_user"]["admin"] = False

    # Unauthenticated (clear override + K_SERVICE=prod) -> 401
    backend_main.app.dependency_overrides.clear()
    monkeypatch.setenv("K_SERVICE", "numista-test")
    r_unauth = client.post("/api/v1/inventory/reminders/dispatch")
    assert r_unauth.status_code == 401


# ── 7. N4 Dual firestore.rules Exact Sync Proof ───────────────────────────────

def test_n4_both_firestore_rules_files_identically_in_sync():
    repo_root = pathlib.Path(__file__).resolve().parents[2]
    mobile_rules = (repo_root / "numista_mobile" / "firestore.rules").read_text(encoding="utf-8")
    backend_rules = (repo_root / "numista_backend" / "firestore.rules").read_text(encoding="utf-8")

    # Strip the 12-line mirror header comment in backend rules (before `rules_version = '2';`)
    idx = backend_rules.index("rules_version = '2';")
    backend_body = backend_rules[idx:]

    assert backend_body == mobile_rules, "N4 FAIL: numista_backend/firestore.rules and numista_mobile/firestore.rules drifted!"

    # Verify all 5 Cyclic Inventory match blocks & wildcard exclusions are present
    for expected in [
        "match /users/{email}/inventory_settings/{docId}",
        "match /users/{email}/inventory_cycles/{cycleId}",
        "match /users/{email}/inventory_cycles/{cycleId}/change_log/{changeId}",
        "match /users/{email}/inventory_discrepancies/{discrepancyId}",
        "match /users/{email}/inventory_reminder_logs/{logId}",
        "'inventory_reminder_logs'",
    ]:
        assert expected in mobile_rules, f"Missing rule block: {expected}"
        assert expected in backend_body, f"Missing rule block in backend mirror: {expected}"
