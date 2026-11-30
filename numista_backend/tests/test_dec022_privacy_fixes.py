"""DEC-022 v1.1 backend privacy & security regression tests (Items 1, 2, 3, 6 + dry-run audits)."""

import hashlib
import io
import os
import sys
from pathlib import Path
from unittest.mock import MagicMock, patch

from fastapi.testclient import TestClient
from PIL import Image, PngImagePlugin
from PIL.TiffImagePlugin import IFDRational

REPO_ROOT = Path(__file__).resolve().parents[2]
BACKEND_DIR = REPO_ROOT / "numista_backend"
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))

import _scripts.promote_user_photos as promote_user_photos  # noqa: E402
import main  # noqa: E402
import scripts.audit_and_strip_existing_photos as photo_audit  # noqa: E402
import scripts.audit_family_and_estate_owners as owner_audit  # noqa: E402
import scripts.migrate_public_wishlists_privacy as wishlist_audit  # noqa: E402
from services.image_sanitizer import (  # noqa: E402
    MAX_IMAGE_UPLOAD_BYTES,
    inspect_image_metadata,
    strip_image_metadata,
)


def _make_jpeg_with_gps_and_orientation() -> bytes:
    """Create a 40x20 JPEG with GPS IFD 0x8825, Make, Model, Software, and Orientation=6."""
    img = Image.new("RGB", (40, 20), color=(210, 170, 70))
    exif = Image.Exif()
    exif[0x010F] = "Apple"  # Make
    exif[0x0110] = "iPhone 16 Pro"  # Model
    exif[0x0131] = "18.2"  # Software
    exif[0x0112] = 6  # Orientation: Rotate 90 CW -> transposed size should be 20x40
    exif[0x8825] = {
        1: "N",
        2: (IFDRational(40, 1), IFDRational(42, 1), IFDRational(46, 1)),
        3: "W",
        4: (IFDRational(74, 1), IFDRational(0, 1), IFDRational(21, 1)),
    }
    buf = io.BytesIO()
    img.save(buf, format="JPEG", quality=92, exif=exif.tobytes())
    return buf.getvalue()


def _make_png_with_text_chunk() -> bytes:
    img = Image.new("RGBA", (32, 32), color=(40, 120, 220, 255))
    info = PngImagePlugin.PngInfo()
    info.add_text("XML:com.adobe.xmp", "<x:xmpmeta>GPS 40.7128 -74.0060</x:xmpmeta>")
    info.add_text("Software", "SecretCameraApp")
    buf = io.BytesIO()
    img.save(buf, format="PNG", pnginfo=info)
    return buf.getvalue()


def test_item1_strip_image_metadata_removes_gps_exif_xmp_and_preserves_orientation():
    raw_jpg = _make_jpeg_with_gps_and_orientation()
    before = inspect_image_metadata(raw_jpg)
    assert before["has_exif"] is True
    assert before["has_gps"] is True

    clean_jpg, mime = strip_image_metadata(raw_jpg, "image/jpeg")
    assert mime == "image/jpeg"
    after = inspect_image_metadata(clean_jpg)
    assert after["has_exif"] is False
    assert after["has_gps"] is False
    assert after["has_sensitive_metadata"] is False
    with Image.open(io.BytesIO(clean_jpg)) as im:
        # Orientation=6 rotated 40x20 -> 20x40
        assert im.size == (20, 40)

    raw_png = _make_png_with_text_chunk()
    clean_png, png_mime = strip_image_metadata(raw_png, "image/png")
    assert png_mime == "image/png"
    after_png = inspect_image_metadata(clean_png)
    assert after_png["has_sensitive_metadata"] is False
    assert "XML:com.adobe.xmp" not in after_png["info_keys"]


def test_item1_sanitizer_fails_closed_on_corrupt_and_oversized():
    import pytest

    with pytest.raises(ValueError):
        strip_image_metadata(b"NOT_AN_IMAGE")
    with pytest.raises(ValueError):
        strip_image_metadata(b"")
    with pytest.raises(ValueError):
        strip_image_metadata(b"x" * (MAX_IMAGE_UPLOAD_BYTES + 1))


def test_item1_upload_endpoint_strips_exif_and_blocks_traversal_and_oversize():
    async def _authed_user():
        return {"uid": "uid-dec022", "email": "Collector@Numista.AI"}

    main.app.dependency_overrides[main.get_current_user] = _authed_user
    captured = {}

    def _fake_upload(file_bytes: bytes, dest_path: str, content_type: str = "image/jpeg") -> str:
        captured["bytes"] = file_bytes
        captured["dest_path"] = dest_path
        captured["content_type"] = content_type
        return f"gs://numista-uploads-studio-9101802118-8c9a8/{dest_path}"

    try:
        client = TestClient(main.app)
        raw_jpg = _make_jpeg_with_gps_and_orientation()
        with patch.object(main, "_upload_to_gcs", side_effect=_fake_upload):
            resp = client.post(
                "/api/photos/upload",
                data={"coin_id": "coin-123", "photo_id": "abc_1"},
                files={"image": ("phone.jpg", raw_jpg, "image/jpeg")},
            )
            assert resp.status_code == 200, resp.text
            body = resp.json()
            assert body["storage_path"] == "users/collector@numista.ai/coins/coin-123/owner_photo_abc_1.jpg"
            assert "_original" not in body["storage_path"]
            meta_after = inspect_image_metadata(captured["bytes"])
            assert meta_after["has_sensitive_metadata"] is False

            # Path traversal attempts MUST return 400
            bad_coin = client.post(
                "/api/photos/upload",
                data={"coin_id": "../../other@numista.ai/coins/c1", "photo_id": "p1"},
                files={"image": ("phone.jpg", raw_jpg, "image/jpeg")},
            )
            assert bad_coin.status_code == 400

            bad_side = client.post(
                "/api/photos/upload",
                data={"coin_id": "coin-123", "side": "../escape"},
                files={"image": ("phone.jpg", raw_jpg, "image/jpeg")},
            )
            assert bad_side.status_code == 400

            # Over 15 MB MUST return 413
            oversized = client.post(
                "/api/photos/upload",
                data={"coin_id": "coin-123", "side": "obverse"},
                files={"image": ("huge.jpg", b"a" * (MAX_IMAGE_UPLOAD_BYTES + 8), "image/jpeg")},
            )
            assert oversized.status_code == 413
    finally:
        main.app.dependency_overrides.pop(main.get_current_user, None)


def test_item1_convert_heic_strips_exif_even_for_jpeg():
    raw_jpg = _make_jpeg_with_gps_and_orientation()
    client = TestClient(main.app)
    resp = client.post(
        "/api/convert_heic",
        files={"image": ("test.jpg", raw_jpg, "image/jpeg")},
    )
    assert resp.status_code == 200
    assert inspect_image_metadata(resp.content)["has_sensitive_metadata"] is False

    bad = client.post(
        "/api/convert_heic",
        files={"image": ("bad.jpg", b"not-a-real-image", "image/jpeg")},
    )
    assert bad.status_code == 400


def test_item1_promote_user_photos_rejects_original_and_strips_exif():
    import pytest

    mock_gcs = MagicMock()
    orig_url = "https://firebasestorage.googleapis.com/v0/b/numista-uploads-studio-9101802118-8c9a8/o/users%2Ftest%40numista.ai%2Fcoins%2Fc1%2Fowner_photo_1_original.jpg?alt=media&token=t"
    with pytest.raises(ValueError, match="_original"):
        promote_user_photos.copy_to_reference(mock_gcs, orig_url, "reference/morgan-dollar/1881_morgan-dollar_obverse.jpg")
    mock_gcs.bucket.assert_not_called()

    # Valid non-original photo must have EXIF stripped before make_public()
    raw_jpg = _make_jpeg_with_gps_and_orientation()
    src_blob = MagicMock()
    src_blob.download_as_bytes.return_value = raw_jpg
    src_blob.content_type = "image/jpeg"
    dest_blob = MagicMock()
    bucket_mock = MagicMock()
    bucket_mock.blob.side_effect = [src_blob, dest_blob]
    mock_gcs.bucket.return_value = bucket_mock

    clean_url = "https://firebasestorage.googleapis.com/v0/b/numista-uploads-studio-9101802118-8c9a8/o/users%2Ftest%40numista.ai%2Fcoins%2Fc1%2Fowner_photo_1.jpg?alt=media&token=t"
    out = promote_user_photos.copy_to_reference(
        mock_gcs, clean_url, "reference/morgan-dollar/1881_morgan-dollar_obverse.jpg"
    )
    assert out.endswith("reference/morgan-dollar/1881_morgan-dollar_obverse.jpg")
    uploaded_bytes = dest_blob.upload_from_string.call_args[0][0]
    assert inspect_image_metadata(uploaded_bytes)["has_sensitive_metadata"] is False
    dest_blob.make_public.assert_called_once()


def test_item2_public_wishlist_snapshot_never_writes_owner_email():
    fake_db = MagicMock()
    with patch.object(main, "db", fake_db):
        res = main._create_public_wishlist_snapshot(
            owner_uid="uid-owner-123",
            owner_alias="Collector",
            items=[{"title": "1921 Morgan Dollar"}],
        )
    assert res["token"].startswith("wishlist_")
    written = fake_db.collection.return_value.document.return_value.set.call_args[0][0]
    assert "owner_email" not in written
    assert written["owner_uid"] == "uid-owner-123"
    assert written["reserved_items"] == []
    assert written["reservation_details"] == {}


def test_item6_rules_parity_and_dry_run_audit_scripts():
    assert (REPO_ROOT / "numista_mobile" / "firestore.rules").read_bytes() == (
        REPO_ROOT / "numista_backend" / "firestore.rules"
    ).read_bytes()
    assert (REPO_ROOT / "numista_mobile" / "storage.rules").read_bytes() == (
        REPO_ROOT / "numista_backend" / "storage.rules"
    ).read_bytes()

    # Photo audit script dry-run checks
    gps_jpg = _make_jpeg_with_gps_and_orientation()
    clean_jpg, _ = strip_image_metadata(gps_jpg)
    b1 = MagicMock(name="blob_gps")
    b1.name = "users/u@example.com/coins/c1/owner_photo_1.jpg"
    b1.download_as_bytes.return_value = gps_jpg
    b2 = MagicMock(name="blob_orig")
    b2.name = "users/u@example.com/coins/c1/owner_photo_1_original.jpg"
    b2.download_as_bytes.return_value = clean_jpg
    report = photo_audit.audit_bucket_blobs([b1, b2], apply_strip=False)
    assert report["mode"] == "dry-run"
    assert report["counts"]["gps_present"] == 1
    assert report["counts"]["original_copies"] == 1
    b1.upload_from_string.assert_not_called()

    # Wishlist migration dry-run
    w_res = wishlist_audit.plan_wishlist_privacy_migration(
        [{"token": "t1", "owner_email": "u@example.com"}, {"token": "t2", "owner_uid": "u2"}],
        uid_resolver=lambda _e: "uid-1",
    )
    assert w_res["counts"]["has_owner_email"] == 1
    assert w_res["counts"]["resolved_uid"] == 1

    # Family + estate owner audit
    o_res = owner_audit.audit_owner_fields(
        [{"owner_uid": "u1", "members": ["u2"]}],
        [{"token": "er1", "owner_uid": "u1"}, {"token": "er2", "owner_email": "legacy@example.com"}],
    )
    assert o_res["family_groups"]["orphaned"] == 0
    assert o_res["estate_reports"]["has_owner_uid"] == 1
    assert o_res["estate_reports"]["has_owner_email_only"] == 1
    assert o_res["estate_reports"]["orphaned"] == 1
