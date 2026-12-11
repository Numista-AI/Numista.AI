"""Unified CLI for the Numista.AI Photo-to-Account Inventory & Archive Pipeline."""

from __future__ import annotations

import argparse
import hashlib
import json
import sys
from pathlib import Path
from typing import List, Optional

from . import DEFAULT_PROJECT_ID, DEFAULT_STORAGE_BUCKET, IMAGE_EXTENSIONS
from .apply_inventory import apply_inventory_manifest
from .archive_box import build_box_archive_zip
from .extract_box import extract_box_items
from .labels_pdf import generate_box_labels_pdf
from .match_account import load_account_records_readonly, match_box_items
from .normalizers import canonicalize_box_id
from .restore_inventory import restore_from_backup
from .segment_inbox import segment_inbox_folder
from .stage_manifest import stage_box_outputs


def _run_single_box_pipeline(
    *,
    email: str,
    box_dir: Path,
    box_id: str,
    batch_label: str,
    out_dir: Path,
    photo_filenames: Optional[List[str]] = None,
    historical_ref: Optional[Path] = None,
    project_id: str = DEFAULT_PROJECT_ID,
    storage_bucket: str = DEFAULT_STORAGE_BUCKET,
    account_label: str = "the target account",
    account_records: Optional[dict] = None,
    claimed_doc_ids: Optional[set] = None,
) -> dict:
    if account_records is None:
        account_records = load_account_records_readonly(email, project_id=project_id)

    box_key, box_label = canonicalize_box_id(box_id)
    box_out = out_dir / f"box_{box_key}"
    box_out.mkdir(parents=True, exist_ok=True)

    extraction = extract_box_items(
        box_dir,
        box_id=box_key,
        photo_filenames=photo_filenames,
        project_id=project_id,
    )
    zip_path, archive_idx, zip_sha256 = build_box_archive_zip(
        box_dir,
        box_id=box_key,
        batch_label=batch_label,
        out_dir=box_out,
        photo_filenames=photo_filenames,
    )
    ym_uri = f"inventory_archives/staged/box_{box_key}_{zip_sha256[:8]}.zip"
    decisions = match_box_items(
        extraction=extraction,
        account_records=account_records,
        batch_label=batch_label,
        archive_gcs_uri=ym_uri,
        archive_sha256=zip_sha256,
        claimed_doc_ids=claimed_doc_ids,
        historical_ref_dir=historical_ref,
    )
    manifest, manifest_path, review_path, audit_path, sha8 = stage_box_outputs(
        email=email,
        extraction=extraction,
        decisions=decisions,
        archive_zip_path=zip_path,
        archive_index=archive_idx,
        archive_sha256=zip_sha256,
        batch_label=batch_label,
        out_dir=box_out,
        project_id=project_id,
        storage_bucket=storage_bucket,
        account_label=account_label,
    )
    return {
        "box_key": box_key,
        "box_label": box_label,
        "sha8": sha8,
        "counts": manifest.counts,
        "manifest_path": str(manifest_path),
        "review_path": str(review_path),
        "audit_path": str(audit_path),
        "zip_path": str(zip_path),
        "zip_sha256": zip_sha256,
        "archive_bytes": zip_path.stat().st_size,
        "original_bytes": archive_idx.total_original_bytes,
    }


def build_parser() -> argparse.ArgumentParser:
    ap = argparse.ArgumentParser(prog="photo_inventory", description="Numista.AI Photo Inventory CLI (v2)")
    sub = ap.add_subparsers(dest="command", required=True)

    p_lbl = sub.add_parser("make-labels", help="Generate printable Avery 5163 QR box labels PDF")
    p_lbl.add_argument("--start", type=int, default=1)
    p_lbl.add_argument("--end", type=int, default=100)
    p_lbl.add_argument("--prefix", default="BOX")
    p_lbl.add_argument("--zero-pad", type=int, default=3)
    p_lbl.add_argument("--out", required=True)

    p_seg = sub.add_parser("segment-inbox", help="Chronologically segment a flat inbox folder via QR box markers")
    p_seg.add_argument("--inbox", required=True)
    p_seg.add_argument("--out-dir", required=True)
    p_seg.add_argument("--gap-warn-minutes", type=float, default=15.0)

    p_inb = sub.add_parser("run-inbox", help="Segment flat inbox and run dry-run matching for all clean segments")
    p_inb.add_argument("--email", required=True)
    p_inb.add_argument("--inbox", required=True)
    p_inb.add_argument("--batch-label", default="Dec 2026")
    p_inb.add_argument("--out-dir", required=True)
    p_inb.add_argument("--historical-ref")
    p_inb.add_argument("--gap-warn-minutes", type=float, default=15.0)
    p_inb.add_argument("--project-id", default=DEFAULT_PROJECT_ID)
    p_inb.add_argument("--storage-bucket", default=DEFAULT_STORAGE_BUCKET)
    p_inb.add_argument("--account-label", default="the target account")

    p_box = sub.add_parser("run-box", help="Run dry-run extraction + matching + archive preview on one numbered box folder")
    p_box.add_argument("--email", required=True)
    p_box.add_argument("--box-dir", required=True)
    p_box.add_argument("--box-id")
    p_box.add_argument("--batch-label", default="Dec 2026")
    p_box.add_argument("--out-dir", required=True)
    p_box.add_argument("--historical-ref")
    p_box.add_argument("--project-id", default=DEFAULT_PROJECT_ID)
    p_box.add_argument("--storage-bucket", default=DEFAULT_STORAGE_BUCKET)
    p_box.add_argument("--account-label", default="the target account")

    p_bat = sub.add_parser("run-batch", help="Run dry-run pipeline across numbered subfolders under a root folder")
    p_bat.add_argument("--email", required=True)
    p_bat.add_argument("--root-dir", required=True)
    p_bat.add_argument("--batch-label", default="Dec 2026")
    p_bat.add_argument("--out-dir", required=True)
    p_bat.add_argument("--historical-ref")
    p_bat.add_argument("--project-id", default=DEFAULT_PROJECT_ID)
    p_bat.add_argument("--storage-bucket", default=DEFAULT_STORAGE_BUCKET)
    p_bat.add_argument("--account-label", default="the target account")

    p_app = sub.add_parser("apply", help="Apply or dry-run a pinned INVENTORY_MANIFEST_*.json")
    p_app.add_argument("--manifest", required=True)
    p_app.add_argument("--email", required=True)
    p_app.add_argument("--approved-csv")
    p_app.add_argument("--sha8")
    p_app.add_argument("--deploy-card")
    p_app.add_argument("--write", action="store_true")
    p_app.add_argument("--skip-gcs", action="store_true")

    p_res = sub.add_parser("restore", help="Rollback an applied batch from INVENTORY_BACKUP_*.json")
    p_res.add_argument("--backup", required=True)
    p_res.add_argument("--email", required=True)
    p_res.add_argument("--deploy-card")
    p_res.add_argument("--write", action="store_true")
    p_res.add_argument("--delete-archive", action="store_true")

    return ap


def main(argv: Optional[List[str]] = None) -> int:
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")

    args = build_parser().parse_args(argv)

    if args.command == "make-labels":
        out = generate_box_labels_pdf(
            args.start, args.end, args.out, prefix=args.prefix, zero_pad=args.zero_pad
        )
        print(json.dumps({"command": "make-labels", "out": str(out), "count": args.end - args.start + 1}))
        return 0

    if args.command == "segment-inbox":
        plan, json_p, csv_p = segment_inbox_folder(
            args.inbox, out_dir=args.out_dir, gap_warn_minutes=args.gap_warn_minutes
        )
        print(json.dumps({
            "command": "segment-inbox",
            "total_photos": plan.total_photos,
            "segments": [
                {"box_key": s.box_key, "photos": len(s.photo_filenames), "needs_review": s.needs_boundary_review}
                for s in plan.segments
            ],
            "warnings": plan.warnings,
            "plan_sha8": plan.plan_sha8,
            "json_path": str(json_p),
            "csv_path": str(csv_p),
        }, indent=2))
        return 0

    if args.command == "run-box":
        bdir = Path(args.box_dir)
        box_id = args.box_id or bdir.name
        res = _run_single_box_pipeline(
            email=args.email,
            box_dir=bdir,
            box_id=box_id,
            batch_label=args.batch_label,
            out_dir=Path(args.out_dir),
            historical_ref=Path(args.historical_ref) if args.historical_ref else None,
            project_id=args.project_id,
            storage_bucket=args.storage_bucket,
            account_label=args.account_label,
        )
        print(json.dumps({"command": "run-box", "account_sha8": hashlib.sha256(args.email.strip().lower().encode()).hexdigest()[:8], **res}, indent=2))
        return 0

    if args.command == "run-batch":
        root = Path(args.root_dir)
        subdirs = sorted(
            [
                d for d in root.iterdir()
                if d.is_dir() and any(f.suffix.lower() in IMAGE_EXTENSIONS for f in d.iterdir() if f.is_file())
            ],
            key=lambda d: (0, int(d.name)) if d.name.isdigit() else (1, d.name.lower()),
        )
        account_records = load_account_records_readonly(args.email, project_id=args.project_id)
        claimed: set = set()
        results = []
        for d in subdirs:
            results.append(
                _run_single_box_pipeline(
                    email=args.email,
                    box_dir=d,
                    box_id=d.name,
                    batch_label=args.batch_label,
                    out_dir=Path(args.out_dir),
                    historical_ref=Path(args.historical_ref) if args.historical_ref else None,
                    project_id=args.project_id,
                    storage_bucket=args.storage_bucket,
                    account_label=args.account_label,
                    account_records=account_records,
                    claimed_doc_ids=claimed,
                )
            )
        print(json.dumps({"command": "run-batch", "boxes": len(results), "results": results}, indent=2))
        return 0

    if args.command == "run-inbox":
        out = Path(args.out_dir)
        plan, json_p, csv_p = segment_inbox_folder(
            args.inbox, out_dir=out, gap_warn_minutes=args.gap_warn_minutes
        )
        account_records = load_account_records_readonly(args.email, project_id=args.project_id)
        claimed: set = set()
        results = []
        skipped = []
        for seg in plan.segments:
            if seg.box_key.startswith("UNASSIGNED_") or seg.box_key.startswith("AMBIGUOUS_"):
                skipped.append({"box_key": seg.box_key, "photos": len(seg.photo_filenames), "flags": seg.flags})
                continue
            results.append(
                _run_single_box_pipeline(
                    email=args.email,
                    box_dir=Path(args.inbox),
                    box_id=seg.box_key,
                    batch_label=args.batch_label,
                    out_dir=out,
                    photo_filenames=seg.photo_filenames,
                    historical_ref=Path(args.historical_ref) if args.historical_ref else None,
                    project_id=args.project_id,
                    storage_bucket=args.storage_bucket,
                    account_label=args.account_label,
                    account_records=account_records,
                    claimed_doc_ids=claimed,
                )
            )
        print(json.dumps({
            "command": "run-inbox",
            "segmentation_sha8": plan.plan_sha8,
            "segmentation_csv": str(csv_p),
            "processed_boxes": len(results),
            "skipped_boundary_segments": skipped,
            "results": results,
        }, indent=2))
        return 0

    if args.command == "apply":
        res = apply_inventory_manifest(
            args.manifest,
            args.email,
            approved_csv=args.approved_csv,
            sha8=args.sha8,
            deploy_card=args.deploy_card,
            write=args.write,
            skip_gcs=args.skip_gcs,
        )
        print(json.dumps(res, indent=2))
        return 0

    if args.command == "restore":
        res = restore_from_backup(
            args.backup,
            args.email,
            deploy_card=args.deploy_card,
            write=args.write,
            delete_archive=args.delete_archive,
        )
        print(json.dumps(res, indent=2))
        return 0

    return 1


if __name__ == "__main__":
    raise SystemExit(main())
