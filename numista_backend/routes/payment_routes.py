"""
Stripe Billing, Checkout Sessions, Customer Portal, and Webhook Routes
"""

import os
import json
import uuid
import time
from datetime import datetime, timezone, timedelta
from typing import Optional, Dict, Any
from fastapi import APIRouter, HTTPException, Request, Depends
from firebase_admin import auth as firebase_auth
import stripe
from stripe_config import load_stripe_keys
from schemas.payment_schemas import StripeCheckoutRequest
from routes.deps import db, logger, get_current_user
from tier_gatekeeper import (
    BETA_CUTOFF_UTC,
    _tier_candidates,
    get_user_profile,
    get_user_tier,
    get_user_allowance,
    get_coin_count,
    has_estate_access,
    is_lifetime_beta_entitled,
    TIER_COIN_LIMITS,
    unlock_user_coins,
    lock_overflow_coins,
    AuthFactsUnavailable,
)

router = APIRouter(prefix="/api/stripe", tags=["Stripe Payments & Subscriptions"])

stripe_keys = load_stripe_keys()
if stripe_keys.get("secret_key"):
    stripe.api_key = stripe_keys["secret_key"]

@router.post("/create-checkout-session")
async def api_stripe_checkout(
    req: StripeCheckoutRequest,
    _user: Dict[str, Any] = Depends(get_current_user),
):
    """
    Creates a Stripe Checkout Session for Pro, Numismatist, Dealer, Estate, or Family Estate subscriptions.
    Accepts client_reference_id = user_uid and supports promotion/coupon codes.
    Requires a valid signed-in (non-anonymous) Firebase ID token.
    Stripe failures return HTTP 502 — never a mock URL.
    """
    sign_in_provider = (_user.get("firebase") or {}).get("sign_in_provider")
    user_email = (_user.get("email") or "").strip().lower()
    if sign_in_provider == "anonymous" or not user_email:
        raise HTTPException(
            status_code=403,
            detail="Guests must sign in with an email or Google account before purchasing.",
        )

    if not stripe.api_key:
        logger.error("Stripe checkout rejected: secret key is not configured")
        raise HTTPException(status_code=502, detail="Stripe is not configured")

    try:
        user_uid = _user.get("uid") or _user.get("user_id") or ""
        tier = req.tier.lower()
        unit_amount = 2900 if tier in ["estate", "family_estate"] else 499
        interval = "year" if tier in ["estate", "family_estate"] else "month"

        session = stripe.checkout.Session.create(
            payment_method_types=['card'],
            mode='subscription',
            customer_email=user_email,
            client_reference_id=user_uid,
            allow_promotion_codes=True,
            line_items=[{
                'price_data': {
                    'currency': 'usd',
                    'product_data': {
                        'name': f"Numista.AI {req.tier.capitalize()} Tier Subscription",
                        'description': "AI Grading, Unlimited Checklists & Legal Estate Suite"
                    },
                    'unit_amount': unit_amount,
                    'recurring': {'interval': interval}
                },
                'quantity': 1,
            }],
            success_url="https://numista.ai/#/settings?stripe=success",
            cancel_url="https://numista.ai/#/settings?stripe=cancel",
            metadata={"user_uid": user_uid, "user_email": user_email, "target_tier": tier},
            subscription_data={
                "metadata": {"user_uid": user_uid, "user_email": user_email, "target_tier": tier}
            },
        )
        return {"checkout_url": session.url, "session_id": session.id}
    except HTTPException:
        raise
    except Exception:
        logger.exception("Stripe checkout session creation failed")
        raise HTTPException(status_code=502, detail="Unable to create Stripe checkout session")

@router.post("/create-customer-portal")
async def api_stripe_customer_portal(
    current_user: Dict[str, Any] = Depends(get_current_user),
):
    """
    Generates a self-serve Stripe Customer Portal session link for plan management.
    Requires a valid Firebase ID token. User identity comes from the token only —
    query/body user_email is intentionally NOT accepted (prevents IDOR).
    Stripe failures return HTTP 502 — never a mock URL.
    """
    if not stripe.api_key:
        logger.error("Stripe customer portal rejected: secret key is not configured")
        raise HTTPException(status_code=502, detail="Stripe is not configured")

    user_email = (current_user.get("email") or "").strip().lower()
    uid        = current_user.get("uid") or current_user.get("user_id") or user_email

    try:
        target_id = uid or user_email
        stripe_customer_id = None
        user_doc_ref = db.collection("users").document(target_id)
        user_doc = user_doc_ref.get()
        if user_doc.exists:
            stripe_customer_id = (user_doc.to_dict() or {}).get("stripe_customer_id")

        if not stripe_customer_id:
            existing = stripe.Customer.list(email=user_email, limit=1)
            if existing.data:
                stripe_customer_id = existing.data[0].id
            else:
                new_cust = stripe.Customer.create(email=user_email, metadata={"uid": target_id})
                stripe_customer_id = new_cust.id
            user_doc_ref.set({"stripe_customer_id": stripe_customer_id}, merge=True)

        if not stripe_customer_id:
            raise HTTPException(status_code=502, detail="Unable to resolve Stripe customer")

        portal_session = stripe.billing_portal.Session.create(
            customer=stripe_customer_id,
            return_url="https://numista.ai/#/settings"
        )
        return {"portal_url": portal_session.url}
    except HTTPException:
        raise
    except Exception:
        logger.exception("Failed to generate Stripe Customer Portal session")
        raise HTTPException(status_code=502, detail="Unable to create Stripe customer portal session")

@router.get("/subscription-status")
async def api_subscription_status(
    uid: str,
    _user: Dict[str, Any] = Depends(get_current_user),
):
    """
    Queries current subscription tier, coin usage, daily AI tokens, and grace period status.
    """
    caller_uid = _user.get("uid") or _user.get("user_id") or ""
    caller_email = (_user.get("email") or "").strip().lower()
    is_dev_guest = os.environ.get("ALLOW_UNAUTHENTICATED") == "1" and caller_email == "dev_guest@numista.ai"
    if not _user.get("admin") and not is_dev_guest:
        if uid.strip() != caller_uid and uid.strip().lower() != caller_email:
            raise HTTPException(status_code=403, detail="Forbidden")
    try:
        is_own = uid.strip() == caller_uid or uid.strip().lower() == caller_email
        auth_uid = caller_uid if is_own else (uid.strip() if "@" not in uid else None)
        sign_in_provider = (_user.get("firebase") or {}).get("sign_in_provider") if is_own else None
        email_for_profile = caller_email if (is_own and caller_email) else None
        try:
            profile = get_user_profile(
                uid,
                uid_for_auth=auth_uid,
                sign_in_provider=sign_in_provider,
                email_for_profile=email_for_profile,
            )
        except AuthFactsUnavailable:
            raise HTTPException(status_code=503, detail="Account check unavailable, try again")
        tier = get_user_tier(profile)
        allowance = get_user_allowance(profile)
        coin_count = get_coin_count(uid)
        coin_limit = allowance["coins"]
        ai_allowance = {"deepdive": allowance["deepdive"], "invoice_scan": allowance["invoice_scan"]}

        return {
            "uid": uid,
            "stripe_tier": tier,
            "subscription_status": profile.get("subscription_status", "active"),
            "grace_period_until": profile.get("grace_period_until"),
            "coin_count": coin_count,
            "coin_limit": coin_limit,
            "unlimited": coin_limit is None,
            "daily_ai_allowance": ai_allowance,
            "deepdive_count": profile.get("deepdive_count", 0),
            "invoice_scan_count": profile.get("invoice_scan_count", 0),
            "is_beta_tester": bool("founding_beta" in _tier_candidates(profile)),
            "estate_access": has_estate_access(profile),
            "never_prompt_payment": is_lifetime_beta_entitled(profile),
            "beta_cutoff_utc": BETA_CUTOFF_UTC,
        }
    except HTTPException:
        raise
    except Exception as e:
        logger.exception("Error getting subscription status")
        raise HTTPException(status_code=500, detail=str(e))

@router.post("/webhook")
async def api_stripe_webhook(request: Request):
    """
    Handles Stripe webhooks with signature verification, Firestore idempotency,
    and 3-day grace period for invoice.payment_failed before downgrade.
    """
    payload = await request.body()
    sig_header = request.headers.get("stripe-signature")
    webhook_secret = os.environ.get("STRIPE_WEBHOOK_SECRET")
    is_prod = os.environ.get("K_SERVICE") or os.environ.get("ENVIRONMENT") == "production"
    
    event = None
    if webhook_secret:
        if not sig_header:
            raise HTTPException(status_code=400, detail="Missing signature header")
        try:
            event = stripe.Webhook.construct_event(payload, sig_header, webhook_secret)
        except Exception as e:
            logger.error(f"Stripe webhook signature verification failed: {e}")
            raise HTTPException(status_code=400, detail="Invalid signature")
    else:
        if is_prod:
            logger.error("[CRITICAL] Stripe webhook rejected: STRIPE_WEBHOOK_SECRET is not configured in production!")
            raise HTTPException(status_code=400, detail="Stripe webhook secret is missing")
        logger.warning("[DEV MODE] STRIPE_WEBHOOK_SECRET not set; parsing unverified JSON payload.")
        try:
            event = json.loads(payload.decode('utf-8'))
        except Exception:
            raise HTTPException(status_code=400, detail="Invalid JSON payload")

    event_id = event.get("id", str(uuid.uuid4()))
    
    # 1. Idempotency Check in Firestore
    event_ref = db.collection("stripe_events").document(event_id)
    if event_ref.get().exists:
        logger.info(f"[Stripe Webhook] Duplicate event {event_id} skipped.")
        return {"status": "skipped_duplicate", "event_id": event_id}

    event_type = event.get("type", "")
    data_obj = event.get("data", {}).get("object", {})
    metadata = data_obj.get("metadata") or {}
    user_uid = data_obj.get("client_reference_id") or metadata.get("user_uid")
    raw_email = data_obj.get("customer_email") or data_obj.get("email") or metadata.get("user_email")
    customer_email = raw_email.strip().lower() if isinstance(raw_email, str) and raw_email.strip() else None
    stripe_customer_id = data_obj.get("customer")

    # N3/G3: Real Stripe Subscription events (e.g. customer.subscription.deleted) carry
    # `customer` (cus_...) without `client_reference_id` or `customer_email`. Resolve the
    # user doc from Firestore `stripe_customer_id` first, then Stripe Customer lookup.
    if not user_uid and stripe_customer_id:
        try:
            matching_docs = list(
                db.collection("users")
                .where("stripe_customer_id", "==", stripe_customer_id)
                .limit(2)
                .stream()
            )
            for doc in matching_docs:
                doc_id = (getattr(doc, "id", "") or "").strip()
                doc_data = (doc.to_dict() or {}) if hasattr(doc, "to_dict") else {}
                if doc_id:
                    if "@" in doc_id:
                        customer_email = customer_email or doc_id.lower()
                    elif not user_uid:
                        user_uid = doc_id
                doc_email = doc_data.get("email")
                if not customer_email and isinstance(doc_email, str) and doc_email.strip():
                    customer_email = doc_email.strip().lower()
        except Exception as exc:
            logger.warning(
                f"[Stripe Webhook] Firestore lookup by stripe_customer_id={stripe_customer_id} failed: {exc}"
            )

    if not user_uid and not customer_email and stripe_customer_id and stripe.api_key:
        try:
            cust = stripe.Customer.retrieve(stripe_customer_id)
            cust_meta = (cust.get("metadata") or {}) if hasattr(cust, "get") else {}
            user_uid = cust_meta.get("uid") or cust_meta.get("user_uid") or user_uid
            cust_email = cust.get("email") if hasattr(cust, "get") else getattr(cust, "email", None)
            if isinstance(cust_email, str) and cust_email.strip():
                customer_email = cust_email.strip().lower()
        except Exception as exc:
            logger.warning(
                f"[Stripe Webhook] Stripe Customer.retrieve({stripe_customer_id}) failed: {exc}"
            )

    target_id = user_uid or customer_email

    if target_id:
        user_doc_ref = db.collection("users").document(target_id)
        update_payload = {
            "updated_at": datetime.now(timezone.utc).isoformat()
        }
        if stripe_customer_id:
            update_payload["stripe_customer_id"] = stripe_customer_id

        if event_type in ["checkout.session.completed", "customer.subscription.updated", "invoice.paid"]:
            tier_val = metadata.get("target_tier", "pro")
            update_payload["stripe_tier"] = tier_val
            update_payload["subscription_status"] = "active"
            update_payload["grace_period_until"] = None
            user_doc_ref.set(update_payload, merge=True)
            unlock_user_coins(target_id)
        elif event_type == "invoice.payment_failed":
            # 3-day grace period
            grace_until = (datetime.now(timezone.utc) + timedelta(days=3)).isoformat()
            update_payload["subscription_status"] = "past_due"
            update_payload["grace_period_until"] = grace_until
            user_doc_ref.set(update_payload, merge=True)
        elif event_type == "customer.subscription.deleted":
            update_payload["stripe_tier"] = "free"
            update_payload["subscription_status"] = "canceled"
            update_payload["grace_period_until"] = None
            user_doc_ref.set(update_payload, merge=True)

            # D6 + N3/G3: Never lock coins for Founding Beta / lifetime / unresolved / Auth-down users.
            resolved_uid = user_uid if (user_uid and "@" not in user_uid) else None
            if not resolved_uid and customer_email:
                try:
                    resolved_uid = firebase_auth.get_user_by_email(customer_email).uid
                except Exception as exc:
                    logger.warning(
                        f"[Stripe Webhook] Could not resolve uid for {customer_email} on cancel: {exc}"
                    )
                    resolved_uid = None

            if resolved_uid is None:
                logger.warning(
                    f"[Stripe Webhook] Skipping lock_overflow_coins on cancel for target={target_id}: "
                    "unresolved Firebase uid."
                )
            else:
                try:
                    profile = get_user_profile(
                        resolved_uid,
                        uid_for_auth=resolved_uid,
                        email_for_profile=customer_email,
                    )
                except AuthFactsUnavailable as exc:
                    logger.warning(
                        f"[Stripe Webhook] Skipping lock_overflow_coins on cancel for uid={resolved_uid}: "
                        f"AuthFactsUnavailable ({exc})."
                    )
                else:
                    effective_limit = get_user_allowance(profile)["coins"]
                    if effective_limit is not None:
                        lock_overflow_coins(target_id, effective_limit)

    event_ref.set({"processed_at": datetime.now(timezone.utc).isoformat(), "type": event_type})
    return {"status": "success", "event_type": event_type}
