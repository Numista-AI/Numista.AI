"""CSV Start Import writes a coin, a banknote, and a medal without a NameError.

The medal row (Denomination Medal, Type Medal) used to raise
`name 'owner_key' is not defined` inside the real import worker and abort
the file with zero items. This drives that worker, including the collection
routing line, with in-memory Firestore and GCS only.
"""

import copy
import os
import sys
import uuid
from unittest.mock import patch

sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), "..")))

import main
from main import _execute_import_process_worker


# Spreadsheet coins are created on the review queue (the coin branch).
# Banknotes are created in currency (Currency tab).
# Medals are created in world_items (Non-Legal Tender tab).
COIN_COLLECTION = "review_queue"
CURRENCY_TAB = "currency"
NON_LEGAL_TENDER_TAB = "world_items"


class _Snapshot:
    def __init__(self, doc_id, data):
        self.id = doc_id
        self._data = copy.deepcopy(data) if data is not None else None
        self.reference = None

    @property
    def exists(self):
        return self._data is not None

    def to_dict(self):
        return copy.deepcopy(self._data) if self._data is not None else {}


class _Query:
    def __init__(self, db, col_path, filters=None):
        self.db = db
        self.col_path = col_path.strip("/")
        self.filters = list(filters or [])
        self._limit_val = None

    def where(self, field, op, val):
        return _Query(self.db, self.col_path, self.filters + [(field, op, val)])

    def limit(self, n):
        self._limit_val = n
        return self

    def _rows(self):
        prefix = self.col_path + "/"
        matching = []
        for path, data in list(self.db.store.items()):
            if not path.startswith(prefix) or "/" in path[len(prefix):]:
                continue
            doc_id = path[len(prefix):]
            ok = True
            for field, op, val in self.filters:
                doc_val = data.get(field)
                if op == "==" and str(doc_val).strip() != str(val).strip():
                    ok = False
                    break
            if ok:
                snap = _Snapshot(doc_id, data)
                snap.reference = _Doc(self.db, path)
                matching.append(snap)
        if self._limit_val is not None:
            matching = matching[: self._limit_val]
        return matching

    def get(self):
        return self._rows()

    def stream(self):
        return self._rows()


class _Doc:
    def __init__(self, db, doc_path):
        self.db = db
        self.path = doc_path.strip("/")
        self.id = self.path.split("/")[-1]

    def collection(self, name):
        return _Col(self.db, f"{self.path}/{name.strip('/')}")

    def get(self):
        return _Snapshot(self.id, self.db.store.get(self.path))

    def set(self, data, merge=False):
        payload = copy.deepcopy(data)
        if merge and self.path in self.db.store:
            self.db.store[self.path].update(payload)
        else:
            self.db.store[self.path] = payload

    def update(self, data):
        self.db.store.setdefault(self.path, {})
        self.db.store[self.path].update(copy.deepcopy(data))


class _Col:
    def __init__(self, db, col_path):
        self.db = db
        self.path = col_path.strip("/")

    def document(self, doc_id=None):
        if not doc_id:
            doc_id = str(uuid.uuid4())
        return _Doc(self.db, f"{self.path}/{doc_id.strip('/')}")

    def where(self, field, op, val):
        return _Query(self.db, self.path, [(field, op, val)])

    def limit(self, n):
        return _Query(self.db, self.path).limit(n)

    def stream(self):
        return _Query(self.db, self.path).stream()


class _Batch:
    def __init__(self, db):
        self.db = db
        self.ops = []

    def set(self, doc_ref, data, merge=False):
        self.ops.append((doc_ref, copy.deepcopy(data), merge))

    def commit(self):
        for doc_ref, data, merge in self.ops:
            doc_ref.set(data, merge=merge)
        self.ops = []


class _DB:
    def __init__(self):
        self.store = {}

    def collection(self, path):
        return _Col(self, path)

    def document(self, path):
        return _Doc(self, path)

    def batch(self):
        return _Batch(self)


class _Blob:
    def __init__(self, payload: bytes):
        self.payload = payload

    def download_as_bytes(self):
        return self.payload


class _Bucket:
    def __init__(self, blobs):
        self.blobs = blobs

    def blob(self, path):
        if path not in self.blobs:
            raise FileNotFoundError(path)
        return _Blob(self.blobs[path])


class _GCS:
    def __init__(self, blobs):
        self.blobs = blobs

    def bucket(self, name):
        return _Bucket(self.blobs)


def _items(store, user_email, collection):
    prefix = f"users/{user_email}/{collection}/"
    return {
        path[len(prefix):]: data
        for path, data in store.items()
        if path.startswith(prefix) and "/" not in path[len(prefix):]
    }


def test_three_row_csv_import_keeps_medal_note_and_dollar():
    user_email = "collector@example.com"
    session_id = "sess_medal_csv"
    filename = "collection_import.csv"
    csv_text = "\n".join([
        "Type,Year,Denomination,Program/Series,Notes",
        "coin,1921,$100,Morgan Dollar,stored with the morgan",
        "banknote,1935,$1,Silver Certificate,stored with the certificate",
        "Medal,1893,Medal,Columbian Exposition,stored with the medal",
        "",
    ])
    blob_path = f"{user_email}/imports/{session_id}/raw/{filename}"
    db = _DB()
    db.document(f"users/{user_email}/import_sessions/{session_id}").set({
        "id": session_id,
        "status": "processing",
        "per_file": [{"name": filename, "status": "pending", "type": "spreadsheet"}],
    })
    gcs = _GCS({blob_path: csv_text.encode("utf-8")})

    with patch.object(main, "db", db), patch.object(main, "gcs_client", gcs):
        _execute_import_process_worker(user_email, session_id, mask_pii=False)

    session = db.document(f"users/{user_email}/import_sessions/{session_id}").get().to_dict()
    per_file = session["per_file"][0]
    assert session["status"] == "done"
    assert per_file["status"] == "done"
    assert "error" not in per_file
    assert session["summary"]["coins_identified"] == 3

    coins = _items(db.store, user_email, COIN_COLLECTION)
    currency = _items(db.store, user_email, CURRENCY_TAB)
    other = _items(db.store, user_email, NON_LEGAL_TENDER_TAB)
    assert len(coins) == 1
    assert len(currency) == 1
    assert len(other) == 1
    assert len(coins) + len(currency) + len(other) == 3

    coin = next(iter(coins.values()))
    banknote = next(iter(currency.values()))
    medal = next(iter(other.values()))

    assert coin["item_type"] == "coin"
    assert coin["Denomination"] == "$100"
    assert "$" in coin["Denomination"]
    assert coin["Personal Notes"] == "stored with the morgan"
    assert coin["Personal Notes I"] == "stored with the morgan"

    assert banknote["item_type"] == "paper_currency"
    assert banknote["Denomination"] == "$1"
    assert "$" in banknote["Denomination"]
    assert banknote["Personal Notes"] == "stored with the certificate"

    assert medal["item_type"] == "medal"
    assert medal["Denomination"] == "Medal"
    assert medal["Personal Notes"] == "stored with the medal"
    assert medal["Personal Notes I"] == "stored with the medal"

    # Nothing landed under a different owner, and the medal is not on Coins or Currency.
    owner_paths = [path for path in db.store if path.startswith("users/") and "/import_sessions/" not in path]
    assert owner_paths
    assert all(path.startswith(f"users/{user_email}/") for path in owner_paths)
    assert not any("/coins/" in path for path in owner_paths)
