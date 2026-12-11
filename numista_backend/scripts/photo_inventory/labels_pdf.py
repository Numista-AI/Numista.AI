"""Printable Avery 5163 QR Box Label PDF generator (zero new pip dependencies)."""

from __future__ import annotations

import io
from pathlib import Path
from typing import Union

import qrcode
from qrcode.constants import ERROR_CORRECT_H
from reportlab.lib.pagesizes import letter
from reportlab.lib.units import inch
from reportlab.lib.utils import ImageReader
from reportlab.pdfgen import canvas

from . import QR_PAYLOAD_PREFIX


def build_qr_payload(box_num: int, zero_pad: int = 3) -> str:
    """Return canonical QR payload string such as 'NUMISTA:BOX:001'."""
    token = str(box_num).zfill(zero_pad) if zero_pad > 0 else str(box_num)
    return f"{QR_PAYLOAD_PREFIX}{token}"


def generate_box_labels_pdf(
    start: int,
    end: int,
    out_path: Union[str, Path],
    prefix: str = "BOX",
    zero_pad: int = 3,
) -> Path:
    """
    Generate an Avery 5163 (2" x 4", 2 columns x 5 rows = 10 labels/page) PDF sheet
    with high-contrast QR codes (ECC Level H) and bold human-readable box labels.
    """
    if start < 1 or end < start:
        raise ValueError(f"Invalid range start={start}, end={end}")

    out = Path(out_path)
    out.parent.mkdir(parents=True, exist_ok=True)

    page_w, page_h = letter  # 8.5 x 11 inches
    label_w = 4.0 * inch
    label_h = 2.0 * inch
    left_margin = 0.15625 * inch
    col_gap = 0.1875 * inch
    top_margin = 0.5 * inch
    cols = 2
    rows = 5
    per_page = cols * rows

    c = canvas.Canvas(str(out), pagesize=letter)
    c.setTitle(f"Numista.AI Box Labels {start}-{end}")

    for idx, box_num in enumerate(range(start, end + 1)):
        slot = idx % per_page
        if idx > 0 and slot == 0:
            c.showPage()

        col = slot % cols
        row = slot // cols
        x0 = left_margin + col * (label_w + col_gap)
        y0 = page_h - top_margin - (row + 1) * label_h

        payload = build_qr_payload(box_num, zero_pad=zero_pad)
        token = payload.split(":")[-1]
        human_label = f"{prefix.upper()} {token}"

        # Subtle dashed cut guide for non-precut cardstock testing
        c.saveState()
        c.setStrokeColorRGB(0.82, 0.82, 0.82)
        c.setLineWidth(0.5)
        c.rect(x0, y0, label_w, label_h, stroke=1, fill=0)
        c.restoreState()

        # Render QR image in memory (ERROR_CORRECT_H for resilience)
        qr = qrcode.QRCode(
            version=None,
            error_correction=ERROR_CORRECT_H,
            box_size=10,
            border=2,
        )
        qr.add_data(payload)
        qr.make(fit=True)
        pil_img = qr.make_image(fill_color="black", back_color="white").convert("RGB")
        buf = io.BytesIO()
        pil_img.save(buf, format="PNG")
        buf.seek(0)

        qr_size = 1.55 * inch
        qr_x = x0 + 0.18 * inch
        qr_y = y0 + (label_h - qr_size) / 2.0
        c.drawImage(ImageReader(buf), qr_x, qr_y, width=qr_size, height=qr_size)

        text_x = qr_x + qr_size + 0.20 * inch
        c.setFillColorRGB(0, 0, 0)
        c.setFont("Helvetica-Bold", 24)
        c.drawString(text_x, y0 + 1.25 * inch, human_label)

        c.setFont("Helvetica", 8.5)
        c.drawString(text_x, y0 + 1.00 * inch, payload)

        c.setFont("Helvetica", 9)
        c.drawString(text_x, y0 + 0.62 * inch, "Date: ________________")
        c.drawString(text_x, y0 + 0.34 * inch, "Notes: _______________")

    c.save()
    return out
