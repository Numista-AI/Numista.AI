"""
5-tier post-processing reconciliation service for SD Card Lot Batch items
(BOX-HAND-RECEIPT-AND-SCAN / eaab33f3 carried forward).

All scoring is deterministic, read-only, Greysheet-free, and enforces the hard
guardrail that unreadable/obscured items default to UNKNOWN + skip_hold.
"""
from __future__ import annotations

import re
from datetime import datetime, timezone
from typing import Any, Dict, Iterable, List, Mapping, Optional, Sequence, Tuple

RECONCILIATION_CONFIRMED = "CONFIRMED"
RECONCILIATION_ADD_TO_COLLECTION = "ADD_TO_COLLECTION"
RECONCILIATION_PROBABLE_MATCH = "PROBABLE_MATCH"
RECONCILIATION_POSSIBLE_MATCH = "POSSIBLE_MATCH"
RECONCILIATION_UNKNOWN = "UNKNOWN"

VALID_RECONCILIATION_STATUSES = frozenset(
    {
        RECONCILIATION_CONFIRMED,
        RECONCILIATION_ADD_TO_COLLECTION,
        RECONCILIATION_PROBABLE_MATCH,
        RECONCILIATION_POSSIBLE_MATCH,
        RECONCILIATION_UNKNOWN,
    }
)

VALID_COMMIT_ACTIONS = frozenset({"add_new", "link_existing", "skip_hold"})

_GREYSHEET_KEYS = frozenset(
    {
        "greysheetBid",
        "greysheet_bid",
        "greysheetAsk",
        "greysheet_ask",
        "bid_total",
        "bid",
        "ask",
    }
)

_NON_ALNUM_RE = re.compile(r"[^a-z0-9]+")
_YEAR_4_RE = re.compile(r"(1[0-9]{3}|20[0-9]{2})")
_PCGS_SLASH_RE = re.compile(r"^\d{1,6}\.\d{1,2}\+?[/\-]([0-9]{5,12})$")
_PCGS_URL_RE = re.compile(r"pcgs\.com/(?:cert|coinfacts/coin/detail)/([0-9]{5,12})", re.IGNORECASE)
_NGC_HYPHEN_RE = re.compile(r"^([0-9]{6,9})-([0-9]{1,4})$")
_NGC_URL_RE = re.compile(r"ngccoin\.com/certlookup/([0-9]{6,9}-[0-9]{1,4}|[0-9]{7,12})", re.IGNORECASE)


def extract_cert_lookup_tokens(raw_value: Any) -> Tuple[str, List[str]]:
    """
    Parse any cert/barcode string (22-digit PCGS ITF, 16-digit legacy PCGS,
    8882.65/25651776, URL, NGC hyphenated 1234567-003, or raw cert) into
    (canonical_primary_token, ordered_lookup_tokens).
    """
    raw = str(raw_value or "").strip()
    if not raw:
        return "", []

    tokens: List[str] = []

    def _add(tok: str) -> None:
        clean = _NON_ALNUM_RE.sub("", tok.strip().lower())
        if clean and clean not in tokens:
            tokens.append(clean)
        stripped = clean.lstrip("0")
        if stripped and stripped not in tokens:
            tokens.append(stripped)

    m_pcgs_url = _PCGS_URL_RE.search(raw)
    if m_pcgs_url:
        _add(m_pcgs_url.group(1))

    m_ngc_url = _NGC_URL_RE.search(raw)
    if m_ngc_url:
        found = m_ngc_url.group(1)
        if found not in tokens:
            tokens.append(found.lower())
        _add(found)

    m_slash = _PCGS_SLASH_RE.match(raw.replace(" ", ""))
    if m_slash:
        _add(m_slash.group(1))

    m_ngc = _NGC_HYPHEN_RE.match(raw.replace(" ", ""))
    if m_ngc:
        hyph = f"{m_ngc.group(1)}-{m_ngc.group(2)}".lower()
        if hyph not in tokens:
            tokens.append(hyph)
        _add(f"{m_ngc.group(1)}{m_ngc.group(2)}")

    digits_only = re.sub(r"\D", "", raw)
    if len(digits_only) == 22 and raw.replace(" ", "").isdigit():
        # 22-digit PCGS Interleaved 2 of 5: [0..1]=01, [2..7]=spec, [8..9]=grade, [14..21]=8-digit cert
        _add(digits_only[14:22])
    elif len(digits_only) == 16 and raw.replace(" ", "").isdigit():
        # 16-digit legacy PCGS barcode: trailing 8 digits / 7 digits hold cert
        _add(digits_only[-8:])
        _add(digits_only[-7:])
    elif len(digits_only) == 18 and raw.replace(" ", "").isdigit():
        # 18-digit NGC barcode: [0..6]=submission, [7..9]=coin#, plus whole trailing variants
        _add(f"{digits_only[:7]}-{digits_only[7:10]}")
        _add(digits_only[:10])
        _add(digits_only)

    _add(raw)
    return (tokens[0] if tokens else ""), tokens


def _norm_str(val: Any) -> str:
    return re.sub(r"\s+", " ", str(val or "").strip().lower())


def _extract_year(val: Any) -> str:
    m = _YEAR_4_RE.search(str(val or ""))
    return m.group(1) if m else ""


def _read_existing_cert_tokens(doc: Mapping[str, Any]) -> List[str]:
    out: List[str] = []
    for key in (
        "Certification Number",
        "certificationNumber",
        "cert_number",
        "Cert #",
        "certNo",
        "PCGS Number",
        "pcgs_number",
    ):
        val = doc.get(key)
        if not val:
            continue
        _, toks = extract_cert_lookup_tokens(val)
        for tok in toks:
            if tok and tok not in out:
                out.append(tok)
    return out


def _read_existing_mint(doc: Mapping[str, Any]) -> str:
    for key in ("mint_mark", "Mint Mark", "mintMark", "MintMark"):
        v = str(doc.get(key) or "").strip().upper()
        if v:
            return v
    return ""


def _existing_title(col_name: str, doc: Mapping[str, Any], doc_id: str) -> str:
    if col_name == "coins":
        parts = [
            str(doc.get("Year") or "").strip(),
            str(doc.get("Title") or doc.get("Program/Series") or doc.get("Denomination") or "").strip(),
        ]
        joined = " ".join(p for p in parts if p)
        return joined or doc_id
    if col_name == "currency":
        parts = [
            str(doc.get("Year") or "").strip(),
            str(doc.get("Description") or doc.get("Denomination") or "").strip(),
        ]
        joined = " ".join(p for p in parts if p)
        return joined or doc_id
    return str(doc.get("name") or doc.get("Description") or doc_id)


def _pick_existing_photo(doc: Mapping[str, Any]) -> str:
    owner_photos = doc.get("owner_photos")
    if isinstance(owner_photos, list) and owner_photos:
        first = owner_photos[0]
        if isinstance(first, dict) and first.get("url"):
            return str(first["url"])
    for key in ("image_url_obverse_gcs", "image_url_obverse", "image_obverse", "primary_image_url"):
        val = str(doc.get(key) or "").strip()
        if val:
            return val
    return ""


def _score_collection_candidate(
    item: Mapping[str, Any],
    col_name: str,
    doc_id: str,
    doc: Mapping[str, Any],
) -> Tuple[int, str]:
    """Return (0..100 confidence score, plain reason) comparing extracted item vs existing doc."""
    cat = _norm_str(item.get("category") or "other")
    if cat == "coin" and col_name != "coins":
        return 0, ""
    if cat == "currency" and col_name != "currency":
        return 0, ""
    if cat not in ("coin", "currency") and col_name != "world_items":
        return 0, ""

    _, item_cert_tokens = extract_cert_lookup_tokens(item.get("cert_number") or "")
    if item_cert_tokens:
        doc_cert_tokens = _read_existing_cert_tokens(doc)
        # Numeric/exact cert overlap
        shared = set(item_cert_tokens) & set(doc_cert_tokens)
        if shared:
            # Verify grader isn't explicitly conflicting when both set
            item_grader = _norm_str(item.get("grading_service"))
            doc_grader = _norm_str(doc.get("Grading Service") or doc.get("grading_service"))
            if item_grader and doc_grader and item_grader != doc_grader:
                return 84, f"Matching cert #{item.get('cert_number')} (grader differs)"
            return 99, f"Exact certified holder match (#{item.get('cert_number')})"

    item_year = _extract_year(item.get("year_or_era"))
    item_denom = _norm_str(item.get("denomination"))
    item_series = _norm_str(item.get("program_series"))
    item_title = _norm_str(item.get("title"))
    item_mint = str(item.get("mint_mark") or "").strip().upper()
    item_variety = _norm_str(item.get("variety"))

    if col_name == "coins":
        doc_year = _extract_year(doc.get("Year"))
        doc_denom = _norm_str(doc.get("Denomination"))
        doc_series = _norm_str(doc.get("Program/Series"))
        doc_title = _norm_str(doc.get("Title"))
        doc_mint = _read_existing_mint(doc)

        if not item_year or not doc_year or item_year != doc_year:
            return 0, ""

        score = 55
        reasons = [f"Same year {item_year}"]
        if item_denom and doc_denom and item_denom == doc_denom:
            score += 20
            reasons.append(doc.get("Denomination") or item_denom)
        if item_series and (item_series == doc_series or item_series in doc_title):
            score += 12
            reasons.append("same series")
        elif item_title and doc_title and (item_title == doc_title or item_title[:14] in doc_title):
            score += 10
            reasons.append("matching title")

        if item_mint and doc_mint:
            if item_mint == doc_mint:
                score += 8
                reasons.append(f"mint {item_mint}")
            else:
                score -= 15
                reasons.append(f"mint differs ({item_mint} vs {doc_mint})")
        elif not item_mint and not doc_mint and item_series == doc_series and item_denom == doc_denom:
            # Both lack mint mark -> probable match unless unique cert confirms
            score = min(score + 5, 92)

        if item_variety and doc_title and item_variety in doc_title:
            score += 4

        return max(0, min(100, score)), ", ".join(reasons)

    if col_name == "currency":
        doc_year = _extract_year(doc.get("Year"))
        doc_denom = _norm_str(doc.get("Denomination"))
        doc_desc = _norm_str(doc.get("Description"))
        score = 0
        reasons = []
        if item_year and doc_year and item_year == doc_year:
            score += 50
            reasons.append(f"Same {item_year}")
        if item_denom and doc_denom and item_denom == doc_denom:
            score += 25
            reasons.append(str(doc.get("Denomination") or item_denom))
        if item_title and doc_desc and (item_title == doc_desc or item_title[:16] in doc_desc):
            score += 20
            reasons.append("matching note description")
        return max(0, min(100, score)), ", ".join(reasons)

    # world_items
    doc_name = _norm_str(doc.get("name") or doc.get("Description"))
    doc_maker = _norm_str(doc.get("maker_or_artist"))
    doc_era = _norm_str(doc.get("era"))
    item_maker = _norm_str(item.get("maker_or_artist"))
    if item_title and doc_name and (item_title == doc_name or (len(item_title) >= 8 and item_title in doc_name)):
        base = 88 if not (item_maker and doc_maker and item_maker == doc_maker) else 95
        return base, "Matching collectible title"
    if item_maker and doc_maker and item_maker == doc_maker and item_year and item_year in doc_era:
        return 76, f"Same maker & era ({doc.get('maker_or_artist')})"
    return 0, ""


def find_staged_batch_duplicate(
    item: Mapping[str, Any],
    open_batch_items: Optional[Sequence[Mapping[str, Any]]],
    *,
    current_batch_id: str = "",
) -> Optional[str]:
    """Return batch_id if an item with the same cert or year+mint+denom is already staged in another open batch."""
    if not open_batch_items:
        return None
    _, item_certs = extract_cert_lookup_tokens(item.get("cert_number") or "")
    item_year = _extract_year(item.get("year_or_era"))
    item_denom = _norm_str(item.get("denomination"))
    item_mint = str(item.get("mint_mark") or "").strip().upper()
    item_cat = _norm_str(item.get("category") or "other")

    for staged in open_batch_items:
        other_batch = str(staged.get("sd_batch_id") or "").strip()
        if not other_batch or other_batch == current_batch_id:
            continue
        if staged.get("committed_doc_id") or staged.get("excluded_from_commit"):
            continue
        _, other_certs = extract_cert_lookup_tokens(staged.get("cert_number") or "")
        if item_certs and other_certs and (set(item_certs) & set(other_certs)):
            return other_batch
        if (
            item_cat == _norm_str(staged.get("category") or "other")
            and item_year
            and item_year == _extract_year(staged.get("year_or_era"))
            and item_denom
            and item_denom == _norm_str(staged.get("denomination"))
            and item_mint == str(staged.get("mint_mark") or "").strip().upper()
        ):
            return other_batch
    return None


def score_to_reconciliation_tier(
    *,
    best_match_score: int,
    ai_confidence: float,
    photo_read_quality: str,
    needs_verification: Sequence[str],
    category: str,
    year_or_era: str,
    denomination: str,
    title: str,
) -> Tuple[str, int, str]:
    """
    Map candidate + extraction evidence to strict gap-free 0-100 reconciliation tier:
      - CONFIRMED (95-100%, match to existing doc -> link_existing)
      - ADD_TO_COLLECTION (95-100%, legible NEW item -> add_new)
      - PROBABLE_MATCH (80-94% -> skip_hold)
      - POSSIBLE_MATCH (65-79% -> skip_hold)
      - UNKNOWN (0-64% OR unreadable/glared/missing reverse identity -> skip_hold)
    """
    quality = (photo_read_quality or "clear").strip().lower()
    flags = {str(f).strip() for f in (needs_verification or []) if str(f).strip()}
    cat = (category or "other").strip().lower()
    has_basic_id = bool(str(title or "").strip()) and (
        cat != "coin" or (bool(_extract_year(year_or_era)) and bool(str(denomination or "").strip()))
    )

    if best_match_score >= 95:
        return RECONCILIATION_CONFIRMED, min(100, best_match_score), "link_existing"
    if best_match_score >= 80:
        return RECONCILIATION_PROBABLE_MATCH, best_match_score, "skip_hold"
    if best_match_score >= 65:
        return RECONCILIATION_POSSIBLE_MATCH, best_match_score, "skip_hold"

    # Unmatched item: hard unreadable / verify_mint_mark guardrail prevents blind auto-add
    unreadable_flags = flags & {"glare_or_blur_retake", "verify_mint_mark", "authenticity_check"}
    if quality != "clear" or unreadable_flags or not has_basic_id:
        capped_score = min(64, max(0, int(round(ai_confidence * 64))))
        return RECONCILIATION_UNKNOWN, capped_score, "skip_hold"

    ai_pct = max(0, min(100, int(round(float(ai_confidence) * 100))))
    if ai_pct >= 95:
        return RECONCILIATION_ADD_TO_COLLECTION, ai_pct, "add_new"
    if ai_pct >= 80:
        return RECONCILIATION_PROBABLE_MATCH, ai_pct, "skip_hold"
    if ai_pct >= 65:
        return RECONCILIATION_POSSIBLE_MATCH, ai_pct, "skip_hold"
    return RECONCILIATION_UNKNOWN, ai_pct, "skip_hold"


def reconcile_extracted_item(
    item: Dict[str, Any],
    existing_snapshot: Mapping[str, Sequence[Tuple[str, Dict[str, Any]]]],
    *,
    open_batch_items: Optional[Sequence[Mapping[str, Any]]] = None,
    current_batch_id: str = "",
) -> Dict[str, Any]:
    """
    Compute 5-tier reconciliation fields + candidate matches + cross-batch duplicate
    status on `item` (mutates and returns clean metadata dict).
    """
    scored_candidates: List[Tuple[int, str, str, Dict[str, Any], str]] = []
    for col_name in ("coins", "currency", "world_items"):
        for doc_id, doc in existing_snapshot.get(col_name, ()):
            sc, reason = _score_collection_candidate(item, col_name, doc_id, doc)
            if sc >= 55:
                scored_candidates.append((sc, col_name, doc_id, doc, reason))

    scored_candidates.sort(key=lambda t: (-t[0], t[1], t[2]))
    top_candidates = [
        {
            "doc_id": doc_id,
            "collection": col_name,
            "title": _existing_title(col_name, doc, doc_id),
            "match_reason": reason,
            "match_score": sc,
            "existing_photo_url": _pick_existing_photo(doc),
        }
        for sc, col_name, doc_id, doc, reason in scored_candidates[:3]
    ]

    best_score = top_candidates[0]["match_score"] if top_candidates else 0
    ai_conf = float(item.get("ai_confidence") or 0.75)
    quality = str(item.get("photo_read_quality") or "clear")
    flags = list(item.get("needs_physical_verification") or [])

    status, tier_score, default_action = score_to_reconciliation_tier(
        best_match_score=best_score,
        ai_confidence=ai_conf,
        photo_read_quality=quality,
        needs_verification=flags,
        category=str(item.get("category") or "other"),
        year_or_era=str(item.get("year_or_era") or ""),
        denomination=str(item.get("denomination") or ""),
        title=str(item.get("title") or ""),
    )

    staged_dup_batch = find_staged_batch_duplicate(
        item,
        open_batch_items,
        current_batch_id=current_batch_id or str(item.get("sd_batch_id") or ""),
    )

    matched_doc_id = (
        top_candidates[0]["doc_id"]
        if top_candidates and status in (RECONCILIATION_CONFIRMED, RECONCILIATION_PROBABLE_MATCH, RECONCILIATION_POSSIBLE_MATCH)
        else None
    )
    matched_collection = (
        top_candidates[0]["collection"]
        if matched_doc_id
        else None
    )

    # Respect user exclusion toggle
    if item.get("excluded_from_commit") is True and default_action != "skip_hold":
        default_action = "skip_hold"

    item["duplicate_candidates"] = top_candidates
    item["reconciliation_status"] = status
    item["match_score"] = tier_score
    item["matched_doc_id"] = matched_doc_id
    item["matched_collection"] = matched_collection
    item["recommended_action"] = default_action
    item["already_staged_in_batch_id"] = staged_dup_batch

    return {
        "reconciliation_status": status,
        "match_score": tier_score,
        "matched_doc_id": matched_doc_id,
        "matched_collection": matched_collection,
        "recommended_action": default_action,
        "already_staged_in_batch_id": staged_dup_batch,
        "duplicate_candidates": top_candidates,
    }


def strip_greysheet_keys(doc: Mapping[str, Any]) -> Dict[str, Any]:
    return {k: v for k, v in doc.items() if k not in _GREYSHEET_KEYS}


def build_link_existing_update(
    existing_doc: Mapping[str, Any],
    *,
    clean_photos: Sequence[Mapping[str, Any]],
    item: Mapping[str, Any],
    batch_id: str,
    location_label: str,
    target_collection: str,
    apply_session_location_if_blank: bool = True,
) -> Dict[str, Any]:
    """
    Build an idempotent update payload for linking SD Card batch evidence onto
    an existing collection document without creating duplicates or exposing
    shared `storage_path` fields or Greysheet fields.
    """
    existing_photos = [
        {k: v for k, v in dict(p).items() if k not in ("storage_path", "original_storage_path")}
        for p in (existing_doc.get("owner_photos") or [])
        if isinstance(p, dict)
    ]
    seen_photo_keys = {
        (str(p.get("id") or "").strip(), str(p.get("url") or "").strip())
        for p in existing_photos
    }
    merged_photos = list(existing_photos)
    for raw_p in clean_photos:
        clean_p = {
            k: v
            for k, v in dict(raw_p).items()
            if k not in ("storage_path", "original_storage_path")
        }
        pkey = (str(clean_p.get("id") or "").strip(), str(clean_p.get("url") or "").strip())
        if pkey not in seen_photo_keys:
            seen_photo_keys.add(pkey)
            merged_photos.append(clean_p)

    lot_num = str(item.get("lot_number") or "")
    lot_item_id = str(item.get("lot_item_id") or lot_num)
    src_fns = [str(f) for f in (item.get("source_filenames") or []) if str(f).strip()]
    new_link = {
        "batch_id": batch_id,
        "lot_number": lot_num,
        "lot_item_id": lot_item_id,
        "source_filenames": src_fns,
        "linked_at": datetime.now(timezone.utc).isoformat(),
    }

    existing_links = [
        dict(l) for l in (existing_doc.get("sd_lot_links") or []) if isinstance(l, dict)
    ]
    already_linked = any(
        str(l.get("batch_id") or "") == batch_id and str(l.get("lot_item_id") or "") == lot_item_id
        for l in existing_links
    )
    if not already_linked:
        existing_links.append(new_link)

    update: Dict[str, Any] = {
        "owner_photos": merged_photos,
        "sd_lot_links": existing_links,
        "sd_batch_id": str(existing_doc.get("sd_batch_id") or batch_id),
        "lot_number": str(existing_doc.get("lot_number") or lot_num),
        "lot_item_id": str(existing_doc.get("lot_item_id") or lot_item_id),
    }

    loc_clean = (location_label or "").strip()
    if apply_session_location_if_blank and loc_clean:
        loc_key = "storage_location" if target_collection == "world_items" else "Storage Location"
        current_loc = str(
            existing_doc.get(loc_key)
            or existing_doc.get("Storage Location")
            or existing_doc.get("storage_location")
            or ""
        ).strip()
        if not current_loc:
            update[loc_key] = loc_clean

    return strip_greysheet_keys(update)
