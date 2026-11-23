"""
routes/admin_beta_routes.py
---------------------------
Admin-only endpoint for managing Founding Beta (`beta_tester`) status via Firebase Admin SDK.

  POST /api/admin/beta-tester
"""

import logging
from datetime import datetime, timezone
from typing import Any, Dict

from fastapi import APIRouter, Depends, HTTPException
from firebase_admin import auth as firebase_auth
from pydantic import BaseModel, Field

from routes.deps import db, require_admin_user

logger = logging.getLogger("numista_backend.admin_beta_routes")

router = APIRouter(prefix="/api/admin", tags=["Admin Beta Management"])


class AdminBetaTesterRequest(BaseModel):
    email: str = Field(..., min_length=3, max_length=320)
    enabled: bool


@router.post("/beta-tester")
async def set_admin_beta_tester(
    body: AdminBetaTesterRequest,
    _user: Dict[str, Any] = Depends(require_admin_user),
) -> Dict[str, Any]:
    """
    Sets `beta_tester: enabled` via Admin SDK on `users/{uid}` (and `users/{email}` if it exists).
    Requires Firebase custom claim `admin: True` (`require_admin_user`).
    """
    target_email = body.email.strip().lower()
    if "@" not in target_email:
        raise HTTPException(status_code=400, detail="Valid email address is required")

    try:
        user_record = firebase_auth.get_user_by_email(target_email)
        target_uid = user_record.uid
    except Exception as exc:
        logger.warning(f"[Admin Beta Tester] User lookup failed for {target_email}: {exc}")
        raise HTTPException(status_code=404, detail=f"No Firebase user found for {target_email}")

    payload = {
        "beta_tester": bool(body.enabled),
        "updated_at": datetime.now(timezone.utc).isoformat(),
    }
    db.collection("users").document(target_uid).set(payload, merge=True)

    email_doc_ref = db.collection("users").document(target_email)
    email_doc = email_doc_ref.get()
    updated_email_doc = False
    if email_doc.exists:
        email_doc_ref.set(payload, merge=True)
        updated_email_doc = True

    logger.info(
        f"[Admin Beta Tester] Admin {_user.get('email')} set beta_tester={body.enabled} "
        f"for uid={target_uid} email={target_email} (email_doc_updated={updated_email_doc})"
    )
    return {
        "status": "ok",
        "uid": target_uid,
        "email": target_email,
        "beta_tester": bool(body.enabled),
        "updated_email_doc": updated_email_doc,
    }
