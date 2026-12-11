"""Read-only Firestore loader, multi-data-point matcher, 3-bucket triage, and optional historical ref cross-check."""

from __future__ import annotations

import csv
import datetime
import json
import re
import uuid
from pathlib import Path
from typing import Any, Dict, Iterable, List, Optional, Set, Tuple, Union

from . import DEFAULT_PROJECT_ID
from .normalizers import (
    build_notes_update,
    build_storage_location_update,
    disambiguate_design,
    extract_skus_from_doc,
    normalize_grade,
    normalize_holder,
    normalize_mint_for_match,
    normalize_retailer,
    split_year_mint,
)
from .schemas import (
    AssetClass,
    BoxExtractionResult,
    ExtractedBoxItem,
    HistoricalRefHit,
    MatchCandidate,
    MatchDecision,
)

ACCOUNT_COLLECTIONS: Tuple[str, ...] = ("coins", "currency", "world_items", "stamps")


def load_account_records_readonly(
    email: str,
    db: Optional[Any] = None,
    project_id: str = DEFAULT_PROJECT_ID,
) -> Dict[str, List[Tuple[str, Dict[str, Any]]]]:
    """Load target account subcollections strictly read-only."""
    if db is None:
        from google.cloud import firestore
        db = firestore.Client(project=project_id)

    user_ref = db.collection("users").document(email)
    if not user_ref.get().exists:
        raise FileNotFoundError("Target user document does not exist in Firestore.")

    existing_cols = {c.id for c in user_ref.collections()}
    records: Dict[str, List[Tuple[str, Dict[str, Any]]]] = {}
    for col in ACCOUNT_COLLECTIONS:
        if col not in existing_cols:
            records[col] = []
            continue
        col_docs: List[Tuple[str, Dict[str, Any]]] = []
        for snap in user_ref.collection(col).stream():
            col_docs.append((snap.id, snap.to_dict() or {}))
        records[col] = col_docs
    return records


def _doc_asset_class(col: str, doc: Dict[str, Any]) -> AssetClass:
    if col == "stamps" or str(doc.get("item_type", "")).lower() == "stamp":
        return "stamp"
    item_type = str(doc.get("item_type", "")).lower()
    prog = str(doc.get("Program/Series", doc.get("programSeries", ""))).lower()
    desc = str(doc.get("Description", doc.get("description", ""))).lower()
    theme = str(doc.get("Theme/Subject", doc.get("themeSubject", ""))).lower()
    if col == "currency" or item_type == "paper_currency":
        return "banknote"
    if "medal" in item_type or "medal" in prog or "medal" in desc or "medal" in theme:
        return "medal"
    return "coin"


def _doc_summary(col: str, doc_id: str, doc: Dict[str, Any]) -> str:
    y, mm = split_year_mint(doc.get("Year", doc.get("year", "")), doc.get("Mint Mark", doc.get("mint_mark", "")))
    denom = doc.get("Denomination", doc.get("denomination", ""))
    series = doc.get("Program/Series", doc.get("programSeries", ""))
    loc = doc.get("Storage Location", doc.get("storage_location", ""))
    return f"{col}/{doc_id}: {y} {mm} {denom} ({series}) [{loc}]".strip()


def score_candidate(
    item: ExtractedBoxItem,
    col: str,
    doc_id: str,
    doc: Dict[str, Any],
) -> MatchCandidate:
    """
    Evaluate one Firestore document against an ExtractedBoxItem using multiple data points.
    Hard conflicts block EXACT_MATCH even if other attributes agree.
    """
    agree: List[str] = []
    conflict: List[str] = []
    hard_conflicts: List[str] = []
    score = 0

    doc_asset = _doc_asset_class(col, doc)
    if item.asset_class == doc_asset:
        agree.append("asset_class")
        score += 10
    else:
        conflict.append("asset_class")
        hard_conflicts.append("asset_class")

    # Year & Mint
    doc_year, doc_mm = split_year_mint(
        doc.get("Year", doc.get("year", "")),
        doc.get("Mint Mark", doc.get("mint_mark", "")),
    )
    item_year, item_mm = split_year_mint(item.year, item.mint_mark)
    if item_year and doc_year:
        if item_year == doc_year:
            agree.append("year")
            score += 25
        else:
            conflict.append("year")
            hard_conflicts.append("year")

    item_mint_cmp = normalize_mint_for_match(item_mm, "") if (item_mm or item.mint_source != "unknown") else ""
    doc_mint_cmp = normalize_mint_for_match(doc_mm, doc.get("mint", ""))
    if item_mint_cmp and doc_mint_cmp:
        if item_mint_cmp == doc_mint_cmp:
            if doc_mm == "" and item_mint_cmp == "P":
                agree.append("mint_philadelphia_equiv")
            else:
                agree.append("mint")
            score += 20
        else:
            conflict.append("mint")
            hard_conflicts.append("mint")

    # Design / Series disambiguation
    item_design = disambiguate_design(item.denomination, item.series, item.design, "", item.notes)
    doc_design = disambiguate_design(
        doc.get("Denomination", doc.get("denomination", "")),
        doc.get("Program/Series", doc.get("programSeries", "")),
        doc.get("Description", doc.get("Original Description from source", "")),
        doc.get("Theme/Subject", ""),
        doc.get("Personal Notes", doc.get("Notes", "")),
    )
    if item_design and doc_design:
        if item_design == doc_design:
            agree.append("design")
            score += 20
        else:
            conflict.append("design")
            hard_conflicts.append("design")

    # Cert number (for slabs)
    item_cert = re.sub(r"\W+", "", item.cert_number)
    doc_cert = re.sub(r"\W+", "", str(doc.get("Certification Number", doc.get("certificationNumber", "")) or ""))
    if item_cert and doc_cert:
        if item_cert == doc_cert:
            agree.append("cert_number")
            score += 60
        else:
            conflict.append("cert_number")
            hard_conflicts.append("cert_number")

    # Serial / Scott / Catalog number (for notes & stamps)
    item_cat = re.sub(r"\W+", "", (item.scott_number or item.serial_or_catalog_no).upper())
    doc_cat = re.sub(
        r"\W+",
        "",
        str(doc.get("scott_number") or doc.get("serial_number") or doc.get("Serial Number") or "").upper(),
    )
    if item_cat and doc_cat:
        if item_cat == doc_cat:
            agree.append("catalog_or_serial")
            score += 50
        else:
            conflict.append("catalog_or_serial")
            hard_conflicts.append("catalog_or_serial")

    # Retailer SKU (scans Retailer Item No., Retailer/Website, Storage Location, Personal Notes)
    item_sku = item.sku.strip().upper()
    doc_skus = extract_skus_from_doc(doc)
    if item_sku and doc_skus:
        if item_sku in doc_skus:
            agree.append("sku")
            score += 45
        else:
            conflict.append("sku")
            hard_conflicts.append("sku")

    # Corroborators (soft signals)
    item_ret = normalize_retailer(item.retailer)
    doc_ret = normalize_retailer(doc.get("Retailer/Website", doc.get("retailer", "")))
    if item_ret and doc_ret:
        if item_ret == doc_ret:
            agree.append("retailer")
            score += 15
        else:
            conflict.append("retailer")

    item_grade = normalize_grade(item.grade)
    doc_grade = normalize_grade(doc.get("Condition", doc.get("condition", "")))
    if item_grade and doc_grade:
        if item_grade == doc_grade:
            agree.append("grade")
            score += 12
        else:
            conflict.append("grade")

    item_holder = normalize_holder(item.holder_type or item.notes)
    doc_holder = normalize_holder(doc)
    if item_holder and doc_holder:
        if item_holder == doc_holder:
            agree.append("holder")
            score += 10
        else:
            conflict.append("holder")

    # Set-vs-individual mismatch check
    doc_is_set = bool(doc.get("is_set") or str(doc.get("Denomination", "")).lower() == "set")
    if doc_is_set and item.quantity == 1:
        conflict.append("set_vs_single")
        score -= 10

    inv_status = str(doc.get("inventoryStatus", "") or "").upper()
    already_inv = inv_status == "INVENTORIED"

    return MatchCandidate(
        collection=col,
        doc_id=doc_id,
        score=score,
        agree_points=agree,
        conflict_points=conflict,
        hard_conflicts=hard_conflicts,
        summary=_doc_summary(col, doc_id, doc),
        current_storage_location=str(doc.get("Storage Location", doc.get("storage_location", "")) or ""),
        already_inventoried=already_inv,
    )


def _target_collection_for_new(asset_class: AssetClass) -> str:
    if asset_class in ("coin", "medal"):
        return "coins"
    if asset_class == "banknote":
        return "currency"
    if asset_class == "stamp":
        return "stamps"
    raise ValueError(f"Unsupported asset_class: {asset_class}")


def _build_new_doc_payload(
    item: ExtractedBoxItem,
    box_label: str,
    batch_label: str,
    archive_gcs_uri: str,
    archive_sha256: str,
    evidence_photos: List[str],
) -> Dict[str, Any]:
    """
    Build create-only Firestore payload for NOT_FOUND items.
    Strictly preserves blank-mint rule (never invents 'Philadelphia') and
    explicitly stamps is_demo=False & is_demo_cleared=False (GEM Minor #2).
    """
    year, mint_mark = split_year_mint(item.year, item.mint_mark)
    # Strict blank-mint rule: never write or invent 'P' / 'Philadelphia' unless directly visible on coin
    stored_mint_mark = (
        ""
        if (item.mint_source == "unknown" or (mint_mark == "P" and item.mint_source != "coin_visible"))
        else mint_mark
    )
    note_tag = f"[Inventoried {batch_label} - {box_label}]"
    full_notes = f"{item.notes} | {note_tag}".strip(" |") if item.notes else note_tag

    payload: Dict[str, Any] = {
        "Year": year,
        "Mint Mark": stored_mint_mark,
        "mint_mark": stored_mint_mark,
        "Denomination": item.denomination,
        "Program/Series": item.series or item.design,
        "Theme/Subject": item.design,
        "Variety": item.variety,
        "Condition": item.grade or "Ungraded",
        "Grading Service": item.grading_service,
        "Certification Number": item.cert_number,
        "Holder Type": item.holder_type,
        "Metal Content": item.metal_content,
        "Quantity": str(max(1, item.quantity)),
        "Retailer/Website": item.retailer,
        "Retailer Item No.": item.sku,
        "Storage Location": box_label,
        "storage_location": box_label,
        "Personal Notes": full_notes,
        "Personal Notes I": full_notes,
        "Country": item.country or "USA",
        "item_type": "paper_currency" if item.asset_class == "banknote" else item.asset_class,
        "enrichment_status": "pending",
        "source": "photo_inventory_v2",
        "inventoryStatus": "INVENTORIED",
        "inventoried_batch": batch_label,
        "inventory_box": box_label,
        "inventory_evidence_photos": evidence_photos,
        "inventory_archive_gcs_uri": archive_gcs_uri,
        "inventory_archive_sha256": archive_sha256,
        # GEM Minor #2: required by firestore.rules:60-70 so WHERE is_demo == false shows item
        "is_demo": False,
        "is_demo_cleared": False,
    }
    if item.asset_class == "banknote" and item.serial_or_catalog_no:
        payload["serial_number"] = item.serial_or_catalog_no
    if item.asset_class == "stamp":
        payload["scott_number"] = item.scott_number or item.serial_or_catalog_no
        payload["catalog_number"] = item.serial_or_catalog_no
    return payload


def _lookup_historical_refs(
    item: ExtractedBoxItem,
    historical_ref_dir: Optional[Union[str, Path]],
) -> List[HistoricalRefHit]:
    """
    Optional read-only cross-check against AJ's historical Access rows (structured_rows.json)
    and 207 transcribed receipts (items.csv) ONLY for CLOSE_OR_AMBIGUOUS / NOT_FOUND items.
    """
    if not historical_ref_dir:
        return []
    ref_dir = Path(historical_ref_dir)
    if not ref_dir.is_dir():
        return []

    hits: List[HistoricalRefHit] = []
    item_year, _ = split_year_mint(item.year, item.mint_mark)
    item_sku = item.sku.strip().upper()
    item_design = disambiguate_design(item.denomination, item.series, item.design)

    # 1. structured_rows.json (Access + Excel)
    struct_path = ref_dir / "structured_rows.json"
    if struct_path.is_file():
        try:
            rows = json.loads(struct_path.read_text(encoding="utf-8"))
            if isinstance(rows, list):
                for row in rows:
                    blob = json.dumps(row, default=str).upper()
                    agree: List[str] = []
                    if item_year and item_year in str(row.get("Year", row.get("year", ""))):
                        agree.append("year")
                    if item_sku and item_sku in blob:
                        agree.append("sku")
                    row_design = disambiguate_design(
                        row.get("Denomination", ""),
                        row.get("Program/Series", row.get("Series", "")),
                        row.get("Description", ""),
                    )
                    if item_design and row_design == item_design:
                        agree.append("design")
                    if len(agree) >= 2:
                        hits.append(
                            HistoricalRefHit(
                                source_kind="access_db",
                                source_file=str(row.get("source_file", "structured_rows.json")),
                                invoice_number=str(row.get("Invoice", row.get("invoice", "")) or ""),
                                purchase_date=str(row.get("Purchase Date", row.get("date", "")) or ""),
                                retailer=str(row.get("Retailer", row.get("retailer", "")) or ""),
                                cost=str(row.get("Cost", row.get("Purchase Cost", "")) or ""),
                                description=str(row.get("Description", row.get("Notes", "")) or "")[:140],
                                agree_points=agree,
                            )
                        )
                        if len(hits) >= 3:
                            break
        except Exception:
            pass

    # 2. items.csv (207 transcribed receipts)
    items_csv = ref_dir / "items.csv"
    if items_csv.is_file() and len(hits) < 5:
        try:
            with open(items_csv, encoding="utf-8-sig") as f:
                for row in csv.DictReader(f):
                    desc = str(row.get("description_verbatim", "") or "")
                    notes = str(row.get("notes", "") or "")
                    blob = f"{desc} {notes}".upper()
                    agree = []
                    if item_year and item_year in blob:
                        agree.append("year")
                    if item_sku and item_sku in blob:
                        agree.append("sku")
                    if item_design and disambiguate_design("", "", desc, "", notes) == item_design:
                        agree.append("design")
                    if len(agree) >= 2:
                        hits.append(
                            HistoricalRefHit(
                                source_kind="transcribed_receipt",
                                source_file=str(row.get("source_file", "") or ""),
                                invoice_number=str(row.get("invoice_number", "") or ""),
                                purchase_date=str(row.get("doc_date", "") or ""),
                                retailer=str(row.get("vendor", "") or ""),
                                cost=str(row.get("cost", row.get("price", "")) or ""),
                                description=desc[:140],
                                agree_points=agree,
                            )
                        )
                        if len(hits) >= 5:
                            break
        except Exception:
            pass

    return hits


def match_box_items(
    extraction: BoxExtractionResult,
    account_records: Dict[str, List[Tuple[str, Dict[str, Any]]]],
    batch_label: str,
    archive_gcs_uri: str,
    archive_sha256: str,
    claimed_doc_ids: Optional[Set[str]] = None,
    historical_ref_dir: Optional[Union[str, Path]] = None,
) -> List[MatchDecision]:
    """
    Match each ExtractedBoxItem against live Firestore docs with 3-bucket triage
    and double-claim protection.
    """
    claimed = claimed_doc_ids if claimed_doc_ids is not None else set()
    # Pre-seed claimed set with any already-inventoried docs
    for col, docs in account_records.items():
        for doc_id, doc in docs:
            if str(doc.get("inventoryStatus", "") or "").upper() == "INVENTORIED":
                claimed.add(f"{col}/{doc_id}")

    docs_lookup: Dict[Tuple[str, str], Dict[str, Any]] = {
        (col, doc_id): doc
        for col, docs in account_records.items()
        for doc_id, doc in docs
    }

    decisions: List[MatchDecision] = []

    for item in extraction.items:
        candidates: List[MatchCandidate] = []
        for col, docs in account_records.items():
            for doc_id, doc in docs:
                if f"{col}/{doc_id}" in claimed:
                    continue
                cand = score_candidate(item, col, doc_id, doc)
                # Keep plausible candidates (same asset_class or >= 20 points)
                if "asset_class" in cand.agree_points and cand.score >= 30:
                    candidates.append(cand)

        candidates.sort(key=lambda c: (c.score, len(c.agree_points), -len(c.conflict_points)), reverse=True)
        top3 = candidates[:3]
        eligible = [c for c in candidates if not c.hard_conflicts and len(c.agree_points) >= 2]

        evidence_photos = [
            f"{extraction.box_key}/{fname}" for fname in (item.evidence_photos or extraction.source_photos)
        ]

        if extraction.needs_count_review:
            # Force CLOSE_OR_AMBIGUOUS when extraction count disagrees with manifest sheet
            hist = _lookup_historical_refs(item, historical_ref_dir)
            decisions.append(
                MatchDecision(
                    item=item,
                    bucket="CLOSE_OR_AMBIGUOUS",
                    reason=f"NEEDS_COUNT_REVIEW: {extraction.count_review_reason}",
                    top3_candidates=top3,
                    historical_refs=hist,
                )
            )
            continue

        if len(eligible) == 1 or (
            len(eligible) >= 2 and (eligible[0].score - eligible[1].score) >= 25
        ):
            winner = eligible[0]
            if "set_vs_single" in winner.conflict_points:
                hist = _lookup_historical_refs(item, historical_ref_dir)
                decisions.append(
                    MatchDecision(
                        item=item,
                        bucket="CLOSE_OR_AMBIGUOUS",
                        reason="Candidate is marked is_set=True while extracted item is quantity=1.",
                        top3_candidates=top3,
                        historical_refs=hist,
                    )
                )
                continue

            doc = docs_lookup[(winner.collection, winner.doc_id)]
            claimed.add(f"{winner.collection}/{winner.doc_id}")

            loc_diff = build_storage_location_update(doc, extraction.box_label)
            notes_diff = build_notes_update(doc, batch_label, extraction.box_label)
            proposed_diff: Dict[str, Any] = {
                **loc_diff,
                **notes_diff,
                "inventoryStatus": "INVENTORIED",
                "inventoried_batch": batch_label,
                "inventory_box": extraction.box_label,
                "inventory_evidence_photos": evidence_photos,
                "inventory_archive_gcs_uri": archive_gcs_uri,
                "inventory_archive_sha256": archive_sha256,
            }
            decisions.append(
                MatchDecision(
                    item=item,
                    bucket="EXACT_MATCH",
                    reason="Unique multi-point match with 0 hard conflicts.",
                    matched_collection=winner.collection,
                    matched_doc_id=winner.doc_id,
                    agree_points=winner.agree_points,
                    conflict_points=winner.conflict_points,
                    top3_candidates=top3,
                    proposed_diff=proposed_diff,
                )
            )
        elif len(eligible) >= 2 or (top3 and not eligible):
            # Multiple close/tied candidates OR candidates blocked by soft/hard conflict
            hist = _lookup_historical_refs(item, historical_ref_dir)
            if not eligible and top3 and top3[0].hard_conflicts and top3[0].score < 35:
                # Weak candidate blocked by hard conflicts -> NOT_FOUND
                target_col = _target_collection_for_new(item.asset_class)
                new_doc = _build_new_doc_payload(
                    item, extraction.box_label, batch_label, archive_gcs_uri, archive_sha256, evidence_photos
                )
                decisions.append(
                    MatchDecision(
                        item=item,
                        bucket="NOT_FOUND",
                        reason=f"No plausible conflict-free match (blocked by {top3[0].hard_conflicts}).",
                        top3_candidates=top3,
                        historical_refs=hist,
                        proposed_new_doc=new_doc,
                        target_collection_for_new=target_col,
                    )
                )
            else:
                reason = (
                    f"Ambiguous tie/near-tie across {len(eligible)} candidates."
                    if len(eligible) >= 2
                    else f"Close candidate has hard conflict(s): {top3[0].hard_conflicts}."
                )
                decisions.append(
                    MatchDecision(
                        item=item,
                        bucket="CLOSE_OR_AMBIGUOUS",
                        reason=reason,
                        top3_candidates=top3,
                        historical_refs=hist,
                    )
                )
        else:
            hist = _lookup_historical_refs(item, historical_ref_dir)
            target_col = _target_collection_for_new(item.asset_class)
            new_doc = _build_new_doc_payload(
                item, extraction.box_label, batch_label, archive_gcs_uri, archive_sha256, evidence_photos
            )
            decisions.append(
                MatchDecision(
                    item=item,
                    bucket="NOT_FOUND",
                    reason="No matching item found in account.",
                    top3_candidates=top3,
                    historical_refs=hist,
                    proposed_new_doc=new_doc,
                    target_collection_for_new=target_col,
                )
            )

    return decisions
