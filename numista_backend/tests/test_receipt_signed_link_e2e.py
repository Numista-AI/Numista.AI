"""
End-to-end and security tests for signed receipt viewing links (T-VR-01..T-VR-03 & T-VR-02(h)).

Critically asserts `app.dependency_overrides == {}` so requests pass through the
real `default_deny_auth_middleware` without test bypass.
"""

import base64
import os
import sys
import time
from types import SimpleNamespace
from unittest.mock import MagicMock

from fastapi.testclient import TestClient

sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), "..")))

import main
from firebase_admin import auth as fb_auth
from services import receipt_link_service

client = TestClient(main.app)


class _FakeSnap:
    def __init__(self, doc_id, data):
        self.id = doc_id
        self._data = data
        self.exists = data is not None

    def to_dict(self):
        return dict(self._data) if self._data is not None else None


class _FakeTicketDocRef:
    def __init__(self, store, doc_id):
        self._store = store
        self._doc_id = doc_id

    def set(self, data):
        self._store[self._doc_id] = dict(data)

    def get(self):
        return _FakeSnap(self._doc_id, self._store.get(self._doc_id))


class _FakeSubCollection:
    def __init__(self, docs_map):
        self._docs_map = docs_map

    def document(self, doc_id):
        ref = MagicMock()
        ref.get.return_value = _FakeSnap(doc_id, self._docs_map.get(doc_id))
        return ref

    def where(self, *args, **kwargs):
        q = MagicMock()
        q.limit.return_value.stream.return_value = []
        return q


class _FakeUserDoc:
    def __init__(self, receipts_map):
        self._receipts_map = receipts_map

    def collection(self, name):
        if name == "receipts":
            return _FakeSubCollection(self._receipts_map)
        return _FakeSubCollection({})


class _FakeFirestoreDB:
    def __init__(self, receipts_by_user):
        self.tickets = {}
        self._receipts_by_user = receipts_by_user

    def collection(self, name):
        if name == "receipt_view_tickets":
            c = MagicMock()
            c.document.side_effect = lambda doc_id: _FakeTicketDocRef(self.tickets, doc_id)
            return c
        if name == "users":
            c = MagicMock()
            c.document.side_effect = lambda email: _FakeUserDoc(self._receipts_by_user.get(email, {}))
            return c
        return MagicMock()


def _install_fakes(monkeypatch, *, caller_email="buyer+vip@example.com", caller_uid="uid_buyer_1", blob_map=None, receipts_by_user=None):
    assert main.app.dependency_overrides == {}, "Middleware bypass active!"
    monkeypatch.delenv("ALLOW_UNAUTHENTICATED", raising=False)
    monkeypatch.setenv("RECEIPT_LINK_SECRET", "unit-test-signing-secret-at-least-32-chars")
    monkeypatch.delenv("K_SERVICE", raising=False)
    monkeypatch.delenv("ENVIRONMENT", raising=False)

    def fake_verify_id_token(tok, *args, **kwargs):
        if tok == "valid-firebase-id-token-xyz":
            return {"email": caller_email, "uid": caller_uid}
        raise ValueError("Invalid token")

    monkeypatch.setattr(fb_auth, "verify_id_token", fake_verify_id_token)

    default_receipts = receipts_by_user or {
        "buyer+vip@example.com": {
            "rec_pdf": {
                "original_filename": "auction_invoice.pdf",
                "gcs_path": "receipts/buyer+vip@example.com/rec_pdf/original.pdf",
            },
            "rec_jpg": {
                "original_filename": "dealer_slip.jpg",
                "gcs_path": "receipts/buyer+vip@example.com/rec_jpg/original.jpg",
            },
            "rec_stolen": {
                "original_filename": "foreign.pdf",
                "gcs_path": "receipts/other@example.com/rec_stolen/original.pdf",
            },
        }
    }
    fake_db = _FakeFirestoreDB(default_receipts)
    monkeypatch.setattr(main, "db", fake_db)

    default_blobs = blob_map or {
        "receipts/buyer+vip@example.com/rec_pdf/original.pdf": (
            b"%PDF-1.4\n1 0 obj\n<<>>\nendobj\ntrailer\n<<>>\n%%EOF",
            "application/pdf",
        ),
        "receipts/buyer+vip@example.com/rec_jpg/original.jpg": (
            b"\xff\xd8\xff\xe0\x00\x10JFIF\x00\x01\x01\x01\x00\x60\x00\x60\x00\x00",
            "image/jpeg",
        ),
    }

    class _FakeBlob:
        def __init__(self, name):
            self.name = name
            entry = default_blobs.get(name)
            self.content_type = entry[1] if entry else None
            self._data = entry[0] if entry else None

        def download_as_bytes(self):
            if self._data is None:
                raise FileNotFoundError(self.name)
            return self._data

    mock_bucket = MagicMock()
    mock_bucket.blob.side_effect = lambda name: _FakeBlob(name)
    mock_gcs = MagicMock()
    mock_gcs.bucket.return_value = mock_bucket
    monkeypatch.setattr(main, "gcs_client", mock_gcs)
    monkeypatch.setattr(main, "IMPORT_BUCKET", "test-import-bucket")
    return fake_db


def test_t_vr_01_headerless_signed_pdf_and_jpg_end_to_end(monkeypatch):
    """T-VR-01: /view_url (Bearer) -> headerless GET /api/receipts/signed/{ticket} succeeds through real middleware."""
    fake_db = _install_fakes(monkeypatch)
    assert main.app.dependency_overrides == {}

    for receipt_id, expected_mime, expected_bytes in [
        ("rec_pdf", "application/pdf", b"%PDF-1.4\n1 0 obj\n<<>>\nendobj\ntrailer\n<<>>\n%%EOF"),
        ("rec_jpg", "image/jpeg", b"\xff\xd8\xff\xe0\x00\x10JFIF\x00\x01\x01\x01\x00\x60\x00\x60\x00\x00"),
    ]:
        r_issue = client.get(
            f"/api/receipts/buyer%2Bvip@example.com/{receipt_id}/view_url",
            headers={"Authorization": "Bearer valid-firebase-id-token-xyz"},
        )
        assert r_issue.status_code == 200
        body = r_issue.json()
        assert body["expires_seconds"] == 300
        signed_url = body["signed_url"]
        assert "/api/receipts/signed/" in signed_url

        path_only = "/api/receipts/signed/" + signed_url.split("/api/receipts/signed/", 1)[1]
        # Completely headerless GET (no Authorization header) exercises real default_deny_auth_middleware!
        r_stream = client.get(path_only)
        assert r_stream.status_code == 200
        assert r_stream.content == expected_bytes
        assert r_stream.headers["content-type"] == expected_mime
        assert r_stream.headers["content-disposition"].startswith("inline;")
        assert r_stream.headers["cache-control"] == "private, no-store"
        assert r_stream.headers["x-content-type-options"] == "nosniff"
        assert r_stream.headers["referrer-policy"] == "no-referrer"
        assert r_stream.headers["content-security-policy"] == "sandbox"

        # Range/reload re-fetch within TTL also succeeds
        r_reload = client.get(path_only)
        assert r_reload.status_code == 200

    assert len(fake_db.tickets) == 2


def test_t_vr_02_tamper_expiry_missing_cross_user_and_fail_closed(monkeypatch):
    """T-VR-02(a)-(h): Tampered, expired, deleted, cross-user, legacy ?token=, and missing prod secret."""
    fake_db = _install_fakes(monkeypatch)
    assert main.app.dependency_overrides == {}

    r_issue = client.get(
        "/api/receipts/buyer+vip@example.com/rec_pdf/view_url",
        headers={"Authorization": "Bearer valid-firebase-id-token-xyz"},
    )
    assert r_issue.status_code == 200
    ticket = r_issue.json()["signed_url"].split("/api/receipts/signed/", 1)[1]
    ticket_id, exp_str, sig = ticket.split(".", 2)

    # (a) Tampered HMAC signature -> 401
    bad_sig = ("0" if sig[0] != "0" else "1") + sig[1:]
    assert client.get(f"/api/receipts/signed/{ticket_id}.{exp_str}.{bad_sig}").status_code == 401

    # (b) Tampered ticket_id or exp_unix -> 401
    bad_tid = ("A" if ticket_id[0] != "A" else "B") + ticket_id[1:]
    assert client.get(f"/api/receipts/signed/{bad_tid}.{exp_str}.{sig}").status_code == 401
    assert client.get(f"/api/receipts/signed/{ticket_id}.{int(exp_str) + 1}.{sig}").status_code == 401

    # (c) Expired exp_unix -> 401
    past_tid, past_exp, past_ticket = receipt_link_service.create_receipt_ticket(now_ts=int(time.time()) - 400)
    fake_db.tickets[past_tid] = {
        "ticket_id": past_tid,
        "owner_email": "buyer+vip@example.com",
        "receipt_id": "rec_pdf",
        "exp_unix": past_exp,
    }
    assert client.get(f"/api/receipts/signed/{past_ticket}").status_code == 401

    # (d1) Stored exp_unix mismatch against ticket exp_unix -> 401 (GEM Note 2)
    fake_db.tickets[ticket_id]["exp_unix"] = int(exp_str) + 10
    assert client.get(f"/api/receipts/signed/{ticket}").status_code == 401

    # (d2) Deleted Firestore ticket -> 401
    fake_db.tickets.pop(ticket_id, None)
    assert client.get(f"/api/receipts/signed/{ticket}").status_code == 401

    # (e) Blob outside owner folder -> 403
    r_stolen_issue = client.get(
        "/api/receipts/buyer+vip@example.com/rec_stolen/view_url",
        headers={"Authorization": "Bearer valid-firebase-id-token-xyz"},
    )
    assert r_stolen_issue.status_code == 200
    stolen_ticket = r_stolen_issue.json()["signed_url"].split("/api/receipts/signed/", 1)[1]
    assert client.get(f"/api/receipts/signed/{stolen_ticket}").status_code == 403

    # (f) Legacy /stream?token=... completely headerless -> 401 (middleware blocks ?token=)
    r_legacy = client.get("/api/receipts/buyer+vip@example.com/rec_pdf/stream?token=valid-firebase-id-token-xyz")
    assert r_legacy.status_code == 401

    # (h) GEM Note 2: cross-user /view_url returns 403 AND issues ZERO ticket doc
    tickets_before = dict(fake_db.tickets)
    r_cross = client.get(
        "/api/receipts/victim@example.com/rec_1/view_url",
        headers={"Authorization": "Bearer valid-firebase-id-token-xyz"},
    )
    assert r_cross.status_code == 403
    assert fake_db.tickets == tickets_before

    # (g) Prod mode (K_SERVICE set) with missing / short RECEIPT_LINK_SECRET -> 503
    monkeypatch.setenv("K_SERVICE", "numista-backend")
    monkeypatch.delenv("RECEIPT_LINK_SECRET", raising=False)
    r_503_issue = client.get(
        "/api/receipts/buyer+vip@example.com/rec_pdf/view_url",
        headers={"Authorization": "Bearer valid-firebase-id-token-xyz"},
    )
    assert r_503_issue.status_code == 503

    monkeypatch.setenv("RECEIPT_LINK_SECRET", "too-short")
    r_503_verify = client.get(f"/api/receipts/signed/{ticket}")
    assert r_503_verify.status_code == 503


def test_t_vr_03_signed_url_has_zero_token_and_zero_email(monkeypatch):
    """T-VR-03: Returned signed_url contains ZERO token=, ZERO ID token, ZERO email encodings, TTL=300."""
    _install_fakes(monkeypatch)
    assert main.app.dependency_overrides == {}

    email = "buyer+vip@example.com"
    id_token = "valid-firebase-id-token-xyz"
    r = client.get(
        f"/api/receipts/{email}/rec_pdf/view_url",
        headers={"Authorization": f"Bearer {id_token}"},
    )
    assert r.status_code == 200
    data = r.json()
    assert data["expires_seconds"] == 300
    signed_url = data["signed_url"]

    email_b64 = base64.urlsafe_b64encode(email.encode("utf-8")).decode("ascii").rstrip("=")
    for forbidden in [
        "token=",
        id_token,
        email,
        "buyer+vip",
        "buyer%2Bvip",
        "%40",
        "example.com",
    ]:
        assert forbidden.lower() not in signed_url.lower(), f"Leak found in signed_url: {forbidden}"
    assert email_b64 not in signed_url
