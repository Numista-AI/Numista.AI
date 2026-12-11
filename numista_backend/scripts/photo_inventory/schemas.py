"""Pydantic v2 schemas for the Photo-to-Account Inventory & Archive Pipeline."""

from __future__ import annotations

from typing import Any, Dict, List, Literal, Optional
from pydantic import BaseModel, Field


AssetClass = Literal["coin", "banknote", "medal", "stamp"]
ObservationKind = Literal[
    "coin",
    "banknote",
    "medal",
    "stamp",
    "manifest_sheet",
    "box_label",
    "other",
]
MintSource = Literal["printed_label", "coin_visible", "inferred_blank_p", "unknown"]
MatchBucket = Literal["EXACT_MATCH", "CLOSE_OR_AMBIGUOUS", "NOT_FOUND"]


class PhotoObservation(BaseModel):
    """Structured extraction from a single photograph (Pass 1)."""

    filename: str
    kind: ObservationKind
    year: str = ""
    mint_mark: str = ""
    mint_source: MintSource = "unknown"
    denomination: str = ""
    series: str = ""
    design: str = ""
    grade: str = ""
    grading_service: str = ""
    cert_number: str = ""
    retailer: str = ""
    sku: str = ""
    serial_or_catalog_no: str = ""
    scott_number: str = ""
    country: str = "USA"
    metal_content: str = ""
    holder_type: str = ""
    quantity: int = 1
    notes: str = ""
    confidence: float = 0.0
    raw_summary: str = ""


class ExtractedBoxItem(BaseModel):
    """Deduplicated physical item belonging to a single box (Pass 2)."""

    item_index: int
    asset_class: AssetClass = "coin"
    year: str = ""
    mint_mark: str = ""
    mint_source: MintSource = "unknown"
    denomination: str = ""
    series: str = ""
    design: str = ""
    variety: str = ""
    grade: str = ""
    grading_service: str = ""
    cert_number: str = ""
    retailer: str = ""
    sku: str = ""
    serial_or_catalog_no: str = ""
    scott_number: str = ""
    country: str = "USA"
    metal_content: str = ""
    holder_type: str = ""
    quantity: int = 1
    confidence: float = 0.0
    evidence_photos: List[str] = Field(default_factory=list)
    notes: str = ""


class BoxExtractionResult(BaseModel):
    """Consolidated box-level extraction output from Pass 2."""

    box_key: str
    box_label: str
    source_photos: List[str] = Field(default_factory=list)
    manifest_declared_count: Optional[int] = None
    needs_count_review: bool = False
    count_review_reason: str = ""
    items: List[ExtractedBoxItem] = Field(default_factory=list)


class InboxPhotoRecord(BaseModel):
    """Single image entry in an inbox segmentation plan."""

    filename: str
    captured_at: str
    timestamp_source: str
    detected_qr_payloads: List[str] = Field(default_factory=list)
    detected_box_keys: List[str] = Field(default_factory=list)
    assigned_box_key: str = "UNASSIGNED_PRE_MARKER"
    assigned_box_label: str = "UNASSIGNED_PRE_MARKER"
    flags: List[str] = Field(default_factory=list)
    gap_seconds_from_prev: Optional[float] = None


class BoxSegment(BaseModel):
    """Grouped photo segment for one box detected in a flat inbox."""

    box_key: str
    box_label: str
    photo_filenames: List[str] = Field(default_factory=list)
    marker_photos: List[str] = Field(default_factory=list)
    flags: List[str] = Field(default_factory=list)
    needs_boundary_review: bool = False


class InboxSegmentationPlan(BaseModel):
    """Complete deterministic flat-inbox segmentation plan."""

    inbox_dir: str
    total_photos: int
    segments: List[BoxSegment] = Field(default_factory=list)
    photos: List[InboxPhotoRecord] = Field(default_factory=list)
    warnings: List[str] = Field(default_factory=list)
    plan_sha8: str = ""


class MatchCandidate(BaseModel):
    """Candidate Firestore document evaluated against an ExtractedBoxItem."""

    collection: str
    doc_id: str
    score: int
    agree_points: List[str] = Field(default_factory=list)
    conflict_points: List[str] = Field(default_factory=list)
    hard_conflicts: List[str] = Field(default_factory=list)
    summary: str = ""
    current_storage_location: str = ""
    already_inventoried: bool = False


class HistoricalRefHit(BaseModel):
    """Read-only historical cross-check hit from Access DB or 207 transcribed receipts."""

    source_kind: str
    source_file: str = ""
    invoice_number: str = ""
    purchase_date: str = ""
    retailer: str = ""
    cost: str = ""
    description: str = ""
    agree_points: List[str] = Field(default_factory=list)


class MatchDecision(BaseModel):
    """3-bucket matching decision for one ExtractedBoxItem."""

    item: ExtractedBoxItem
    bucket: MatchBucket
    reason: str
    matched_collection: Optional[str] = None
    matched_doc_id: Optional[str] = None
    agree_points: List[str] = Field(default_factory=list)
    conflict_points: List[str] = Field(default_factory=list)
    top3_candidates: List[MatchCandidate] = Field(default_factory=list)
    historical_refs: List[HistoricalRefHit] = Field(default_factory=list)
    proposed_diff: Dict[str, Any] = Field(default_factory=dict)
    proposed_new_doc: Optional[Dict[str, Any]] = None
    target_collection_for_new: Optional[str] = None


class ArchivePhotoEntry(BaseModel):
    """Metadata for a single resized JPEG stored inside a box ZIP archive."""

    archive_member: str
    source_filename: str
    captured_at: str = ""
    original_bytes: int
    resized_bytes: int
    original_width: int
    original_height: int
    resized_width: int
    resized_height: int
    sha256: str


class BoxArchiveIndex(BaseModel):
    """Deterministic index embedded as box_<key>_index.json inside each ZIP."""

    box_key: str
    box_label: str
    batch_label: str
    photo_count: int
    total_original_bytes: int
    total_resized_bytes: int
    exif_stripped: bool = True
    max_edge_px: int = 2048
    jpeg_quality: int = 82
    photos: List[ArchivePhotoEntry] = Field(default_factory=list)


class ManifestUpdateEntry(BaseModel):
    """One existing Firestore document proposed for INVENTORIED update."""

    row_id: str
    item_index: int
    collection: str
    doc_id: str
    bucket: MatchBucket
    reason: str
    agree_points: List[str] = Field(default_factory=list)
    conflict_points: List[str] = Field(default_factory=list)
    evidence_photos: List[str] = Field(default_factory=list)
    proposed_fields: Dict[str, Any] = Field(default_factory=dict)
    top3_candidates: List[MatchCandidate] = Field(default_factory=list)
    historical_refs: List[HistoricalRefHit] = Field(default_factory=list)


class ManifestCreateEntry(BaseModel):
    """One new Firestore document proposed for create-only addition."""

    row_id: str
    item_index: int
    collection: str
    doc_id: str
    asset_class: AssetClass
    reason: str
    evidence_photos: List[str] = Field(default_factory=list)
    data: Dict[str, Any] = Field(default_factory=dict)
    historical_refs: List[HistoricalRefHit] = Field(default_factory=list)


class BoxLedgerEntry(BaseModel):
    """Per-box archival byte ledger staged for users/{email}/inventory_boxes/box_<key>."""

    box_key: str
    box_label: str
    batch_label: str
    archive_local_path: str
    archive_gcs_uri: str
    archive_sha256: str
    archive_zip_sha8: str
    archive_bytes: int
    original_bytes: int
    photo_count: int


class InventoryManifest(BaseModel):
    """Top-level pinned LF JSON manifest for one box inventory run."""

    schema_version: str = "photo_inventory_manifest_v2"
    plan_sha8: str = "ecd6b7dd"
    target_account_label: str
    target_account_sha256: str
    project_id: str
    storage_bucket: str
    batch_label: str
    box_key: str
    box_label: str
    generated_at_utc: str
    counts: Dict[str, int] = Field(default_factory=dict)
    needs_count_review: bool = False
    count_review_reason: str = ""
    box_ledger: BoxLedgerEntry
    updates: List[ManifestUpdateEntry] = Field(default_factory=list)
    creates: List[ManifestCreateEntry] = Field(default_factory=list)
    ambiguous: List[ManifestUpdateEntry] = Field(default_factory=list)
