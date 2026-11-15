# Task 6 (v5) — Coin Photo Privacy (`/api/coin_crop` & Trainer Image Proxy)

**Status:** PLAN ONLY — Ready for SAG / Gemini Final Review  
**Branch:** `p7-v8.9` (never touch `main`; no live deploy without Eric's typed `YES`)  
**Supersedes:** `PLAN_TASK6_COIN_PHOTO_PRIVACY_v4.md`  
**Addresses:**
- `feedback_on_coin_photo_privacy_plan_v4.md` (98/100 → 100/100):
  1. `_CoinCropImage.initState()` triggers `/api/grade_review/image/$reviewId` regardless of `widget.hasBbox` (§2.4).
  2. `parse_and_validate_storage_url` accepts `allowed_owners: set[str]` (`{caller_email.lower(), caller_uid}`) so both `users/{email}/...` and `users/{uid}/...` paths are safely permitted (§2.1, §2.2, §2.3, §3).
- `feedback_on_coin_photo_privacy_plan.md` (96/100): strict pre-normalization URL decoding + double-encoding/traversal rejection (§2.1) and deterministic HMAC `review_id` upsert (§2.3).
- `Grok Feedback Task 6.docx` (94/100): MF-1 verbatim current code pastes (§4), MF-2 own-vs-cross-user assignment clarification (§2.3), MF-3 exact assignment doc schema + TTL cleanup (§2.3), and MF-4 server-only Firestore rules confirmation (§2.3).

---

## 0. Codebase Verification (Resolving Open Questions)

1. **Where is the cross-user reviewer feed?** (Verified in repo):
   - `numista_backend/routes/grade_review_routes.py:24–86` (`GET /api/grade_review/queue`) currently queries **only the signed-in user's own coins**:
     ```python
     user_email = current_user.get("email") or current_user.get("uid") or ""
     coins_ref = db.collection('users').document(user_email).collection('coins')
     ```
   - `numista_mobile/lib/screens/human_ai_trainer_screen.dart:592–598` and `:1216–1222` pass `_userEmail` (`AuthService.userEmail`, the viewer's own email) to `_CoinCropImage` → `GET /api/coin_crop`.
   - No `collection_group('coins')` feed exists in `grade_review_routes.py` today.
   - **Design consequence:** We harden `GET /api/coin_crop` as **strictly owner-only** (plus strictly gated/audited admin) **and** introduce the opaque reviewer image proxy `GET /api/grade_review/image/{review_id}` so that both current own-coin reviews and any future cross-user grade-review feed never expose `owner_email`, `coin_id`, or raw storage URLs.
2. **Compatibility / Forced App Update Default:** No forced app update required. `GET /api/grade_review/queue` retains backward-compatible fields for the caller's own coins for one release while adding `review_id` and `has_reverse`; any cross-user review item omits `coin_id`, `user_email`, and `image_url_*` entirely.
3. **Owner Visibility Default:** Owners see only `grade_review_count` (count only), never reviewer emails or identities.

---

## 1. Security Gaps Addressed (Verified in Current Code)

| # | Gap | Current Code Location | Fix |
|---|---|---|---|
| 1 | **Loose `admin` and `dev_guest` bypasses** | `numista_backend/main.py:4376–4379` | Reuse the production check from `routes/deps.py:73` (`is_prod = bool(os.environ.get("K_SERVICE") or os.environ.get("ENVIRONMENT") == "production")`); disable `dev_guest` when `is_prod` is true (and log `CRITICAL` at startup if `ALLOW_UNAUTHENTICATED=1` is set in prod). Require `_user.get("admin") is True` and emit `logger.warning("coin_crop admin access admin=%s owner=%s coin=%s", ...)`. |
| 2 | **Client-chosen Firestore lookup path** | `numista_backend/main.py:4382` | Derive `owner_key = (caller_email or caller_uid)` from the verified token for non-admin callers. Keep `user_email` query param only as a compatibility assertion (mismatch after `.strip().lower()` → `403 Forbidden`, matching `test_idor_fixes.py:233–239`). Only strict `admin is True` may supply a different target `user_email`. |
| 3 | **Fallback leaks raw `image_url`** | `numista_backend/main.py:4398–4403`, `:4425–4430`, and `routes/grade_review_routes.py:312` | Never return raw `image_url` in `/api/coin_crop` fallback responses. Instead, fetch & downscale the image server-side (max edge 1600 px, EXIF stripped, JPEG q85) and return `{"status": "ok", "coin_id": coin_id, "crop_b64": ..., "full_page": true}`. |
| 4 | **Arbitrary GCS bucket / cross-user path / encoding bypass** | `numista_backend/main.py:4412–4435` | Restrict bucket to `ALLOWED_IMAGE_BUCKETS` (default: `{"numista-uploads-studio-9101802118-8c9a8", "studio-9101802118-8c9a8.firebasestorage.app"}`). **Strictly URL-decode `blob_name` via `urllib.parse.unquote` prior to any `..` traversal check or prefix match**, reject double-encoded (`%` remaining after single decode / `unquote(decoded) != decoded`), backslashes, or `..` segments, and verify `blob_name` starts with `f"users/{owner}/"` for an identifier in `allowed_owners` (`{caller_email.lower(), caller_uid}`). Enforce `blob.size <= 15 * 1024 * 1024` and `PIL.Image.MAX_IMAGE_PIXELS = 40_000_000`. |
| 5 | **Raw exception text in `500` responses** | `numista_backend/main.py:4481–4482` | Log full traceback server-side (`logger.exception(...)`) and return generic `detail="Could not load image."` with no bucket names, paths, or emails. |

---

## 2. Implementation Plan

### 2.1 Shared Image Loading, Decoding & Cropping Helper (`numista_backend/services/coin_image_service.py`)
Imported by both `main.py` and `routes/grade_review_routes.py`:
- `ALLOWED_IMAGE_BUCKETS`: parsed from `os.environ.get("ALLOWED_IMAGE_BUCKETS", "numista-uploads-studio-9101802118-8c9a8,studio-9101802118-8c9a8.firebasestorage.app")`.
- `parse_and_validate_storage_url(url: str, allowed_owners: set[str]) -> tuple[str, str]`:
  1. Parses `gs://<bucket>/<blob>`, `https://storage.googleapis.com/<bucket>/<blob>`, or `https://firebasestorage.googleapis.com/v0/b/<bucket>/o/<url_encoded_blob>` (stripping query string before extracting `<url_encoded_blob>`).
  2. Rejects any bucket not in `ALLOWED_IMAGE_BUCKETS` with `HTTPException(403, "Forbidden")`.
  3. **Strict URL-decoding prior to traversal/prefix checks:**
     - Decode `raw_blob` once using `decoded = urllib.parse.unquote(raw_blob)`.
     - Reject double-encoding or overlong/malformed escapes: if `urllib.parse.unquote(decoded) != decoded` or `'%' in decoded` or `'\\' in decoded` or `'\x00' in decoded`, raise `HTTPException(403, "Forbidden")`.
     - Normalize via `posixpath.normpath(decoded.lstrip('/'))`; reject if `decoded.startswith('/')` or any segment in `decoded.split('/')` is `'..'` or `'.'` or empty, or if `normpath != decoded.lstrip('/')`.
  4. Normalize `owners = {o.strip().lower() for o in allowed_owners if o and o.strip()}`; reject if `owners` is empty or `not any(normpath.lower().startswith(f"users/{o}/") for o in owners)` with `HTTPException(403, "Forbidden")`. This safely permits both `users/{uid}/...` and `users/{email}/...` folders for the verified owner without weakening tenant isolation.
- `load_sanitized_coin_image(storage_client, bucket_name: str, blob_name: str, slot_bbox: dict | None = None, max_edge: int = 1600) -> tuple[bytes, tuple[int, int]]`:
  - Checks `blob.reload()` / `blob.size` (rejects `> 15 * 1024 * 1024` with `413`).
  - Sets `PIL.Image.MAX_IMAGE_PIXELS = 40_000_000`.
  - Applies `ImageOps.exif_transpose(img).convert("RGB")`.
  - If `slot_bbox` has non-zero `w_pct` and `h_pct`, crops using the exact existing margin logic (`main.py:4441–4463`); otherwise resizes via `thumbnail((max_edge, max_edge))`.
  - Saves to JPEG (`quality=85`, `exif=b""`) so all EXIF/GPS/camera metadata is stripped.

### 2.2 Harden `GET /api/coin_crop` (`numista_backend/main.py:4359–4482`)
- Replace `is_dev_guest` with `routes/deps.py:73` production guard (`is_prod = bool(os.environ.get("K_SERVICE") or os.environ.get("ENVIRONMENT") == "production")`), and log `CRITICAL` at startup if `ALLOW_UNAUTHENTICATED=1` is set when `is_prod` is true.
- Require `_user.get("admin") is True` for cross-user access; log `logger.warning(...)` on admin access.
- Non-admin: `owner_key = caller_email or caller_uid`; `allowed_owners = {x for x in (caller_email.lower(), caller_uid) if x}`. If `user_email` query param doesn't match `caller_email` (lowercased) or `caller_uid`, raise `403 Forbidden`. Read `db.collection('users').document(owner_key).collection('coins').document(coin_id)`. For strict `admin is True` requests targeting `user_email`, set `allowed_owners = {user_email.strip().lower()}` (plus the target user's `uid` if present on the coin doc).
- Use `parse_and_validate_storage_url(gcs_url, allowed_owners)` + `load_sanitized_coin_image` for both cropped and fallback paths; never include `image_url` in JSON responses.
- Catch non-`HTTPException` errors with `logger.exception("Coin crop error")` and `raise HTTPException(status_code=500, detail="Could not load image.")`.

### 2.3 Reviewer-Safe Image Proxy & Deterministic Assignment Upsert (`numista_backend/routes/grade_review_routes.py`)
- **Own-vs-cross-user assignment behavior (MF-2):**
  - When a queue item is the caller's own coin (`owner_key == caller_key`, matching today's single-user queue), the assignment sets `reviewer_uid = caller_uid` and `owner_key = caller_key` and `GET /api/grade_review/image/{review_id}` succeeds for that caller.
  - When a queue item is cross-user (`owner_key != caller_key`), the assignment requires `owner_key != caller_key` and the queue response omits all identifying fields (`coin_id`, `user_email`, `image_url_obverse`, `image_url_reverse`).
- **Deterministic `review_id` & Assignment Schema (anti-bloat + MF-3):**
  - Compute deterministic opaque `review_id`:
    ```python
    review_id = hmac.new(
        ASSIGNMENT_SALT_BYTES,
        f"{reviewer_uid}:{owner_key}:{coin_id}".encode("utf-8"),
        hashlib.sha256,
    ).hexdigest()[:32]
    ```
    where `ASSIGNMENT_SALT_BYTES` comes from `os.environ.get("GRADE_REVIEW_ASSIGNMENT_SALT")` (falling back to a process-level secret in dev). Repeated `GET /api/grade_review/queue` calls therefore **upsert the exact same `grade_review_assignments/{review_id}` document** for a `(reviewer_uid, owner_key, coin_id)` tuple instead of creating unbounded Firestore documents.
  - **Exact `grade_review_assignments/{review_id}` schema:**
    ```json
    {
      "reviewer_uid": "<caller_uid>",
      "owner_key": "<owner_email_or_uid>",
      "owner_uid": "<owner_uid or ''>",
      "coin_id": "<coin_id>",
      "obverse_blob": "<gs:// or validated storage URL>",
      "reverse_blob": "<gs:// or validated storage URL or ''>",
      "slot_bbox": { "...": "..." },
      "expires_at": "<UTC timestamp now + 24h>",
      "created_at": "<UTC timestamp>"
    }
    ```
  - **TTL cleanup:** Server enforces `expires_at > now` on every proxy read, and Firestore TTL policy on `expires_at` sweeps expired assignments automatically without unbounded accumulation.
- **Firestore Security Rules (MF-4):**
  - `grade_review_assignments` is strictly server-only (client reads and writes are denied by Firestore security rules; `GET /api/grade_review/image/{review_id}` is the sole client-facing access path).
- **Proxy endpoint `GET /api/grade_review/image/{review_id}` (`side: str = "obverse"`, `current_user: dict = Depends(get_current_user)`):**
  1. Rate-limit via existing `routes/deps.py:100` `check_and_increment_rate_cap(caller_uid, "grade_review_image", daily_limit=300, is_admin=current_user.get("admin") is True)`.
  2. Read `db.collection("grade_review_assignments").document(review_id)`.
  3. Verify doc exists, `reviewer_uid == caller_uid`, and `expires_at > now`. On any failure, return uniform `HTTPException(404, "Not found")`.
  4. Select `obverse_blob` or `reverse_blob` based on `side`, validate via `parse_and_validate_storage_url(..., allowed_owners={x for x in (owner_key, owner_uid) if x})` (where `owner_uid` is stored on the assignment doc when known, e.g. `caller_uid` for own-coin assignments), load/strip EXIF via `load_sanitized_coin_image(...)`, and return `Response(content=jpeg_bytes, media_type="image/jpeg", headers={"Cache-Control": "private, no-store", "Content-Disposition": "inline; filename=coin.jpg"})`.
- **`GET /api/admin/grade_flags` (`grade_review_routes.py:312`):**
  - Remains `Depends(require_admin_user)` and removes raw `image_url` leakage (or replaces with admin proxy reference).

### 2.4 Flutter Client Update (`numista_mobile/lib/screens/human_ai_trainer_screen.dart`)
- Update `GradeReviewCoin` to parse `reviewId` (`review_id`) and `hasReverse` (`has_reverse`).
- Update `_CoinCropImage` (`:849–949`) and `_CoinImageLightboxDialog` (`:1215–1236`):
  - Add `final String reviewId;` (default `''`) and `final String side;` (default `'obverse'`) to the `_CoinCropImage` constructor, passing `reviewId: coin.reviewId` (and `side: _showingReverse ? 'reverse' : 'obverse'` in the lightbox).
  - **Unconditional proxy fetch when `reviewId` is present (`hasBbox` guard removed for proxy):** In `_CoinCropImage.initState()`, when `widget.reviewId` is non-empty, **always** trigger `_fetchProxyImage()` (`HttpAuthClient.get(Uri.parse('$_api/api/grade_review/image/${widget.reviewId}?side=${widget.side}'))`) **regardless of whether `widget.hasBbox` is `true` or `false`**, and render `Image.memory(...)` — removing direct `Image.network(fallbackUrl)` and avoiding passing `userEmail` for reviewer images. Because the backend proxy handles both cropped binder slots and full-page downscaled fallback images server-side, keeping the old `if (widget.hasBbox)` guard would wrongly skip the HTTP fetch and show an empty placeholder.
  - Only when `widget.reviewId` is empty (backward compatibility with an un-updated backend) fall back to the legacy `/api/coin_crop` path when `widget.hasBbox` is true, and handle `full_page: true` cleanly when `crop_b64` is returned.

### 2.5 Route Snapshot Baseline
- Update `numista_backend/scripts/route_snapshot_baseline.json` for the single added route `GET /api/grade_review/image/{review_id}` and verify `tests/test_default_deny_auth.py` passes.

---

## 3. Verification & Exit Criteria (Rule 8)

Create `numista_backend/tests/test_coin_image_privacy.py` covering all 11 cases:
1. Owner → `GET /api/coin_crop` returns `200`; Firestore lookup uses verified token `owner_key` regardless of `user_email` whitespace/casing.
2. Non-admin `token_a` + `user_email=user_b` → `403 Forbidden` (existing `test_idor_fixes.py` passes).
3. `admin: "true"` (string) → `403`; `admin: True` (bool) → `200` + `WARNING` audit log (`caplog`).
4. `ALLOW_UNAUTHENTICATED=1` + `dev_guest@numista.ai` with `K_SERVICE` set → `401`/`403` (bypass disabled in prod).
5. `image_url_obverse` in non-allowlisted bucket → `403`; wrong `users/{other}/` prefix → `403`; **both `users/{uid}/...` and `users/{email}/...` succeed (`200`) for the same verified owner**.
6. **URL-encoding bypass test:** `.../o/users%2Fuser_a%2F..%2Fuser_b%2Fobv.jpg`, double-encoded `%252F`, and `%c0%af` → all rejected with `403` before prefix matching.
7. Fallback response has `status == "ok"`, `full_page == True`, `crop_b64` present, no `image_url` key, and response text never contains owner email or bucket name.
8. Forced internal exception → `500` with exact `detail == "Could not load image."`.
9. `GET /api/grade_review/image/{review_id}`: assigned reviewer → `200` `image/jpeg`, `Cache-Control: private, no-store`, Pillow `getexif()` empty; wrong user / expired / unknown ID → identical `404`.
10. **Deterministic assignment upsert:** calling `GET /api/grade_review/queue` twice for the same `(reviewer_uid, coin_id)` produces the same `review_id` and upserts the same assignment doc (no duplicate docs created); cross-user queue items omit `user_email`, `coin_id`, `image_url_obverse`, `image_url_reverse`.
11. `tests/test_default_deny_auth.py` passes with updated `route_snapshot_baseline.json`.

**Required commands (exit code 0):**
```powershell
cd numista_backend
pytest tests/test_coin_image_privacy.py tests/test_idor_fixes.py tests/test_default_deny_auth.py -q
cd ../numista_mobile
flutter analyze --no-pub lib/screens/human_ai_trainer_screen.dart
```

---

## 4. Verbatim Live Code Pastes (MF-1)

### 4.1 `GET /api/coin_crop` (`numista_backend/main.py:4359–4482`)
```python
@app.get("/api/coin_crop")
def get_coin_crop(
    coin_id: str,
    user_email: str,
    _user: dict = Depends(get_current_user),
):
    """
    Returns a base64-encoded JPEG crop of the specific coin's binder slot.

    Strategy:
    1. Load the coin doc -> get scan_uuid, page_index, slot_bbox from Firestore.
    2. If slot_bbox exists (new scans): download the GCS page image, PIL crop, return.
    3. If slot_bbox is missing (old scans): return {"fallback": true} so Flutter
       displays the full binder page image instead (graceful degradation).
    """
    caller_uid = _user.get("uid") or _user.get("user_id") or ""
    caller_email = (_user.get("email") or "").strip().lower()
    is_dev_guest = os.environ.get("ALLOW_UNAUTHENTICATED") == "1" and caller_email == "dev_guest@numista.ai"
    if not _user.get("admin") and not is_dev_guest:
        if user_email.strip().lower() != caller_email and user_email.strip() != caller_uid:
            raise HTTPException(status_code=403, detail="Forbidden")

    try:
        coin_ref = (db.collection('users').document(user_email)
                      .collection('coins').document(coin_id))
        coin_doc = coin_ref.get()
        if not coin_doc.exists:
            raise HTTPException(status_code=404, detail='Coin not found.')

        coin = coin_doc.to_dict()
        scan_uuid  = coin.get('scan_uuid', '')
        page_index = coin.get('page_index', 0)
        slot_bbox  = coin.get('slot_bbox', {})
        gcs_url    = coin.get('image_url_obverse', '')  # Full binder page URL

        # Graceful degradation for old coins without bbox
        if (not slot_bbox
                or slot_bbox.get('w_pct', 0) == 0
                or slot_bbox.get('h_pct', 0) == 0):
            return {
                'status':    'fallback',
                'message':   'No crop data for this coin -- showing full binder page.',
                'image_url': gcs_url,
                'coin_id':   coin_id,
            }

        if not gcs_url:
            raise HTTPException(status_code=404, detail='No binder page image on file.')

        # Download the full binder page from GCS
        from google.cloud import storage as _gcs
        import re as _re

        # Parse GCS URL: could be gs:// or https://storage.googleapis.com/
        if gcs_url.startswith('gs://'):
            bucket_name, blob_name = gcs_url[5:].split('/', 1)
        elif 'storage.googleapis.com' in gcs_url:
            m = _re.match(
                r'https://storage\.googleapis\.com/([^/]+)/(.+)', gcs_url)
            if not m:
                raise HTTPException(status_code=400,
                    detail='Cannot parse GCS URL.')
            bucket_name, blob_name = m.group(1), m.group(2)
        else:
            # Not a GCS URL (could be Firebase Storage CDN URL)
            # Fall back to full-page display
            return {
                'status':    'fallback',
                'message':   'Image not in GCS -- showing full binder page.',
                'image_url': gcs_url,
                'coin_id':   coin_id,
            }

        _gcs_client = _gcs.Client()
        bucket = _gcs_client.bucket(bucket_name)
        blob   = bucket.blob(blob_name)
        img_bytes = blob.download_as_bytes()

        # Open with PIL and crop using percentage coordinates
        img = _PILImage.open(_io.BytesIO(img_bytes)).convert('RGB')
        W, H = img.size

        x_pct = float(slot_bbox.get('x_pct', 0))
        y_pct = float(slot_bbox.get('y_pct', 0))
        w_pct = float(slot_bbox.get('w_pct', 0.1))
        h_pct = float(slot_bbox.get('h_pct', 0.1))

        # Add 25% margin so label below coin is included
        margin_x = w_pct * 0.25
        margin_y = h_pct * 0.25

        x1 = max(0, int((x_pct - margin_x) * W))
        y1 = max(0, int((y_pct - margin_y) * H))
        x2 = min(W, int((x_pct + w_pct + margin_x) * W))
        y2 = min(H, int((y_pct + h_pct + margin_y) * H))

        # Ensure minimum crop size (at least 80×80 px)
        if (x2 - x1) < 80 or (y2 - y1) < 80:
            cx = (x1 + x2) // 2
            cy = (y1 + y2) // 2
            half = max(60, (x2 - x1) // 2, (y2 - y1) // 2)
            x1 = max(0, cx - half); x2 = min(W, cx + half)
            y1 = max(0, cy - half); y2 = min(H, cy + half)

        cropped = img.crop((x1, y1, x2, y2))

        # Encode as JPEG base64
        buf = _io.BytesIO()
        cropped.save(buf, format='JPEG', quality=88)
        b64 = base64.b64encode(buf.getvalue()).decode()

        return {
            'status':   'ok',
            'coin_id':  coin_id,
            'crop_b64': b64,
            'crop_size': [x2 - x1, y2 - y1],
        }

    except HTTPException:
        raise
    except Exception as e:
        logger.exception("Coin crop error")
        raise HTTPException(status_code=500,
            detail=f'Crop failed: {str(e)}')
```

### 4.2 `GET /api/grade_review/queue` (`numista_backend/routes/grade_review_routes.py:24–86`)
```python
@router.get("/grade_review/queue")
def grade_review_queue(
    limit: int = 30,
    current_user: dict = Depends(get_current_user),
):
    """
    Returns the authenticated user's own AI-graded coins that haven't been reviewed yet,
    sorted by confidence_score ascending (lowest = most urgently needs review).
    uid/email is sourced exclusively from the Firebase token — query param ignored.
    """
    user_email = current_user.get("email") or current_user.get("uid") or ""
    coins_ref = db.collection('users').document(user_email).collection('coins')

    seen_ids: set = set()
    raw_docs: list = []
    
    try:
        q = coins_ref.where('grade_review_status', '==', 'pending').limit(200).stream()
        for doc in q:
            if doc.id not in seen_ids:
                seen_ids.add(doc.id)
                raw_docs.append(doc)
    except Exception as e:
        logger.exception("Grade review queue query failed")

    results = []
    for doc in raw_docs:
        d      = doc.to_dict()
        source = d.get('source', '')
        conf_val = d.get('confidence_score')
        conf   = float(conf_val) if conf_val is not None else 1.0

        reviews = d.get('grade_reviews', [])
        if any((isinstance(r, dict) and r.get('reviewer') == user_email) or (isinstance(r, str) and r == user_email) for r in reviews):
            continue

        results.append({
            'coin_id':             doc.id,
            'year':                d.get('Year', ''),
            'mint_mark':           d.get('Mint Mark', ''),
            'denomination':        d.get('Denomination', ''),
            'program_series':      d.get('Program/Series', ''),
            'theme_subject':       d.get('Theme/Subject', ''),
            'condition':           d.get('Condition', 'Ungraded'),
            'ai_assigned_condition': d.get('ai_assigned_condition',
                                          d.get('Condition', 'Ungraded')),
            'confidence_score':    round(conf, 2),
            'low_confidence':      conf < LOW_CONFIDENCE_THRESHOLD,
            'source':              source,
            'scan_source':         d.get('scan_source', source),
            'image_url_obverse':   d.get('image_url_obverse', ''),
            'image_url_reverse':   d.get('image_url_reverse', ''),
            'slot_bbox':           d.get('slot_bbox', {}),
            'grade_review_status': d.get('grade_review_status', 'pending'),
            'grade_review_count':  d.get('grade_review_count', 0),
        })

    results.sort(key=lambda x: x['confidence_score'])
    return {
        'status':  'ok',
        'results': results[:limit],
        'total':   len(results),
    }
```

### 4.3 `_CoinCropImage` (`numista_mobile/lib/screens/human_ai_trainer_screen.dart:849–949`)
```dart
class _CoinCropImage extends StatefulWidget {
  final String coinId, userEmail, fallbackUrl;
  final bool hasBbox;
  final double size;

  const _CoinCropImage({
    required this.coinId, required this.userEmail,
    required this.fallbackUrl, required this.hasBbox,
    this.size = 72,
  });

  @override
  State<_CoinCropImage> createState() => _CoinCropImageState();
}

class _CoinCropImageState extends State<_CoinCropImage> {
  static const _api =
      kApiBaseUrl;

  _CropState _state = _CropState.loading;
  Uint8List?  _cropBytes;

  @override
  void initState() {
    super.initState();
    if (widget.hasBbox) {
      _fetchCrop();
    } else {
      // No bbox in Firestore — show full binder page immediately
      setState(() => _state = _CropState.fallback);
    }
  }

  Future<void> _fetchCrop() async {
    try {
      final uri = Uri.parse(
          '$_api/api/coin_crop'
          '?coin_id=${Uri.encodeComponent(widget.coinId)}'
          '&user_email=${Uri.encodeComponent(widget.userEmail)}');
      final res = await HttpAuthClient.get(uri, timeout: const Duration(seconds: 15));
      if (!mounted) { return; }
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data['status'] == 'ok' && data['crop_b64'] != null) {
          final bytes = base64Decode(data['crop_b64'] as String);
          setState(() { _cropBytes = bytes; _state = _CropState.cropped; });
        } else {
          // status == 'fallback'
          setState(() => _state = _CropState.fallback);
        }
      } else {
        setState(() => _state = _CropState.fallback);
      }
    } catch (_) {
      if (mounted) { setState(() => _state = _CropState.fallback); }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    switch (_state) {
      case _CropState.loading:
        return Container(
          width: s, height: s,
          decoration: BoxDecoration(
              color: const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(8)),
          child: const Center(child: SizedBox(
              width: 20, height: 20,
              child: CircularProgressIndicator(strokeWidth: 2,
                  color: Color(0xFF6366F1)))),
        );

      case _CropState.cropped:
        return Image.memory(
          _cropBytes!,
          width: s, height: s, fit: BoxFit.cover,
          errorBuilder: (c, e, _) => _fallbackWidget(s),
        );

      case _CropState.fallback:
        return widget.fallbackUrl.isNotEmpty
            ? Image.network(
                widget.fallbackUrl, width: s, height: s,
                fit: BoxFit.cover,
                errorBuilder: (c, e, _) => _fallbackWidget(s),
              )
            : _fallbackWidget(s);
    }
  }

  Widget _fallbackWidget(double s) => Container(
    width: s, height: s,
    decoration: BoxDecoration(
        color: const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(8)),
    child: const Icon(Icons.monetization_on_outlined,
        size: 36, color: Color(0xFFCBD5E1)),
  );
}
```
