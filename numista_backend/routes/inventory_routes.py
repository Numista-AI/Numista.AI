"""
routes/inventory_routes.py
--------------------------
Plan B Cyclic Inventory v1.2 — REST API endpoints mounted at /api/v1/inventory.

Routes (§4 API Contract):
- GET    /api/v1/inventory/config
- PUT    /api/v1/inventory/config
- POST   /api/v1/inventory/cycles/generate
- POST   /api/v1/inventory/cycles/{cycle_id}/skip
- POST   /api/v1/inventory/cycles/{cycle_id}/snooze
- POST   /api/v1/inventory/cycles/{cycle_id}/scan-upload
- POST   /api/v1/inventory/cycles/{cycle_id}/scans/{scan_id}/signed-url
- DELETE /api/v1/inventory/cycles/{cycle_id}/scans/{scan_id}
- POST   /api/v1/inventory/reminders/dispatch
- POST   /api/v1/inventory/reminders/test-send
"""

from __future__ import annotations

import hmac
import os
import uuid
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, List, Optional

from fastapi import APIRouter, Depends, File, Form, HTTPException, Request, Response, UploadFile
from pydantic import BaseModel, Field

from routes.deps import (
    check_and_increment_rate_cap,
    db,
    genai_client,
    get_current_user,
    logger,
    require_registered_user,
    storage_client,
    verify_firebase_bearer_token,
)
from routes.morgan_routes import create_proposal
from routes.photo_routes import SIGNED_URL_EXPIRY_MINUTES
from services.coin_image_service import (
    generate_v4_signed_get_url,
    parse_and_validate_storage_url,
)
from services.inventory_service import (
    DEFAULT_HIGH_VALUE_THRESHOLD_USD,
    DEFAULT_SCAN_BUCKET,
    VALID_SCHEDULE_TYPES,
    VALID_SKIP_SCOPES,
    apply_cycle_skip,
    build_checkup_reminder_email,
    call_document_ai_inventory_ocr,
    call_gemini_inventory_reader,
    compute_missing_pages,
    decode_qr_and_orient,
    dispatch_transactional_email,
    get_monthly_scan_page_limit,
    has_cyclic_inventory_access,
    normalize_extracted_rows,
    select_cycle_items,
    validate_scan_file,
)
from tier_gatekeeper import (
    AuthFactsUnavailable,
    get_user_profile,
    get_user_tier,
)
from wishlist_email_service import EmailProviderNotConfiguredError

router = APIRouter(prefix="/api/v1/inventory", tags=["Cyclic Inventory"])


# ── Request Schemas ───────────────────────────────────────────────────────────

class InventoryConfigUpdateRequest(BaseModel):
    enabled: Optional[bool] = None
    schedule_type: Optional[str] = None
    high_value_enabled: Optional[bool] = None
    high_value_threshold_usd: Optional[float] = None
    email_reminders_enabled: Optional[bool] = None


class InventoryCycleGenerateRequest(BaseModel):
    force_new_year: bool = False


class InventorySkipRequest(BaseModel):
    scope: str = Field(..., description="One of: item, group, cycle")
    target_id: Optional[str] = Field(default=None, max_length=200)
    reason: Optional[str] = Field(default=None, max_length=300)


class InventorySnoozeRequest(BaseModel):
    days: int = Field(default=7, ge=1, le=30)


class InventoryReminderTestSendRequest(BaseModel):
    schedule_label: Optional[str] = Field(default=None, max_length=100)


# ── Helpers ───────────────────────────────────────────────────────────────────

def _caller_identity(user: Dict[str, Any]) -> tuple[str, str]:
    email = (user.get("email") or "").strip().lower()
    uid = (user.get("uid") or user.get("user_id") or "").strip()
    if not email and not uid:
        raise HTTPException(status_code=401, detail="Invalid user identity in token")
    return email or uid, uid or email


def _load_caller_profile(user: Dict[str, Any]) -> Dict[str, Any]:
    """Loads merged user profile with server-derived Firebase Auth beta facts (D1)."""
    caller_email, caller_uid = _caller_identity(user)
    sign_in_provider = (user.get("firebase") or {}).get("sign_in_provider")
    auth_uid = caller_uid if caller_uid and "@" not in caller_uid else None

    profile: Dict[str, Any] = {}
    for ident in [x for x in (caller_uid, caller_email) if x]:
        try:
            snap = db.collection("users").document(ident).get()
            if getattr(snap, "exists", False):
                data = snap.to_dict() or {}
                profile.update(data)
        except Exception:
            pass

    # Merge server-derived Auth facts via get_user_profile when uid is available
    try:
        auth_profile = get_user_profile(
            caller_uid or caller_email,
            uid_for_auth=auth_uid,
            sign_in_provider=sign_in_provider,
        )
        for k, v in auth_profile.items():
            if k.startswith("_auth_") or k not in profile:
                profile[k] = v
    except AuthFactsUnavailable:
        # Fail closed on Auth lookup failure only if profile has no explicit comp/paid/beta flags
        if not has_cyclic_inventory_access(profile):
            raise HTTPException(
                status_code=503,
                detail="Account eligibility check is temporarily unavailable. Please try again.",
            )
    return profile


def _require_inventory_entitlement(user: Dict[str, Any]) -> Dict[str, Any]:
    """Enforces Standing Rule D1 (bigger-wins helpers, never stripe_tier alone)."""
    if user.get("admin") is True:
        return {"stripe_tier": "family_estate", "is_lifetime_family_estate": True}
    profile = _load_caller_profile(user)
    if not has_cyclic_inventory_access(profile):
        raise HTTPException(
            status_code=403,
            detail=(
                "Collection Checkup schedules, printable QR sheets, and scan-back "
                "require a Pro ($4.99/mo), Estate ($29/yr), or Founding Beta Lifetime plan."
            ),
        )
    return profile


def _default_config(now_utc: datetime) -> Dict[str, Any]:
    return {
        "enabled": False,
        "schedule_type": "quarterly_25",
        "high_value_enabled": True,
        "high_value_threshold_usd": DEFAULT_HIGH_VALUE_THRESHOLD_USD,
        "email_reminders_enabled": False,
        "cycle_year_start": now_utc.isoformat(),
        "counted_item_ids": [],
        "skipped_item_ids": [],
        "skip_counts": {},
        "high_value_counted_this_period": [],
        "next_due_at": None,
        "snoozed_until": None,
        "updated_at": now_utc.isoformat(),
    }


def _config_ref(caller_email: str):
    return (
        db.collection("users")
        .document(caller_email)
        .collection("inventory_settings")
        .document("config")
    )


def _cycles_col(caller_email: str):
    return db.collection("users").document(caller_email).collection("inventory_cycles")


def _load_config(caller_email: str) -> Dict[str, Any]:
    now_utc = datetime.now(timezone.utc)
    cfg = _default_config(now_utc)
    try:
        snap = _config_ref(caller_email).get()
        if getattr(snap, "exists", False):
            data = snap.to_dict() or {}
            cfg.update(data)
    except Exception as exc:
        logger.warning("Failed reading inventory config: %s", type(exc).__name__)
    return cfg


def _load_owned_cycle(caller_email: str, cycle_id: str) -> tuple[Any, Dict[str, Any]]:
    """Explicit owner check on cycle_id under users/{caller_email}/inventory_cycles/{cycle_id}.

    Rejects missing or cross-user cycles BEFORE any GCS write, signed URL mint, or OCR call.
    """
    clean_cid = (cycle_id or "").strip()
    if not clean_cid or "/" in clean_cid or ".." in clean_cid:
        raise HTTPException(status_code=400, detail="Invalid cycle_id")

    cycle_ref = _cycles_col(caller_email).document(clean_cid)
    snap = cycle_ref.get()
    if not getattr(snap, "exists", False):
        raise HTTPException(status_code=404, detail="Checkup cycle not found for this account.")

    data = snap.to_dict() or {}
    owner_email = (data.get("owner_email") or "").strip().lower()
    if owner_email and owner_email != caller_email:
        raise HTTPException(status_code=403, detail="Forbidden: Checkup cycle belongs to another account.")
    return cycle_ref, data


def _compute_next_due_at(schedule_type: str, now_utc: datetime) -> str:
    days = 30 if schedule_type in ("monthly_10", "both_hv_monthly_rest_quarterly") else 90
    return (now_utc + timedelta(days=days)).isoformat()


def _check_and_increment_monthly_scan_cap(
    caller_uid: str,
    monthly_limit: int,
    *,
    is_admin: bool = False,
) -> int:
    """Enforces Q5 monthly scan-back page cap (30 Pro, 100 Estate/Founding Beta)."""
    if is_admin:
        return 0
    month_key = datetime.now(timezone.utc).strftime("%Y-%m")
    doc_ref = (
        db.collection("_rate_limits")
        .document(caller_uid)
        .collection("inventory_scan_pages")
        .document(month_key)
    )
    try:
        snap = doc_ref.get()
        current = int((snap.to_dict() or {}).get("count", 0) or 0) if getattr(snap, "exists", False) else 0
        if current + 1 > monthly_limit:
            raise HTTPException(
                status_code=429,
                detail=f"Monthly scan-back limit reached ({monthly_limit} pages/month).",
            )
        doc_ref.set({"count": current + 1, "updated_at": datetime.now(timezone.utc).isoformat()}, merge=True)
        return current + 1
    except HTTPException:
        raise
    except Exception as exc:
        logger.warning("Monthly scan cap check failed: %s", type(exc).__name__)
        raise HTTPException(status_code=429, detail="Monthly scan limit check failed.")


def require_inventory_scheduler_or_admin(
    request: Request,
    user: Dict[str, Any] = Depends(get_current_user),
) -> Dict[str, Any]:
    """Allows only Admin SA or Cloud Scheduler OIDC SA (verified via Bearer token)."""
    if user.get("admin") is True:
        return user
    expected_sa = os.environ.get("CLOUD_SCHEDULER_SA_EMAIL", "").strip().lower()
    token_email = (user.get("email") or "").strip().lower()
    if expected_sa and token_email and token_email == expected_sa:
        return user
    expected_secret = os.environ.get("INVENTORY_SCHEDULER_SECRET", "").strip()
    header_secret = (request.headers.get("X-CloudScheduler-Secret") or "").strip()
    if expected_secret and header_secret and hmac.compare_digest(header_secret, expected_secret):
        return {"role": "scheduler", **user}
    raise HTTPException(status_code=403, detail="Admin or Cloud Scheduler authorization required.")


# ── Routes ────────────────────────────────────────────────────────────────────

@router.get("/config")
def get_inventory_config(
    user: Dict[str, Any] = Depends(require_registered_user),
) -> Dict[str, Any]:
    """Returns the user's Cyclic Inventory configuration, entitlement, and overdue skip count."""
    caller_email, _ = _caller_identity(user)
    profile = _load_caller_profile(user)
    entitled = True if user.get("admin") is True else has_cyclic_inventory_access(profile)
    monthly_limit = 100 if user.get("admin") is True else get_monthly_scan_page_limit(profile)
    cfg = _load_config(caller_email)
    skipped_ids = list(cfg.get("skipped_item_ids") or [])
    return {
        "status": "ok",
        "config": cfg,
        "entitled": entitled,
        "tier": "family_estate" if user.get("admin") is True else get_user_tier(profile),
        "monthly_scan_page_limit": monthly_limit,
        "skipped_overdue_count": len(skipped_ids),
    }


@router.put("/config")
def update_inventory_config(
    req: InventoryConfigUpdateRequest,
    user: Dict[str, Any] = Depends(require_registered_user),
) -> Dict[str, Any]:
    """Updates Cyclic Inventory schedule/threshold/reminder preferences (tier-gated via D1)."""
    caller_email, _ = _caller_identity(user)
    profile = _require_inventory_entitlement(user)

    if req.schedule_type is not None and req.schedule_type not in VALID_SCHEDULE_TYPES:
        raise HTTPException(
            status_code=400,
            detail=f"Invalid schedule_type. Must be one of: {', '.join(sorted(VALID_SCHEDULE_TYPES))}.",
        )
    if req.high_value_threshold_usd is not None and req.high_value_threshold_usd < 0:
        raise HTTPException(
            status_code=400,
            detail="high_value_threshold_usd must be non-negative.",
        )

    now_utc = datetime.now(timezone.utc)
    cfg = _load_config(caller_email)

    if req.enabled is not None:
        cfg["enabled"] = bool(req.enabled)
    if req.schedule_type is not None:
        cfg["schedule_type"] = req.schedule_type
    if req.high_value_enabled is not None:
        cfg["high_value_enabled"] = bool(req.high_value_enabled)
    if req.high_value_threshold_usd is not None:
        cfg["high_value_threshold_usd"] = float(req.high_value_threshold_usd)
    if req.email_reminders_enabled is not None:
        cfg["email_reminders_enabled"] = bool(req.email_reminders_enabled)

    if cfg.get("enabled") and not cfg.get("next_due_at"):
        cfg["next_due_at"] = _compute_next_due_at(cfg["schedule_type"], now_utc)
    cfg["updated_at"] = now_utc.isoformat()

    _config_ref(caller_email).set(cfg, merge=True)
    return {
        "status": "ok",
        "config": cfg,
        "entitled": True,
        "monthly_scan_page_limit": get_monthly_scan_page_limit(profile),
        "skipped_overdue_count": len(cfg.get("skipped_item_ids") or []),
    }


@router.post("/cycles/generate")
def generate_inventory_cycle(
    response: Response,
    req: Optional[InventoryCycleGenerateRequest] = None,
    user: Dict[str, Any] = Depends(require_registered_user),
) -> Dict[str, Any]:
    """Generates a logically grouped checkup cycle (201 Created) or returns open cycle (200 OK)."""
    caller_email, _ = _caller_identity(user)
    _require_inventory_entitlement(user)

    # Idempotency: return existing open/in_progress cycle with 200 OK
    try:
        existing_docs = list(_cycles_col(caller_email).stream())
    except Exception:
        existing_docs = []

    for doc in existing_docs:
        data = doc.to_dict() or {}
        if data.get("status") in ("open", "in_progress"):
            response.status_code = 200
            return {"status": "existing", "cycle": data}

    cfg = _load_config(caller_email)
    now_utc = datetime.now(timezone.utc)
    if req and req.force_new_year:
        cfg["counted_item_ids"] = []
        cfg["high_value_counted_this_period"] = []
        cfg["cycle_year_start"] = now_utc.isoformat()

    # Load user's non-demo coins
    coins: List[Dict[str, Any]] = []
    try:
        coin_docs = db.collection("users").document(caller_email).collection("coins").stream()
        for cdoc in coin_docs:
            cdata = cdoc.to_dict() or {}
            cdata["id"] = cdoc.id
            coins.append(cdata)
    except Exception as exc:
        logger.warning("Failed reading coins for cycle generation: %s", type(exc).__name__)
        raise HTTPException(status_code=500, detail="Could not load collection coins.")

    cycle = select_cycle_items(coins, cfg, now_utc=now_utc)
    cycle["owner_email"] = caller_email
    _cycles_col(caller_email).document(cycle["cycle_id"]).set(cycle)

    cfg["next_due_at"] = _compute_next_due_at(cfg.get("schedule_type", "quarterly_25"), now_utc)
    cfg["updated_at"] = now_utc.isoformat()
    _config_ref(caller_email).set(cfg, merge=True)

    response.status_code = 201
    return {
        "status": "created",
        "cycle": cycle,
        "skipped_overdue_count": len(cfg.get("skipped_item_ids") or []),
    }


@router.post("/cycles/{cycle_id}/skip")
def skip_inventory_cycle(
    cycle_id: str,
    req: InventorySkipRequest,
    user: Dict[str, Any] = Depends(require_registered_user),
) -> Dict[str, Any]:
    """Skips a single item, whole group/location, or whole cycle; carries items over first."""
    caller_email, _ = _caller_identity(user)
    _require_inventory_entitlement(user)

    if req.scope not in VALID_SKIP_SCOPES:
        raise HTTPException(status_code=400, detail="Invalid skip scope. Use: item, group, or cycle.")

    cycle_ref, cycle_data = _load_owned_cycle(caller_email, cycle_id)
    cfg = _load_config(caller_email)

    updated_cycle, updated_cfg, skipped_now = apply_cycle_skip(
        cycle_data,
        cfg,
        scope=req.scope,
        target_id=req.target_id,
        reason=req.reason,
    )
    now_iso = datetime.now(timezone.utc).isoformat()
    updated_cycle["updated_at"] = now_iso
    updated_cfg["updated_at"] = now_iso

    cycle_ref.set(updated_cycle, merge=True)
    _config_ref(caller_email).set(updated_cfg, merge=True)

    return {
        "status": "ok",
        "cycle_id": cycle_id,
        "scope": req.scope,
        "skipped_coin_ids": skipped_now,
        "skipped_overdue_count": len(updated_cfg.get("skipped_item_ids") or []),
        "cycle": updated_cycle,
    }


@router.post("/cycles/{cycle_id}/snooze")
def snooze_inventory_cycle(
    cycle_id: str,
    req: Optional[InventorySnoozeRequest] = None,
    user: Dict[str, Any] = Depends(require_registered_user),
) -> Dict[str, Any]:
    """Snoozes checkup reminders for N days (default 7) without blocking the app."""
    caller_email, _ = _caller_identity(user)
    _require_inventory_entitlement(user)
    _load_owned_cycle(caller_email, cycle_id)

    days = req.days if req is not None else 7
    now_utc = datetime.now(timezone.utc)
    snoozed_until = (now_utc + timedelta(days=days)).isoformat()

    _config_ref(caller_email).set(
        {"snoozed_until": snoozed_until, "updated_at": now_utc.isoformat()},
        merge=True,
    )
    return {
        "status": "ok",
        "cycle_id": cycle_id,
        "snoozed_until": snoozed_until,
    }


@router.post("/cycles/{cycle_id}/scan-upload")
async def upload_inventory_scan(
    cycle_id: str,
    file: UploadFile = File(...),
    page_number_hint: Optional[int] = Form(default=None),
    user: Dict[str, Any] = Depends(require_registered_user),
) -> Dict[str, Any]:
    """Owner-checked private GCS scan archive + QR/Document AI/Gemini read -> Morgan proposals.

    STRICT INVARIANTS (§2.5, §2.6, §2.8, N1):
    1. Explicit owner check on cycle_id BEFORE any GCS write or OCR call.
    2. Private GCS object at users/{uid}/inventory_scans/{cycle_id}/page_{n}_{uuid}.{ext}
       with NO public ACL.
    3. Minimal payload (page bytes + minimal layout hints only; zero PII; N1 non-training flags).
    4. ZERO writes to users/{email}/coins/* — ALL reads including high-confidence (>= 0.85)
       become Morgan proposals requiring explicit user Accept (or Edit & Accept).
    """
    caller_email, caller_uid = _caller_identity(user)
    profile = _require_inventory_entitlement(user)

    # 1. Explicit owner check on cycle_id BEFORE any GCS write or OCR call (§2.8.4)
    cycle_ref, cycle_data = _load_owned_cycle(caller_email, cycle_id)

    # 2. Validate file bytes & size (400 bad file, 413 > 15 MB)
    file_bytes = await file.read()
    mime_type, ext = validate_scan_file(file_bytes, file.filename, file.content_type)

    # 3. Enforce Q5 monthly scan-back page cap
    monthly_limit = get_monthly_scan_page_limit(profile)
    _check_and_increment_monthly_scan_cap(
        caller_uid,
        monthly_limit,
        is_admin=(user.get("admin") is True),
    )

    # 4. QR decode & auto-orientation (0/90/180/270°)
    oriented_bytes, parsed_qr, rotation_applied = decode_qr_and_orient(file_bytes, mime_type)

    qr_matched = False
    resolved_page_number = page_number_hint or 1
    pages = list(cycle_data.get("pages") or [])
    if parsed_qr is not None:
        qr_cid = str(parsed_qr.get("cid") or "")
        qr_page = int(parsed_qr.get("p") or 1)
        if qr_cid == cycle_id:
            qr_matched = True
            resolved_page_number = qr_page

    # Resolve expected coin_ids for this page
    page_coin_ids: List[str] = []
    for p in pages:
        if int(p.get("page_number", 0)) == int(resolved_page_number):
            page_coin_ids = [str(cid) for cid in (p.get("coin_ids") or [])]
            break
    if not page_coin_ids and parsed_qr and parsed_qr.get("rows"):
        page_coin_ids = [str(cid) for cid in parsed_qr["rows"]]
    if not page_coin_ids:
        page_coin_ids = [str(it.get("coin_id")) for it in (cycle_data.get("items") or []) if it.get("coin_id")]

    # 5. Store private GCS object (owner-scoped path, NO public ACL)
    scan_id = f"scan_{uuid.uuid4().hex[:12]}"
    blob_name = f"users/{caller_uid}/inventory_scans/{cycle_id}/page_{resolved_page_number}_{scan_id}.{ext}"
    gcs_path = f"gs://{DEFAULT_SCAN_BUCKET}/{blob_name}"

    try:
        bucket = storage_client.bucket(DEFAULT_SCAN_BUCKET)
        blob = bucket.blob(blob_name)
        blob.upload_from_string(oriented_bytes, content_type=mime_type)
    except Exception as exc:
        logger.warning("Private GCS upload failed for inventory scan: %s", type(exc).__name__)
        raise HTTPException(status_code=502, detail="Could not archive scan image privately.")

    # 6. Run Hybrid OCR: Document AI Enterprise OCR + Vertex Gemini Flash (N1 no-train, zero PII)
    row_tokens = [f"row_{i + 1}" for i in range(len(page_coin_ids))]
    ocr_text = call_document_ai_inventory_ocr(oriented_bytes, mime_type)
    raw_ai_rows = call_gemini_inventory_reader(
        oriented_bytes,
        mime_type,
        page_number=int(resolved_page_number),
        row_tokens=row_tokens,
        ocr_text_hint=ocr_text,
        genai_client=genai_client,
    )
    extracted_values = normalize_extracted_rows(raw_ai_rows, page_coin_ids)

    # 7. Create Morgan proposals for ALL reads (including high-confidence >= 0.85; ZERO coin writes!)
    morgan_proposal_ids: List[str] = []
    items_by_id = {
        str(it.get("coin_id")): it
        for it in (cycle_data.get("items") or [])
        if it.get("coin_id")
    }

    for row in extracted_values:
        coin_id = row["coin_id"]
        item_meta = items_by_id.get(coin_id, {})
        changes: Dict[str, Any] = {}
        action_type = row["proposed_action_type"]

        if row["handwritten_note"]:
            changes["Personal Notes I"] = row["handwritten_note"]
        if row["condition_changed"]:
            changes["photo_retake_requested"] = True
        if row["status"] == "moved" and row["handwritten_note"]:
            changes["Storage Location"] = row["handwritten_note"]

        # High-confidence AND flagged reads BOTH become Morgan proposals (never auto-applied!)
        proposal_action = "edit_coin" if changes else "inventory_verify"
        coin_snapshot = {
            "coin_id": coin_id,
            "title_snapshot": item_meta.get("title_snapshot", ""),
            "before": {
                "Storage Location": item_meta.get("storage_location", ""),
                "Condition": item_meta.get("condition", ""),
            },
            "changes": changes,
            "inventory_context": {
                "cycle_id": cycle_id,
                "scan_id": scan_id,
                "page_number": int(resolved_page_number),
                "status_read": row["status"],
                "condition_changed": row["condition_changed"],
                "handwritten_note": row["handwritten_note"],
                "confidence": row["confidence"],
                "confidence_label": row["confidence_label"],
                "needs_confirmation": row["needs_confirmation"],
                "proposed_action_type": action_type,
            },
        }
        prop = create_proposal(
            user_email=caller_email,
            caller_uid=caller_uid,
            action=proposal_action,
            coin_snapshot=coin_snapshot,
            target_coin_id=coin_id,
            expires_in_minutes=60,
        )
        row["proposal_id"] = prop["proposal_id"]
        morgan_proposal_ids.append(prop["proposal_id"])

    # 8. Attach private scan entry to cycle and compute missing_pages
    now_iso = datetime.now(timezone.utc).isoformat()
    attached_scans = list(cycle_data.get("attached_scans") or [])
    scan_entry = {
        "scan_id": scan_id,
        "page_number": int(resolved_page_number),
        "gcs_path": gcs_path,
        "uploaded_at": now_iso,
        "ocr_status": "completed",
        "qr_matched": qr_matched,
    }
    attached_scans.append(scan_entry)

    uploaded_pages = [
        int(s.get("page_number"))
        for s in attached_scans
        if s.get("page_number") is not None
    ]
    missing_pages = compute_missing_pages(cycle_data, uploaded_pages)

    cycle_ref.set(
        {
            "attached_scans": attached_scans,
            "status": "in_progress" if cycle_data.get("status") == "open" else cycle_data.get("status", "in_progress"),
            "updated_at": now_iso,
        },
        merge=True,
    )

    return {
        "status": "ok",
        "cycle_id": cycle_id,
        "scan_id": scan_id,
        "page_number": int(resolved_page_number),
        "qr_matched": qr_matched,
        "rotation_applied": rotation_applied,
        "missing_pages": missing_pages,
        "extracted_values": extracted_values,
        "morgan_proposal_ids": morgan_proposal_ids,
        "zero_coin_mutations": True,
    }


@router.post("/cycles/{cycle_id}/scans/{scan_id}/signed-url")
def create_inventory_scan_signed_url(
    cycle_id: str,
    scan_id: str,
    user: Dict[str, Any] = Depends(require_registered_user),
) -> Dict[str, Any]:
    """Mints a 15-minute owner-only V4 Signed GET URL reusing photo_routes.py:30-60 pattern."""
    caller_email, caller_uid = _caller_identity(user)
    _, cycle_data = _load_owned_cycle(caller_email, cycle_id)

    attached_scans = list(cycle_data.get("attached_scans") or [])
    target_scan = next((s for s in attached_scans if str(s.get("scan_id")) == scan_id), None)
    if target_scan is None:
        raise HTTPException(status_code=404, detail="Attached scan not found.")

    gcs_path = str(target_scan.get("gcs_path") or "").strip()
    if not gcs_path:
        raise HTTPException(status_code=404, detail="Scan object path missing.")

    allowed_owners = {x for x in (caller_email, caller_uid) if x}
    bucket_name, blob_name = parse_and_validate_storage_url(gcs_path, allowed_owners)
    signed_url = generate_v4_signed_get_url(
        storage_client,
        bucket_name,
        blob_name,
        expiry_minutes=SIGNED_URL_EXPIRY_MINUTES,
    )
    return {
        "status": "ok",
        "scan_id": scan_id,
        "signed_url": signed_url,
        "expires_in_seconds": SIGNED_URL_EXPIRY_MINUTES * 60,
    }


@router.delete("/cycles/{cycle_id}/scans/{scan_id}")
def delete_inventory_scan(
    cycle_id: str,
    scan_id: str,
    user: Dict[str, Any] = Depends(require_registered_user),
) -> Dict[str, Any]:
    """Deletes private GCS scan object & removes attached_scans entry while keeping change_log."""
    caller_email, caller_uid = _caller_identity(user)
    cycle_ref, cycle_data = _load_owned_cycle(caller_email, cycle_id)

    attached_scans = list(cycle_data.get("attached_scans") or [])
    target_scan = next((s for s in attached_scans if str(s.get("scan_id")) == scan_id), None)
    if target_scan is None:
        raise HTTPException(status_code=404, detail="Attached scan not found.")

    gcs_path = str(target_scan.get("gcs_path") or "").strip()
    allowed_owners = {x for x in (caller_email, caller_uid) if x}
    bucket_name, blob_name = parse_and_validate_storage_url(gcs_path, allowed_owners)

    try:
        bucket = storage_client.bucket(bucket_name)
        blob = bucket.blob(blob_name)
        blob.delete()
    except Exception as exc:
        # Ignore NotFound on already-deleted object; fail closed on other errors
        if "NotFound" not in type(exc).__name__ and "404" not in str(exc):
            logger.warning("Failed deleting scan GCS object: %s", type(exc).__name__)
            raise HTTPException(status_code=502, detail="Could not delete scan file from storage.")

    remaining = [s for s in attached_scans if str(s.get("scan_id")) != scan_id]
    cycle_ref.set(
        {
            "attached_scans": remaining,
            "updated_at": datetime.now(timezone.utc).isoformat(),
        },
        merge=True,
    )
    # Note: users/{caller_email}/inventory_cycles/{cycle_id}/change_log is intentionally preserved!
    return {
        "status": "deleted",
        "cycle_id": cycle_id,
        "scan_id": scan_id,
        "change_log_preserved": True,
    }


@router.post("/reminders/dispatch")
async def dispatch_inventory_reminders(
    _caller: Dict[str, Any] = Depends(require_inventory_scheduler_or_admin),
) -> Dict[str, Any]:
    """Cloud Scheduler OIDC / Admin SA only: sends due opt-in checkup reminder emails."""
    now_utc = datetime.now(timezone.utc)
    checked = 0
    sent = 0
    skipped = 0

    try:
        docs = (
            db.collection_group("inventory_settings")
            .where("enabled", "==", True)
            .where("email_reminders_enabled", "==", True)
            .stream()
        )
    except Exception as exc:
        logger.warning("Failed querying due inventory reminders: %s", type(exc).__name__)
        raise HTTPException(status_code=500, detail="Could not query due reminders.")

    for doc in docs:
        checked += 1
        data = doc.to_dict() or {}
        next_due_raw = data.get("next_due_at")
        snoozed_raw = data.get("snoozed_until")

        # Parse owner email from parent path users/{email}/inventory_settings/config
        parent_user_ref = getattr(getattr(doc.reference, "parent", None), "parent", None)
        owner_email = getattr(parent_user_ref, "id", "") or ""
        if not owner_email or "@" not in owner_email:
            skipped += 1
            continue

        if snoozed_raw:
            try:
                snoozed_dt = datetime.fromisoformat(str(snoozed_raw).replace("Z", "+00:00"))
                if snoozed_dt > now_utc:
                    skipped += 1
                    continue
            except Exception:
                pass

        if next_due_raw:
            try:
                due_dt = datetime.fromisoformat(str(next_due_raw).replace("Z", "+00:00"))
                if due_dt > now_utc:
                    skipped += 1
                    continue
            except Exception:
                pass

        sched = data.get("schedule_type", "quarterly_25")
        label = "Monthly Check" if sched == "monthly_10" else "Quarterly Check"
        subject, html_body, text_body = build_checkup_reminder_email(
            schedule_label=label,
            item_count=max(1, len(data.get("skipped_item_ids") or [])),
            group_summary="your scheduled checkup group",
        )
        try:
            res = await dispatch_transactional_email(
                recipient_email=owner_email,
                subject=subject,
                html_body=html_body,
                text_body=text_body,
            )
            sent += 1
            db.collection("users").document(owner_email).collection("inventory_reminder_logs").document().set(
                {
                    "sent_at": now_utc.isoformat(),
                    "cycle_period": now_utc.strftime("%Y-%m"),
                    "provider": res.get("provider"),
                    "message_id": res.get("message_id"),
                    "status": "sent",
                }
            )
        except EmailProviderNotConfiguredError:
            raise HTTPException(
                status_code=503,
                detail="Email delivery provider is not configured.",
            )
        except Exception:
            skipped += 1

    return {"status": "ok", "checked": checked, "sent": sent, "skipped": skipped}


@router.post("/reminders/test-send")
async def send_test_inventory_reminder(
    req: Optional[InventoryReminderTestSendRequest] = None,
    user: Dict[str, Any] = Depends(require_registered_user),
) -> Dict[str, Any]:
    """Sends a test checkup reminder email to the caller (3/day cap, fail-closed 503)."""
    caller_email, caller_uid = _caller_identity(user)
    if "@" not in caller_email:
        raise HTTPException(status_code=400, detail="A verified email address is required for email reminders.")
    _require_inventory_entitlement(user)

    check_and_increment_rate_cap(
        caller_uid,
        "inventory_reminder_test_send",
        daily_limit=3,
        is_admin=(user.get("admin") is True),
        detail_message="Daily test reminder limit reached (3/day).",
    )

    label = (req.schedule_label if req and req.schedule_label else "Collection Checkup")
    subject, html_body, text_body = build_checkup_reminder_email(
        schedule_label=label,
        item_count=5,
        group_summary="sample test reminder",
    )
    try:
        res = await dispatch_transactional_email(
            recipient_email=caller_email,
            subject=f"[Test] {subject}",
            html_body=html_body,
            text_body=text_body,
        )
    except EmailProviderNotConfiguredError:
        raise HTTPException(
            status_code=503,
            detail="Email delivery provider is not configured on this server.",
        )

    now_iso = datetime.now(timezone.utc).isoformat()
    try:
        db.collection("users").document(caller_email).collection("inventory_reminder_logs").document().set(
            {
                "sent_at": now_iso,
                "cycle_period": "test",
                "provider": res.get("provider"),
                "message_id": res.get("message_id"),
                "status": "sent",
            }
        )
    except Exception:
        pass

    return {
        "status": "sent",
        "provider": res.get("provider"),
        "message_id": res.get("message_id"),
    }
