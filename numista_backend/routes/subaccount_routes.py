"""
Numista.AI Family Sub-Account API Routes
Handles parent-managed sub-accounts, profile switching, and access permissions.
Tier limits: Pro = 5 sub-accounts max, Estate/Sovereign/Power User = Unlimited.
Persists data to Firestore: /users/{parent_email}/subaccounts/{child_id}
"""

from fastapi import APIRouter, HTTPException, Depends, Request
from pydantic import BaseModel, Field
from typing import List, Optional, Dict, Any
import time
import logging
from google.cloud import firestore
from firebase_admin import auth as firebase_auth
from routes.deps import get_current_user
from tier_gatekeeper import (
    AuthFactsUnavailable,
    get_user_profile,
    get_user_tier,
    is_lifetime_beta_entitled,
)

logger = logging.getLogger(__name__)

router = APIRouter(prefix="/api/v1/family", tags=["family_subaccounts"])

# Lazy-initialized Firestore client
_db = None

def get_db():
    global _db
    if _db is None:
        _db = firestore.Client(project="studio-9101802118-8c9a8")
    return _db

class SubAccountCreateRequest(BaseModel):
    parent_email: str
    child_alias: str
    relationship: str  # e.g., "Daughter", "Son", "Heir", "Trustee"
    permission_level: str = Field(default="VIEW_ONLY", description="VIEW_ONLY, CONTRIBUTOR, FULL_ACCESS")
    bequest_percentage: float = Field(default=0.0, ge=0.0, le=100.0)

class SubAccountResponse(BaseModel):
    child_id: str
    parent_email: str
    child_alias: str
    relationship: str
    permission_level: str
    bequest_percentage: float
    created_at: float


@router.post("/subaccounts", response_model=SubAccountResponse)
def create_subaccount(req: SubAccountCreateRequest, _user: Dict[str, Any] = Depends(get_current_user)):
    """
    Create a new family sub-account under a parent master email in Firestore.
    Enforces server-authoritative tier limits via tier_gatekeeper:
      - free -> max 1
      - pro / numismatist / dealer -> max 5
      - founding_beta / estate / family_estate / sovereign / power_user -> unlimited
    Returns HTTP 503 on AuthFactsUnavailable.
    """
    caller_email = (_user.get("email") or "").strip().lower()
    caller_uid = (_user.get("uid") or _user.get("user_id") or "").strip()
    is_admin = _user.get("admin") is True
    target_email = req.parent_email.strip().lower()
    if target_email != caller_email and not is_admin:
        raise HTTPException(status_code=403, detail="Forbidden")

    if target_email == caller_email:
        target_uid = caller_uid
        sign_in_provider = (_user.get("firebase") or {}).get("sign_in_provider")
    else:
        # Admin acting for another parent: resolve parent's uid (never pass admin's own uid).
        try:
            target_uid = firebase_auth.get_user_by_email(target_email).uid
        except Exception as exc:
            logger.warning(f"Failed to resolve Firebase UID for parent {target_email}: {exc}")
            raise HTTPException(status_code=503, detail="Account check unavailable, try again")
        sign_in_provider = None

    if not target_uid:
        raise HTTPException(status_code=503, detail="Account check unavailable, try again")

    try:
        profile = get_user_profile(
            target_uid,
            uid_for_auth=target_uid,
            sign_in_provider=sign_in_provider,
            email_for_profile=target_email,
        )
    except AuthFactsUnavailable:
        raise HTTPException(status_code=503, detail="Account check unavailable, try again")

    tier = get_user_tier(profile)
    if is_lifetime_beta_entitled(profile) or tier in (
        "founding_beta",
        "estate",
        "family_estate",
        "sovereign",
        "power_user",
    ):
        max_subaccounts = None
    elif tier in ("pro", "numismatist", "dealer"):
        max_subaccounts = 5
    else:
        max_subaccounts = 1

    db = get_db()
    sub_col = db.collection("users").document(req.parent_email).collection("subaccounts")
    existing_docs = list(sub_col.stream())

    if max_subaccounts is not None and len(existing_docs) >= max_subaccounts:
        if max_subaccounts == 1:
            raise HTTPException(
                status_code=403,
                detail="Free tier allows 1 family sub-account. Upgrade to Pro or Estate Tier for additional sub-accounts.",
            )
        raise HTTPException(
            status_code=403,
            detail=f"{tier.capitalize()} tier is limited to {max_subaccounts} sub-accounts. Upgrade to Estate Tier for unlimited family sub-accounts.",
        )

    child_id = f"sub_{int(time.time() * 1000)}"
    sub_account = {
        "child_id": child_id,
        "parent_email": req.parent_email,
        "child_alias": req.child_alias,
        "relationship": req.relationship,
        "permission_level": req.permission_level,
        "bequest_percentage": req.bequest_percentage,
        "created_at": time.time()
    }

    sub_col.document(child_id).set(sub_account)
    logger.info(f"Created sub-account '{req.child_alias}' ({child_id}) under parent '{req.parent_email}' in Firestore.")
    return SubAccountResponse(**sub_account)


@router.get("/subaccounts", response_model=List[SubAccountResponse])
def get_subaccounts(parent_email: str, _user: Dict[str, Any] = Depends(get_current_user)):
    """
    List all family sub-accounts for a parent email from Firestore.
    """
    caller_email = (_user.get("email") or "").strip().lower()
    is_admin = _user.get("admin") is True
    if parent_email.strip().lower() != caller_email and not is_admin:
        raise HTTPException(status_code=403, detail="Forbidden")

    db = get_db()
    sub_col = db.collection("users").document(parent_email).collection("subaccounts")
    docs = list(sub_col.stream())
    results = [d.to_dict() for d in docs if d.exists]
    return [SubAccountResponse(**acc) for acc in results]


@router.delete("/subaccounts/{child_id}")
def delete_subaccount(child_id: str, parent_email: str, _user: Dict[str, Any] = Depends(get_current_user)):
    """
    Delete a sub-account by child_id from Firestore.
    """
    caller_email = (_user.get("email") or "").strip().lower()
    is_admin = _user.get("admin") is True
    if parent_email.strip().lower() != caller_email and not is_admin:
        raise HTTPException(status_code=403, detail="Forbidden")

    db = get_db()
    doc_ref = db.collection("users").document(parent_email).collection("subaccounts").document(child_id)
    doc = doc_ref.get()
    
    if not doc.exists:
        raise HTTPException(status_code=404, detail="Sub-account not found.")
        
    doc_ref.delete()
    logger.info(f"Deleted sub-account {child_id} for parent {parent_email}.")
    return {"status": "success", "message": f"Sub-account {child_id} deleted successfully."}
