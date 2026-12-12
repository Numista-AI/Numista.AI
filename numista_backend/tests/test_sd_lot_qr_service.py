"""Tests for services/sd_lot_qr_service.py (`AJLOT:<PREFIX><N>` OpenCV QR decode + allowlist)."""

from __future__ import annotations

import io
from typing import List, Tuple

import pytest
import qrcode
from PIL import Image, ImageDraw, ImageFilter

from services.sd_lot_qr_service import (
    decode_ajlot_qr_from_bytes,
    decode_ajlot_qr_from_rgb,
    parse_ajlot_qr_payload,
)


def _render_qr_scene(
    payloads: List[Tuple[str, int, int]],
    *,
    angle_deg: float = 0.0,
    blur_radius: float = 0.0,
    low_contrast: bool = False,
) -> bytes:
    """Create a synthetic camera frame containing 1+ crisp/rotated/soft QR codes."""
    canvas = Image.new("RGB", (960, 720), (220, 220, 220) if low_contrast else (255, 255, 255))
    for text, x, y in payloads:
        qr = qrcode.QRCode(
            version=None,
            error_correction=qrcode.constants.ERROR_CORRECT_H,
            box_size=6,
            border=4,
        )
        qr.add_data(text)
        qr.make(fit=True)
        fg = (85, 85, 85) if low_contrast else (0, 0, 0)
        bg = (210, 210, 210) if low_contrast else (255, 255, 255)
        qr_img = qr.make_image(fill_color=fg, back_color=bg).convert("RGB")
        if angle_deg:
            qr_img = qr_img.rotate(angle_deg, expand=True, fillcolor=bg)
        canvas.paste(qr_img, (x, y))
    if blur_radius > 0:
        canvas = canvas.filter(ImageFilter.GaussianBlur(radius=blur_radius))
    buf = io.BytesIO()
    canvas.save(buf, format="JPEG", quality=92)
    return buf.getvalue()


def test_parse_ajlot_qr_payload_strict_allowlist():
    assert parse_ajlot_qr_payload("AJLOT:AJ42") == "AJ42"
    assert parse_ajlot_qr_payload("  AJLOT:AJ1000 \n") == "AJ1000"
    assert parse_ajlot_qr_payload("AJLOT:42") == "42"
    assert parse_ajlot_qr_payload("AJLOT:L1") == "L1"
    assert parse_ajlot_qr_payload("AJLOT:EST9999") == "EST9999"
    assert parse_ajlot_qr_payload("AJLOT:AJ10000") == "AJ10000"
    assert parse_ajlot_qr_payload("AJLOT:AJ99999") == "AJ99999"

    # Reject invalid, 0, leading zeros, reserved prefixes, URLs, AJBATCH, >99999, and >4 letter prefixes
    for bad in (
        "",
        None,
        "AJLOT:0",
        "AJLOT:AJ0",
        "AJLOT:AJ01",
        "AJLOT:04",
        "AJLOT:AJ100000",
        "AJLOT:ABCDE1",
        "AJLOT:LOT5",
        "AJLOT:NO12",
        "AJLOT:aj42",
        "AJBATCH:sdb_20261212_12345678",
        "https://numista.ai/?route=Inventory&container=BOX-001",
        "42",
        "12345678",
    ):
        assert parse_ajlot_qr_payload(bad) is None


def test_decode_single_upright_rotated_and_high_range():
    for payload in ("AJLOT:AJ42", "AJLOT:AJ1000", "AJLOT:42"):
        for angle in (0.0, 18.0, 180.0):
            jpg = _render_qr_scene([(payload, 180, 140)], angle_deg=angle)
            res = decode_ajlot_qr_from_bytes(jpg)
            assert res["qr_scan_status"] == "done"
            assert res["qr_status"] == "single"
            assert res["qr_detected_lots"] == [payload.split(":", 1)[1]]


def test_decode_ignores_non_ajlot_qr_when_adjacent_to_valid_lot():
    jpg = _render_qr_scene(
        [
            ("https://numista.ai/?route=Inventory&container=BOX-001", 60, 40),
            ("AJBATCH:sdb_20261212_deadbeef", 60, 420),
            ("AJLOT:AJ7", 520, 220),
        ]
    )
    res = decode_ajlot_qr_from_bytes(jpg)
    assert res["qr_status"] == "single"
    assert res["qr_detected_lots"] == ["AJ7"]


def test_decode_two_distinct_lot_qrs_returns_multiple_conflict():
    jpg = _render_qr_scene([("AJLOT:AJ41", 80, 180), ("AJLOT:AJ42", 520, 180)])
    res = decode_ajlot_qr_from_bytes(jpg)
    assert res["qr_scan_status"] == "done"
    assert res["qr_status"] == "multiple"
    assert sorted(res["qr_detected_lots"]) == ["AJ41", "AJ42"]


def test_decode_low_contrast_clahe_or_otsu_and_blank_none_and_corrupt_open_safe():
    faint_jpg = _render_qr_scene([("AJLOT:AJ88", 220, 180)], low_contrast=True)
    res_faint = decode_ajlot_qr_from_bytes(faint_jpg)
    assert res_faint["qr_status"] == "single"
    assert res_faint["qr_detected_lots"] == ["AJ88"]

    # Plain scene without QR -> none
    blank = Image.new("RGB", (400, 300), (240, 240, 240))
    draw = ImageDraw.Draw(blank)
    draw.text((20, 20), "1881 Morgan", fill=(10, 10, 10))
    res_blank = decode_ajlot_qr_from_rgb(blank)
    assert res_blank == {"qr_scan_status": "done", "qr_status": "none", "qr_detected_lots": []}

    # Corrupt bytes never crash upload
    assert decode_ajlot_qr_from_bytes(b"not-an-image") == {
        "qr_scan_status": "error",
        "qr_status": "none",
        "qr_detected_lots": [],
    }
