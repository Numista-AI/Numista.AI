# REVIEW & AUDIT: PLAN NET-810 — U.S. Mint Product Fields in Coin Detail View (v1.7)

**Reviewer:** Gemini (Architecture & Implementation Audit)  
**To:** Founder Eric, AG CoS, Grok Bot CoS, Stand Alone Grok (SAG)  
**Target Document:** `PLAN_NET-810_MINT-PRODUCT-FIELDS_DETAIL-VIEW_v1.7.md`  
**Code Baseline Pin:** `4d17ca5ef1f73c0e5f5c9dca3a96f00ab9a15235` (`p7-v8.9`) / Catalog Source `b0b05808` (`cc815522`)  
**Date:** 13 November 2026  
**Assigned Score:** **94 / 100 (BORDERLINE — 1 Point Below ≥ 95 Gate; 4 Surgical Fixes Required for 100/100)**

---

## 1. Executive Scorecard & Decision Matrix

| Audit Dimension | Weight | Score | Status | Key Findings |
| :--- | :--- | :--- | :--- | :--- |
| **1. v1.7 Must-Fix Closeout (MF-1..MF-7b)** | 25 | 22 / 25 | WARN | MF-1 (tree separation), MF-3 (provenance), MF-4 (imports), MF-5b (blank mint rule), MF-6 (portable `awk` rollback), and MF-7b (complete placeholder test keys) are closed. **However, MF-5a's `_eligible` filter broke 3 unit tests in §10** where synthetic `rawEntries` lacked `'type': 'coin'` and `.US.` in `nac_code`! |
| **2. Join Architecture, US Gate & Eligibility (`_eligible`)** | 20 | 18.5 / 20 | PASS | `_eligible` in §7.1 enforces `is_placeholder == false` and `(e['type'] == 'coin' || nac.contains('.US.'))`, which is actually an **OR** (allowing non-US coins if `type == 'coin'`, or US banknotes/medals if `.US.` is in `nac_code`), whereas §2.0b MF-5a prose says **AND**. Also, `_normalizeDenom` misses `'Five Cents'` / `'Nickel'`. |
| **3. Data Model Decoupling & Provenance (`MintProductMetadata`)** | 20 | 19.5 / 20 | PASS | `CoinModel` is 100% untouched. `MintProductMetadata` adds `sourceUrl` and `retrievedAt` and dynamic `asOfDate` formatting in `displayStatus`; minor residual hardcoded `"as of Nov 2026"` prose in §9.3 item 1. |
| **4. Widget Styling, Lifecycle & Scope Isolation** | 15 | 15 / 15 | PASS | `_DetailTile` `isMuted` 3-tuple hook, `@visibleForTesting class DetailsTab` + `typedef _DetailsTab = DetailsTab`, and `initState()` wiring without blind `.catchError` are clean and exact. |
| **5. Git Safety, Pre-Flight & Portable Rollback** | 10 | 10 / 10 | PASS | Portable `awk` reverse-order `git revert` in §11.3 with branch/lock/ancestry checks and local-only revert is exemplary. |
| **6. Document Hygiene & Historical Residual Cleanup** | 10 | 9 / 10 | PASS | Residual v1.1/v1.4 artifacts remain in §1 ("Write Plan v1.5"), §2 (stale `FakeFirebaseFirestore` table), §4.1 (unverified byte/subtype counts that §2.0b MF-1 claimed were dropped), and §12.1 (missing v1.7 log entry). |
| **TOTAL** | **100** | **94 / 100** | **HOLD (Needs 4 Surgical Fixes for 100/100)** | **Fix the 3 broken synthetic test fixtures in §10 before running `flutter test` or submitting to SAG.** |

---

## 2. What v1.7 Gets Right (Keep As-Is)

1. **Pristine `CoinModel` & Zero-Firestore-Write Architecture (§3.1, §6.1, §7.1):**
   - `CoinModel` (`numista_mobile/lib/models/coin_model.dart`) is 100% unmodified, eliminating any risk to `toFirestore()` or optimistic updates at `coin_detail_screen.dart:490–494` and `:682–686`.
   - `MintProductLookupService` has zero `cloud_firestore` imports and fails closed on missing assets (`FlutterError`) or bad JSON (`FormatException`) while rethrowing any unexpected runtime error.
2. **Dynamic `asOfDate` & Provenance Fields on `MintProductMetadata` (§4.3, §6.2):**
   - Committing `mint_product_fields_v1.json` as `{}` until `data/usmint/usmint_product_schedule_2024.json` is acquired, requiring `source_url` + `retrieved_at` provenance, and computing `'Available from U.S. Mint (as of ${months[asOfDate!.month - 1]} ${asOfDate!.year})'` dynamically instead of hardcoding `'Nov 2026'` resolves MF-3 cleanly.
3. **Blank Mint Mark Disambiguation Rule (§5.2, §7.1, MF-5b):**
   - Requiring `rawMint.isEmpty` to map to `'Philadelphia'` **only when** the composite match is unique AND `entry['mint_mark_on_coin']` is null/blank/false prevents a user coin with an unentered mint mark from falsely matching a coin that carries a physical `'P'` mint mark on the coin.
4. **Portable `awk` Reverse-Order Rollback (§11.3, MF-6):**
   - Replacing `tac` and process substitution with standard POSIX `awk`, checking commit ancestry, and keeping `git push` behind a separate Founder Eric approval is clean and portable across Windows Git Bash and POSIX shells.

---

## 3. Detailed Findings: Why the Plan Scored 94/100 (And How to Hit 100/100)

### Finding 1 (-3.0 pts — CRITICAL TEST BUG): v1.7 MF-5a's `_eligible` Filter Breaks 3 Synthetic Unit Tests in §10!
In **§7.1**, v1.7 updated `_eligible` to enforce MF-5a:
```dart
  Map<String, Map<String, dynamic>> get _eligible {
    return _eligibleRowsByNac ??= {
      for (final e in (_rawCatalogEntries ?? const <Map<String, dynamic>>[]))
        if (e['is_placeholder'] == false &&
            (e['nac_code']?.toString().isNotEmpty ?? false) &&
            (e['type'] == 'coin' || e['nac_code'].toString().toUpperCase().contains('.US.')))
          e['nac_code'].toString().toUpperCase(): e,
    };
  }
```
Notice that every catalog row in `_rawCatalogEntries` is **excluded from `_eligible`** unless `e['type'] == 'coin'` **OR** `e['nac_code']` contains `'.US.'`.
Now look at the synthetic `rawEntries` in **§10 (`numista_mobile/test/mint_product_fields_test.dart`)**:
1. **`_FixtureBundle` (line 19 of §10, used by test `'v1.6 MF-3: ensureInitialized + DetailsTab...'`):**
   ```dart
   {'nac_code': 'NAC1.FIXTURE.ELIGIBLE', 'is_placeholder': false},
   ```
   - `'type'` is missing (`null != 'coin'`), and `'NAC1.FIXTURE.ELIGIBLE'` does **not** contain `'.US.'`!
   - Result: `_eligible` filters it out, `fresh.lookupForCoin(coin)` returns `null`, and **`expect(meta, isNotNull)` FAILS at runtime!**
2. **Test `'Lookup + DetailsTab render/tap touch no Firestore client (R2)'`:**
   ```dart
   rawEntries: [{'nac_code': 'NAC1.TEST', 'is_placeholder': false}],
   ```
   - `'type'` is missing and `'NAC1.TEST'` does **not** contain `'.US.'`!
   - Result: `service.lookupForCoin(coin)` returns `null`, and **`expect(meta, isNotNull)` FAILS at runtime!**
3. **Test `'composite: blank mint mark resolves to Philadelphia'` (in group `'v1.6 MF-2'`):**
   ```dart
   rawEntries: [
     {'nac_code': 'NAC1.TEST', 'is_placeholder': false, 'year': 1921, 'denomination': 'Dollar', 'series': 'Fixture Series', 'mint_facility': 'Philadelphia'},
   ]
   ```
   - `'type'` is missing and `'NAC1.TEST'` does **not** contain `'.US.'`!
   - Result: `s.lookupForCoin(...)` returns `null`, and **`expect(..., isNotNull)` FAILS at runtime!**
4. Furthermore, in the negative tests (`'primary NAC pointing at a placeholder row returns null'`, `'missing is_placeholder flag is ineligible'`, and `'composite: row missing facility or series does not match'`), `'nac_code': 'NAC1.TEST'` lacks `'type': 'coin'` / `'.US.'`, meaning those negative tests pass for the **wrong reason** (filtered out by the US/type check rather than the placeholder or missing-key check).

### Finding 2 (-1.5 pts): `_eligible` Uses `||` Instead of `&&` for US Coin Check + Missing `'Five Cents'`/`'Nickel'` in `_normalizeDenom`
1. **`_eligible` `||` vs `&&` (§7.1 vs §2.0b MF-5a):**
   - In §2.0b MF-5a, the specification states: *"catalog row `type == 'coin'` / `nac_code` contains `.US.`"*.
   - In §7.1 `_eligible`, the condition is written as `(e['type'] == 'coin' || e['nac_code'].toString().toUpperCase().contains('.US.'))`.
   - Because all US banknotes (`NAC1.BN.US...`) and US medals (`NAC1.MD.US...`) contain `.US.` in their `nac_code`, using `||` admits **banknotes and medals** into `_eligible`! Conversely, if any non-US coin ever entered the catalog with `type == 'coin'`, `||` would admit it too.
   - To strictly enforce **US coins only** at the catalog row level, require **both**: `(e['type'] == null || e['type'] == 'coin') && e['nac_code'].toString().toUpperCase().contains('.US.')` (or `e['type'] == 'coin' && e['nac_code'].toString().toUpperCase().contains('.US.')` once all test fixtures use `NAC1.CN.US...` and `'type': 'coin'`).
2. **Missing `'Five Cents'` / `'Nickel'` / `'Three Cent'` in `_normalizeDenom` (§5.2, §7.1):**
   - In `DenominationCanon` (`numista_mobile/lib/constants/denomination_canon.dart:5`), the canonical 5-cent denomination is `'Five Cents'`, and colloquial rows use `'Nickel'` or `'5 Cents'`.
   - However, `_normalizeDenom` in §7.1 only maps `if (d == 'half dime' || d == '$0.05' || d == '5c') return '5c';` — it does **not** normalize `'five cents'`, `'5 cents'`, `'5 cent'`, or `'nickel'` to `'5c'`! Adding `'five cents'`, `'five cent'`, `'5 cents'`, `'5 cent'`, and `'nickel'` ensures Jefferson/Buffalo/Shield nickels match across canonical and catalog strings.

### Finding 3 (-0.5 pts): Contradiction Between §2.0b MF-1 and §4.1 on Unverified Byte/Subtype Counts
- In **§2.0b MF-1**, the resolution table states: *"dropped unverified byte/subtype counts from active assertions."*
- However, **§4.1** still asserts the exact unverified stats (`File Size: 5,895,259 bytes`, `2,965 coins, 181 banknotes, 56 medals`, `Status Distribution: 1,724 "Needs source", 950 "Details coming", 519 None, 9 "Pre-Federal"`).

### Finding 4 (-1.0 pt): Residual Stale Text Across §1, §2, §9.3, and §12.1
1. **§1 Last Paragraph:** Still reads *"Plan v1.5 is written by the GB CoS fresh writer and changes ONLY those four residuals (see §2.1)."* (Should reflect v1.7).
2. **§2 (`Must-Fix Matrix... v1.3 -> v1.4`):** Still carries the superseded `FakeFirebaseFirestore` table without an `[HISTORICAL — SUPERSEDED BY v1.5–v1.7]` banner, even though §2.0b MF-2 promised *"marked `FakeFirebaseFirestore` matrix historical"*.
3. **§9.3 Item 1:** Still says `Only factual statements: "Available from U.S. Mint (as of Nov 2026)"` instead of dynamic `as of <Mon YYYY>`.
4. **§12.1 (`Delivery Log`):** Stops at `v1.6 (8 Nov 2026, ~07:55 ET)` and omits the `v1.7 (12 Nov 2026)` entry.

---

## 4. Detailed Instructions Required to Achieve 100 / 100

Apply the following **4 surgical edits** to `PLAN_NET-810_MINT-PRODUCT-FIELDS_DETAIL-VIEW_v1.7.md` to reach **100 / 100**:

### Fix 1: Add `'type': 'coin'` and `.US.` NAC Codes to All Synthetic Fixtures in §10 (Closes Finding 1)
In **§10** (`numista_mobile/test/mint_product_fields_test.dart`), update `_FixtureBundle` and the `NAC1.TEST` fixtures so they satisfy `_eligible`'s US coin check (and so negative tests fail **only** for the specific condition under test):

```dart
<<<<
class _FixtureBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => throw FlutterError('not used');
  @override
  Future<String> loadString(String key, {bool cache = true}) async {
    if (key == 'assets/catalog/catalog_public_v1.json') {
      return jsonEncode([
        {'nac_code': 'NAC1.FIXTURE.ELIGIBLE', 'is_placeholder': false},
        {'nac_code': 'NAC1.FIXTURE.STUB', 'is_placeholder': true},
      ]);
    }
    if (key == 'assets/catalog/mint_product_fields_v1.json') {
      return jsonEncode({'NAC1.FIXTURE.ELIGIBLE': {'product_price_usd': 1.0}});
    }
    throw FlutterError('Unable to load asset: $key');
  }
}
====
class _FixtureBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => throw FlutterError('not used');
  @override
  Future<String> loadString(String key, {bool cache = true}) async {
    if (key == 'assets/catalog/catalog_public_v1.json') {
      return jsonEncode([
        {'nac_code': 'NAC1.CN.US.FIXTURE.ELIGIBLE', 'type': 'coin', 'is_placeholder': false},
        {'nac_code': 'NAC1.CN.US.FIXTURE.STUB', 'type': 'coin', 'is_placeholder': true},
      ]);
    }
    if (key == 'assets/catalog/mint_product_fields_v1.json') {
      return jsonEncode({'NAC1.CN.US.FIXTURE.ELIGIBLE': {'product_price_usd': 1.0}});
    }
    throw FlutterError('Unable to load asset: $key');
  }
}
>>>>
```

And update the remaining `NAC1.TEST` / `NAC1.FIXTURE.ELIGIBLE` references in **§10**:
1. In `'Primary NAC code join matches exact entry'`: add `'type': 'coin'` to `rawEntries`.
2. In `'Composite fallback matches single record...'`: add `'type': 'coin'` to `rawEntries`.
3. In `'Ambiguous composite match fails closed...'`: use `'nac_code': 'NAC1.CN.US.DUP.1', 'type': 'coin'` and `'nac_code': 'NAC1.CN.US.DUP.2', 'type': 'coin'`.
4. In `'Quarantined placeholder status returns null (complete keys)'`: use `'nac_code': 'NAC1.CN.US.TEST'`.
5. In `'Lookup + DetailsTab render/tap touch no Firestore client (R2)'`: use `'nac_code': 'NAC1.CN.US.TEST', 'type': 'coin', 'is_placeholder': false` (and matching `'NAC1.CN.US.TEST'` in `entries` and `personalRef`).
6. In `'v1.6 MF-3: ensureInitialized + DetailsTab...'`: change `personalRef: 'NAC1.FIXTURE.ELIGIBLE'` $\rightarrow$ `personalRef: 'NAC1.CN.US.FIXTURE.ELIGIBLE'`.
7. In `group('v1.6 MF-2: placeholder quarantine applies to BOTH joins', ...)`: use `'NAC1.CN.US.TEST'` and include `'type': 'coin'` on every `rawEntries` map so each test isolates its target condition (`is_placeholder: true`, missing `is_placeholder`, missing `mint_facility`/`series`, and blank `mintMark: ''`).

---

### Fix 2: Tighten `_eligible` US-Coin Check and Expand `_normalizeDenom` in §7.1 (Closes Finding 2)
In **§7.1** (`numista_mobile/lib/services/mint_product_lookup_service.dart`), update `_eligible` to require **both** `type == 'coin'` and `.US.` in `nac_code` (matching §2.0b MF-5a), and add 5-cent / nickel / 2-cent / 3-cent forms to `_normalizeDenom`:

```dart
<<<<
  Map<String, Map<String, dynamic>> get _eligible {
    return _eligibleRowsByNac ??= {
      for (final e in (_rawCatalogEntries ?? const <Map<String, dynamic>>[]))
        if (e['is_placeholder'] == false &&
            (e['nac_code']?.toString().isNotEmpty ?? false) &&
            (e['type'] == 'coin' || e['nac_code'].toString().toUpperCase().contains('.US.')))
          e['nac_code'].toString().toUpperCase(): e,
    };
  }
====
  Map<String, Map<String, dynamic>> get _eligible {
    return _eligibleRowsByNac ??= {
      for (final e in (_rawCatalogEntries ?? const <Map<String, dynamic>>[]))
        if (e['is_placeholder'] == false &&
            (e['nac_code']?.toString().isNotEmpty ?? false) &&
            e['type'] == 'coin' &&
            e['nac_code'].toString().toUpperCase().contains('.US.'))
          e['nac_code'].toString().toUpperCase(): e,
    };
  }
>>>>
```

```dart
<<<<
  String _normalizeDenom(String denom) {
    final d = denom.trim().toLowerCase();
    if (d == 'dollar' || d == '$1' || d == '1d') return '1d';
    if (d == 'half dollar' || d == '$0.50' || d == '50c') return '50c';
    if (d == 'quarter dollar' || d == '$0.25' || d == '25c') return '25c';
    if (d == 'dime' || d == '$0.10' || d == '10c') return '10c';
    if (d == 'half dime' || d == '$0.05' || d == '5c') return '5c';
    if (d == 'cent' || d == '1 cent' || d == '$0.01' || d == '1c') return '1c';
    return d;
  }
====
  String _normalizeDenom(String denom) {
    final d = denom.trim().toLowerCase();
    if (d == 'dollar' || d == r'$1' || d == r'$1.00' || d == '1d') return '1d';
    if (d == 'half dollar' || d == 'fifty cents' || d == '50 cents' || d == r'$0.50' || d == '50c') return '50c';
    if (d == 'quarter dollar' || d == 'quarter' || d == 'twenty-five cents' || d == '25 cents' || d == r'$0.25' || d == '25c') return '25c';
    if (d == 'dime' || d == 'ten cents' || d == '10 cents' || d == r'$0.10' || d == '10c') return '10c';
    if (d == 'five cents' || d == 'five cent' || d == '5 cents' || d == '5 cent' || d == 'nickel' || d == 'half dime' || d == r'$0.05' || d == '5c') return '5c';
    if (d == 'three cent nickel' || d == 'three cent silver' || d == 'three cents' || d == '3 cents' || d == '3c') return '3c';
    if (d == 'two cents' || d == '2 cents' || d == '2c') return '2c';
    if (d == 'cent' || d == 'one cent' || d == '1 cent' || d == 'penny' || d == r'$0.01' || d == '1c') return '1c';
    return d;
  }
>>>>
```

---

### Fix 3: Align §4.1 Catalog Stats with §2.0b MF-1 (Closes Finding 3)
In **§4.1**, remove the unverified byte size and subtype breakdown counts (or label them informational from `b0b05808` rather than active assertions), matching the promise in §2.0b MF-1:
```markdown
- **File Location:** `numista_mobile/assets/catalog/catalog_public_v1.json` (sourced from `b0b05808` / `cc815522`)
- **Record Count:** `3,202` records (`2,251` eligible rows with `is_placeholder: false`; `951` stub rows with `is_placeholder: true`)
```

---

### Fix 4: Clean Up Residual Version Text in §1, §2, §9.3, and §12.1 (Closes Finding 4)
1. **§1 Final Paragraph:** Replace *"Plan v1.5 is written by the GB CoS fresh writer..."* with:
   > *"Plan v1.7 closes all verified must-fixes (`MF-1` through `MF-7b`) and polish items from `REVISE_NET-810_v1.6_to_v1.7_VERIFIED_20261108-1155.md` (see §2.0b)."*
2. **§2 Heading:** Prefix with `## 2. [HISTORICAL — SUPERSEDED BY §2.0b / §2.0 / §2.1] Must-Fix Matrix (v1.3 -> v1.4)` so reviewers see immediately that `FakeFirebaseFirestore` in §2 is historical only.
3. **§9.3 Item 1:** Change `"Available from U.S. Mint (as of Nov 2026)"` to `"Available from U.S. Mint (as of <Mon YYYY>)"` (or `"Available from U.S. Mint"` when `asOfDate` is absent), matching `MintProductMetadata.displayStatus` in §6.2.
4. **§12.1 Delivery Log:** Append the v1.7 entry:
   - **v1.7 (12 Nov 2026):** Closes all 7 REAL must-fixes (`MF-1`..`MF-7b`), documents `MF-5b` blank mint-mark rule for Founder Eric confirmation, verifies `MF-7a` (`status_badge: "Needs source"` on `b0b05808`), and applies polish items per `REVISE_NET-810_v1.6_to_v1.7_VERIFIED_20261108-1155.md`. PLAN ONLY.

---

## 5. Final Verdict & Handshake

- **Score:** **94 / 100 (HOLD — 1 Point Below ≥ 95 Gate due to Finding 1)**
- **Why:** The architecture, `CoinModel` decoupling, provenance rules, and rollback script are 98+ quality, but **Finding 1** (`_eligible` in §7.1 rejecting the synthetic `NAC1.TEST` and `NAC1.FIXTURE.ELIGIBLE` test fixtures in §10 because they lack `'type': 'coin'` and `.US.`) would cause 3 tests in `mint_product_fields_test.dart` to fail immediately when executed.
- **Next Step:** Apply Fixes 1–4 above (a 5-minute edit) to bring `PLAN_NET-810_MINT-PRODUCT-FIELDS_DETAIL-VIEW_v1.7.md` to an airtight **100 / 100** before passing to Grok Bot CoS / SAG.
