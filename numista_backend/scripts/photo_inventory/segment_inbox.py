"""Flat-inbox chronological sorting and offline QR box-boundary segmentation."""

from __future__ import annotations

import csv
import datetime
import hashlib
import json
import os
from pathlib import Path
from typing import Dict, List, Optional, Sequence, Tuple, Union

import cv2
import numpy as np
from PIL import Image, ImageOps

from . import IMAGE_EXTENSIONS, QR_PAYLOAD_RE
from .normalizers import canonicalize_box_id
from .schemas import BoxSegment, InboxPhotoRecord, InboxSegmentationPlan

_EXIF_IFD_TAG = 0x8769
_TAG_DATETIME_ORIGINAL = 36867
_TAG_DATETIME_DIGITIZED = 36868
_TAG_DATETIME = 306


def _parse_exif_dt(raw: str) -> Optional[datetime.datetime]:
    s = str(raw or "").strip()
    for fmt in ("%Y:%m:%d %H:%M:%S", "%Y-%m-%d %H:%M:%S", "%Y-%m-%dT%H:%M:%S"):
        try:
            return datetime.datetime.strptime(s[:19], fmt).replace(tzinfo=datetime.timezone.utc)
        except ValueError:
            continue
    return None


def read_capture_timestamp(image_path: Path) -> Tuple[datetime.datetime, str]:
    """
    Read chronological capture timestamp with priority:
      EXIF DateTimeOriginal -> DateTimeDigitized -> DateTime -> file mtime.
    """
    try:
        with Image.open(image_path) as im:
            exif = im.getexif()
            if exif:
                exif_ifd = exif.get_ifd(_EXIF_IFD_TAG) or {}
                for tag_id, label in (
                    (_TAG_DATETIME_ORIGINAL, "EXIF:DateTimeOriginal"),
                    (_TAG_DATETIME_DIGITIZED, "EXIF:DateTimeDigitized"),
                ):
                    raw = exif_ifd.get(tag_id) or exif.get(tag_id)
                    if raw:
                        dt = _parse_exif_dt(str(raw))
                        if dt is not None:
                            return dt, label
                raw_dt = exif.get(_TAG_DATETIME)
                if raw_dt:
                    dt = _parse_exif_dt(str(raw_dt))
                    if dt is not None:
                        return dt, "EXIF:DateTime"
    except Exception:
        pass

    mtime = datetime.datetime.fromtimestamp(image_path.stat().st_mtime, tz=datetime.timezone.utc)
    return mtime, "FILE:mtime"


def _resize_max_edge_bgr(rgb_img: np.ndarray, max_edge: int = 1600) -> np.ndarray:
    h, w = rgb_img.shape[:2]
    longest = max(h, w)
    if longest > max_edge:
        scale = max_edge / float(longest)
        rgb_img = cv2.resize(rgb_img, (max(1, int(w * scale)), max(1, int(h * scale))), interpolation=cv2.INTER_AREA)
    return cv2.cvtColor(rgb_img, cv2.COLOR_RGB2BGR)


def _decode_qr_from_bgr(detector: cv2.QRCodeDetector, bgr: np.ndarray) -> List[str]:
    payloads: List[str] = []
    try:
        ok, decoded_info, _, _ = detector.detectAndDecodeMulti(bgr)
        if ok and decoded_info is not None:
            for item in decoded_info:
                s = str(item or "").strip()
                if s:
                    payloads.append(s)
    except Exception:
        pass
    if not payloads:
        try:
            single, _, _ = detector.detectAndDecode(bgr)
            s = str(single or "").strip()
            if s:
                payloads.append(s)
        except Exception:
            pass
    return payloads


def detect_box_qrs_in_image(image_path: Path) -> Tuple[List[str], List[str]]:
    """
    Detect all NUMISTA:BOX:<ID> QR payloads in a photo offline using
    cv2.QRCodeDetector().detectAndDecodeMulti() with full-frame and 2x2 overlapping
    quadrant fallback.

    Returns:
      (raw_matching_payloads, unique_canonical_box_keys_in_order)
    """
    with Image.open(image_path) as im:
        im = ImageOps.exif_transpose(im).convert("RGB")
        rgb = np.array(im)

    detector = cv2.QRCodeDetector()
    raw_hits: List[str] = []

    full_bgr = _resize_max_edge_bgr(rgb, max_edge=1600)
    raw_hits.extend(_decode_qr_from_bgr(detector, full_bgr))

    # 2x2 overlapping quadrant fallback for small stickers in wide shots
    h, w = rgb.shape[:2]
    if h >= 400 and w >= 400:
        mid_y, mid_x = h // 2, w // 2
        pad_y, pad_x = int(h * 0.08), int(w * 0.08)
        crops = (
            rgb[0 : min(h, mid_y + pad_y), 0 : min(w, mid_x + pad_x)],
            rgb[0 : min(h, mid_y + pad_y), max(0, mid_x - pad_x) : w],
            rgb[max(0, mid_y - pad_y) : h, 0 : min(w, mid_x + pad_x)],
            rgb[max(0, mid_y - pad_y) : h, max(0, mid_x - pad_x) : w],
        )
        for crop in crops:
            crop_bgr = _resize_max_edge_bgr(crop, max_edge=1400)
            raw_hits.extend(_decode_qr_from_bgr(detector, crop_bgr))

    matching_payloads: List[str] = []
    seen_payloads = set()
    canonical_keys: List[str] = []
    seen_keys = set()

    for payload in raw_hits:
        up = payload.strip().upper()
        if not QR_PAYLOAD_RE.match(up):
            continue
        if up not in seen_payloads:
            seen_payloads.add(up)
            matching_payloads.append(up)
        key, _ = canonicalize_box_id(up)
        if key not in seen_keys:
            seen_keys.add(key)
            canonical_keys.append(key)

    return matching_payloads, canonical_keys


def segment_inbox_folder(
    inbox_dir: Union[str, Path],
    out_dir: Optional[Union[str, Path]] = None,
    gap_warn_minutes: float = 15.0,
) -> Tuple[InboxSegmentationPlan, Optional[Path], Optional[Path]]:
    """
    Non-destructively segment a flat photo folder into box groups using EXIF timestamps
    and offline QR detection, enforcing all 4 safety guards.
    """
    inbox = Path(inbox_dir)
    if not inbox.is_dir():
        raise FileNotFoundError(f"Inbox directory not found: {inbox}")

    image_files = [
        p for p in inbox.iterdir()
        if p.is_file() and p.suffix.lower() in IMAGE_EXTENSIONS
    ]
    if not image_files:
        raise ValueError(f"No image files found in inbox: {inbox}")

    enriched: List[Tuple[datetime.datetime, str, Path, str]] = []
    for p in image_files:
        dt, src = read_capture_timestamp(p)
        enriched.append((dt, p.name, p, src))
    enriched.sort(key=lambda item: (item[0], item[1].lower()))

    records: List[InboxPhotoRecord] = []
    warnings: List[str] = []

    current_key: str = "UNASSIGNED_PRE_MARKER"
    current_label: str = "UNASSIGNED_PRE_MARKER"
    paused_for_ambiguity = False
    prev_dt: Optional[datetime.datetime] = None

    segment_photos: Dict[str, List[str]] = {}
    segment_markers: Dict[str, List[str]] = {}
    segment_flags: Dict[str, List[str]] = {}
    segment_labels: Dict[str, str] = {}
    segment_order: List[str] = []

    for dt, fname, path_obj, ts_src in enriched:
        raw_payloads, canonical_keys = detect_box_qrs_in_image(path_obj)
        flags: List[str] = []
        gap_sec: Optional[float] = None
        if prev_dt is not None:
            gap_sec = round((dt - prev_dt).total_seconds(), 2)
        prev_dt = dt

        if len(canonical_keys) >= 2:
            # Guard 2: Multi-QR conflict pauses auto-assignment until next unambiguous single QR
            flags.append("AMBIGUOUS_BOUNDARY")
            paused_for_ambiguity = True
            assigned_key = f"AMBIGUOUS_BOUNDARY_{'_'.join(canonical_keys)}"
            assigned_label = assigned_key
            warnings.append(
                f"{fname}: multiple distinct box QR codes {canonical_keys} detected; boundary paused."
            )
        elif len(canonical_keys) == 1:
            key = canonical_keys[0]
            _, label = canonicalize_box_id(key)
            paused_for_ambiguity = False
            if key != current_key:
                flags.append("BOX_MARKER_START")
            else:
                flags.append("BOX_MARKER_CONFIRMED")
            current_key = key
            current_label = label
            assigned_key = current_key
            assigned_label = current_label
        else:
            if paused_for_ambiguity:
                flags.append("AMBIGUOUS_BOUNDARY_CARRY")
                assigned_key = "AMBIGUOUS_BOUNDARY_UNRESOLVED"
                assigned_label = assigned_key
            elif current_key == "UNASSIGNED_PRE_MARKER":
                # Guard 3: Leading orphan guard
                flags.append("UNASSIGNED_PRE_MARKER")
                assigned_key = "UNASSIGNED_PRE_MARKER"
                assigned_label = "UNASSIGNED_PRE_MARKER"
            else:
                assigned_key = current_key
                assigned_label = current_label
                # Guard 4: Large timestamp gap without a new QR marker
                if gap_sec is not None and gap_sec > gap_warn_minutes * 60.0:
                    flags.append("GAP_WARNING")
                    warnings.append(
                        f"{fname}: {gap_sec/60.0:.1f} min gap since previous photo under {current_label} without a new QR marker."
                    )

        rec = InboxPhotoRecord(
            filename=fname,
            captured_at=dt.isoformat(),
            timestamp_source=ts_src,
            detected_qr_payloads=raw_payloads,
            detected_box_keys=canonical_keys,
            assigned_box_key=assigned_key,
            assigned_box_label=assigned_label,
            flags=flags,
            gap_seconds_from_prev=gap_sec,
        )
        records.append(rec)

        if assigned_key not in segment_photos:
            segment_order.append(assigned_key)
            segment_photos[assigned_key] = []
            segment_markers[assigned_key] = []
            segment_flags[assigned_key] = []
            segment_labels[assigned_key] = assigned_label
        segment_photos[assigned_key].append(fname)
        if canonical_keys:
            segment_markers[assigned_key].append(fname)
        for fl in flags:
            if fl not in segment_flags[assigned_key]:
                segment_flags[assigned_key].append(fl)

    segments: List[BoxSegment] = []
    for key in segment_order:
        fls = segment_flags[key]
        needs_rev = (
            key.startswith("UNASSIGNED_PRE_MARKER")
            or key.startswith("AMBIGUOUS_BOUNDARY")
            or "GAP_WARNING" in fls
            or "AMBIGUOUS_BOUNDARY" in fls
        )
        segments.append(
            BoxSegment(
                box_key=key,
                box_label=segment_labels[key],
                photo_filenames=segment_photos[key],
                marker_photos=segment_markers[key],
                flags=fls,
                needs_boundary_review=needs_rev,
            )
        )

    plan = InboxSegmentationPlan(
        inbox_dir=str(inbox),
        total_photos=len(records),
        segments=segments,
        photos=records,
        warnings=warnings,
    )

    json_bytes = (json.dumps(plan.model_dump(), indent=2, ensure_ascii=False) + "\n").encode("utf-8")
    sha8 = hashlib.sha256(json_bytes).hexdigest()[:8]
    plan.plan_sha8 = sha8
    json_bytes = (json.dumps(plan.model_dump(), indent=2, ensure_ascii=False) + "\n").encode("utf-8")
    sha8 = hashlib.sha256(json_bytes).hexdigest()[:8]
    plan.plan_sha8 = sha8
    json_bytes = (json.dumps(plan.model_dump(), indent=2, ensure_ascii=False) + "\n").encode("utf-8")

    json_path: Optional[Path] = None
    csv_path: Optional[Path] = None
    if out_dir is not None:
        out = Path(out_dir)
        out.mkdir(parents=True, exist_ok=True)
        json_path = out / f"INBOX_SEGMENTS_{sha8}.json"
        with open(json_path, "wb") as f:
            f.write(json_bytes)

        csv_path = out / f"INBOX_SEGMENTS_{sha8}.csv"
        with open(csv_path, "w", newline="\n", encoding="utf-8") as f:
            w = csv.writer(f, lineterminator="\n")
            w.writerow([
                "filename",
                "captured_at",
                "timestamp_source",
                "detected_qr_payloads",
                "detected_box_keys",
                "assigned_box_key",
                "assigned_box_label",
                "flags",
                "gap_seconds_from_prev",
                "override_box_key",
            ])
            for r in records:
                w.writerow([
                    r.filename,
                    r.captured_at,
                    r.timestamp_source,
                    "|".join(r.detected_qr_payloads),
                    "|".join(r.detected_box_keys),
                    r.assigned_box_key,
                    r.assigned_box_label,
                    "|".join(r.flags),
                    "" if r.gap_seconds_from_prev is None else f"{r.gap_seconds_from_prev:.2f}",
                    "",
                ])

    return plan, json_path, csv_path
