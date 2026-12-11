"""
Numista.AI Photo-to-Account Inventory & Archive Pipeline (v2).

Dry-run-first, SHA8-pinned CLI pipeline for extracting collectibles from box/inbox
photographs, matching against live Firestore accounts using multi-data-point
evidence, archiving resized EXIF-stripped photo ZIPs to GCS, and staging
audited Firestore updates/additions with pre-write backup and 1-command rollback.
"""

from __future__ import annotations

import re

PACKAGE_VERSION = "2.0.0"
DEFAULT_PROJECT_ID = "studio-9101802118-8c9a8"
DEFAULT_STORAGE_BUCKET = "studio-9101802118-8c9a8.firebasestorage.app"

QR_PAYLOAD_PREFIX = "NUMISTA:BOX:"
QR_PAYLOAD_RE = re.compile(r"^NUMISTA:BOX:([A-Z0-9_-]{1,16})$")

VALID_ASSET_CLASSES = ("coin", "banknote", "medal", "stamp")
VALID_BUCKETS = ("EXACT_MATCH", "CLOSE_OR_AMBIGUOUS", "NOT_FOUND")
VALID_REVIEW_VERDICTS = ("APPROVE", "REJECT", "SELECT_DOC_ID", "ADD_NEW", "")

IMAGE_EXTENSIONS = {".jpg", ".jpeg", ".png", ".webp"}
