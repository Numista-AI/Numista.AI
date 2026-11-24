"""
routes/auth_measurement_routes.py
Path 4 Meta Ads signup measurement & privacy endpoints (Meta Ads Plan v2.6).

Implements:
- POST /api/auth/complete-registration (authenticated, non-anonymous, server-side GPC override,
  PATH4_DEPLOY_UTC fail-closed legacy backfill, single-use nonce issuance, non-destructive root guard,
  Decision 6 retention timestamps).
- OPTIONS & POST /api/auth/redeem-measurement-nonce (strict CORS for go.numista.ai / numista.ai,
  no PII, single-use atomic nonce consumption, 5-minute TTL, META_PATH4_ENABLED kill-switch,
  Sec-GPC: 1 override).
- Decision 6 retention cleanup & account-deletion helpers.
"""

import hashlib
import os
import re
import secrets
from datetime import datetime, timedelta, timezone
from typing import Any, Dict, Optional

from fastapi import APIRouter, Depends, HTTPException, Request
from fastapi.responses import JSONResponse, Response
from pydantic import BaseModel

from routes.deps import db, firebase_auth, firestore, get_current_user, logger, require_admin_user

router = APIRouter(prefix="/api/auth", tags=["Auth Measurement"])

ALLOWED_REDEEM_ORIGINS = frozenset({
    "https://go.numista.ai",
    "https://numista.ai",
})

NONCE_TTL_SECONDS = 300
MARKER_RETENTION_DAYS = 90
NONCE_CLEANUP_HOURS = 24
HEX_64_RE = re.compile(r"^[a-f0-9]{64}$", re.IGNORECASE)


class CompleteRegistrationRequest(BaseModel):
    consent_given: bool = False
    gpc_active: bool = False
    meta_ad_landing_marker: bool = False


class RedeemNonceRequest(BaseModel):
    nonce: str = ""


def _utc_now() -> datetime:
    return datetime.now(timezone.utc)


def _get_firestore_db():
    return db


def _parse_iso_utc(raw_value: Optional[str]) -> Optional[datetime]:
    if not raw_value or not isinstance(raw_value, str):
        return None
    cleaned = raw_value.strip()
    if not cleaned:
        return None
    if cleaned.endswith("Z"):
        cleaned = cleaned[:-1] + "+00:00"
    try:
        dt = datetime.fromisoformat(cleaned)
    except ValueError:
        return None
    if dt.tzinfo is None:
        return None
    return dt.astimezone(timezone.utc)


def _coerce_utc(val: Any) -> Optional[datetime]:
    if isinstance(val, datetime):
        return val.replace(tzinfo=timezone.utc) if val.tzinfo is None else val.astimezone(timezone.utc)
    if isinstance(val, (int, float)):
        return datetime.fromtimestamp(float(val) / (1000.0 if val > 1e12 else 1.0), tz=timezone.utc)
    if isinstance(val, str):
        return _parse_iso_utc(val)
    return None


def _get_user_creation_utc(uid: str, decoded_token: Dict[str, Any]) -> Optional[datetime]:
    user_record = firebase_auth.get_user(uid)
    creation_ms = getattr(getattr(user_record, "user_metadata", None), "creation_timestamp", None)
    if creation_ms is None:
        return None
    return datetime.fromtimestamp(float(creation_ms) / 1000.0, tz=timezone.utc)


def _run_in_transaction(db_client: Any, fn):
    tx = db_client.transaction()
    # Real google.cloud.firestore Transaction implements _begin; unit mocks run fn directly.
    if hasattr(tx, "_begin") and callable(getattr(firestore, "transactional", None)):
        return firestore.transactional(fn)(tx)
    return fn(tx)


def _fail_closed_complete_registration() -> Dict[str, Any]:
    return {
        "is_new_registration": False,
        "should_measure": False,
        "measurement_nonce": None,
    }


def build_redeem_cors_headers(request: Request) -> Dict[str, str]:
    origin = (request.headers.get("origin") or request.headers.get("Origin") or "").strip()
    if origin not in ALLOWED_REDEEM_ORIGINS:
        return {}
    return {
        "Access-Control-Allow-Origin": origin,
        "Access-Control-Allow-Methods": "POST, OPTIONS",
        "Access-Control-Allow-Headers": "Content-Type, Sec-GPC",
        "Vary": "Origin",
    }


_redeem_cors_headers = build_redeem_cors_headers


@router.post("/complete-registration")
async def complete_registration(
    payload: CompleteRegistrationRequest,
    request: Request,
    current_user: Dict[str, Any] = Depends(get_current_user),
):
    firebase_claims = current_user.get("firebase") or {}
    if firebase_claims.get("sign_in_provider") == "anonymous":
        raise HTTPException(
            status_code=403,
            detail="Anonymous accounts are not eligible for registration measurement.",
        )

    uid = (current_user.get("uid") or current_user.get("user_id") or "").strip()
    email = (current_user.get("email") or "").strip().lower()
    if not uid or not email:
        raise HTTPException(
            status_code=403,
            detail="Authenticated non-anonymous account with verified email required.",
        )
    if uid == "dev_guest_uid" or email == "dev_guest@numista.ai":
        raise HTTPException(
            status_code=403,
            detail="Guest accounts are not eligible for registration measurement.",
        )

    raw_deploy_utc = os.getenv("PATH4_DEPLOY_UTC", "")
    path4_deploy_utc = _parse_iso_utc(raw_deploy_utc)
    if path4_deploy_utc is None:
        logger.critical(
            "PATH4_DEPLOY_UTC is missing or invalid (%r); complete-registration failing closed.",
            raw_deploy_utc,
        )
        return _fail_closed_complete_registration()

    try:
        creation_utc = _get_user_creation_utc(uid, current_user)
    except Exception as exc:
        logger.error("Failed loading Firebase user creation timestamp for %s: %s", uid, exc)
        return _fail_closed_complete_registration()

    if creation_utc is None:
        logger.warning("Missing user creation timestamp for %s; failing closed.", uid)
        return _fail_closed_complete_registration()

    sec_gpc_active = (request.headers.get("Sec-GPC") or request.headers.get("sec-gpc") or "").strip() == "1"
    effective_gpc = bool(payload.gpc_active) or sec_gpc_active
    meta_enabled = os.getenv("META_PATH4_ENABLED", "false").strip().lower() == "true"

    db_client = _get_firestore_db()
    now_utc = _utc_now()
    user_ref = db_client.collection("users").document(email)
    receipt_ref = user_ref.collection("settings").document("registration_receipt")

    def _tx_complete(transaction):
        receipt_snap = receipt_ref.get(transaction=transaction)
        if getattr(receipt_snap, "exists", False):
            # Case A: Existing receipt -> never report twice, commit nothing.
            return _fail_closed_complete_registration()

        # Non-destructive root user guard (never overwrite existing doc or entitlements)
        root_snap = user_ref.get(transaction=transaction)
        if not getattr(root_snap, "exists", False):
            transaction.set(
                user_ref,
                {
                    "uid": uid,
                    "email": email,
                    "created_at": now_utc,
                },
            )

        if creation_utc < path4_deploy_utc:
            # Case B: Legacy pre-deploy account -> silent backfill receipt, never measure.
            transaction.set(
                receipt_ref,
                {
                    "uid": uid,
                    "created_at": now_utc,
                    "legacy_backfill": True,
                    "consent_given": False,
                    "effective_gpc": effective_gpc,
                    "measurement_eligible": False,
                },
            )
            return _fail_closed_complete_registration()

        # Case C: Post-deploy brand-new account.
        consent_given = bool(payload.consent_given)
        measurement_eligible = meta_enabled and consent_given and (not effective_gpc)
        nonce: Optional[str] = None
        nonce_hash: Optional[str] = None

        if measurement_eligible:
            nonce = secrets.token_hex(32)
            nonce_hash = hashlib.sha256(nonce.encode("ascii")).hexdigest()
            nonce_expires_at = now_utc + timedelta(seconds=NONCE_TTL_SECONDS)
            nonce_ref = db_client.collection("measurement_nonces").document(nonce_hash)
            transaction.set(
                nonce_ref,
                {
                    "expires_at": nonce_expires_at,
                    "consumed": False,
                    "created_at": now_utc,
                },
            )

        receipt_doc: Dict[str, Any] = {
            "uid": uid,
            "created_at": now_utc,
            "legacy_backfill": False,
            "consent_given": consent_given,
            "effective_gpc": effective_gpc,
            "measurement_eligible": measurement_eligible,
            # Decision 6: simple yes/no boolean flag only (never raw fbclid or utm string).
            "meta_ad_landing_marker": bool(payload.meta_ad_landing_marker),
            "meta_ad_landing_marker_expires_at": now_utc + timedelta(days=MARKER_RETENTION_DAYS),
        }
        if nonce_hash is not None:
            receipt_doc["nonce_hash"] = nonce_hash

        transaction.set(receipt_ref, receipt_doc)
        return {
            "is_new_registration": True,
            "should_measure": measurement_eligible,
            "measurement_nonce": nonce if measurement_eligible else None,
        }

    return _run_in_transaction(db_client, _tx_complete)


@router.options("/redeem-measurement-nonce")
async def redeem_measurement_nonce_options(request: Request):
    return Response(status_code=204, headers=_redeem_cors_headers(request))


@router.post("/redeem-measurement-nonce")
async def redeem_measurement_nonce(payload: RedeemNonceRequest, request: Request):
    cors_headers = _redeem_cors_headers(request)
    meta_enabled = os.getenv("META_PATH4_ENABLED", "false").strip().lower() == "true"
    sec_gpc_active = (request.headers.get("Sec-GPC") or request.headers.get("sec-gpc") or "").strip() == "1"
    raw_nonce = (payload.nonce or "").strip()

    if (not meta_enabled) or sec_gpc_active or (not HEX_64_RE.fullmatch(raw_nonce)):
        return JSONResponse(status_code=200, content={"allow": False}, headers=cors_headers)

    nonce_hash = hashlib.sha256(raw_nonce.lower().encode("ascii")).hexdigest()
    db_client = _get_firestore_db()
    nonce_ref = db_client.collection("measurement_nonces").document(nonce_hash)
    now_utc = _utc_now()

    def _tx_redeem(transaction):
        snap = nonce_ref.get(transaction=transaction)
        if not getattr(snap, "exists", False):
            return False
        data = snap.to_dict() or {}
        if data.get("consumed") is True:
            return False
        expires_at = _coerce_utc(data.get("expires_at"))
        if expires_at is None or now_utc > expires_at:
            return False
        transaction.update(
            nonce_ref,
            {
                "consumed": True,
                "consumed_at": now_utc,
            },
        )
        return True

    allowed = _run_in_transaction(db_client, _tx_redeem)
    return JSONResponse(status_code=200, content={"allow": bool(allowed)}, headers=cors_headers)


def cleanup_expired_measurement_data(
    db_client: Any = None,
    now_utc: Optional[datetime] = None,
) -> Dict[str, int]:
    """
    Decision 6 scheduled cleanup:
    - Deletes consumed/expired measurement_nonces older than 24h.
    - Clears 90-day expired meta_ad_landing_marker flags while preserving lifetime registration_receipt.
    """
    client = db_client or _get_firestore_db()
    now = now_utc or _utc_now()
    nonce_cutoff = now - timedelta(hours=NONCE_CLEANUP_HOURS)

    nonces_deleted = 0
    for doc in client.collection("measurement_nonces").stream():
        data = doc.to_dict() or {}
        expires_at = _coerce_utc(data.get("expires_at"))
        created_at = _coerce_utc(data.get("created_at"))
        consumed = data.get("consumed") is True
        if (expires_at is not None and now > expires_at and expires_at <= nonce_cutoff) or (
            consumed and created_at is not None and created_at <= nonce_cutoff
        ):
            doc.reference.delete()
            nonces_deleted += 1

    markers_cleared = 0
    receipt_entries: list[tuple[Any, Any]] = []
    used_collection_group = False
    cg_fn = getattr(client, "collection_group", None)
    if callable(cg_fn):
        try:
            cg_query = cg_fn("settings")
            if hasattr(cg_query, "stream"):
                for snap in cg_query.stream():
                    if getattr(snap, "id", None) == "registration_receipt" and hasattr(snap, "reference"):
                        receipt_entries.append((snap.reference, snap))
                used_collection_group = True
        except Exception:
            used_collection_group = False

    if not used_collection_group:
        for user_doc in client.collection("users").stream():
            receipt_ref = user_doc.reference.collection("settings").document("registration_receipt")
            snap = receipt_ref.get()
            if getattr(snap, "exists", False):
                receipt_entries.append((receipt_ref, snap))

    for receipt_ref, snap in receipt_entries:
        if not getattr(snap, "exists", False):
            continue
        data = snap.to_dict() or {}
        marker_exp = _coerce_utc(data.get("meta_ad_landing_marker_expires_at"))
        if "meta_ad_landing_marker" in data and marker_exp is not None and now >= marker_exp:
            updates: Dict[str, Any] = {}
            delete_sentinel = getattr(firestore, "DELETE_FIELD", None)
            if delete_sentinel is not None:
                updates["meta_ad_landing_marker"] = delete_sentinel
                updates["meta_ad_landing_marker_expires_at"] = delete_sentinel
            else:
                updates["meta_ad_landing_marker"] = None
                updates["meta_ad_landing_marker_expires_at"] = None
            receipt_ref.update(updates)
            markers_cleared += 1

    return {"nonces_deleted": nonces_deleted, "markers_cleared": markers_cleared}


@router.post("/cleanup-measurement-data")
async def cleanup_measurement_data_endpoint(
    _admin: Dict[str, Any] = Depends(require_admin_user),
):
    """Decision 6 admin/scheduled cleanup endpoint for expired nonces and 90-day markers."""
    return cleanup_expired_measurement_data()


def delete_user_measurement_records(db_client: Any, email: str) -> Dict[str, int]:
    """Decision 6 account-deletion handler removing receipt, yes/no marker, and linked nonce."""
    clean_email = (email or "").strip().lower()
    if not clean_email:
        return {"receipts_deleted": 0, "nonces_deleted": 0}
    client = db_client or _get_firestore_db()
    receipt_ref = (
        client.collection("users")
        .document(clean_email)
        .collection("settings")
        .document("registration_receipt")
    )
    snap = receipt_ref.get()
    if not getattr(snap, "exists", False):
        return {"receipts_deleted": 0, "nonces_deleted": 0}

    data = snap.to_dict() or {}
    nonce_hash = (data.get("nonce_hash") or "").strip()
    nonces_deleted = 0
    if nonce_hash:
        nonce_ref = client.collection("measurement_nonces").document(nonce_hash)
        if getattr(nonce_ref.get(), "exists", False):
            nonce_ref.delete()
            nonces_deleted = 1
    receipt_ref.delete()
    return {"receipts_deleted": 1, "nonces_deleted": nonces_deleted}
