# Task 6 (v3) — Coin Photo Privacy (`/api/coin_crop` & Trainer Image Proxy)

**Status:** PLAN ONLY — Ready for SAG / Gemini Review  
**Branch:** `p7-v8.9` (never touch `main`; no live deploy without Eric's typed `YES`)  
**Supersedes:** `IMPLEMENTATION_PLAN_TASK6_V2_COIN_CROP_PRIVACY.md` (resolves all 3 open questions via direct codebase inspection and safe product defaults)

---

## 0. Codebase Verification (Resolving v2 Open Questions)

1. **Where is the cross-user reviewer feed?** (Verified in repo):
   - `numista_backend/routes/grade_review_routes.py:24–86` (`GET /api/grade_review/queue`) currently queries **only the signed-in user's own coins**:
     ```python
     user_email = current_user.get("email") or current_user.get("uid") or ""
     coins_ref = db.collection('users').document(user_email).collection('coins')
     ```
   - `numista_mobile/lib/screens/human_ai_trainer_screen.dart:592–598` and `:1216–1222` pass `_userEmail` (`AuthService.userEmail`, the viewer's own email) to `_CoinCropImage` → `GET /api/coin_crop`.
   - No `collection_group('coins')` feed exists in `grade_review_routes.py` today.
   - **Design consequence:** We harden `GET /api/coin_crop` as **strictly owner-only** (plus strictly gated/audited admin) **and** introduce the opaque reviewer image proxy `GET /api/grade_review/image/{review_id}` so that any cross-user grade-review feed never exposes `owner_email`, `coin_id`, or raw storage URLs.
2. **Compatibility / Forced App Update Default:** No forced app update required. `GET /api/grade_review/queue` retains backward-compatible fields for the caller's own coins for one release while adding `review_id` and `has_reverse`; any cross-user review item omits `coin_id`, `user_email`, and `image_url_*` entirely.
3. **Owner Visibility Default:** Owners see only `grade_review_count` (count only), never reviewer emails or identities.

---

## 1. Security Gaps Addressed (Verified in Current Code)

| # | Gap | Current Code Location | Fix |
|---|---|---|---|
| 1 | **Loose `admin` and `dev_guest` bypasses** | `numista_backend/main.py:4376–4379` (`is_dev_guest` omits `K_SERVICE`/`ENVIRONMENT` check; `not _user.get("admin")` allows truthy non-bools and logs nothing) | Reuse the production check from `routes/deps.py:73` (`is_prod = bool(os.environ.get("K_SERVICE") or os.environ.get("ENVIRONMENT") == "production")`); disable `dev_guest` when `is_prod` is true (and log `CRITICAL` at startup if `ALLOW_UNAUTHENTICATED=1` is set in prod). Require `_user.get("admin") is True` and emit `logger.warning("coin_crop admin access admin=%s owner=%s coin=%s", ...)`. |
| 2 | **Client-chosen Firestore lookup path** | `numista_backend/main.py:4382` (`db.collection('users').document(user_email)`) | Derive `owner_key = (caller_email or caller_uid)` from the verified token for non-admin callers. Keep `user_email` query param only as a compatibility assertion (mismatch after `.strip().lower()` → `403 Forbidden`, matching `test_idor_fixes.py:233–239`). Only strict `admin is True` may supply a different target `user_email`. |
| 3 | **Fallback leaks raw `image_url`** | `numista_backend/main.py:4398–4403`, `:4425–4430`, and `routes/grade_review_routes.py:312` | Never return raw `image_url` in `/api/coin_crop` fallback responses. Instead, fetch & downscale the image server-side (max edge 1600 px, EXIF stripped, JPEG q85) and return `{"status": "ok", "coin_id": coin_id, "crop_b64": ..., "full_page": true}`. |
| 4 | **Arbitrary GCS bucket / cross-user path fetch** | `numista_backend/main.py:4412–4435` | Restrict bucket to `ALLOWED_IMAGE_BUCKETS` (env override, defaulting to `{"numista-uploads-studio-9101802118-8c9a8", "studio-9101802118-8c9a8.firebasestorage.app"}` per `main.py:344` & `storage_service.dart:11`). Support both `gs://`, `https://storage.googleapis.com/<bucket>/<blob>`, and `https://firebasestorage.googleapis.com/v0/b/<bucket>/o/<encoded_blob>`. Verify `blob_name` starts with `f"users/{owner_key}/"` (case-insensitive email segment) per `main.py:4531`; reject mismatches with `403 Forbidden`. Enforce `blob.size <= 15 * 1024 * 1024` and `PIL.Image.MAX_IMAGE_PIXELS = 40_000_000`. |
| 5 | **Raw exception text in `500` responses** | `numista_backend/main.py:4482–4484` (`detail=f'Crop failed: {str(e)}'`) | Log full traceback server-side (`logger.exception(...)`) and return generic `detail="Could not load image."` with no bucket names, paths, or emails. |

---

## 2. Implementation Plan

### 2.1 Shared Image Loading & Cropping Helper (`numista_backend/routes/coin_image_helper.py` or `main.py` + `routes/grade_review_routes.py`)
Create a single shared module `numista_backend/services/coin_image_service.py` (imported by both `main.py` and `routes/grade_review_routes.py`) containing:
- `ALLOWED_IMAGE_BUCKETS`: parsed from `os.environ.get("ALLOWED_IMAGE_BUCKETS", "numista-uploads-studio-9101802118-8c9a8,studio-9101802118-8c9a8.firebasestorage.app")`.
- `parse_and_validate_storage_url(url: str, expected_owner: str) -> tuple[str, str]`:
  - Parses `gs://<bucket>/<blob>`, `https://storage.googleapis.com/<bucket>/<blob>`, and `https://firebasestorage.googleapis.com/v0/b/<bucket>/o/<url_encoded_blob>`.
  - Rejects non-allowlisted buckets (`HTTPException(403, "Forbidden")`).
  - Normalizes `blob_name` (rejects `..` path traversal) and verifies it starts with `f"users/{expected_owner.lower()}/"` (or exact `expected_owner` uid/email). Rejects mismatch with `403`.
- `load_sanitized_coin_image(storage_client, bucket_name: str, blob_name: str, slot_bbox: dict | None = None, max_edge: int = 1600) -> tuple[bytes, tuple[int, int]]`:
  - Checks `blob.reload()` / `blob.size` (rejects `> 15 MB` with `413`).
  - Sets `PIL.Image.MAX_IMAGE_PIXELS = 40_000_000`.
  - Applies `ImageOps.exif_transpose(img).convert("RGB")`.
  - If `slot_bbox` has non-zero `w_pct` and `h_pct`, crops using the exact existing margin logic (`main.py:4441–4463`); otherwise resizes to fit `max_edge` (`thumbnail((max_edge, max_edge))`).
  - Saves to JPEG (`quality=85`, `exif=b""`) so all EXIF/GPS/camera metadata is stripped.

### 2.2 Harden `GET /api/coin_crop` (`numista_backend/main.py:4359–4484`)
- Replace `is_dev_guest` with `routes/deps.py:73` production guard (`is_prod = bool(os.environ.get("K_SERVICE") or os.environ.get("ENVIRONMENT") == "production")`).
- Require `_user.get("admin") is True` for cross-user access; log `logger.warning(...)` on admin access.
- Non-admin: `owner_key = caller_email or caller_uid`; if `user_email` query param doesn't match `caller_email` (lowercased) or `caller_uid`, raise `403 Forbidden`. Read `db.collection('users').document(owner_key).collection('coins').document(coin_id)`.
- Use `load_sanitized_coin_image(...)` for both cropped and fallback paths; never include `image_url` in JSON responses.
- Catch non-`HTTPException` errors with `logger.exception("Coin crop error")` and `raise HTTPException(status_code=500, detail="Could not load image.")`.

### 2.3 Reviewer-Safe Image Proxy (`numista_backend/routes/grade_review_routes.py`)
- Add `GET /api/grade_review/image/{review_id}` (`side: str = "obverse"`, `current_user: dict = Depends(get_current_user)`):
  1. Rate-limit via existing `routes/deps.py:100` `check_and_increment_rate_cap(caller_uid, "grade_review_image", daily_limit=300, is_admin=current_user.get("admin") is True)`.
  2. Look up `db.collection("grade_review_assignments").document(review_id)`.
  3. Verify assignment exists, `reviewer_uid == caller_uid`, not expired (`expires_at > now`), and `owner_key != caller_key` (unless caller is viewing own assignment in legacy single-user mode — wait: if assignment is created by `grade_review_queue` for own coin, allow `reviewer_uid == caller_uid`). On any failure, return uniform `HTTPException(404, "Not found")`.
  4. Call `load_sanitized_coin_image(...)` for the requested `side` (`obverse` or `reverse`) and return `Response(content=jpeg_bytes, media_type="image/jpeg", headers={"Cache-Control": "private, no-store", "Content-Disposition": "inline; filename=coin.jpg"})`.
- In `GET /api/grade_review/queue` (`grade_review_routes.py:24–86`):
  - Generate an opaque `review_id = secrets.token_urlsafe(16)` assignment doc in `grade_review_assignments/{review_id}` (TTL 24h) and include `review_id` and `has_reverse` in each queue item.
  - For cross-user items (when `owner_key != caller_key`), omit `coin_id`, `user_email`, `image_url_obverse`, and `image_url_reverse`.
- In `GET /api/admin/grade_flags` (`grade_review_routes.py:312`):
  - Keep admin-only (`Depends(require_admin_user)`), and replace raw `image_url` with a `review_id` / admin image proxy or strip unvalidated URLs so raw URLs are not leaked.

### 2.4 Flutter Client Update (`numista_mobile/lib/screens/human_ai_trainer_screen.dart`)
- Update `GradeReviewCoin` model to parse `reviewId` (`review_id`) and `hasReverse` (`has_reverse`).
- Update `_CoinCropImage` (`:849–949`) and `_CoinImageLightboxDialog` (`:1215–1236`):
  - When `reviewId` is present, fetch image bytes via `HttpAuthClient.get(Uri.parse('$_api/api/grade_review/image/$reviewId?side=$side'))` and render `Image.memory(...)` — removing direct `Image.network(fallbackUrl)` and avoiding passing `userEmail` for reviewer images.
  - Keep `/api/coin_crop` fallback compatibility if `reviewId` is empty on older backend responses, and handle `full_page: true` cleanly when `crop_b64` is returned.

### 2.5 Route Snapshot Baseline
- Update `numista_backend/scripts/route_snapshot_baseline.json` for the single added route `GET /api/grade_review/image/{review_id}` and verify `tests/test_default_deny_auth.py` passes.

---

## 3. Verification & Exit Criteria (Rule 8)

Create `numista_backend/tests/test_coin_image_privacy.py` covering all 10 cases:
1. Owner → `GET /api/coin_crop` returns `200`; Firestore lookup uses verified token `owner_key` regardless of `user_email` whitespace/casing.
2. Non-admin `token_a` + `user_email=user_b` → `403 Forbidden` (existing `test_idor_fixes.py` passes).
3. `admin: "true"` (string) → `403`; `admin: True` (bool) → `200` + `WARNING` audit log (`caplog`).
4. `ALLOW_UNAUTHENTICATED=1` + `dev_guest@numista.ai` with `K_SERVICE` set → `401`/`403` (bypass disabled in prod).
5. `image_url_obverse` in non-allowlisted bucket → `403`; wrong `users/{other}/` prefix → `403`.
6. Fallback response has `status == "ok"`, `full_page == True`, `crop_b64` present, no `image_url` key, and response text never contains owner email or bucket name.
7. Forced internal exception → `500` with exact `detail == "Could not load image."`.
8. `GET /api/grade_review/image/{review_id}`: assigned reviewer → `200` `image/jpeg`, `Cache-Control: private, no-store`, Pillow `getexif()` empty; wrong user / expired / unknown ID → identical `404`.
9. Cross-user queue items omit `user_email`, `coin_id`, `image_url_obverse`, `image_url_reverse`.
10. `tests/test_default_deny_auth.py` passes with updated `route_snapshot_baseline.json`.

**Required commands (exit code 0):**
```powershell
cd numista_backend
pytest tests/test_coin_image_privacy.py tests/test_idor_fixes.py tests/test_default_deny_auth.py -q
cd ../numista_mobile
flutter analyze --no-pub lib/screens/human_ai_trainer_screen.dart
```

**Git & Review Discipline:**
- Work on `p7-v8.9` only (never `main`); push to `origin p7-v8.9` (`git pull --rebase origin p7-v8.9 && git push origin p7-v8.9`).
- File post-build review with verbatim quoted lines next to every `file:line` citation before SAG scoring / deploy request.
