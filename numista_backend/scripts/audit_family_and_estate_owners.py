"""DEC-022 Dry-Run Audit: Verify family_groups/* and estate_reports/* owner/member fields.

Ensures zero legitimate owners will be locked out before deploying DEC-022's
tightened Firestore rules (Gemini Must-Fix #3). Zero Firestore writes.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
from typing import Any, Dict, Iterable, List


def audit_owner_fields(
    family_docs: Iterable[Any],
    estate_docs: Iterable[Any],
) -> Dict[str, Any]:
    """Read-only owner-field audit across family_groups/* and estate_reports/*."""
    family_summary = {"total": 0, "has_owner_uid": 0, "has_primary_owner_uid": 0, "has_members": 0, "orphaned": 0}
    estate_summary = {"total": 0, "has_owner_uid": 0, "has_owner_email_only": 0, "has_members": 0, "orphaned": 0}
    orphaned_hashes: List[Dict[str, str]] = []

    for doc in family_docs:
        family_summary["total"] += 1
        data = doc.to_dict() if hasattr(doc, "to_dict") else dict(doc)
        doc_id = str(getattr(doc, "id", "") or "")
        has_uid = bool(str(data.get("owner_uid") or "").strip())
        has_primary = bool(str(data.get("primary_owner_uid") or "").strip())
        has_members = isinstance(data.get("members"), list) and len(data.get("members")) > 0
        if has_uid:
            family_summary["has_owner_uid"] += 1
        if has_primary:
            family_summary["has_primary_owner_uid"] += 1
        if has_members:
            family_summary["has_members"] += 1
        if not (has_uid or has_primary):
            family_summary["orphaned"] += 1
            orphaned_hashes.append({"collection": "family_groups", "id_hash": hashlib.sha256(doc_id.encode()).hexdigest()[:12]})

    for doc in estate_docs:
        estate_summary["total"] += 1
        data = doc.to_dict() if hasattr(doc, "to_dict") else dict(doc)
        doc_id = str(getattr(doc, "id", "") or data.get("token") or "")
        has_uid = bool(str(data.get("owner_uid") or "").strip())
        has_email = bool(str(data.get("owner_email") or "").strip())
        has_members = isinstance(data.get("members"), list) and len(data.get("members")) > 0
        if has_uid:
            estate_summary["has_owner_uid"] += 1
        elif has_email:
            estate_summary["has_owner_email_only"] += 1
        if has_members:
            estate_summary["has_members"] += 1
        if not has_uid:
            estate_summary["orphaned"] += 1
            orphaned_hashes.append({"collection": "estate_reports", "id_hash": hashlib.sha256(doc_id.encode()).hexdigest()[:12]})

    return {
        "mode": "dry-run",
        "family_groups": family_summary,
        "estate_reports": estate_summary,
        "orphaned_hashes": orphaned_hashes,
    }


def main() -> int:
    parser = argparse.ArgumentParser(description="DEC-022 family_groups & estate_reports owner audit (dry-run only)")
    parser.add_argument("--dry-run", action="store_true", default=True)
    parser.add_argument("--out", default="")
    args = parser.parse_args()

    from google.cloud import firestore

    db = firestore.Client(project=os.environ.get("GCP_PROJECT_ID", "studio-9101802118-8c9a8"))
    family_docs = list(db.collection("family_groups").stream())
    estate_docs = list(db.collection("estate_reports").stream())
    report = audit_owner_fields(family_docs, estate_docs)
    payload = json.dumps(report, indent=2, sort_keys=True) + "\n"
    sha8 = hashlib.sha256(payload.encode("utf-8")).hexdigest()[:8]
    print(f"Dry-run manifest SHA8={sha8}")
    print(json.dumps({"family_groups": report["family_groups"], "estate_reports": report["estate_reports"]}, indent=2))
    if args.out:
        Path(args.out).write_text(payload, encoding="utf-8", newline="\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
