"""
P5 Contract, Security, Quota, Lease, and Domain-Parity Tests for all 12 endpoints in
routes/sd_lot_batch_routes.py (/api/v1/sd_batches/*).

100% synthetic fixtures — ZERO live Firestore/GCS/Vertex calls and ZERO PII.
"""

from __future__ import annotations

import copy
import hashlib
import io
import json
from datetime import datetime, timedelta, timezone
from types import SimpleNamespace
from typing import Any, Dict, List, Optional

import pytest
from fastapi.testclient import TestClient
from google.cloud import firestore
from PIL import Image

from main import app
from routes import deps
from routes import sd_lot_batch_routes as sd_routes
from routes.deps import get_current_user
from services import allowance_service


# ── In-Memory Fake Firestore & Fake GCS (Zero GCP Network Calls) ──────────────

class FakeDocSnap:
    def __init__(self, doc_id: str, data: Optional[Dict[str, Any]], ref: "FakeDocRef"):
        self.id = doc_id
        self._data = copy.deepcopy(data) if data is not None else None
        self.reference = ref

    @property
    def exists(self) -> bool:
        return self._data is not None

    def to_dict(self) -> Optional[Dict[str, Any]]:
        return copy.deepcopy(self._data) if self._data is not None else None


def _resolve_sentinels(existing: Dict[str, Any], incoming: Dict[str, Any]) -> Dict[str, Any]:
    out = dict(existing)
    for k, v in incoming.items():
        if v is firestore.SERVER_TIMESTAMP:
            out[k] = datetime.now(timezone.utc)
        elif isinstance(v, firestore.Increment):
            out[k] = int(out.get(k) or 0) + int(v.value)
        else:
            out[k] = copy.deepcopy(v)
    return out


class FakeDocRef:
    def __init__(self, store: Dict[str, Dict[str, Any]], path: str, doc_id: str):
        self._store = store
        self._path = path
        self.id = doc_id

    def collection(self, name: str) -> "FakeColRef":
        return FakeColRef(self._store, f"{self._path}/{name}")

    def get(self, transaction=None) -> FakeDocSnap:
        return FakeDocSnap(self.id, self._store.get(self._path), self)

    def set(self, data: Dict[str, Any], merge: bool = False) -> None:
        if merge and self._path in self._store:
            self._store[self._path] = _resolve_sentinels(self._store[self._path], data)
        else:
            self._store[self._path] = _resolve_sentinels({}, data)

    def update(self, data: Dict[str, Any]) -> None:
        if self._path not in self._store:
            raise KeyError(f"Missing doc {self._path}")
        self._store[self._path] = _resolve_sentinels(self._store[self._path], data)

    def delete(self) -> None:
        self._store.pop(self._path, None)


class FakeColRef:
    def __init__(self, store: Dict[str, Dict[str, Any]], prefix: str):
        self._store = store
        self._prefix = prefix
        self._selected_fields: Optional[List[str]] = None

    def document(self, doc_id: str) -> FakeDocRef:
        return FakeDocRef(self._store, f"{self._prefix}/{doc_id}", doc_id)

    def select(self, fields: List[str]) -> "FakeColRef":
        clone = FakeColRef(self._store, self._prefix)
        clone._selected_fields = list(fields)
        return clone

    def stream(self):
        prefix_slash = f"{self._prefix}/"
        for path, data in list(self._store.items()):
            if not path.startswith(prefix_slash):
                continue
            rem = path[len(prefix_slash) :]
            if "/" in rem:
                continue
            doc_id = rem
            if self._selected_fields is not None:
                projected = {k: data[k] for k in self._selected_fields if k in data}
            else:
                projected = data
            yield FakeDocSnap(doc_id, projected, FakeDocRef(self._store, path, doc_id))


class FakeBatch:
    def __init__(self):
        self._ops: List[Any] = []

    def set(self, ref: FakeDocRef, data: Dict[str, Any], merge: bool = False):
        self._ops.append(("set", ref, data, merge))

    def update(self, ref: FakeDocRef, data: Dict[str, Any]):
        self._ops.append(("update", ref, data, True))

    def commit(self):
        for kind, ref, data, merge in self._ops:
            if kind == "update":
                ref.update(data)
            else:
                ref.set(data, merge=merge)
        self._ops.clear()


class FakeTransaction:
    def __init__(self):
        self._max_attempts = 1
        self._read_only = False
        self._id = b"fake-txn"
        self._writes: List[Any] = []

    @property
    def in_progress(self) -> bool:
        return self._id is not None

    def _begin(self, retry_id=None):
        self._id = b"fake-txn"
        self._writes = []

    def set(self, ref: FakeDocRef, data: Dict[str, Any], merge: bool = False):
        self._writes.append((ref, data, merge))

    def _commit(self):
        for ref, data, merge in self._writes:
            ref.set(data, merge=merge)
        self._writes = []
        self._id = None

    def _rollback(self):
        self._writes = []
        self._id = None

    def _clean_up(self):
        self._writes = []
        self._id = None


class FakeFirestore:
    def __init__(self):
        self.store: Dict[str, Dict[str, Any]] = {}

    def collection(self, name: str) -> FakeColRef:
        return FakeColRef(self.store, name)

    def batch(self) -> FakeBatch:
        return FakeBatch()

    def transaction(self) -> FakeTransaction:
        return FakeTransaction()


class FakeBlob:
    def __init__(self, bucket_store: Dict[str, bytes], name: str):
        self._store = bucket_store
        self.name = name

    def upload_from_string(self, data: bytes, content_type: str = "image/jpeg"):
        self._store[self.name] = bytes(data)

    def download_as_bytes(self) -> bytes:
        if self.name not in self._store:
            raise FileNotFoundError(self.name)
        return self._store[self.name]

    def delete(self):
        self._store.pop(self.name, None)


class FakeBucket:
    def __init__(self, bucket_store: Dict[str, bytes]):
        self._store = bucket_store

    def blob(self, name: str) -> FakeBlob:
        return FakeBlob(self._store, name)

    def list_blobs(self, prefix: str = ""):
        return [FakeBlob(self._store, k) for k in list(self._store.keys()) if k.startswith(prefix)]


class FakeStorageClient:
    def __init__(self):
        self.buckets: Dict[str, Dict[str, bytes]] = {}

    def bucket(self, name: str) -> FakeBucket:
        self.buckets.setdefault(name, {})
        return FakeBucket(self.buckets[name])


def _make_tiny_jpeg(color=(150, 120, 90), size=(64, 48)) -> bytes:
    img = Image.new("RGB", size, color=color)
    buf = io.BytesIO()
    img.save(buf, format="JPEG", quality=85)
    return buf.getvalue()


def _user_paid():
    return {"uid": "uid_paid_01", "email": "collector_paid@example.com", "admin": False}


def _user_other():
    return {"uid": "uid_other_02", "email": "other_user@example.com", "admin": False}


def _user_free():
    return {"uid": "uid_free_03", "email": "collector_free@example.com", "admin": False}


@pytest.fixture
def env(monkeypatch):
    fake_db = FakeFirestore()
    fake_storage = FakeStorageClient()
    monkeypatch.setattr(sd_routes, "db", fake_db)
    monkeypatch.setattr(deps, "db", fake_db)
    monkeypatch.setattr(sd_routes, "storage_client", fake_storage)
    monkeypatch.setattr(
        sd_routes,
        "generate_v4_signed_get_url",
        lambda sc, b, blob, expiry_minutes=45: f"https://signed.example/{b}/{blob}?exp={expiry_minutes}",
    )
    monkeypatch.setenv("SD_BATCH_ENABLED", "true")
    monkeypatch.setenv("SD_BATCH_RATE_LIMIT_ENABLED", "true")

    # Default entitlement resolver: paid users get None (unlimited), free gets 10
    def _resolve_limit(uid=None, email=None, sign_in_provider=None):
        if email == "collector_free@example.com":
            return 10
        return None

    monkeypatch.setattr(allowance_service, "resolve_coin_limit", _resolve_limit)

    app.dependency_overrides.clear()
    app.dependency_overrides[get_current_user] = lambda: _user_paid()

    yield SimpleNamespace(db=fake_db, storage=fake_storage, client=TestClient(app, raise_server_exceptions=False))
    app.dependency_overrides.clear()


# ── Test 1: Auth, Kill-Switch, Validation & Cross-User IDOR ───────────────────

def test_auth_kill_switch_validation_and_idor(env, monkeypatch):
    # Unauthenticated returns 401 when overrides cleared
    app.dependency_overrides.clear()
    monkeypatch.setenv("K_SERVICE", "numista-backend")
    resp_unauth = env.client.post(
        "/api/v1/sd_batches",
        json={"session_label": "Estate Test", "expected_photo_count": 3},
    )
    assert resp_unauth.status_code == 401

    # Anonymous user rejected with 403
    app.dependency_overrides[get_current_user] = lambda: {
        "uid": "anon_uid",
        "firebase": {"sign_in_provider": "anonymous"},
    }
    resp_anon = env.client.post(
        "/api/v1/sd_batches",
        json={"session_label": "Estate Test", "expected_photo_count": 3},
    )
    assert resp_anon.status_code == 403

    # Kill-switch SD_BATCH_ENABLED=false returns 503
    app.dependency_overrides[get_current_user] = lambda: _user_paid()
    monkeypatch.setenv("SD_BATCH_ENABLED", "false")
    resp_off = env.client.get("/api/v1/sd_batches")
    assert resp_off.status_code == 503
    monkeypatch.setenv("SD_BATCH_ENABLED", "true")

    # Missing required fields -> 422
    assert env.client.post("/api/v1/sd_batches", json={}).status_code == 422
    # Bad batch_id regex -> 400
    assert env.client.get("/api/v1/sd_batches/not_a_valid_id").status_code == 400

    # Create batch as paid user -> 201
    c_resp = env.client.post(
        "/api/v1/sd_batches",
        json={"session_label": "Estate Session 1", "location_label": "Hall Closet", "expected_photo_count": 5},
    )
    assert c_resp.status_code == 201
    body = c_resp.json()
    batch_id = body["batch_id"]
    assert body["status"] == "uploading"
    assert body["max_photos"] == 300
    assert body["daily_quota"]["upload_limit"] == 600

    # Cross-user IDOR returns 404 across GET, DELETE, PATCH, export, commit
    app.dependency_overrides[get_current_user] = lambda: _user_other()
    assert env.client.get(f"/api/v1/sd_batches/{batch_id}").status_code == 404
    assert env.client.delete(f"/api/v1/sd_batches/{batch_id}").status_code == 404
    assert env.client.patch(f"/api/v1/sd_batches/{batch_id}/lots", json={"action": "undo"}).status_code == 404
    assert env.client.get(f"/api/v1/sd_batches/{batch_id}/export?format=csv").status_code == 404
    assert env.client.post(f"/api/v1/sd_batches/{batch_id}/commit", json={}).status_code == 404


# ── Test 2: Photo Upload Validation, 413 Stream Cap, Checksum, Idempotency & 409 ─

def test_upload_validation_stream_413_idempotency_and_conflicts(env, monkeypatch):
    batch_id = env.client.post(
        "/api/v1/sd_batches",
        json={"session_label": "Upload Guard Test", "expected_photo_count": 2},
    ).json()["batch_id"]

    jpg_a = _make_tiny_jpeg((100, 100, 100))
    sha_a = hashlib.sha256(jpg_a).hexdigest()
    jpg_b = _make_tiny_jpeg((200, 50, 50))

    # Bad filename traversal / %2F -> 400
    for bad_fn in ("../IMG_0001.JPG", "IMG%2F0001.JPG", "photo.cr2"):
        r = env.client.post(
            f"/api/v1/sd_batches/{batch_id}/photos",
            files={"file": (bad_fn, jpg_a, "image/jpeg")},
            data={"seq_index": "0", "source_filename": bad_fn},
        )
        assert r.status_code == 400

    # Bad relative_path -> 400
    r_rel = env.client.post(
        f"/api/v1/sd_batches/{batch_id}/photos",
        files={"file": ("IMG_0001.JPG", jpg_a, "image/jpeg")},
        data={"seq_index": "0", "source_filename": "IMG_0001.JPG", "relative_path": "../DCIM/IMG_0001.JPG"},
    )
    assert r_rel.status_code == 400

    # Checksum mismatch -> 400
    r_sha = env.client.post(
        f"/api/v1/sd_batches/{batch_id}/photos",
        files={"file": ("IMG_0001.JPG", jpg_a, "image/jpeg")},
        data={"seq_index": "0", "source_filename": "IMG_0001.JPG", "client_sha256": "0" * 64},
    )
    assert r_sha.status_code == 400

    # Corrupt image -> 400
    r_bad = env.client.post(
        f"/api/v1/sd_batches/{batch_id}/photos",
        files={"file": ("IMG_0001.JPG", b"not-jpeg-data", "image/jpeg")},
        data={"seq_index": "0", "source_filename": "IMG_0001.JPG"},
    )
    assert r_bad.status_code == 400

    # Streaming >15 MB abort -> 413 (use lowered MAX_IMAGE_BYTES for fast test)
    monkeypatch.setattr(sd_routes, "MAX_IMAGE_BYTES", 2048)
    r_big = env.client.post(
        f"/api/v1/sd_batches/{batch_id}/photos",
        files={"file": ("IMG_0001.JPG", b"\xff" * 4096, "image/jpeg")},
        data={"seq_index": "0", "source_filename": "IMG_0001.JPG"},
    )
    assert r_big.status_code == 413
    monkeypatch.setattr(sd_routes, "MAX_IMAGE_BYTES", 15 * 1024 * 1024)

    # Valid upload -> 200 already_uploaded=False
    r_ok = env.client.post(
        f"/api/v1/sd_batches/{batch_id}/photos",
        files={"file": ("IMG_0001.JPG", jpg_a, "image/jpeg")},
        data={
            "seq_index": "0",
            "source_filename": "IMG_0001.JPG",
            "relative_path": "DCIM/100CANON/IMG_0001.JPG",
            "client_sha256": sha_a,
        },
    )
    assert r_ok.status_code == 200
    assert r_ok.json()["already_uploaded"] is False

    # Same seq + same sha256 -> idempotent 200 already_uploaded=True
    r_idem = env.client.post(
        f"/api/v1/sd_batches/{batch_id}/photos",
        files={"file": ("IMG_0001.JPG", jpg_a, "image/jpeg")},
        data={"seq_index": "0", "source_filename": "IMG_0001.JPG", "client_sha256": sha_a},
    )
    assert r_idem.status_code == 200
    assert r_idem.json()["already_uploaded"] is True

    # Same seq + DIFFERENT sha256 -> 409 Conflict
    r_conf = env.client.post(
        f"/api/v1/sd_batches/{batch_id}/photos",
        files={"file": ("IMG_0001.JPG", jpg_b, "image/jpeg")},
        data={"seq_index": "0", "source_filename": "IMG_0001.JPG"},
    )
    assert r_conf.status_code == 409


# ── Test 3: Zero-Trust Tampered GCS URI Rejected with 403 ─────────────────────

def test_tampered_gcs_uri_in_firestore_rejected_with_403(env):
    batch_id = env.client.post(
        "/api/v1/sd_batches",
        json={"session_label": "Tamper Test", "expected_photo_count": 1},
    ).json()["batch_id"]
    jpg = _make_tiny_jpeg()
    env.client.post(
        f"/api/v1/sd_batches/{batch_id}/photos",
        files={"file": ("IMG_0001.JPG", jpg, "image/jpeg")},
        data={"seq_index": "0", "source_filename": "IMG_0001.JPG"},
    )

    # Attacker tampers Firestore doc directly to point to another user's private GCS blob
    photo_path = f"users/collector_paid@example.com/sd_lot_batches/{batch_id}/photos/0000"
    env.db.store[photo_path]["gcs_display_uri"] = (
        "gs://numista-uploads-studio-9101802118-8c9a8/users/victim@example.com/coins/secret.jpg"
    )

    assert env.client.post(
        f"/api/v1/sd_batches/{batch_id}/sign_thumbs",
        json={"seqs": [0]},
    ).status_code == 403

    assert env.client.post(
        f"/api/v1/sd_batches/{batch_id}/detect_lots",
        json={"start_seq": 0, "limit": 8},
    ).status_code == 403

    # Also test tampered URI on staged item during commit
    item_path = f"users/collector_paid@example.com/sd_lot_batches/{batch_id}/items/item_tampered"
    env.db.store[item_path] = {
        "id": "item_tampered",
        "category": "coin",
        "lot_number": "1",
        "lot_item_id": "1",
        "title": "Tampered",
        "source_filenames": ["IMG_0001.JPG"],
        "owner_photos": [
            {"id": "p1", "url": "gs://numista-uploads-studio-9101802118-8c9a8/users/victim@example.com/coins/secret.jpg"}
        ],
        "excluded_from_commit": False,
    }
    assert env.client.post(f"/api/v1/sd_batches/{batch_id}/commit", json={}).status_code == 403


# ── Test 4: Full 12-Photo End-to-End Flow + Gemini 4 Retry + Direct Commit ────

def test_full_12_photo_pipeline_all_collections_patch_export_commit_and_delete(env, monkeypatch):
    # Pre-seed existing user collection with 1 owned coin, 1 demo coin, 1 sold coin (duplicate matching check)
    user_prefix = "users/collector_paid@example.com"
    env.db.store[f"{user_prefix}/coins/existing_owned_1881"] = {
        "Year": "1881",
        "Denomination": "Dollar",
        "Program/Series": "Morgan Dollar",
        "mint_mark": "",
        "status": "active",
        "is_demo": False,
        "Storage Location": "Safe Shelf A",
        "image_url_obverse": "gs://numista-uploads-studio-9101802118-8c9a8/users/collector_paid@example.com/coins/old.jpg",
    }
    env.db.store[f"{user_prefix}/coins/demo_1881"] = {
        "Year": "1881",
        "Denomination": "Dollar",
        "status": "active",
        "is_demo": True,
    }
    env.db.store[f"{user_prefix}/coins/sold_1881"] = {
        "Year": "1881",
        "Denomination": "Dollar",
        "status": "sold",
        "is_demo": False,
    }

    batch_id = env.client.post(
        "/api/v1/sd_batches",
        json={
            "session_label": 'Aunt Session"; filename="evil.exe',
            "location_label": "Dining Room Table",
            "expected_photo_count": 12,
        },
    ).json()["batch_id"]

    # Upload 12 synthetic photos across rollover folders 100CANON & 101CANON
    manifest = [
        ("IMG_9998.JPG", "DCIM/100CANON/IMG_9998.JPG"),  # seq 0: unassigned
        ("IMG_9999.JPG", "DCIM/100CANON/IMG_9999.JPG"),  # seq 1: LOT 1 anchor
        ("IMG_0001.JPG", "DCIM/100CANON/IMG_0001.JPG"),  # seq 2: LOT 1 obv (rollover collision basename!)
        ("IMG_0001.JPG", "DCIM/101CANON/IMG_0001.JPG"),  # seq 3: LOT 1 rev (rollover collision basename!)
        ("IMG_0002.JPG", "DCIM/101CANON/IMG_0002.JPG"),  # seq 4: LOT 2 NGC anchor
        ("IMG_0003.JPG", "DCIM/101CANON/IMG_0003.JPG"),  # seq 5: LOT 2 repeated card
        ("IMG_0004.JPG", "DCIM/101CANON/IMG_0004.JPG"),  # seq 6: LOT 4 overview (3-piece set)
        ("IMG_0005.JPG", "DCIM/101CANON/IMG_0005.JPG"),  # seq 7: LOT 4 glass
        ("IMG_0006.JPG", "DCIM/101CANON/IMG_0006.JPG"),  # seq 8: LOT 4 $5 silver cert
        ("IMG_0007.JPG", "DCIM/101CANON/IMG_0007.JPG"),  # seq 9: LOT 4 1921-S obv
        ("IMG_0008.JPG", "DCIM/101CANON/IMG_0008.JPG"),  # seq 10: LOT 4 1921-S rev
        ("IMG_0009.JPG", "DCIM/101CANON/IMG_0009.JPG"),  # seq 11: LOT 4 close-up
    ]
    for idx, (fn, rel) in enumerate(manifest):
        jpg = _make_tiny_jpeg((50 + idx * 10, 80, 120))
        up = env.client.post(
            f"/api/v1/sd_batches/{batch_id}/photos",
            files={"file": (fn, jpg, "image/jpeg")},
            data={"seq_index": str(idx), "source_filename": fn, "relative_path": rel},
        )
        assert up.status_code == 200

    # Sign thumbs endpoint (dedicated 45-min V4 signing)
    sign_r = env.client.post(f"/api/v1/sd_batches/{batch_id}/sign_thumbs", json={"seqs": [0, 1, 2]})
    assert sign_r.status_code == 200
    assert sign_r.json()["expires_in_seconds"] == 2700
    assert set(sign_r.json()["signed_urls"].keys()) == {"0", "1", "2"}

    # Mock Gemini for Stage 1 (including testing Gemini-4-only retry on first malformed response!) & Stage 2
    stage1_models_called: List[str] = []
    stage1_first_fail = {"done": False}

    class FakeGenAIModels:
        def generate_content(self, *, model: str, contents: Any, config: Any):
            prompt = getattr(contents[0], "text", "")
            usage = SimpleNamespace(prompt_token_count=1200, candidates_token_count=300, total_token_count=1500)
            if "has_lot_card" in prompt:
                stage1_models_called.append(model)
                if not stage1_first_fail["done"]:
                    stage1_first_fail["done"] = True
                    return SimpleNamespace(text="NOT_VALID_JSON", usage_metadata=usage)
                # Parse seq indices present in contents
                seqs_in_call = []
                for part in contents[1:]:
                    txt = getattr(part, "text", "") or ""
                    if "seq_index=" in txt:
                        s_val = int(txt.split("seq_index=")[1].split(",")[0])
                        seqs_in_call.append(s_val)
                photos_out = []
                card_map = {1: "LOT 1", 4: "LOT 2", 5: "LOT 2", 6: "LOT 4"}
                for s in seqs_in_call:
                    photos_out.append(
                        {
                            "seq_index": s,
                            "has_lot_card": s in card_map,
                            "detected_lot_number": card_map.get(s, ""),
                            "lot_card_confidence": 0.96 if s in card_map else 0.0,
                            "card_evidence": f"Card {card_map[s]}" if s in card_map else "",
                            "photo_role": "lot_anchor_overview" if s in card_map else "item_reverse",
                        }
                    )
                return SimpleNamespace(text=json.dumps({"photos": photos_out}), usage_metadata=usage)

            # Stage 2 extraction responses by lot number
            if "Lot #1 " in prompt:
                return SimpleNamespace(
                    text=json.dumps(
                        {
                            "lot_number": "1",
                            "is_multi_item_lot": False,
                            "items": [
                                {
                                    "title": "1881 Morgan Silver Dollar",
                                    "category": "coin",
                                    "country_origin": "United States",
                                    "year_or_era": "1881",
                                    "denomination": "Dollar",
                                    "program_series": "Morgan Dollar",
                                    "mint_mark_visible_in_photo": False,
                                    "mint_mark": "",
                                    "mint": "Philadelphia",  # AI tried to guess Philly -> MUST be forced blank!
                                    "condition": "MS-64",  # Raw coin -> MUST downgrade to Uncirculated!
                                    "ai_confidence_score": 0.92,
                                    "source_filenames": ["IMG_9999.JPG", "100CANON/IMG_0001.JPG", "101CANON/IMG_0001.JPG"],
                                }
                            ],
                        }
                    ),
                    usage_metadata=usage,
                )
            if "Lot #2 " in prompt:
                return SimpleNamespace(
                    text=json.dumps(
                        {
                            "lot_number": "2",
                            "is_multi_item_lot": False,
                            "items": [
                                {
                                    "title": "1921 Morgan Dollar NGC MS63",
                                    "category": "coin",
                                    "country_origin": "United States",
                                    "year_or_era": "1921",
                                    "denomination": "Dollar",
                                    "program_series": "Morgan Dollar",
                                    "grading_service": "NGC",
                                    "cert_number": "9990001-001",
                                    "mint_mark_visible_in_photo": False,
                                    "condition": "MS-63",  # Certified NGC -> MUST stay MS-63!
                                    "ai_confidence_score": 0.95,
                                    "source_filenames": ["IMG_0002.JPG", "IMG_0003.JPG"],
                                }
                            ],
                        }
                    ),
                    usage_metadata=usage,
                )
            # Lot #4: 3-piece estate set -> 4a depression_glass, 4b currency, 4c coin
            return SimpleNamespace(
                text=json.dumps(
                    {
                        "lot_number": "4",
                        "is_multi_item_lot": True,
                        "items": [
                            {
                                "title": "1930s Green Depression Glass Bowl",
                                "category": "depression_glass",
                                "country_origin": "United States",
                                "year_or_era": "1930s",
                                "condition": "Good",
                                "metal_or_material": "Uranium Green Glass",
                                "ai_confidence_score": 0.88,
                                "source_filenames": ["IMG_0004.JPG", "IMG_0005.JPG"],
                                "obverse_filename": "IMG_0005.JPG",
                            },
                            {
                                "title": "1934 $5 Silver Certificate",
                                "category": "currency",
                                "country_origin": "United States",
                                "year_or_era": "1934",
                                "denomination": "$5",
                                "condition": "VF-20",
                                "ai_confidence_score": 0.91,
                                "source_filenames": ["IMG_0006.JPG"],
                                "obverse_filename": "IMG_0006.JPG",
                            },
                            {
                                "title": "1921-S Morgan Silver Dollar",
                                "category": "coin",
                                "country_origin": "United States",
                                "year_or_era": "1921",
                                "denomination": "Dollar",
                                "program_series": "Morgan Dollar",
                                "mint_mark_visible_in_photo": True,
                                "mint_mark": "S",
                                "mint": "San Francisco",
                                "condition": "Circulated",
                                "ai_confidence_score": 0.94,
                                "source_filenames": ["IMG_0007.JPG", "IMG_0008.JPG", "IMG_0009.JPG"],
                                "obverse_filename": "IMG_0007.JPG",
                                "reverse_filename": "IMG_0008.JPG",
                            },
                        ],
                    }
                ),
                usage_metadata=usage,
            )

    monkeypatch.setattr(sd_routes, "genai_client", SimpleNamespace(models=FakeGenAIModels()))

    # Stage 1 chunked (limit=8 -> chunk 1: 0..7, chunk 2: 8..11)
    d1 = env.client.post(f"/api/v1/sd_batches/{batch_id}/detect_lots", json={"start_seq": 0, "limit": 8})
    assert d1.status_code == 200
    assert d1.json()["done"] is False
    assert d1.json()["next_seq"] == 8

    d2 = env.client.post(f"/api/v1/sd_batches/{batch_id}/detect_lots", json={"start_seq": 8, "limit": 8})
    assert d2.status_code == 200
    assert d2.json()["done"] is True
    lots = d2.json()["lots"]
    assert [l["lot_number"] for l in lots] == ["UNASSIGNED", "1", "2", "4"]

    # GEM build check #1: Verify EVERY Stage 1 call stayed strictly on Gemini 4 (NEVER 3.5-flash-lite!)
    assert stage1_models_called
    assert all(m.startswith("gemini-4-") for m in stage1_models_called)

    # Verify rollover basename disambiguation on Lot 1
    lot1 = lots[1]
    assert "100CANON/IMG_0001.JPG" in lot1["source_filenames"]
    assert "101CANON/IMG_0001.JPG" in lot1["source_filenames"]

    # Explicitly requesting lot_unassigned without opt-in -> 400
    assert env.client.post(
        f"/api/v1/sd_batches/{batch_id}/extract_lots",
        json={"lot_ids": ["lot_unassigned"]},
    ).status_code == 400

    # Hide accidental unassigned photo (seq 0) via PATCH /lots
    p_drop = env.client.patch(
        f"/api/v1/sd_batches/{batch_id}/lots",
        json={"action": "drop_photo", "seq_index": 0},
    )
    assert p_drop.status_code == 200
    assert p_drop.json()["can_undo"] is True
    assert [l["lot_number"] for l in p_drop.json()["lots"]] == ["1", "2", "4"]

    # Extract all 3 remaining lots (max_lots=1 loop)
    extracted_all = []
    for _ in range(3):
        ex = env.client.post(f"/api/v1/sd_batches/{batch_id}/extract_lots", json={"max_lots": 1})
        assert ex.status_code == 200
        extracted_all.extend(ex.json()["chunk_items"])
    assert ex.json()["done"] is True
    assert len(extracted_all) == 5

    by_lot_item = {it["lot_item_id"]: it for it in extracted_all}
    assert set(by_lot_item.keys()) == {"1", "2", "4a", "4b", "4c"}

    # Lot 1 checks: blank mint enforced, raw MS-64 downgraded, duplicate matched ONLY active owned coin (not demo/sold)
    assert by_lot_item["1"]["mint"] == ""
    assert by_lot_item["1"]["mint_mark"] == ""
    assert by_lot_item["1"]["condition"] == "Uncirculated"
    assert [d["doc_id"] for d in by_lot_item["1"]["duplicate_candidates"]] == ["existing_owned_1881"]

    # Lot 2 check: NGC certified MS-63 preserved
    assert by_lot_item["2"]["condition"] == "MS-63"

    # PATCH /items/{item_id}: collector confirms mint note on Lot 1 and updates title
    item1_id = by_lot_item["1"]["id"]
    patched = env.client.patch(
        f"/api/v1/sd_batches/{batch_id}/items/{item1_id}",
        json={"title": "1881 Morgan Silver Dollar (Checked)", "estimated_collector_notes": "Bag #1 verified"},
    )
    assert patched.status_code == 200
    assert patched.json()["item"]["title"] == "1881 Morgan Silver Dollar (Checked)"

    # Export JSON & CSV -> verify hardcoded Content-Disposition (no header injection from session_label!)
    exp_json = env.client.get(f"/api/v1/sd_batches/{batch_id}/export?format=json")
    assert exp_json.status_code == 200
    assert exp_json.headers["content-disposition"] == f'attachment; filename="sd_batch_{batch_id}.json"'
    assert exp_json.json()["schemaVersion"] == "sd_lot_v1"

    exp_csv = env.client.get(f"/api/v1/sd_batches/{batch_id}/export?format=csv")
    assert exp_csv.status_code == 200
    assert exp_csv.headers["content-disposition"] == f'attachment; filename="sd_batch_{batch_id}.csv"'
    assert "gs://" not in exp_csv.text
    assert "4a" in exp_csv.text and "4b" in exp_csv.text and "4c" in exp_csv.text

    # Direct Commit (coins + currency + world_items — ZERO review_queue!)
    c1 = env.client.post(f"/api/v1/sd_batches/{batch_id}/commit", json={})
    assert c1.status_code == 200
    c1_body = c1.json()
    assert c1_body["committed_count"] == 5
    assert c1_body["already_committed_count"] == 0
    assert c1_body["collections_written"] == {"coins": 3, "currency": 1, "world_items": 1}
    assert c1_body["duplicate_flagged_count"] == 1

    # Verify idempotent repeat commit creates 0 duplicates
    c2 = env.client.post(f"/api/v1/sd_batches/{batch_id}/commit", json={})
    assert c2.status_code == 200
    assert c2.json()["committed_count"] == 0
    assert c2.json()["already_committed_count"] == 5

    # Verify PATCH on committed item & committed lot returns 409
    assert env.client.patch(
        f"/api/v1/sd_batches/{batch_id}/items/{item1_id}",
        json={"title": "Should Fail"},
    ).status_code == 409

    # Verify exact Firestore schemas & ZERO review_queue & ZERO Storage Location clobber
    assert not any("/review_queue/" in p for p in env.db.store)
    assert env.db.store[f"{user_prefix}/coins/existing_owned_1881"]["Storage Location"] == "Safe Shelf A"

    # Lot 1 coin doc
    coin1_doc = env.db.store[f"{user_prefix}/coins/{item1_id}"]
    assert coin1_doc["is_demo"] is False
    assert coin1_doc["is_demo_cleared"] is False
    assert coin1_doc["mint"] == ""  # ZERO Philadelphia invented!
    assert coin1_doc["Storage Location"] == ""  # opt-in was False
    assert coin1_doc["image_url_obverse"].startswith("gs://")
    assert all("storage_path" not in p and "original_storage_path" not in p for p in coin1_doc["owner_photos"])

    # Lot 4a Depression Glass -> world_items exact Dart contract parity
    glass_doc = env.db.store[f"{user_prefix}/world_items/{by_lot_item['4a']['id']}"]
    assert glass_doc["item_type"] == "collectible"
    assert isinstance(glass_doc["ai_confidence"], float)
    assert isinstance(glass_doc["created_at"], datetime)
    assert "mint" not in glass_doc  # ZERO coin mint pollution!
    assert glass_doc["image_obverse"].startswith("gs://")

    # Lot 4b Silver Certificate -> currency exact contract parity
    bill_doc = env.db.store[f"{user_prefix}/currency/{by_lot_item['4b']['id']}"]
    assert bill_doc["item_type"] == "paper_currency"
    assert bill_doc["currency_type"] == "silver_certificate"
    assert bill_doc["Description"] == "1934 $5 Silver Certificate"

    # Lot 4c 1921-S -> coins with verified San Francisco mint
    coin4c_doc = env.db.store[f"{user_prefix}/coins/{by_lot_item['4c']['id']}"]
    assert coin4c_doc["mint"] == "San Francisco"
    assert coin4c_doc["mint_mark"] == "S"
    assert coin4c_doc["lot_item_id"] == "4c"

    # DELETE committed batch -> archives (preserves GCS blobs!)
    del_committed = env.client.delete(f"/api/v1/sd_batches/{batch_id}")
    assert del_committed.status_code == 200
    assert del_committed.json()["action"] == "archived"
    assert del_committed.json()["blobs_deleted"] == 0
    # Archived batch excluded from default list
    assert all(b["batch_id"] != batch_id for b in env.client.get("/api/v1/sd_batches").json()["batches"])


# ── Test 5: DELETE Uncommitted Purges Blobs, Lease 409, Mega-Lot Cursor, Quotas & Free Overflow ─

def test_delete_uncommitted_lease_409_mega_lot_window_and_free_quotas(env, monkeypatch):
    # 1. Uncommitted DELETE purges GCS blobs & docs
    b_un = env.client.post(
        "/api/v1/sd_batches",
        json={"session_label": "Discard Me", "expected_photo_count": 1},
    ).json()["batch_id"]
    env.client.post(
        f"/api/v1/sd_batches/{b_un}/photos",
        files={"file": ("IMG_0001.JPG", _make_tiny_jpeg(), "image/jpeg")},
        data={"seq_index": "0", "source_filename": "IMG_0001.JPG"},
    )
    del_r = env.client.delete(f"/api/v1/sd_batches/{b_un}")
    assert del_r.status_code == 200
    assert del_r.json()["action"] == "deleted"
    assert del_r.json()["blobs_deleted"] == 2  # original + display

    # 2. Active 90s lease returns 409 Conflict; Mega-lot 15 photos releases lease cleanly between windows
    b_mega = env.client.post(
        "/api/v1/sd_batches",
        json={"session_label": "Mega Lot Test", "expected_photo_count": 15},
    ).json()["batch_id"]
    owner = "collector_paid@example.com"
    for i in range(15):
        uri = f"gs://numista-uploads-studio-9101802118-8c9a8/users/{owner}/sd_batches/{b_mega}/display/{i:04d}_IMG_{i:04d}.jpg"
        env.db.store[f"users/{owner}/sd_lot_batches/{b_mega}/photos/{i:04d}"] = {
            "seq_index": i,
            "source_filename": f"IMG_{i:04d}.JPG",
            "display_source_filename": f"IMG_{i:04d}.JPG",
            "gcs_display_uri": uri,
            "gcs_original_uri": uri,
            "dropped": False,
            "stage1_status": "done",
        }
    lot_path = f"users/{owner}/sd_lot_batches/{b_mega}/lots/lot_mega0001"
    env.db.store[lot_path] = {
        "lot_doc_id": "lot_mega0001",
        "sort_order": 0,
        "first_seq_index": 0,
        "lot_number": "10",
        "photo_seqs": list(range(15)),
        "source_filenames": [f"IMG_{i:04d}.JPG" for i in range(15)],
        "anchor_seq": 0,
        "extraction_status": "extracting",
        "lease_expires_at": datetime.now(timezone.utc) + timedelta(seconds=60),
        "next_window_index": 0,
    }
    # Active lease -> 409 Conflict
    assert env.client.post(
        f"/api/v1/sd_batches/{b_mega}/extract_lots",
        json={"lot_ids": ["lot_mega0001"], "window_index": 0},
    ).status_code == 409

    # Clear lease -> run Window 0 (photos 0..10), verify lease cleared & next_window_index=1, then Window 1 succeeds!
    env.db.store[lot_path]["extraction_status"] = "pending"
    env.db.store[lot_path]["lease_expires_at"] = None

    class MegaGenAI:
        def generate_content(self, *, model: str, contents: Any, config: Any):
            prompt = getattr(contents[0], "text", "")
            usage = SimpleNamespace(prompt_token_count=2000, candidates_token_count=400, total_token_count=2400)
            if "PRIOR EXTRACTED ITEMS" in prompt:
                return SimpleNamespace(
                    text=json.dumps(
                        {
                            "lot_number": "10",
                            "is_multi_item_lot": True,
                            "items": [
                                {
                                    "merge_into_item_index": 0,
                                    "source_filenames": ["IMG_0012.JPG", "IMG_0014.JPG"],
                                }
                            ],
                        }
                    ),
                    usage_metadata=usage,
                )
            return SimpleNamespace(
                text=json.dumps(
                    {
                        "lot_number": "10",
                        "is_multi_item_lot": True,
                        "items": [
                            {
                                "title": "1900 Morgan Dollar",
                                "category": "coin",
                                "year_or_era": "1900",
                                "denomination": "Dollar",
                                "source_filenames": ["IMG_0000.JPG", "IMG_0001.JPG"],
                            }
                        ],
                    }
                ),
                usage_metadata=usage,
            )

    monkeypatch.setattr(sd_routes, "genai_client", SimpleNamespace(models=MegaGenAI()))
    w0 = env.client.post(
        f"/api/v1/sd_batches/{b_mega}/extract_lots",
        json={"lot_ids": ["lot_mega0001"], "window_index": 0},
    )
    assert w0.status_code == 200
    assert w0.json()["active_lot_next_window"] == 1
    assert env.db.store[lot_path]["lease_expires_at"] is None

    w1 = env.client.post(
        f"/api/v1/sd_batches/{b_mega}/extract_lots",
        json={"lot_ids": ["lot_mega0001"], "window_index": 1},
    )
    assert w1.status_code == 200
    assert w1.json()["active_lot_next_window"] is None
    assert w1.json()["done"] is True
    assert "IMG_0014.JPG" in w1.json()["chunk_items"][0]["source_filenames"]

    # 3. Free tier: >25 AI photos hits 429; Free-tier coin commit triggers apply_free_overflow_lock
    app.dependency_overrides[get_current_user] = lambda: _user_free()
    free_owner = "collector_free@example.com"
    b_free = env.client.post(
        "/api/v1/sd_batches",
        json={"session_label": "Free Test", "expected_photo_count": 12},
    ).json()
    assert b_free["daily_quota"]["detect_limit"] == 25
    assert b_free["daily_quota"]["upload_limit"] == 50
    fb_id = b_free["batch_id"]

    # Seed 20 already-used detect photos today; trying to detect 8 more -> 28 > 25 -> 429!
    today = datetime.now(timezone.utc).strftime("%Y-%m-%d")
    env.db.store[f"_rate_limits/uid_free_03/sd_batch_detect_photos/{today}"] = {"count": 20}
    for i in range(8):
        uri = f"gs://numista-uploads-studio-9101802118-8c9a8/users/{free_owner}/sd_batches/{fb_id}/display/{i:04d}_IMG.jpg"
        env.db.store[f"users/{free_owner}/sd_lot_batches/{fb_id}/photos/{i:04d}"] = {
            "seq_index": i,
            "source_filename": f"IMG_{i:04d}.JPG",
            "display_source_filename": f"IMG_{i:04d}.JPG",
            "gcs_display_uri": uri,
            "gcs_original_uri": uri,
            "dropped": False,
            "stage1_status": "pending",
        }
    assert env.client.post(
        f"/api/v1/sd_batches/{fb_id}/detect_lots",
        json={"start_seq": 0, "limit": 8},
    ).status_code == 429

    # Free-tier overflow lock: user already has 10 open coins, commits 2 new coins -> locked_overflow_count == 2
    for idx in range(10):
        env.db.store[f"users/{free_owner}/coins/old_coin_{idx:02d}"] = {
            "is_demo": False,
            "is_demo_cleared": False,
            "status": "active",
            "created_at": datetime(2026, 1, 1, 0, idx, tzinfo=timezone.utc),
        }
    for j in range(2):
        uri = f"gs://numista-uploads-studio-9101802118-8c9a8/users/{free_owner}/sd_batches/{fb_id}/display/{j:04d}_IMG.jpg"
        env.db.store[f"users/{free_owner}/sd_lot_batches/{fb_id}/items/new_coin_{j}"] = {
            "id": f"new_coin_{j}",
            "category": "coin",
            "lot_number": str(j + 1),
            "lot_item_id": str(j + 1),
            "title": f"192{j} Silver Dollar",
            "source_filenames": [f"IMG_{j:04d}.JPG"],
            "owner_photos": [{"id": f"p_{j}", "url": uri, "original_url": uri}],
            "image_url_obverse": uri,
            "excluded_from_commit": False,
        }
    commit_free = env.client.post(f"/api/v1/sd_batches/{fb_id}/commit", json={})
    assert commit_free.status_code == 200
    assert commit_free.json()["committed_count"] == 2
    assert commit_free.json()["locked_overflow_count"] == 2

    # 4. Global circuit breaker blocks even admin/paid users with 429
    app.dependency_overrides[get_current_user] = lambda: {"uid": "uid_admin", "email": "admin@example.com", "admin": True}
    env.db.store[f"_rate_limits/_global/sd_batch_detect_photos/{today}"] = {"count": 2998}
    b_adm = env.client.post(
        "/api/v1/sd_batches",
        json={"session_label": "Global Cap Test", "expected_photo_count": 4},
    ).json()["batch_id"]
    for i in range(4):
        uri = f"gs://numista-uploads-studio-9101802118-8c9a8/users/admin@example.com/sd_batches/{b_adm}/display/{i:04d}_IMG.jpg"
        env.db.store[f"users/admin@example.com/sd_lot_batches/{b_adm}/photos/{i:04d}"] = {
            "seq_index": i,
            "source_filename": f"IMG_{i:04d}.JPG",
            "display_source_filename": f"IMG_{i:04d}.JPG",
            "gcs_display_uri": uri,
            "gcs_original_uri": uri,
            "dropped": False,
            "stage1_status": "pending",
        }
    assert env.client.post(
        f"/api/v1/sd_batches/{b_adm}/detect_lots",
        json={"start_seq": 0, "limit": 4},
    ).status_code == 429


# ── Test 6: Non-Admin Paid 300-Photo Full Stage 1 + Stage 2 + sign_thumbs Zero 429 ─

def test_non_admin_paid_300_photo_capacity_zero_429(env):
    rkey = "uid_paid_01"
    # Simulate 300 detect photos + 300 extract photos + 300 sign_thumbs calls for non-admin paid user
    sd_routes.check_and_increment_sd_dual_rate_cap(
        uid=rkey,
        endpoint="sd_batch_detect_photos",
        amount=300,
        per_user_limit=sd_routes.SD_BATCH_DETECT_PAID_LIMIT,
        global_limit=sd_routes.SD_BATCH_DETECT_GLOBAL_LIMIT,
        is_admin=False,
    )
    sd_routes.check_and_increment_sd_dual_rate_cap(
        uid=rkey,
        endpoint="sd_batch_extract_photos",
        amount=300,
        per_user_limit=sd_routes.SD_BATCH_EXTRACT_PAID_LIMIT,
        global_limit=sd_routes.SD_BATCH_EXTRACT_GLOBAL_LIMIT,
        is_admin=False,
    )
    for _ in range(6):  # 6 * 50 = 300 signed thumbs
        deps.check_and_increment_rate_cap(
            rkey,
            "sd_batch_sign_thumbs",
            daily_limit=sd_routes.SD_BATCH_SIGN_THUMBS_DAILY_LIMIT,
            is_admin=False,
            amount=50,
        )
    # 301st photo upload slot rejected by Form le=299 -> 422 and existing count check -> 409
    b_id = env.client.post(
        "/api/v1/sd_batches",
        json={"session_label": "Cap 300 Test", "expected_photo_count": 300},
    ).json()["batch_id"]
    r_301 = env.client.post(
        f"/api/v1/sd_batches/{b_id}/photos",
        files={"file": ("IMG_0300.JPG", _make_tiny_jpeg(), "image/jpeg")},
        data={"seq_index": "300", "source_filename": "IMG_0300.JPG"},
    )
    assert r_301.status_code == 422


# ── Test 7: Thermal QR Short-Circuit + Multi-QR UNASSIGNED + Gemini 4 Neon ───

def test_thermal_qr_short_circuits_stage1_and_fallback_uses_gemini_4_neon_only(env, monkeypatch):
    import qrcode

    def _qr_jpeg(payloads):
        canvas = Image.new("RGB", (900, 700), (255, 255, 255))
        for idx, text in enumerate(payloads):
            qr = qrcode.QRCode(error_correction=qrcode.constants.ERROR_CORRECT_H, box_size=6, border=4)
            qr.add_data(text)
            qr.make(fit=True)
            img = qr.make_image(fill_color=(0, 0, 0), back_color=(255, 255, 255)).convert("RGB")
            canvas.paste(img, (80 + idx * 420, 160))
        buf = io.BytesIO()
        canvas.save(buf, format="JPEG", quality=92)
        return buf.getvalue()

    batch_id = env.client.post(
        "/api/v1/sd_batches",
        json={"session_label": "Thermal QR Hybrid", "expected_photo_count": 4},
    ).json()["batch_id"]

    frames = [
        ("IMG_0001.JPG", _qr_jpeg(["AJLOT:AJ1"])),                # seq 0: deterministic QR single
        ("IMG_0002.JPG", _qr_jpeg(["AJLOT:AJ1", "AJLOT:AJ2"])),  # seq 1: 2-QR conflict -> UNASSIGNED
        ("IMG_0003.JPG", _make_tiny_jpeg((200, 190, 170))),       # seq 2: non-QR handwritten card
        ("IMG_0004.JPG", _qr_jpeg(["AJLOT:AJ3"])),                # seq 3: deterministic QR single
    ]
    for seq, (fn, raw_jpg) in enumerate(frames):
        up = env.client.post(
            f"/api/v1/sd_batches/{batch_id}/photos",
            files={"file": (fn, raw_jpg, "image/jpeg")},
            data={"seq_index": str(seq), "source_filename": fn},
        )
        assert up.status_code == 200

    # Verify upload persisted deterministic QR scan results
    owner = "collector_paid@example.com"
    assert env.db.store[f"users/{owner}/sd_lot_batches/{batch_id}/photos/0000"]["qr_status"] == "single"
    assert env.db.store[f"users/{owner}/sd_lot_batches/{batch_id}/photos/0000"]["qr_detected_lots"] == ["AJ1"]
    assert env.db.store[f"users/{owner}/sd_lot_batches/{batch_id}/photos/0001"]["qr_status"] == "multiple"
    assert env.db.store[f"users/{owner}/sd_lot_batches/{batch_id}/photos/0002"]["qr_status"] == "none"

    called_models: List[str] = []
    called_seqs: List[int] = []

    class FakeNeonModels:
        def generate_content(self, *, model: str, contents: Any, config: Any):
            called_models.append(model)
            # First attempt (neon) fails parse -> verify retry uses hydrogen ONLY!
            if len(called_models) == 1:
                return SimpleNamespace(text="BAD_JSON", usage_metadata=None)
            for part in contents[1:]:
                txt = getattr(part, "text", "") or ""
                if "seq_index=" in txt:
                    called_seqs.append(int(txt.split("seq_index=")[1].split(",")[0]))
            return SimpleNamespace(
                text=json.dumps(
                    {
                        "photos": [
                            {
                                "seq_index": 2,
                                "has_lot_card": True,
                                "detected_lot_number": "",
                                "lot_card_confidence": 0.0,
                                "is_blurry_or_glare": True,
                                "photo_role": "lot_anchor_overview",
                            }
                        ]
                    }
                ),
                usage_metadata=None,
            )

    monkeypatch.setattr(sd_routes, "genai_client", SimpleNamespace(models=FakeNeonModels()))

    det = env.client.post(f"/api/v1/sd_batches/{batch_id}/detect_lots", json={"start_seq": 0, "limit": 8})
    assert det.status_code == 200
    assert det.json()["done"] is True

    # Accuracy-first Stage 1 fallback: Neon primary + Hydrogen retry, ZERO argon, ZERO 3.5-lite
    assert called_models == ["gemini-4-neon", "gemini-4-hydrogen"]
    # QR-resolved photos (seq 0, 1, 3) NEVER hit Gemini!
    assert called_seqs == [2]

    # Dual rate cap only charged for the 1 non-QR photo!
    today = datetime.now(timezone.utc).strftime("%Y-%m-%d")
    assert env.db.store[f"_rate_limits/uid_paid_01/sd_batch_detect_photos/{today}"]["count"] == 1

    # Verify Continue Unfinished batch list shows exact 4/4 uploaded_photo_count
    batches_resp = env.client.get("/api/v1/sd_batches")
    assert batches_resp.status_code == 200
    this_batch = next(b for b in batches_resp.json()["batches"] if b["batch_id"] == batch_id)
    assert this_batch["uploaded_photo_count"] == 4
    assert this_batch["expected_photo_count"] == 4

    # seq 1 (multi-QR) + seq 2 (blurry) stay isolated in SEPARATE UNASSIGNED buckets between AJ1 and AJ3!
    lots = det.json()["lots"]
    assert [l["lot_number"] for l in lots] == ["AJ1", "UNASSIGNED", "UNASSIGNED", "AJ3"]
    conflict_id = lots[1]["lot_doc_id"]
    blurry_id = lots[2]["lot_doc_id"]
    assert conflict_id.startswith("lot_unassigned_")
    assert blurry_id.startswith("lot_unassigned_")
    assert "multiple_cards_in_frame" in lots[1]["sequence_warnings"]
    assert "unreadable_lot_card" in lots[2]["sequence_warnings"]

    # Stage 2 extraction MUST block mid-sequence UNASSIGNED without include_unassigned
    ext_block = env.client.post(
        f"/api/v1/sd_batches/{batch_id}/extract_lots",
        json={"lot_ids": [conflict_id]},
    )
    assert ext_block.status_code == 400


def test_sign_thumbs_embed_jpeg_b64_and_tampered_uri_block(env):
    import base64
    raw_jpg = _make_tiny_jpeg(color=(90, 120, 160), size=(320, 240))

    cr = env.client.post(
        "/api/v1/sd_batches",
        json={"session_label": "Embed Thumb Test", "expected_photo_count": 1},
    )
    assert cr.status_code == 201
    bid = cr.json()["batch_id"]
    up = env.client.post(
        f"/api/v1/sd_batches/{bid}/photos",
        data={"seq_index": "0", "source_filename": "IMG_0001.JPG"},
        files={"file": ("IMG_0001.JPG", raw_jpg, "image/jpeg")},
    )
    assert up.status_code == 200

    res = env.client.post(
        f"/api/v1/sd_batches/{bid}/sign_thumbs",
        json={"seqs": [0], "embed_jpeg_b64": True},
    )
    assert res.status_code == 200
    body = res.json()
    assert "0" in body["embedded_thumbs"]
    decoded = base64.b64decode(body["embedded_thumbs"]["0"])
    with Image.open(io.BytesIO(decoded)) as out_im:
        assert max(out_im.size) <= 120

    # Zero-trust: tampered GCS URI in photo doc -> 403
    env.db.store[f"users/collector_paid@example.com/sd_lot_batches/{bid}/photos/0000"][
        "gcs_display_uri"
    ] = "gs://numista-uploads-studio-9101802118-8c9a8/users/victim@example.com/coins/secret.jpg"
    tampered = env.client.post(
        f"/api/v1/sd_batches/{bid}/sign_thumbs",
        json={"seqs": [0], "embed_jpeg_b64": True},
    )
    assert tampered.status_code == 403


def test_commit_split_add_new_and_link_existing_and_skip_hold(env):
    # Seed existing owned coin to link onto
    env.db.store["users/collector_paid@example.com/coins/existing_coin_pcgs"] = {
        "Year": "1922",
        "Denomination": "Dollar",
        "Program/Series": "Peace Dollar",
        "Certification Number": "25651776",
        "Storage Location": "",
        "owner_photos": [],
    }
    cr = env.client.post(
        "/api/v1/sd_batches",
        json={"session_label": "Split Commit", "location_label": "Safe #2", "expected_photo_count": 2},
    )
    bid = cr.json()["batch_id"]
    for i in range(2):
        env.client.post(
            f"/api/v1/sd_batches/{bid}/photos",
            data={"seq_index": str(i), "source_filename": f"IMG_000{i+1}.JPG"},
            files={"file": (f"IMG_000{i+1}.JPG", _make_tiny_jpeg(), "image/jpeg")},
        )

    disp_0 = f"gs://numista-uploads-studio-9101802118-8c9a8/users/collector_paid@example.com/sd_batches/{bid}/display/0000_IMG_0001.JPG"
    disp_1 = f"gs://numista-uploads-studio-9101802118-8c9a8/users/collector_paid@example.com/sd_batches/{bid}/display/0001_IMG_0002.JPG"
    items_base = f"users/collector_paid@example.com/sd_lot_batches/{bid}/items"
    env.db.store[f"{items_base}/item_link"] = {
        "id": "item_link",
        "lot_number": "AJ1",
        "lot_item_id": "AJ1",
        "category": "coin",
        "title": "1922 Peace Dollar",
        "matched_doc_id": "existing_coin_pcgs",
        "matched_collection": "coins",
        "commit_action": "link_existing",
        "owner_photos": [{"id": "sd_0", "url": disp_0, "original_url": disp_0}],
        "source_filenames": ["IMG_0001.JPG"],
    }
    env.db.store[f"{items_base}/item_hold"] = {
        "id": "item_hold",
        "lot_number": "AJ2",
        "lot_item_id": "AJ2",
        "category": "coin",
        "title": "Unreadable Reverse Coin",
        "commit_action": "skip_hold",
        "owner_photos": [{"id": "sd_1", "url": disp_1, "original_url": disp_1}],
        "source_filenames": ["IMG_0002.JPG"],
    }

    res = env.client.post(
        f"/api/v1/sd_batches/{bid}/commit",
        json={"apply_session_location_if_blank": True},
    )
    assert res.status_code == 200
    body = res.json()
    assert body["linked_existing_count"] == 1
    assert body["skipped_hold_count"] == 1
    assert body["collections_written"] == {"coins": 0, "currency": 0, "world_items": 0}
    updated_coin = env.db.store["users/collector_paid@example.com/coins/existing_coin_pcgs"]
    assert updated_coin["Storage Location"] == "Safe #2"
    assert len(updated_coin["sd_lot_links"]) == 1
    assert len(updated_coin["owner_photos"]) == 1
    assert "storage_path" not in updated_coin["owner_photos"][0]
    assert "users/collector_paid@example.com/coins/item_hold" not in env.db.store


