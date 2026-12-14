"""
routes/sd_lot_batch_routes.py
-----------------------------
Isolated FastAPI router for the Dedicated Camera + SD Card + Numbered "Lot Card"
workflow (PLAN_SD-CARD-LOT-CARD-WORKFLOW_30b02450_20261211.md).

All 12 endpoints live under /api/v1/sd_batches and are protected by:
- Depends(require_registered_user) + main.py default_deny_auth_middleware
- SD_BATCH_ENABLED runtime kill-switch (503 when disabled)
- Zero-trust GCS URI re-validation on every read from Firestore
- Split per-user + global transactional daily rate caps
- 90s transactional per-lot lease against concurrent duplicate AI billing
- Direct append-only commit to coins / currency / world_items (NEVER review_queue)
"""

from __future__ import annotations

import asyncio
import base64
import io
import json
import os
import re
import uuid
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, List, Literal, Optional, Sequence, Tuple

from fastapi import APIRouter, Depends, File, Form, HTTPException, Query, Response, UploadFile
from google.cloud import firestore
from google.genai import types as genai_types
from PIL import Image
from pydantic import BaseModel, Field, field_validator

import config as app_config
from config import (
    GEMINI_FLASH_MODEL,
    GEMINI_PRO_MODEL,
    gemini4_thinking_config,
)
from routes.deps import (
    check_and_increment_rate_cap,
    db,
    genai_client,
    logger,
    read_rate_cap_count,
    require_registered_user,
    storage_client,
)
from services import allowance_service
from services.coin_image_service import (
    generate_v4_signed_get_url,
    parse_and_validate_storage_url,
)
from services.denomination_normalizer import normalize_denomination
from services.item_state import is_sold_item
from services.mint_helpers import read_mint_mark
from services.sd_lot_grouping_service import (
    MAX_LOT_PHOTOS,
    MEGA_LOT_WINDOW_OVERLAP,
    MEGA_LOT_WINDOW_SIZE,
    MEGA_LOT_WINDOW_THRESHOLD,
    STAGE1_LOT_CARD_PROMPT,
    STAGE2_LOT_EXTRACTION_PROMPT,
    Stage2LotResponse,
    VALID_CATEGORIES,
    apply_lot_mutation,
    build_batch_export_csv,
    build_batch_export_json,
    category_to_item_type,
    generate_quadrant_crops_bytes,
    group_photos_into_lots,
    infer_currency_type,
    is_unassigned_lot,
    parse_stage1_response,
    post_validate_extracted_items,
    recompute_lot_warnings,
    sanitize_condition_grade,
    sanitize_mint_fields,
    strip_greysheet_keys,
    strip_json_fences,
)
from services.sd_lot_reconciliation_service import (
    build_link_existing_update,
    extract_cert_lookup_tokens,
    reconcile_extracted_item,
)
from services.sd_lot_qr_service import decode_ajlot_qr_from_bytes
from services.sd_lot_ordering import (
    InvalidImageError,
    MAX_BATCH_PHOTOS,
    MAX_IMAGE_BYTES,
    PayloadTooLargeError,
    USER_CONTENT_BUCKET,
    compute_display_source_filenames,
    detect_exif_order_warnings,
    sanitize_gcs_leaf_name,
    sanitize_sd_photo_bytes,
    validate_batch_id,
    validate_relative_path,
    validate_source_filename,
)

router = APIRouter(prefix="/api/v1/sd_batches", tags=["SD Card Lot Batch"])

# ── Daily Rate Cap Constants ──────────────────────────────────────────────────
SD_BATCH_CREATE_DAILY_LIMIT = 20
SD_BATCH_UPLOAD_FREE_LIMIT = 50
SD_BATCH_UPLOAD_PAID_LIMIT = 600
SD_BATCH_SIGN_THUMBS_DAILY_LIMIT = 3000
SD_BATCH_DETECT_FREE_LIMIT = 25
SD_BATCH_DETECT_PAID_LIMIT = 600
SD_BATCH_DETECT_GLOBAL_LIMIT = 3000
SD_BATCH_EXTRACT_FREE_LIMIT = 25
SD_BATCH_EXTRACT_PAID_LIMIT = 600
SD_BATCH_EXTRACT_GLOBAL_LIMIT = 2500

SIGN_THUMBS_EXPIRY_MINUTES = 45
LOT_EXTRACTION_LEASE_SECONDS = 90
UPLOAD_STREAM_CHUNK_BYTES = 64 * 1024
INLINE_FALLBACK_MAX_TOTAL_BYTES = 12 * 1024 * 1024
COMMIT_CHUNK_SIZE = 200
_LOT_SUB_ITEM_RE = re.compile(r"^[a-z]{0,3}$")
_CERT_NORM_RE = re.compile(r"[^a-z0-9]")


# ── Helpers: Kill-Switch, Identity, Zero-Trust GCS, Tier, Quotas ──────────────

def _ensure_sd_batch_enabled() -> None:
    if os.getenv("SD_BATCH_ENABLED", "true").strip().lower() != "true":
        raise HTTPException(
            status_code=503,
            detail="SD card batch upload is temporarily disabled.",
        )


def canonical_owner_key(user: Dict[str, Any]) -> str:
    email = (user.get("email") or "").strip().lower()
    uid = (user.get("uid") or user.get("user_id") or "").strip()
    key = email or uid
    if not key or any(bad in key for bad in ("/", "\\", "..", "%", "\x00")):
        raise HTTPException(status_code=401, detail="Invalid user identity in token")
    return key


def _rate_key(user: Dict[str, Any]) -> str:
    uid = (user.get("uid") or user.get("user_id") or "").strip()
    email = (user.get("email") or "").strip().lower()
    key = (uid or email).lower()
    if not key or key == "_global":
        raise HTTPException(status_code=401, detail="Invalid user identity in token")
    return key


def _is_paid_tier(user: Dict[str, Any]) -> bool:
    """Read-only entitlement check via allowance_service; fails safe to Free."""
    if user.get("admin") is True:
        return True
    uid = (user.get("uid") or user.get("user_id") or "").strip() or None
    email = (user.get("email") or "").strip().lower() or None
    firebase_claims = user.get("firebase") or {}
    provider = firebase_claims.get("sign_in_provider")
    try:
        limit = allowance_service.resolve_coin_limit(
            uid=uid,
            email=email,
            sign_in_provider=provider,
        )
        return limit is None
    except Exception:
        return False


def _validate_batch_id_or_400(batch_id: str) -> str:
    try:
        return validate_batch_id(batch_id)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


def validate_batch_gcs_uri(uri: str, owner_key: str, batch_id: str) -> Tuple[str, str]:
    """Zero-trust validation of any GCS URI read back from Firestore."""
    bucket_name, norm_blob = parse_and_validate_storage_url(uri, {owner_key})
    expected_prefix = f"users/{owner_key.lower()}/sd_batches/{batch_id.lower()}/"
    if not norm_blob.lower().startswith(expected_prefix):
        raise HTTPException(status_code=403, detail="Forbidden")
    return bucket_name, norm_blob


def _batch_root_ref(owner_key: str, batch_id: str):
    return (
        db.collection("users")
        .document(owner_key)
        .collection("sd_lot_batches")
        .document(batch_id)
    )


def _load_batch_or_404(owner_key: str, batch_id: str) -> Tuple[Any, Dict[str, Any]]:
    clean_id = _validate_batch_id_or_400(batch_id)
    ref = _batch_root_ref(owner_key, clean_id)
    snap = ref.get()
    if not getattr(snap, "exists", False):
        raise HTTPException(status_code=404, detail="SD card batch not found.")
    data = snap.to_dict() or {}
    stored_owner = str(data.get("owner_key") or "").strip().lower()
    if stored_owner and stored_owner != owner_key.lower():
        raise HTTPException(status_code=404, detail="SD card batch not found.")
    return ref, data


def _safe_doc_count(snap) -> int:
    if snap is None or not getattr(snap, "exists", False):
        return 0
    raw = (snap.to_dict() or {}).get("count")
    try:
        return max(0, int(raw or 0))
    except (ValueError, TypeError):
        return 0


def _execute_sd_dual_rate_cap_logic(
    get_fn,
    set_fn,
    user_ref,
    global_ref,
    amount: int,
    per_user_limit: int,
    global_limit: int,
    is_admin: bool,
    label: str,
) -> Dict[str, int]:
    step = max(1, int(amount))
    global_count = _safe_doc_count(get_fn(global_ref))
    user_count = 0 if is_admin else _safe_doc_count(get_fn(user_ref))

    if global_count + step > global_limit:
        raise HTTPException(
            status_code=429,
            detail=f"Global daily {label} capacity reached ({global_limit}/day). Please try again tomorrow.",
        )

    if not is_admin and user_count + step > per_user_limit:
        raise HTTPException(
            status_code=429,
            detail=f"Your daily {label} limit reached ({per_user_limit}/day). Please try again tomorrow.",
        )

    set_fn(
        global_ref,
        {"count": global_count + step, "updated_at": firestore.SERVER_TIMESTAMP},
    )
    if not is_admin:
        set_fn(
            user_ref,
            {"count": user_count + step, "updated_at": firestore.SERVER_TIMESTAMP},
        )

    return {
        "user_used": 0 if is_admin else user_count + step,
        "user_limit": per_user_limit,
        "user_remaining": per_user_limit if is_admin else max(0, per_user_limit - (user_count + step)),
        "global_used": global_count + step,
        "global_limit": global_limit,
        "global_remaining": max(0, global_limit - (global_count + step)),
    }


def check_and_increment_sd_dual_rate_cap(
    uid: str,
    endpoint: str,
    amount: int,
    per_user_limit: int,
    global_limit: int,
    is_admin: bool = False,
    label: str = "SD batch AI scan",
) -> Dict[str, int]:
    """
    Generalized amount-parameterized transactional dual cap (per-user + global)
    mirroring routes/deps.py:201-309 without modifying deps.py.
    """
    if amount <= 0:
        return {
            "user_used": 0,
            "user_limit": per_user_limit,
            "user_remaining": per_user_limit,
            "global_used": 0,
            "global_limit": global_limit,
            "global_remaining": global_limit,
        }

    if os.getenv("SD_BATCH_RATE_LIMIT_ENABLED", "true").strip().lower() != "true":
        return {
            "user_used": 0,
            "user_limit": per_user_limit,
            "user_remaining": per_user_limit,
            "global_used": 0,
            "global_limit": global_limit,
            "global_remaining": global_limit,
        }

    clean_uid = str(uid or "").strip()
    clean_endpoint = str(endpoint or "").strip().lstrip("/")
    if not clean_uid or clean_uid == "_global" or not clean_endpoint:
        raise HTTPException(status_code=429, detail="Rate limit check unavailable. Please try again shortly.")

    today_date = datetime.now(timezone.utc).strftime("%Y-%m-%d")
    user_ref = (
        db.collection("_rate_limits")
        .document(clean_uid)
        .collection(clean_endpoint)
        .document(today_date)
    )
    global_ref = (
        db.collection("_rate_limits")
        .document("_global")
        .collection(clean_endpoint)
        .document(today_date)
    )

    try:
        transaction = db.transaction()

        @firestore.transactional
        def _txn_step(txn):
            return _execute_sd_dual_rate_cap_logic(
                get_fn=lambda ref: ref.get(transaction=txn),
                set_fn=lambda ref, payload: txn.set(ref, payload, merge=True),
                user_ref=user_ref,
                global_ref=global_ref,
                amount=amount,
                per_user_limit=per_user_limit,
                global_limit=global_limit,
                is_admin=is_admin,
                label=label,
            )

        return _txn_step(transaction)
    except HTTPException:
        raise
    except Exception as exc:
        logger.warning("SD dual rate cap check failed endpoint=%s err=%s", clean_endpoint, type(exc).__name__)
        raise HTTPException(
            status_code=429,
            detail="Rate limit check unavailable. Please try again shortly.",
        )


def _get_daily_quota(user: Dict[str, Any]) -> Dict[str, int]:
    is_admin = user.get("admin") is True
    paid = _is_paid_tier(user)
    rkey = _rate_key(user)

    upload_limit = SD_BATCH_UPLOAD_PAID_LIMIT if paid else SD_BATCH_UPLOAD_FREE_LIMIT
    detect_limit = SD_BATCH_DETECT_PAID_LIMIT if paid else SD_BATCH_DETECT_FREE_LIMIT
    extract_limit = SD_BATCH_EXTRACT_PAID_LIMIT if paid else SD_BATCH_EXTRACT_FREE_LIMIT

    upload_used = 0 if is_admin else read_rate_cap_count(rkey, "sd_batch_photo_upload")
    detect_used = 0 if is_admin else read_rate_cap_count(rkey, "sd_batch_detect_photos")
    extract_used = 0 if is_admin else read_rate_cap_count(rkey, "sd_batch_extract_photos")

    return {
        "upload_limit": upload_limit,
        "upload_remaining": upload_limit if is_admin else max(0, upload_limit - upload_used),
        "detect_limit": detect_limit,
        "detect_remaining": detect_limit if is_admin else max(0, detect_limit - detect_used),
        "extract_limit": extract_limit,
        "extract_remaining": extract_limit if is_admin else max(0, extract_limit - extract_used),
    }


def _serialize_ts(val: Any) -> Any:
    if hasattr(val, "isoformat"):
        return val.isoformat()
    return val


def _serialize_doc(doc: Dict[str, Any]) -> Dict[str, Any]:
    out = dict(doc)
    for k in ("created_at", "updated_at", "committed_at", "lease_expires_at"):
        if k in out:
            out[k] = _serialize_ts(out[k])
    return out


def _as_utc_datetime(val: Any) -> Optional[datetime]:
    if val is None:
        return None
    if isinstance(val, datetime):
        return val if val.tzinfo else val.replace(tzinfo=timezone.utc)
    if isinstance(val, str) and val.strip():
        try:
            dt = datetime.fromisoformat(val.replace("Z", "+00:00"))
            return dt if dt.tzinfo else dt.replace(tzinfo=timezone.utc)
        except ValueError:
            return None
    return None


def _log_ai_telemetry(
    *,
    stage: str,
    batch_id: str,
    model_id: str,
    photo_count: int,
    response: Any,
    lot_doc_id: str = "",
    window_index: Optional[int] = None,
) -> None:
    """Non-PII structured telemetry for Stage 1 & Stage 2 token usage (GEM build check #2)."""
    usage = getattr(response, "usage_metadata", None)
    in_tok = getattr(usage, "prompt_token_count", None) if usage is not None else None
    out_tok = getattr(usage, "candidates_token_count", None) if usage is not None else None
    tot_tok = getattr(usage, "total_token_count", None) if usage is not None else None
    logger.info(
        "sd_lot_ai_telemetry stage=%s batch_id=%s lot_doc_id=%s window_index=%s model=%s "
        "photo_count=%d input_tokens=%s output_tokens=%s total_tokens=%s",
        stage,
        batch_id,
        lot_doc_id or "-",
        "-" if window_index is None else window_index,
        model_id,
        photo_count,
        in_tok,
        out_tok,
        tot_tok,
    )


def _build_inline_fallback_parts(
    photos: Sequence[Dict[str, Any]],
    owner_key: str,
    batch_id: str,
    prompt_text: str,
) -> List[Any]:
    """Download validated display blobs, cap at 1536px q=80 and <=12 MB total inline bytes."""
    parts: List[Any] = [genai_types.Part.from_text(text=prompt_text)]
    total_bytes = 0
    for p in photos:
        uri = str(p.get("gcs_display_uri") or "")
        bucket_name, blob_name = validate_batch_gcs_uri(uri, owner_key, batch_id)
        seq = int(p.get("seq_index", 0))
        disp_fn = str(p.get("display_source_filename") or p.get("source_filename") or "")
        raw_bytes = storage_client.bucket(bucket_name).blob(blob_name).download_as_bytes()
        with Image.open(io.BytesIO(raw_bytes)) as img:
            rgb = img.convert("RGB")
            rgb.thumbnail((1536, 1536), Image.Resampling.LANCZOS)
            buf = io.BytesIO()
            rgb.save(buf, format="JPEG", quality=80, exif=b"", icc_profile=None)
            inline_bytes = buf.getvalue()
        if total_bytes + len(inline_bytes) > INLINE_FALLBACK_MAX_TOTAL_BYTES:
            # Re-encode smaller so we stay strictly within 12 MB ceiling
            with Image.open(io.BytesIO(inline_bytes)) as img2:
                img2.thumbnail((1024, 1024), Image.Resampling.LANCZOS)
                buf2 = io.BytesIO()
                img2.save(buf2, format="JPEG", quality=70, exif=b"", icc_profile=None)
                inline_bytes = buf2.getvalue()
        if total_bytes + len(inline_bytes) > INLINE_FALLBACK_MAX_TOTAL_BYTES:
            break
        total_bytes += len(inline_bytes)
        parts.append(genai_types.Part.from_text(text=f"[Photo seq_index={seq}, filename={disp_fn}]"))
        parts.append(genai_types.Part.from_bytes(data=inline_bytes, mime_type="image/jpeg"))
    return parts


def _build_uri_parts(photos: Sequence[Dict[str, Any]], prompt_text: str) -> List[Any]:
    parts: List[Any] = [genai_types.Part.from_text(text=prompt_text)]
    for p in photos:
        seq = int(p.get("seq_index", 0))
        disp_fn = str(p.get("display_source_filename") or p.get("source_filename") or "")
        uri = str(p.get("gcs_display_uri") or "")
        parts.append(genai_types.Part.from_text(text=f"[Photo seq_index={seq}, filename={disp_fn}]"))
        parts.append(genai_types.Part.from_uri(file_uri=uri, mime_type="image/jpeg"))
    return parts


def _make_genai_config(model_id: str, *, high_resolution: bool = False) -> genai_types.GenerateContentConfig:
    kwargs: Dict[str, Any] = {
        "response_mime_type": "application/json",
        "temperature": 0.1,
    }
    thinking = gemini4_thinking_config(model_id, level="low")
    if thinking is not None:
        kwargs["thinking_config"] = thinking
    if high_resolution:
        media_res_enum = getattr(genai_types, "MediaResolution", None)
        high_val = getattr(media_res_enum, "MEDIA_RESOLUTION_HIGH", None) if media_res_enum is not None else None
        if high_val is not None:
            kwargs["media_resolution"] = high_val
    return genai_types.GenerateContentConfig(**kwargs)


def _call_gemini_with_uri_fallback(
    *,
    model_id: str,
    photos: Sequence[Dict[str, Any]],
    prompt_text: str,
    owner_key: str,
    batch_id: str,
    stage: str,
    lot_doc_id: str = "",
    window_index: Optional[int] = None,
    high_resolution: bool = False,
) -> str:
    if genai_client is None:
        raise RuntimeError("Vertex AI GenAI client is not initialized.")
    config = _make_genai_config(model_id, high_resolution=high_resolution)
    uri_parts = _build_uri_parts(photos, prompt_text)
    try:
        resp = genai_client.models.generate_content(
            model=model_id,
            contents=uri_parts,
            config=config,
        )
        _log_ai_telemetry(
            stage=stage,
            batch_id=batch_id,
            model_id=model_id,
            photo_count=len(photos),
            response=resp,
            lot_doc_id=lot_doc_id,
            window_index=window_index,
        )
        return str(getattr(resp, "text", "") or "")
    except Exception as uri_exc:
        logger.warning(
            "sd_lot_uri_fallback stage=%s batch_id=%s model=%s err=%s",
            stage,
            batch_id,
            model_id,
            type(uri_exc).__name__,
        )
        inline_parts = _build_inline_fallback_parts(photos, owner_key, batch_id, prompt_text)
        resp = genai_client.models.generate_content(
            model=model_id,
            contents=inline_parts,
            config=config,
        )
        _log_ai_telemetry(
            stage=f"{stage}_inline_fallback",
            batch_id=batch_id,
            model_id=model_id,
            photo_count=len(photos),
            response=resp,
            lot_doc_id=lot_doc_id,
            window_index=window_index,
        )
        return str(getattr(resp, "text", "") or "")


_ALLOWED_STAGE1_PRIMARY_MODELS = frozenset({"gemini-4-neon", "gemini-4-carbon"})


def _resolve_stage1_vision_primary() -> str:
    """
    Accuracy-first Stage 1 photo fallback primary: gemini-4-neon (high resolution).
    Never uses retired models or lite fallbacks.
    """
    candidate = str(
        getattr(app_config, "GEMINI_ACCURACY_MODEL", None)
        or os.getenv("GEMINI_ACCURACY_MODEL")
        or os.getenv("GEMINI_NEON_MODEL")
        or "gemini-4-neon"
    ).strip()
    if candidate not in _ALLOWED_STAGE1_PRIMARY_MODELS:
        return "gemini-4-neon"
    return candidate


def _resolve_stage1_vision_retry() -> str:
    retry = str(GEMINI_FLASH_MODEL or "").strip()
    return retry if retry == "gemini-4-hydrogen" else "gemini-4-hydrogen"


def _detect_stage1_mini_batch(
    photos_chunk: Sequence[Dict[str, Any]],
    owner_key: str,
    batch_id: str,
) -> Dict[int, Dict[str, Any]]:
    """
    Run Stage 1 Lot Card OCR on up to 4 non-QR photos.
    Accuracy-first primary: gemini-4-neon at high_resolution=True;
    retry only on gemini-4-hydrogen at high_resolution=True.
    """
    expected_seqs = [int(p["seq_index"]) for p in photos_chunk]
    primary_model = _resolve_stage1_vision_primary()
    retry_model = _resolve_stage1_vision_retry()
    attempts = [
        (primary_model, STAGE1_LOT_CARD_PROMPT),
        (
            retry_model,
            STAGE1_LOT_CARD_PROMPT
            + "\nIMPORTANT: Return ONLY valid raw JSON matching the exact schema with no commentary.",
        ),
    ]

    parsed_map: Dict[int, Any] = {}
    for model_id, prompt_text in attempts:
        try:
            raw_text = _call_gemini_with_uri_fallback(
                model_id=model_id,
                photos=photos_chunk,
                prompt_text=prompt_text,
                owner_key=owner_key,
                batch_id=batch_id,
                stage="stage1_detect",
                high_resolution=True,
            )
            parsed_map = parse_stage1_response(raw_text, expected_seqs)
            if len(parsed_map) == len(expected_seqs):
                break
        except Exception as exc:
            logger.warning(
                "sd_lot_stage1_attempt_failed batch_id=%s model=%s err=%s",
                batch_id,
                model_id,
                type(exc).__name__,
            )

    results: Dict[int, Dict[str, Any]] = {}
    for seq in expected_seqs:
        res = parsed_map.get(seq)
        if res is not None:
            results[seq] = {
                "stage1_status": "done",
                "has_lot_card": bool(res.has_lot_card),
                "detected_lot_number": res.detected_lot_number,
                "lot_card_confidence": float(res.lot_card_confidence),
                "card_evidence": res.card_evidence[:240],
                "card_orientation_ambiguous": bool(res.card_orientation_ambiguous),
                "alternative_lot_number": res.alternative_lot_number,
                "multiple_cards_in_frame": bool(res.multiple_cards_in_frame),
                "photo_role": res.photo_role,
                "estimated_item_count": int(res.estimated_item_count),
                "is_blurry_or_glare": bool(res.is_blurry_or_glare),
                "quality_note": res.quality_note[:200],
            }
        else:
            results[seq] = {
                "stage1_status": "error",
                "has_lot_card": False,
                "detected_lot_number": "",
                "lot_card_confidence": 0.0,
                "card_evidence": "",
                "card_orientation_ambiguous": False,
                "alternative_lot_number": "",
                "multiple_cards_in_frame": False,
                "photo_role": "other",
                "estimated_item_count": 1,
                "is_blurry_or_glare": False,
                "quality_note": "Could not scan this photo automatically — please check its Lot placement.",
            }
    return results


def _normalize_cert(val: Any) -> str:
    primary, _ = extract_cert_lookup_tokens(val)
    return primary or _CERT_NORM_RE.sub("", str(val or "").strip().lower())


def _resolve_stage2_models(paid: bool) -> List[str]:
    """
    Accuracy-first Stage 2 model resolution:
    - Paid / Estate users: gemini-4-neon (primary, high_resolution=True) -> gemini-4-hydrogen (retry)
    - Free tier: gemini-4-hydrogen
    NEVER uses gemini-4-argon (retired) or gemini-3.5-flash-lite.
    """
    if paid:
        return ["gemini-4-neon", "gemini-4-hydrogen"]
    return ["gemini-4-hydrogen"]


def _generate_quadrant_parts_for_photo(
    photo: Dict[str, Any],
    owner_key: str,
    batch_id: str,
    prompt_text: str,
) -> List[Any]:
    uri = str(photo.get("gcs_display_uri") or "")
    if not uri:
        return []
    bucket_name, blob_name = validate_batch_gcs_uri(uri, owner_key, batch_id)
    raw_bytes = storage_client.bucket(bucket_name).blob(blob_name).download_as_bytes()
    crops = generate_quadrant_crops_bytes(raw_bytes, overlap=0.10, max_dim=1024)
    if not crops:
        return []
    parts: List[Any] = [
        genai_types.Part.from_text(
            text=f"{prompt_text}\n[2x2 High-Resolution Quadrant Crops (<=4 tiles) for close-up coin/slab inspection]"
        )
    ]
    labels = ("Top-Left", "Top-Right", "Bottom-Left", "Bottom-Right")
    for idx, crop_bytes in enumerate(crops[:4]):
        parts.append(genai_types.Part.from_text(text=f"[Quadrant {idx + 1}/4: {labels[idx]}]"))
        parts.append(genai_types.Part.from_bytes(data=crop_bytes, mime_type="image/jpeg"))
    return parts


def _read_open_batch_items(owner_key: str, current_batch_id: str, max_batches: int = 20) -> List[Dict[str, Any]]:
    """Read-only scan of staged items across up to 20 open owner SD batches."""
    results: List[Dict[str, Any]] = []
    try:
        batches_ref = db.collection("users").document(owner_key).collection("sd_lot_batches")
        snaps = list(batches_ref.stream())
        seen_batches = 0
        for b_snap in snaps:
            if seen_batches >= max_batches:
                break
            b_data = b_snap.to_dict() or {}
            bid = str(b_data.get("batch_id") or b_snap.id or "").strip()
            if not bid or bid == current_batch_id:
                continue
            if str(b_data.get("status") or "").strip().lower() == "committed":
                continue
            seen_batches += 1
            for it_snap in b_snap.reference.collection("items").stream():
                it_data = it_snap.to_dict() or {}
                it_data.setdefault("sd_batch_id", bid)
                results.append(it_data)
    except Exception as exc:
        logger.warning("sd_lot_open_batch_scan_skip err=%s", type(exc).__name__)
    return results


def _pick_existing_photo_url(doc: Dict[str, Any]) -> str:
    owner_photos = doc.get("owner_photos")
    if isinstance(owner_photos, list) and owner_photos:
        first = owner_photos[0]
        if isinstance(first, dict) and first.get("url"):
            return str(first["url"])
    for key in (
        "image_url_obverse_gcs",
        "image_url_obverse",
        "image_obverse",
        "primary_image_url",
    ):
        val = doc.get(key)
        if isinstance(val, str) and val.strip():
            return val.strip()
    return ""


def _read_existing_collection_summary(owner_key: str) -> Dict[str, List[Tuple[str, Dict[str, Any]]]]:
    """Read-only projected snapshot of existing owned (non-demo, non-sold) items for duplicate matching."""
    user_doc = db.collection("users").document(owner_key)
    projections = {
        "coins": [
            "Year", "Denomination", "Program/Series", "Title", "mint_mark", "Mint Mark",
            "mintMark", "MintMark", "Grading Service", "grading_service",
            "Certification Number", "certificationNumber", "cert_number", "Cert #", "certNo",
            "PCGS Number", "pcgs_number", "Storage Location", "storage_location",
            "status", "is_demo", "is_demo_cleared", "sd_lot_links",
            "owner_photos", "image_url_obverse_gcs", "image_url_obverse", "primary_image_url",
        ],
        "currency": [
            "Year", "Denomination", "Description", "Grading Service", "grading_service",
            "Certification Number", "cert_number", "Storage Location", "storage_location",
            "status", "is_demo", "is_demo_cleared", "sd_lot_links",
            "owner_photos", "image_url_obverse", "primary_image_url",
        ],
        "world_items": [
            "name", "Description", "maker_or_artist", "era", "denomination", "storage_location",
            "status", "is_demo", "is_demo_cleared", "sd_lot_links",
            "owner_photos", "image_obverse",
        ],
    }
    snapshot: Dict[str, List[Tuple[str, Dict[str, Any]]]] = {"coins": [], "currency": [], "world_items": []}
    for col_name, fields in projections.items():
        try:
            col_ref = user_doc.collection(col_name)
            query = col_ref.select(fields) if hasattr(col_ref, "select") else col_ref
            for snap in query.stream():
                data = snap.to_dict() or {}
                if data.get("is_demo") is True or data.get("is_demo_cleared") is True:
                    continue
                if is_sold_item(data):
                    continue
                snapshot[col_name].append((snap.id, data))
        except Exception as exc:
            logger.warning("sd_lot_dup_scan_skip col=%s err=%s", col_name, type(exc).__name__)
    return snapshot


def find_duplicate_candidates(
    item: Dict[str, Any],
    existing_snapshot: Dict[str, List[Tuple[str, Dict[str, Any]]]],
) -> List[Dict[str, Any]]:
    """Return up to 3 likely duplicate candidates from the user's owned collection."""
    cat = (item.get("category") or "other").strip().lower()
    item_cert = _normalize_cert(item.get("cert_number") or "")
    item_year = str(item.get("year_or_era") or "").strip()[:4]
    item_denom = str(item.get("denomination") or "").strip().lower()
    item_mm = read_mint_mark(item)
    item_title = str(item.get("title") or "").strip().lower()
    item_maker = str(item.get("maker_or_artist") or "").strip().lower()

    candidates: List[Dict[str, Any]] = []

    if cat == "coin":
        for doc_id, data in existing_snapshot.get("coins", []):
            reason = ""
            if item_cert:
                for k in ("Certification Number", "certificationNumber", "cert_number", "Cert #", "certNo"):
                    if _normalize_cert(data.get(k)) == item_cert:
                        reason = f"Matching cert #{item.get('cert_number')}"
                        break
            if not reason and item_year and item_denom:
                d_year = str(data.get("Year") or "").strip()[:4]
                d_denom = str(data.get("Denomination") or "").strip().lower()
                d_mm = read_mint_mark(data)
                if d_year == item_year and d_denom == item_denom and (not item_mm or not d_mm or item_mm == d_mm):
                    reason = f"Same {item_year} {item.get('denomination')}" + (f" ({item_mm})" if item_mm else "")
            if reason:
                title = (
                    str(data.get("Title") or "").strip()
                    or " ".join(
                        p for p in [str(data.get("Year") or ""), str(data.get("Program/Series") or ""), str(data.get("Denomination") or "")] if p
                    ).strip()
                    or doc_id
                )
                candidates.append(
                    {
                        "doc_id": doc_id,
                        "collection": "coins",
                        "title": title,
                        "match_reason": reason,
                        "existing_photo_url": _pick_existing_photo_url(data),
                    }
                )
                if len(candidates) >= 3:
                    break
    elif cat == "currency":
        for doc_id, data in existing_snapshot.get("currency", []):
            reason = ""
            if item_cert:
                for k in ("Certification Number", "cert_number"):
                    if _normalize_cert(data.get(k)) == item_cert:
                        reason = f"Matching cert #{item.get('cert_number')}"
                        break
            if not reason and item_year:
                d_year = str(data.get("Year") or "").strip()[:4]
                d_denom = str(data.get("Denomination") or "").strip().lower()
                d_desc = str(data.get("Description") or "").strip().lower()
                if d_year == item_year and (
                    (item_denom and item_denom == d_denom)
                    or (item_title and d_desc and item_title[:16] in d_desc)
                ):
                    reason = f"Same {item_year} note ({data.get('Denomination') or data.get('Description') or ''})"
            if reason:
                candidates.append(
                    {
                        "doc_id": doc_id,
                        "collection": "currency",
                        "title": str(data.get("Description") or data.get("Denomination") or doc_id),
                        "match_reason": reason,
                        "existing_photo_url": _pick_existing_photo_url(data),
                    }
                )
                if len(candidates) >= 3:
                    break
    else:
        for doc_id, data in existing_snapshot.get("world_items", []):
            d_name = str(data.get("name") or data.get("Description") or "").strip().lower()
            d_maker = str(data.get("maker_or_artist") or "").strip().lower()
            d_era = str(data.get("era") or "").strip().lower()
            reason = ""
            if item_title and d_name and (item_title == d_name or (len(item_title) >= 8 and item_title in d_name)):
                reason = "Matching collectible title"
            elif item_maker and d_maker and item_maker == d_maker and item_year and item_year.lower() in d_era:
                reason = f"Same maker & era ({data.get('maker_or_artist')})"
            if reason:
                candidates.append(
                    {
                        "doc_id": doc_id,
                        "collection": "world_items",
                        "title": str(data.get("name") or data.get("Description") or doc_id),
                        "match_reason": reason,
                        "existing_photo_url": _pick_existing_photo_url(data),
                    }
                )
                if len(candidates) >= 3:
                    break

    return candidates


def _compute_mega_lot_window(
    lot_photos: Sequence[Dict[str, Any]],
    window_index: int,
) -> Tuple[List[Dict[str, Any]], Optional[int]]:
    """
    Slice a >12-photo lot into windows: Photo 0 anchor + 10-photo window with 2-photo overlap.
    Returns (window_photos, next_window_index_or_None).
    """
    total = len(lot_photos)
    if total <= MEGA_LOT_WINDOW_THRESHOLD:
        return list(lot_photos), None
    step = MEGA_LOT_WINDOW_SIZE - MEGA_LOT_WINDOW_OVERLAP  # 8
    anchor = lot_photos[0]
    rest = list(lot_photos[1:])
    start = window_index * step
    if start >= len(rest):
        return [], None
    end = min(len(rest), start + MEGA_LOT_WINDOW_SIZE)
    window_photos = [anchor] + rest[start:end]
    next_idx = (window_index + 1) if end < len(rest) else None
    return window_photos, next_idx


# ── Pydantic Request Models ───────────────────────────────────────────────────

class CreateBatchRequest(BaseModel):
    session_label: str = Field(..., min_length=1, max_length=120)
    location_label: str = Field(default="", max_length=120)
    expected_photo_count: int = Field(..., ge=1, le=MAX_BATCH_PHOTOS)

    @field_validator("session_label")
    @classmethod
    def _clean_session_label(cls, v: str) -> str:
        s = v.strip()
        if not s:
            raise ValueError("session_label must not be blank.")
        return s


class SignThumbsRequest(BaseModel):
    seqs: List[int] = Field(..., min_length=1, max_length=60)
    variant: Literal["display", "original"] = "display"
    embed_jpeg_b64: bool = False


class DetectLotsRequest(BaseModel):
    start_seq: int = Field(default=0, ge=0, le=MAX_BATCH_PHOTOS - 1)
    limit: int = Field(default=8, ge=1, le=12)
    force_redetect: bool = False
    allow_gaps: bool = False


class PatchLotsRequest(BaseModel):
    action: Literal[
        "rename_lot",
        "split_at_seq",
        "merge_with_prev",
        "merge_lots",
        "drop_photo",
        "restore_photo",
        "undo",
    ]
    lot_doc_id: Optional[str] = None
    new_lot_number: Optional[str] = None
    seq_index: Optional[int] = None
    source_lot_doc_id: Optional[str] = None
    target_lot_doc_id: Optional[str] = None


class ExtractLotsRequest(BaseModel):
    lot_ids: Optional[List[str]] = None
    max_lots: int = Field(default=1, ge=1, le=2)
    window_index: int = Field(default=0, ge=0, le=20)
    force_reextract: bool = False
    include_unassigned: bool = False


class PatchItemRequest(BaseModel):
    title: Optional[str] = Field(default=None, min_length=1, max_length=200)
    category: Optional[Literal["coin", "currency", "stamp", "postcard", "depression_glass", "art", "other"]] = None
    country_origin: Optional[str] = Field(default=None, max_length=80)
    year_or_era: Optional[str] = Field(default=None, max_length=40)
    denomination: Optional[str] = Field(default=None, max_length=80)
    program_series: Optional[str] = Field(default=None, max_length=120)
    theme_subject: Optional[str] = Field(default=None, max_length=120)
    variety: Optional[str] = Field(default=None, max_length=120)
    mint: Optional[str] = Field(default=None, max_length=60)
    mint_mark: Optional[str] = Field(default=None, max_length=12)
    mint_user_confirmed: Optional[bool] = None
    maker_or_artist: Optional[str] = Field(default=None, max_length=120)
    grading_service: Optional[str] = Field(default=None, max_length=40)
    cert_number: Optional[str] = Field(default=None, max_length=60)
    condition: Optional[str] = Field(default=None, max_length=80)
    condition_notes: Optional[str] = Field(default=None, max_length=2000)
    material_or_color: Optional[str] = Field(default=None, max_length=120)
    estimated_collector_notes: Optional[str] = Field(default=None, max_length=2000)
    lot_sub_item: Optional[str] = Field(default=None, max_length=3)
    excluded_from_commit: Optional[bool] = None
    commit_action: Optional[Literal["add_new", "link_existing", "skip_hold"]] = None
    matched_doc_id: Optional[str] = Field(default=None, max_length=160)
    matched_collection: Optional[Literal["coins", "currency", "world_items"]] = None

    @field_validator("lot_sub_item")
    @classmethod
    def _validate_sub_item(cls, v: Optional[str]) -> Optional[str]:
        if v is None:
            return None
        s = v.strip().lower()
        if not _LOT_SUB_ITEM_RE.match(s):
            raise ValueError("lot_sub_item must match ^[a-z]{0,3}$")
        return s


class CommitBatchRequest(BaseModel):
    item_ids: Optional[List[str]] = None
    apply_session_location_if_blank: bool = False
    item_actions: Optional[Dict[str, Literal["add_new", "link_existing", "skip_hold"]]] = None
    respect_recommended_actions: bool = False


# ── Endpoint #1: POST /api/v1/sd_batches ──────────────────────────────────────

@router.post("", status_code=201)
def create_sd_batch(
    req: CreateBatchRequest,
    user: Dict[str, Any] = Depends(require_registered_user),
) -> Dict[str, Any]:
    _ensure_sd_batch_enabled()
    owner_key = canonical_owner_key(user)
    is_admin = user.get("admin") is True
    check_and_increment_rate_cap(
        _rate_key(user),
        "sd_batch_create",
        daily_limit=SD_BATCH_CREATE_DAILY_LIMIT,
        is_admin=is_admin,
        amount=1,
        detail_message=f"Daily SD batch creation limit reached ({SD_BATCH_CREATE_DAILY_LIMIT}/day).",
    )

    today_str = datetime.now(timezone.utc).strftime("%Y%m%d")
    batch_id = f"sdb_{today_str}_{uuid.uuid4().hex[:8]}"
    now_iso = datetime.now(timezone.utc).isoformat()
    doc = {
        "batch_id": batch_id,
        "owner_key": owner_key,
        "session_label": req.session_label.strip(),
        "location_label": (req.location_label or "").strip(),
        "expected_photo_count": int(req.expected_photo_count),
        "uploaded_photo_count": 0,
        "detected_photo_count": 0,
        "lot_count": 0,
        "extracted_item_count": 0,
        "committed_item_count": 0,
        "status": "uploading",
        "can_undo": False,
        "exif_order_warnings": [],
        "created_at": firestore.SERVER_TIMESTAMP,
        "updated_at": firestore.SERVER_TIMESTAMP,
        "updated_at_iso": now_iso,
    }
    _batch_root_ref(owner_key, batch_id).set(doc)
    return {
        "batch_id": batch_id,
        "status": "uploading",
        "max_photos": MAX_BATCH_PHOTOS,
        "max_photo_bytes": MAX_IMAGE_BYTES,
        "daily_quota": _get_daily_quota(user),
    }


# ── Endpoint #2: GET /api/v1/sd_batches ───────────────────────────────────────

@router.get("")
def list_sd_batches(
    limit: int = Query(default=10, ge=1, le=50),
    include_archived: bool = Query(default=False),
    user: Dict[str, Any] = Depends(require_registered_user),
) -> Dict[str, Any]:
    _ensure_sd_batch_enabled()
    owner_key = canonical_owner_key(user)
    col = db.collection("users").document(owner_key).collection("sd_lot_batches")
    rows: List[Dict[str, Any]] = []
    for snap in col.stream():
        data = snap.to_dict() or {}
        if not include_archived and data.get("status") == "archived":
            continue
        rows.append(
            {
                "batch_id": data.get("batch_id") or snap.id,
                "session_label": data.get("session_label") or "",
                "location_label": data.get("location_label") or "",
                "status": data.get("status") or "uploading",
                "expected_photo_count": int(data.get("expected_photo_count") or 0),
                "uploaded_photo_count": max(
                    int(data.get("uploaded_photo_count") or 0),
                    int(data.get("detected_photo_count") or 0),
                ),
                "lot_count": int(data.get("lot_count") or 0),
                "extracted_item_count": int(data.get("extracted_item_count") or 0),
                "committed_item_count": int(data.get("committed_item_count") or 0),
                "updated_at": _serialize_ts(data.get("updated_at")) or data.get("updated_at_iso") or "",
            }
        )

    rows.sort(key=lambda r: str(r.get("updated_at") or ""), reverse=True)
    return {"batches": rows[:limit]}


# ── Endpoint #3: GET /api/v1/sd_batches/{batch_id} ────────────────────────────

@router.get("/{batch_id}")
def get_sd_batch(
    batch_id: str,
    include: str = Query(default=""),
    offset: int = Query(default=0, ge=0),
    limit: int = Query(default=100, ge=1, le=300),
    user: Dict[str, Any] = Depends(require_registered_user),
) -> Dict[str, Any]:
    _ensure_sd_batch_enabled()
    owner_key = canonical_owner_key(user)
    batch_ref, batch_data = _load_batch_or_404(owner_key, batch_id)

    include_set = {part.strip().lower() for part in (include or "").split(",") if part.strip()}
    photo_docs = [snap.to_dict() or {} for snap in batch_ref.collection("photos").stream()]
    photo_docs.sort(key=lambda p: int(p.get("seq_index", 0)))

    uploaded_seqs = {
        str(int(p.get("seq_index", 0))): {
            "source_filename": p.get("source_filename") or "",
            "display_source_filename": p.get("display_source_filename") or p.get("source_filename") or "",
            "sha256": p.get("sha256") or "",
        }
        for p in photo_docs
    }

    resp: Dict[str, Any] = {
        "batch": _serialize_doc(batch_data),
        "uploaded_seqs": uploaded_seqs,
        "daily_quota": _get_daily_quota(user),
    }

    if "photos" in include_set:
        resp["photos"] = [_serialize_doc(p) for p in photo_docs[offset : offset + limit]]

    if "lots" in include_set:
        lot_docs = [snap.to_dict() or {} for snap in batch_ref.collection("lots").stream()]
        lot_docs.sort(key=lambda l: int(l.get("sort_order", 0)))
        resp["lots"] = [_serialize_doc(l) for l in lot_docs[offset : offset + limit]]

    if "items" in include_set:
        item_docs = [snap.to_dict() or {} for snap in batch_ref.collection("items").stream()]
        item_docs.sort(
            key=lambda it: (
                int(it["lot_number"]) if str(it.get("lot_number") or "").isdigit() else 999999,
                str(it.get("lot_item_id") or ""),
            )
        )
        resp["items"] = [_serialize_doc(it) for it in item_docs[offset : offset + limit]]

    return resp


# ── Endpoint #4: DELETE /api/v1/sd_batches/{batch_id} ─────────────────────────

@router.delete("/{batch_id}")
def delete_sd_batch(
    batch_id: str,
    user: Dict[str, Any] = Depends(require_registered_user),
) -> Dict[str, Any]:
    _ensure_sd_batch_enabled()
    owner_key = canonical_owner_key(user)
    batch_ref, batch_data = _load_batch_or_404(owner_key, batch_id)
    committed_count = int(batch_data.get("committed_item_count") or 0)

    if committed_count > 0:
        batch_ref.set(
            {
                "status": "archived",
                "updated_at": firestore.SERVER_TIMESTAMP,
                "updated_at_iso": datetime.now(timezone.utc).isoformat(),
            },
            merge=True,
        )
        return {
            "batch_id": batch_id,
            "action": "archived",
            "blobs_deleted": 0,
        }

    # Purge GCS blobs strictly under this user's batch prefix
    prefix = f"users/{owner_key}/sd_batches/{batch_id}/"
    blobs_deleted = 0
    try:
        bucket = storage_client.bucket(USER_CONTENT_BUCKET)
        if hasattr(bucket, "list_blobs"):
            for blob in list(bucket.list_blobs(prefix=prefix)):
                try:
                    blob.delete()
                    blobs_deleted += 1
                except Exception:
                    pass
    except Exception as exc:
        logger.warning("sd_lot_delete_blobs_error batch_id=%s err=%s", batch_id, type(exc).__name__)

    for sub in ("photos", "lots", "items", "meta"):
        for snap in list(batch_ref.collection(sub).stream()):
            snap.reference.delete()
    batch_ref.delete()

    return {
        "batch_id": batch_id,
        "action": "deleted",
        "blobs_deleted": blobs_deleted,
    }


# ── Endpoint #5: POST /api/v1/sd_batches/{batch_id}/photos ────────────────────

@router.post("/{batch_id}/photos")
async def upload_sd_batch_photo(
    batch_id: str,
    file: UploadFile = File(...),
    seq_index: int = Form(..., ge=0, le=MAX_BATCH_PHOTOS - 1),
    source_filename: str = Form(...),
    relative_path: str = Form(default=""),
    client_sha256: str = Form(default=""),
    user: Dict[str, Any] = Depends(require_registered_user),
) -> Dict[str, Any]:
    _ensure_sd_batch_enabled()
    owner_key = canonical_owner_key(user)
    batch_ref, _ = _load_batch_or_404(owner_key, batch_id)

    try:
        clean_filename = validate_source_filename(source_filename)
        clean_rel_path = validate_relative_path(relative_path) or clean_filename
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc

    # Stream-read in 64 KB chunks; abort immediately >15 MB with 413
    buf = bytearray()
    while True:
        chunk = await file.read(UPLOAD_STREAM_CHUNK_BYTES)
        if not chunk:
            break
        buf.extend(chunk)
        if len(buf) > MAX_IMAGE_BYTES:
            raise HTTPException(
                status_code=413,
                detail="Photo exceeds maximum size of 15 MB.",
            )
    raw_bytes = bytes(buf)
    if not raw_bytes:
        raise HTTPException(status_code=400, detail="Uploaded photo file is empty.")

    import hashlib
    actual_sha256 = hashlib.sha256(raw_bytes).hexdigest()
    clean_client_sha = (client_sha256 or "").strip().lower()
    if clean_client_sha and clean_client_sha != actual_sha256:
        raise HTTPException(status_code=400, detail="Photo SHA-256 checksum mismatch.")

    photo_doc_id = f"{seq_index:04d}"
    photo_ref = batch_ref.collection("photos").document(photo_doc_id)
    existing_snap = photo_ref.get()
    if getattr(existing_snap, "exists", False):
        existing = existing_snap.to_dict() or {}
        if existing.get("sha256") == actual_sha256:
            return {
                "seq_index": seq_index,
                "source_filename": existing.get("source_filename") or clean_filename,
                "sha256": actual_sha256,
                "gcs_original_uri": existing.get("gcs_original_uri") or "",
                "gcs_display_uri": existing.get("gcs_display_uri") or "",
                "exif_captured_at": existing.get("exif_captured_at") or "",
                "already_uploaded": True,
            }
        raise HTTPException(
            status_code=409,
            detail=f"Photo slot seq_index={seq_index} already contains a different file.",
        )

    existing_photos = list(batch_ref.collection("photos").stream())
    if len(existing_photos) >= MAX_BATCH_PHOTOS:
        raise HTTPException(
            status_code=409,
            detail=f"Batch already has the maximum of {MAX_BATCH_PHOTOS} photos.",
        )

    is_admin = user.get("admin") is True
    paid = _is_paid_tier(user)
    upload_limit = SD_BATCH_UPLOAD_PAID_LIMIT if paid else SD_BATCH_UPLOAD_FREE_LIMIT
    check_and_increment_rate_cap(
        _rate_key(user),
        "sd_batch_photo_upload",
        daily_limit=upload_limit,
        is_admin=is_admin,
        amount=1,
        detail_message=f"Daily SD photo upload limit reached ({upload_limit}/day).",
    )

    try:
        sanitized = sanitize_sd_photo_bytes(raw_bytes)
    except PayloadTooLargeError as exc:
        raise HTTPException(status_code=413, detail=str(exc)) from exc
    except InvalidImageError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc

    # Non-blocking OpenCV AJLOT QR pre-scan in worker thread (GEM M3)
    qr_res = await asyncio.to_thread(decode_ajlot_qr_from_bytes, sanitized["display_bytes"])

    safe_leaf = sanitize_gcs_leaf_name(clean_filename)
    orig_blob_path = f"users/{owner_key}/sd_batches/{batch_id}/originals/{seq_index:04d}_{safe_leaf}.jpg"
    disp_blob_path = f"users/{owner_key}/sd_batches/{batch_id}/display/{seq_index:04d}_{safe_leaf}.jpg"

    bucket = storage_client.bucket(USER_CONTENT_BUCKET)
    bucket.blob(orig_blob_path).upload_from_string(sanitized["original_bytes"], content_type="image/jpeg")
    bucket.blob(disp_blob_path).upload_from_string(sanitized["display_bytes"], content_type="image/jpeg")

    gcs_orig_uri = f"gs://{USER_CONTENT_BUCKET}/{orig_blob_path}"
    gcs_disp_uri = f"gs://{USER_CONTENT_BUCKET}/{disp_blob_path}"

    photo_record = {
        "seq_index": seq_index,
        "source_filename": clean_filename,
        "relative_path": clean_rel_path,
        "display_source_filename": clean_filename,
        "sha256": actual_sha256,
        "bytes_original": len(sanitized["original_bytes"]),
        "width": sanitized["width"],
        "height": sanitized["height"],
        "gcs_original_uri": gcs_orig_uri,
        "gcs_display_uri": gcs_disp_uri,
        "exif_captured_at": sanitized["exif_captured_at"],
        "dropped": False,
        "qr_scan_status": qr_res.get("qr_scan_status", "error"),
        "qr_status": qr_res.get("qr_status", "none"),
        "qr_detected_lots": list(qr_res.get("qr_detected_lots") or []),
        "stage1_status": "pending",
        "has_lot_card": False,
        "detected_lot_number": "",
        "lot_card_confidence": 0.0,
        "card_evidence": "",
        "card_orientation_ambiguous": False,
        "alternative_lot_number": "",
        "multiple_cards_in_frame": False,
        "photo_role": "other",
        "estimated_item_count": 1,
        "is_blurry_or_glare": False,
        "quality_note": "",
    }
    photo_ref.set(photo_record)
    actual_uploaded = sum(1 for _ in batch_ref.collection("photos").stream())
    batch_ref.set(
        {
            "uploaded_photo_count": actual_uploaded,
            "updated_at": firestore.SERVER_TIMESTAMP,
            "updated_at_iso": datetime.now(timezone.utc).isoformat(),
        },
        merge=True,
    )

    return {
        "seq_index": seq_index,
        "source_filename": clean_filename,
        "sha256": actual_sha256,
        "gcs_original_uri": gcs_orig_uri,
        "gcs_display_uri": gcs_disp_uri,
        "exif_captured_at": sanitized["exif_captured_at"],
        "already_uploaded": False,
    }


# ── Endpoint #6: POST /api/v1/sd_batches/{batch_id}/sign_thumbs ───────────────

def _embed_thumb_jpeg_b64_sync(bucket_name: str, blob_name: str) -> Optional[str]:
    """Download validated blob and encode a 120x120 JPEG q70 thumbnail as base64."""
    blob = storage_client.bucket(bucket_name).blob(blob_name)
    if not hasattr(blob, "download_as_bytes"):
        return None
    raw_bytes = blob.download_as_bytes()
    if not raw_bytes:
        return None
    with Image.open(io.BytesIO(raw_bytes)) as img:
        rgb = img.convert("RGB")
        rgb.thumbnail((120, 120), Image.Resampling.LANCZOS)
        buf = io.BytesIO()
        rgb.save(buf, format="JPEG", quality=70, exif=b"", icc_profile=None)
        return base64.b64encode(buf.getvalue()).decode("ascii")


@router.post("/{batch_id}/sign_thumbs")
async def sign_sd_batch_thumbs(
    batch_id: str,
    req: SignThumbsRequest,
    user: Dict[str, Any] = Depends(require_registered_user),
) -> Dict[str, Any]:
    _ensure_sd_batch_enabled()
    owner_key = canonical_owner_key(user)
    batch_ref, _ = _load_batch_or_404(owner_key, batch_id)

    is_admin = user.get("admin") is True
    check_and_increment_rate_cap(
        _rate_key(user),
        "sd_batch_sign_thumbs",
        daily_limit=SD_BATCH_SIGN_THUMBS_DAILY_LIMIT,
        is_admin=is_admin,
        amount=len(req.seqs),
        detail_message=f"Daily SD batch thumbnail limit reached ({SD_BATCH_SIGN_THUMBS_DAILY_LIMIT}/day).",
    )

    uri_field = "gcs_original_uri" if req.variant == "original" else "gcs_display_uri"
    signed_urls: Dict[str, str] = {}
    embedded_thumbs: Dict[str, str] = {}
    for seq in req.seqs:
        if seq < 0 or seq >= MAX_BATCH_PHOTOS:
            continue
        snap = batch_ref.collection("photos").document(f"{seq:04d}").get()
        if not getattr(snap, "exists", False):
            continue
        data = snap.to_dict() or {}
        raw_uri = str(data.get(uri_field) or data.get("gcs_display_uri") or "")
        # Zero-trust re-validation (403 on tampered URI)
        bucket_name, blob_name = validate_batch_gcs_uri(raw_uri, owner_key, batch_id)
        if req.embed_jpeg_b64:
            try:
                b64_str = await asyncio.to_thread(_embed_thumb_jpeg_b64_sync, bucket_name, blob_name)
                if b64_str:
                    embedded_thumbs[str(seq)] = b64_str
            except Exception as exc:
                logger.warning("sd_lot_embed_thumb_skip seq=%s err=%s", seq, type(exc).__name__)
        signed_urls[str(seq)] = generate_v4_signed_get_url(
            storage_client,
            bucket_name,
            blob_name,
            expiry_minutes=SIGN_THUMBS_EXPIRY_MINUTES,
        )

    out: Dict[str, Any] = {
        "expires_in_seconds": SIGN_THUMBS_EXPIRY_MINUTES * 60,
        "signed_urls": signed_urls,
    }
    if req.embed_jpeg_b64:
        out["embedded_thumbs"] = embedded_thumbs
    return out


# ── Endpoint #7: POST /api/v1/sd_batches/{batch_id}/detect_lots ───────────────

@router.post("/{batch_id}/detect_lots")
def detect_sd_batch_lots(
    batch_id: str,
    req: DetectLotsRequest,
    user: Dict[str, Any] = Depends(require_registered_user),
) -> Dict[str, Any]:
    _ensure_sd_batch_enabled()
    owner_key = canonical_owner_key(user)
    batch_ref, _ = _load_batch_or_404(owner_key, batch_id)

    all_photos = [snap.to_dict() or {} for snap in batch_ref.collection("photos").stream()]
    if not all_photos:
        raise HTTPException(status_code=400, detail="No photos uploaded in this batch yet.")
    all_photos.sort(key=lambda p: int(p.get("seq_index", 0)))

    # Missing seq_index gap check (0..max_seq)
    present_seqs = {int(p.get("seq_index", 0)) for p in all_photos}
    max_seq = max(present_seqs)
    missing_seqs = [i for i in range(max_seq + 1) if i not in present_seqs]
    if missing_seqs and not req.allow_gaps:
        raise HTTPException(
            status_code=400,
            detail=(
                f"Missing {len(missing_seqs)} photo(s) in sequence (seq_index: {missing_seqs[:10]}). "
                "Re-upload missing photos or pass allow_gaps=true to continue."
            ),
        )

    # Disambiguate colliding rollover filenames (100CANON/IMG_0001.JPG vs 101CANON/IMG_0001.JPG)
    disp_map = compute_display_source_filenames(all_photos)
    for p in all_photos:
        seq = int(p["seq_index"])
        new_disp = disp_map.get(seq, p.get("source_filename") or "")
        if p.get("display_source_filename") != new_disp:
            p["display_source_filename"] = new_disp
            batch_ref.collection("photos").document(f"{seq:04d}").set(
                {"display_source_filename": new_disp}, merge=True
            )

    # Zero-trust GCS URI validation on every active photo in chunk
    active_photos = [p for p in all_photos if not p.get("dropped")]
    window = [p for p in active_photos if int(p["seq_index"]) >= req.start_seq][: req.limit]
    for p in window:
        validate_batch_gcs_uri(str(p.get("gcs_display_uri") or ""), owner_key, batch_id)

    uncached = [
        p for p in window
        if req.force_redetect or p.get("stage1_status") != "done"
    ]
    if uncached:
        photos_by_seq = {int(p["seq_index"]): p for p in all_photos}
        needs_gemini: List[Dict[str, Any]] = []
        qr_updates: Dict[int, Dict[str, Any]] = {}

        for p in uncached:
            seq = int(p["seq_index"])
            # Fallback OpenCV QR scan once for pre-upgrade photos missing qr_scan_status == "done"
            if req.force_redetect or p.get("qr_scan_status") != "done":
                bkt, blb = validate_batch_gcs_uri(str(p.get("gcs_display_uri") or ""), owner_key, batch_id)
                try:
                    raw_disp = storage_client.bucket(bkt).blob(blb).download_as_bytes()
                except Exception:
                    raw_disp = b""
                if raw_disp:
                    qr_res = decode_ajlot_qr_from_bytes(raw_disp)
                    p["qr_scan_status"] = qr_res.get("qr_scan_status", "error")
                    p["qr_status"] = qr_res.get("qr_status", "none")
                    p["qr_detected_lots"] = list(qr_res.get("qr_detected_lots") or [])
                    qr_updates[seq] = {
                        "qr_scan_status": p["qr_scan_status"],
                        "qr_status": p["qr_status"],
                        "qr_detected_lots": p["qr_detected_lots"],
                    }

            qr_status = str(p.get("qr_status") or "none")
            qr_lots = list(p.get("qr_detected_lots") or [])
            if qr_status == "single" and len(qr_lots) == 1:
                lot_code = qr_lots[0]
                fields = {
                    "qr_scan_status": p.get("qr_scan_status", "done"),
                    "qr_status": "single",
                    "qr_detected_lots": [lot_code],
                    "stage1_status": "done",
                    "has_lot_card": True,
                    "detected_lot_number": lot_code,
                    "lot_card_confidence": 1.0,
                    "detection_source": "qr_deterministic",
                    "card_evidence": f"Thermal Lot QR decoded: AJLOT:{lot_code}",
                    "card_orientation_ambiguous": False,
                    "alternative_lot_number": "",
                    "multiple_cards_in_frame": False,
                    "photo_role": "lot_anchor_overview",
                    "is_blurry_or_glare": False,
                    "quality_note": "",
                }
                batch_ref.collection("photos").document(f"{seq:04d}").set(fields, merge=True)
                if seq in photos_by_seq:
                    photos_by_seq[seq].update(fields)
            elif qr_status == "multiple" and len(qr_lots) >= 2:
                fields = {
                    "qr_scan_status": p.get("qr_scan_status", "done"),
                    "qr_status": "multiple",
                    "qr_detected_lots": qr_lots,
                    "stage1_status": "done",
                    "has_lot_card": True,
                    "detected_lot_number": "",
                    "lot_card_confidence": 0.0,
                    "detection_source": "qr_multiple_conflict",
                    "card_evidence": f"Multiple Thermal Lot QR codes in frame ({', '.join(qr_lots)}) — please confirm",
                    "card_orientation_ambiguous": False,
                    "alternative_lot_number": "",
                    "multiple_cards_in_frame": True,
                    "photo_role": "lot_anchor_overview",
                    "is_blurry_or_glare": False,
                    "quality_note": "Multiple Lot QR codes in one frame",
                }
                batch_ref.collection("photos").document(f"{seq:04d}").set(fields, merge=True)
                if seq in photos_by_seq:
                    photos_by_seq[seq].update(fields)
            else:
                if seq in qr_updates:
                    batch_ref.collection("photos").document(f"{seq:04d}").set(qr_updates[seq], merge=True)
                needs_gemini.append(p)

        if needs_gemini:
            is_admin = user.get("admin") is True
            paid = _is_paid_tier(user)
            detect_limit = SD_BATCH_DETECT_PAID_LIMIT if paid else SD_BATCH_DETECT_FREE_LIMIT
            check_and_increment_sd_dual_rate_cap(
                uid=_rate_key(user),
                endpoint="sd_batch_detect_photos",
                amount=len(needs_gemini),
                per_user_limit=detect_limit,
                global_limit=SD_BATCH_DETECT_GLOBAL_LIMIT,
                is_admin=is_admin,
                label="SD Lot Card scan",
            )

            # Process up to 4 non-QR photos per Gemini call with max_workers=2
            mini_batches = [needs_gemini[i : i + 4] for i in range(0, len(needs_gemini), 4)]
            merged_results: Dict[int, Dict[str, Any]] = {}
            with ThreadPoolExecutor(max_workers=2) as pool:
                futures = [
                    pool.submit(_detect_stage1_mini_batch, mb, owner_key, batch_id)
                    for mb in mini_batches
                ]
                for fut in futures:
                    merged_results.update(fut.result())

            for seq, fields in merged_results.items():
                batch_ref.collection("photos").document(f"{seq:04d}").set(fields, merge=True)
                if seq in photos_by_seq:
                    photos_by_seq[seq].update(fields)

    # Determine next_seq
    last_seq = int(window[-1]["seq_index"]) if window else req.start_seq - 1
    remaining_after = [p for p in active_photos if int(p["seq_index"]) > last_seq]
    next_seq = int(remaining_after[0]["seq_index"]) if remaining_after else None

    detected_count = sum(1 for p in active_photos if p.get("stage1_status") in ("done", "error"))
    done = next_seq is None and detected_count >= len(active_photos)

    exif_warnings = detect_exif_order_warnings(all_photos)
    existing_lots = [snap.to_dict() or {} for snap in batch_ref.collection("lots").stream()]
    has_manual_edits = any(bool(l.get("user_edited")) for l in existing_lots)
    photos_by_seq = {int(p["seq_index"]): p for p in all_photos}

    lots_out: List[Dict[str, Any]] = existing_lots
    if done:
        if req.force_redetect or not has_manual_edits or not existing_lots:
            lots_out = group_photos_into_lots(all_photos)
            # Replace lots subcollection cleanly
            for snap in list(batch_ref.collection("lots").stream()):
                snap.reference.delete()
            for lot in lots_out:
                batch_ref.collection("lots").document(lot["lot_doc_id"]).set(lot)
        else:
            lots_out = recompute_lot_warnings(existing_lots, photos_by_seq)
            for lot in lots_out:
                batch_ref.collection("lots").document(lot["lot_doc_id"]).set(lot)

    warnings_count = sum(1 for l in lots_out if l.get("needs_boundary_review"))
    batch_ref.set(
        {
            "uploaded_photo_count": len(all_photos),
            "detected_photo_count": detected_count,
            "lot_count": len(lots_out),
            "exif_order_warnings": exif_warnings,
            "status": "reviewing_lots" if done else "detecting",
            "updated_at": firestore.SERVER_TIMESTAMP,
            "updated_at_iso": datetime.now(timezone.utc).isoformat(),
        },
        merge=True,
    )

    return {
        "processed_in_chunk": len(window),
        "total_photos": len(active_photos),
        "next_seq": next_seq,
        "done": done,
        "lots": [_serialize_doc(l) for l in lots_out],
        "warnings_count": warnings_count,
        "exif_order_warnings": exif_warnings,
    }


# ── Endpoint #8: PATCH /api/v1/sd_batches/{batch_id}/lots ─────────────────────

@router.patch("/{batch_id}/lots")
def patch_sd_batch_lots(
    batch_id: str,
    req: PatchLotsRequest,
    user: Dict[str, Any] = Depends(require_registered_user),
) -> Dict[str, Any]:
    _ensure_sd_batch_enabled()
    owner_key = canonical_owner_key(user)
    batch_ref, _ = _load_batch_or_404(owner_key, batch_id)

    photos = [snap.to_dict() or {} for snap in batch_ref.collection("photos").stream()]
    photos.sort(key=lambda p: int(p.get("seq_index", 0)))
    lots = [snap.to_dict() or {} for snap in batch_ref.collection("lots").stream()]
    lots.sort(key=lambda l: int(l.get("sort_order", 0)))
    items = [snap.to_dict() or {} for snap in batch_ref.collection("items").stream()]

    committed_lot_ids = {
        str(it.get("lot_doc_id") or "")
        for it in items
        if it.get("committed_doc_id")
    }

    undo_ref = batch_ref.collection("meta").document("undo_snapshot")
    undo_snap = undo_ref.get()
    undo_snapshot = undo_snap.to_dict() if getattr(undo_snap, "exists", False) else None

    params = req.model_dump(exclude={"action"}, exclude_none=True)
    try:
        updated_lots, updated_photos, next_undo, invalidated_lot_ids = apply_lot_mutation(
            lots=lots,
            photos=photos,
            action=req.action,
            params=params,
            undo_snapshot=undo_snapshot,
            committed_lot_ids=committed_lot_ids,
        )
    except PermissionError as exc:
        raise HTTPException(status_code=409, detail=str(exc)) from exc
    except KeyError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc

    # Persist updated dropped flags on photos
    old_dropped = {int(p["seq_index"]): bool(p.get("dropped")) for p in photos}
    for p in updated_photos:
        seq = int(p["seq_index"])
        if bool(p.get("dropped")) != old_dropped.get(seq, False):
            batch_ref.collection("photos").document(f"{seq:04d}").set(
                {"dropped": bool(p.get("dropped"))}, merge=True
            )

    # Sync lots subcollection
    new_lot_ids = {l["lot_doc_id"] for l in updated_lots}
    for old_l in lots:
        if old_l["lot_doc_id"] not in new_lot_ids:
            batch_ref.collection("lots").document(old_l["lot_doc_id"]).delete()
    for l in updated_lots:
        batch_ref.collection("lots").document(l["lot_doc_id"]).set(l)

    # Purge uncommitted stale items on invalidated lots
    inv_set = set(invalidated_lot_ids)
    remaining_items_count = 0
    for it in items:
        if it.get("lot_doc_id") in inv_set and not it.get("committed_doc_id"):
            batch_ref.collection("items").document(it["id"]).delete()
        else:
            remaining_items_count += 1

    # Save or clear undo snapshot
    if next_undo is not None:
        undo_ref.set(next_undo)
        can_undo = True
    else:
        if getattr(undo_snap, "exists", False):
            undo_ref.delete()
        can_undo = False

    batch_ref.set(
        {
            "lot_count": len(updated_lots),
            "extracted_item_count": remaining_items_count,
            "can_undo": can_undo,
            "updated_at": firestore.SERVER_TIMESTAMP,
            "updated_at_iso": datetime.now(timezone.utc).isoformat(),
        },
        merge=True,
    )

    dropped_photos = [
        {
            "seq_index": int(p["seq_index"]),
            "source_filename": p.get("display_source_filename") or p.get("source_filename") or "",
        }
        for p in updated_photos
        if p.get("dropped")
    ]
    return {
        "lots": [_serialize_doc(l) for l in updated_lots],
        "dropped_photos": dropped_photos,
        "can_undo": can_undo,
        "invalidated_lot_ids": invalidated_lot_ids,
    }


# ── Endpoint #9: POST /api/v1/sd_batches/{batch_id}/extract_lots ──────────────

def _acquire_lot_lease(lot_ref, now_utc: datetime) -> None:
    """Atomically transition lot to extracting with 90s lease; 409 if active lease held."""
    lease_until = now_utc + timedelta(seconds=LOT_EXTRACTION_LEASE_SECONDS)
    txn = db.transaction()

    @firestore.transactional
    def _step(transaction):
        snap = lot_ref.get(transaction=transaction)
        if not getattr(snap, "exists", False):
            raise HTTPException(status_code=404, detail="Lot not found.")
        data = snap.to_dict() or {}
        if data.get("extraction_status") == "extracting":
            exp = _as_utc_datetime(data.get("lease_expires_at"))
            if exp is not None and exp > now_utc:
                raise HTTPException(
                    status_code=409,
                    detail="Extraction is already in progress for this Lot (already_in_progress).",
                )
        transaction.set(
            lot_ref,
            {
                "extraction_status": "extracting",
                "lease_expires_at": lease_until,
                "extraction_error": "",
            },
            merge=True,
        )

    _step(txn)


@router.post("/{batch_id}/extract_lots")
async def extract_sd_batch_lots(
    batch_id: str,
    req: ExtractLotsRequest,
    user: Dict[str, Any] = Depends(require_registered_user),
) -> Dict[str, Any]:
    _ensure_sd_batch_enabled()
    owner_key = canonical_owner_key(user)
    batch_ref, _ = _load_batch_or_404(owner_key, batch_id)

    all_photos = [snap.to_dict() or {} for snap in batch_ref.collection("photos").stream()]
    active_photos = [p for p in all_photos if not p.get("dropped")]
    if not active_photos:
        raise HTTPException(status_code=400, detail="No active photos in this batch.")
    if any(p.get("stage1_status") == "pending" for p in active_photos):
        raise HTTPException(
            status_code=400,
            detail="Lot Card scanning (Stage 1) must finish before item extraction.",
        )

    photos_by_seq = {int(p["seq_index"]): p for p in all_photos}
    all_lots = [snap.to_dict() or {} for snap in batch_ref.collection("lots").stream()]
    all_lots.sort(key=lambda l: int(l.get("sort_order", 0)))
    if not all_lots:
        raise HTTPException(status_code=400, detail="No Lots available to extract.")

    lots_by_id = {l["lot_doc_id"]: l for l in all_lots}
    if req.lot_ids:
        selected_pool = []
        for lid in req.lot_ids:
            if lid not in lots_by_id:
                raise HTTPException(status_code=404, detail=f"Lot '{lid}' not found.")
            selected_pool.append(lots_by_id[lid])
    else:
        selected_pool = [
            l for l in all_lots
            if req.force_reextract or l.get("extraction_status") != "extracted"
        ]

    # Guard unassigned buckets (leading or mid-sequence) unless explicitly opted in
    for lot in selected_pool:
        if is_unassigned_lot(lot) and not req.include_unassigned:
            if req.lot_ids or len(selected_pool) == 1:
                raise HTTPException(
                    status_code=400,
                    detail=(
                        "Unassigned photos must be given a Lot number (or hidden) before AI extraction, "
                        "or pass include_unassigned=true to catalog them as UNASSIGNED."
                    ),
                )
    if not req.include_unassigned:
        selected_pool = [l for l in selected_pool if not is_unassigned_lot(l)]

    if not selected_pool:
        all_items = [snap.to_dict() or {} for snap in batch_ref.collection("items").stream()]
        return {
            "extracted_lot_ids": [],
            "active_lot_next_window": None,
            "remaining_lot_ids": [],
            "done": True,
            "chunk_items": [],
            "total_items_count": len(all_items),
        }

    # Enforce max_lots=2 ONLY when combined photo count <= 8
    target_lots: List[Dict[str, Any]] = [selected_pool[0]]
    if req.max_lots == 2 and len(selected_pool) >= 2:
        c0 = len(selected_pool[0].get("photo_seqs") or [])
        c1 = len(selected_pool[1].get("photo_seqs") or [])
        if c0 <= MEGA_LOT_WINDOW_THRESHOLD and c1 <= MEGA_LOT_WINDOW_THRESHOLD and (c0 + c1) <= 8:
            target_lots.append(selected_pool[1])

    # Validate photo counts & zero-trust GCS URIs BEFORE charging quota or acquiring leases
    prepared_targets: List[Tuple[Dict[str, Any], List[Dict[str, Any]], List[Dict[str, Any]], Optional[int]]] = []
    total_window_photos = 0
    for lot in target_lots:
        lot_photos = [
            photos_by_seq[s]
            for s in sorted(int(x) for x in (lot.get("photo_seqs") or []))
            if s in photos_by_seq and not photos_by_seq[s].get("dropped")
        ]
        if not lot_photos:
            raise HTTPException(status_code=400, detail=f"Lot {lot.get('lot_number')} has no active photos.")
        if len(lot_photos) > MAX_LOT_PHOTOS:
            raise HTTPException(
                status_code=400,
                detail=(
                    f"Lot #{lot.get('lot_number')} has {len(lot_photos)} photos (maximum is {MAX_LOT_PHOTOS}). "
                    "Please split this Lot into two smaller Lots in Step 2 first."
                ),
            )
        for p in lot_photos:
            validate_batch_gcs_uri(str(p.get("gcs_display_uri") or ""), owner_key, batch_id)

        eff_window_idx = req.window_index if len(target_lots) == 1 else 0
        window_photos, next_win = _compute_mega_lot_window(lot_photos, eff_window_idx)
        if not window_photos:
            raise HTTPException(status_code=400, detail="Requested mega-lot window_index is out of range.")
        prepared_targets.append((lot, lot_photos, window_photos, next_win))
        total_window_photos += len(window_photos)

    is_admin = user.get("admin") is True
    paid = _is_paid_tier(user)
    extract_limit = SD_BATCH_EXTRACT_PAID_LIMIT if paid else SD_BATCH_EXTRACT_FREE_LIMIT
    models_to_try = _resolve_stage2_models(paid)

    # Read existing collection + up to 20 open owner batches once for reconciliation
    existing_snapshot = _read_existing_collection_summary(owner_key)
    open_batch_items = _read_open_batch_items(owner_key, batch_id, max_batches=20)

    # Acquire transactional 90s leases BEFORE charging AI quota (so 409 never burns quota)
    now_utc = datetime.now(timezone.utc)
    leased_refs: List[Any] = []
    try:
        for lot, _, _, _ in prepared_targets:
            lot_ref = batch_ref.collection("lots").document(lot["lot_doc_id"])
            _acquire_lot_lease(lot_ref, now_utc)
            leased_refs.append(lot_ref)
    except HTTPException:
        # Release any earlier leases acquired in this request
        for ref in leased_refs:
            ref.set({"extraction_status": "pending", "lease_expires_at": None}, merge=True)
        raise

    # Charge split dual rate cap now that leases are held
    try:
        check_and_increment_sd_dual_rate_cap(
            uid=_rate_key(user),
            endpoint="sd_batch_extract_photos",
            amount=total_window_photos,
            per_user_limit=extract_limit,
            global_limit=SD_BATCH_EXTRACT_GLOBAL_LIMIT,
            is_admin=is_admin,
            label="SD Lot AI identification",
        )
    except HTTPException:
        for ref in leased_refs:
            ref.set({"extraction_status": "pending", "lease_expires_at": None}, merge=True)
        raise

    extracted_lot_ids: List[str] = []
    chunk_items: List[Dict[str, Any]] = []
    active_lot_next_window: Optional[int] = None

    for lot, lot_photos, window_photos, next_win in prepared_targets:
        lot_doc_id = lot["lot_doc_id"]
        lot_ref = batch_ref.collection("lots").document(lot_doc_id)
        lot_num = str(lot.get("lot_number") or "")
        eff_window_idx = req.window_index if len(prepared_targets) == 1 else 0

        # Load prior items for this lot if continuing a mega-lot window (>0)
        prior_items: List[Dict[str, Any]] = []
        if eff_window_idx > 0:
            prior_items = [
                snap.to_dict() or {}
                for snap in batch_ref.collection("items").stream()
                if (snap.to_dict() or {}).get("lot_doc_id") == lot_doc_id
            ]
            prior_items.sort(key=lambda x: str(x.get("lot_item_id") or ""))

        prior_context_block = ""
        if prior_items:
            summaries = [
                {"item_index": idx, "title": it.get("title", ""), "lot_item_id": it.get("lot_item_id", "")}
                for idx, it in enumerate(prior_items)
            ]
            prior_context_block = (
                "\nPRIOR EXTRACTED ITEMS IN THIS MEGA-LOT (from earlier photos):\n"
                + json.dumps(summaries)
                + "\nIf a photo in this window shows another angle/close-up of an existing item above, "
                "set merge_into_item_index to its item_index; otherwise set merge_into_item_index to null.\n"
            )

        prompt_text = STAGE2_LOT_EXTRACTION_PROMPT.format(
            lot_number=lot_num,
            prior_context_block=prior_context_block,
        )

        success = False
        try:
            raw_text = ""
            parsed_resp: Optional[Stage2LotResponse] = None
            last_err: Optional[Exception] = None
            for m_id in models_to_try:
                try:
                    raw_text = _call_gemini_with_uri_fallback(
                        model_id=m_id,
                        photos=window_photos,
                        prompt_text=prompt_text,
                        owner_key=owner_key,
                        batch_id=batch_id,
                        stage="stage2_extract",
                        lot_doc_id=lot_doc_id,
                        window_index=eff_window_idx if len(lot_photos) > MEGA_LOT_WINDOW_THRESHOLD else None,
                        high_resolution=True,
                    )
                    cleaned = strip_json_fences(raw_text)
                    parsed_resp = Stage2LotResponse.model_validate(json.loads(cleaned))
                    break
                except Exception as exc:
                    last_err = exc
                    logger.warning(
                        "sd_lot_stage2_model_failed batch_id=%s lot=%s model=%s err=%s",
                        batch_id,
                        lot_doc_id,
                        m_id,
                        type(exc).__name__,
                    )

            # Bounded 2x2 Pillow quadrant crop assist (<=4 crops) for single multi-item tray overviews
            if (
                parsed_resp is not None
                and genai_client is not None
                and len(window_photos) == 1
                and len(parsed_resp.items) <= 1
                and int(window_photos[0].get("estimated_item_count") or 1) > 1
                and str(window_photos[0].get("photo_role") or "") in ("group_overview", "lot_anchor_overview")
            ):
                try:
                    used_count = read_rate_cap_count(_rate_key(user), "sd_batch_extract_photos")
                    if is_admin or (used_count + 1 <= extract_limit):
                        q_parts = await asyncio.to_thread(
                            _generate_quadrant_parts_for_photo,
                            window_photos[0],
                            owner_key,
                            batch_id,
                            prompt_text,
                        )
                        if q_parts:
                            q_cfg = _make_genai_config(models_to_try[0], high_resolution=True)
                            q_resp = genai_client.models.generate_content(
                                model=models_to_try[0],
                                contents=q_parts,
                                config=q_cfg,
                            )
                            q_parsed = Stage2LotResponse.model_validate(
                                json.loads(strip_json_fences(str(getattr(q_resp, "text", "") or "")))
                            )
                            if len(q_parsed.items) > len(parsed_resp.items):
                                parsed_resp = q_parsed
                except Exception as crop_exc:
                    logger.warning(
                        "sd_lot_quadrant_crop_skipped batch_id=%s lot=%s err=%s",
                        batch_id,
                        lot_doc_id,
                        type(crop_exc).__name__,
                    )

            if parsed_resp is None:
                raise RuntimeError(f"Stage 2 extraction failed: {type(last_err).__name__ if last_err else 'unknown'}")

            validated_items = post_validate_extracted_items(
                lot_number=lot_num,
                lot_doc_id=lot_doc_id,
                sd_batch_id=batch_id,
                raw_items=parsed_resp.items,
                lot_photos=lot_photos,
                is_multi_item_lot=bool(parsed_resp.is_multi_item_lot or len(parsed_resp.items) > 1 or len(prior_items) > 0),
                existing_items=prior_items if eff_window_idx > 0 else None,
            )

            for it in validated_items:
                rec = reconcile_extracted_item(
                    it,
                    existing_snapshot,
                    open_batch_items=open_batch_items,
                    current_batch_id=batch_id,
                )
                it["recommended_action"] = rec["recommended_action"]

            # Replace uncommitted items for this lot
            for snap in list(batch_ref.collection("items").stream()):
                d = snap.to_dict() or {}
                if d.get("lot_doc_id") == lot_doc_id and not d.get("committed_doc_id"):
                    snap.reference.delete()
            for it in validated_items:
                batch_ref.collection("items").document(it["id"]).set(it)

            if next_win is not None:
                # Intermediate mega-lot window: explicitly release lease & advance cursor
                lot_ref.set(
                    {
                        "extraction_status": "pending",
                        "lease_expires_at": None,
                        "next_window_index": next_win,
                        "extraction_error": "",
                    },
                    merge=True,
                )
                active_lot_next_window = next_win
            else:
                lot_ref.set(
                    {
                        "extraction_status": "extracted",
                        "lease_expires_at": None,
                        "next_window_index": 0,
                        "extraction_error": "",
                    },
                    merge=True,
                )
                extracted_lot_ids.append(lot_doc_id)

            chunk_items.extend([_serialize_doc(it) for it in validated_items])
            success = True
        except Exception as exc:
            lot_ref.set(
                {
                    "extraction_status": "error",
                    "lease_expires_at": None,
                    "extraction_error": f"{type(exc).__name__}: {str(exc)[:240]}",
                },
                merge=True,
            )
            raise HTTPException(
                status_code=502,
                detail=f"AI extraction failed for Lot #{lot_num}. Please retry this Lot.",
            ) from exc
        finally:
            if not success:
                # Guarantee lease release even on unexpected cancellation/error
                try:
                    lot_ref.set({"lease_expires_at": None}, merge=True)
                except Exception:
                    pass

    # Recompute remaining lots & total items
    refreshed_lots = [snap.to_dict() or {} for snap in batch_ref.collection("lots").stream()]
    refreshed_lots.sort(key=lambda l: int(l.get("sort_order", 0)))
    remaining_lot_ids = [
        l["lot_doc_id"]
        for l in refreshed_lots
        if l.get("extraction_status") != "extracted"
        and (req.include_unassigned or not is_unassigned_lot(l))
    ]
    all_items = [snap.to_dict() or {} for snap in batch_ref.collection("items").stream()]
    done = len(remaining_lot_ids) == 0 and active_lot_next_window is None

    batch_ref.set(
        {
            "extracted_item_count": len(all_items),
            "status": "ready_to_commit" if done else "extracting",
            "updated_at": firestore.SERVER_TIMESTAMP,
            "updated_at_iso": datetime.now(timezone.utc).isoformat(),
        },
        merge=True,
    )

    return {
        "extracted_lot_ids": extracted_lot_ids,
        "active_lot_next_window": active_lot_next_window,
        "remaining_lot_ids": remaining_lot_ids,
        "done": done,
        "chunk_items": chunk_items,
        "total_items_count": len(all_items),
    }


# ── Endpoint #10: PATCH /api/v1/sd_batches/{batch_id}/items/{item_id} ─────────

@router.patch("/{batch_id}/items/{item_id}")
def patch_sd_batch_item(
    batch_id: str,
    item_id: str,
    req: PatchItemRequest,
    user: Dict[str, Any] = Depends(require_registered_user),
) -> Dict[str, Any]:
    _ensure_sd_batch_enabled()
    owner_key = canonical_owner_key(user)
    batch_ref, _ = _load_batch_or_404(owner_key, batch_id)

    clean_item_id = (item_id or "").strip()
    if not clean_item_id or "/" in clean_item_id or ".." in clean_item_id:
        raise HTTPException(status_code=400, detail="Invalid item_id.")

    item_ref = batch_ref.collection("items").document(clean_item_id)
    snap = item_ref.get()
    if not getattr(snap, "exists", False):
        raise HTTPException(status_code=404, detail="Item not found.")

    item = snap.to_dict() or {}
    if item.get("committed_doc_id"):
        raise HTTPException(status_code=409, detail="Item has already been saved to your collection.")

    updates = req.model_dump(exclude_none=True)
    for k, v in updates.items():
        if isinstance(v, str):
            item[k] = v.strip()
        else:
            item[k] = v

    # Sync item_type on category change
    cat = (item.get("category") or "other").strip().lower()
    if cat not in VALID_CATEGORIES:
        cat = "other"
    item["category"] = cat
    item["item_type"] = category_to_item_type(cat)

    # Recompute lot_item_id
    lot_num = str(item.get("lot_number") or "")
    sub = str(item.get("lot_sub_item") or "").strip().lower()
    item["lot_sub_item"] = sub
    item["lot_item_id"] = f"{lot_num}{sub}" if sub else lot_num

    # Normalize denomination for coins
    if cat == "coin" and item.get("denomination"):
        try:
            canon_d, _, _ = normalize_denomination(
                item["denomination"],
                country=item.get("country_origin") or "USA",
                item_type="coin",
            )
            if canon_d:
                item["denomination"] = canon_d
        except Exception:
            pass

    # Re-apply blank-mint guard (respecting explicit user confirmation)
    mint_confirmed = bool(item.get("mint_user_confirmed"))
    mint_fac, mint_mark, flag_mint = sanitize_mint_fields(
        category=cat,
        country_origin=item.get("country_origin") or "United States",
        year_or_era=item.get("year_or_era") or "",
        denomination=item.get("denomination") or "",
        program_series=item.get("program_series") or "",
        variety=item.get("variety") or "",
        grading_service=item.get("grading_service") or "",
        raw_mint_mark=item.get("mint_mark") or "",
        raw_mint=item.get("mint") or "",
        mint_mark_visible_in_photo=mint_confirmed or bool(item.get("mint_mark")),
        mint_user_confirmed=mint_confirmed,
    )
    item["mint"] = mint_fac
    item["mint_mark"] = mint_mark
    item["Mint Mark"] = mint_mark

    # Re-apply scoped raw-grade guard
    clean_cond, flag_grade = sanitize_condition_grade(
        category=cat,
        grading_service=item.get("grading_service") or "",
        raw_condition=item.get("condition") or "",
    )
    item["condition"] = clean_cond

    flags = [str(f) for f in (item.get("needs_physical_verification") or []) if str(f).strip()]
    if mint_confirmed and "verify_mint_mark" in flags:
        flags = [f for f in flags if f != "verify_mint_mark"]
    elif flag_mint and "verify_mint_mark" not in flags:
        flags.append("verify_mint_mark")
    if flag_grade and "verify_grade_physically" not in flags:
        flags.append("verify_grade_physically")
    elif not flag_grade and "verify_grade_physically" in flags and (item.get("grading_service") or "").strip():
        flags = [f for f in flags if f != "verify_grade_physically"]
    item["needs_physical_verification"] = flags

    # Live re-score reconciliation when item identity/metadata fields change
    try:
        if any(
            k in updates
            for k in (
                "title",
                "category",
                "year_or_era",
                "denomination",
                "program_series",
                "variety",
                "mint",
                "mint_mark",
                "mint_user_confirmed",
                "grading_service",
                "cert_number",
                "excluded_from_commit",
            )
        ):
            existing_snapshot = _read_existing_collection_summary(owner_key)
            reconcile_extracted_item(
                item,
                existing_snapshot,
                open_batch_items=None,
                current_batch_id=batch_id,
            )
    except Exception as exc:
        logger.warning("sd_lot_patch_rescore_skip err=%s", type(exc).__name__)

    item_ref.set(item)
    batch_ref.set(
        {
            "updated_at": firestore.SERVER_TIMESTAMP,
            "updated_at_iso": datetime.now(timezone.utc).isoformat(),
        },
        merge=True,
    )
    return {"item": _serialize_doc(item)}


# ── Endpoint #11: GET /api/v1/sd_batches/{batch_id}/export ────────────────────

@router.get("/{batch_id}/export")
def export_sd_batch(
    batch_id: str,
    format: Literal["json", "csv"] = Query(...),
    user: Dict[str, Any] = Depends(require_registered_user),
) -> Response:
    _ensure_sd_batch_enabled()
    owner_key = canonical_owner_key(user)
    batch_ref, batch_data = _load_batch_or_404(owner_key, batch_id)

    lots = [snap.to_dict() or {} for snap in batch_ref.collection("lots").stream()]
    lots.sort(key=lambda l: int(l.get("sort_order", 0)))
    items = [snap.to_dict() or {} for snap in batch_ref.collection("items").stream()]
    items.sort(
        key=lambda it: (
            int(it["lot_number"]) if str(it.get("lot_number") or "").isdigit() else 999999,
            str(it.get("lot_item_id") or ""),
        )
    )

    if format == "json":
        payload = build_batch_export_json(batch_data, lots, items)
        body = json.dumps(payload, indent=2, ensure_ascii=False)
        return Response(
            content=body,
            media_type="application/json; charset=utf-8",
            headers={
                "Content-Disposition": f'attachment; filename="sd_batch_{batch_id}.json"',
            },
        )

    csv_body = build_batch_export_csv(batch_data, items)
    return Response(
        content=csv_body.encode("utf-8"),
        media_type="text/csv; charset=utf-8",
        headers={
            "Content-Disposition": f'attachment; filename="sd_batch_{batch_id}.csv"',
        },
    )


# ── Endpoint #12: POST /api/v1/sd_batches/{batch_id}/commit ───────────────────

def _validate_and_clean_owner_photos(
    item: Dict[str, Any],
    owner_key: str,
    batch_id: str,
) -> Tuple[List[Dict[str, Any]], str, str]:
    """Re-validate every GCS URI on the item before writing to user collections (zero-trust)."""
    clean_photos: List[Dict[str, Any]] = []
    for raw_p in item.get("owner_photos") or []:
        if not isinstance(raw_p, dict):
            continue
        url = str(raw_p.get("url") or "").strip()
        orig_url = str(raw_p.get("original_url") or url).strip()
        if url:
            validate_batch_gcs_uri(url, owner_key, batch_id)
        if orig_url:
            validate_batch_gcs_uri(orig_url, owner_key, batch_id)
        # Intentionally OMIT storage_path / original_storage_path (protects shared overview blobs)
        clean_photos.append(
            {
                "id": str(raw_p.get("id") or ""),
                "url": url,
                "original_url": orig_url,
                "caption": str(raw_p.get("caption") or ""),
                "uploaded_at": str(raw_p.get("uploaded_at") or datetime.now(timezone.utc).isoformat()),
                "source_filename": str(raw_p.get("source_filename") or ""),
                "lot_number": str(raw_p.get("lot_number") or item.get("lot_number") or ""),
                "photo_role": str(raw_p.get("photo_role") or "other"),
            }
        )

    obv = str(item.get("image_url_obverse") or "").strip()
    rev = str(item.get("image_url_reverse") or "").strip()
    if obv:
        validate_batch_gcs_uri(obv, owner_key, batch_id)
    elif clean_photos:
        obv = clean_photos[0]["url"]

    if rev:
        validate_batch_gcs_uri(rev, owner_key, batch_id)
    elif len(clean_photos) >= 2:
        rev = clean_photos[1]["url"]

    return clean_photos, obv, rev


def _project_commit_payload(
    *,
    item: Dict[str, Any],
    owner_key: str,
    batch_id: str,
    location_label: str,
    apply_session_location_if_blank: bool,
) -> Tuple[str, Dict[str, Any]]:
    """
    Build strictly allowlisted per-collection Firestore doc matching exact 58b75e86 schemas:
    - coins -> CoinModel / firestore.rules:40-70
    - currency -> CurrencyCollectionScreen:217-234
    - world_items -> WorldItem.fromFirestore:317-366 (Timestamp created_at, float ai_confidence, item_type='collectible')
    """
    clean_item = strip_greysheet_keys(item)
    clean_photos, obv_uri, rev_uri = _validate_and_clean_owner_photos(clean_item, owner_key, batch_id)
    cat = (clean_item.get("category") or "other").strip().lower()
    if cat not in VALID_CATEGORIES:
        cat = "other"

    lot_num = str(clean_item.get("lot_number") or "")
    lot_sub = str(clean_item.get("lot_sub_item") or "")
    lot_item_id = str(clean_item.get("lot_item_id") or (f"{lot_num}{lot_sub}" if lot_sub else lot_num))
    src_fns = [str(f) for f in (clean_item.get("source_filenames") or []) if str(f).strip()]
    lot_src_fns = [str(f) for f in (clean_item.get("lot_source_filenames") or src_fns) if str(f).strip()]
    ai_conf = max(0.0, min(1.0, float(clean_item.get("ai_confidence") or 0.75)))
    notes_parts = [
        str(clean_item.get("condition_notes") or "").strip(),
        str(clean_item.get("estimated_collector_notes") or "").strip(),
    ]
    combined_notes = " | ".join(p for p in notes_parts if p)
    storage_loc = location_label.strip() if (apply_session_location_if_blank and location_label.strip()) else ""

    common = {
        "sd_batch_id": batch_id,
        "lot_number": lot_num,
        "lot_sub_item": lot_sub,
        "lot_item_id": lot_item_id,
        "lot_storage_tag": f"Physical Lot #{lot_num}",
        "source_filenames": src_fns,
        "lot_source_filenames": lot_src_fns,
        "source_file": src_fns[0] if src_fns else "",
        "category": cat,
        "needs_physical_verification": [
            str(f) for f in (clean_item.get("needs_physical_verification") or []) if str(f).strip()
        ],
        "ai_confidence": ai_conf,
        "confidence_level": str(clean_item.get("confidence_level") or "Medium"),
        "source": "SD Card Lot Batch",
        "upload_method": "sd_card_lot_batch",
        "owner_photos": clean_photos,
        "created_at": firestore.SERVER_TIMESTAMP,
    }

    if cat == "coin":
        mint_confirmed = bool(clean_item.get("mint_user_confirmed"))
        mint_fac, mint_mark, _ = sanitize_mint_fields(
            category="coin",
            country_origin=clean_item.get("country_origin") or "United States",
            year_or_era=clean_item.get("year_or_era") or "",
            denomination=clean_item.get("denomination") or "",
            program_series=clean_item.get("program_series") or "",
            variety=clean_item.get("variety") or "",
            grading_service=clean_item.get("grading_service") or "",
            raw_mint_mark=clean_item.get("mint_mark") or "",
            raw_mint=clean_item.get("mint") or "",
            mint_mark_visible_in_photo=mint_confirmed or bool(clean_item.get("mint_mark")),
            mint_user_confirmed=mint_confirmed,
        )
        cond, _ = sanitize_condition_grade(
            category="coin",
            grading_service=clean_item.get("grading_service") or "",
            raw_condition=clean_item.get("condition") or "",
        )
        payload = {
            **common,
            "is_demo": False,
            "is_demo_cleared": False,
            "status": "active",
            "transferStatus": "none",
            "Title": str(clean_item.get("title") or ""),
            "Year": str(clean_item.get("year_or_era") or ""),
            "Country": str(clean_item.get("country_origin") or "United States"),
            "Denomination": str(clean_item.get("denomination") or ""),
            "Program/Series": str(clean_item.get("program_series") or ""),
            "Theme/Subject": str(clean_item.get("theme_subject") or ""),
            "Variety": str(clean_item.get("variety") or ""),
            "mint": mint_fac,
            "mint_mark": mint_mark,
            "Mint Mark": mint_mark,
            "Grading Service": str(clean_item.get("grading_service") or ""),
            "Certification Number": str(clean_item.get("cert_number") or ""),
            "cert_number": str(clean_item.get("cert_number") or ""),
            "Condition": cond,
            "Metal Content": str(clean_item.get("material_or_color") or ""),
            "Quantity": 1,
            "Personal Notes I": combined_notes,
            "Personal Notes": combined_notes,
            "Storage Location": storage_loc,
            "image_url_obverse": obv_uri,
            "image_url_reverse": rev_uri,
            "image_url_obverse_gcs": obv_uri,
            "image_url_reverse_gcs": rev_uri,
            "primary_image_url": obv_uri,
            "Added": firestore.SERVER_TIMESTAMP,
            "timestamp": firestore.SERVER_TIMESTAMP,
        }
        return "coins", payload

    if cat == "currency":
        cond, _ = sanitize_condition_grade(
            category="currency",
            grading_service=clean_item.get("grading_service") or "",
            raw_condition=clean_item.get("condition") or "",
        )
        title = str(clean_item.get("title") or "")
        ctype = infer_currency_type(
            title=title,
            program_series=str(clean_item.get("program_series") or ""),
            country=str(clean_item.get("country_origin") or ""),
        )
        payload = {
            **common,
            "item_type": "paper_currency",
            "status": "active",
            "transferStatus": "none",
            "Description": title,
            "currency_type": ctype,
            "Year": str(clean_item.get("year_or_era") or ""),
            "Country": str(clean_item.get("country_origin") or "United States"),
            "Denomination": str(clean_item.get("denomination") or ""),
            "Grading Service": str(clean_item.get("grading_service") or ""),
            "Certification Number": str(clean_item.get("cert_number") or ""),
            "cert_number": str(clean_item.get("cert_number") or ""),
            "Condition": cond,
            "Personal Notes": combined_notes,
            "Storage Location": storage_loc,
            "image_url_obverse": obv_uri,
            "image_url_reverse": rev_uri,
        }
        return "currency", payload

    # stamp, postcard, depression_glass, art, other -> world_items
    title = str(clean_item.get("title") or "")
    payload = {
        **common,
        "item_type": "collectible",
        "status": "active",
        "name": title,
        "Description": title,
        "ai_identification": title,
        "ai_confidence_flagged": ai_conf < 0.75,
        "country": str(clean_item.get("country_origin") or ""),
        "era": str(clean_item.get("year_or_era") or ""),
        "denomination": str(clean_item.get("denomination") or ""),
        "material": str(clean_item.get("material_or_color") or ""),
        "maker_or_artist": str(clean_item.get("maker_or_artist") or ""),
        "condition": str(clean_item.get("condition") or "Ungraded / Raw"),
        "notes": combined_notes,
        "storage_location": storage_loc,
        "image_obverse": obv_uri,
        "image_reverse": rev_uri,
    }
    return "world_items", payload


@router.post("/{batch_id}/commit")
def commit_sd_batch(
    batch_id: str,
    req: CommitBatchRequest,
    user: Dict[str, Any] = Depends(require_registered_user),
) -> Dict[str, Any]:
    _ensure_sd_batch_enabled()
    owner_key = canonical_owner_key(user)
    batch_ref, batch_data = _load_batch_or_404(owner_key, batch_id)
    location_label = str(batch_data.get("location_label") or "")

    all_items = [snap.to_dict() or {} for snap in batch_ref.collection("items").stream()]
    if req.item_ids is not None:
        want_ids = set(req.item_ids)
        candidates = [it for it in all_items if it.get("id") in want_ids and not it.get("excluded_from_commit")]
    else:
        candidates = [it for it in all_items if not it.get("excluded_from_commit")]

    if not candidates:
        raise HTTPException(status_code=400, detail="No eligible items selected to save.")

    # Pre-validate and partition items by action: add_new vs link_existing vs skip_hold
    item_action_overrides = req.item_actions or {}
    prepared: List[Tuple[str, str, Dict[str, Any], bool]] = []
    link_targets: List[Tuple[str, str, str, Dict[str, Any]]] = []
    skipped_hold_count = 0

    for it in candidates:
        it_id = str(it["id"])
        fallback_rec = str(it.get("recommended_action") or "add_new") if req.respect_recommended_actions else "add_new"
        eff_action = str(item_action_overrides.get(it_id) or it.get("commit_action") or fallback_rec).strip()
        if eff_action == "skip_hold":
            skipped_hold_count += 1
            continue
        if eff_action == "link_existing":
            target_id = str(it.get("matched_doc_id") or "").strip()
            target_col = str(it.get("matched_collection") or "").strip()
            if not target_id or target_col not in ("coins", "currency", "world_items"):
                raise HTTPException(
                    status_code=400,
                    detail=f"Item {it.get('lot_item_id') or it_id} missing matched_doc_id for link_existing.",
                )
            clean_photos, _, _ = _validate_and_clean_owner_photos(strip_greysheet_keys(it), owner_key, batch_id)
            link_targets.append((it_id, target_col, target_id, {"item": it, "clean_photos": clean_photos}))
            continue

        target_col, payload = _project_commit_payload(
            item=it,
            owner_key=owner_key,
            batch_id=batch_id,
            location_label=location_label,
            apply_session_location_if_blank=req.apply_session_location_if_blank,
        )
        has_dups = bool(it.get("duplicate_candidates"))
        prepared.append((it_id, target_col, payload, has_dups))

    if not prepared and not link_targets:
        return {
            "committed_count": 0,
            "linked_existing_count": 0,
            "skipped_hold_count": skipped_hold_count,
            "already_committed_count": 0,
            "committed_doc_ids": [],
            "collections_written": {"coins": 0, "currency": 0, "world_items": 0},
            "duplicate_flagged_count": 0,
            "locked_overflow_count": 0,
        }

    user_doc = db.collection("users").document(owner_key)
    committed_doc_ids: List[str] = []
    committed_coin_ids: List[str] = []
    already_committed_count = 0
    duplicate_flagged_count = 0
    linked_existing_count = 0
    collections_written = {"coins": 0, "currency": 0, "world_items": 0}

    # Execute idempotent link_existing merges (no duplicate docs, no free-tier coin overflow)
    for it_id, target_col, target_id, meta in link_targets:
        staged_ref = batch_ref.collection("items").document(it_id)
        staged_snap = staged_ref.get()
        staged_data = staged_snap.to_dict() if getattr(staged_snap, "exists", False) else {}
        if staged_data.get("committed_doc_id"):
            already_committed_count += 1
            continue
        target_ref = user_doc.collection(target_col).document(target_id)
        target_snap = target_ref.get()
        if not getattr(target_snap, "exists", False):
            raise HTTPException(
                status_code=404,
                detail=f"Matched collection item '{target_id}' not found for link_existing.",
            )
        existing_doc = target_snap.to_dict() or {}
        upd = build_link_existing_update(
            existing_doc,
            clean_photos=meta["clean_photos"],
            item=meta["item"],
            batch_id=batch_id,
            location_label=location_label,
            target_collection=target_col,
            apply_session_location_if_blank=req.apply_session_location_if_blank,
        )
        target_ref.set(upd, merge=True)
        staged_ref.set(
            {
                "committed_doc_id": target_id,
                "committed_collection": target_col,
                "committed_action": "link_existing",
                "committed_at": firestore.SERVER_TIMESTAMP,
            },
            merge=True,
        )
        linked_existing_count += 1
        committed_doc_ids.append(target_id)

    # Chunk <=200 items per transaction/batch (<=400 writes, well under Firestore 500-op ceiling)
    for start in range(0, len(prepared), COMMIT_CHUNK_SIZE):
        chunk = prepared[start : start + COMMIT_CHUNK_SIZE]
        txn = db.transaction()

        @firestore.transactional
        def _commit_chunk(transaction):
            chunk_committed: List[Tuple[str, str, bool]] = []
            chunk_already = 0
            # Read all staged items first (Firestore requires reads before writes in a transaction)
            staged_snaps = []
            for item_id, target_col, payload, has_dups in chunk:
                staged_ref = batch_ref.collection("items").document(item_id)
                staged_snaps.append((item_id, target_col, payload, has_dups, staged_ref, staged_ref.get(transaction=transaction)))

            for item_id, target_col, payload, has_dups, staged_ref, snap in staged_snaps:
                data = snap.to_dict() if getattr(snap, "exists", False) else {}
                if data.get("committed_doc_id"):
                    chunk_already += 1
                    continue
                target_ref = user_doc.collection(target_col).document(item_id)
                transaction.set(target_ref, payload)
                transaction.set(
                    staged_ref,
                    {
                        "committed_doc_id": item_id,
                        "committed_collection": target_col,
                        "committed_at": firestore.SERVER_TIMESTAMP,
                    },
                    merge=True,
                )
                chunk_committed.append((item_id, target_col, has_dups))
            return chunk_committed, chunk_already

        c_committed, c_already = _commit_chunk(txn)
        already_committed_count += c_already
        for item_id, target_col, has_dups in c_committed:
            committed_doc_ids.append(item_id)
            collections_written[target_col] += 1
            if target_col == "coins":
                committed_coin_ids.append(item_id)
            if has_dups:
                duplicate_flagged_count += 1

    # Apply FIFO Free-tier overflow lock when >=1 coin committed
    locked_overflow_count = 0
    if committed_coin_ids:
        uid = (user.get("uid") or user.get("user_id") or "").strip() or None
        email = (user.get("email") or "").strip().lower() or None
        firebase_claims = user.get("firebase") or {}
        lock_res = allowance_service.apply_free_overflow_lock(
            db,
            user_key=owner_key,
            uid=uid,
            email=email,
            sign_in_provider=firebase_claims.get("sign_in_provider"),
        )
        locked_set = set(lock_res.get("locked_ids") or [])
        locked_overflow_count = len(locked_set & set(committed_coin_ids))

    # Refresh batch committed count & status
    refreshed_items = [snap.to_dict() or {} for snap in batch_ref.collection("items").stream()]
    total_committed = sum(1 for it in refreshed_items if it.get("committed_doc_id"))
    total_non_excluded = sum(1 for it in refreshed_items if not it.get("excluded_from_commit"))
    new_status = "committed" if (total_non_excluded > 0 and total_committed >= total_non_excluded) else (
        "partially_committed" if total_committed > 0 else batch_data.get("status", "ready_to_commit")
    )
    batch_ref.set(
        {
            "committed_item_count": total_committed,
            "status": new_status,
            "updated_at": firestore.SERVER_TIMESTAMP,
            "updated_at_iso": datetime.now(timezone.utc).isoformat(),
        },
        merge=True,
    )

    return {
        "committed_count": len(committed_doc_ids),
        "linked_existing_count": linked_existing_count,
        "skipped_hold_count": skipped_hold_count,
        "already_committed_count": already_committed_count,
        "committed_doc_ids": committed_doc_ids,
        "collections_written": collections_written,
        "duplicate_flagged_count": duplicate_flagged_count,
        "locked_overflow_count": locked_overflow_count,
    }
