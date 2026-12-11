"""Deterministic EXIF-stripped resized JPEG ZIP archiver and GCS uploader."""

from __future__ import annotations

import hashlib
import io
import json
import zipfile
from pathlib import Path
from typing import Any, List, Optional, Sequence, Tuple, Union

from PIL import Image, ImageOps

from . import DEFAULT_STORAGE_BUCKET, IMAGE_EXTENSIONS
from .normalizers import canonicalize_box_id
from .schemas import ArchivePhotoEntry, BoxArchiveIndex
from .segment_inbox import read_capture_timestamp

_FIXED_ZIP_DT = (1980, 1, 1, 0, 0, 0)


def _resize_strip_exif_jpeg(
    image_path: Path,
    max_edge: int = 2048,
    quality: int = 82,
) -> Tuple[bytes, Tuple[int, int], Tuple[int, int]]:
    """
    EXIF-transpose image, resize down to max_edge (never upscale), and save as
    progressive optimized JPEG WITHOUT exif= so GPS/camera EXIF is stripped from
    cloud archives while local originals remain untouched.
    """
    with Image.open(image_path) as im:
        im = ImageOps.exif_transpose(im).convert("RGB")
        orig_size = im.size
        w, h = orig_size
        longest = max(w, h)
        if longest > max_edge:
            scale = max_edge / float(longest)
            new_size = (max(1, int(round(w * scale))), max(1, int(round(h * scale))))
            im = im.resize(new_size, Image.Resampling.LANCZOS)
        else:
            new_size = orig_size

        buf = io.BytesIO()
        # Omit exif= intentionally (GEM Advisory): strips GPS/camera metadata
        im.save(buf, format="JPEG", quality=quality, optimize=True, progressive=True)
        return buf.getvalue(), orig_size, new_size


def _write_deterministic_zip_entry(zf: zipfile.ZipFile, member_name: str, data: bytes) -> None:
    zi = zipfile.ZipInfo(filename=member_name, date_time=_FIXED_ZIP_DT)
    zi.compress_type = zipfile.ZIP_DEFLATED
    zi.external_attr = 0o644 << 16
    zf.writestr(zi, data, compress_type=zipfile.ZIP_DEFLATED)


def build_box_archive_zip(
    box_dir: Union[str, Path],
    box_id: str,
    batch_label: str,
    out_dir: Union[str, Path],
    photo_filenames: Optional[Sequence[str]] = None,
    max_edge: int = 2048,
    quality: int = 82,
) -> Tuple[Path, BoxArchiveIndex, str]:
    """
    Create a deterministic ZIP_DEFLATED archive containing EXIF-stripped resized JPEGs
    and box_<key>_index.json. Filename includes zip_sha8 for immutability.

    Returns:
      (zip_path, BoxArchiveIndex, full_zip_sha256)
    """
    folder = Path(box_dir)
    if not folder.is_dir():
        raise FileNotFoundError(f"Box directory not found: {folder}")

    box_key, box_label = canonicalize_box_id(box_id)
    if photo_filenames is not None:
        photos = sorted([folder / name for name in photo_filenames], key=lambda p: p.name.lower())
    else:
        photos = sorted(
            [p for p in folder.iterdir() if p.is_file() and p.suffix.lower() in IMAGE_EXTENSIONS],
            key=lambda p: p.name.lower(),
        )
    if not photos:
        raise ValueError(f"No photos to archive in {folder}")

    entries: List[ArchivePhotoEntry] = []
    member_bytes: List[Tuple[str, bytes]] = []
    total_orig = 0
    total_resized = 0

    for p in photos:
        orig_bytes = p.stat().st_size
        dt, _ = read_capture_timestamp(p)
        jpeg_bytes, (ow, oh), (rw, rh) = _resize_strip_exif_jpeg(p, max_edge=max_edge, quality=quality)
        member_name = f"photos/{p.stem}.jpg"
        total_orig += orig_bytes
        total_resized += len(jpeg_bytes)
        member_bytes.append((member_name, jpeg_bytes))
        entries.append(
            ArchivePhotoEntry(
                archive_member=member_name,
                source_filename=p.name,
                captured_at=dt.isoformat(),
                original_bytes=orig_bytes,
                resized_bytes=len(jpeg_bytes),
                original_width=ow,
                original_height=oh,
                resized_width=rw,
                resized_height=rh,
                sha256=hashlib.sha256(jpeg_bytes).hexdigest(),
            )
        )

    index_obj = BoxArchiveIndex(
        box_key=box_key,
        box_label=box_label,
        batch_label=batch_label,
        photo_count=len(entries),
        total_original_bytes=total_orig,
        total_resized_bytes=total_resized,
        exif_stripped=True,
        max_edge_px=max_edge,
        jpeg_quality=quality,
        photos=entries,
    )
    index_name = f"box_{box_key}_index.json"
    index_bytes = (json.dumps(index_obj.model_dump(), indent=2, ensure_ascii=False) + "\n").encode("utf-8")

    # Build deterministic ZIP in memory first so filename embeds exact zip_sha8
    mem = io.BytesIO()
    with zipfile.ZipFile(mem, mode="w", compression=zipfile.ZIP_DEFLATED) as zf:
        _write_deterministic_zip_entry(zf, index_name, index_bytes)
        for m_name, m_data in sorted(member_bytes, key=lambda x: x[0]):
            _write_deterministic_zip_entry(zf, m_name, m_data)

    zip_bytes = mem.getvalue()
    zip_sha256 = hashlib.sha256(zip_bytes).hexdigest()
    zip_sha8 = zip_sha256[:8]

    out = Path(out_dir)
    out.mkdir(parents=True, exist_ok=True)
    zip_path = out / f"box_{box_key}_{zip_sha8}.zip"
    with open(zip_path, "wb") as f:
        f.write(zip_bytes)

    return zip_path, index_obj, zip_sha256


def upload_box_archive_gcs(
    zip_path: Union[str, Path],
    gcs_uri: str,
    expected_sha256: str,
    *,
    write: bool = False,
    storage_client: Optional[Any] = None,
) -> str:
    """
    Upload deterministic ZIP archive to GCS.
    Refuses upload unless write=True. Uses if_generation_match=0 and skips if blob
    already exists with matching sha256 metadata.
    """
    if not write:
        return "DRY_RUN_SKIPPED"
    if not gcs_uri.startswith("gs://"):
        raise ValueError(f"Invalid GCS URI: {gcs_uri}")

    zp = Path(zip_path)
    raw = zp.read_bytes()
    actual_sha = hashlib.sha256(raw).hexdigest()
    if actual_sha != expected_sha256:
        raise ValueError(f"ZIP sha256 mismatch: expected {expected_sha256}, got {actual_sha}")

    bucket_name, blob_path = gcs_uri[5:].split("/", 1)
    if storage_client is None:
        from google.cloud import storage as gcs
        storage_client = gcs.Client()

    bucket = storage_client.bucket(bucket_name or DEFAULT_STORAGE_BUCKET)
    blob = bucket.blob(blob_path)
    if blob.exists():
        blob.reload()
        existing_sha = (blob.metadata or {}).get("sha256", "")
        if existing_sha == actual_sha:
            return "EXISTS_MATCHING_SHA256"
        raise FileExistsError(f"GCS object already exists with different metadata at {gcs_uri}")

    blob.metadata = {"sha256": actual_sha}
    blob.upload_from_string(raw, content_type="application/zip", if_generation_match=0)
    return "UPLOADED"
