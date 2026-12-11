"""1-command rollback script restoring pre-write Firestore state from backup JSON."""

from __future__ import annotations

import json
import re
from pathlib import Path
from typing import Any, Dict, List, Optional, Union

from .apply_inventory import decode_firestore_value
from .stage_manifest import account_sha256


def restore_from_backup(
    backup_path: Union[str, Path],
    email: str,
    *,
    deploy_card: Optional[str] = None,
    write: bool = False,
    delete_archive: bool = False,
    db: Optional[Any] = None,
    storage_client: Optional[Any] = None,
) -> Dict[str, Any]:
    """
    Restore modified documents to their exact pre-write snapshot, delete newly created
    documents stamped with matching inventory_manifest_sha8 + inventory_deploy_card,
    and restore/remove inventory_boxes/box_<key>.
    """
    bp = Path(backup_path)
    backup = json.loads(bp.read_text(encoding="utf-8"))

    if account_sha256(email) != backup.get("target_account_sha256"):
        raise ValueError("ABORT: --email does not match backup target_account_sha256.")

    if write:
        if not (deploy_card and re.fullmatch(r"DEC-\d{3,}", deploy_card)):
            raise ValueError("ABORT: --deploy-card DEC-### is required for --write.")
        if deploy_card != backup.get("deploy_card"):
            raise ValueError(
                f"ABORT: --deploy-card ({deploy_card}) does not match backup deploy_card ({backup.get('deploy_card')})."
            )

    if db is None:
        from google.cloud import firestore
        db = firestore.Client(project=backup["project_id"])

    from google.cloud import firestore as fs_mod

    user_ref = db.collection("users").document(email.strip())
    updated_before: List[Dict[str, Any]] = backup.get("updated_docs_before", [])
    created_docs: List[Dict[str, Any]] = backup.get("created_docs", [])
    box_key = backup["box_key"]
    expected_sha8 = backup["manifest_sha8"]
    expected_card = backup["deploy_card"]

    summary: Dict[str, Any] = {
        "mode": "WRITE" if write else "DRY_RUN",
        "planned_restores": len(updated_before),
        "planned_deletes": len(created_docs),
        "restored": 0,
        "deleted": 0,
        "ledger_restored": False,
        "archive_deleted": False,
    }
    if not write:
        return summary

    # 1. Restore updated documents losslessly (set full pre-write dict)
    for entry in updated_before:
        col = entry["collection"]
        doc_id = entry["doc_id"]
        orig_data = decode_firestore_value(entry["data"], db=db)
        ref = user_ref.collection(col).document(doc_id)
        ref.set(orig_data)
        summary["restored"] += 1

    # 2. Delete newly created documents ONLY if stamped with this manifest_sha8 + deploy_card
    for entry in created_docs:
        col = entry["collection"]
        doc_id = entry["doc_id"]
        ref = user_ref.collection(col).document(doc_id)
        snap = ref.get()
        if not snap.exists:
            continue
        cur = snap.to_dict() or {}
        if (
            cur.get("inventory_manifest_sha8") == expected_sha8
            and cur.get("inventory_deploy_card") == expected_card
        ):
            ref.delete()
            summary["deleted"] += 1

    # 3. Restore or remove inventory_boxes/box_<key>
    box_doc_ref = user_ref.collection("inventory_boxes").document(f"box_{box_key}")
    box_before = backup.get("box_ledger_before", {})
    archive_uri = ""
    cur_box_snap = box_doc_ref.get()
    if cur_box_snap.exists:
        archive_uri = str((cur_box_snap.to_dict() or {}).get("archive_gcs_uri", ""))

    if box_before.get("exists"):
        box_doc_ref.set(decode_firestore_value(box_before["data"], db=db))
    elif cur_box_snap.exists:
        box_doc_ref.delete()
    summary["ledger_restored"] = True

    # 4. GCS ZIP is preserved by default unless --delete-archive is explicitly requested
    if delete_archive and archive_uri.startswith("gs://"):
        if storage_client is None:
            from google.cloud import storage as gcs
            storage_client = gcs.Client()
        bucket_name, blob_path = archive_uri[5:].split("/", 1)
        blob = storage_client.bucket(bucket_name).blob(blob_path)
        if blob.exists():
            blob.delete()
            summary["archive_deleted"] = True

    _ = fs_mod
    return summary
