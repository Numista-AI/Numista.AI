"""
SD Card Lot Card OCR prompts, deterministic grouping state machine, boundary
edit/undo helpers, Stage 2 extraction post-validators, and JSON/CSV exporters.

Enforces non-negotiable domain rules in code:
- Blank-mint rule + pre-1980 "P" hallucination guard (NEVER invokes Rule 10
  auto-Philadelphia inference).
- Scoped raw vs certified grade rule (coins & currency only).
- Strict uploaded-filename allowlist validation (AI cannot invent filenames).
- Hardened CSV formula-injection neutralization and Greysheet bid/ask stripping.
"""

from __future__ import annotations

import copy
import csv
import io
import json
import re
import uuid
from datetime import datetime, timezone
from typing import Any, Dict, List, Literal, Optional, Sequence, Tuple

from PIL import Image
from pydantic import BaseModel, Field

from services.denomination_normalizer import normalize_denomination
from services.mint_helpers import read_mint_mark

LOT_CARD_CONFIDENCE_THRESHOLD = 0.75
MAX_LOT_PHOTOS = 30
MEGA_LOT_WINDOW_THRESHOLD = 12
MEGA_LOT_WINDOW_SIZE = 10
MEGA_LOT_WINDOW_OVERLAP = 2

VALID_CATEGORIES = (
    "coin",
    "currency",
    "stamp",
    "postcard",
    "depression_glass",
    "art",
    "other",
)
VALID_PHOTO_ROLES = (
    "lot_anchor_overview",
    "item_obverse",
    "item_reverse",
    "detail_macro",
    "slab_label",
    "group_overview",
    "other",
)
CERTIFIED_GRADERS = frozenset(
    {"PCGS", "NGC", "ANACS", "CACG", "ICG", "CGC", "PMG", "PCGS BANKNOTE", "PSE"}
)
_EXTRA_MINT_PLACEHOLDERS = frozenset(
    {
        "none",
        "(none)",
        "null",
        "n/a",
        "nan",
        "nmm",
        "no mint mark",
        "philadelphia",
        "philly",
        "unknown",
        "not visible",
        "no mint",
        "?",
        "-",
        "--",
        "unverified",
        "blank",
    }
)
_MINT_MARK_TO_FACILITY = {
    "D": "Denver",
    "S": "San Francisco",
    "O": "New Orleans",
    "CC": "Carson City",
    "W": "West Point",
    "C": "Charlotte",
    "P": "Philadelphia",
}
_LOT_PREFIX_RE = re.compile(r"^(?:(?:lot|no\.?)\s*[:#-]?\s*|#\s*)", re.IGNORECASE)
_LOT_NUMBER_VALID_RE = re.compile(r"^[A-Za-z0-9_-]{1,16}$")
_LOT_PREF_NUM_RE = re.compile(r"^([A-Za-z]{1,4})0*([1-9]\d{0,4})$")
_LOT_SEQ_RE = re.compile(r"^([A-Z]{0,4})([1-9]\d{0,4})$")
_YEAR_4_RE = re.compile(r"^(\d{4})")
_RAW_NUMERIC_GRADE_RE = re.compile(
    r"\b(MS|PR|PF|AU|XF|EF|VF|F|VG|G|AG|FR|PO|SP|PL|DMPL|CU|EPQ|PPQ)[- ]?\d{1,2}(?:\+|★|\s*UCAM|\s*CAM|\s*DCAM|\s*Details)?\b",
    re.IGNORECASE,
)
_ROTATE_180_MAP = {"0": "0", "1": "1", "6": "9", "8": "8", "9": "6"}
_GREYSHEET_KEYS = frozenset(
    {"greysheetBid", "greysheet_bid", "greysheetAsk", "greysheet_ask", "bid_total"}
)

STAGE1_LOT_CARD_PROMPT = """You are inspecting sequential photos taken from a collector's digital camera SD card during an offline estate inventory.
For EACH photo (identified by its seq_index and filename header), detect whether a PHYSICAL Lot Card is placed in the scene.

CRITICAL ANTI-FALSE-POSITIVE & NON-GUESSING RULES:
- Set has_lot_card = true ONLY when a physical handwritten slip, sticky note, index card, printed Lot Card, or an AJsCollections.Ai thermal sticker/label (e.g., "LOT 1", "LOT 4", "LOT AJ42", "AJ42", "AJLOT:AJ42", "14", "1", "2") is placed in the frame specifically to identify the Lot.
- Thermal labels also carry an MM/YY month/year date stamp (e.g., "12/26", "01/27") and "AJsCollections.Ai". NEVER treat the MM/YY date stamp as a lot number.
- Support BOTH new letter-prefixed codes (e.g., "AJ1"–"AJ1000") AND old number-only Letter Lot Cards / handwritten numbers ("1", "2", "3"...).
- ACCURACY FIRST — NEVER GUESS A LOT NUMBER: If a Lot Card or thermal label is physically visible in the photo, set has_lot_card = true, MUST NOT guess obscured/blurred/glared/partially covered digits: set detected_lot_number = "", lot_card_confidence = 0.0, and is_blurry_or_glare = true so the photo is held in UNASSIGNED for manual confirmation.
- If 2 or more distinct Lot Cards / Lot Numbers appear in the same photo, set multiple_cards_in_frame = true, detected_lot_number = "", and lot_card_confidence = 0.0.
- NEVER treat any of the following as a Lot Card:
  * Month/year thermal date stamps ("12/26")
  * Coin dates ("1881", "1921", "1964")
  * Coin denominations ("$1", "5 CENTS", "25", "50")
  * Paper currency face values ("$1", "$5", "$20") or serial numbers
  * Handwritten annotations directly on 2x2 cardboard coin flips (prices, years, grades)
  * Stamp or postcard corner numerals, catalog numbers, or postmark dates
  * Rulers, calipers, or measuring grids
  * Certified slab grades ("MS63", "PR70") or certification numbers
  * Old price tags or auction/garage-sale stickers

Return strict JSON matching:
{
  "photos": [
    {
      "seq_index": 0,
      "has_lot_card": true,
      "detected_lot_number": "4",
      "lot_card_confidence": 0.96,
      "card_evidence": "Bold black marker 'LOT 4' on yellow sticky note in upper-left corner",
      "card_orientation_ambiguous": false,
      "alternative_lot_number": "",
      "multiple_cards_in_frame": false,
      "photo_role": "lot_anchor_overview",
      "estimated_item_count": 3,
      "is_blurry_or_glare": false,
      "quality_note": ""
    }
  ]
}
Allowed photo_role values: lot_anchor_overview, item_obverse, item_reverse, detail_macro, slab_label, group_overview, other.
Return one entry for EVERY input photo in exact seq_index order."""

STAGE2_LOT_EXTRACTION_PROMPT = """You are cataloging Lot #{lot_number} from sequential high-resolution digital camera photos of an estate/collectibles collection (Coins, Paper Currency, Stamps, Postcards, Depression Glass, Art, and Other Collectibles).

CRITICAL RULES:
1. SINGLE ITEM vs MULTI-PIECE SET / TRAY NO-ROLLUP:
   - Default to is_multi_item_lot = false (1 item) when all photos show angles/front/back/close-ups of ONE physical item.
   - Set is_multi_item_lot = true and emit STRICTLY ONE item entry per physical coin/slab/note when a tray, album page, or group shot shows multiple items. NEVER roll up a multi-item tray into a range summary (e.g., NEVER write "28 Half Dollars 1939-1976").
   - Record slot_position (e.g., "R1C1", "Slot 3") when items sit in an album page, box row, or 2x2 flip grid.
   - For each item, list ONLY exact filenames from the provided photo headers in source_filenames (never invent filenames).
2. BLANK-MINT & MONOGRAM RULE (NON-NEGOTIABLE):
   - Set mint_mark_visible_in_photo = true ONLY if you can CLEARLY read a mint mark letter on the coin or on a certified slab label in one of the photos.
   - Distinguish the Walking Liberty Half Dollar reverse designer monogram "AW" (near the Eagle's tail feathers) from the actual mint mark on the lower-left rim near "HALF DOLLAR". NEVER mistake "AW" for a "W" mint mark.
   - If no mint mark is clearly visible, set mint_mark_visible_in_photo = false, mint_mark = "", mint = "", and add "verify_mint_mark" to needs_physical_verification.
   - NEVER guess or invent "Philadelphia" or "P" when no mint mark is visible.
3. RAW vs CERTIFIED GRADE & MARKETING HOLDER RULE:
   - True third-party grading (TPG) slabs ONLY: PCGS, NGC, ANACS, CACG, ICG, CGC, PMG, PCGS Banknote, PSE. Set is_third_party_graded = true and holder_type = "TPG_Slab" (e.g. "PCGS" / "NGC") ONLY for those slabs.
   - Marketing/promotional holders (e.g., PCS Stamps & Coins, Littleton, Bradford Exchange, US Mint capsule) are NOT TPG slabs: set is_third_party_graded = false, holder_type = "Marketing_Holder" (e.g. "PCS Folder", "2x2 Flip", "Capsule", "Raw"), and NEVER assign a numeric Sheldon/currency grade unless a true TPG cert/grade is printed.
   - NEVER invent numeric grades for uncertified/raw items.
4. PHOTO READ QUALITY & BOX ANOMALIES:
   - Set photo_read_quality = "clear" ONLY when date, denomination, and obverse/reverse identity are legible; otherwise set "needs_review" or "unreadable" and add "glare_or_blur_retake".
   - If an item visibly conflicts with its box/holder label (e.g., a 1922-D inside a San Francisco box), record it in container_anomaly_note.
5. ALLOWED category VALUES: coin, currency, stamp, postcard, depression_glass, art, other.
6. ALLOWED needs_physical_verification FLAGS: verify_mint_mark, check_watermark_or_perforation, check_uv_uranium_glow, authenticity_check, weigh_or_measure, glare_or_blur_retake, verify_grade_physically.
{prior_context_block}
Return strict JSON matching:
{{
  "lot_number": "{lot_number}",
  "is_multi_item_lot": false,
  "items": [
    {{
      "merge_into_item_index": null,
      "title": "...",
      "category": "coin",
      "country_origin": "United States",
      "year_or_era": "1881",
      "denomination": "Dollar",
      "program_series": "Morgan Dollar",
      "theme_subject": "",
      "variety": "",
      "mint_mark_visible_in_photo": false,
      "mint_mark_evidence": "",
      "mint_mark": "",
      "mint": "",
      "maker_or_artist": "",
      "grading_service": "",
      "cert_number": "",
      "slot_position": "",
      "holder_type": "",
      "is_third_party_graded": false,
      "photo_read_quality": "clear",
      "container_anomaly_note": "",
      "condition": "Ungraded / Raw",
      "condition_notes": "",
      "metal_or_material": "",
      "confidence_level": "High",
      "ai_confidence_score": 0.90,
      "needs_physical_verification": [],
      "estimated_collector_notes": "",
      "source_filenames": ["IMG_0001.JPG"],
      "obverse_filename": "IMG_0001.JPG",
      "reverse_filename": ""
    }}
  ]
}}"""


class Stage1PhotoResult(BaseModel):
    seq_index: int
    has_lot_card: bool = False
    detected_lot_number: str = ""
    lot_card_confidence: float = Field(default=0.0, ge=0.0, le=1.0)
    card_evidence: str = ""
    card_orientation_ambiguous: bool = False
    alternative_lot_number: str = ""
    multiple_cards_in_frame: bool = False
    photo_role: str = "other"
    estimated_item_count: int = Field(default=1, ge=0, le=100)
    is_blurry_or_glare: bool = False
    quality_note: str = ""


class Stage1BatchResponse(BaseModel):
    photos: List[Stage1PhotoResult] = Field(default_factory=list)


class Stage2ExtractedItem(BaseModel):
    merge_into_item_index: Optional[int] = None
    title: str = ""
    category: str = "other"
    country_origin: str = ""
    year_or_era: str = ""
    denomination: str = ""
    program_series: str = ""
    theme_subject: str = ""
    variety: str = ""
    mint_mark_visible_in_photo: bool = False
    mint_mark_evidence: str = ""
    mint_mark: str = ""
    mint: str = ""
    maker_or_artist: str = ""
    grading_service: str = ""
    cert_number: str = ""
    slot_position: Optional[str] = None
    holder_type: Optional[str] = None
    is_third_party_graded: bool = False
    photo_read_quality: str = "clear"
    container_anomaly_note: Optional[str] = None
    condition: str = "Ungraded / Raw"
    condition_notes: str = ""
    metal_or_material: str = ""
    confidence_level: str = "Medium"
    ai_confidence_score: float = Field(default=0.75, ge=0.0, le=1.0)
    needs_physical_verification: List[str] = Field(default_factory=list)
    estimated_collector_notes: str = ""
    source_filenames: List[str] = Field(default_factory=list)
    obverse_filename: str = ""
    reverse_filename: str = ""


class Stage2LotResponse(BaseModel):
    lot_number: str = ""
    is_multi_item_lot: bool = False
    items: List[Stage2ExtractedItem] = Field(default_factory=list)


def strip_json_fences(raw_text: str) -> str:
    text = (raw_text or "").strip()
    if text.startswith("```"):
        parts = text.split("\n", 1)
        text = parts[1] if len(parts) > 1 else text[3:]
        if "```" in text:
            text = text.rsplit("```", 1)[0]
    return text.strip()


def normalize_lot_number(raw: Any) -> str:
    """Normalize Lot Card text (e.g., 'LOT 04' -> '4', '#12' -> '12', 'LOT AJ004' -> 'AJ4', '4a' -> '4A')."""
    text = str(raw or "").strip()
    if not text:
        return ""
    text = _LOT_PREFIX_RE.sub("", text).strip()
    text = re.sub(r"\s+", "", text)
    if text.isdigit():
        stripped = text.lstrip("0")
        text = stripped if stripped else "0"
    else:
        m_pref = _LOT_PREF_NUM_RE.match(text)
        if m_pref:
            prefix = m_pref.group(1).upper()
            if prefix not in ("LOT", "NO"):
                text = f"{prefix}{int(m_pref.group(2))}"
    if not _LOT_NUMBER_VALID_RE.match(text):
        return ""
    return text.upper() if any(ch.isalpha() for ch in text) else text


def is_unassigned_lot(lot: Dict[str, Any]) -> bool:
    """Return True for both leading ('lot_unassigned') and mid-sequence ('lot_unassigned_<uuid8>') buckets."""
    lid = str(lot.get("lot_doc_id") or "").strip()
    lot_num = str(lot.get("lot_number") or "").strip().upper()
    return lid == "lot_unassigned" or lid.startswith("lot_unassigned_") or lot_num == "UNASSIGNED"


def rotated_180_number(num_str: str) -> Optional[str]:
    """Return 180-degree rotated string for rotatable digits (e.g. '6'->'9', '16'->'91', '68'->'89')."""
    if not num_str or not num_str.isdigit():
        return None
    if any(ch not in _ROTATE_180_MAP for ch in num_str):
        return None
    rotated = "".join(_ROTATE_180_MAP[ch] for ch in reversed(num_str))
    stripped = rotated.lstrip("0") or "0"
    return stripped if stripped != num_str else None


def index_to_sub_item(idx: int) -> str:
    """Deterministic multi-piece suffix: 0->'a', 25->'z', 26->'aa', 27->'ab'."""
    if idx < 0:
        raise ValueError("index must be >= 0")
    chars: List[str] = []
    n = idx
    while True:
        chars.append(chr(ord("a") + (n % 26)))
        n = (n // 26) - 1
        if n < 0:
            break
    return "".join(reversed(chars))


def category_to_item_type(category: str) -> str:
    c = (category or "other").strip().lower()
    if c == "coin":
        return "coin"
    if c == "currency":
        return "paper_currency"
    return "collectible"


def _photo_problem_warnings(p: Dict[str, Any]) -> List[str]:
    """Return active per-photo Stage 1 warning codes that require explicit human resolution."""
    warns: List[str] = []
    if p.get("stage1_status") == "error":
        warns.append("stage1_detection_failed")
    if p.get("multiple_cards_in_frame"):
        warns.append("multiple_cards_in_frame")
    elif p.get("has_lot_card") and not str(p.get("detected_lot_number") or "").strip():
        warns.append("unreadable_lot_card")
    if p.get("has_lot_card") and str(p.get("detected_lot_number") or "").strip() and float(p.get("lot_card_confidence") or 0.0) < LOT_CARD_CONFIDENCE_THRESHOLD:
        warns.append("low_confidence_lot_card")
    if p.get("card_orientation_ambiguous"):
        warns.append("possible_upside_down_6_or_9")
    return warns


def _next_split_group_label(lots: Sequence[Dict[str, Any]]) -> str:
    """Return the next unused neutral split label ('Group A', 'Group B', ...) that cannot be mistaken for a Lot #."""
    used = {
        str(l.get("display_group_name") or "").strip().lower()
        for l in lots
        if str(l.get("display_group_name") or "").strip()
    }
    idx = 0
    while True:
        candidate = f"Group {index_to_sub_item(idx).upper()}"
        if candidate.lower() not in used:
            return candidate
        idx += 1


def infer_currency_type(title: str, program_series: str = "", country: str = "") -> str:
    """Map currency items to exact 5 US keys in currency_collection_screen.dart:217-223."""
    hay = f"{title} {program_series}".lower()
    if "silver certificate" in hay:
        return "silver_certificate"
    if "gold certificate" in hay:
        return "gold_certificate"
    if "federal reserve" in hay:
        return "federal_reserve_note"
    if "legal tender" in hay or "united states note" in hay:
        return "legal_tender"
    if "national bank" in hay or "national currency" in hay:
        return "national_bank_note"
    c = (country or "").strip().lower()
    if c in ("", "usa", "us", "united states", "united states of america"):
        return "currency"
    return "world_currency"


def score_to_confidence_level(score: float) -> str:
    if score >= 0.85:
        return "High"
    if score >= 0.60:
        return "Medium"
    return "Low"


def parse_stage1_response(raw_text: str, expected_seqs: Sequence[int]) -> Dict[int, Stage1PhotoResult]:
    """Parse Stage 1 JSON wrapper into {seq_index: Stage1PhotoResult}, tolerating fenced JSON."""
    cleaned = strip_json_fences(raw_text)
    payload = json.loads(cleaned)
    if isinstance(payload, list):
        payload = {"photos": payload}
    parsed = Stage1BatchResponse.model_validate(payload)
    expected_set = set(expected_seqs)
    out: Dict[int, Stage1PhotoResult] = {}
    for p in parsed.photos:
        if p.seq_index in expected_set:
            p.detected_lot_number = normalize_lot_number(p.detected_lot_number)
            p.alternative_lot_number = normalize_lot_number(p.alternative_lot_number)
            if p.photo_role not in VALID_PHOTO_ROLES:
                p.photo_role = "other"
            out[p.seq_index] = p
    return out


def recompute_lot_warnings(lots: List[Dict[str, Any]], photos_by_seq: Dict[int, Dict[str, Any]]) -> List[Dict[str, Any]]:
    """
    Recompute sort_order, source_filenames, sequence_warnings, suggested_lot_number,
    and needs_boundary_review deterministically across all lots.
    """
    ordered = sorted(
        lots,
        key=lambda l: int(l.get("first_seq_index", 0)),
    )
    for idx, lot in enumerate(ordered):
        seqs = sorted(int(s) for s in lot.get("photo_seqs", []) if not photos_by_seq.get(int(s), {}).get("dropped"))
        lot["photo_seqs"] = seqs
        lot["sort_order"] = idx
        lot["first_seq_index"] = seqs[0] if seqs else int(lot.get("first_seq_index", 0))
        if seqs and lot.get("anchor_seq") not in seqs:
            lot["anchor_seq"] = seqs[0]
        lot["source_filenames"] = [
            photos_by_seq[s].get("display_source_filename") or photos_by_seq[s].get("source_filename") or ""
            for s in seqs
            if s in photos_by_seq
        ]

    # Collect photo-level warnings & reset sequence warnings
    seen_lot_numbers: Dict[str, int] = {}
    for lot in ordered:
        lot.setdefault("display_group_name", "")
        resolved_set = {int(x) for x in (lot.get("resolved_problem_seqs") or [])}
        warnings: List[str] = []
        needs_review = False
        lot["suggested_lot_number"] = ""
        lot_num = str(lot.get("lot_number") or "").strip()

        if is_unassigned_lot(lot):
            has_multi = any(
                bool((photos_by_seq.get(s) or {}).get("multiple_cards_in_frame"))
                for s in lot["photo_seqs"]
            )
            has_non_multi_card_issue = any(
                bool((photos_by_seq.get(s) or {}).get("has_lot_card"))
                and not bool((photos_by_seq.get(s) or {}).get("multiple_cards_in_frame"))
                for s in lot["photo_seqs"]
            )
            if lot.get("lot_doc_id") == "lot_unassigned" and lot["sort_order"] == 0 and not has_multi and not has_non_multi_card_issue:
                warnings.append("leading_unassigned_photos")
            elif str(lot.get("display_group_name") or "").strip() and not has_multi and not has_non_multi_card_issue:
                warnings.append("unassigned_split_group")
            elif has_non_multi_card_issue or not has_multi:
                warnings.append("unreadable_lot_card")
            needs_review = True
        else:
            if lot_num in seen_lot_numbers:
                warnings.append("non_adjacent_duplicate_lot")
                needs_review = True
            else:
                seen_lot_numbers[lot_num] = lot["sort_order"]

        if len(lot["photo_seqs"]) > MAX_LOT_PHOTOS:
            warnings.append("lot_exceeds_30_photos")
            needs_review = True

        # Propagate per-photo Stage 1 problem flags until each problem photo is resolved individually
        tentative = ""
        for s in lot["photo_seqs"]:
            p = photos_by_seq.get(s) or {}
            photo_warns = _photo_problem_warnings(p)
            if not photo_warns:
                continue
            if int(s) in resolved_set:
                continue
            if lot.get("user_edited") and "resolved_problem_seqs" not in lot and not p.get("multiple_cards_in_frame"):
                # Preserve legacy single-warning dismissal behavior on pre-fix manually edited lots
                continue
            for w in photo_warns:
                if w not in warnings:
                    warnings.append(w)
            needs_review = True
            if "low_confidence_lot_card" in photo_warns and not tentative and p.get("detected_lot_number"):
                tentative = str(p["detected_lot_number"])
            if "possible_upside_down_6_or_9" in photo_warns:
                alt = normalize_lot_number(p.get("alternative_lot_number") or "")
                if alt:
                    lot["suggested_lot_number"] = alt

        lot["tentative_lot_number"] = tentative
        lot["sequence_warnings"] = warnings
        lot["needs_boundary_review"] = needs_review

    # Sequence monotonicity (supports prefixed AJ1->AJ2->AJ4 & numeric 1->2->4) + 180-deg 6/9 check
    seq_lots: List[Tuple[Dict[str, Any], str, int]] = []
    for lot in ordered:
        if is_unassigned_lot(lot):
            continue
        m_seq = _LOT_SEQ_RE.match(str(lot.get("lot_number") or "").strip())
        if m_seq:
            seq_lots.append((lot, m_seq.group(1), int(m_seq.group(2))))

    rotated_indices: set[int] = set()
    for i, (lot, prefix, _) in enumerate(seq_lots):
        if prefix != "":
            continue
        curr_str = str(lot["lot_number"])
        rot = rotated_180_number(curr_str)
        if rot and i > 0 and i + 1 < len(seq_lots):
            prev_lot, prev_pref, prev_n = seq_lots[i - 1]
            next_lot, next_pref, next_n = seq_lots[i + 1]
            if prev_pref == "" and next_pref == "" and int(rot) == prev_n + 1 and next_n == prev_n + 2:
                if "possible_upside_down_6_or_9" not in lot["sequence_warnings"]:
                    lot["sequence_warnings"].append("possible_upside_down_6_or_9")
                lot["suggested_lot_number"] = rot
                lot["needs_boundary_review"] = True
                rotated_indices.add(i)

    for i in range(1, len(seq_lots)):
        if i in rotated_indices:
            continue
        prev_idx = i - 1
        prev_lot, prev_pref, prev_n = seq_lots[prev_idx]
        curr_lot, curr_pref, curr_n = seq_lots[i]
        if prev_pref != curr_pref:
            continue
        if prev_idx in rotated_indices and prev_lot.get("suggested_lot_number", "").isdigit():
            prev_n = int(prev_lot["suggested_lot_number"])

        if curr_n < prev_n:
            if "out_of_order_lot_number" not in curr_lot["sequence_warnings"]:
                curr_lot["sequence_warnings"].append("out_of_order_lot_number")
            curr_lot["needs_boundary_review"] = True
        elif curr_n > prev_n + 10:
            if "large_lot_jump_check" not in curr_lot["sequence_warnings"]:
                curr_lot["sequence_warnings"].append("large_lot_jump_check")
            curr_lot["needs_boundary_review"] = True
        elif curr_n > prev_n + 1:
            if "skipped_lot_number" not in curr_lot["sequence_warnings"]:
                curr_lot["sequence_warnings"].append("skipped_lot_number")

    return ordered


def group_photos_into_lots(photos: Sequence[Dict[str, Any]]) -> List[Dict[str, Any]]:
    """
    Deterministic Stage 1 state machine grouping sequential non-dropped photos into Lots.
    Never guesses: unreadable or multi-card frames break into an UNASSIGNED review bucket.
    """
    ordered = sorted(
        [p for p in photos if not p.get("dropped")],
        key=lambda x: int(x.get("seq_index", 0)),
    )
    photos_by_seq = {int(p["seq_index"]): p for p in photos}
    lots: List[Dict[str, Any]] = []
    current_lot: Optional[Dict[str, Any]] = None

    for p in ordered:
        seq = int(p["seq_index"])
        has_card = bool(p.get("has_lot_card"))
        det_num = normalize_lot_number(p.get("detected_lot_number") or "")
        conf = float(p.get("lot_card_confidence") or 0.0)
        multi = bool(p.get("multiple_cards_in_frame"))

        is_strong_card = has_card and bool(det_num) and conf >= LOT_CARD_CONFIDENCE_THRESHOLD and not multi

        if is_strong_card:
            if current_lot is not None and current_lot["lot_number"] == det_num:
                # Same-lot repeat guard (collector left Card N sitting in frame for close-up)
                current_lot["photo_seqs"].append(seq)
            else:
                new_lot = {
                    "lot_doc_id": f"lot_{uuid.uuid4().hex[:8]}",
                    "sort_order": len(lots),
                    "first_seq_index": seq,
                    "lot_number": det_num,
                    "display_group_name": "",
                    "photo_seqs": [seq],
                    "resolved_problem_seqs": [],
                    "source_filenames": [],
                    "anchor_seq": seq,
                    "needs_boundary_review": False,
                    "sequence_warnings": [],
                    "tentative_lot_number": "",
                    "suggested_lot_number": "",
                    "user_edited": False,
                    "extraction_status": "pending",
                    "lease_expires_at": None,
                    "next_window_index": 0,
                    "extraction_error": "",
                }
                lots.append(new_lot)
                current_lot = new_lot
        elif has_card:
            # Unreadable, glared, low-confidence, or multiple-QR card: NEVER guess, NEVER absorb into prior Lot,
            # and keep each distinct problem card in its own separate UNASSIGNED review bucket!
            unassigned_lid = "lot_unassigned" if not lots else f"lot_unassigned_{uuid.uuid4().hex[:8]}"
            initial_warning = "multiple_cards_in_frame" if multi else "unreadable_lot_card"
            unassigned = {
                "lot_doc_id": unassigned_lid,
                "sort_order": len(lots),
                "first_seq_index": seq,
                "lot_number": "UNASSIGNED",
                "display_group_name": "",
                "photo_seqs": [seq],
                "resolved_problem_seqs": [],
                "source_filenames": [],
                "anchor_seq": seq,
                "needs_boundary_review": True,
                "sequence_warnings": [initial_warning],
                "tentative_lot_number": "",
                "suggested_lot_number": "",
                "user_edited": False,
                "extraction_status": "pending",
                "lease_expires_at": None,
                "next_window_index": 0,
                "extraction_error": "",
            }
            lots.append(unassigned)
            current_lot = unassigned
        else:
            if current_lot is None:
                unassigned = {
                    "lot_doc_id": "lot_unassigned",
                    "sort_order": 0,
                    "first_seq_index": seq,
                    "lot_number": "UNASSIGNED",
                    "display_group_name": "",
                    "photo_seqs": [seq],
                    "resolved_problem_seqs": [],
                    "source_filenames": [],
                    "anchor_seq": seq,
                    "needs_boundary_review": True,
                    "sequence_warnings": ["leading_unassigned_photos"],
                    "tentative_lot_number": "",
                    "suggested_lot_number": "",
                    "user_edited": False,
                    "extraction_status": "pending",
                    "lease_expires_at": None,
                    "next_window_index": 0,
                    "extraction_error": "",
                }
                lots.append(unassigned)
                current_lot = unassigned
            else:
                current_lot["photo_seqs"].append(seq)

    return recompute_lot_warnings(lots, photos_by_seq)


def _build_undo_snapshot(lots: Sequence[Dict[str, Any]], photos: Sequence[Dict[str, Any]]) -> Dict[str, Any]:
    return {
        "lots": [
            {
                "lot_doc_id": l["lot_doc_id"],
                "lot_number": l["lot_number"],
                "display_group_name": str(l.get("display_group_name") or ""),
                "first_seq_index": l["first_seq_index"],
                "anchor_seq": l["anchor_seq"],
                "photo_seqs": list(l["photo_seqs"]),
                "resolved_problem_seqs": list(l.get("resolved_problem_seqs") or []),
                "user_edited": bool(l.get("user_edited")),
                "extraction_status": l.get("extraction_status", "pending"),
            }
            for l in lots
        ],
        "dropped_seqs": sorted(int(p["seq_index"]) for p in photos if p.get("dropped")),
        "saved_at": datetime.now(timezone.utc).isoformat(),
    }


def apply_lot_mutation(
    lots: Sequence[Dict[str, Any]],
    photos: Sequence[Dict[str, Any]],
    action: str,
    params: Dict[str, Any],
    undo_snapshot: Optional[Dict[str, Any]] = None,
    committed_lot_ids: Optional[set[str]] = None,
) -> Tuple[List[Dict[str, Any]], List[Dict[str, Any]], Optional[Dict[str, Any]], List[str]]:
    """
    Apply one of the 7 PATCH /lots actions cleanly and return:
    (updated_lots, updated_photos, next_undo_snapshot, invalidated_lot_ids).
    """
    committed_set = committed_lot_ids or set()
    lots_copy = copy.deepcopy(list(lots))
    photos_copy = copy.deepcopy(list(photos))
    photos_by_seq = {int(p["seq_index"]): p for p in photos_copy}
    lots_by_id = {l["lot_doc_id"]: l for l in lots_copy}

    def _guard_not_committed(lot_id: str) -> None:
        if lot_id in committed_set:
            raise PermissionError(f"Lot {lot_id} already has committed items and cannot be restructured.")

    if action == "undo":
        if not undo_snapshot or not isinstance(undo_snapshot.get("lots"), list):
            raise ValueError("No undo snapshot available.")
        dropped_set = set(int(s) for s in undo_snapshot.get("dropped_seqs", []))
        for p in photos_copy:
            p["dropped"] = int(p["seq_index"]) in dropped_set
        restored: List[Dict[str, Any]] = []
        invalidated = list(lots_by_id.keys())
        for snap_lot in undo_snapshot["lots"]:
            lid = snap_lot["lot_doc_id"]
            if lid not in invalidated:
                invalidated.append(lid)
            restored.append(
                {
                    "lot_doc_id": lid,
                    "sort_order": 0,
                    "first_seq_index": int(snap_lot["first_seq_index"]),
                    "lot_number": str(snap_lot["lot_number"]),
                    "display_group_name": str(snap_lot.get("display_group_name") or ""),
                    "photo_seqs": list(snap_lot["photo_seqs"]),
                    "resolved_problem_seqs": list(snap_lot.get("resolved_problem_seqs") or []),
                    "source_filenames": [],
                    "anchor_seq": int(snap_lot["anchor_seq"]),
                    "needs_boundary_review": False,
                    "sequence_warnings": [],
                    "tentative_lot_number": "",
                    "suggested_lot_number": "",
                    "user_edited": bool(snap_lot.get("user_edited", True)),
                    "extraction_status": "pending",
                    "lease_expires_at": None,
                    "next_window_index": 0,
                    "extraction_error": "",
                }
            )
        recomputed = recompute_lot_warnings(restored, photos_by_seq)
        return recomputed, photos_copy, None, invalidated

    next_undo = _build_undo_snapshot(lots_copy, photos_copy)
    invalidated: List[str] = []

    if action == "rename_lot":
        lid = str(params.get("lot_doc_id") or "").strip()
        if lid not in lots_by_id:
            raise KeyError("Lot not found.")
        _guard_not_committed(lid)
        new_num = normalize_lot_number(params.get("new_lot_number") or "")
        if not new_num:
            raise ValueError("new_lot_number must be 1..16 alphanumeric characters.")
        lot = lots_by_id[lid]
        resolved_set = {int(x) for x in (lot.get("resolved_problem_seqs") or [])}
        unresolved_problem_seqs = [
            int(s)
            for s in lot.get("photo_seqs", [])
            if _photo_problem_warnings(photos_by_seq.get(int(s)) or {}) and int(s) not in resolved_set
        ]
        # Only auto-resolve when at most 1 unresolved problem photo exists in this bucket.
        # If 2+ problem photos sit in the same bucket, keep every conflict/unreadable flag active
        # until a human splits and resolves each photo individually.
        if len(unresolved_problem_seqs) <= 1:
            resolved_set.update(unresolved_problem_seqs)
        lot["resolved_problem_seqs"] = sorted(resolved_set)
        if is_unassigned_lot(lot):
            # Promote leading OR mid-sequence unassigned lot (lot_unassigned / lot_unassigned_<uuid8>) to a real lot ID
            new_lid = f"lot_{uuid.uuid4().hex[:8]}"
            lot["lot_doc_id"] = new_lid
            invalidated.extend([lid, new_lid])
        else:
            invalidated.append(lid)
        lot["lot_number"] = new_num
        lot["display_group_name"] = ""
        lot["user_edited"] = True
        lot["extraction_status"] = "pending"
        lot["next_window_index"] = 0

    elif action == "split_at_seq":
        lid = str(params.get("lot_doc_id") or "").strip()
        if lid not in lots_by_id:
            raise KeyError("Lot not found.")
        _guard_not_committed(lid)
        seq = params.get("seq_index")
        if seq is None:
            raise ValueError("seq_index is required.")
        seq_i = int(seq)
        lot = lots_by_id[lid]
        seqs = sorted(int(s) for s in lot.get("photo_seqs", []))
        if seq_i not in seqs or seq_i == seqs[0]:
            raise ValueError("seq_index must be a photo inside the lot after its first photo.")
        left_seqs = [s for s in seqs if s < seq_i]
        right_seqs = [s for s in seqs if s >= seq_i]
        left_set = set(left_seqs)
        right_set = set(right_seqs)
        parent_resolved = {int(x) for x in (lot.get("resolved_problem_seqs") or [])}
        lot["resolved_problem_seqs"] = sorted(s for s in parent_resolved if s in left_set)
        right_resolved = sorted(s for s in parent_resolved if s in right_set)

        raw_new = normalize_lot_number(params.get("new_lot_number") or "")
        lot["photo_seqs"] = left_seqs
        lot["user_edited"] = True
        lot["extraction_status"] = "pending"
        lot["next_window_index"] = 0

        if raw_new:
            new_lid = f"lot_{uuid.uuid4().hex[:8]}"
            new_lot_number = raw_new
            new_display_name = ""
            new_needs_review = False
            new_user_edited = True
        else:
            new_lid = f"lot_unassigned_{uuid.uuid4().hex[:8]}"
            new_lot_number = "UNASSIGNED"
            new_display_name = _next_split_group_label(lots_copy)
            new_needs_review = True
            new_user_edited = False

        new_lot = {
            "lot_doc_id": new_lid,
            "sort_order": int(lot.get("sort_order", 0)) + 1,
            "first_seq_index": right_seqs[0],
            "lot_number": new_lot_number,
            "display_group_name": new_display_name,
            "photo_seqs": right_seqs,
            "resolved_problem_seqs": right_resolved,
            "source_filenames": [],
            "anchor_seq": right_seqs[0],
            "needs_boundary_review": new_needs_review,
            "sequence_warnings": [],
            "tentative_lot_number": "",
            "suggested_lot_number": "",
            "user_edited": new_user_edited,
            "extraction_status": "pending",
            "lease_expires_at": None,
            "next_window_index": 0,
            "extraction_error": "",
        }
        lots_copy.append(new_lot)
        invalidated.extend([lid, new_lid])

    elif action == "merge_with_prev":
        lid = str(params.get("lot_doc_id") or "").strip()
        if lid not in lots_by_id:
            raise KeyError("Lot not found.")
        ordered = sorted(lots_copy, key=lambda l: int(l.get("sort_order", 0)))
        pos = next((i for i, l in enumerate(ordered) if l["lot_doc_id"] == lid), -1)
        if pos <= 0:
            raise ValueError("Cannot merge the first lot with a previous lot.")
        prev_lot = ordered[pos - 1]
        curr_lot = ordered[pos]
        _guard_not_committed(lid)
        _guard_not_committed(prev_lot["lot_doc_id"])
        prev_lot["photo_seqs"] = sorted(set(prev_lot["photo_seqs"]) | set(curr_lot["photo_seqs"]))
        prev_lot["resolved_problem_seqs"] = sorted(
            {int(x) for x in (prev_lot.get("resolved_problem_seqs") or [])}
            | {int(x) for x in (curr_lot.get("resolved_problem_seqs") or [])}
        )
        prev_lot["user_edited"] = True
        prev_lot["extraction_status"] = "pending"
        prev_lot["next_window_index"] = 0
        lots_copy = [l for l in lots_copy if l["lot_doc_id"] != lid]
        invalidated.extend([lid, prev_lot["lot_doc_id"]])

    elif action == "merge_lots":
        src_id = str(params.get("source_lot_doc_id") or "").strip()
        tgt_id = str(params.get("target_lot_doc_id") or "").strip()
        if not src_id or not tgt_id or src_id == tgt_id:
            raise ValueError("source_lot_doc_id and target_lot_doc_id must be distinct non-empty IDs.")
        if src_id not in lots_by_id or tgt_id not in lots_by_id:
            raise KeyError("Source or target lot not found.")
        _guard_not_committed(src_id)
        _guard_not_committed(tgt_id)
        src = lots_by_id[src_id]
        tgt = lots_by_id[tgt_id]
        tgt["photo_seqs"] = sorted(set(tgt["photo_seqs"]) | set(src["photo_seqs"]))
        tgt["resolved_problem_seqs"] = sorted(
            {int(x) for x in (tgt.get("resolved_problem_seqs") or [])}
            | {int(x) for x in (src.get("resolved_problem_seqs") or [])}
        )
        tgt["first_seq_index"] = tgt["photo_seqs"][0]
        tgt["user_edited"] = True
        tgt["extraction_status"] = "pending"
        tgt["next_window_index"] = 0
        lots_copy = [l for l in lots_copy if l["lot_doc_id"] != src_id]
        invalidated.extend([src_id, tgt_id])

    elif action == "drop_photo":
        seq = params.get("seq_index")
        if seq is None or int(seq) not in photos_by_seq:
            raise ValueError("Valid seq_index is required.")
        seq_i = int(seq)
        owner_lot = next((l for l in lots_copy if seq_i in l.get("photo_seqs", [])), None)
        if owner_lot:
            _guard_not_committed(owner_lot["lot_doc_id"])
            owner_lot["photo_seqs"] = [s for s in owner_lot["photo_seqs"] if s != seq_i]
            owner_lot["user_edited"] = True
            owner_lot["extraction_status"] = "pending"
            owner_lot["next_window_index"] = 0
            invalidated.append(owner_lot["lot_doc_id"])
            if not owner_lot["photo_seqs"]:
                lots_copy = [l for l in lots_copy if l["lot_doc_id"] != owner_lot["lot_doc_id"]]
            else:
                owner_lot["first_seq_index"] = min(owner_lot["photo_seqs"])
                if owner_lot.get("anchor_seq") == seq_i:
                    owner_lot["anchor_seq"] = owner_lot["first_seq_index"]
        photos_by_seq[seq_i]["dropped"] = True

    elif action == "restore_photo":
        seq = params.get("seq_index")
        if seq is None or int(seq) not in photos_by_seq:
            raise ValueError("Valid seq_index is required.")
        seq_i = int(seq)
        if not photos_by_seq[seq_i].get("dropped"):
            raise ValueError("Photo is not currently hidden/dropped.")
        tgt_id = str(params.get("target_lot_doc_id") or "").strip()
        target_lot: Optional[Dict[str, Any]] = None
        if tgt_id:
            if tgt_id not in lots_by_id:
                raise KeyError("Target lot not found.")
            target_lot = lots_by_id[tgt_id]
        else:
            candidates = [l for l in lots_copy if int(l.get("first_seq_index", 0)) <= seq_i]
            if candidates:
                target_lot = max(candidates, key=lambda l: int(l.get("first_seq_index", 0)))
            elif "lot_unassigned" in lots_by_id:
                target_lot = lots_by_id["lot_unassigned"]
            else:
                target_lot = {
                    "lot_doc_id": "lot_unassigned",
                    "sort_order": 0,
                    "first_seq_index": seq_i,
                    "lot_number": "UNASSIGNED",
                    "photo_seqs": [],
                    "source_filenames": [],
                    "anchor_seq": seq_i,
                    "needs_boundary_review": True,
                    "sequence_warnings": ["leading_unassigned_photos"],
                    "tentative_lot_number": "",
                    "suggested_lot_number": "",
                    "user_edited": True,
                    "extraction_status": "pending",
                    "lease_expires_at": None,
                    "next_window_index": 0,
                    "extraction_error": "",
                }
                lots_copy.append(target_lot)
        _guard_not_committed(target_lot["lot_doc_id"])
        photos_by_seq[seq_i]["dropped"] = False
        target_lot["photo_seqs"] = sorted(set(target_lot["photo_seqs"]) | {seq_i})
        target_lot["first_seq_index"] = min(target_lot["photo_seqs"])
        target_lot["user_edited"] = True
        target_lot["extraction_status"] = "pending"
        target_lot["next_window_index"] = 0
        invalidated.append(target_lot["lot_doc_id"])
    else:
        raise ValueError(f"Unsupported lot action '{action}'.")

    recomputed = recompute_lot_warnings(lots_copy, photos_by_seq)
    return recomputed, photos_copy, next_undo, invalidated


def sanitize_mint_fields(
    *,
    category: str,
    country_origin: str = "United States",
    year_or_era: str,
    denomination: str,
    program_series: str,
    variety: str,
    grading_service: str,
    raw_mint_mark: str,
    raw_mint: str,
    mint_mark_visible_in_photo: bool,
    mint_user_confirmed: bool = False,
) -> Tuple[str, str, bool]:
    """
    Enforce Blank-Mint Rule + Pre-1980 'P' Hallucination Guard.
    Returns (mint_facility, mint_mark, should_flag_verify_mint_mark).
    NEVER invokes resolve_two_field_mint Rule 10 auto-Philadelphia inference.
    """
    if (category or "").strip().lower() != "coin":
        return "", "", False

    raw_mm = (raw_mint_mark or "").strip()
    if raw_mm.lower() in _EXTRA_MINT_PLACEHOLDERS:
        clean_mm = ""
    else:
        clean_mm = read_mint_mark({"mint_mark": raw_mm})
        if clean_mm.lower() in _EXTRA_MINT_PLACEHOLDERS:
            clean_mm = ""

    if not mint_user_confirmed and (not mint_mark_visible_in_photo or not clean_mm):
        return "", "", True

    if not clean_mm:
        # User explicitly confirmed a blank mint mark or facility
        fac = (raw_mint or "").strip()
        if fac.lower() in _EXTRA_MINT_PLACEHOLDERS and fac.lower() != "philadelphia":
            fac = ""
        return (fac if mint_user_confirmed else ""), "", False

    # Pre-1980 "P" hallucination guard for US coins (except 1942-1945 War Nickels & 1979 SBA Dollar or certified slab)
    is_us = (country_origin or "").strip().lower() in ("", "usa", "us", "united states", "united states of america")
    grader_up = (grading_service or "").strip().upper()
    is_certified = grader_up in CERTIFIED_GRADERS
    m_yr = _YEAR_4_RE.match((year_or_era or "").strip())
    int_year = int(m_yr.group(1)) if m_yr else None
    if is_us and clean_mm == "P" and not mint_user_confirmed and not is_certified and int_year is not None and int_year <= 1979:
        hay = f"{denomination} {program_series} {variety}".lower()
        is_war_nickel = 1942 <= int_year <= 1945 and ("nickel" in hay or "5c" in hay or "5 cent" in hay)
        is_1979_sba = int_year == 1979 and ("susan" in hay or "anthony" in hay or "sba" in hay)
        if not is_war_nickel and not is_1979_sba:
            return "", "", True

    if clean_mm == "D" and (raw_mint or "").strip().lower() == "dahlonega":
        facility = "Dahlonega"
    else:
        facility = _MINT_MARK_TO_FACILITY.get(clean_mm, (raw_mint or "").strip())
    if facility.lower() in _EXTRA_MINT_PLACEHOLDERS and clean_mm != "P":
        facility = ""
    return facility, clean_mm, False


def sanitize_condition_grade(
    *,
    category: str,
    grading_service: str,
    raw_condition: str,
) -> Tuple[str, bool]:
    """
    Scoped Raw vs Certified Grade Guard (coins & currency ONLY).
    Returns (clean_condition, should_flag_verify_grade).
    """
    cond = (raw_condition or "").strip() or "Ungraded / Raw"
    if (category or "").strip().lower() not in ("coin", "currency"):
        return cond, False
    grader_up = (grading_service or "").strip().upper()
    if grader_up in CERTIFIED_GRADERS:
        return cond, False
    m = _RAW_NUMERIC_GRADE_RE.search(cond)
    if not m:
        return cond, False
    prefix = m.group(1).upper()
    if prefix in {"MS", "PR", "PF", "SP", "CU", "EPQ", "PPQ", "PL", "DMPL"}:
        return "Uncirculated", True
    return "Circulated", True


def post_validate_extracted_items(
    *,
    lot_number: str,
    lot_doc_id: str,
    sd_batch_id: str,
    raw_items: Sequence[Stage2ExtractedItem],
    lot_photos: Sequence[Dict[str, Any]],
    is_multi_item_lot: bool,
    existing_items: Optional[List[Dict[str, Any]]] = None,
) -> List[Dict[str, Any]]:
    """
    Post-validate Stage 2 extracted items against all domain rules, attach verified
    source_filenames and owner_photos (omitting storage_path/original_storage_path),
    and assign deterministic lot_sub_item / lot_item_id values.
    """
    ordered_photos = sorted(
        [p for p in lot_photos if not p.get("dropped")],
        key=lambda x: int(x.get("seq_index", 0)),
    )
    photo_by_display: Dict[str, Dict[str, Any]] = {}
    lot_source_filenames: List[str] = []
    for p in ordered_photos:
        disp = str(p.get("display_source_filename") or p.get("source_filename") or "").strip()
        if disp:
            photo_by_display[disp] = p
            photo_by_display[disp.lower()] = p
            base = str(p.get("source_filename") or "").strip()
            if base and base.lower() not in photo_by_display:
                photo_by_display[base.lower()] = p
            lot_source_filenames.append(disp)

    anchor_filename = lot_source_filenames[0] if lot_source_filenames else ""
    now_iso = datetime.now(timezone.utc).isoformat()
    results: List[Dict[str, Any]] = copy.deepcopy(existing_items) if existing_items else []

    def _resolve_valid_filenames(candidates: Sequence[str], single_item: bool) -> List[str]:
        if single_item:
            return list(lot_source_filenames)
        valid: List[str] = []
        seen: set[str] = set()
        for fn in candidates:
            clean = str(fn or "").strip()
            matched = photo_by_display.get(clean) or photo_by_display.get(clean.lower())
            if matched:
                canonical = str(matched.get("display_source_filename") or matched.get("source_filename") or "")
                if canonical and canonical not in seen:
                    seen.add(canonical)
                    valid.append(canonical)
        if not valid and anchor_filename:
            valid = [anchor_filename]
        return valid

    def _build_owner_photos(filenames: Sequence[str], obv_fn: str, rev_fn: str) -> Tuple[List[Dict[str, Any]], str, str]:
        owner_photos: List[Dict[str, Any]] = []
        obv_uri = ""
        rev_uri = ""
        for fn in filenames:
            p = photo_by_display.get(fn) or photo_by_display.get(fn.lower())
            if not p:
                continue
            disp_uri = str(p.get("gcs_display_uri") or "")
            orig_uri = str(p.get("gcs_original_uri") or disp_uri)
            seq = int(p.get("seq_index", 0))
            role = str(p.get("photo_role") or "other")
            if obv_fn and fn.lower() == obv_fn.lower():
                role = "item_obverse"
                obv_uri = disp_uri
            elif rev_fn and fn.lower() == rev_fn.lower():
                role = "item_reverse"
                rev_uri = disp_uri
            # Intentionally OMIT storage_path / original_storage_path so CoinDetailScreen._deletePhoto
            # never deletes shared multi-piece overview GCS objects.
            owner_photos.append(
                {
                    "id": f"sd_{sd_batch_id}_{seq:04d}",
                    "url": disp_uri,
                    "original_url": orig_uri,
                    "caption": f"Lot #{lot_number} — {fn}",
                    "uploaded_at": now_iso,
                    "source_filename": fn,
                    "lot_number": lot_number,
                    "photo_role": role,
                }
            )
        if not obv_uri and owner_photos:
            obv_uri = owner_photos[0]["url"]
        if not rev_uri and len(owner_photos) >= 2:
            rev_uri = owner_photos[1]["url"]
        return owner_photos, obv_uri, rev_uri

    single_mode = (not is_multi_item_lot) and len(raw_items) == 1 and not results

    for item in raw_items:
        # Mega-lot cross-window merge into prior extracted item
        if item.merge_into_item_index is not None and 0 <= item.merge_into_item_index < len(results):
            target = results[item.merge_into_item_index]
            extra_fns = _resolve_valid_filenames(item.source_filenames, single_item=False)
            merged_fns = list(dict.fromkeys(list(target.get("source_filenames") or []) + extra_fns))
            target["source_filenames"] = merged_fns
            owner_photos, obv_uri, rev_uri = _build_owner_photos(
                merged_fns,
                item.obverse_filename or "",
                item.reverse_filename or "",
            )
            target["owner_photos"] = owner_photos
            if obv_uri and not target.get("image_url_obverse"):
                target["image_url_obverse"] = obv_uri
            if rev_uri and not target.get("image_url_reverse"):
                target["image_url_reverse"] = rev_uri
            continue

        cat = (item.category or "other").strip().lower()
        if cat not in VALID_CATEGORIES:
            cat = "other"

        denom = (item.denomination or "").strip()
        if cat == "coin" and denom:
            try:
                canon_denom, _, _ = normalize_denomination(
                    denom, country=item.country_origin or "USA", item_type="coin"
                )
                if canon_denom:
                    denom = canon_denom
            except Exception:
                pass

        mint_fac, mint_mark, flag_mint = sanitize_mint_fields(
            category=cat,
            country_origin=item.country_origin or "United States",
            year_or_era=item.year_or_era,
            denomination=denom,
            program_series=item.program_series,
            variety=item.variety,
            grading_service=item.grading_service,
            raw_mint_mark=item.mint_mark,
            raw_mint=item.mint,
            mint_mark_visible_in_photo=item.mint_mark_visible_in_photo,
            mint_user_confirmed=False,
        )

        condition, flag_grade = sanitize_condition_grade(
            category=cat,
            grading_service=item.grading_service,
            raw_condition=item.condition,
        )

        flags = list(dict.fromkeys(str(f).strip() for f in (item.needs_physical_verification or []) if str(f).strip()))
        if flag_mint and "verify_mint_mark" not in flags:
            flags.append("verify_mint_mark")
        if flag_grade and "verify_grade_physically" not in flags:
            flags.append("verify_grade_physically")
        if cat == "depression_glass" and "check_uv_uranium_glow" not in flags:
            flags.append("check_uv_uranium_glow")

        valid_fns = _resolve_valid_filenames(item.source_filenames, single_item=single_mode)
        owner_photos, obv_uri, rev_uri = _build_owner_photos(
            valid_fns, item.obverse_filename, item.reverse_filename
        )

        ai_score = max(0.0, min(1.0, float(item.ai_confidence_score)))
        conf_level = item.confidence_level if item.confidence_level in ("High", "Medium", "Low") else score_to_confidence_level(ai_score)
        title = (item.title or "").strip() or f"Lot #{lot_number} {cat.replace('_', ' ').title()}"
        grader = (item.grading_service or "").strip()
        cert = (item.cert_number or "").strip()

        quality_raw = str(getattr(item, "photo_read_quality", "clear") or "clear").strip().lower()
        if quality_raw not in ("clear", "needs_review", "unreadable"):
            quality_raw = "needs_review"
        holder_str = str(getattr(item, "holder_type", "") or "").strip() or None
        slot_str = str(getattr(item, "slot_position", "") or "").strip() or None
        anomaly_str = str(getattr(item, "container_anomaly_note", "") or "").strip() or None
        is_tpg = bool(getattr(item, "is_third_party_graded", False)) and bool(grader)

        results.append(
            {
                "id": str(uuid.uuid4()),
                "sd_batch_id": sd_batch_id,
                "lot_doc_id": lot_doc_id,
                "lot_number": lot_number,
                "lot_sub_item": "",
                "lot_item_id": lot_number,
                "source_filenames": valid_fns,
                "lot_source_filenames": list(lot_source_filenames),
                "category": cat,
                "item_type": category_to_item_type(cat),
                "title": title,
                "country_origin": (item.country_origin or "United States").strip(),
                "year_or_era": (item.year_or_era or "").strip(),
                "denomination": denom,
                "program_series": (item.program_series or "").strip(),
                "theme_subject": (item.theme_subject or "").strip(),
                "variety": (item.variety or "").strip(),
                "mint": mint_fac,
                "mint_mark": mint_mark,
                "Mint Mark": mint_mark,
                "mint_user_confirmed": False,
                "maker_or_artist": (item.maker_or_artist or "").strip(),
                "grading_service": grader,
                "cert_number": cert,
                "slot_position": slot_str,
                "holder_type": holder_str,
                "is_third_party_graded": is_tpg,
                "photo_read_quality": quality_raw,
                "container_anomaly_note": anomaly_str,
                "condition": condition,
                "condition_notes": (item.condition_notes or "").strip(),
                "material_or_color": (item.metal_or_material or "").strip(),
                "ai_confidence": round(ai_score, 4),
                "confidence_level": conf_level,
                "needs_physical_verification": flags,
                "estimated_collector_notes": (item.estimated_collector_notes or "").strip(),
                "owner_photos": owner_photos,
                "image_url_obverse": obv_uri,
                "image_url_reverse": rev_uri,
                "source": "SD Card Lot Batch",
                "upload_method": "sd_card_lot_batch",
                "source_file": valid_fns[0] if valid_fns else anchor_filename,
                "lot_storage_tag": f"Physical Lot #{lot_number}",
                "excluded_from_commit": False,
                "duplicate_candidates": [],
                "committed_doc_id": None,
                "committed_collection": None,
                "committed_at": None,
                "created_at": now_iso,
            }
        )

    # Assign lot_sub_item / lot_item_id deterministically
    if len(results) > 1 or is_multi_item_lot:
        for idx, rec in enumerate(results):
            sub = index_to_sub_item(idx)
            rec["lot_sub_item"] = sub
            rec["lot_item_id"] = f"{lot_number}{sub}"
    elif len(results) == 1:
        results[0]["lot_sub_item"] = ""
        results[0]["lot_item_id"] = lot_number

    return results


def strip_greysheet_keys(doc: Dict[str, Any]) -> Dict[str, Any]:
    return {k: v for k, v in doc.items() if k not in _GREYSHEET_KEYS}


def clean_csv_cell_hardened(val: Any) -> str:
    """Neutralize CSV formula injection even with leading whitespace/newlines, and flatten line breaks."""
    if val is None:
        return ""
    s = str(val).replace("\r\n", " ").replace("\r", " ").replace("\n", " ")
    stripped = s.lstrip(" \t\r\n")
    if stripped and stripped[0] in "=+-@":
        return f"'{s}"
    return s


def build_batch_export_json(
    batch: Dict[str, Any],
    lots: Sequence[Dict[str, Any]],
    items: Sequence[Dict[str, Any]],
) -> Dict[str, Any]:
    """Build schemaVersion='sd_lot_v1' JSON package linking lot_number, source_filenames, and owner_photos."""
    clean_items = []
    for it in items:
        san = strip_greysheet_keys(dict(it))
        # Ensure JSON serializability of timestamps
        for k in ("created_at", "committed_at", "updated_at"):
            v = san.get(k)
            if hasattr(v, "isoformat"):
                san[k] = v.isoformat()
        clean_items.append(san)

    return {
        "schemaVersion": "sd_lot_v1",
        "batch_id": batch.get("batch_id", ""),
        "session_label": batch.get("session_label", ""),
        "location_label": batch.get("location_label", ""),
        "exported_at": datetime.now(timezone.utc).isoformat(),
        "disclaimer": "Inventory record only — not a certified appraisal.",
        "summary": {
            "total_photos": int(batch.get("uploaded_photo_count", 0)),
            "lot_count": len(lots),
            "item_count": len(clean_items),
        },
        "lots": [
            {
                "lot_doc_id": l.get("lot_doc_id", ""),
                "lot_number": l.get("lot_number", ""),
                "source_filenames": list(l.get("source_filenames") or []),
                "needs_boundary_review": bool(l.get("needs_boundary_review")),
                "sequence_warnings": list(l.get("sequence_warnings") or []),
            }
            for l in lots
        ],
        "items": clean_items,
    }


def generate_quadrant_crops_bytes(
    image_bytes: bytes,
    overlap: float = 0.10,
    max_dim: int = 1024,
) -> List[bytes]:
    """Split a high-res tray/group overview into 4 (2x2) overlapping JPEG quadrant crops."""
    if not image_bytes:
        return []
    ov = max(0.0, min(0.25, float(overlap)))
    crops: List[bytes] = []
    with Image.open(io.BytesIO(image_bytes)) as img:
        rgb = img.convert("RGB")
        w, h = rgb.size
        if w < 64 or h < 64:
            return []
        mid_x = w // 2
        mid_y = h // 2
        pad_x = int(w * ov * 0.5)
        pad_y = int(h * ov * 0.5)
        boxes = [
            (0, 0, min(w, mid_x + pad_x), min(h, mid_y + pad_y)),
            (max(0, mid_x - pad_x), 0, w, min(h, mid_y + pad_y)),
            (0, max(0, mid_y - pad_y), min(w, mid_x + pad_x), h),
            (max(0, mid_x - pad_x), max(0, mid_y - pad_y), w, h),
        ]
        for box in boxes:
            tile = rgb.crop(box)
            tile.thumbnail((max_dim, max_dim), Image.Resampling.LANCZOS)
            buf = io.BytesIO()
            tile.save(buf, format="JPEG", quality=82, exif=b"", icc_profile=None)
            crops.append(buf.getvalue())
    return crops[:4]


CSV_EXPORT_HEADERS = [
    "Session Label",
    "Lot Number",
    "Lot Item ID",
    "Source Filenames",
    "Photo Count",
    "SD Batch ID",
    "Category",
    "Title",
    "Country",
    "Year/Era",
    "Denomination",
    "Program/Series",
    "Mint",
    "Mint Mark",
    "Maker/Artist",
    "Grading Service",
    "Certification Number",
    "Material/Color",
    "Condition",
    "Confidence",
    "Needs Physical Verification",
    "Collector Notes",
    "Possible Duplicate",
    "Created At",
    "Reconciliation Status",
    "Match Score",
    "Matched Doc ID",
    "Slot Position",
    "Holder Type",
    "Photo Read Quality",
    "Container Anomaly Note",
    "Already Staged In Batch",
]


def build_batch_export_csv(
    batch: Dict[str, Any],
    items: Sequence[Dict[str, Any]],
) -> str:
    """Build UTF-8 BOM, Excel-clean, formula-injection-safe CSV export."""
    buf = io.StringIO()
    buf.write("\ufeff")
    writer = csv.writer(buf, lineterminator="\n")
    writer.writerow(CSV_EXPORT_HEADERS)

    session_label = str(batch.get("session_label") or "")
    batch_id = str(batch.get("batch_id") or "")

    for raw in items:
        it = strip_greysheet_keys(dict(raw))
        fns = [str(f) for f in (it.get("source_filenames") or []) if str(f).strip()]
        flags = [str(f) for f in (it.get("needs_physical_verification") or []) if str(f).strip()]
        notes_parts = [
            str(it.get("condition_notes") or "").strip(),
            str(it.get("estimated_collector_notes") or "").strip(),
        ]
        notes = " | ".join(p for p in notes_parts if p)
        dups = it.get("duplicate_candidates") or []
        created = it.get("created_at") or ""
        if hasattr(created, "isoformat"):
            created = created.isoformat()

        row = [
            session_label,
            it.get("lot_number", ""),
            it.get("lot_item_id", ""),
            " | ".join(fns),
            len(fns),
            batch_id,
            it.get("category", ""),
            it.get("title", ""),
            it.get("country_origin", ""),
            it.get("year_or_era", ""),
            it.get("denomination", ""),
            it.get("program_series", ""),
            it.get("mint", ""),
            it.get("mint_mark", ""),
            it.get("maker_or_artist", ""),
            it.get("grading_service", ""),
            it.get("cert_number", ""),
            it.get("material_or_color", ""),
            it.get("condition", ""),
            it.get("confidence_level", ""),
            " | ".join(flags),
            notes,
            "Yes" if dups else "",
            created,
            it.get("reconciliation_status", ""),
            it.get("match_score", ""),
            it.get("matched_doc_id", "") or "",
            it.get("slot_position", "") or "",
            it.get("holder_type", "") or "",
            it.get("photo_read_quality", "") or "",
            it.get("container_anomaly_note", "") or "",
            it.get("already_staged_in_batch_id", "") or "",
        ]
        writer.writerow([clean_csv_cell_hardened(c) for c in row])

    return buf.getvalue()
