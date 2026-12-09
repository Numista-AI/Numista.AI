"""Opaque short-lived HMAC-signed ticket helper for receipt viewing."""

import hashlib
import hmac
import os
import re
import secrets
import time
from typing import Optional

from fastapi import HTTPException, Request

RECEIPT_LINK_TTL_SECONDS = 300
RECEIPT_LINK_MAX_SKEW_SECONDS = 60

_TICKET_RE = re.compile(r"^[A-Za-z0-9_-]{32,64}\.\d{10,12}\.[0-9a-f]{32}$")
_CLOUD_RUN_HOST_RE = re.compile(
    r"^([a-z0-9-]+---)?numista-backend-(qntvrqvxma|568985927038)(?:-uc\.a|\.us-central1)\.run\.app$"
)
_DEFAULT_PROD_BASE_URL = "https://numista-backend-568985927038.us-central1.run.app"

_DEV_EPHEMERAL_SECRET: Optional[str] = None


def is_production_env() -> bool:
    """Return True when running in Cloud Run or explicit production mode."""
    if os.environ.get("K_SERVICE", "").strip():
        return True
    return os.environ.get("ENVIRONMENT", "").strip().lower() == "production"


def get_receipt_link_secret() -> str:
    """Load RECEIPT_LINK_SECRET, failing closed with HTTP 503 in production."""
    global _DEV_EPHEMERAL_SECRET
    secret = os.environ.get("RECEIPT_LINK_SECRET", "").strip()
    if len(secret) >= 32:
        return secret
    if is_production_env():
        raise HTTPException(status_code=503, detail="Receipt link signing unavailable")
    # Non-production local/pytest fallback: process-local ephemeral key, never a static literal.
    if _DEV_EPHEMERAL_SECRET is None:
        _DEV_EPHEMERAL_SECRET = secrets.token_hex(32)
    return _DEV_EPHEMERAL_SECRET


def _sign_payload(ticket_id: str, exp_unix: int, secret: str) -> str:
    payload = f"{ticket_id}.{exp_unix}".encode("utf-8")
    return hmac.new(secret.encode("utf-8"), payload, hashlib.sha256).hexdigest()[:32]


def create_receipt_ticket(now_ts: Optional[int] = None) -> tuple[str, int, str]:
    """Create a 256-bit opaque ticket ID with a 300s expiry and truncated HMAC-SHA256."""
    secret = get_receipt_link_secret()
    now = int(time.time()) if now_ts is None else int(now_ts)
    exp_unix = now + RECEIPT_LINK_TTL_SECONDS
    ticket_id = secrets.token_urlsafe(32)
    sig = _sign_payload(ticket_id, exp_unix, secret)
    return ticket_id, exp_unix, f"{ticket_id}.{exp_unix}.{sig}"


def verify_receipt_ticket_token(ticket: str, now_ts: Optional[int] = None) -> tuple[str, int]:
    """Validate format, expiry, and HMAC signature BEFORE any Firestore read."""
    if not isinstance(ticket, str) or not _TICKET_RE.fullmatch(ticket):
        raise HTTPException(status_code=401, detail="Receipt link invalid or expired")

    ticket_id, exp_str, provided_sig = ticket.split(".", 2)
    try:
        exp_unix = int(exp_str)
    except ValueError as exc:
        raise HTTPException(status_code=401, detail="Receipt link invalid or expired") from exc

    now = int(time.time()) if now_ts is None else int(now_ts)
    if exp_unix <= now or exp_unix > now + RECEIPT_LINK_TTL_SECONDS + RECEIPT_LINK_MAX_SKEW_SECONDS:
        raise HTTPException(status_code=401, detail="Receipt link invalid or expired")

    secret = get_receipt_link_secret()
    expected_sig = _sign_payload(ticket_id, exp_unix, secret)
    if not hmac.compare_digest(expected_sig, provided_sig):
        raise HTTPException(status_code=401, detail="Receipt link invalid or expired")

    return ticket_id, exp_unix


def resolve_trusted_base_url(request: Optional[Request]) -> str:
    """Resolve an allowlisted backend base URL for signed receipt links."""
    if not request:
        return _DEFAULT_PROD_BASE_URL
    try:
        req_base = str(request.base_url).rstrip("/")
        host = (request.url.hostname or "").strip().lower()
    except Exception:
        return _DEFAULT_PROD_BASE_URL

    if host in ("localhost", "127.0.0.1", "testserver") and req_base:
        return req_base
    if host in ("numista.ai", "numista-vault.web.app") or _CLOUD_RUN_HOST_RE.fullmatch(host):
        return f"https://{host}"
    return _DEFAULT_PROD_BASE_URL
