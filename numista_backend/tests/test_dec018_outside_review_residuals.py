"""DEC-018 v1.1 regression & real signed-in Firestore Emulator integration tests."""

import ast
import builtins
import io
import os
import sys
from pathlib import Path
from unittest.mock import MagicMock, patch

from fastapi.testclient import TestClient
from google.auth.credentials import AnonymousCredentials
from google.cloud.firestore_v1.client import Client as RealFirestoreClient
from PIL import Image

REPO_ROOT = Path(__file__).resolve().parents[2]
BACKEND_DIR = REPO_ROOT / "numista_backend"
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))

import main  # noqa: E402
import pytest  # noqa: E402
import tier_gatekeeper  # noqa: E402


@pytest.fixture(autouse=True)
def _stub_auth_user_record():
    """Keep check_and_enforce_coin_limit, load_entitlement_profile, and auth_beta_facts unmocked,
    while stubbing only firebase_auth.get_user (as in test_server_beta_allowance.py) so tests
    running against Firestore Emulator don't call live Identity Toolkit."""
    tier_gatekeeper._auth_facts_by_uid.cache_clear()
    fake_rec = MagicMock(name="UserRecord")
    fake_rec.user_metadata.creation_timestamp = 1797310800001
    fake_rec.provider_data = [MagicMock()]
    with patch.object(tier_gatekeeper.firebase_auth, "get_user", return_value=fake_rec):
        yield
    tier_gatekeeper._auth_facts_by_uid.cache_clear()


def _make_jpeg_bytes(color=(180, 140, 80)) -> bytes:
    buf = io.BytesIO()
    Image.new("RGB", (64, 64), color=color).save(buf, format="JPEG", quality=85)
    return buf.getvalue()


def _make_png_bytes(color=(60, 120, 200)) -> bytes:
    buf = io.BytesIO()
    Image.new("RGB", (32, 32), color=color).save(buf, format="PNG")
    return buf.getvalue()


def _make_webp_bytes(color=(90, 180, 90)) -> bytes:
    buf = io.BytesIO()
    Image.new("RGB", (32, 32), color=color).save(buf, format="WEBP")
    return buf.getvalue()


def _require_firestore_emulator_client() -> RealFirestoreClient:
    """Bypass conftest MagicMock and connect directly to Firestore Emulator (fail hard if unset)."""
    emu_host = os.environ.get("FIRESTORE_EMULATOR_HOST", "").strip()
    assert emu_host, (
        "FIRESTORE_EMULATOR_HOST must be set (run under firebase emulators:exec --only firestore)"
    )
    client = RealFirestoreClient(
        project="studio-9101802118-8c9a8",
        credentials=AnonymousCredentials(),
    )
    assert not isinstance(client, MagicMock), "Firestore emulator client must not be mocked"
    return client


def test_r7_real_signed_in_photo_id_save_against_firestore_emulator(monkeypatch):
    """Real signed-in POST /api/photo_id/save with unmocked coin limit & normalizer against Firestore Emulator."""
    emu_db = _require_firestore_emulator_client()
    monkeypatch.setattr(main, "db", emu_db)
    monkeypatch.setattr(tier_gatekeeper, "db", emu_db)

    test_email = "dec018-save@numista.ai"
    test_uid = "uid-dec018-save-test"

    # Seed user doc with free tier well under limit in Firestore Emulator
    user_ref = emu_db.collection("users").document(test_email)
    user_ref.set({"email": test_email, "tier": "free", "uid": test_uid})

    async def _authed_user():
        return {"uid": test_uid, "email": test_email, "name": "Collector"}

    main.app.dependency_overrides[main.get_current_user] = _authed_user
    created_doc_id = None
    try:
        obv_bytes = _make_jpeg_bytes((200, 170, 90))
        rev_bytes = _make_jpeg_bytes((150, 150, 160))

        # Keep tier_gatekeeper.check_and_enforce_coin_limit and normalize_coin_fields UNMOCKED;
        # mock only external GCS network upload.
        with patch.object(main, "_upload_to_gcs", return_value="gs://emu-bucket/test_coin.jpg"):
            client = TestClient(main.app)
            resp = client.post(
                "/api/photo_id/save",
                data={
                    "user_email": test_email,
                    "override_year": "2026",
                    "override_denom": "Silver Eagle",
                    "override_notes": "FT-TEST",
                },
                files={
                    "image_a": ("obv.jpg", obv_bytes, "image/jpeg"),
                    "image_b": ("rev.jpg", rev_bytes, "image/jpeg"),
                },
            )

        assert resp.status_code == 200, f"Expected 200, got {resp.status_code}: {resp.text}"
        body = resp.json()
        assert body["saved"] is True
        created_doc_id = body["doc_id"]

        snap = user_ref.collection("coins").document(created_doc_id).get()
        assert snap.exists, "Persisted coin document missing from Firestore Emulator"
        saved = snap.to_dict()
        assert saved["save_path"] == "photo_id_fast_save"
        assert saved["Personal Notes"] == "FT-TEST"
        assert saved["Year"] == "2026"
        assert len(saved["image_url_obverse"]) < 80_000
        assert len(saved["image_url_reverse"]) < 80_000
    finally:
        main.app.dependency_overrides.pop(main.get_current_user, None)
        if created_doc_id:
            user_ref.collection("coins").document(created_doc_id).delete()
        user_ref.delete()


def test_r7_identify_coin_photo_save_reaches_coin_limit_without_name_error(monkeypatch):
    """Verify legacy identify_coin_photo save_to_collection=True path calls check_and_enforce_coin_limit cleanly."""
    emu_db = _require_firestore_emulator_client()
    monkeypatch.setattr(main, "db", emu_db)
    monkeypatch.setattr(tier_gatekeeper, "db", emu_db)

    test_email = "dec018-identify@numista.ai"
    test_uid = "uid-dec018-identify-test"
    emu_db.collection("users").document(test_email).set({"email": test_email, "tier": "free", "uid": test_uid})

    async def _authed_user():
        return {"uid": test_uid, "email": test_email}

    async def _fake_identify(_contents, _model=None):
        return {
            "coin_found": True,
            "year": "2025",
            "denomination": "Dollar",
            "program_series": "American Silver Eagle",
            "mint_mark": "W",
            "grade": "MS69",
            "metal_content": "Silver",
            "ai_estimated_value": "$40.00",
            "numismatic_report": "Test report.",
            "confidence": "HIGH",
            "obverse_image": "A",
            "confirmed": True,
        }

    main.app.dependency_overrides[main.get_current_user] = _authed_user
    doc_id = None
    try:
        obv = _make_jpeg_bytes()
        with patch.object(main, "call_gemini_identify", side_effect=_fake_identify), patch.object(
            main, "_upload_to_gcs", return_value="gs://emu-bucket/id_obv.jpg"
        ), patch.object(main, "_extract_cert_with_budget", return_value={}):
            client = TestClient(main.app)
            resp = client.post(
                "/api/identify_coin_photo",
                data={"user_email": test_email, "save_to_collection": "true"},
                files={"image_a": ("obv.jpg", obv, "image/jpeg")},
            )
        assert resp.status_code == 200, f"Unexpected status {resp.status_code}: {resp.text}"
        body = resp.json()
        assert body.get("saved") is True
        doc_id = body.get("coin_id")
        assert doc_id
        snap = emu_db.collection("users").document(test_email).collection("coins").document(doc_id).get()
        assert snap.exists, "identify_coin_photo saved doc missing from Firestore Emulator"
    finally:
        main.app.dependency_overrides.pop(main.get_current_user, None)
        if doc_id:
            emu_db.collection("users").document(test_email).collection("coins").document(doc_id).delete()
        emu_db.collection("users").document(test_email).delete()


def _find_undefined_route_globals(py_path: Path):
    src = py_path.read_text(encoding="utf-8-sig")
    tree = ast.parse(src, filename=str(py_path))
    mod_names = set(dir(builtins)) | {"__file__", "__name__", "__doc__", "__package__"}
    for stmt in tree.body:
        for node in ast.walk(stmt):
            if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)):
                if stmt is node or isinstance(stmt, (ast.If, ast.Try, ast.With)):
                    mod_names.add(node.name)
            elif isinstance(node, ast.Import):
                for alias in node.names:
                    mod_names.add((alias.asname or alias.name).split(".")[0])
            elif isinstance(node, ast.ImportFrom):
                for alias in node.names:
                    if alias.name != "*":
                        mod_names.add(alias.asname or alias.name)
            elif isinstance(node, ast.Name) and isinstance(node.ctx, ast.Store):
                mod_names.add(node.id)
            elif isinstance(node, ast.ExceptHandler) and node.name:
                mod_names.add(node.name)
            elif isinstance(node, ast.Global):
                mod_names.update(node.names)

    def walk_scope(node, env):
        locs = set()
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef, ast.Lambda)):
            for arg in node.args.posonlyargs + node.args.args + node.args.kwonlyargs:
                locs.add(arg.arg)
            if node.args.vararg:
                locs.add(node.args.vararg.arg)
            if node.args.kwarg:
                locs.add(node.args.kwarg.arg)
        elif isinstance(node, (ast.ListComp, ast.SetComp, ast.DictComp, ast.GeneratorExp)):
            for gen in node.generators:
                for target in ast.walk(gen.target):
                    if isinstance(target, ast.Name):
                        locs.add(target.id)

        def bind(obj):
            if isinstance(obj, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)) and obj is not node:
                locs.add(obj.name)
                return
            if isinstance(obj, (ast.Lambda, ast.ListComp, ast.SetComp, ast.DictComp, ast.GeneratorExp)) and obj is not node:
                return
            if isinstance(obj, ast.Import):
                for alias in obj.names:
                    locs.add((alias.asname or alias.name).split(".")[0])
            elif isinstance(obj, ast.ImportFrom):
                for alias in obj.names:
                    if alias.name != "*":
                        locs.add(alias.asname or alias.name)
            elif isinstance(obj, ast.Name) and isinstance(obj.ctx, ast.Store):
                locs.add(obj.id)
            elif isinstance(obj, ast.ExceptHandler) and obj.name:
                locs.add(obj.name)
            for child in ast.iter_child_nodes(obj):
                bind(child)

        if not isinstance(node, (ast.Lambda, ast.ListComp, ast.SetComp, ast.DictComp, ast.GeneratorExp)):
            for child in ast.iter_child_nodes(node):
                bind(child)

        new_env = env | locs
        issues = []

        def scan(obj):
            if isinstance(
                obj,
                (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef, ast.Lambda, ast.ListComp, ast.SetComp, ast.DictComp, ast.GeneratorExp),
            ) and obj is not node:
                if isinstance(obj, (ast.FunctionDef, ast.AsyncFunctionDef)):
                    for dec in obj.decorator_list:
                        scan(dec)
                    for d in obj.args.defaults + [x for x in obj.args.kw_defaults if x]:
                        scan(d)
                issues.extend(walk_scope(obj, new_env))
                return
            if isinstance(obj, ast.Name) and isinstance(obj.ctx, ast.Load):
                if obj.id not in new_env:
                    issues.append((obj.lineno, obj.id))
            for child in ast.iter_child_nodes(obj):
                scan(child)

        scan(node)
        return issues

    findings = []
    for stmt in tree.body:
        if isinstance(stmt, (ast.FunctionDef, ast.AsyncFunctionDef)) and any(
            "app." in ast.unparse(d) or "router." in ast.unparse(d) for d in stmt.decorator_list
        ):
            for ln, sym in walk_scope(stmt, mod_names):
                findings.append((py_path.name, stmt.name, ln, sym))
    return findings


def test_r7_ast_no_undefined_globals_across_backend_routes():
    """Gemini Must-Fix #1: fail on any undefined global in main.py or routes/*.py handlers."""
    # Pre-existing DEC-008 AI-3 finding in unrelated import_routes.py:333,335 (logged out of DEC-018 scope).
    preexisting_allowlist = {("import_routes.py", "commit_batch", "owner")}

    all_findings = []
    for py_file in [BACKEND_DIR / "main.py"] + sorted((BACKEND_DIR / "routes").glob("*.py")):
        for fname, handler, lineno, sym in _find_undefined_route_globals(py_file):
            if (fname, handler, sym) not in preexisting_allowlist:
                all_findings.append((fname, handler, lineno, sym))

    assert not all_findings, f"Undefined globals found in backend route handlers: {all_findings}"


def test_r1_welcome_email_strictly_authed_and_idempotent(monkeypatch):
    """DEC-018 R1 + Gemini Must-Fix #3: recipient comes strictly from _user['email'], merge=True, idempotent."""
    emu_db = _require_firestore_emulator_client()
    monkeypatch.setattr(main, "db", emu_db)

    authed_email = "dec018-welcome@numista.ai"
    user_ref = emu_db.collection("users").document(authed_email)
    user_ref.set({"tier": "free", "custom_flag": True})

    async def _authed_user():
        return {"uid": "uid-welcome", "email": authed_email, "name": "Collector"}

    main.app.dependency_overrides[main.get_current_user] = _authed_user
    sent_calls = []
    try:
        def _fake_send(recipient_email: str, display_name: str = "Collector"):
            sent_calls.append((recipient_email, display_name))
            return {"status": "sent", "provider": "mock"}

        with patch.object(main, "send_welcome_email", side_effect=_fake_send):
            client = TestClient(main.app)
            # Even if client passes another email in JSON body, server MUST ignore it and send only to _user["email"]
            r1 = client.post("/api/auth/welcome-email", json={"email": "spoofed@evil.com"})
            r2 = client.post("/api/auth/welcome-email", json={"email": "spoofed@evil.com"})

        assert r1.status_code == 200
        assert r1.json()["sent"] is True
        assert r2.status_code == 200
        assert r2.json()["status"] == "already_sent"
        assert r2.json()["sent"] is False
        assert len(sent_calls) == 1
        assert sent_calls[0][0] == authed_email

        persisted = user_ref.get().to_dict()
        assert persisted.get("custom_flag") is True  # merge=True preserved existing fields
        assert persisted.get("welcome_email_sent_at") is not None
    finally:
        main.app.dependency_overrides.pop(main.get_current_user, None)
        user_ref.delete()


def test_r5_mime_sniffer_and_corrupt_payload_rejection(monkeypatch):
    """DEC-018 R5 + Gemini Must-Fix #4: sniff application/octet-stream + mif1/msf1; reject corrupt payloads."""
    assert main._normalize_image_mime(_make_jpeg_bytes(), "application/octet-stream") == "image/jpeg"
    assert main._normalize_image_mime(_make_png_bytes(), "application/octet-stream") == "image/png"
    assert main._normalize_image_mime(_make_webp_bytes(), "application/octet-stream") == "image/webp"
    assert main._normalize_image_mime(b"\x00\x00\x00\x18ftypmif1\x00\x00\x00\x00", "application/octet-stream") == "image/heic"
    assert main._normalize_image_mime(b"\x00\x00\x00\x18ftypmsf1\x00\x00\x00\x00", "application/octet-stream") == "image/heic"

    emu_db = _require_firestore_emulator_client()
    monkeypatch.setattr(main, "db", emu_db)
    monkeypatch.setattr(tier_gatekeeper, "db", emu_db)
    test_email = "dec018-corrupt@numista.ai"
    emu_db.collection("users").document(test_email).set({"email": test_email, "tier": "free", "uid": "uid-corrupt"})

    async def _authed_user():
        return {"uid": "uid-corrupt", "email": test_email}

    main.app.dependency_overrides[main.get_current_user] = _authed_user
    try:
        client = TestClient(main.app)
        resp_save = client.post(
            "/api/photo_id/save",
            data={"user_email": test_email},
            files={"image_a": ("bad.bin", b"NOT_AN_IMAGE_PAYLOAD", "application/octet-stream")},
        )
        assert resp_save.status_code in (400, 422), f"Expected 400/422, got {resp_save.status_code}"

        resp_id = client.post(
            "/api/identify_coin_photo",
            data={"user_email": test_email},
            files={"image_a": ("bad.bin", b"NOT_AN_IMAGE_PAYLOAD", "application/octet-stream")},
        )
        assert resp_id.status_code in (400, 422), f"Expected 400/422, got {resp_id.status_code}"
    finally:
        main.app.dependency_overrides.pop(main.get_current_user, None)
        emu_db.collection("users").document(test_email).delete()
