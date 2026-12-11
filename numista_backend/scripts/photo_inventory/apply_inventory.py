"""Dry-run-first executor for pinned-SHA8 photo inventory manifests."""

from __future__ import annotations

import base64
import csv
import datetime
import hashlib
import json
import re
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple, Union

from . import VALID_REVIEW_VERDICTS
from .archive_box import upload_box_archive_gcs
from .normalizers import build_notes_update, build_storage_location_update
from .stage_manifest import account_sha256

_PROTECTED_NO_TOUCH_KEYS = frozenset({
    "Mint Mark",
    "mint_mark",
    "mint",
    "is_demo",
    "is_demo_cleared",
})


def encode_firestore_value(val: Any) -> Any:
    """Losslessly serialize Firestore field types into JSON-safe structures."""
    from google.api_core.datetime_helpers import DatetimeWithNanoseconds
    from google.cloud import firestore

    if isinstance(val, DatetimeWithNanoseconds):
        return {
            "__fs_type__": "timestamp_ns",
            "iso": val.isoformat(),
            "nanosecond": getattr(val, "nanosecond", 0),
        }
    if isinstance(val, datetime.datetime):
        return {"__fs_type__": "datetime", "iso": val.isoformat()}
    if isinstance(val, firestore.GeoPoint):
        return {
            "__fs_type__": "geopoint",
            "latitude": val.latitude,
            "longitude": val.longitude,
        }
    if isinstance(val, firestore.DocumentReference):
        return {"__fs_type__": "docref", "path": val.path}
    if isinstance(val, (bytes, bytearray)):
        return {
            "__fs_type__": "bytes",
            "b64": base64.b64encode(bytes(val)).decode("ascii"),
        }
    if isinstance(val, dict):
        return {str(k): encode_firestore_value(v) for k, v in val.items()}
    if isinstance(val, list):
        return [encode_firestore_value(x) for x in val]
    return val


def decode_firestore_value(val: Any, db: Optional[Any] = None) -> Any:
    """Restore lossless Firestore field types encoded by encode_firestore_value."""
    from google.api_core.datetime_helpers import DatetimeWithNanoseconds
    from google.cloud import firestore

    if isinstance(val, list):
        return [decode_firestore_value(x, db=db) for x in val]
    if isinstance(val, dict):
        fst = val.get("__fs_type__")
        if fst == "timestamp_ns":
            dt = datetime.datetime.fromisoformat(val["iso"])
            ns = int(val.get("nanosecond", 0))
            return DatetimeWithNanoseconds(
                dt.year, dt.month, dt.day, dt.hour, dt.minute, dt.second,
                dt.microsecond, tzinfo=dt.tzinfo, nanosecond=ns,
            )
        if fst == "datetime":
            return datetime.datetime.fromisoformat(val["iso"])
        if fst == "geopoint":
            return firestore.GeoPoint(float(val["latitude"]), float(val["longitude"]))
        if fst == "docref":
            if db is None:
                raise ValueError("Firestore client required to decode DocumentReference")
            return db.document(val["path"])
        if fst == "bytes":
            return base64.b64decode(val["b64"].encode("ascii"))
        return {k: decode_firestore_value(v, db=db) for k, v in val.items()}
    return val


def _validate_manifest(manifest_path: Path, expected_sha8: Optional[str]) -> Tuple[Dict[str, Any], str]:
    raw = manifest_path.read_bytes()
    actual_sha8 = hashlib.sha256(raw).hexdigest()[:8]
    if actual_sha8 not in manifest_path.name:
        raise ValueError(
            f"ABORT: manifest content SHA8 ({actual_sha8}) does not match filename {manifest_path.name}."
        )
    if expected_sha8 is not None:
        if not re.fullmatch(r"[0-9a-f]{8}", expected_sha8) or expected_sha8 != actual_sha8:
            raise ValueError(
                f"ABORT: --sha8 ({expected_sha8}) missing or does not match manifest ({actual_sha8})."
            )
    return json.loads(raw.decode("utf-8")), actual_sha8


def _parse_approved_csv(csv_path: Path) -> Dict[str, Tuple[str, str]]:
    """
    Parse and strictly validate reviewer CSV verdicts.
    Returns mapping row_id -> (verdict, selected_doc_id).
    """
    verdicts: Dict[str, Tuple[str, str]] = {}
    with open(csv_path, encoding="utf-8-sig") as f:
        for row in csv.DictReader(f):
            row_id = str(row.get("row_id") or "").strip()
            verdict = str(row.get("Reviewer verdict (APPROVE/REJECT/SELECT_DOC_ID/ADD_NEW)") or "").strip().upper()
            sel = str(row.get("selected_doc_id") or "").strip()
            if verdict not in VALID_REVIEW_VERDICTS:
                raise ValueError(f"ABORT: unknown verdict {verdict!r} for row_id={row_id!r}")
            if verdict == "SELECT_DOC_ID" and not sel:
                raise ValueError(f"ABORT: SELECT_DOC_ID requires non-empty selected_doc_id for row_id={row_id!r}")
            verdicts[row_id] = (verdict, sel)
    return verdicts


def _resolve_gcs_uri(storage_bucket: str, email: str, rel_or_uri: str) -> str:
    if rel_or_uri.startswith("gs://"):
        return rel_or_uri
    return f"gs://{storage_bucket}/users/{email.strip()}/{rel_or_uri.lstrip('/')}"


def apply_inventory_manifest(
    manifest_path: Union[str, Path],
    email: str,
    *,
    approved_csv: Optional[Union[str, Path]] = None,
    sha8: Optional[str] = None,
    deploy_card: Optional[str] = None,
    write: bool = False,
    skip_gcs: bool = False,
    db: Optional[Any] = None,
    storage_client: Optional[Any] = None,
) -> Dict[str, Any]:
    """
    Execute or dry-run a pinned-SHA8 photo inventory manifest.
    Refuses --write unless --sha8, --deploy-card, --approved-csv, and target email
    SHA-256 all validate, and writes a pre-write backup before mutating Firestore.
    """
    mp = Path(manifest_path)
    manifest, actual_sha8 = _validate_manifest(mp, sha8 if write else None)

    if account_sha256(email) != manifest.get("target_account_sha256"):
        raise ValueError("ABORT: --email does not match manifest target_account_sha256.")

    verdicts: Optional[Dict[str, Tuple[str, str]]] = None
    if approved_csv is not None:
        verdicts = _parse_approved_csv(Path(approved_csv))

    if write:
        if not (deploy_card and re.fullmatch(r"DEC-\d{3,}", deploy_card)):
            raise ValueError("ABORT: --deploy-card DEC-### is required for --write.")
        if verdicts is None:
            raise ValueError("ABORT: --approved-csv is required for --write.")

    if db is None:
        from google.cloud import firestore
        db = firestore.Client(project=manifest["project_id"])

    user_ref = db.collection("users").document(email.strip())
    if not user_ref.get().exists:
        raise FileNotFoundError("ABORT: Target user document not found in Firestore.")

    updates_to_run: List[Tuple[str, str, Dict[str, Any], Dict[str, Any]]] = []
    creates_to_run: List[Tuple[str, str, str, Dict[str, Any]]] = []

    for u in manifest.get("updates", []):
        row_id = u["row_id"]
        if verdicts is not None:
            v, _ = verdicts.get(row_id, ("", ""))
            if v != "APPROVE":
                continue
        updates_to_run.append((row_id, u["collection"], u["doc_id"], u))

    for a in manifest.get("ambiguous", []):
        row_id = a["row_id"]
        if verdicts is None:
            continue
        v, sel = verdicts.get(row_id, ("", ""))
        if v == "SELECT_DOC_ID":
            # Parse "col/doc_id" or match against top3_candidates
            sel_col, sel_id = (sel.split("/", 1) if "/" in sel else ("", sel))
            matched_cand = None
            for cand in a.get("top3_candidates", []):
                if cand["doc_id"] == sel_id and (not sel_col or cand["collection"] == sel_col):
                    matched_cand = cand
                    break
            if not matched_cand:
                raise ValueError(f"ABORT: selected_doc_id {sel!r} is not in top3_candidates for {row_id}")
            updates_to_run.append((row_id, matched_cand["collection"], matched_cand["doc_id"], a))

    for c in manifest.get("creates", []):
        row_id = c["row_id"]
        if verdicts is not None:
            v, _ = verdicts.get(row_id, ("", ""))
            if v not in ("APPROVE", "ADD_NEW"):
                continue
        creates_to_run.append((row_id, c["collection"], c["doc_id"], c))

    summary: Dict[str, Any] = {
        "mode": "WRITE" if write else "DRY_RUN",
        "sha8": actual_sha8,
        "planned_updates": len(updates_to_run),
        "planned_creates": len(creates_to_run),
        "gcs_status": "DRY_RUN_SKIPPED",
        "backup_path": None,
        "backup_preserved_existing": False,
        "result_csv": None,
        "applied_updates": 0,
        "applied_creates": 0,
        "failed": 0,
    }

    if not write:
        return summary

    # 1. Pre-write backup snapshot (must succeed before ANY live write)
    ledger = manifest["box_ledger"]
    box_key = manifest["box_key"]
    box_label = manifest["box_label"]
    batch_label = manifest["batch_label"]
    resolved_gcs_uri = _resolve_gcs_uri(manifest["storage_bucket"], email, ledger["archive_gcs_uri"])

    updated_docs_before: List[Dict[str, Any]] = []
    for row_id, col, doc_id, _entry in updates_to_run:
        ref = user_ref.collection(col).document(doc_id)
        snap = ref.get()
        if not snap.exists:
            raise FileNotFoundError(f"ABORT: Target doc {col}/{doc_id} missing before backup.")
        updated_docs_before.append({
            "row_id": row_id,
            "collection": col,
            "doc_id": doc_id,
            "data": encode_firestore_value(snap.to_dict() or {}),
        })

    box_doc_ref = user_ref.collection("inventory_boxes").document(f"box_{box_key}")
    box_doc_snap = box_doc_ref.get()
    box_ledger_before = (
        {"exists": True, "data": encode_firestore_value(box_doc_snap.to_dict() or {})}
        if box_doc_snap.exists
        else {"exists": False, "data": None}
    )

    backup_path = mp.parent / f"INVENTORY_BACKUP_BOX{box_key}_{actual_sha8}_{deploy_card}.json"
    if backup_path.exists():
        existing_bk = json.loads(backup_path.read_text(encoding="utf-8"))
        if (
            existing_bk.get("manifest_sha8") != actual_sha8
            or existing_bk.get("deploy_card") != deploy_card
            or existing_bk.get("target_account_sha256") != manifest["target_account_sha256"]
        ):
            raise FileExistsError(
                f"ABORT: Existing backup {backup_path.name} does not match manifest/deploy-card/account."
            )
        summary["backup_preserved_existing"] = True
    else:
        backup_payload = {
            "schema_version": "photo_inventory_backup_v2",
            "target_account_sha256": manifest["target_account_sha256"],
            "project_id": manifest["project_id"],
            "manifest_sha8": actual_sha8,
            "deploy_card": deploy_card,
            "box_key": box_key,
            "created_at_utc": datetime.datetime.now(datetime.timezone.utc).isoformat(),
            "updated_docs_before": updated_docs_before,
            "created_docs": [
                {"row_id": row_id, "collection": col, "doc_id": doc_id}
                for row_id, col, doc_id, _ in creates_to_run
            ],
            "box_ledger_before": box_ledger_before,
        }
        backup_bytes = (json.dumps(backup_payload, indent=2, ensure_ascii=False) + "\n").encode("utf-8")
        with open(backup_path, "wb") as f:
            f.write(backup_bytes)
    summary["backup_path"] = str(backup_path)

    # 2. GCS Archive upload (if not skipped for emulator testing)
    if not skip_gcs:
        summary["gcs_status"] = upload_box_archive_gcs(
            ledger["archive_local_path"],
            resolved_gcs_uri,
            ledger["archive_sha256"],
            write=True,
            storage_client=storage_client,
        )
    else:
        summary["gcs_status"] = "SKIPPED_FLAG"

    now_iso = datetime.datetime.now(datetime.timezone.utc).isoformat()
    result_rows: List[List[str]] = []

    # 3. Apply updates idempotently against current live state
    matched_doc_ids: List[str] = []
    for row_id, col, doc_id, entry in updates_to_run:
        ref = user_ref.collection(col).document(doc_id)
        live_doc = ref.get().to_dict() or {}
        loc_diff = build_storage_location_update(live_doc, box_label)
        notes_diff = build_notes_update(live_doc, batch_label, box_label)
        patch: Dict[str, Any] = {
            **loc_diff,
            **notes_diff,
            "inventoryStatus": "INVENTORIED",
            "inventoried_batch": batch_label,
            "inventory_box": box_label,
            "inventoried_at": now_iso,
            "inventory_evidence_photos": entry.get("evidence_photos", []),
            "inventory_archive_gcs_uri": resolved_gcs_uri,
            "inventory_archive_sha256": ledger["archive_sha256"],
            "inventory_deploy_card": deploy_card,
            "inventory_manifest_sha8": actual_sha8,
        }
        # Belt-and-suspenders guard: never overwrite mint or demo flags on existing docs
        for k in _PROTECTED_NO_TOUCH_KEYS:
            patch.pop(k, None)
        try:
            ref.update(patch)
            matched_doc_ids.append(f"{col}/{doc_id}")
            summary["applied_updates"] += 1
            result_rows.append([row_id, col, doc_id, "UPDATED"])
        except Exception as exc:
            summary["failed"] += 1
            result_rows.append([row_id, col, doc_id, f"FAILED: {exc}"])

    # 4. Create approved NOT_FOUND documents (create-only, explicit is_demo=False)
    created_doc_ids: List[str] = []
    for row_id, col, doc_id, entry in creates_to_run:
        ref = user_ref.collection(col).document(doc_id)
        if ref.get().exists:
            result_rows.append([row_id, col, doc_id, "SKIPPED_ALREADY_EXISTS"])
            continue
        data = dict(entry.get("data") or {})
        data["inventory_archive_gcs_uri"] = resolved_gcs_uri
        data["inventoried_at"] = now_iso
        data["created_at"] = now_iso
        data["updated_at"] = now_iso
        data["inventory_deploy_card"] = deploy_card
        data["inventory_manifest_sha8"] = actual_sha8
        # Enforce GEM Minor #2 (firestore.rules:60-70)
        data["is_demo"] = False
        data["is_demo_cleared"] = False
        try:
            ref.create(data)
            created_doc_ids.append(f"{col}/{doc_id}")
            summary["applied_creates"] += 1
            result_rows.append([row_id, col, doc_id, "CREATED"])
        except Exception as exc:
            summary["failed"] += 1
            result_rows.append([row_id, col, doc_id, f"FAILED: {exc}"])

    # 5. Write per-box storage accounting ledger
    ledger_doc = {
        "box_key": box_key,
        "box_label": box_label,
        "batch_label": batch_label,
        "archive_gcs_uri": resolved_gcs_uri,
        "archive_sha256": ledger["archive_sha256"],
        "archive_bytes": int(ledger["archive_bytes"]),
        "original_bytes": int(ledger["original_bytes"]),
        "photo_count": int(ledger["photo_count"]),
        "matched_doc_ids": matched_doc_ids,
        "created_doc_ids": created_doc_ids,
        "deploy_card": deploy_card,
        "manifest_sha8": actual_sha8,
        "updated_at": now_iso,
    }
    box_doc_ref.set(ledger_doc)

    result_path = mp.parent / f"INVENTORY_RESULT_BOX{box_key}_{actual_sha8}_{deploy_card}.csv"
    with open(result_path, "w", newline="\n", encoding="utf-8") as f:
        w = csv.writer(f, lineterminator="\n")
        w.writerow(["row_id", "collection", "doc_id", "result"])
        w.writerows(result_rows)
    summary["result_csv"] = str(result_path)
    return summary
