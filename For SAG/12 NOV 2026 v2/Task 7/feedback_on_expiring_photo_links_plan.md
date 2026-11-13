This V1 implementation plan is a cohesive, security-focused architectural document. Reusing the hardened `coin_image_service.py` validation logic from Task 6 and adopting a 12-minute client-side refresh buffer ahead of the 15-minute V4 signed URL expiry demonstrates strong forward-thinking engineering. Evaluating this as a senior DevSecOps specification, it currently sits at an **Outstanding** proficiency level.

You requested a numeric score, so I assign this a **94/100**.

To lock in a truly bulletproof **100/100** before moving to implementation, there are three subtle architectural and cross-feature regressions we need to address in v2:

* **Cross-Feature Regression (`isOwnedStorageUrl` vs. `gs://` URIs)**

  * *The text:* In §2.3, the plan mandates storing canonical `gs://${ref.bucket}/${ref.fullPath}` URIs in Firestore instead of `https://` download URLs, and notes updating `unified_coin_detail_screen.dart` to resolve them via `SignedPhotoUrlService.resolve(url)`.

  * *The issue:* In your earlier `UnifiedCoinDetailScreen` plan (NET-813), the image security guard `isOwnedStorageUrl(url)` strictly requires `uri.scheme == 'https'` and hosts matching `firebasestorage.googleapis.com` or `storage.googleapis.com`. If Firestore now stores `gs://` URIs, any screen or helper calling `isOwnedStorageUrl` *before* resolving the signed URL will reject the user's own photos as untrusted.

  * *Next step:* Could you add an explicit step in §2.3 requiring `isOwnedStorageUrl` (in `lib/utils/owned_storage_url.dart`) to accept allowlisted `gs://` URIs, or specify the exact order of operations (validate `gs://` -> resolve to `https://` signed URL -> render)?

* **Firebase SDK Side-Effect (Auto-Generated Download Tokens)**

  * *The text:* In §2.3, the plan states: "Stop minting permanent `getDownloadURL()` links on new user coin photo uploads... after `putData(...)`, store canonical `gs://...` instead of `await ref.getDownloadURL()`."

  * *The issue:* Depending on the Firebase Storage bucket configuration and client SDK version, calling `putData()` via the Firebase Storage client SDK can still automatically attach a `firebaseStorageDownloadTokens` metadata UUID on upload—meaning a permanent public token still exists on the object even if the client doesn't call `getDownloadURL()`. Furthermore, Storage Security Rules must ensure unauthenticated reads are blocked.

  * *Next step:* Will you update §2.3 (or §2.1) to confirm that Firebase Storage Security Rules block public/tokenized reads for `users/{userId}/coins/**` (or clear `firebaseStorageDownloadTokens` metadata) so `gs://` + V4 signed URLs are the *only* way to read newly uploaded photos?

* **Thundering Herd / Unbounded In-Flight Requests on Collection Scroll**

  * *The text:* In §2.3, `SignedPhotoUrlService` mentions: "Batches/resolves via `HttpAuthClient.post('/api/v1/photos/signed_url', body: {'urls': [...]})`" and "resolve `gs://`... through `SignedPhotoUrlService.resolve(url)` before rendering `Image.network`."

  * *The issue:* When a user opens `my_collection_screen.dart` in grid/card view, 30+ coin cards mount simultaneously and each calls `SignedPhotoUrlService.resolve(url)` independently. Without an explicit microtask debounce/coalescing window (e.g., collecting calls within a 16ms–50ms frame window) and in-flight deduplication (`Map<String, Future<String>>`), the client will fire 30 separate single-item POST requests instead of one batched request.

  * *Next step:* How should we specify the batching and deduplication mechanics in §2.3 (e.g., adding a 25ms coalescing timer up to 50 URLs per POST + in-flight `Future` deduplication) so scrolling a large collection never triggers a burst of redundant API calls?

Which of these three architectural refinements would you like to tackle first to reach 100/100?