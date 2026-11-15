# Task 7 (v1) — Expiring User Photo Links (15-Minute V4 Signed URLs)

**Status:** PLAN ONLY — Ready for SAG / Gemini Review  
**Branch:** `p7-v8.9` (never touch `main`; no live deploy without Eric's typed `YES`)  
**Scope:** Replace permanent public/tokenized user photo URLs with 15-minute V4 GCS Signed URLs for authenticated owners, reusing `services/coin_image_service.py` (Task 6) and the Cloud Run IAM `signBlob` pattern from `routes/hardware_routes.py`.

---

## 1. Current State & Security Gap (Verified in Code)

1. **Permanent Firebase Storage download URLs on upload:**
   - `numista_mobile/lib/screens/coin_detail_screen.dart:4443–4460`: calls `refCompressed.getDownloadURL()` and `refOriginal.getDownloadURL()`, persisting permanent `?alt=media&token=<uuid>` URLs into `owner_photos[].url` and `owner_photos[].original_url`.
   - `numista_mobile/lib/screens/my_collection_screen.dart:5028–5053` and `:5513–5520`: calls `snap.ref.getDownloadURL()`, `refCompressed.getDownloadURL()`, and `refOriginal.getDownloadURL()`, persisting permanent URLs into `image_url_obverse`, `image_url_reverse`, and `owner_photos`.
   - `numista_mobile/lib/storage_service.dart:184–185`: calls `ref.getDownloadURL()` during local capture sync.
   - Any leaked or shared Firebase download token URL grants **indefinite** unauthenticated read access.
2. **Existing 15-minute signed URL pattern in repo:**
   - `numista_backend/routes/hardware_routes.py:50–67` already implements 15-minute V4 GCS Signed URLs (`timedelta(minutes=15)`) with dual support for local `serviceAccountKey.json` (`sign_bytes`) and Cloud Run IAM `signBlob` (`service_account_email` + `access_token`).
   - `numista_backend/services/coin_image_service.py` (from Task 6) already implements strict bucket allowlisting (`ALLOWED_IMAGE_BUCKETS`), single-pass URL-decoding, traversal rejection, and `users/{uid|email}/` owner-prefix validation (`parse_and_validate_storage_url`).
3. **Reference/Catalog assets out of scope:**
   - Public catalog images (`numista-reference-library`, `us_mint_coin_images`, Met CC0) are public reference assets and remain untouched.

---

## 2. Implementation Plan

### 2.1 Shared V4 Signed-GET Helper (`numista_backend/services/coin_image_service.py`)
Extract/add a single shared helper `generate_v4_signed_get_url(storage_client, bucket_name: str, blob_name: str, expiry_minutes: int = 15) -> str`:
- Uses `version="v4"`, `expiration=timedelta(minutes=expiry_minutes)`, `method="GET"`.
- Reuses the exact `creds = storage_client._credentials` / `hasattr(creds, "sign_bytes")` / `google_auth_requests.Request()` IAM `signBlob` fallback pattern from `routes/hardware_routes.py:59–66` (using `DEFAULT_SIGNER_SA = os.getenv("SIGNER_SA", os.getenv("INSTALLER_SIGNER_SA", "568985927038-compute@developer.gserviceaccount.com"))`).
- Optionally refactor `routes/hardware_routes.py` or keep it calling `generate_v4_signed_get_url` if safe, avoiding duplicated signing logic.

### 2.2 Authenticated Signed Photo URL Routes (`numista_backend/routes/photo_routes.py`)
Create `numista_backend/routes/photo_routes.py` (registered in `main.py` via `app.include_router(photo_router)`):
- **`POST /api/v1/photos/signed_url`** (`Depends(get_current_user)`):
  - Rejects anonymous (`firebase.sign_in_provider == "anonymous"`) and `dev_guest_uid` callers when `is_production_env()` is true (`403 Forbidden`).
  - Rate-limits via `routes/deps.py:100` `check_and_increment_rate_cap(caller_uid, "photo_signed_url", daily_limit=600, is_admin=is_admin)`.
  - Request body (`SignedPhotoUrlRequest`):
    - `urls: List[str]` (1 to 50 items max; rejects `> 50` with `400`).
  - For each `raw_url`:
    1. Builds `allowed_owners = {x for x in (caller_email, caller_uid) if x}` (strict `admin is True` may pass an optional `owner_hint` with `logger.warning` audit log).
    2. Validates via `parse_and_validate_storage_url(raw_url, allowed_owners)` — rejects unallowlisted buckets, double-encoding, `..` traversal, and cross-user paths with `403`.
    3. Mints a **15-minute** V4 signed GET URL via `generate_v4_signed_get_url(storage_client, bucket_name, blob_name, expiry_minutes=15)`.
  - Response:
    ```json
    {
      "status": "ok",
      "expires_in_seconds": 900,
      "signed_urls": { "<raw_url>": "<v4_signed_url>" }
    }
    ```
  - Error handling: never echoes bucket names, blob paths, or exception strings in `500` responses (`detail="Could not generate photo link."`).
- **Update `numista_backend/scripts/route_snapshot_baseline.json`** for `/api/v1/photos/signed_url`.

### 2.3 Flutter Upload & Expiring-Link Resolution (`numista_mobile/`)
1. **New `SignedPhotoUrlService`** (`numista_mobile/lib/services/signed_photo_url_service.dart`):
   - In-memory LRU/map cache keyed by canonical `gs://` or Storage URL, storing `(signedUrl, expiresAt)`.
   - Uses a **12-minute client refresh threshold** (3-minute safety buffer before the 15-minute server expiry).
   - Batches/resolves via `HttpAuthClient.post('/api/v1/photos/signed_url', body: {'urls': [...]})`.
   - Public reference URLs (`numista-reference-library`, `us_mint_coin_images`, Met CC0) bypass the endpoint untouched.
2. **Stop minting permanent `getDownloadURL()` links on new user coin photo uploads:**
   - Update `numista_mobile/lib/screens/coin_detail_screen.dart:4443–4460` (`_uploadOwnerPhoto` / owner photo upload): after `putData(...)`, store canonical `gs://${ref.bucket}/${ref.fullPath}` instead of `await ref.getDownloadURL()`.
   - Update `numista_mobile/lib/screens/my_collection_screen.dart:5028–5053` and `:5513–5520`: store canonical `gs://${ref.bucket}/${ref.fullPath}` instead of `getDownloadURL()`.
   - Update `numista_mobile/lib/storage_service.dart:184–185`: store `gs://${ref.bucket}/${ref.fullPath}` instead of `getDownloadURL()`.
   - Update photo display widgets (`coin_detail_screen.dart`, `my_collection_screen.dart`, `unified_coin_detail_screen.dart`) to resolve `gs://` (and owner `firebasestorage.googleapis.com` URLs) through `SignedPhotoUrlService.resolve(url)` before rendering `Image.network`.
   - Note: `beta_screenshot_service.dart` and `ticket_service.dart` (`support_screenshots/`) are support-ticket attachments (not coin photo links) and are out of scope unless requested.

### 2.4 Out of Scope (Follow-Up Requiring Explicit Owner `YES`)
- One-time migration/backfill script to strip existing `firebaseStorageDownloadTokens` from historical user coin objects in Firebase Storage and rewrite legacy `firebasestorage.googleapis.com` URLs in Firestore to `gs://...` URIs.

---

## 3. Verification & Exit Criteria (Rule 8)

Create `numista_backend/tests/test_expiring_photo_links.py`:
1. Unauthenticated / missing token → `401` (`test_default_deny_auth.py` also passes with updated `route_snapshot_baseline.json`).
2. Anonymous Firebase provider or `dev_guest_uid` in prod → `403`.
3. Owner requesting `gs://numista-uploads-studio-9101802118-8c9a8/users/{email}/coins/c1/obv.jpg` or `gs://studio-9101802118-8c9a8.firebasestorage.app/users/{uid}/coins/c1/obv.jpg` → `200`, `expires_in_seconds == 900`, `generate_signed_url` called with `version="v4"`, `method="GET"`, `expiration=timedelta(minutes=15)`.
4. Cross-user URL (`users/{other}/...`) or non-allowlisted bucket or `..` traversal / `%252F` double-encoding → `403`.
5. Batch > 50 URLs → `400`; empty list → `400`.
6. Cloud Run IAM `signBlob` fallback path (credentials without `sign_bytes`) passes `service_account_email` and `access_token` to `generate_signed_url`.
7. Forced signing exception → `500` with generic `detail == "Could not generate photo link."` (no bucket/path/exception leak).

Create `numista_mobile/test/services/signed_photo_url_service_test.dart`:
1. Caches resolved URLs and reuses cached URL before 12-minute refresh window.
2. Refreshes URL via API once past 12 minutes.
3. Passes public reference URLs through without calling the backend.

**Required commands (exit code 0):**
```powershell
cd numista_backend
.\.venv\Scripts\python.exe -m pytest tests/test_expiring_photo_links.py tests/test_coin_image_privacy.py tests/test_idor_fixes.py tests/test_default_deny_auth.py -q
cd ../numista_mobile
dart analyze lib/services/signed_photo_url_service.dart lib/screens/coin_detail_screen.dart lib/screens/my_collection_screen.dart lib/storage_service.dart
flutter test --no-pub test/services/signed_photo_url_service_test.dart
```

---

## 4. Verbatim Current Upload Call Sites

### 4.1 `numista_mobile/lib/screens/coin_detail_screen.dart:4443–4460`
```dart
      final refCompressed = FirebaseStorage.instance
          .ref('users/$userEmail/coins/${coin.id}/owner_photo_$photoId.$ext');
      await refCompressed.putData(uploadBytes, SettableMetadata(contentType: 'image/$ext'));
      final compressedUrl = await refCompressed.getDownloadURL();

      final refOriginal = FirebaseStorage.instance
          .ref('users/$userEmail/coins/${coin.id}/owner_photo_${photoId}_original.$ext');
      await refOriginal.putData(uploadBytes, SettableMetadata(contentType: 'image/$ext'));
      final originalUrl = await refOriginal.getDownloadURL();

      final photoMap = {
        'id': photoId,
        'url': compressedUrl,
        'original_url': originalUrl,
        'caption': '',
        'uploaded_at': DateTime.now().toIso8601String(),
      };
```

### 4.2 `numista_mobile/lib/screens/my_collection_screen.dart:5027–5053`
```dart
      final storagePath = 'users/$userEmail/coins/${_selectedCoinId!}/$side.$ext';
      final ref = FirebaseStorage.instance.ref(storagePath);

      final task = ref.putData(
        bytes,
        SettableMetadata(contentType: 'image/$ext'),
      );

      task.snapshotEvents.listen((snap) {
        final pct = snap.bytesTransferred / (snap.totalBytes == 0 ? 1 : snap.totalBytes);
        setProgress(pct);
      });

      final snap = await task;
      final url  = await snap.ref.getDownloadURL();

      // Use the currently authenticated user's Firestore path
      await FirebaseFirestore.instance
          .collection('users')
          .doc(userEmail)
          .collection('coins')
          .doc(_selectedCoinId!)
          .update({
        field: url,
        'scan_source': 'manual_upload',
        'scan_date': DateTime.now().toIso8601String(),
      });
```
