"""Pinned LF manifest, review CSV, and audit Markdown generator."""

from __future__ import annotations

import csv
import datetime
import hashlib
import json
import uuid
from pathlib import Path
from typing import Any, Dict, List, Tuple, Union

from . import DEFAULT_PROJECT_ID, DEFAULT_STORAGE_BUCKET
from .schemas import (
    BoxArchiveIndex,
    BoxExtractionResult,
    BoxLedgerEntry,
    InventoryManifest,
    ManifestCreateEntry,
    ManifestUpdateEntry,
    MatchDecision,
)


def account_sha256(email: str) -> str:
    return hashlib.sha256(email.strip().lower().encode("utf-8")).hexdigest()


def deterministic_new_doc_id(box_key: str, decision: MatchDecision) -> str:
    seed = "|".join([
        box_key,
        str(decision.item.item_index),
        decision.item.asset_class,
        decision.item.year,
        decision.item.mint_mark,
        decision.item.denomination,
        decision.item.sku,
        decision.item.cert_number,
        decision.item.serial_or_catalog_no,
    ])
    return f"photo_inv_{box_key}_{uuid.uuid5(uuid.NAMESPACE_URL, seed).hex[:12]}"


def stage_box_outputs(
    email: str,
    extraction: BoxExtractionResult,
    decisions: List[MatchDecision],
    archive_zip_path: Path,
    archive_index: BoxArchiveIndex,
    archive_sha256: str,
    batch_label: str,
    out_dir: Union[str, Path],
    project_id: str = DEFAULT_PROJECT_ID,
    storage_bucket: str = DEFAULT_STORAGE_BUCKET,
    account_label: str = "the target account",
) -> Tuple[InventoryManifest, Path, Path, Path, str]:
    """
    Build and write LF-normalized pinned-SHA8 manifest JSON, review CSV, and audit MD.
    Zero personal email is written to any staged artifact (only target_account_sha256
    and account_label).
    """
    out = Path(out_dir)
    out.mkdir(parents=True, exist_ok=True)

    now_utc = datetime.datetime.now(datetime.timezone.utc)
    ym = now_utc.strftime("%Y-%m")
    zip_sha8 = archive_sha256[:8]
    gcs_uri = (
        f"gs://{storage_bucket}/users/{{email}}/inventory_archives/{ym}/"
        f"box_{extraction.box_key}_{zip_sha8}.zip"
    )

    # Fix up GCS URI inside proposed diffs & new docs using SHA-safe template or resolved URI
    resolved_gcs_uri = (
        f"gs://{storage_bucket}/users/{email.strip()}/inventory_archives/{ym}/"
        f"box_{extraction.box_key}_{zip_sha8}.zip"
    )
    # Keep staged manifest PII-safe by storing relative object path; apply_inventory resolves user email at runtime
    rel_gcs_path = f"inventory_archives/{ym}/box_{extraction.box_key}_{zip_sha8}.zip"
    _ = gcs_uri, resolved_gcs_uri

    updates: List[ManifestUpdateEntry] = []
    creates: List[ManifestCreateEntry] = []
    ambiguous: List[ManifestUpdateEntry] = []

    for d in decisions:
        ev_photos = [
            f"{extraction.box_key}/{fn}" for fn in (d.item.evidence_photos or extraction.source_photos)
        ]
        if d.bucket == "EXACT_MATCH" and d.matched_collection and d.matched_doc_id:
            diff = dict(d.proposed_diff)
            diff["inventory_archive_gcs_uri"] = rel_gcs_path
            updates.append(
                ManifestUpdateEntry(
                    row_id=f"BOX{extraction.box_key}_ITEM{d.item.item_index}",
                    item_index=d.item.item_index,
                    collection=d.matched_collection,
                    doc_id=d.matched_doc_id,
                    bucket=d.bucket,
                    reason=d.reason,
                    agree_points=d.agree_points,
                    conflict_points=d.conflict_points,
                    evidence_photos=ev_photos,
                    proposed_fields=diff,
                    top3_candidates=d.top3_candidates,
                    historical_refs=d.historical_refs,
                )
            )
        elif d.bucket == "CLOSE_OR_AMBIGUOUS":
            ambiguous.append(
                ManifestUpdateEntry(
                    row_id=f"BOX{extraction.box_key}_ITEM{d.item.item_index}",
                    item_index=d.item.item_index,
                    collection=(d.top3_candidates[0].collection if d.top3_candidates else ""),
                    doc_id="",
                    bucket=d.bucket,
                    reason=d.reason,
                    agree_points=d.top3_candidates[0].agree_points if d.top3_candidates else [],
                    conflict_points=d.top3_candidates[0].conflict_points if d.top3_candidates else [],
                    evidence_photos=ev_photos,
                    proposed_fields={},
                    top3_candidates=d.top3_candidates,
                    historical_refs=d.historical_refs,
                )
            )
        else:
            col = d.target_collection_for_new or "coins"
            new_id = deterministic_new_doc_id(extraction.box_key, d)
            new_data = dict(d.proposed_new_doc or {})
            new_data["inventory_archive_gcs_uri"] = rel_gcs_path
            creates.append(
                ManifestCreateEntry(
                    row_id=f"BOX{extraction.box_key}_ITEM{d.item.item_index}",
                    item_index=d.item.item_index,
                    collection=col,
                    doc_id=new_id,
                    asset_class=d.item.asset_class,
                    reason=d.reason,
                    evidence_photos=ev_photos,
                    data=new_data,
                    historical_refs=d.historical_refs,
                )
            )

    ledger = BoxLedgerEntry(
        box_key=extraction.box_key,
        box_label=extraction.box_label,
        batch_label=batch_label,
        archive_local_path=str(archive_zip_path),
        archive_gcs_uri=rel_gcs_path,
        archive_sha256=archive_sha256,
        archive_zip_sha8=zip_sha8,
        archive_bytes=archive_zip_path.stat().st_size,
        original_bytes=archive_index.total_original_bytes,
        photo_count=archive_index.photo_count,
    )

    manifest = InventoryManifest(
        target_account_label=account_label,
        target_account_sha256=account_sha256(email),
        project_id=project_id,
        storage_bucket=storage_bucket,
        batch_label=batch_label,
        box_key=extraction.box_key,
        box_label=extraction.box_label,
        generated_at_utc=now_utc.isoformat(),
        counts={
            "extracted_items": len(decisions),
            "EXACT_MATCH": len(updates),
            "CLOSE_OR_AMBIGUOUS": len(ambiguous),
            "NOT_FOUND": len(creates),
        },
        needs_count_review=extraction.needs_count_review,
        count_review_reason=extraction.count_review_reason,
        box_ledger=ledger,
        updates=updates,
        creates=creates,
        ambiguous=ambiguous,
    )

    manifest_bytes = (
        json.dumps(manifest.model_dump(), indent=2, ensure_ascii=False) + "\n"
    ).encode("utf-8")
    sha8 = hashlib.sha256(manifest_bytes).hexdigest()[:8]

    tag = f"BOX{extraction.box_key}_{sha8}"
    manifest_path = out / f"INVENTORY_MANIFEST_{tag}.json"
    with open(manifest_path, "wb") as f:
        f.write(manifest_bytes)

    review_path = out / f"INVENTORY_REVIEW_{tag}.csv"
    with open(review_path, "w", newline="\n", encoding="utf-8") as f:
        w = csv.writer(f, lineterminator="\n")
        w.writerow([
            "row_id",
            "action_type",
            "bucket",
            "item_index",
            "asset_class",
            "collection",
            "doc_id",
            "agree_points",
            "conflict_points",
            "top3_candidates",
            "historical_ref_evidence",
            "proposed_diff",
            "Reviewer verdict (APPROVE/REJECT/SELECT_DOC_ID/ADD_NEW)",
            "selected_doc_id",
        ])
        for u in updates:
            w.writerow([
                u.row_id,
                "UPDATE",
                u.bucket,
                u.item_index,
                "matched",
                u.collection,
                u.doc_id,
                "+".join(u.agree_points),
                "+".join(u.conflict_points),
                json.dumps([c.model_dump() for c in u.top3_candidates], ensure_ascii=False),
                json.dumps([h.model_dump() for h in u.historical_refs], ensure_ascii=False),
                json.dumps(u.proposed_fields, ensure_ascii=False),
                "APPROVE",
                "",
            ])
        for a in ambiguous:
            w.writerow([
                a.row_id,
                "AMBIGUOUS",
                a.bucket,
                a.item_index,
                "review_required",
                a.collection,
                "",
                "+".join(a.agree_points),
                "+".join(a.conflict_points),
                json.dumps([c.model_dump() for c in a.top3_candidates], ensure_ascii=False),
                json.dumps([h.model_dump() for h in a.historical_refs], ensure_ascii=False),
                json.dumps({"reason": a.reason}, ensure_ascii=False),
                "",
                "",
            ])
        for c in creates:
            w.writerow([
                c.row_id,
                "ADD_NEW",
                "NOT_FOUND",
                c.item_index,
                c.asset_class,
                c.collection,
                c.doc_id,
                "",
                "",
                "[]",
                json.dumps([h.model_dump() for h in c.historical_refs], ensure_ascii=False),
                json.dumps(c.data, ensure_ascii=False),
                "",
                "",
            ])

    audit_path = out / f"INVENTORY_AUDIT_{tag}.md"
    lines = [
        f"# Inventory Staging Audit — {extraction.box_label} (`{sha8}`)",
        "",
        f"- **Account:** {account_label} (`sha256[:8]={manifest.target_account_sha256[:8]}`)",
        f"- **Batch:** {batch_label}",
        f"- **Generated (UTC):** {manifest.generated_at_utc}",
        f"- **Manifest SHA8:** `{sha8}`",
        f"- **Local Archive ZIP:** `{archive_zip_path.name}` (`{ledger.archive_bytes}` B vs `{ledger.original_bytes}` B original, `zip_sha8={zip_sha8}`)",
        f"- **Counts:** `EXACT_MATCH={len(updates)}`, `CLOSE_OR_AMBIGUOUS={len(ambiguous)}`, `NOT_FOUND={len(creates)}`",
        f"- **Needs Count Review:** `{extraction.needs_count_review}` {extraction.count_review_reason}",
        "",
        "## Exact Matches",
    ]
    for u in updates:
        lines.append(
            f"- `{u.row_id}` -> `{u.collection}/{u.doc_id}` | agree=`{'+'.join(u.agree_points)}` | loc=`{u.proposed_fields.get('Storage Location')}`"
        )
    if ambiguous:
        lines.extend(["", "## Close / Ambiguous (Requires Review)"])
        for a in ambiguous:
            lines.append(f"- `{a.row_id}` | {a.reason} | candidates={len(a.top3_candidates)}")
    if creates:
        lines.extend(["", "## Not Found (Staged Add-New)"])
        for c in creates:
            lines.append(f"- `{c.row_id}` -> `{c.collection}/{c.doc_id}` ({c.asset_class}) | {c.reason}")

    audit_bytes = ("\n".join(lines) + "\n").encode("utf-8")
    with open(audit_path, "wb") as f:
        f.write(audit_bytes)

    return manifest, manifest_path, review_path, audit_path, sha8
