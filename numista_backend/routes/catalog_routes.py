"""
routes/catalog_routes.py
------------------------
U.S. Numismatics Master Catalog API (Plan.v2.1).

  GET   /api/v1/catalog                             public  - browse / filter / search (guest rate-limited)
  GET   /api/v1/catalog/resolve?slug=..             public  - SEO slug -> item
  GET   /api/v1/catalog/{nac_code}                  public  - NAC1 deep link (+ canonical slug)
  GET   /api/v1/catalog/{nac_code}/image-download   gated   - blocks guest image download (403)
  POST  /api/v1/collection/catalog-add              authed  - transactional, kind-routed add (REQ_031 + tier gate)
  PATCH /api/v1/collection/catalog-photo-toggle     authed  - toggle personal vs stock catalog photo (Founder Q3)

The public router lives under its own prefix so main.py's public-path allowlist never
exposes the authenticated write routes.
"""

from typing import Optional

from fastapi import APIRouter, Depends, HTTPException, Query, Request
from fastapi.responses import JSONResponse
from google.cloud import firestore
from pydantic import BaseModel, ConfigDict, field_validator

from catalog_models import CollectionAddRequest, PhotoToggleRequest
from catalog_nac1 import validate_nac1
from catalog_service import (
    CatalogError,
    add_catalog_item_in_txn,
    catalog_mode,
    check_guest_search_rate_limit,
    filter_catalog,
    load_catalog,
    lookup_catalog_item_for_image,
    resolve_catalog_query,
    toggle_personal_photo_in_txn,
    verify_banknote_ai_download_allowed,
    verify_image_download_allowed,
)
from catalog_store import project_public
from routes.deps import db, get_current_user, verify_firebase_bearer_token

public_router = APIRouter(prefix="/api/v1/catalog", tags=["US Numismatics Catalog (public)"])
write_router = APIRouter(prefix="/api/v1/collection", tags=["US Numismatics Catalog (collection add)"])


def _items():
    return load_catalog(db)


def _optional_user(request: Request) -> Optional[dict]:
    auth_header = request.headers.get("Authorization") or request.headers.get("authorization", "")
    if auth_header.startswith("Bearer "):
        return verify_firebase_bearer_token(request)
    return None


@public_router.get("")
def browse_catalog(
    request: Request,
    kind: Optional[str] = Query(None, pattern="^(CN|BN|MD|TK|ST)$"),
    cc: Optional[str] = Query(None, pattern="^(US|CO|PF|CS|FS)$"),
    era: Optional[str] = Query(None),
    facility: Optional[str] = Query(None),
    state: Optional[str] = Query(None),
    max_year: Optional[int] = Query(None, ge=1776, le=2026),
    q: Optional[str] = Query(None, max_length=100),
    limit: int = Query(100, ge=1, le=500),
    offset: int = Query(0, ge=0),
):
    if q and q.strip():
        user = _optional_user(request)
        if not user:
            client_ip = request.headers.get("x-forwarded-for") or (request.client.host if request.client else "guest")
            try:
                check_guest_search_rate_limit(client_ip)
            except CatalogError as e:
                raise HTTPException(status_code=e.status_code, detail={"error": e.code, **e.extra})
    items = filter_catalog(_items(), kind=kind, era=era, facility=facility, state=state, max_year=max_year, q=q, cc=cc)
    items.sort(key=lambda row: (row.get("year") or 0, row.get("nac_code") or ""))
    page = items[offset:offset + limit]
    return {
        "count": len(items),
        "limit": limit,
        "offset": offset,
        "items": [project_public(row) for row in page],
    }


def _public_hit(item: dict) -> dict:
    return {
        "item": project_public(item),
        "canonical_slug": item.get("seo_slug"),
        "canonical_nac_code": item.get("nac_code"),
    }


@public_router.get("/resolve")
def resolve_slug(slug: str = Query(..., max_length=200)):
    item = resolve_catalog_query(slug, db)
    if not item:
        raise HTTPException(status_code=404, detail="CATALOG_ITEM_NOT_FOUND")
    if catalog_mode() == "bundled":
        return _public_hit(item)
    return item


@public_router.get("/{nac_code}/image-download")
def download_catalog_image(nac_code: str, request: Request):
    user = _optional_user(request)
    try:
        verify_image_download_allowed(user, nac_code)
    except CatalogError as e:
        raise HTTPException(status_code=e.status_code, detail={"error": e.code, **e.extra})
    it = lookup_catalog_item_for_image(nac_code, db)
    if it:
        try:
            verify_banknote_ai_download_allowed(it)
        except CatalogError as e:
            raise HTTPException(status_code=e.status_code, detail={"error": e.code, **e.extra})
        return {
            "nac_code": it["nac_code"],
            "obverse_image_url": it.get("obverse_image_url"),
            "reverse_image_url": it.get("reverse_image_url"),
            "image_license_type": it.get("image_license_type"),
            "image_source_credit": it.get("image_source_credit"),
        }
    raise HTTPException(status_code=404, detail="CATALOG_ITEM_NOT_FOUND")


@public_router.get("/{nac_code}")
def get_by_nac(nac_code: str):
    if catalog_mode() == "bundled":
        row = lookup_catalog_item_for_image(nac_code, db)
        if row is not None:
            return _public_hit(row)
        if not validate_nac1((nac_code or "").strip().upper()):
            raise HTTPException(status_code=400, detail="INVALID_NAC1_CHECKSUM")
        raise HTTPException(status_code=404, detail="CATALOG_ITEM_NOT_FOUND")
    if not validate_nac1(nac_code):
        raise HTTPException(status_code=400, detail="INVALID_NAC1_CHECKSUM")
    for it in _items():
        if it.get("nac_code") == nac_code or nac_code in (it.get("nac_aliases") or []):
            return {"item": it, "canonical_slug": it.get("seo_slug"), "canonical_nac_code": it["nac_code"]}
    raise HTTPException(status_code=404, detail="CATALOG_ITEM_NOT_FOUND")


def _count_fn(uid: str):
    def _count(tx, collection: str) -> int:
        agg = db.collection("users").document(uid).collection(collection).count()
        return agg.get(transaction=tx)[0][0].value
    return _count


@firestore.transactional
def _run_add(tx, uid, nac_code, tier_limit, new_specimen, idempotency_key=None):
    return add_catalog_item_in_txn(
        tx,
        db,
        uid,
        nac_code,
        tier_limit,
        _count_fn(uid),
        new_specimen,
        idempotency_key=idempotency_key,
    )


@firestore.transactional
def _run_photo_toggle(tx, uid, collection, doc_id, use_personal_photo):
    return toggle_personal_photo_in_txn(tx, db, uid, collection, doc_id, use_personal_photo)


@write_router.post("/catalog-add")
def catalog_add(request: Request, body: CollectionAddRequest, user: dict = Depends(get_current_user)):
    uid = user.get("uid")
    if not uid:
        raise HTTPException(status_code=401, detail="Authentication token missing or invalid")

    # Server-side entitlement (never trusted from the client). Same allowance as
    # /subscription-status (payment_routes.py:149-153): Founding Beta from Firebase Auth
    # creation time; None = unlimited; Auth failure = 503 (never a grant).
    from tier_gatekeeper import AuthFactsUnavailable, get_user_allowance, get_user_profile
    sign_in_provider = (user.get("firebase") or {}).get("sign_in_provider")
    try:
        profile = get_user_profile(uid, uid_for_auth=uid, sign_in_provider=sign_in_provider)
    except AuthFactsUnavailable:
        raise HTTPException(status_code=503, detail="Account check unavailable, try again")
    coins = get_user_allowance(profile)["coins"]
    limit = float("inf") if coins is None else coins

    idem_key = request.headers.get("Idempotency-Key") or body.idempotency_key

    try:
        result = _run_add(db.transaction(), uid, body.nac_code, limit, body.new_specimen, idem_key)
    except CatalogError as e:
        raise HTTPException(status_code=e.status_code, detail={"error": e.code, **e.extra})
    return JSONResponse(status_code=201 if result["created"] else 200, content={
        "created": result["created"],
        "message": "Added to collection" if result["created"] else "Already in Collection",
        "collection": result["collection"],
        "doc_id": result["doc_id"],
    })


@write_router.patch("/catalog-photo-toggle")
def catalog_photo_toggle(body: PhotoToggleRequest, user: dict = Depends(get_current_user)):
    uid = user.get("uid")
    if not uid:
        raise HTTPException(status_code=401, detail="Authentication token missing or invalid")
    try:
        result = _run_photo_toggle(db.transaction(), uid, body.collection, body.doc_id, body.use_personal_photo)
    except CatalogError as e:
        raise HTTPException(status_code=e.status_code, detail={"error": e.code, **e.extra})
    return result


class MissingCatalogRequestBody(BaseModel):
    model_config = ConfigDict(extra="forbid")

    query: str
    note: Optional[str] = None

    @field_validator("query")
    @classmethod
    def _validate_query(cls, v: str) -> str:
        cleaned = " ".join((v or "").strip().split())
        if not (1 <= len(cleaned) <= 300):
            raise ValueError("query must be between 1 and 300 characters")
        return cleaned


@write_router.post("/catalog-missing-request")
def catalog_missing_request(
    body: MissingCatalogRequestBody,
    user: dict = Depends(get_current_user),
):
    uid = user.get("uid")
    if not uid:
        raise HTTPException(status_code=401, detail="Authentication token missing or invalid")
    payload = {
        "query": body.query,
        "note": (body.note or "").strip()[:500] or None,
        "requested_by_uid": uid,
        "requested_at": firestore.SERVER_TIMESTAMP,
        "auto_published": False,
        "status": "pending_review",
    }
    doc_ref = db.collection("missing_catalog_requests").document()
    doc_ref.set(payload)
    return JSONResponse(
        status_code=201,
        content={
            "status": "logged",
            "request_id": doc_ref.id,
            "auto_published": False,
        },
    )
