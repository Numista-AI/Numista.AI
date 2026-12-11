"""Unit tests for services/sd_lot_ordering.py (ordering, rollover, validation, EXIF/XMP/GPS strip)."""

import io
import struct
import pytest
from PIL import Image

from services.sd_lot_ordering import (
    InvalidImageError,
    MAX_IMAGE_BYTES,
    PayloadTooLargeError,
    classify_sd_filename,
    compute_display_source_filenames,
    detect_exif_order_warnings,
    natural_sort_key,
    sanitize_gcs_leaf_name,
    sanitize_sd_photo_bytes,
    sort_and_filter_sd_manifest,
    validate_batch_id,
    validate_relative_path,
    validate_source_filename,
)


def _make_jpeg_with_exif_gps_and_xmp(dt_str: str = "2026:12:11 14:30:00") -> bytes:
    """Create a valid synthetic JPEG carrying EXIF Sub-IFD DateTimeOriginal, GPS IFD, and an XMP APP1 packet."""
    img = Image.new("RGB", (120, 90), color=(180, 160, 120))
    exif = Image.Exif()
    # Sub-IFD 0x8769 (ExifOffset) -> tag 36867 (DateTimeOriginal)
    exif_ifd = exif.get_ifd(0x8769)
    exif_ifd[36867] = dt_str
    # GPS IFD 0x8825 -> synthetic coordinates (must NEVER survive sanitization)
    gps_ifd = exif.get_ifd(0x8825)
    gps_ifd[1] = "N"
    gps_ifd[2] = (39.0, 57.0, 12.0)
    gps_ifd[3] = "W"
    gps_ifd[4] = (75.0, 9.0, 55.0)

    buf = io.BytesIO()
    img.save(buf, format="JPEG", quality=90, exif=exif.tobytes())
    raw = buf.getvalue()

    # Inject a synthetic Adobe XMP APP1 segment with GPS strings immediately after SOI (FF D8)
    xmp_payload = (
        b"http://ns.adobe.com/xap/1.0/\x00"
        b'<x:xmpmeta xmlns:x="adobe:ns:meta/">'
        b'<rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">'
        b'<rdf:Description exif:GPSLatitude="39,57.2N" exif:GPSLongitude="75,9.9W"/>'
        b"</rdf:RDF></x:xmpmeta>"
    )
    app1_len = len(xmp_payload) + 2
    app1_segment = b"\xff\xe1" + struct.pack(">H", app1_len) + xmp_payload
    assert raw[:2] == b"\xff\xd8"
    return raw[:2] + app1_segment + raw[2:]


def test_natural_sort_and_rollover_folders():
    entries = [
        {"relative_path": "DCIM/101CANON/IMG_0010.JPG"},
        {"relative_path": "DCIM/101CANON/IMG_0002.JPG"},
        {"relative_path": "DCIM/100CANON/IMG_9999.JPG"},
        {"relative_path": "DCIM/100CANON/IMG_9998.JPG"},
        {"relative_path": "DCIM/101CANON/IMG_0001.JPG"},
        {"relative_path": "DCIM/.DS_Store"},
        {"relative_path": "DCIM/101CANON/._IMG_0001.JPG"},
        {"relative_path": "DCIM/101CANON/Thumbs.db"},
        {"relative_path": "DCIM/101CANON/IMG_0005.CR2"},
        {"relative_path": "DCIM/101CANON/CLIP_0001.MP4"},
    ]
    res = sort_and_filter_sd_manifest(entries)
    ordered_paths = [p["relative_path"] for p in res["accepted"]]
    assert ordered_paths == [
        "DCIM/100CANON/IMG_9998.JPG",
        "DCIM/100CANON/IMG_9999.JPG",
        "DCIM/101CANON/IMG_0001.JPG",
        "DCIM/101CANON/IMG_0002.JPG",
        "DCIM/101CANON/IMG_0010.JPG",
    ]
    assert [p["seq_index"] for p in res["accepted"]] == [0, 1, 2, 3, 4]
    assert len(res["skipped_junk"]) == 3
    assert len(res["skipped_unsupported"]) == 2
    assert natural_sort_key("IMG_2.JPG") < natural_sort_key("IMG_10.JPG")
    assert classify_sd_filename("IMG_0005.CR2") == "unsupported_raw_or_video"


def test_rollover_collision_disambiguation():
    photos = [
        {"seq_index": 0, "source_filename": "IMG_0001.JPG", "relative_path": "DCIM/100CANON/IMG_0001.JPG"},
        {"seq_index": 1, "source_filename": "IMG_0002.JPG", "relative_path": "DCIM/100CANON/IMG_0002.JPG"},
        {"seq_index": 2, "source_filename": "IMG_0001.JPG", "relative_path": "DCIM/101CANON/IMG_0001.JPG"},
    ]
    disp = compute_display_source_filenames(photos)
    assert disp[0] == "100CANON/IMG_0001.JPG"
    assert disp[1] == "IMG_0002.JPG"
    assert disp[2] == "101CANON/IMG_0001.JPG"


def test_filename_relative_path_and_batch_id_validation():
    assert validate_batch_id("sdb_20261211_a1b2c3d4") == "sdb_20261211_a1b2c3d4"
    with pytest.raises(ValueError):
        validate_batch_id("../evil")

    assert validate_source_filename("IMG_0001.JPG") == "IMG_0001.JPG"
    for bad in ("../IMG_0001.JPG", "100CANON/IMG_0001.JPG", "IMG%2F0001.JPG", ".hidden.jpg", "photo.cr2", "a\\b.jpg"):
        with pytest.raises(ValueError):
            validate_source_filename(bad)

    assert validate_relative_path("DCIM/101CANON/IMG_0001.JPG") == "DCIM/101CANON/IMG_0001.JPG"
    for bad_rel in ("/DCIM/IMG_1.JPG", "DCIM/../IMG_1.JPG", "DCIM/100%2FCANON/IMG_1.JPG", "a/b/c/d/e/f/g.jpg"):
        with pytest.raises(ValueError):
            validate_relative_path(bad_rel)

    assert sanitize_gcs_leaf_name("..my photo %2F (1).jpg") == "my_photo_2F_1"


def test_pillow12_sub_ifd_datetime_and_complete_exif_xmp_gps_strip():
    raw = _make_jpeg_with_exif_gps_and_xmp("2026:12:11 14:30:00")
    assert b"Exif" in raw
    assert b"http://ns.adobe.com/xap" in raw
    assert b"GPSLatitude" in raw

    res = sanitize_sd_photo_bytes(raw)
    assert res["exif_captured_at"] == "2026-12-11T14:30:00Z"
    assert res["width"] == 120
    assert res["height"] == 90

    for label, jpeg_bytes in [("original", res["original_bytes"]), ("display", res["display_bytes"])]:
        assert jpeg_bytes[:2] == b"\xff\xd8", f"{label} missing JPEG SOI"
        assert b"Exif" not in jpeg_bytes, f"{label} leaked EXIF marker"
        assert b"http://ns.adobe.com/xap" not in jpeg_bytes, f"{label} leaked XMP header"
        assert b"GPS" not in jpeg_bytes, f"{label} leaked GPS bytes"
        assert b"GPSLatitude" not in jpeg_bytes, f"{label} leaked GPSLatitude"
        with Image.open(io.BytesIO(jpeg_bytes)) as reopened:
            assert len(reopened.getexif()) == 0
            assert "exif" not in reopened.info
            assert "xmp" not in reopened.info


def test_sanitize_rejects_oversize_and_corrupt_bytes():
    with pytest.raises(PayloadTooLargeError):
        sanitize_sd_photo_bytes(b"\x00" * (MAX_IMAGE_BYTES + 1))
    with pytest.raises(InvalidImageError):
        sanitize_sd_photo_bytes(b"not-a-valid-jpeg-at-all")
    with pytest.raises(InvalidImageError):
        sanitize_sd_photo_bytes(b"")


def test_detect_exif_order_warnings_flags_backward_jump_preserves_order():
    photos = [
        {"seq_index": 0, "display_source_filename": "IMG_0001.JPG", "exif_captured_at": "2026-12-11T14:00:00Z"},
        {"seq_index": 1, "display_source_filename": "IMG_0002.JPG", "exif_captured_at": "2026-12-11T14:05:00Z"},
        {"seq_index": 2, "display_source_filename": "IMG_0003.JPG", "exif_captured_at": "2026-12-11T13:50:00Z"},
    ]
    warnings = detect_exif_order_warnings(photos)
    assert len(warnings) == 1
    assert warnings[0]["seq_index"] == 2
    assert "IMG_0003.JPG" in warnings[0]["message"]
