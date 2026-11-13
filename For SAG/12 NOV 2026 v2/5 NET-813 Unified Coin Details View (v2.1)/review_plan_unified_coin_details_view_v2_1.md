# REVIEW & AUDIT: PLAN NET-813 — Unified Coin Details View (v2.1)

**Reviewer:** Gemini (Architecture & Implementation Audit)  
**To:** Founder Eric, AG CoS, Grok Bot CoS, Stand Alone Grok (SAG)  
**Target Document:** `PLAN_UNIFIED-COIN-DETAILS-VIEW_v2.1.md`  
**Code Baseline Pin:** `4d17ca5ef1f73c0e5f5c9dca3a96f00ab9a15235` (`p7-v8.9`) / Catalog Baseline `b0b05808` (`cc815522`)  
**Date:** 13 November 2026  
**Assigned Score:** **92 / 100 (HOLD — 3 Points Below ≥ 95 Gate; 4 Surgical Fixes Required for 100/100)**

---

## 1. Executive Scorecard & Decision Matrix

| Audit Dimension | Weight | Score | Status | Key Findings |
| :--- | :--- | :--- | :--- | :--- |
| **1. SAG-54 Must-Fix Closeout (MF-1..MF-7b)** | 25 | 23.5 / 25 | PASS | MF-1 (`onLaunchUrl`/`onImageLoad` in `UnifiedCoinDetailDeps`), MF-2 (top-level `resolveParentIndex` + `legacyOpen` across all 5 call sites), MF-3 (`_matchLawKey` ported verbatim + no HTTP client), MF-6 (preview-only delete + portable `awk` revert), and MF-7a/7b (`cpgRetail > 0` mapping + default `features.json = false`) are resolved. |
| **2. Real Bucket & Image Security Consistency (`isOwnedStorageUrl` & `_approvedCatalogHosts`)** | 20 | 16 / 20 | FAIL | **Critical Bucket Conflict in §7.4 & Test 12:** `isOwnedStorageUrl` in §7.4 hardcodes fabricated bucket names (`numista-vault.appspot.com`, `numista-ai-user-uploads`, `numista-public-catalog`) that were explicitly rejected as non-existent in Tasks 2 & 4 (`NET-780c` and `NET-814`), while **rejecting** the real project bucket `studio-9101802118-8c9a8.firebasestorage.app` (`firebase_options.dart:55`)! Also, `_approvedCatalogHosts` in §4.2 omits `storage.googleapis.com` (`us_mint_coin_images` / `numista-reference-library` / `numista-uploads-studio-9101802118-8c9a8/reference/`), which caused `PublicCoinProjection.fromCoinModel(..., referenceImageUrl: refPhoto).toSyntheticCoinModel()` in Test 12 to pass only if `_selectHeroImageUrl` uses a different check. |
| **3. Call-Site Reconciliation & Virtual-Child Navigation** | 20 | 19.5 / 20 | PASS | All 5 collection call sites (`:2736`, `:2751–2783`, `:3041–3045`, `:3117–3124`) and the public catalog entry (`:810`) are cleanly wired with `resolveParentIndex` and `legacyOpen`. One state-update detail: `_stepNavigation` in §3.2 updates `_currentCoin` from `cachedCoinsDocs` without calling `_loadCurrentDoc()`, which is fine for cached docs. |
| **4. Rich-Content Sandbox, WCAG AAA Contrast & Privacy Matrix** | 15 | 14.5 / 15 | PASS | Header contrast (`#FFFFFF` on `#0B1A2E` = 16.15:1 light; `#F8FAFC` on `#0F172A` = 16.12:1 dark) and `getSandboxedMarkdownStyleSheet` fix the white-on-white defect. Minor issue: in §3.2 `build()`, `Image.network(heroUrl)` in `testWidgets` will throw an HTTP 400 network exception in `flutter_test` during Tests 12 unless `errorBuilder: (_, __, ___) => const SizedBox.shrink()` is provided on `Image.network`! |
| **5. Widget Specification Completeness (`build()` vs Tests 8, 10, 13)** | 10 | 8.5 / 10 | WARN | In §3.2 `build()`, the Legislation tab and `"Not Recorded"` fallback are left as a 2-line code comment (`// TabBar includes Tab(text: 'Overview'), Tab(text: 'Financials'), Tab(text: 'Legislation')`), whereas Tests 8, 10, and 13 tap `find.text('Legislation')` and assert `find.text('Not Recorded')`, `find.text('122 Stat. 5038...')`, and `find.text('Founding legislation details pending verification.')`. Writing the actual tab/fallback widgets in §3.2 `build()` makes §3.2 self-contained and compilable against Tests 8, 10, and 13. |
| **6. Git Rollback, Preview Gate & Document Hygiene** | 10 | 10 / 10 | PASS | Portable `awk` reverse-order `git revert` in §9.2, preview-only deletion (`pr-net813`) in §9.1, and `features.json` kill-switch in §9.3 are solid. (Minor: add `v2.1` bullet to §12). |
| **TOTAL** | **100** | **92 / 100** | **HOLD (Needs 4 Surgical Fixes for 100/100)** | **Align `isOwnedStorageUrl` (§7.4) with real project buckets from `NET-780c` and complete the §3.2 `build()` implementation for Tests 8, 10, 12, and 13.** |

---

## 2. What v2.1 Gets Right (Keep As-Is)

1. **Unified Dependency Contract (`UnifiedCoinDetailDeps` in §9.4, MF-1, G2, G3):**
   - Extracting `CoinDocStore`, `DetailClock`, `LawsFetcher`, `UrlLauncherHook`, and `ImageLoadRecorder` into `numista_mobile/lib/screens/unified_coin_detail_deps.dart` gives production (`CachedCoinDocStore`, `SystemDetailClock`) and tests (`CountingCoinDocStore`, `ManualClock`) a single clean boundary with zero Firestore reads/writes in production.
2. **All Six Entry Points Wired with Fail-Closed Kill-Switch (`UnifiedDetailsGate` in §3.1, §3.4, §4.1, §9.3, MF-2, G5):**
   - Routing all five `my_collection_screen.dart` call sites and `catalog_browse_screen.dart:810` through `UnifiedCoinDetailScreen.show` / `showPublic` with `legacyOpen:` and `resolveParentIndex(docs, ...)` guarantees an instant, zero-regression fallback when `assets/config/features.json` is `false` or absent.
3. **Verbatim `_matchLawKey` & 4.0-Second Watchdog Timer (§6.1–§6.5, MF-3, D4):**
   - Porting `_matchLawKey(CoinModel)` verbatim from `4d17ca5e:coin_detail_screen.dart:3030–3068`, checking `_kDefaultLaws` / `checked_legislation_manifest.json` first, and guarding `deps.lawsFetcher` with a 250ms periodic watchdog against `deps.clock.now` makes offline and timeout behavior deterministic.
4. **High-Contrast Header & Sandboxed Markdown (§7.1–§7.3, §8.1):**
   - Replacing `_kDark(context)` (`#F4F4F2` in light mode) with `#0B1A2E` (light) / `#0F172A` (dark) raises header contrast from 1.10:1 to **>16:1 (WCAG AAA)**, and `getSandboxedMarkdownStyleSheet` + `sanitizeNotesText` eliminate the white-on-white bold text bug and strip inline images/links.

---

## 3. Detailed Findings: Why the Plan Scored 92/100 (The 8-Point Gap)

### Finding 1 (-4.0 pts — CRITICAL CROSS-PLAN CONFLICT): §7.4 `isOwnedStorageUrl` Uses Fabricated Buckets and Rejects Real User Photos!
Look at `isOwnedStorageUrl` in **§7.4**:
```dart
bool isOwnedStorageUrl(String? url) {
  if (url == null || url.trim().isEmpty) return false;
  final uri = Uri.tryParse(url.trim());
  if (uri == null || uri.scheme != 'https') return false;
  final host = uri.host.toLowerCase();

  if (host == 'firebasestorage.googleapis.com') {
    return uri.path.startsWith('/v0/b/numista-vault.appspot.com/') ||
           uri.path.startsWith('/v0/b/numista-ai-user-uploads/');
  }
  if (host == 'storage.googleapis.com') {
    return uri.path.startsWith('/numista-reference-library/') ||
           uri.path.startsWith('/numista-public-catalog/');
  }
  return false;
}
```
This directly contradicts the verified ground truth established in **Task 2 (`FAILFIX_PLAN_NET-780c_IMAGES_v2.3.md` §2.B & §3.A)** and **Task 4 (`PLAN_SOFT404-PUBLIC-CATALOG-PRICING_v2.0.md` §6.4)**:
1. `numista-vault.appspot.com`, `numista-ai-user-uploads`, and `numista-public-catalog` **do not exist**! As proven in `4d17ca5e:numista_mobile/lib/firebase_options.dart:55`, the real Firebase Storage bucket is **`studio-9101802118-8c9a8.firebasestorage.app`**, and the real GCS buckets are **`us_mint_coin_images`**, **`numista-reference-library`**, **`studio-9101802118-8c9a8-uploads`**, and **`numista-uploads-studio-9101802118-8c9a8`**.
2. Even worse, if NET-813 defines its own broken `isOwnedStorageUrl` with fake buckets, **every real user-uploaded photo in production (`https://firebasestorage.googleapis.com/v0/b/studio-9101802118-8c9a8.firebasestorage.app/o/users%2F...`) and every US Mint Tier-1 image (`https://storage.googleapis.com/us_mint_coin_images/...`) will be rejected as unowned!**
3. Instead of reinventing a conflicting copy of `isOwnedStorageUrl`, NET-813 should reuse the exact hardened `isOwnedStorageUrl` from `numista_mobile/lib/utils/owned_storage_url.dart` (from `NET-780c` §3.A), and update `userPhoto` in **§10 Test 12** from the fabricated `numista-vault.appspot.com` to the real bucket `https://firebasestorage.googleapis.com/v0/b/studio-9101802118-8c9a8.firebasestorage.app/o/users%2Fuser1%2Fphoto.jpg?alt=media`.
4. Additionally, in **§4.2** (`PublicCoinProjection._approvedCatalogHosts`), add `'storage.googleapis.com'` (gated to `us_mint_coin_images`, `numista-reference-library`, and `numista-uploads-studio-9101802118-8c9a8/reference/`) alongside `'images.metmuseum.org'`, `'numismatics.org'`, `'thumb.wikimedia.org'`, and `'upload.wikimedia.org'` so `_selectHeroImageUrl` works seamlessly for both Met/Wikimedia catalog URLs and GCS reference library URLs (like `refPhoto = 'https://storage.googleapis.com/numista-reference-library/morgan.jpg'` in Test 12!).

### Finding 2 (-2.0 pts — INCOMPLETE WIDGET CODE IN §3.2): `_selectHeroImageUrl`, `_showValues`, `Not Recorded`, and `Legislation` Tab Are Referenced or Tested in §10 But Omitted From §3.2 `build()`
Look at `_UnifiedCoinDetailScreenState` in **§3.2**:
1. `bool _showValues = false;` is mutated in `build()` (`onPressed: () => setState(() => _showValues = !_showValues)`), but `bool _showValues = false;` is never declared as a field on `_UnifiedCoinDetailScreenState`!
2. `_selectHeroImageUrl(coin)` and `_launchEbaySearch(coin!)` are called in `build()`, but neither helper method is defined in `_UnifiedCoinDetailScreenState`!
3. At the bottom of `build()` in §3.2, the plan has only a comment:
   ```dart
   // TabBar includes Tab(text: 'Overview'), Tab(text: 'Financials'), Tab(text: 'Legislation')
   // Tapping 'Legislation' runs _matchLawKey() + _kDefaultLaws/manifest + _deps.lawsFetcher.
   ```
   Yet in **§10**:
   - **Test 8** and **Test 13** execute `await tester.tap(find.text('Legislation'));` and assert `find.text('America’s Beautiful National Parks Quarter Dollar Coin Act of 2008')`, `find.text('122 Stat. 5038 (31 U.S.C. § 5112(t))')`, and `find.text('Founding legislation details pending verification.')`.
   - **Test 10** asserts `expect(find.text('Not Recorded'), findsAtLeastNWidgets(1));`, which is never rendered anywhere in §3.2 `build()`!
   Including the concrete fields (`bool _showValues = false;`, `bool _showLegislation = false;`, `Map<String, dynamic>? _laws;`), `_selectHeroImageUrl`, `"Not Recorded"` composition/weight/diameter text, and the `'Legislation'` button/tab handler in §3.2 makes the widget implementation 100% self-contained so Tests 1–16 all compile and pass without guesswork.

### Finding 3 (-1.5 pts — TEST RUNTIME CRASH ON `Image.network` IN `flutter_test`): Missing `errorBuilder` on `Image.network` in §3.2 `build()`
In **§3.2 `build()`**:
```dart
        if (heroUrl != null)
          Builder(builder: (_) {
            _deps.onImageLoad?.call(heroUrl);
            return Image.network(heroUrl, key: const Key('hero_coin_image'));
          }),
```
In Flutter's `testWidgets` environment, `HttpClient` always returns HTTP 400 for all network requests (`Image.network`). When `Image.network` has **no `errorBuilder`** (unlike `NET-780c` §3.C.2 which includes `errorBuilder: (context, error, stackTrace) => _buildPlaceholder()`), the failed image stream throws an unhandled `NetworkImageLoadException` during `await tester.pumpAndSettle()` in **Test 12**, causing `testWidgets` to **fail immediately**! Adding `errorBuilder: (_, __, ___) => const SizedBox.shrink()` to `Image.network` in §3.2 allows `find.byKey(const Key('hero_coin_image'))` to inspect `(heroImage.image as NetworkImage).url` while gracefully swallowing the synthetic 400 response in headless widget tests.

### Finding 4 (-0.5 pts): Missing File Manifest Table & v2.1 Entry in §12
- While §9.4 mentions *"Manifest addition: `numista_mobile/lib/screens/unified_coin_detail_deps.dart`"*, there is no consolidated File Manifest table in §11, and §12 (`Handoff Integrity & Authorship`) stops at `v2.0 Author` without a `v2.1 Author` entry or current `2026-11-12 / 2026-11-13` filing DTG.

---

## 4. Detailed Instructions Required to Achieve 100 / 100

Apply the following **4 surgical edits** to `PLAN_UNIFIED-COIN-DETAILS-VIEW_v2.1.md` to bring the plan to **100 / 100**:

### Fix 1: Replace Fabricated Buckets in §7.4 `isOwnedStorageUrl` & Test 12 with Real Project Buckets (Closes Finding 1)
1. In **§7.4**, replace the fabricated bucket check with the real project buckets verified in `4d17ca5e:numista_mobile/lib/firebase_options.dart:55` and `canonical_mint_asset_service.dart:37–55` (matching `NET-780c` §3.A):

```dart
<<<<
bool isOwnedStorageUrl(String? url) {
  if (url == null || url.trim().isEmpty) return false;
  final uri = Uri.tryParse(url.trim());
  if (uri == null || uri.scheme != 'https') return false;
  final host = uri.host.toLowerCase();

  if (host == 'firebasestorage.googleapis.com') {
    return uri.path.startsWith('/v0/b/numista-vault.appspot.com/') ||
           uri.path.startsWith('/v0/b/numista-ai-user-uploads/');
  }
  if (host == 'storage.googleapis.com') {
    return uri.path.startsWith('/numista-reference-library/') ||
           uri.path.startsWith('/numista-public-catalog/');
  }
  return false;
}
====
bool isOwnedStorageUrl(String? url) {
  if (url == null) return false;
  final trimmed = url.trim();
  if (trimmed.isEmpty || trimmed.contains(r'\')) return false;
  final lower = trimmed.toLowerCase();
  if (lower.contains('%2e') || lower.contains('%5c') || lower.contains('%2f.')) return false;
  if (trimmed.split(RegExp(r'[?#]')).first.split('/').any((p) => p == '.' || p == '..')) return false;

  final uri = Uri.tryParse(trimmed);
  if (uri == null || uri.scheme != 'https' || uri.userInfo.isNotEmpty || uri.hasPort) return false;
  final host = uri.host.toLowerCase();
  final segs = uri.pathSegments;
  if (segs.isEmpty || segs.expand((p) => p.split('/')).any((p) => p.isEmpty || p == '.' || p == '..')) {
    return false;
  }

  if (host == 'firebasestorage.googleapis.com') {
    return segs.length >= 5 &&
        segs[0] == 'v0' &&
        segs[1] == 'b' &&
        segs[2] == 'studio-9101802118-8c9a8.firebasestorage.app' &&
        segs[3] == 'o';
  }
  if (host == 'storage.googleapis.com') {
    const roots = {
      'us_mint_coin_images',
      'numista-reference-library',
      'studio-9101802118-8c9a8-uploads',
      'numista-uploads-studio-9101802118-8c9a8',
      'studio-9101802118-8c9a8.firebasestorage.app',
    };
    return segs.length >= 2 && roots.contains(segs.first);
  }
  return false;
}
>>>>
```

2. In **§10 Test 12**, update `userPhoto` to use the real Firebase Storage bucket (`studio-9101802118-8c9a8.firebasestorage.app`):
```dart
<<<<
    const userPhoto = 'https://firebasestorage.googleapis.com/v0/b/numista-vault.appspot.com/o/users%2Fuser1%2Fphoto.jpg?alt=media';
====
    const userPhoto = 'https://firebasestorage.googleapis.com/v0/b/studio-9101802118-8c9a8.firebasestorage.app/o/users%2Fuser1%2Fphoto.jpg?alt=media';
>>>>
```

---

### Fix 2: Make `_UnifiedCoinDetailScreenState` in §3.2 Complete & Self-Contained (Closes Finding 2 & Finding 3)
In **§3.2**, add the missing state fields (`_showValues`, `_showLegislation`, `_laws`), `_selectHeroImageUrl`, `_openLegislationTab`, `"Not Recorded"` rendering, and `errorBuilder` on `Image.network` so `_UnifiedCoinDetailScreenState` compiles and passes all 16 tests in §10 directly:

```dart
  bool _showValues = false;
  bool _showLegislation = false;
  Map<String, dynamic>? _laws;

  String? _selectHeroImageUrl(CoinModel? coin) {
    if (widget.publicProjection != null) {
      final url = widget.publicProjection!.primaryImageUrl;
      if (url != null &&
          (PublicCoinProjection.isApprovedCatalogHostUrl(url) || isOwnedStorageUrl(url))) {
        return url;
      }
      return null;
    }
    final obv = coin?.imageUrlObverse ?? '';
    return isOwnedStorageUrl(obv) ? obv : null;
  }

  void _openLegislationTab(CoinModel? coin) {
    setState(() {
      _showLegislation = true;
      _lawsTimedOut = false;
      _laws = null;
    });
    final key = widget.publicProjection?.legislationKey ?? (coin != null ? _matchLawKey(coin) : null);
    if (key != null && _kCheckedLegislationManifest.containsKey(key)) {
      setState(() => _laws = _kCheckedLegislationManifest[key]);
      return;
    }
    _fetchLawsOnline(key ?? 'unlisted');
  }
```
And in `build(BuildContext context)` in **§3.2**:
1. Add `errorBuilder: (_, __, ___) => const SizedBox.shrink()` to `Image.network(heroUrl, key: const Key('hero_coin_image'), errorBuilder: (_, __, ___) => const SizedBox.shrink())`.
2. Render composition/weight/diameter fallback (`Text((coin?.metalContent.isNotEmpty ?? false) ? coin!.metalContent : 'Not Recorded')`) so Test 10 passes.
3. Render `TextButton(onPressed: () => _openLegislationTab(coin), child: const Text('Legislation'))` and, when `_showLegislation` is true, render `_laws!['title']` and `_laws!['statute_citation']` (if `_laws != null`) or `const Text('Founding legislation details pending verification.')` (if `_lawsTimedOut`), so Tests 8 and 13 pass directly.

---

### Fix 3: Add `isApprovedCatalogHostUrl` Helper on `PublicCoinProjection` (§4.2)
In **§4.2**, expose a static helper `PublicCoinProjection.isApprovedCatalogHostUrl(String url)` checking `_approvedCatalogHosts` (`'images.metmuseum.org'`, `'numismatics.org'`, `'thumb.wikimedia.org'`, `'upload.wikimedia.org'`) over HTTPS with no `userInfo` or port, so `_selectHeroImageUrl` in §3.2 can validate both Met/Wikimedia catalog URLs (Test 15) and `isOwnedStorageUrl` reference library URLs (Test 12).

---

### Fix 4: Add Consolidated File Manifest Table in §11 & v2.1 Entry in §12 (Closes Finding 4)
1. Add a concise **§11.4 File Manifest** table listing all modified and new files:
   - `numista_mobile/pubspec.yaml` (Modified — adds `- assets/catalog/` and `- assets/config/`)
   - `numista_mobile/assets/config/features.json` (New — `{"unified_details_view_v1": false}`)
   - `numista_mobile/assets/data/checked_legislation_manifest.json` (New — offline legislation manifest)
   - `numista_mobile/lib/screens/unified_coin_detail_deps.dart` (New — shared dependency contracts)
   - `numista_mobile/lib/screens/unified_coin_detail_screen.dart` (New — `UnifiedCoinDetailScreen`, `PublicCoinProjection`, `UnifiedDetailsGate`, `resolveParentIndex`)
   - `numista_mobile/lib/screens/my_collection_screen.dart` (Modified — wires call sites 1–5 with `legacyOpen`)
   - `numista_mobile/lib/screens/catalog/catalog_browse_screen.dart` (Modified — wires `_showItemDetailModal` at `:810` with `legacyOpen`)
   - `numista_mobile/test/screens/unified_coin_detail_screen_test.dart` (New — Tests 1–16)
2. Prepend a **v2.1 Author** bullet to **§12** with the current filing date (`2026-11-12 / 2026-11-13 ET`).

---

## 5. Final Verdict & Handshake

- **Assigned Score:** **92 / 100 (HOLD — 3 Points Below ≥ 95 Gate)**
- **Why:** v2.1 resolved all seven SAG-54 items structurally, but left fabricated bucket names (`numista-vault.appspot.com`, `numista-ai-user-uploads`) inside §7.4 `isOwnedStorageUrl` and Test 12, omitted `errorBuilder` on `Image.network` (which throws in `flutter_test`), and left the Legislation / `"Not Recorded"` rendering in §3.2 `build()` as a code comment while Tests 8, 10, and 13 assert against those widgets.
- **Next Step:** Apply Fixes 1–4 above to bring `PLAN_UNIFIED-COIN-DETAILS-VIEW_v2.1.md` to **100 / 100**.
