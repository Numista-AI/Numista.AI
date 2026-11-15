# Task 7 (v2) — Expiring User Photo Links (15-Minute V4 Signed URLs)

**Status:** PLAN ONLY — Ready for SAG / Gemini Review  
**Branch:** `p7-v8.9` (never touch `main`; no live deploy without Eric's typed `YES`)  
**Supersedes:** `PLAN_TASK7_EXPIRING_PHOTO_LINKS_v1.md`  
**Addresses:**
- `feedback_on_expiring_photo_links_plan.md` (94/100 → 100/100):
  1. `isOwnedStorageUrl` (`lib/utils/owned_storage_url.dart`) updated to admit allowlisted `gs://` URIs + explicit validate → resolve → render order (§2.3, §3).
  2. Firebase Storage token policy & `storage.rules` verification (§2.1, §2.3).
  3. 25ms coalescing batch window (up to 50 URLs/POST) + `Map<String, Future<String?>>` in-flight deduplication in `SignedPhotoUrlService` to prevent thundering-herd bursts on collection scroll (§2.3, §3).
- `Grok Review Task 7.docx` (96/100 → 100/100):
  - MF-1: Verbatim `hardware_routes.py:50–67` signing paste (§4.3) + Cloud Run `roles/iam.serviceAccountTokenCreator` confirmation (§2.1).
  - MF-2: Mixed `gs://` + legacy `firebasestorage.googleapis.com` URL resolution rule (reject/placeholder on validation failure, never silent passthrough) (§2.3).
  - MF-3: Client cache eviction + non-blocking `null` return on `403`/network failure so UI shows placeholder instead of infinite spinner (§2.3).

---

## 1. Current State & Security Gap (Verified in Code)

1. **Permanent Firebase Storage download URLs on upload:**
   - `numista_mobile/lib/screens/coin_detail_screen.dart:4443–4460`: calls `refCompressed.getDownloadURL()` and `refOriginal.getDownloadURL()`, persisting permanent `?alt=media&token=<uuid>` URLs into `owner_photos[].url` and `owner_photos[].original_url`.
   - `numista_mobile/lib/screens/my_collection_screen.dart:5028–5053` and `:5513–5520`: calls `snap.ref.getDownloadURL()`, `refCompressed.getDownloadURL()`, and `refOriginal.getDownloadURL()`, persisting permanent URLs into `image_url_obverse`, `image_url_reverse`, and `owner_photos`.
   - `numista_mobile/lib/storage_service.dart:184–185`: calls `ref.getDownloadURL()` during local capture sync.
   - Any leaked or shared Firebase download token URL grants **indefinite** unauthenticated read access.
2. **Existing 15-minute signed URL & validation patterns in repo:**
   - `numista_backend/routes/hardware_routes.py:50–67` already implements 15-minute V4 GCS Signed URLs (`timedelta(minutes=15)`) with dual support for local `serviceAccountKey.json` (`sign_bytes`) and Cloud Run IAM `signBlob` (`service_account_email` + `access_token`).
   - `numista_backend/services/coin_image_service.py` (from Task 6) already implements strict bucket allowlisting (`ALLOWED_IMAGE_BUCKETS`), single-pass URL-decoding, traversal rejection, and `users/{uid|email}/` owner-prefix validation (`parse_and_validate_storage_url`).
   - `numista_backend/storage.rules:9–12` enforces `allow read, write: if request.auth != null && request.auth.token.email == email;` on `/users/{email}/{allPaths=**}`, blocking unauthenticated Firebase SDK reads.
3. **Reference/Catalog assets out of scope:**
   - Public catalog images (`numista-reference-library`, `us_mint_coin_images`, Met CC0) are public reference assets and remain untouched.

---

## 2. Implementation Plan

### 2.1 Shared V4 Signed-GET Helper & Token Hygiene (`numista_backend/services/coin_image_service.py`)
Add `generate_v4_signed_get_url(storage_client, bucket_name: str, blob_name: str, expiry_minutes: int = 15) -> str`:
- Uses `version="v4"`, `expiration=timedelta(minutes=expiry_minutes)`, `method="GET"`.
- Reuses the exact `creds = storage_client._credentials` / `hasattr(creds, "sign_bytes")` / `google_auth_requests.Request()` IAM `signBlob` fallback pattern from `routes/hardware_routes.py:59–66` (using `DEFAULT_SIGNER_SA = os.getenv("SIGNER_SA", os.getenv("INSTALLER_SIGNER_SA", "568985927038-compute@developer.gserviceaccount.com"))`).
- **IAM Confirmation (MF-1):** In production, the Cloud Run runtime service account holds `roles/iam.serviceAccountTokenCreator` on `DEFAULT_SIGNER_SA` so the `signBlob` path succeeds without a local private key file.
- **Upload Token Hygiene:** Because `putData()` via the Firebase Storage client SDK can still attach an auto-generated `firebaseStorageDownloadTokens` metadata UUID unless cleared, `POST /api/v1/photos/signed_url` (or an optional post-upload hook) and backend GCS uploads (`_upload_to_gcs`) do not rely on Firebase download tokens, and `storage.rules:9–12` blocks unauthenticated SDK reads. Note: when `POST /api/v1/photos/signed_url` signs an object whose `blob.metadata` contains `firebaseStorageDownloadTokens` on a newly uploaded path, it may optionally clear that token on explicit user-triggered revocation or via the deferred backfill (§2.4).

### 2.2 Authenticated Signed Photo URL Routes (`numista_backend/routes/photo_routes.py`)
Create `numista_backend/routes/photo_routes.py` (registered in `main.py` via `app.include_router(photo_router)`):
- **`POST /api/v1/photos/signed_url`** (`Depends(get_current_user)`):
  - Rejects anonymous (`firebase.sign_in_provider == "anonymous"`) and `dev_guest_uid` callers when `is_production_env()` is true (`403 Forbidden`).
  - Rate-limits via `routes/deps.py:100` `check_and_increment_rate_cap(caller_uid, "photo_signed_url", daily_limit=600, is_admin=is_admin)`.
  - Request body (`SignedPhotoUrlRequest`):
    - `urls: List[str]` (1 to 50 items max; rejects empty or `> 50` with `400`).
  - For each `raw_url`:
    1. Builds `allowed_owners = {x for x in (caller_email, caller_uid) if x}` (strict `admin is True` may pass an optional `owner_hint` with `logger.warning` audit log).
    2. Validates via `parse_and_validate_storage_url(raw_url, allowed_owners)` — rejects unallowlisted buckets, double-encoding, `..` traversal, and cross-user paths with `403`.
    3. Mints a **15-minute** V4 signed GET URL via `generate_v4_signed_get_url(storage_client, bucket_name, blob_name, expiry_minutes=15)`.
    4. **Batch failure semantics:** If `len(urls) == 1` or *all* items fail validation, raise `403 Forbidden`; if a multi-item batch has both valid and invalid items, return `signed_urls` for the valid items and omit invalid keys (recording `"forbidden"` in `errors`) so one corrupted URL does not break an entire collection grid.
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

### 2.3 Flutter Upload, Guard Compatibility, Coalescing & Resolution (`numista_mobile/`)
1. **Update `isOwnedStorageUrl` (`numista_mobile/lib/utils/owned_storage_url.dart:1–53`):**
   - Admit allowlisted `gs://` URIs (`gs://numista-uploads-studio-9101802118-8c9a8/...` and `gs://studio-9101802118-8c9a8.firebasestorage.app/...`) using the same dot-segment / `%2e` / `%5c` / backslash traversal guards as HTTPS URLs, so `unified_coin_detail_screen.dart` and other screens do not reject newly stored `gs://` URIs.
   - **Exact order of operations in `unified_coin_detail_screen.dart` and photo widgets:**
     1. Validate raw URL/URI with `isOwnedStorageUrl(rawUrl)` (or public catalog guard).
     2. If `gs://` or private `firebasestorage.googleapis.com` user URL, resolve to a 15-minute `https://` signed URL via `UnifiedCoinDetailDeps.resolvePhotoUrl` (defaulting in production to `SignedPhotoUrlService.resolve(rawUrl)`, and injectable for offline widget tests like `unified_coin_detail_screen_test.dart` Test 12).
     3. Render `Image.network(signedHttpsUrl)` (or placeholder if `resolve` returns `null`).
2. **New `SignedPhotoUrlService` (`numista_mobile/lib/services/signed_photo_url_service.dart`):**
   - **Cache & 12-minute refresh buffer:** In-memory cache keyed by canonical `gs://` or Storage URL storing `(signedUrl, expiresAt)`, refreshing any entry within 3 minutes of its 15-minute expiry (12-minute effective client TTL).
   - **Thundering-herd prevention (coalescing + in-flight deduplication):**
     - Maintains `Map<String, Future<String?>> _inFlight` so concurrent `resolve(url)` calls for the same URL share one `Future`.
     - Maintains a pending batch queue with a **25ms coalescing timer** (flushing immediately if the queue reaches 50 URLs) so mounting 30+ cards in `my_collection_screen.dart` fires **1** batched `POST /api/v1/photos/signed_url` instead of 30 single-item requests.
   - **Mixed URL resolution during rollout (MF-2):** Accepts both new `gs://` URIs and legacy `firebasestorage.googleapis.com` download URLs, sending both through `POST /api/v1/photos/signed_url`. Only URLs that pass `parse_and_validate_storage_url` on the backend are re-signed; URLs that fail validation return `null` (rendered as a broken-image placeholder, **never** silently passed through). Public reference URLs (`numista-reference-library`, `us_mint_coin_images`, Met CC0) bypass the endpoint untouched.
   - **Error & cache eviction (MF-3):** On `403` or network/timeout failure, evict the cached and `_inFlight` entry for that URL and return `null` (non-blocking) so the UI renders a placeholder instead of an infinite spinner.
3. **Stop minting permanent `getDownloadURL()` links on new user coin photo uploads:**
   - `numista_mobile/lib/screens/coin_detail_screen.dart:4443–4460`: after `putData(...)`, store canonical `gs://${ref.bucket}/${ref.fullPath}` instead of `await ref.getDownloadURL()`.
   - `numista_mobile/lib/screens/my_collection_screen.dart:5028–5053` and `:5513–5520`: store canonical `gs://${ref.bucket}/${ref.fullPath}` instead of `getDownloadURL()`.
   - `numista_mobile/lib/storage_service.dart:184–185`: store `gs://${ref.bucket}/${ref.fullPath}` instead of `getDownloadURL()`.
   - `beta_screenshot_service.dart` and `ticket_service.dart` (`support_screenshots/`) are support-ticket attachments (not coin photo links) and remain out of scope.

### 2.4 Out of Scope (Follow-Up Requiring Explicit Owner `YES`)
- One-time migration/backfill script to strip existing `firebaseStorageDownloadTokens` from historical user coin objects in Firebase Storage and rewrite legacy `firebasestorage.googleapis.com` URLs in Firestore to `gs://...` URIs.

---

## 3. Verification & Exit Criteria (Rule 8)

Create `numista_backend/tests/test_expiring_photo_links.py`:
1. Unauthenticated / missing token → `401` (`test_default_deny_auth.py` passes with updated `route_snapshot_baseline.json`).
2. Anonymous Firebase provider or `dev_guest_uid` in prod → `403`.
3. Owner requesting `gs://numista-uploads-studio-9101802118-8c9a8/users/{email}/coins/c1/obv.jpg` or `gs://studio-9101802118-8c9a8.firebasestorage.app/users/{uid}/coins/c1/obv.jpg` → `200`, `expires_in_seconds == 900`, `generate_signed_url` called with `version="v4"`, `method="GET"`, `expiration=timedelta(minutes=15)`.
4. Cross-user URL (`users/{other}/...`) or non-allowlisted bucket or `..` traversal / `%252F` double-encoding → `403`.
5. Batch `> 50` URLs → `400`; empty list → `400`.
6. Cloud Run IAM `signBlob` fallback path (credentials without `sign_bytes`) passes `service_account_email` and `access_token` to `generate_signed_url`.
7. Forced signing exception → `500` with generic `detail == "Could not generate photo link."` (no bucket/path/exception leak).

Create/update Flutter tests (`numista_mobile/test/services/signed_photo_url_service_test.dart` and `owned_storage_url` tests):
1. `isOwnedStorageUrl` accepts allowlisted `gs://` URIs and rejects unallowlisted `gs://` buckets or `..` traversal.
2. `SignedPhotoUrlService` caches resolved URLs and reuses cached URL before 12-minute refresh window.
3. Refreshes URL via API once past 12 minutes.
4. Coalesces 10 simultaneous `resolve()` calls within 25ms into **1** batched HTTP POST, deduplicates identical URLs in-flight, and returns `null` (evicting cache) on `403`/network failure.
5. Passes public reference URLs through without calling the backend.

**Required commands (exit code 0):**
```powershell
cd numista_backend
.\.venv\Scripts\python.exe -m pytest tests/test_expiring_photo_links.py tests/test_coin_image_privacy.py tests/test_idor_fixes.py tests/test_default_deny_auth.py -q
cd ../numista_mobile
dart analyze lib/utils/owned_storage_url.dart lib/services/signed_photo_url_service.dart lib/screens/coin_detail_screen.dart lib/screens/my_collection_screen.dart lib/screens/unified_coin_detail_screen.dart lib/storage_service.dart
flutter test --no-pub test/services/signed_photo_url_service_test.dart test/screens/unified_coin_detail_screen_test.dart
```

---

## 4. Verbatim Live Code Pastes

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

### 4.3 `numista_backend/routes/hardware_routes.py:50–67` (MF-1 Signing Helper Pattern)
```python
        sign_kwargs: Dict[str, Any] = {
            "version": "v4",
            "expiration": timedelta(minutes=SIGNED_URL_EXPIRY_MINUTES),
            "method": "GET",
            "response_disposition": 'attachment; filename="NumistaAgentSetup.exe"',
            "response_type": "application/octet-stream",
        }

        # Support both local serviceAccountKey.json signing and Cloud Run IAM signBlob
        creds = storage_client._credentials
        if not hasattr(creds, "sign_bytes"):
            auth_req = google_auth_requests.Request()
            creds.refresh(auth_req)
            sa_email = getattr(creds, "service_account_email", None) or DEFAULT_SIGNER_SA
            sign_kwargs["service_account_email"] = sa_email
            sign_kwargs["access_token"] = creds.token

        signed_url = blob.generate_signed_url(**sign_kwargs)
```
