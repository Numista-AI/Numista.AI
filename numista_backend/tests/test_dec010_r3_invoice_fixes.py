"""
Tests for DEC-010 R3 / DEC-012 backend Paper Trail fixes:
- B1: list_receipts ignores soft-committed / aborted / superseded / deleted review_queue docs
      so deleted committed coins drop linked counts to 0, while active coins sum unit Quantity.
- B2: delete_receipt ignores soft-committed review_queue docs, preserves GCS blob while a sibling
      receipt shares the same gcs_path, deletes blob when the last receipt referencing it is removed
      or when purge_blob=true is requested, and enforces 403 owner-folder isolation.
"""

import sys
from pathlib import Path
from unittest.mock import patch

from fastapi.testclient import TestClient

BACKEND_DIR = Path(__file__).resolve().parent.parent
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))

import main  # noqa: E402
from tests.test_v8_18_15e_regression import (  # noqa: E402
    InMemoryFirestore,
    MockCollectionReference,
    MockQuery,
)


class _ReceiptQuery(MockQuery):
    def __init__(self, db, col_path, filters=None):
        super().__init__(db, col_path, filters)
        self._order_field = None
        self._order_desc = False

    def where(self, field, op, val):
        q = _ReceiptQuery(self.db, self.col_path, self.filters + [(field, op, val)])
        q._order_field = self._order_field
        q._order_desc = self._order_desc
        q._limit_val = self._limit_val
        return q

    def select(self, _fields):
        return self

    def order_by(self, field, direction=None):
        q = _ReceiptQuery(self.db, self.col_path, self.filters)
        q._order_field = field
        q._order_desc = str(direction or "").upper().endswith("DESCENDING")
        q._limit_val = self._limit_val
        return q

    def limit(self, n):
        self._limit_val = n
        return self

    def _execute(self):
        # Run without limit first if ordering, then apply order_by and limit
        saved_limit = self._limit_val
        self._limit_val = None
        rows = super()._execute()
        self._limit_val = saved_limit
        if self._order_field:
            rows.sort(
                key=lambda snap: str((snap.to_dict() or {}).get(self._order_field) or ""),
                reverse=self._order_desc,
            )
        if self._limit_val is not None:
            rows = rows[: self._limit_val]
        return rows


class _ReceiptCollection(MockCollectionReference):
    def document(self, doc_id=None):
        if not doc_id:
            doc_id = "auto_doc"
        return _ReceiptDocRef(self.db, f"{self.path}/{doc_id.strip('/')}")

    def where(self, field, op, val):
        return _ReceiptQuery(self.db, self.path, [(field, op, val)])

    def select(self, fields):
        return _ReceiptQuery(self.db, self.path).select(fields)

    def order_by(self, field, direction=None):
        return _ReceiptQuery(self.db, self.path).order_by(field, direction=direction)

    def limit(self, n):
        return _ReceiptQuery(self.db, self.path).limit(n)

    def stream(self):
        return _ReceiptQuery(self.db, self.path).stream()


class _ReceiptDocRef:
    def __init__(self, db, doc_path):
        self.db = db
        self.path = doc_path.strip("/")
        self.id = self.path.split("/")[-1]

    def collection(self, sub_col):
        return _ReceiptCollection(self.db, f"{self.path}/{sub_col.strip('/')}")

    def get(self):
        from tests.test_v8_18_15e_regression import MockSnapshot
        return MockSnapshot(self.id, self.db.store.get(self.path))

    def delete(self):
        self.db.store.pop(self.path, None)


class _ReceiptFirestore(InMemoryFirestore):
    def collection(self, col_path):
        return _ReceiptCollection(self, col_path)

    def document(self, doc_path):
        return _ReceiptDocRef(self, doc_path)


class _TrackingBlob:
    def __init__(self, bucket_blobs: dict, name: str):
        self.bucket_blobs = bucket_blobs
        self.name = name

    def exists(self) -> bool:
        return self.name in self.bucket_blobs

    def delete(self) -> None:
        self.bucket_blobs.pop(self.name, None)


class _TrackingBucket:
    def __init__(self, bucket_blobs: dict):
        self.bucket_blobs = bucket_blobs

    def blob(self, name: str) -> _TrackingBlob:
        return _TrackingBlob(self.bucket_blobs, name)


class _TrackingGCSClient:
    def __init__(self, initial_blobs: list[str]):
        self.blobs = {name: True for name in initial_blobs}

    def bucket(self, _bucket_name: str) -> _TrackingBucket:
        return _TrackingBucket(self.blobs)


def _setup_client(fake_db, fake_gcs, user_id: str = "uid-collector-r3"):
    main.app.dependency_overrides[main.get_current_user] = lambda: {"uid": user_id}
    return (
        TestClient(main.app),
        patch.object(main, "db", fake_db),
        patch.object(main, "gcs_client", fake_gcs),
        patch.object(main, "IMPORT_BUCKET", "numista-uploads-studio-9101802118-8c9a8"),
    )


def test_b1_list_receipts_ignores_soft_committed_and_aborted_review_queue_docs():
    uid = "uid-collector-r3"
    fake_db = _ReceiptFirestore()
    fake_db.store[f"users/{uid}/receipts/rec_o2"] = {
        "original_filename": "invoice_fixture.pdf",
        "invoice_number": "USM25258130",
        "total_amount": 223.95,
        "linked_coin_ids": ["coin_o2"],
        "uploaded_at": "2026-11-28T23:24:39Z",
    }
    fake_db.store[f"users/{uid}/receipts/rec_o1"] = {
        "original_filename": "invoice_fixture.pdf",
        "invoice_number": "USM25343756",
        "total_amount": 214.00,
        "linked_coin_ids": ["coin_o1"],
        "uploaded_at": "2026-11-28T23:24:37Z",
    }
    # Active coin for o2 (Quantity 2), deleted from coins for o1 (only soft-committed review_queue remains)
    fake_db.store[f"users/{uid}/coins/coin_o2"] = {
        "Quantity": 2,
        "receipt_id": "rec_o2",
    }
    fake_db.store[f"users/{uid}/review_queue/coin_o2"] = {
        "Quantity": 2,
        "status": "committed",
        "receipt_id": "rec_o2",
    }
    fake_db.store[f"users/{uid}/review_queue/coin_o1"] = {
        "Quantity": 2,
        "status": "committed",
        "receipt_id": "rec_o1",
    }
    # Pending review item on a third receipt still counts cleanly
    fake_db.store[f"users/{uid}/receipts/rec_pending"] = {
        "original_filename": "pending.pdf",
        "total_amount": 50.00,
        "linked_coin_ids": ["rq_pending"],
        "uploaded_at": "2026-11-29T01:00:00Z",
    }
    fake_db.store[f"users/{uid}/review_queue/rq_pending"] = {
        "Quantity": 3,
        "status": "pending",
        "receipt_id": "rec_pending",
    }

    fake_gcs = _TrackingGCSClient([])
    client, p_db, p_gcs, p_bkt = _setup_client(fake_db, fake_gcs, uid)
    try:
        with p_db, p_gcs, p_bkt:
            resp = client.get(f"/api/receipts/{uid}")
        assert resp.status_code == 200
        by_id = {r["receipt_id"]: r for r in resp.json()["receipts"]}

        assert by_id["rec_o2"]["linked_coins_count"] == 1
        assert by_id["rec_o2"]["linked_units_count"] == 2

        # coin_o1 was deleted from coins -> soft-committed review_queue doc must NOT inflate count
        assert by_id["rec_o1"]["linked_coins_count"] == 0
        assert by_id["rec_o1"]["linked_units_count"] == 0
        assert by_id["rec_o1"]["linked_coin_ids"] == []

        assert by_id["rec_pending"]["linked_coins_count"] == 1
        assert by_id["rec_pending"]["linked_units_count"] == 3
    finally:
        main.app.dependency_overrides.clear()


def test_b2_delete_receipt_shared_gcs_path_purge_blob_and_owner_isolation():
    uid = "uid-collector-r3"
    blob_rel = f"{uid}/imports/sess_1795908248446_1hf3jp/raw/invoice_fixture.pdf"
    gcs_uri = f"gs://numista-uploads-studio-9101802118-8c9a8/{blob_rel}"

    fake_db = _ReceiptFirestore()
    fake_db.store[f"users/{uid}/receipts/rec_o1"] = {
        "original_filename": "invoice_fixture.pdf",
        "gcs_path": gcs_uri,
        "linked_coin_ids": ["coin_o1"],
    }
    fake_db.store[f"users/{uid}/receipts/rec_o2"] = {
        "original_filename": "invoice_fixture.pdf",
        "gcs_path": gcs_uri,
        "linked_coin_ids": ["coin_o2"],
    }
    # Soft-committed review_queue docs left behind after user deleted committed coins
    fake_db.store[f"users/{uid}/review_queue/coin_o1"] = {
        "status": "committed",
        "receipt_id": "rec_o1",
    }
    fake_db.store[f"users/{uid}/review_queue/coin_o2"] = {
        "status": "committed",
        "receipt_id": "rec_o2",
    }

    fake_gcs = _TrackingGCSClient([blob_rel])
    client, p_db, p_gcs, p_bkt = _setup_client(fake_db, fake_gcs, uid)
    try:
        with p_db, p_gcs, p_bkt:
            # 1. Deleting o1 while o2 shares the same gcs_path retains the GCS blob
            r1 = client.delete(f"/api/receipts/{uid}/rec_o1")
            assert r1.status_code == 200
            body1 = r1.json()
            assert body1["gcs_blob_deleted"] is False
            assert body1["retained_reason"] == "shared_with_other_receipt"
            assert blob_rel in fake_gcs.blobs

            # 2. Deleting o2 with zero active coins (only soft-committed review_queue remains) deletes the blob
            r2 = client.delete(f"/api/receipts/{uid}/rec_o2")
            assert r2.status_code == 200
            body2 = r2.json()
            assert body2["gcs_blob_deleted"] is True
            assert body2["retained_reason"] is None
            assert blob_rel not in fake_gcs.blobs

            # 3. With an active coin linked, purge_blob=False retains blob; purge_blob=True deletes it
            solo_blob = f"{uid}/imports/sess_solo/raw/solo.pdf"
            solo_uri = f"gs://numista-uploads-studio-9101802118-8c9a8/{solo_blob}"
            fake_gcs.blobs[solo_blob] = True
            fake_db.store[f"users/{uid}/coins/active_coin_1"] = {"receipt_id": "rec_solo_keep"}
            fake_db.store[f"users/{uid}/receipts/rec_solo_keep"] = {
                "gcs_path": solo_uri,
                "linked_coin_ids": ["active_coin_1"],
            }
            rk = client.delete(f"/api/receipts/{uid}/rec_solo_keep")
            assert rk.status_code == 200
            assert rk.json()["gcs_blob_deleted"] is False
            assert rk.json()["retained_reason"] == "linked_coins_exist"
            assert solo_blob in fake_gcs.blobs

            fake_db.store[f"users/{uid}/coins/active_coin_2"] = {"receipt_id": "rec_solo_purge"}
            fake_db.store[f"users/{uid}/receipts/rec_solo_purge"] = {
                "gcs_path": solo_uri,
                "linked_coin_ids": ["active_coin_2"],
            }
            rp = client.delete(f"/api/receipts/{uid}/rec_solo_purge?purge_blob=true")
            assert rp.status_code == 200
            assert rp.json()["gcs_blob_deleted"] is True
            assert solo_blob not in fake_gcs.blobs

            # 4. Cross-user blob path outside caller's folder is rejected with 403
            other_blob = "other-collector/imports/sess_x/raw/secret.pdf"
            fake_gcs.blobs[other_blob] = True
            fake_db.store[f"users/{uid}/receipts/rec_cross_user"] = {
                "gcs_path": f"gs://numista-uploads-studio-9101802118-8c9a8/{other_blob}",
                "linked_coin_ids": [],
            }
            r403 = client.delete(f"/api/receipts/{uid}/rec_cross_user?purge_blob=true")
            assert r403.status_code == 403
            assert other_blob in fake_gcs.blobs
    finally:
        main.app.dependency_overrides.clear()
