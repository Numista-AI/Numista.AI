"""DEC-022 Dry-Run Audit: Inspect existing stored user & reference photos for EXIF/GPS/_original leaks.

DRY-RUN ONLY by default (zero GCS writes). Produces a JSON manifest and LF SHA8
without leaking PII or raw emails in shared summary output.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from pathlib import Path
from typing import Any, Dict, List

BACKEND_DIR = Path(__file__).resolve().parents[1]
if str(BACKEND_DIR) not in sys.path:
    sys.path.insert(0, str(BACKEND_DIR))

from services.image_sanitizer import inspect_image_metadata, strip_image_metadata

DEFAULT_BUCKET = "numista-uploads-studio-9101802118-8c9a8"
PREFIXES = ("users/", "reference/")


def audit_bucket_blobs(
    blobs: List[Any],
    *,
    apply_strip: bool = False,
    archive_bucket: Any = None,
    run_id: str = "dry-run",
) -> Dict[str, Any]:
    """Audit (and only if apply_strip=True, archive + strip) GCS blob objects."""
    findings: List[Dict[str, Any]] = []
    counts = {
        "scanned": 0,
        "exif_present": 0,
        "gps_present": 0,
        "original_copies": 0,
        "public_reference_with_exif": 0,
        "decode_errors": 0,
        "stripped_written": 0,
    }

    for blob in blobs:
        name = str(getattr(blob, "name", "") or "")
        if not name:
            continue
        counts["scanned"] += 1
        is_original = "_original." in name.lower()
        if is_original:
            counts["original_copies"] += 1

        path_hash = hashlib.sha256(name.encode("utf-8")).hexdigest()[:12]
        entry: Dict[str, Any] = {
            "path_hash": path_hash,
            "is_reference": name.startswith("reference/"),
            "is_original": is_original,
            "has_exif": False,
            "has_gps": False,
            "action": "clean",
        }

        try:
            raw_bytes = blob.download_as_bytes()
            meta = inspect_image_metadata(raw_bytes)
            entry["has_exif"] = meta["has_exif"]
            entry["has_gps"] = meta["has_gps"]
            if meta["has_exif"]:
                counts["exif_present"] += 1
            if meta["has_gps"]:
                counts["gps_present"] += 1
            if entry["is_reference"] and meta["has_sensitive_metadata"]:
                counts["public_reference_with_exif"] += 1

            if meta["has_sensitive_metadata"] or is_original:
                entry["action"] = "strip_candidate" if not apply_strip else "stripped"
                if apply_strip:
                    if archive_bucket is not None:
                        archive_blob = archive_bucket.blob(
                            f"dec022-photo-backup/{run_id}/{path_hash}"
                        )
                        archive_blob.upload_from_string(raw_bytes)
                    if not is_original and meta["has_sensitive_metadata"]:
                        clean_bytes, clean_mime = strip_image_metadata(raw_bytes)
                        blob.upload_from_string(clean_bytes, content_type=clean_mime)
                        counts["stripped_written"] += 1
        except Exception as exc:
            counts["decode_errors"] += 1
            entry["action"] = f"error:{type(exc).__name__}"

        if entry["action"] != "clean":
            findings.append(entry)

    return {"mode": "apply" if apply_strip else "dry-run", "counts": counts, "findings": findings}


def main() -> int:
    parser = argparse.ArgumentParser(description="DEC-022 photo EXIF/GPS audit (dry-run by default)")
    parser.add_argument("--dry-run", action="store_true", default=True)
    parser.add_argument("--bucket", default=DEFAULT_BUCKET)
    parser.add_argument("--out", default="")
    args = parser.parse_args()

    from google.cloud import storage

    client = storage.Client(project=os.environ.get("GCP_PROJECT_ID", "studio-9101802118-8c9a8"))
    bucket = client.bucket(args.bucket)
    blobs: List[Any] = []
    for prefix in PREFIXES:
        blobs.extend(client.list_blobs(bucket, prefix=prefix))

    report = audit_bucket_blobs(blobs, apply_strip=False)
    payload = json.dumps(report, indent=2, sort_keys=True) + "\n"
    sha8 = hashlib.sha256(payload.encode("utf-8")).hexdigest()[:8]
    print(f"Dry-run manifest SHA8={sha8}")
    print(json.dumps(report["counts"], indent=2))
    if args.out:
        Path(args.out).write_text(payload, encoding="utf-8", newline="\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
