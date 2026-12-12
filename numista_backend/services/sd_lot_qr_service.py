"""
services/sd_lot_qr_service.py
-----------------------------
Deterministic OpenCV QR code decoder for Thermal Lot Labels (`AJLOT:<PREFIX><N>`).

Reads the already-oriented RGB/JPEG image in memory before Stage 1 Gemini Vision:
- Strict payload allowlist: `^AJLOT:([A-Z]{0,4})([1-9]\\d{0,4})$`
  (accepts AJLOT:AJ42, AJLOT:AJ1000, AJLOT:AJ10000, AJLOT:42; rejects 0, leading zeros,
  reserved LOT/NO prefixes, >99999, AJBATCH:..., URLs, and slab QRs).
- Single unique AJLOT: QR -> deterministic Stage 1 hit (skips Gemini & rate cap).
- 2+ distinct AJLOT: QRs -> flagged as multiple conflict (never guesses).
- 0 AJLOT: QRs -> hands off to Gemini 4 Neon / Hydrogen Stage 1 fallback.
"""

from __future__ import annotations

import io
import re
from typing import Any, Dict, List, Optional

import numpy as np
from PIL import Image


def _load_cv2():
    import cv2

    return cv2

AJLOT_QR_RE = re.compile(r"^AJLOT:([A-Z]{0,4})([1-9]\d{0,4})$")
RESERVED_LOT_PREFIXES = frozenset({"LOT", "NO"})
_SHARPEN_KERNEL = np.array([[0, -1, 0], [-1, 5, -1], [0, -1, 0]], dtype=np.float32)


def parse_ajlot_qr_payload(raw: Any) -> Optional[str]:
    """
    Validate and normalize an `AJLOT:<PREFIX><N>` QR payload.
    Returns normalized `'AJ42'` / `'42'` / `'AJ1000'`, or None if invalid/unrelated.
    """
    text = str(raw or "").strip()
    if not text:
        return None
    match = AJLOT_QR_RE.match(text)
    if not match:
        return None
    prefix, num_str = match.group(1), match.group(2)
    if prefix in RESERVED_LOT_PREFIXES:
        return None
    return f"{prefix}{int(num_str)}"


def _detect_valid_ajlots(cv2_mod: Any, detector: Any, gray_img: np.ndarray) -> List[str]:
    lots: List[str] = []
    seen: set[str] = set()
    try:
        retval, decoded_info, points, _ = detector.detectAndDecodeMulti(gray_img)
    except Exception:
        retval, decoded_info, points = False, (), None

    if points is not None and len(points) > 0:
        h, w = gray_img.shape[:2]
        info_list = list(decoded_info) if decoded_info is not None else []
        for idx, quad in enumerate(points):
            raw_text = info_list[idx] if idx < len(info_list) else ""
            if not raw_text:
                # OpenCV detectAndDecodeMulti occasionally returns a slightly clipped quad
                # alongside adjacent larger QRs; re-decode the padded bounding crop once.
                try:
                    xs = quad[:, 0]
                    ys = quad[:, 1]
                    x0, x1 = float(np.min(xs)), float(np.max(xs))
                    y0, y1 = float(np.min(ys)), float(np.max(ys))
                    pad = max(16, int(0.25 * max(x1 - x0, y1 - y0)))
                    cx0 = max(0, int(x0) - pad)
                    cy0 = max(0, int(y0) - pad)
                    cx1 = min(w, int(x1) + pad)
                    cy1 = min(h, int(y1) + pad)
                    if cx1 > cx0 and cy1 > cy0:
                        crop = gray_img[cy0:cy1, cx0:cx1]
                        raw_text, _, _ = detector.detectAndDecode(crop)
                        if not raw_text:
                            up = cv2_mod.resize(crop, None, fx=2.0, fy=2.0, interpolation=cv2_mod.INTER_CUBIC)
                            raw_text, _, _ = detector.detectAndDecode(up)
                except Exception:
                    raw_text = ""
            parsed = parse_ajlot_qr_payload(raw_text)
            if parsed and parsed not in seen:
                seen.add(parsed)
                lots.append(parsed)
    elif retval and decoded_info:
        for payload in decoded_info:
            parsed = parse_ajlot_qr_payload(payload)
            if parsed and parsed not in seen:
                seen.add(parsed)
                lots.append(parsed)

    if not lots:
        # Single-QR detector fallback on tricky perspectives
        try:
            single_text, _, _ = detector.detectAndDecode(gray_img)
        except Exception:
            single_text = ""
        parsed = parse_ajlot_qr_payload(single_text)
        if parsed and parsed not in seen:
            seen.add(parsed)
            lots.append(parsed)
    return lots


def decode_ajlot_qr_from_rgb(rgb_img: Image.Image) -> Dict[str, Any]:
    """
    Bounded 3-pass OpenCV QR decode on an already-oriented PIL RGB image:
      Pass A (~15ms): raw grayscale
      Pass B (~20ms, only if Pass A decoded 0): CLAHE contrast + mild sharpen
      Pass C (~25ms, only if Pass B decoded 0): Otsu adaptive binary threshold
    Open-safe: never raises so uploads are never blocked by decoder issues.
    """
    try:
        cv2 = _load_cv2()
        rgb = rgb_img.convert("RGB") if rgb_img.mode != "RGB" else rgb_img
        gray = cv2.cvtColor(np.asarray(rgb), cv2.COLOR_RGB2GRAY)
        detector = cv2.QRCodeDetector()

        lots = _detect_valid_ajlots(cv2, detector, gray)
        if not lots:
            clahe = cv2.createCLAHE(clipLimit=2.0, tileGridSize=(8, 8))
            enhanced = clahe.apply(gray)
            sharpened = cv2.filter2D(enhanced, -1, _SHARPEN_KERNEL)
            lots = _detect_valid_ajlots(cv2, detector, sharpened)
        if not lots:
            _, binary = cv2.threshold(gray, 0, 255, cv2.THRESH_BINARY | cv2.THRESH_OTSU)
            lots = _detect_valid_ajlots(cv2, detector, binary)

        if len(lots) == 1:
            return {
                "qr_scan_status": "done",
                "qr_status": "single",
                "qr_detected_lots": lots,
            }
        if len(lots) >= 2:
            return {
                "qr_scan_status": "done",
                "qr_status": "multiple",
                "qr_detected_lots": lots,
            }
        return {
            "qr_scan_status": "done",
            "qr_status": "none",
            "qr_detected_lots": [],
        }
    except Exception:
        return {
            "qr_scan_status": "error",
            "qr_status": "none",
            "qr_detected_lots": [],
        }


def decode_ajlot_qr_from_bytes(image_bytes: bytes) -> Dict[str, Any]:
    """Decode thermal `AJLOT:` QR codes from sanitized JPEG/PNG bytes safely."""
    if not image_bytes:
        return {"qr_scan_status": "error", "qr_status": "none", "qr_detected_lots": []}
    try:
        with Image.open(io.BytesIO(image_bytes)) as img:
            return decode_ajlot_qr_from_rgb(img)
    except Exception:
        return {"qr_scan_status": "error", "qr_status": "none", "qr_detected_lots": []}
