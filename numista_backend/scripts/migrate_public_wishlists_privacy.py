"""DEC-022 Dry-Run Migration: Audit public_wishlists/* for owner_email removal and owner_uid backfill.

DRY-RUN ONLY in DEC-022 BUILD (zero live Firestore writes). Emits anonymized counts
and LF SHA8 manifest for CoS/Eric review before any future DEPLOY card.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
from typing import Any, Callable, Dict, Iterable, List, Optional


def plan_wishlist_privacy_migration(
    docs: Iterable[Any],
    uid_resolver: Optional[Callable[[str], Optional[str]]] = None,
) -> Dict[str, Any]:
    """Read-only planner over public_wishlists snapshots."""
    counts = {
        "total": 0,
        "has_owner_email": 0,
        "missing_owner_uid": 0,
        "resolved_uid": 0,
        "unresolved_uid": 0,
        "needs_update": 0,
    }
    candidates: List[Dict[str, Any]] = []

    for doc in docs:
        counts["total"] += 1
        data = doc.to_dict() if hasattr(doc, "to_dict") else dict(doc)
        doc_id = str(getattr(doc, "id", "") or data.get("token") or "")
        owner_email = str(data.get("owner_email") or "").strip().lower()
        owner_uid = str(data.get("owner_uid") or "").strip()

        has_email = bool(owner_email)
        missing_uid = not bool(owner_uid)
        if has_email:
            counts["has_owner_email"] += 1
        if missing_uid:
            counts["missing_owner_uid"] += 1

        resolved = owner_uid
        if missing_uid and owner_email and uid_resolver is not None:
            resolved = uid_resolver(owner_email) or ""
            if resolved:
                counts["resolved_uid"] += 1
            else:
                counts["unresolved_uid"] += 1
        elif missing_uid:
            counts["unresolved_uid"] += 1

        if has_email or missing_uid:
            counts["needs_update"] += 1
            candidates.append(
                {
                    "token_hash": hashlib.sha256(doc_id.encode("utf-8")).hexdigest()[:12],
                    "drop_owner_email": has_email,
                    "set_owner_uid": bool(resolved) and missing_uid,
                }
            )

    return {"mode": "dry-run", "counts": counts, "candidates": candidates}


def main() -> int:
    parser = argparse.ArgumentParser(description="DEC-022 public_wishlists privacy audit (dry-run only)")
    parser.add_argument("--dry-run", action="store_true", default=True)
    parser.add_argument("--out", default="")
    args = parser.parse_args()

    from firebase_admin import auth as firebase_auth
    from google.cloud import firestore

    db = firestore.Client(project=os.environ.get("GCP_PROJECT_ID", "studio-9101802118-8c9a8"))

    def _resolve_uid(email: str) -> Optional[str]:
        try:
            return firebase_auth.get_user_by_email(email).uid
        except Exception:
            return None

    docs = list(db.collection("public_wishlists").stream())
    report = plan_wishlist_privacy_migration(docs, uid_resolver=_resolve_uid)
    payload = json.dumps(report, indent=2, sort_keys=True) + "\n"
    sha8 = hashlib.sha256(payload.encode("utf-8")).hexdigest()[:8]
    print(f"Dry-run manifest SHA8={sha8}")
    print(json.dumps(report["counts"], indent=2))
    if args.out:
        Path(args.out).write_text(payload, encoding="utf-8", newline="\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
