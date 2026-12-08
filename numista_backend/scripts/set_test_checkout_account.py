"""
Admin-only, allowlist-guarded, audited utility to toggle `exclude_from_founding_beta`
for a designated non-beta test checkout account (PAID-CHECKOUT-FIX Plan A §1.3 / R5-01).

Safety invariants:
- Dry-run by default (`--execute` is required to write to Firestore).
- Refuses to modify any UID not explicitly listed in `TEST_CHECKOUT_ALLOWLIST_UIDS`
  (comma-separated env var). Real beta users can never be toggled by mistake.
- Requires `--confirm-uid <UID>` matching `--uid <UID>` when `--execute` is set.
- Writes ONLY `exclude_from_founding_beta` + `updated_at` on `users/{uid}` and appends
  an immutable audit record to `admin_audit_log`.
- Never prints or logs secrets or credentials.
"""

from __future__ import annotations

import argparse
import os
import sys
from datetime import datetime, timezone
from typing import Any, Dict, Iterable, Optional, Set


def parse_allowlist(raw: Optional[str]) -> Set[str]:
    if not raw:
        return set()
    return {item.strip() for item in raw.split(",") if item.strip()}


def parse_bool_flag(raw: str) -> bool:
    clean = (raw or "").strip().lower()
    if clean in ("true", "1", "yes"):
        return True
    if clean in ("false", "0", "no"):
        return False
    raise ValueError(f"Invalid boolean value for --value: {raw!r} (use true or false)")


def set_exclude_from_founding_beta(
    db: Any,
    *,
    uid: str,
    value: bool,
    reason: str,
    actor: str,
    allowlist_uids: Iterable[str],
    execute: bool = False,
    confirm_uid: Optional[str] = None,
) -> Dict[str, Any]:
    clean_uid = (uid or "").strip()
    if not clean_uid or "@" in clean_uid:
        raise ValueError("uid must be a non-empty Firebase Auth UID (never an email)")
    clean_reason = (reason or "").strip()
    if not clean_reason:
        raise ValueError("reason must be non-empty")

    allowed = {u.strip() for u in allowlist_uids if u and u.strip()}
    if clean_uid not in allowed:
        raise PermissionError(
            "Target UID is not in TEST_CHECKOUT_ALLOWLIST_UIDS; refusing to modify account."
        )

    user_ref = db.collection("users").document(clean_uid)
    snap = user_ref.get()
    existing = (snap.to_dict() or {}) if snap.exists else {}
    old_value = existing.get("exclude_from_founding_beta")
    now_iso = datetime.now(timezone.utc).isoformat()

    result = {
        "mode": "execute" if execute else "dry_run",
        "target_uid": clean_uid,
        "field": "exclude_from_founding_beta",
        "old_value": old_value,
        "new_value": bool(value),
        "reason": clean_reason,
        "actor": (actor or "admin-cli").strip(),
        "timestamp_utc": now_iso,
        "written": False,
    }

    if not execute:
        return result

    if (confirm_uid or "").strip() != clean_uid:
        raise ValueError("--confirm-uid must exactly match --uid when --execute is set")

    user_ref.set(
        {
            "exclude_from_founding_beta": bool(value),
            "updated_at": now_iso,
        },
        merge=True,
    )
    audit_entry = {
        "action": "set_exclude_from_founding_beta",
        "actor": result["actor"],
        "target_uid": clean_uid,
        "field": "exclude_from_founding_beta",
        "old_value": old_value,
        "new_value": bool(value),
        "reason": clean_reason,
        "timestamp_utc": now_iso,
    }
    db.collection("admin_audit_log").add(audit_entry)
    result["written"] = True
    return result


def main(argv: Optional[list[str]] = None) -> int:
    parser = argparse.ArgumentParser(
        description="Toggle exclude_from_founding_beta on an allowlisted test checkout UID."
    )
    parser.add_argument("--uid", required=True, help="Target Firebase Auth UID (must be allowlisted)")
    parser.add_argument("--value", required=True, help="true or false")
    parser.add_argument("--reason", required=True, help="Audit reason for this change")
    parser.add_argument("--actor", default=os.environ.get("USER") or os.environ.get("USERNAME") or "admin-cli")
    parser.add_argument("--execute", action="store_true", help="Write to Firestore (default is dry-run)")
    parser.add_argument("--confirm-uid", default="", help="Must match --uid when --execute is set")
    args = parser.parse_args(argv)

    allowlist = parse_allowlist(os.environ.get("TEST_CHECKOUT_ALLOWLIST_UIDS"))
    bool_val = parse_bool_flag(args.value)

    # Lazy import so unit tests can import helpers without live Firebase Admin init
    sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    from tier_gatekeeper import db  # noqa: E402

    res = set_exclude_from_founding_beta(
        db,
        uid=args.uid,
        value=bool_val,
        reason=args.reason,
        actor=args.actor,
        allowlist_uids=allowlist,
        execute=args.execute,
        confirm_uid=args.confirm_uid,
    )
    print(f"[{res['mode'].upper()}] uid={res['target_uid']} exclude_from_founding_beta: {res['old_value']} -> {res['new_value']} (written={res['written']})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
