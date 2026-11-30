"""Server-side image EXIF/GPS/XMP/IPTC metadata sanitizer (DEC-022 Item 1).

Decodes uploaded or stored image bytes via Pillow (with pillow_heif registered
when installed), applies ImageOps.exif_transpose() for orientation, reconstructs
clean pixel-only images, and verifies on re-open that zero EXIF/GPS/metadata
tags survive. Fails closed with ValueError on corrupt/oversized/unsafe payloads.
"""

from __future__ import annotations

import io
from typing import Any, Dict, Optional, Tuple

from PIL import Image, ImageOps

try:
    from pillow_heif import register_heif_opener

    register_heif_opener()
except ImportError:
    pass

MAX_IMAGE_UPLOAD_BYTES = 15 * 1024 * 1024  # 15 MB raw upload ceiling
MAX_SANITIZER_PIXELS = 25_000_000  # Decompression-bomb pixel cap

_SENSITIVE_INFO_KEYS = {
    "exif",
    "gps",
    "xmp",
    "xml:com.adobe.xmp",
    "iptc",
    "icc_profile",
    "photoshop",
    "app1",
    "app13",
    "parameters",
    "raw profile type exif",
    "raw profile type xmp",
    "raw profile type iptc",
}


def inspect_image_metadata(raw_bytes: bytes) -> Dict[str, Any]:
    """Read-only inspection of image metadata for dry-run privacy audits."""
    if not raw_bytes:
        raise ValueError("Empty image payload")
    Image.MAX_IMAGE_PIXELS = MAX_SANITIZER_PIXELS
    with Image.open(io.BytesIO(raw_bytes)) as im:
        fmt = (im.format or "").upper()
        exif = im.getexif()
        exif_keys = list(exif.keys()) if exif else []
        has_gps = 0x8825 in exif_keys
        if not has_gps and exif and hasattr(exif, "get_ifd"):
            try:
                gps_ifd = exif.get_ifd(0x8825)
                has_gps = bool(gps_ifd)
            except Exception:
                has_gps = False
        info_keys = sorted(str(k) for k in im.info.keys())
        sensitive_info = [k for k in info_keys if k.lower() in _SENSITIVE_INFO_KEYS]
        return {
            "format": fmt,
            "has_exif": bool(exif_keys),
            "has_gps": bool(has_gps),
            "exif_tag_ids": exif_keys,
            "info_keys": info_keys,
            "has_sensitive_metadata": bool(exif_keys or has_gps or sensitive_info),
        }


def strip_image_metadata(
    raw_bytes: bytes,
    content_type: Optional[str] = None,
    *,
    force_jpeg: bool = False,
    jpeg_quality: int = 90,
) -> Tuple[bytes, str]:
    """Decode image bytes, strip all EXIF/GPS/XMP/IPTC/text metadata, and verify clean output.

    Raises ValueError on empty, oversized (>15 MB), decompression-bomb, or corrupt inputs.
    """
    if not raw_bytes:
        raise ValueError("Empty image payload")
    if len(raw_bytes) > MAX_IMAGE_UPLOAD_BYTES:
        raise ValueError(
            f"Image exceeds maximum allowed size of {MAX_IMAGE_UPLOAD_BYTES} bytes"
        )

    Image.MAX_IMAGE_PIXELS = MAX_SANITIZER_PIXELS
    try:
        src = Image.open(io.BytesIO(raw_bytes))
        src_format = (src.format or "").upper()
        transposed = ImageOps.exif_transpose(src)
        transposed.load()
    except Exception as exc:
        raise ValueError(f"Invalid or corrupt image payload: {exc}") from exc

    ct_lower = (content_type or "").split(";")[0].strip().lower()
    if force_jpeg or src_format in {"HEIF", "HEIC", "JPEG", "JPG", "MPO"}:
        target_format = "JPEG"
        out_mime = "image/jpeg"
        clean_mode = "RGB"
    elif src_format == "PNG" or ct_lower == "image/png":
        target_format = "PNG"
        out_mime = "image/png"
        clean_mode = "RGBA" if transposed.mode in {"RGBA", "LA", "P"} else "RGB"
    elif src_format == "WEBP" or ct_lower == "image/webp":
        target_format = "WEBP"
        out_mime = "image/webp"
        clean_mode = "RGBA" if transposed.mode in {"RGBA", "LA", "P"} else "RGB"
    else:
        target_format = "JPEG"
        out_mime = "image/jpeg"
        clean_mode = "RGB"

    if transposed.mode != clean_mode:
        transposed = transposed.convert(clean_mode)

    # Reconstruct pixel-only image so no latent info/EXIF/XMP/text chunks carry over.
    clean_img = Image.frombytes(clean_img_mode := transposed.mode, transposed.size, transposed.tobytes())
    assert clean_img_mode in {"RGB", "RGBA"}

    out_buf = io.BytesIO()
    if target_format == "JPEG":
        clean_img.save(out_buf, format="JPEG", quality=jpeg_quality, exif=b"")
    elif target_format == "PNG":
        clean_img.save(out_buf, format="PNG", pnginfo=None, optimize=True)
    else:
        clean_img.save(out_buf, format="WEBP", quality=jpeg_quality, exif=b"")

    out_bytes = out_buf.getvalue()

    # Fail closed: re-open and assert zero EXIF / GPS / sensitive metadata remain.
    verify = inspect_image_metadata(out_bytes)
    if verify["has_sensitive_metadata"]:
        raise ValueError(
            f"Metadata sanitization verification failed: {verify}"
        )

    return out_bytes, out_mime
