"""
Pure SD Card sequential photo ordering, rollover collision disambiguation,
filename validation, and pixel-copy EXIF/XMP/IPTC/GPS sanitization helpers.

Self-contained module — NEVER imports from main.py (avoids circular imports).
"""

from __future__ import annotations

import hashlib
import io
import os
import re
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional, Sequence, Tuple

from PIL import Image, ImageOps

USER_CONTENT_BUCKET = os.getenv(
    "USER_CONTENT_BUCKET",
    "numista-uploads-studio-9101802118-8c9a8",
)

MAX_BATCH_PHOTOS = 300
MAX_IMAGE_BYTES = 15 * 1024 * 1024
MAX_IMAGE_PIXELS = 25_000_000

ALLOWED_IMAGE_EXTENSIONS = frozenset({"jpg", "jpeg", "png", "webp", "heic", "heif"})
UNSUPPORTED_RAW_OR_VIDEO_EXTENSIONS = frozenset(
    {"cr2", "cr3", "nef", "arw", "dng", "orf", "rw2", "mp4", "mov", "avi", "mkv"}
)
JUNK_FILENAMES = frozenset({".ds_store", "thumbs.db", "desktop.ini"})

BATCH_ID_RE = re.compile(r"^sdb_\d{8}_[a-f0-9]{8}$")
_SAFE_LEAF_RE = re.compile(r"[^A-Za-z0-9._-]+")
_NATURAL_SPLIT_RE = re.compile(r"(\d+)")
_EXIF_DT_RE = re.compile(r"^\d{4}:\d{2}:\d{2}\s+\d{2}:\d{2}:\d{2}$")

_HEIF_REGISTERED = False


class InvalidImageError(ValueError):
    """Raised when uploaded bytes are empty, corrupt, unsupported, or exceed pixel cap."""


class PayloadTooLargeError(ValueError):
    """Raised when uploaded file bytes exceed MAX_IMAGE_BYTES (15 MB)."""


def _ensure_heif_registered() -> None:
    global _HEIF_REGISTERED
    if _HEIF_REGISTERED:
        return
    try:
        import pillow_heif

        pillow_heif.register_heif_opener()
    except Exception:
        pass
    _HEIF_REGISTERED = True


def validate_batch_id(batch_id: str) -> str:
    clean = (batch_id or "").strip()
    if not BATCH_ID_RE.match(clean):
        raise ValueError("Invalid batch_id format.")
    return clean


def is_junk_filename(name: str) -> bool:
    base = (name or "").replace("\\", "/").rsplit("/", 1)[-1].strip()
    if not base:
        return True
    low = base.lower()
    if low in JUNK_FILENAMES or base.startswith("._"):
        return True
    return False


def classify_sd_filename(name: str) -> str:
    """Return 'junk', 'image', 'unsupported_raw_or_video', or 'unsupported'."""
    if is_junk_filename(name):
        return "junk"
    base = (name or "").replace("\\", "/").rsplit("/", 1)[-1].strip()
    if "." not in base:
        return "unsupported"
    ext = base.rsplit(".", 1)[-1].lower()
    if ext in ALLOWED_IMAGE_EXTENSIONS:
        return "image"
    if ext in UNSUPPORTED_RAW_OR_VIDEO_EXTENSIONS:
        return "unsupported_raw_or_video"
    return "unsupported"


def validate_source_filename(filename: str) -> str:
    """Validate a bare image filename (no path separators, traversal, or URL-unsafe chars)."""
    raw = (filename or "").strip()
    if not raw or len(raw) > 120:
        raise ValueError("source_filename must be 1..120 characters.")
    if any(ch in raw for ch in ("/", "\\", "%", "#", "?", "\x00")):
        raise ValueError("source_filename must be a bare filename without path or unsafe characters.")
    if raw in (".", "..") or ".." in raw or raw.startswith("."):
        raise ValueError("Invalid source_filename.")
    if "." not in raw:
        raise ValueError("source_filename must include a supported image file extension.")
    ext = raw.rsplit(".", 1)[-1].lower()
    if ext not in ALLOWED_IMAGE_EXTENSIONS:
        raise ValueError(f"Unsupported image extension '.{ext}'.")
    return raw


def validate_relative_path(relative_path: Optional[str]) -> str:
    """Validate optional slash-delimited relative path (e.g. 'DCIM/101CANON/IMG_0001.JPG')."""
    if not relative_path:
        return ""
    raw = str(relative_path).strip()
    if not raw:
        return ""
    if len(raw) > 256:
        raise ValueError("relative_path exceeds 256 characters.")
    if any(ch in raw for ch in ("\\", "%", "#", "?", "\x00")):
        raise ValueError("relative_path contains forbidden characters.")
    if raw.startswith("/") or raw.endswith("/"):
        raise ValueError("relative_path must not start or end with '/'.")
    segments = raw.split("/")
    if len(segments) > 6:
        raise ValueError("relative_path exceeds maximum depth of 6 segments.")
    for seg in segments:
        if not seg or seg in (".", "..") or ".." in seg:
            raise ValueError("relative_path contains invalid path segment.")
    return "/".join(segments)


def sanitize_gcs_leaf_name(basename: str) -> str:
    """Produce a flat, GCS- and Signed-URL-safe leaf stem (zero '%', '/', spaces, or leading dots)."""
    raw = (basename or "photo").strip()
    stem = raw.rsplit(".", 1)[0] if "." in raw else raw
    cleaned = _SAFE_LEAF_RE.sub("_", stem).strip("._-")
    if not cleaned:
        cleaned = "photo"
    return cleaned[:75]


def natural_sort_key(path_or_name: str) -> Tuple[Tuple[int, Any], ...]:
    """Natural alphanumeric sort key handling IMG_2 < IMG_10 and 100CANON/IMG_9999 < 101CANON/IMG_0001."""
    norm = (path_or_name or "").replace("\\", "/").strip().lower()
    parts = _NATURAL_SPLIT_RE.split(norm)
    key: List[Tuple[int, Any]] = []
    for p in parts:
        if not p:
            continue
        if p.isdigit():
            key.append((0, int(p)))
        else:
            key.append((1, p))
    return tuple(key)


def sort_and_filter_sd_manifest(entries: Sequence[Dict[str, Any]]) -> Dict[str, List[Dict[str, Any]]]:
    """Filter OS junk/RAW files and naturally sort accepted SD card images."""
    accepted: List[Dict[str, Any]] = []
    skipped_junk: List[Dict[str, Any]] = []
    skipped_unsupported: List[Dict[str, Any]] = []

    for item in entries:
        rel = str(item.get("relative_path") or item.get("source_filename") or "").replace("\\", "/").strip()
        base = str(item.get("source_filename") or rel.rsplit("/", 1)[-1]).strip()
        kind = classify_sd_filename(base)
        if kind == "junk":
            skipped_junk.append(dict(item))
        elif kind == "image":
            copy = dict(item)
            copy["source_filename"] = base
            copy["relative_path"] = rel or base
            accepted.append(copy)
        else:
            skipped_unsupported.append(dict(item))

    accepted.sort(key=lambda x: natural_sort_key(x.get("relative_path") or x.get("source_filename") or ""))
    for idx, photo in enumerate(accepted):
        photo["seq_index"] = idx

    return {
        "accepted": accepted,
        "skipped_junk": skipped_junk,
        "skipped_unsupported": skipped_unsupported,
    }


def compute_display_source_filenames(photos: Sequence[Dict[str, Any]]) -> Dict[int, str]:
    """
    Compute deterministic display_source_filename per seq_index.
    Uses bare basename by default; disambiguates colliding rollover basenames
    (e.g. DCIM/100CANON/IMG_0001.JPG vs DCIM/101CANON/IMG_0001.JPG -> 100CANON/IMG_0001.JPG).
    """
    counts: Dict[str, int] = {}
    for p in photos:
        base = str(p.get("source_filename") or "").strip()
        counts[base.lower()] = counts.get(base.lower(), 0) + 1

    result: Dict[int, str] = {}
    for p in photos:
        seq = int(p.get("seq_index", 0))
        base = str(p.get("source_filename") or "").strip()
        rel = str(p.get("relative_path") or "").replace("\\", "/").strip()
        if counts.get(base.lower(), 0) > 1 and "/" in rel:
            parts = [seg for seg in rel.split("/") if seg]
            if len(parts) >= 2:
                result[seq] = f"{parts[-2]}/{parts[-1]}"
            else:
                result[seq] = base
        else:
            result[seq] = base
    return result


def extract_exif_datetime_original(img: Image.Image) -> str:
    """
    Read ONLY EXIF Sub-IFD 0x8769 tag 36867 (DateTimeOriginal) — fallback tag 306.
    NEVER accesses GPS IFD 0x8825 (tag 34853).
    Returns ISO-8601 UTC string 'YYYY-MM-DDTHH:MM:SSZ' or '' if absent/unparseable.
    """
    try:
        exif = img.getexif()
        if not exif:
            return ""
        raw_val: Any = None
        try:
            exif_ifd = exif.get_ifd(0x8769)
            if isinstance(exif_ifd, dict):
                raw_val = exif_ifd.get(36867)
        except Exception:
            raw_val = None
        if not raw_val:
            raw_val = exif.get(306)
        if not raw_val:
            return ""
        if isinstance(raw_val, bytes):
            raw_str = raw_val.decode("ascii", errors="ignore").strip().strip("\x00")
        else:
            raw_str = str(raw_val).strip().strip("\x00")
        if not _EXIF_DT_RE.match(raw_str):
            return ""
        dt = datetime.strptime(raw_str, "%Y:%m:%d %H:%M:%S").replace(tzinfo=timezone.utc)
        return dt.strftime("%Y-%m-%dT%H:%M:%SZ")
    except Exception:
        return ""


def sanitize_sd_photo_bytes(
    raw_bytes: bytes,
    *,
    display_max_edge: int = 2048,
    original_quality: int = 92,
    display_quality: int = 88,
) -> Dict[str, Any]:
    """
    Validate raw image bytes, extract DateTimeOriginal ONLY, strip ALL EXIF/XMP/IPTC/GPS/ICC
    metadata via clean RGB pixel copy, and emit archival + display JPEG payloads in a single pass.
    """
    if not raw_bytes:
        raise InvalidImageError("Uploaded photo is empty.")
    if len(raw_bytes) > MAX_IMAGE_BYTES:
        raise PayloadTooLargeError(f"Photo exceeds maximum allowed size of {MAX_IMAGE_BYTES} bytes.")

    _ensure_heif_registered()
    Image.MAX_IMAGE_PIXELS = MAX_IMAGE_PIXELS

    sha256_hex = hashlib.sha256(raw_bytes).hexdigest()

    try:
        with Image.open(io.BytesIO(raw_bytes)) as opened:
            w0, h0 = opened.size
            if w0 <= 0 or h0 <= 0 or (w0 * h0) > MAX_IMAGE_PIXELS:
                raise InvalidImageError("Photo dimensions exceed maximum allowed 25 MP limit.")

            exif_captured_at = extract_exif_datetime_original(opened)

            transposed = ImageOps.exif_transpose(opened)
            rgb = transposed.convert("RGB")
            w, h = rgb.size
            if (w * h) > MAX_IMAGE_PIXELS:
                raise InvalidImageError("Photo dimensions exceed maximum allowed 25 MP limit.")

            # Copy pixels into a brand-new Image so img.info (XMP, IPTC, MakerNotes, ICC, comments) is empty.
            clean = Image.new("RGB", (w, h))
            clean.paste(rgb)

            orig_buf = io.BytesIO()
            clean.save(orig_buf, format="JPEG", quality=original_quality, exif=b"", icc_profile=None)
            original_jpeg = orig_buf.getvalue()

            disp = clean.copy()
            disp.thumbnail((display_max_edge, display_max_edge), Image.Resampling.LANCZOS)
            disp_buf = io.BytesIO()
            disp.save(disp_buf, format="JPEG", quality=display_quality, exif=b"", icc_profile=None)
            display_jpeg = disp_buf.getvalue()

            disp.close()
            clean.close()
            if rgb is not opened:
                rgb.close()
            if transposed is not opened and transposed is not rgb:
                transposed.close()
    except (PayloadTooLargeError, InvalidImageError):
        raise
    except Image.DecompressionBombError as exc:
        raise InvalidImageError("Photo exceeds maximum allowed 25 MP decompression limit.") from exc
    except Exception as exc:
        raise InvalidImageError(f"Invalid or corrupted image file: {type(exc).__name__}") from exc

    return {
        "original_bytes": original_jpeg,
        "display_bytes": display_jpeg,
        "width": w,
        "height": h,
        "sha256": sha256_hex,
        "exif_captured_at": exif_captured_at,
    }


def detect_exif_order_warnings(
    photos: Sequence[Dict[str, Any]],
    *,
    tolerance_seconds: int = 60,
) -> List[Dict[str, Any]]:
    """
    Compare consecutive non-dropped photos sorted by seq_index and flag any backward EXIF
    timestamp jump > tolerance_seconds without changing authoritative filename order.
    """
    ordered = sorted(
        [p for p in photos if not p.get("dropped")],
        key=lambda x: int(x.get("seq_index", 0)),
    )
    warnings: List[Dict[str, Any]] = []
    prev_dt: Optional[datetime] = None
    prev_photo: Optional[Dict[str, Any]] = None

    for p in ordered:
        raw_ts = str(p.get("exif_captured_at") or "").strip()
        if not raw_ts:
            continue
        try:
            curr_dt = datetime.fromisoformat(raw_ts.replace("Z", "+00:00"))
        except ValueError:
            continue
        if prev_dt is not None and prev_photo is not None:
            delta = (prev_dt - curr_dt).total_seconds()
            if delta > tolerance_seconds:
                warnings.append(
                    {
                        "seq_index": int(p.get("seq_index", 0)),
                        "source_filename": p.get("display_source_filename") or p.get("source_filename") or "",
                        "prev_seq_index": int(prev_photo.get("seq_index", 0)),
                        "prev_source_filename": prev_photo.get("display_source_filename")
                        or prev_photo.get("source_filename")
                        or "",
                        "exif_captured_at": raw_ts,
                        "prev_exif_captured_at": prev_photo.get("exif_captured_at") or "",
                        "message": (
                            f"Photo {p.get('display_source_filename') or p.get('source_filename')} "
                            f"was captured earlier than {prev_photo.get('display_source_filename') or prev_photo.get('source_filename')} "
                            "— filename order was kept; check whether two cameras or SD cards were mixed."
                        ),
                    }
                )
        prev_dt = curr_dt
        prev_photo = p

    return warnings
