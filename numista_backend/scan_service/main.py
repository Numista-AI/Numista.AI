"""
scan_service.py — Production Checklist Scan Service + Estate Report Service (Cloud Run endpoints)

POST /scan_checklist
 Body: multipart/form-data
   - image: <JPEG or PNG bytes>
   - program_id: <string>  (must match a program 'id' in Firestore)
   - user_id: <string>     (for writing results back to Firestore)

 Response: JSON
   {
     "program_id": "...",
     "user_id": "...",
     "coins": {"<coin_id>": {"owned": true, "qty": 1, "notes": "..."}, ...},
     "page_confidence": 0.95,
     "firestore_written": true,
     "wishlist_added": 12
   }

POST /generate_estate_report
 Body: application/json
   {
     "uid": <string>   — Firestore user doc ID (email)
     "mode": "living_inventory" | "estate_settlement"
     "state": "NY" | "NC" | "NJ" | "FL" | "CA" | "TX" | "SC"
     "owner_name": <string>
     "report_date": <ISO date string>
     ... (optional: attorney_name, attorney_email, executor_name,
          date_of_death, include_photos, beneficiaries)
   }

 Response: application/pdf  — estate report PDF
   On error: JSON {"error": "..."}

 SDK: google-genai (replaces deprecated vertexai SDK — shutdown Jun 24 2026)
"""

import asyncio
import hashlib
import logging
import os
import json
import re
import uuid
from datetime import datetime
from typing import Optional, Tuple
from flask import Flask, request, jsonify, abort, make_response
from flask_limiter import Limiter
from flask_limiter.util import get_remote_address
from google import genai
from google.genai import types
from google.cloud import firestore
from estate_state_rules import STATE_RULES
import firebase_admin
from firebase_admin import auth as fb_auth

if not firebase_admin._apps:
    try:
        firebase_admin.initialize_app()
    except Exception as e:
        import logging
        logging.error(f"[FATAL] Failed to initialize firebase_admin: {e}", exc_info=True)

app = Flask(__name__)

# ── Allowed Origins (mirrors main backend configuration) ─────────────────────────
ALLOWED_ORIGINS = [
    "https://numista.ai",
    "https://www.numista.ai",
    "https://numista-vault.web.app",
    "https://numista-vault.firebaseapp.com",
    "http://localhost:8080",
    "http://127.0.0.1:8080",
    "http://localhost:5000",
    "http://localhost:3000",
    "http://127.0.0.1:3000",
]

ALLOWED_ORIGIN_REGEX = r"^https://numista-vault--[a-z0-9-]+\.(web\.app|firebaseapp\.com)$"
_allowed_origin_re = re.compile(ALLOWED_ORIGIN_REGEX)

def _is_allowed_origin(origin: str) -> bool:
    if not origin:
        return False
    if origin in ALLOWED_ORIGINS:
        return True
    if _allowed_origin_re.fullmatch(origin):
        return True
    return False


@app.before_request
def handle_preflight():
    """Handle CORS OPTIONS preflight requests for all endpoints."""
    if request.method == "OPTIONS":
        response = make_response()
        origin = request.headers.get("Origin", "")
        if _is_allowed_origin(origin):
            response.headers["Access-Control-Allow-Origin"] = origin
            response.headers["Access-Control-Allow-Credentials"] = "true"
            response.headers["Access-Control-Allow-Methods"] = "GET, POST, OPTIONS"
            response.headers["Access-Control-Allow-Headers"] = "Content-Type, Authorization, X-Requested-With, Accept"
            response.headers["Access-Control-Expose-Headers"] = "X-Report-Id, X-Total-Coins, X-Total-FMV, Content-Disposition"
            response.headers["Access-Control-Max-Age"] = "86400"
            return response
        elif not origin:
            response.headers["Access-Control-Allow-Origin"] = ALLOWED_ORIGINS[0]
            response.headers["Access-Control-Allow-Methods"] = "GET, POST, OPTIONS"
            response.headers["Access-Control-Allow-Headers"] = "Content-Type, Authorization, X-Requested-With, Accept"
            response.headers["Access-Control-Expose-Headers"] = "X-Report-Id, X-Total-Coins, X-Total-FMV, Content-Disposition"
            return response
        else:
            # Reject disallowed origins without reflection
            return response, 403


@app.after_request
def add_cors_headers(response):
    """Add CORS response headers to all outgoing responses."""
    origin = request.headers.get("Origin", "")
    if _is_allowed_origin(origin):
        response.headers["Access-Control-Allow-Origin"] = origin
        response.headers["Access-Control-Allow-Credentials"] = "true"
        response.headers["Access-Control-Allow-Methods"] = "GET, POST, OPTIONS"
        response.headers["Access-Control-Allow-Headers"] = "Content-Type, Authorization, X-Requested-With, Accept"
        response.headers["Access-Control-Expose-Headers"] = "X-Report-Id, X-Total-Coins, X-Total-FMV, Content-Disposition"
    elif not origin:
        response.headers["Access-Control-Allow-Origin"] = ALLOWED_ORIGINS[0]
        response.headers["Access-Control-Allow-Methods"] = "GET, POST, OPTIONS"
        response.headers["Access-Control-Allow-Headers"] = "Content-Type, Authorization, X-Requested-With, Accept"
        response.headers["Access-Control-Expose-Headers"] = "X-Report-Id, X-Total-Coins, X-Total-FMV, Content-Disposition"

    return response


def _authenticate_request(req):
    """Verify Firebase ID token from Authorization header and return dict with user email and uid.
    Returns None if missing, expired, or invalid.
    """
    auth_header = req.headers.get("Authorization", "")
    if not auth_header or not auth_header.startswith("Bearer "):
        return None
    token = auth_header.split("Bearer ", 1)[1].strip()
    try:
        decoded = fb_auth.verify_id_token(token)
        email = (decoded.get("email") or "").strip().lower()
        uid = (decoded.get("uid") or "").strip()
        primary_id = email or uid
        return {
            "email": email,
            "uid": uid,
            "primary_id": primary_id,
        }
    except Exception as e:
        app.logger.warning(f"[_authenticate_request] Token verification failed: {e}")
        return None


def _is_uid_match(auth_info, requested_uid):
    """Check if requested_uid matches the authenticated user's email, uid, or primary_id."""
    if not requested_uid:
        return True
    req_clean = requested_uid.strip().lower()
    allowed = {
        (auth_info.get("primary_id") or "").lower(),
        (auth_info.get("email") or "").lower(),
        (auth_info.get("uid") or "").lower(),
    }
    allowed.discard("")
    return req_clean in allowed


# ── Rate limiting — protects endpoints from API abuse ───────────────────────────
# Uses in-memory storage (suitable for single Cloud Run instance).
# Limits: 10 scans/min and 5 estate reports/min per client IP.
limiter = Limiter(
    get_remote_address,
    app=app,
    default_limits=["200 per day", "50 per hour"],
    storage_uri="memory://",
    strategy="fixed-window",
)

# ── Model config ───────────────────────────────────────────────────────────────────
# Per official deprecation schedule November 13, 2026:
#   gemini-4-hydrogen  Released November 12, 2026. NO shutdown announced.
#                      Primary workhorse model for document/checklist parsing.
#                      Requires location='global' on Vertex AI.
#   gemini-4-argon     Released October 13, 2026. NO shutdown announced.
#                      High-reasoning model for estate reports.
PROJECT_ID = os.environ.get("GCP_PROJECT", "studio-9101802118-8c9a8")
LOCATION   = os.environ.get("GCP_REGION",  "global")
# MANDATORY: Before changing this model ID, you MUST read the latest deprecation schedule in: C:\Users\ericd\Documents\MyVertexProject\Gemini Deprecation Schedules
MODEL      = os.getenv("GEMINI_FLASH_MODEL", "gemini-4-hydrogen")
PRO_MODEL  = os.getenv("GEMINI_PRO_MODEL",   "gemini-4-argon")

client = genai.Client(vertexai=True, project=PROJECT_ID, location=LOCATION)


def is_gemini4_model(model_id: str) -> bool:
    return str(model_id or "").strip().lower().startswith("gemini-4-")


def gemini4_thinking_config(model_id: str, level: str = "low"):
    if not is_gemini4_model(model_id):
        return None
    return types.ThinkingConfig(thinking_level=level)
db     = firestore.Client(project=PROJECT_ID)


SYSTEM_PROMPT = """\
You are a coin collection assistant analyzing a scanned Numista.AI checklist.
Your job is to determine which checkboxes are checked (filled/marked) vs unchecked,
AND to read any content the user wrote in the 'Notes / QTY' column for each row.

Rules:
- CHECKED: has an X, checkmark, tick, pen mark, or filled square.
- UNCHECKED: completely empty checkbox.
- Only return coins from the provided list — never invent new entries.
- If a checkbox is unreadable due to image quality, return null for 'owned'.
- Notes column: capture any handwritten or printed text in the Notes/QTY column for
  that row verbatim (e.g. "QTY:3", "MS-65", "stored in Morgan binder", "cleaned").
  If the notes column is blank, return null for 'notes'.
- Return ONLY valid JSON — no markdown, no explanation.
"""

PROMPT_TEMPLATE = """\
The image shows a checklist page for: {program_name}

Complete coin list (use coin_id as keys in your response):
{coin_list}

Return JSON:
{{
  "program_id": "{program_id}",
  "page_confidence": <0.0-1.0>,
  "coins": {{
    "<coin_id>": {{
      "owned": true | false | null,
      "notes": "<text from Notes/QTY column, or null if blank>"
    }}
  }}
}}
For multi-variety programs, use:
  "<coin_id>": {{
    "<variety_id>": {{
      "owned": true | false | null,
      "notes": "<text or null>"
    }}
  }}

Scan row-by-row. Capture both the checkbox state AND the Notes/QTY column.
Return ONLY JSON.
"""


def chunk_coin_list(program: dict, page: int, total_pages: int = 3) -> list:
    """Return the subset of coins for a given page number (1-indexed).
    Splits the full coin list into equal thirds so Gemini only processes
    the coins actually visible on that page — cutting output tokens by ~65%."""
    coins = program.get("coins", [])
    if total_pages <= 1 or page <= 0:
        return coins
    chunk_size = -(-len(coins) // total_pages)  # ceiling division
    start = (page - 1) * chunk_size
    return coins[start:start + chunk_size]


def get_program_from_firestore(program_id: str) -> dict:
    doc = db.collection("global_programs").document(program_id).get()
    if not doc.exists:
        abort(404, f"Program not found: {program_id}")
    return doc.to_dict()

def _make_coin_id(coin: dict) -> str:
    """Synthesize a stable coin_id from name when the 'id' field is missing."""
    raw = coin.get("id") or coin.get("name") or coin.get("year", "unknown")
    # Lowercase, replace spaces/special chars with underscores, strip trailing _
    import re as _re
    cid = _re.sub(r"[^a-z0-9]+", "_", str(raw).lower()).strip("_")
    return cid


def build_coin_list(program: dict) -> str:
    lines = []
    for coin in program.get("coins", []):
        cid   = _make_coin_id(coin)
        name  = coin.get("name") or coin.get("year", "")
        # Only show distinct varieties if there are more than one
        vars  = [v.get("id", "") for v in coin.get("varieties", []) if v.get("id")]
        if len(vars) > 1:
            lines.append(f"[{cid}] {name}  (varieties: {', '.join(vars)})")
        else:
            lines.append(f"[{cid}] {name}")
    return "\n".join(lines)


def parse_json(text: str) -> dict:
    text = text.strip()
    text = re.sub(r"^```(?:json)?\s*", "", text, flags=re.IGNORECASE)
    text = re.sub(r"\s*```$", "", text)
    try:
        return json.loads(text)
    except json.JSONDecodeError:
        # Gemini truncated the response mid-JSON (hit token limit).
        # Attempt recovery: strip trailing partial entry and close the objects.
        # Find the last complete top-level coin entry (ends with '}}')
        last_good = text.rfind('}}')
        if last_good != -1:
            repaired = text[:last_good + 2] + '}}'
            try:
                return json.loads(repaired)
            except json.JSONDecodeError:
                pass
        # Last resort: return empty coins so Firestore write still runs
        return {"program_id": "", "page_confidence": 0.0, "coins": {}}


def _parse_qty(notes: str | None) -> int:
    """Extract quantity from a notes string like 'QTY:3' or 'qty: 2'. Defaults to 1."""
    if not notes:
        return 1
    m = re.search(r"qty\s*:?\s*(\d+)", notes, re.IGNORECASE)
    return int(m.group(1)) if m else 1


def write_to_firestore(user_id: str, program_id: str, coins: dict) -> int:
    """
    Upsert coin entries into the user's collection.
    - owned=True  → write to checklist_entries with qty + notes
    - owned=False → write to checklist_entries AND add to wishlist if not already present
    - owned=None  → skip (don't overwrite existing data)
    Returns count of coins added to wishlist.
    """
    batch          = db.batch()
    entries_col    = db.collection("users").document(user_id).collection("checklist_entries")
    wishlist_col   = db.collection("users").document(user_id).collection("wishlist")
    wishlist_added = 0

    def _write_entry(doc_id: str, coin_id: str, owned: bool, notes: str | None,
                     variety_id: str | None = None):
        nonlocal wishlist_added
        qty = _parse_qty(notes) if owned else 0

        entry_data = {
            "program_id":  program_id,
            "coin_id":     coin_id,
            "owned":       owned,
            "qty":         qty,
            "notes":       notes,
            "source":      "checklist_scan",
            "updated_at":  firestore.SERVER_TIMESTAMP,
        }
        if variety_id:
            entry_data["variety_id"] = variety_id

        batch.set(entries_col.document(doc_id), entry_data, merge=True)

        # Auto-add unowned coins to wishlist (merge=True so we never overwrite
        # an existing wishlist entry the user may have already customized)
        if not owned:
            wishlist_id   = f"{program_id}__{coin_id}"
            if variety_id:
                wishlist_id += f"__{variety_id}"
            wishlist_data = {
                "program_id": program_id,
                "coin_id":    coin_id,
                "source":     "checklist_scan",
                "added_at":   firestore.SERVER_TIMESTAMP,
            }
            if variety_id:
                wishlist_data["variety_id"] = variety_id
            # Only set if document doesn't already exist (use create semantics via merge
            # with a sentinel — we use set+merge so existing priority/notes are preserved)
            batch.set(wishlist_col.document(wishlist_id), wishlist_data, merge=True)
            wishlist_added += 1

    for coin_id, value in coins.items():
        if isinstance(value, dict) and ("owned" in value or "notes" in value):
            # Simple coin with owned + notes at top level
            owned = value.get("owned")
            notes = value.get("notes")
            if owned is None:
                continue
            doc_id = f"{program_id}__{coin_id}"
            _write_entry(doc_id, coin_id, owned, notes)
        elif isinstance(value, dict):
            # Multi-variety: keys are variety IDs
            for variety_id, vdata in value.items():
                if not isinstance(vdata, dict):
                    continue
                owned = vdata.get("owned")
                notes = vdata.get("notes")
                if owned is None:
                    continue
                doc_id = f"{program_id}__{coin_id}__{variety_id}"
                _write_entry(doc_id, coin_id, owned, notes, variety_id=variety_id)
        # else: skip unexpected shape

    batch.commit()
    return wishlist_added


@app.route("/scan_checklist", methods=["POST", "OPTIONS"])
@limiter.limit("10 per minute")
def scan_checklist():
    if request.method == "OPTIONS":
        return make_response()

    # ── Authenticate request (Security: Bearer token required) ───────────────
    auth_user = _authenticate_request(request)
    if not auth_user:
        abort(401, "Unauthorized: Valid Firebase Bearer token is required.")

    # ── Parse request ─────────────────────────────────────────────────────────
    if "image" not in request.files:
        abort(400, "Missing 'image' in multipart body")
    image_file  = request.files["image"]
    program_id  = request.form.get("program_id")
    form_user_id = request.form.get("user_id")
    if not program_id or not form_user_id:
        abort(400, "Missing 'program_id' or 'user_id'")

    if form_user_id and not _is_uid_match(auth_user, form_user_id):
        abort(403, f"Forbidden: Authenticated user '{auth_user['primary_id']}' cannot access data for '{form_user_id}'")

    user_id = auth_user["primary_id"]

    image_bytes = image_file.read()
    mime_type   = image_file.content_type or "image/jpeg"
    page_number = int(request.form.get("page_number", "1"))
    total_pages = int(request.form.get("total_pages", "1"))

    # ── Load program from Firestore ───────────────────────────────────────────
    program   = get_program_from_firestore(program_id)
    # Only send coins for this page — reduces output tokens by ~65%
    page_coins = chunk_coin_list(program, page_number, total_pages)
    program_page = dict(program)
    program_page["coins"] = page_coins
    coin_list = build_coin_list(program_page)
    prompt    = PROMPT_TEMPLATE.format(
        program_name=program.get("name", program_id),
        program_id=program_id,
        coin_list=coin_list,
    )

    # ── Call Gemini Vision (google-genai SDK) ─────────────────────────────────
    response = client.models.generate_content(
        model=MODEL,
        contents=[
            types.Part.from_text(text=SYSTEM_PROMPT),
            types.Part.from_bytes(data=image_bytes, mime_type=mime_type),
            types.Part.from_text(text=prompt),
        ],
        config=types.GenerateContentConfig(
            max_output_tokens=8192,
            response_mime_type="application/json",
            thinking_config=gemini4_thinking_config(MODEL, "low"),
        ),
    )

    raw    = response.candidates[0].content.parts[0].text
    result = parse_json(raw)
    coins  = result.get("coins", {})

    # Diagnostic log — visible in Cloud Run logs
    import logging
    logging.warning(f"[SCAN] program={program_id} page={page_number}/{total_pages} "
                    f"coins_returned={len(coins)} confidence={result.get('page_confidence')} "
                    f"raw_snippet={raw[:200]}")

    # ── Write to Firestore ────────────────────────────────────────────────────
    wishlist_added = write_to_firestore(user_id, program_id, coins)

    return jsonify({
        "program_id":        program_id,
        "user_id":           user_id,
        "coins":             coins,
        "page_confidence":   result.get("page_confidence"),
        "firestore_written": True,
        "wishlist_added":    wishlist_added,
    })


@app.route("/health", methods=["GET"])
def health():
    return jsonify({"status": "ok", "model": MODEL, "sdk": "google-genai"})


# ── Estate Report Test / Synthetic Guard (D12) ────────────────────────────────

_SYNTHETIC_ESTATE_NAME_RE = re.compile(
    r"^(?:test(?:\s+(?:user|owner|account|collector|estate|report|person|run|client))?|john\s+doe|jane\s+doe|smoke\s+test|qa\s+test|dummy(?:\s+\w+)?|placeholder|sample\s+user|asdf+|xxx+)$",
    re.IGNORECASE,
)
_SYNTHETIC_ESTATE_EMAIL_DOMAINS = {
    "example.com",
    "example.org",
    "example.net",
    "test.invalid",
    "invalid",
    "localhost",
}


def _is_allowed_test_uid(uid: str) -> bool:
    uid_l = (uid or "").strip().lower()
    if not uid_l:
        return False
    env_allow = {
        x.strip().lower()
        for x in os.environ.get("ESTATE_TEST_ALLOWED_UIDS", "").split(",")
        if x.strip()
    }
    if uid_l in env_allow:
        return True
    if uid_l.endswith("@numista-test.local") or uid_l.endswith("@test.numista.ai"):
        return True
    if uid_l.startswith("qa_test_"):
        return True
    return False


def _parse_bool_flag(val: object) -> bool:
    if isinstance(val, bool):
        return val
    if val is None:
        return False
    return str(val).strip().lower() in ("true", "1", "yes")


def _check_estate_test_guard(body: dict, uid: str) -> Tuple[Optional[str], bool]:
    """Scope is_test and synthetic marker blocks cleanly (D12).
    Returns (block_error_message_or_none, ephemeral_test_mode).
    - is_test=true is strictly rejected (400) for non-allowlisted live UIDs.
    - is_test=true on an allowlisted test UID runs ephemerally and skips Firestore writes.
    - Synthetic placeholder names/emails are rejected (400) on non-allowlisted live UIDs."""
    is_test_flag = _parse_bool_flag(body.get("is_test"))
    allowed_test_uid = _is_allowed_test_uid(uid)

    if is_test_flag:
        if not allowed_test_uid:
            return ("Test estate reports (is_test=true) are not permitted for live accounts.", False)
        return (None, True)

    if not allowed_test_uid:
        for field in ("owner_name", "executor_name", "attorney_name"):
            val = str(body.get(field) or "").strip()
            if val and _SYNTHETIC_ESTATE_NAME_RE.match(val):
                return (
                    f"Synthetic or placeholder {field} ('{val}') is not permitted on live estate reports.",
                    False,
                )
        attorney_email = str(body.get("attorney_email") or "").strip().lower()
        if "@" in attorney_email:
            domain = attorney_email.rsplit("@", 1)[-1].strip()
            if domain in _SYNTHETIC_ESTATE_EMAIL_DOMAINS:
                return (
                    f"Synthetic attorney_email domain ('@{domain}') is not permitted on live estate reports.",
                    False,
                )

    return (None, False)


# ── Estate Report Endpoint ─────────────────────────────────────────────────────

@app.route("/generate_estate_report", methods=["POST", "OPTIONS"])
@limiter.limit("5 per minute")
def generate_estate_report():
    """
    POST /generate_estate_report

    Generates a professional numismatic estate planning PDF report.
    Reads coin data from Firestore, calls Gemini for narrative, builds PDF.

    Required JSON body fields: mode, owner_name, report_date (state optional, defaults to 'NY')
    Security: Requires Authorization Bearer token; uid derived securely from token.

    Returns the PDF as application/pdf on success.
    Stores report metadata in Firestore at users/{uid}/estate_reports/{report_id}.
    Optionally uploads PDF to GCS if ESTATE_REPORTS_BUCKET env var is set.
    """
    if request.method == "OPTIONS":
        return make_response()

    import logging as _logging
    log = _logging.getLogger(__name__)

    # ── Authenticate request (Security: derive uid from verified token) ────────
    auth_user = _authenticate_request(request)
    if not auth_user:
        return jsonify({'error': 'Unauthorized: Valid Firebase Bearer token is required.'}), 401

    # ── Parse JSON body ────────────────────────────────────────────────────────
    body = request.get_json(force=True, silent=True)
    if body is None or not isinstance(body, dict):
        return jsonify({'error': 'Request body must be valid JSON'}), 400

    body_uid = (body.get('uid') or '').strip()
    if body_uid and not _is_uid_match(auth_user, body_uid):
        return jsonify({'error': f"Forbidden: Authenticated user '{auth_user['primary_id']}' cannot access data for '{body_uid}'"}), 403

    uid = auth_user["primary_id"]

    # ── Validate required fields ───────────────────────────────────────────────
    mode        = (body.get('mode') or '').strip()
    state       = (body.get('state') or '').strip().upper()
    owner_name  = (body.get('owner_name') or '').strip()
    report_date = (body.get('report_date') or '').strip()

    missing = [f for f, v in [
        ('mode', mode), ('state', state), ('owner_name', owner_name), ('report_date', report_date),
    ] if not v]
    if missing:
        return jsonify({'error': f'Missing required fields: {", ".join(missing)}'}), 400

    if mode not in ('living_inventory', 'estate_settlement'):
        return jsonify({
            'error': f'Invalid mode "{mode}". Must be "living_inventory" or "estate_settlement".'
        }), 400

    if state not in STATE_RULES:
        return jsonify({
            'error': f'Unsupported or unrecognized state "{state}". Please provide a valid 2-letter US state code.'
        }), 400

    if mode == 'estate_settlement' and not body.get('date_of_death'):
        return jsonify({
            'error': 'date_of_death is required when mode is "estate_settlement".'
        }), 400

    # ── Scoped is_test & synthetic identity guard (D12) ────────────────────────
    block_err, ephemeral_test_mode = _check_estate_test_guard(body, uid)
    if block_err:
        log.warning(f'[estate] Blocked test/synthetic estate report request for uid={uid}: {block_err}')
        return jsonify({'error': block_err}), 400

    # ── Build report_request dict ──────────────────────────────────────────────
    report_request = {
        'mode':                   mode,
        'state':                  state,
        'owner_name':             owner_name,
        'report_date':            report_date,
        'date_of_death':          body.get('date_of_death'),
        'include_photos':         body.get('include_photos', True),
        'attorney_name':          body.get('attorney_name', ''),
        'attorney_email':         body.get('attorney_email', ''),
        'executor_name':          body.get('executor_name', ''),
        'beneficiaries':          body.get('beneficiaries', []),
        'liquidation_preference': body.get('liquidation_preference', 'consign_all'),
        'preferred_consignor':    body.get('preferred_consignor', 'None'),
        'heirs_count':            body.get('heirs_count', 1),
    }

    log.warning(
        f'[estate] Execution initialized: uid={uid} mode={mode} state={state}'
    )

    # ── Run async report generation in event loop ──────────────────────────────
    try:
        from estate_report_generator import generate_estate_report as _generate

        # Flask is synchronous; run the async function via asyncio.run()
        result = asyncio.run(_generate(
            db=db,
            client=client,
            model=PRO_MODEL,
            uid=uid,
            report_request=report_request,
        ))
    except ValueError as ve:
        log.error(f'[estate] Input validation failure: {ve}')
        return jsonify({'error': str(ve)}), 400
    except Exception as exc:
        log.error('[estate] High-density generation processes encountered a failure state.')
        return jsonify({'error': 'Report generation processing failed.'}), 500

    pdf_bytes       = result['pdf_bytes']
    report_metadata = result['report_metadata']

    # ── Store metadata in Firestore ────────────────────────────────────────────
    # Use the same report_id the generator embedded in the PDF QR code.
    report_id = report_metadata.get('report_id') or \
        f'report_{datetime.utcnow().strftime("%Y%m%d_%H%M%S")}_{str(uuid.uuid4())[:8]}'
    
    SAFE_METADATA_KEYS = {'report_id', 'total_coins', 'total_fmv', 'pdf_size_bytes', 'mode', 'state'}
    sanitized_metadata = {k: v for k, v in report_metadata.items() if k in SAFE_METADATA_KEYS}

    if not ephemeral_test_mode:
        try:
            metadata_doc = {
                **sanitized_metadata,
                'report_id':        report_id,
                'generated_at_ts':  firestore.SERVER_TIMESTAMP,
            }
            db.collection('users').document(uid) \
              .collection('estate_reports').document(report_id) \
              .set(metadata_doc)
            log.warning(f'[estate] Metadata persistence verification complete for asset: {report_id}')
        except Exception as exc:
            # Non-fatal — still return the PDF
            log.error(f'[estate] System telemetry failed to record document metadata indicators: {exc}')
    else:
        log.info(f'[estate] Ephemeral test mode active for uid={uid}; skipping Firestore estate_reports write.')



    # ── Build response filename ────────────────────────────────────────────────
    owner_last_name = (owner_name.split()[-1] if owner_name else 'estate').lower()
    safe_name = re.sub(r'[^a-z0-9_]', '', owner_last_name)
    filename = f'numista_estate_report_{safe_name}_{report_date}.pdf'

    log.warning(
        f'[estate] Returning PDF: {len(pdf_bytes):,} bytes | '
        f'coins={report_metadata.get("total_coins")} | '
        f'fmv=${report_metadata.get("total_fmv", 0):,.0f}'
    )

    # ── Return PDF ─────────────────────────────────────────────────────────────
    response = make_response(pdf_bytes)
    response.headers['Content-Type'] = 'application/pdf'
    response.headers['Content-Disposition'] = f'attachment; filename="{filename}"'
    response.headers['X-Report-Id'] = report_id
    response.headers['X-Total-Coins'] = str(sanitized_metadata.get('total_coins', 0))
    response.headers['X-Total-FMV'] = str(sanitized_metadata.get('total_fmv', 0))
    if ephemeral_test_mode:
        response.headers['X-Estate-Test-Mode'] = 'true'
    return response


@app.route("/initialize_estate_upgrade", methods=["POST", "OPTIONS"])
@limiter.limit("10 per minute")
def initialize_estate_upgrade():
    """
    POST /initialize_estate_upgrade

    Performs high-scale batch overlay initialization (500 docs per chunk) when a
    user upgrades to the Premium Estate Suite. Automatically issues Document
    Register #1 (NUM-DOC-YYYY-00001) for the Initial Estate Baseline Lock.
    """
    if request.method == "OPTIONS":
        return make_response()

    import logging as _logging
    log = _logging.getLogger(__name__)

    auth_user = _authenticate_request(request)
    if not auth_user:
        return jsonify({'error': 'Unauthorized: Valid Firebase Bearer token is required.'}), 401

    body = request.get_json(force=True, silent=True) or {}
    body_uid = (body.get('uid') or '').strip()
    if body_uid and not _is_uid_match(auth_user, body_uid):
        return jsonify({'error': f"Forbidden: Authenticated user '{auth_user['primary_id']}' cannot access data for '{body_uid}'"}), 403

    uid = auth_user["primary_id"]

    try:
        def _is_inactive(data: dict) -> bool:
            st = str(data.get('status') or '').strip().lower()
            return st in ('sold', 'voided', 'undone') or bool(
                data.get('voided') is True or data.get('is_voided') is True or data.get('undone') is True
            )

        coins_ref = db.collection('users').document(uid).collection('coins').stream()
        coin_docs = [cd for cd in coins_ref if not _is_inactive(cd.to_dict() or {})]  # R3 / Fix 3b
        total_coins = len(coin_docs)
        total_fmv = 0.0

        for cd in coin_docs:
            data = cd.to_dict()
            total_fmv += float(data.get('est_value') or data.get('purchase_price') or 0.0)

        year = datetime.utcnow().year
        doc_number = f"NUM-DOC-{year}-00001"

        # Issue Document Register Record #1
        doc_reg_record = {
            'docType': 'baseline_lock',
            'createdAt': firestore.SERVER_TIMESTAMP,
            'assetCount': total_coins,
            'totalFmv': total_fmv,
            'title': 'Initial Estate Baseline Lock',
            'signatureHash': hashlib.sha256(f"{uid}|{doc_number}|{total_fmv}".encode()).hexdigest(),
        }

        db.collection('users').document(uid) \
          .collection('document_register').document(doc_number) \
          .set(doc_reg_record)

        # Batch write in 500-item chunks for high-scale collections (10,000+ coins)
        chunk_size = 500
        for i in range(0, total_coins, chunk_size):
            chunk = coin_docs[i:i + chunk_size]
            batch = db.batch()
            for doc in chunk:
                estate_ref = db.collection('users').document(uid) \
                               .collection('estate_data').document(doc.id)
                batch.set(estate_ref, {
                    'coinId': doc.id,
                    'custodialLocation': 'Primary Storage / Home Safe',
                    'isHeirloom': False,
                    'excludeFromReport': False,
                }, merge=True)
            batch.commit()

        log.info(f'[estate_upgrade] Successfully initialized estate overlay for {uid} ({total_coins} coins, baseline doc {doc_number})')
        return jsonify({
            'status': 'success',
            'doc_number': doc_number,
            'total_coins': total_coins,
            'total_fmv': total_fmv,
        })

    except Exception as exc:
        log.error(f'[estate_upgrade] Failed to initialize estate overlay for {uid}: {exc}')
        return jsonify({'error': f'Failed to initialize estate overlay: {exc}'}), 500


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=int(os.environ.get("PORT", 8080)))
