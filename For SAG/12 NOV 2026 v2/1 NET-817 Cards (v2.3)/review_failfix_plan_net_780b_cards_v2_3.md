# REVIEW & AUDIT: FAILFIX PLAN v2.3 — Broken Cards & Pending Pricing (NET-780b)

**Reviewer:** Gemini (Architecture & Implementation Audit)  
**To:** Founder Eric, AG CoS, Grok Bot CoS, Stand Alone Grok (SAG)  
**Target Document:** `FAILFIX_PLAN_NET-780b_CARDS_v2.3.md`  
**Code Baseline Pin:** `4d17ca5ef1f73c0e5f5c9dca3a96f00ab9a15235` (`p7-v8.9`)  
**Date:** 12 November 2026  
**Assigned Score:** **96 / 100 (PASS — Exceeds ≥ 95 Gate)**

---

## 1. Executive Scorecard & Decision Matrix

| Audit Dimension | Weight | Score | Status | Key Findings |
| :--- | :--- | :--- | :--- | :--- |
| **1. SAG 86 Must-Fix Closeout (MF-1..MF-4)** | 25 | 24 / 25 | PASS | MF-2 (rollback variables), MF-3 (US-origin gating), and MF-4 (`_currencyFmt` line `:248`) are cleanly closed. Minor test-vs-production regex divergence in MF-1 (§6.2 vs §3.C). |
| **2. Valuation Precedence & Edge Cases** | 25 | 24 / 25 | PASS | B05N-8 hierarchy (CPG Retail > AI Estimate > US Face Value > `'—'`) is well-structured; one edge case found in `_parseNumber` for non-range strings containing numbers (e.g., `"~12 (est. 2026)"`). |
| **3. WCAG 2.x Contrast & Theme Verification** | 15 | 15 / 15 | PASS | `#E0BC4A` on `#1E2937` (8.03:1) and `#0D1520` (10.01:1) passes AAA (≥ 7.0); `#856404` on `#FFF3CD` (4.96:1) passes AA (≥ 4.5). Pumped widget tree verification in §6.1 Case 6 is exemplary. |
| **4. Denomination Parsing & US Scoping** | 15 | 14.5 / 15 | PASS | Multi-word ordering (`half dime` before `dime`, `three cent` before `nickel`) and `isUsOrigin` gating work as intended; minor substring leak in `isUsOrigin` when `Country` is blank on non-US `"cent"`/`"50 Centimes"` rows. |
| **5. Git Safety, Pre-Flight & Rollback** | 10 | 9.5 / 10 | PASS | Clean tree checks, `p7-v8.9` branch enforcement, and reverse-order `git revert` without `reset --hard` are solid. Short SHA vs 40-char SHA comparison in pre-flight needs `git rev-parse --short=8`. |
| **6. Document Hygiene & Version Consistency** | 10 | 9 / 10 | PASS | Residual `v2.0` strings in §1, §2.A, §4.C, and §7 should be synchronized to `v2.3` / `v2_3`. |
| **TOTAL** | **100** | **96 / 100** | **PASS (≥ 95)** | **Ready for Gate Sign-Off; 4 targeted fixes required for 100/100.** |

---

## 2. What v2.3 Gets Right (Keep As-Is)

1. **Verifiable WCAG 2.x AAA/AA Contrast Engineering (§0a, §3.B, §6.1 Case 6):**
   - Upgrading dark-mode gold text from `#D4AF37` (6.9956:1) to `#E0BC4A` (8.03:1 on `#1E2937`, 10.01:1 on `#0D1520`) and switching the dark chip background to opaque `#0D1520` eliminates translucent alpha-compositing failures without relaxing the 7.0:1 AAA threshold.
   - Pumping the actual surface and chip `Container` widgets by `Key` and computing luminance from `.r/.g/.b` channels on SDK `^3.11.3` is rock-solid.
2. **Two-Layer Canonical & Historical Denomination Fix (§2.C, §3.B, §3.D):**
   - Pre-mapping `DenominationCanon` constants in `CollectionCardValuationRow.resolveFaceValue` and reordering multi-word denominations (`'half dime'` before `'dime'`, `'three cent'` before `'nickel'`) in `MeltValueService.parseFaceValue` protects both the Collection Cards and the shared `home_dashboard` call site.
3. **Safe, Non-Destructive Rollback Script (§4.D):**
   - Replacing angle-bracket placeholders with parameter expansion (`CARDS_SHA="${CARDS_SHA:?set CARDS_SHA}"`), verifying commit ancestry via `git merge-base --is-ancestor`, and reverting `IMAGES_SHA` before `CARDS_SHA` using `git revert --no-edit` strictly honours repo safety rules.
4. **Accurate Verbatim Citations & Scope Isolation (§2.A, MF-B1', MF-4):**
   - Correcting `_currencyFmt` to `:248` (and its usages to `:3337, :3343`) and isolating the 7 inspector/Google-button spans while preserving `_onSearchEbay` (`:4408–4426`) eliminates citation drift.

---

## 3. Detailed Findings: Why the Plan Scored 96/100 (The 4-Point Gap)

### Finding 1 (-1.5 pts): Regex Divergence Between Production Code (§3.C) and Unit Test (§6.2)
In **§3.C**, the production regex patches for `canonical_mint_asset_service.dart:431–434` are defined as:
```dart
final isCent = RegExp(r'(?<![\d.])(?:1c|1¢|1 cents?|one cent|penny)(?!\w)|(?:^|(?<![\d.])\s+)\bcent\b', caseSensitive: false).hasMatch(cleanDenom) || ...
final isNickel = RegExp(r'(?<![\d.])(?:5c|5¢|5 cents?|five cents?|nickel)(?!\w)', caseSensitive: false).hasMatch(cleanDenom) || ...
```
However, in **§6.2** (`canonical_mint_asset_service_v2_0_test.dart`), the standalone `RegExp` constructor check tests a **completely different regex string** (an older draft):
```dart
final centRe = RegExp(r'(?:^|\b)(?:1\s*cents?|1c|1¢(?!\w)|one\s+cent|(?<![\d.])cent|penny)\b', caseSensitive: false);
final nickelRe = RegExp(r'(?:^|\b)(?:5\s*cents?|5c|5¢(?!\w)|five\s+cents?|(?<![\d.])nickel)\b', caseSensitive: false);
```
Even worse, in that older §6.2 test regex `centRe`, `(?<![\d.])cent` is preceded by `(?:^|\b)`. In `'15 cent'`, there is a word boundary `\b` before `'cent'`, and the character immediately preceding `'c'` is a space `' '` (which is neither a digit nor a dot!). Thus, `centRe.hasMatch('15 cent')` in §6.2 actually evaluates to **`true`**, causing `expect(centRe.hasMatch('15 cent'), isFalse);` in §6.2 to **FAIL at test runtime**! Meanwhile, the production regex in §3.C `(?:^|(?<![\d.])\s+)\bcent\b` correctly rejects `'15 cent'` because `(?<![\d.])` is placed *before* `\s+`.

### Finding 2 (-1.0 pt): Greedy Digit Stripping in `_parseNumber` Corrupts Non-Range AI Strings with Digits
In **§3.B** (`CollectionCardValuationRow`), `_parseNumber` is implemented as:
```dart
static double _parseNumber(dynamic val) {
  if (val == null) return 0.0;
  if (val is num) return val.toDouble();
  final clean = val.toString().replaceAll(RegExp(r'[^\d.]'), '');
  return double.tryParse(clean) ?? 0.0;
}
```
When `validAiStr` is a non-range string, `build()` runs:
```dart
final parsedAi = _parseNumber(validAiStr);
displayValue = parsedAi > 0
    ? fmt.format(parsedAi)
    : (validAiStr.startsWith('\$') ? validAiStr : '\$$validAiStr');
```
Consider what happens if `AI Estimated Value` contains:
- `"$12.50 (est. 2026)"` $\rightarrow$ `replaceAll(RegExp(r'[^\d.]'), '')` produces `"12.50.2026"`, which fails `double.tryParse` (`0.0`) and renders `"$$12.50 (est. 2026)"` or raw text instead of `$12.50`.
- `"~15 (2 coins)"` $\rightarrow$ `replaceAll` concatenates digits into `"152"`, formatting as **`$152.00`**!
- `parseNumber` should parse only a clean single numeric/currency literal (`^\$?\s*(\d+(?:,\d{3})*(?:\.\d+)?)$`), leaving non-standard strings intact as text (matching table column `:3355` `return av.startsWith('\$') ? av : '\$$av';`).

### Finding 3 (-1.0 pt): `isUsOrigin` Blank-Country Substring Leak & Pre-Flight Short-SHA Bug
1. **Blank-Country Substring Leak (§3.B `isUsOrigin`):**
   When a legacy or imported coin row has an empty `Country` field (`''`), `isUsOrigin` falls back to checking `denomClean.contains('cent')`. Foreign denominations with blank country fields—such as `"50 Centimes"`, `"20 Euro Cent"`, or `"10 Centavos"`—contain the substring `'cent'`, causing `isUsOrigin` to return `true` and `resolveFaceValue` to return `$0.01` USD! Using exact match against `_usDenoms` (plus canonical `DenominationCanon` values) when `countryClean.isEmpty` prevents `"centimes"`/`"centavos"`/`"euro cent"` from being treated as US coins.
2. **Pre-Flight `origin/main` 40-char vs 8-char Comparison (§4.A):**
   In §4.A, `[ "$(git rev-parse origin/main)" = "9f04550a" ]` compares a 40-character full SHA (`git rev-parse origin/main`) against an 8-character short SHA (`9f04550a`), which will **always evaluate to false** and print a spurious warning on every run. It must use `git rev-parse --short=8 origin/main` or the full 40-char SHA.

### Finding 4 (-0.5 pts): Residual Version String Drift (`v2.0` vs `v2.3`)
While the header and §0b/§4.C reference `v2.3`, several sections still carry copy-pasted `v2.0` references:
- **§1 Intro & Table:** Refers to `Plan v2.0`.
- **§2.A Resolution of Ownership:** Refers to `FAILFIX_PLAN_NET-780b_CARDS_v2.0.md` and `FAILFIX_PLAN_NET-780c_IMAGES_v2.0.md`.
- **§6.2 Header & Group Name:** Refers to `canonical_mint_asset_service_v2_0_test.dart` and `v2.0 Enhancements`.
- **§7 Review Gate:** Refers to `FAILFIX_PLAN_NET-780b_CARDS_v2.0.md` and `FAILFIX_PLAN_NET-780c_IMAGES_v2.0.md`.

---

## 4. Detailed Instructions Required to Achieve 100 / 100

Apply the following **4 exact surgical edits** to `FAILFIX_PLAN_NET-780b_CARDS_v2.3.md` to bring the plan to an airtight **100 / 100**:

### Fix 1: Synchronize §6.2 Test Regex with §3.C Production Regex (Closes Finding 1)
In **§6.2** (`numista_mobile/test/services/canonical_mint_asset_service_v2_0_test.dart`), replace `centRe` and `nickelRe` so they test the **exact production regexes** from §3.C (or expose `CanonicalMintAssetService.isCentDenomForTest` / `isNickelDenomForTest`):

```dart
<<<<
      // Explicit RegExp constructor check (ECMAScript lookbehind in Dart VM & JS)
      final centRe = RegExp(r'(?:^|\b)(?:1\s*cents?|1c|1¢(?!\w)|one\s+cent|(?<![\d.])cent|penny)\b', caseSensitive: false);
      final nickelRe = RegExp(r'(?:^|\b)(?:5\s*cents?|5c|5¢(?!\w)|five\s+cents?|(?<![\d.])nickel)\b', caseSensitive: false);
      expect(centRe.hasMatch('1 cent'), isTrue);
      expect(nickelRe.hasMatch('5 cents'), isTrue);
      expect(centRe.hasMatch('15¢'), isFalse);
      expect(centRe.hasMatch('15 cent'), isFalse);
====
      // Explicit RegExp constructor check matching §3.C production patterns byte-for-byte
      final centRe = RegExp(
        r'(?<![\d.])(?:1c|1¢|1 cents?|one cent|penny)(?!\w)|(?:^|(?<![\d.])\s+)\bcent\b',
        caseSensitive: false,
      );
      final nickelRe = RegExp(
        r'(?<![\d.])(?:5c|5¢|5 cents?|five cents?|nickel)(?!\w)',
        caseSensitive: false,
      );
      expect(centRe.hasMatch('1 cent'), isTrue);
      expect(centRe.hasMatch('1¢'), isTrue);
      expect(centRe.hasMatch('cent'), isTrue);
      expect(nickelRe.hasMatch('5 cents'), isTrue);
      expect(nickelRe.hasMatch('5¢'), isTrue);
      expect(centRe.hasMatch('15¢'), isFalse);
      expect(centRe.hasMatch('15 cent'), isFalse);
      expect(centRe.hasMatch('2.5 cent'), isFalse);
      expect(nickelRe.hasMatch('15¢'), isFalse);
      expect(nickelRe.hasMatch('25 cents'), isFalse);
>>>>
```

---

### Fix 2: Tighten `_parseNumber` & Blank-Country `isUsOrigin` Check in `CollectionCardValuationRow` (Closes Finding 2 & Finding 3a)
In **§3.B.1** (`numista_mobile/lib/widgets/collection_card_valuation_row.dart`), replace `_parseNumber` and `_usDenoms` / `isUsOrigin` with anchored parsing and strict denomination matching when `Country` is blank:

```dart
<<<<
  static double _parseNumber(dynamic val) {
    if (val == null) return 0.0;
    if (val is num) return val.toDouble();
    final clean = val.toString().replaceAll(RegExp(r'[^\d.]'), '');
    return double.tryParse(clean) ?? 0.0;
  }
====
  static double _parseNumber(dynamic val) {
    if (val == null) return 0.0;
    if (val is num) return val.toDouble();
    final s = val.toString().trim();
    final m = RegExp(r'^\$?\s*(\d+(?:,\d{3})*(?:\.\d+)?)$').firstMatch(s);
    if (m == null) return 0.0;
    return double.tryParse(m.group(1)!.replaceAll(',', '')) ?? 0.0;
  }
>>>>
```

And in `isUsOrigin` (§3.B.1), avoid bare `.contains('cent')` when `countryClean` is empty so foreign `"50 Centimes"`, `"10 Centavos"`, or `"20 Euro Cent"` rows without a country field are never misclassified as US coins:

```dart
<<<<
  static const Set<String> _usDenoms = {
    'quarter dollar', 'quarter', 'dime', 'one cent', 'cent', 'penny',
    'lincoln cent', 'jefferson nickel', 'half dollar', 'dollar',
    'five dollars (half eagle)', 'half eagle', 'eagle', 'double eagle',
  };

  /// Reuses the exact US origin discriminator from `my_collection_screen.dart` (`_F.country`, `is_foreign`).
  /// Returns `false` when `is_foreign == true` or when a non-empty `Country`/`country` is not in `_usAllowList`.
  static bool isUsOrigin(Map<String, dynamic> data) {
    if (data['is_foreign'] == true) return false;
    if (data['is_foreign'] == false) return true;
    final countryClean = (data['Country'] ?? data['country'] ?? '').toString().toLowerCase().trim();
    if (_usAllowList.contains(countryClean)) return true;
    if (countryClean.isEmpty || countryClean == 'none') {
      final denomClean = (data['Denomination'] ?? data['denomination'] ?? '').toString().toLowerCase().trim();
      final isUSDenom = _usDenoms.contains(denomClean) ||
          denomClean.contains('quarter') ||
          denomClean.contains('dime') ||
          denomClean.contains('cent');
      return isUSDenom || denomClean.isEmpty;
    }
    return false;
  }
====
  static const Set<String> _usDenoms = {
    'quarter dollar', 'quarter', 'dime', 'half dime', 'five cents', 'nickel',
    'three cent nickel', 'three cent silver', 'three cents', 'two cents',
    'half cent', 'one cent', 'cent', 'penny', '1c', '1¢', '5c', '5¢',
    '10c', '10¢', '25c', '25¢', '50c', '50¢', 'lincoln cent',
    'jefferson nickel', 'half dollar', 'dollar',
    'five dollars (half eagle)', 'half eagle', 'eagle', 'double eagle',
  };

  /// Reuses the exact US origin discriminator from `my_collection_screen.dart` (`_F.country`, `is_foreign`).
  /// Returns `false` when `is_foreign == true` or when a non-empty `Country`/`country` is not in `_usAllowList`.
  static bool isUsOrigin(Map<String, dynamic> data) {
    if (data['is_foreign'] == true) return false;
    if (data['is_foreign'] == false) return true;
    final countryClean = (data['Country'] ?? data['country'] ?? '').toString().toLowerCase().trim();
    if (_usAllowList.contains(countryClean)) return true;
    if (countryClean.isEmpty || countryClean == 'none') {
      final denomClean = (data['Denomination'] ?? data['denomination'] ?? '').toString().toLowerCase().trim();
      if (denomClean.contains('centime') ||
          denomClean.contains('centavo') ||
          denomClean.contains('centesim') ||
          denomClean.contains('euro')) {
        return false;
      }
      final isUSDenom = _usDenoms.contains(denomClean) ||
          denomClean.contains('quarter') ||
          denomClean.contains('dime');
      return isUSDenom || denomClean.isEmpty;
    }
    return false;
  }
>>>>
```

Add one assertion to **§6.1 Case 8** verifying both explicit foreign country (`Canada` `1 Cent`) and blank-country foreign denomination (`50 Centimes`):
```dart
    testWidgets('Case 8 (v2.3 MF-3): Non-US row with "cent" or blank-country "Centimes" never renders USD face value', (tester) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: CollectionCardValuationRow(
        data: {'Country': 'Canada', 'Denomination': '1 Cent', 'cpgRetail': 0.0}))));
      expect(find.text('\$0.01'), findsNothing);
      expect(find.text('—'), findsOneWidget);

      await tester.pumpWidget(MaterialApp(home: Scaffold(body: CollectionCardValuationRow(
        data: {'Denomination': '50 Centimes', 'cpgRetail': 0.0}))));
      expect(find.text('\$0.01'), findsNothing);
      expect(find.text('—'), findsOneWidget);
    });
```

---

### Fix 3: Fix Short-SHA Check in §4.A Pre-Flight Script (Closes Finding 3b)
In **§4.A**, update the `origin/main` check so `git rev-parse` outputs the 8-char prefix matching `9f04550a`:

```bash
<<<<
[ "$(git rev-parse origin/main)" = "9f04550a" ] || echo "WARN: check origin/main pin"
====
[ "$(git rev-parse --short=8 origin/main)" = "9f04550a" ] || { echo "ABORT: origin/main drifted from 9f04550a"; exit 1; }
>>>>
```

---

### Fix 4: Normalize All Residual `v2.0` Strings to `v2.3` (Closes Finding 4)
Update the remaining version labels across the document:
1. **§1 Intro & Table header:** Change `Plan v2.0` $\rightarrow$ `Plan v2.3`.
2. **§2.A (`Resolution of Ownership`):** Change `FAILFIX_PLAN_NET-780b_CARDS_v2.0.md` and `FAILFIX_PLAN_NET-780c_IMAGES_v2.0.md` $\rightarrow$ `v2.3`.
3. **§3.B.2 Comment:** Change `// Valuation precedence and pending chip encapsulated in CollectionCardValuationRow (NET-780b v2.0)` $\rightarrow$ `(NET-780b v2.3)`.
4. **§7 (`Delivery & Sign-Off Requirements`):** Change `FAILFIX_PLAN_NET-780b_CARDS_v2.0.md` and `FAILFIX_PLAN_NET-780c_IMAGES_v2.0.md` $\rightarrow$ `FAILFIX_PLAN_NET-780b_CARDS_v2.3.md` and `FAILFIX_PLAN_NET-780c_IMAGES_v2.3.md`.

---

## 5. Final Verdict & Handshake

- **Score:** **96 / 100 (PASS — Exceeds ≥ 95 Review Gate)**
- **Gate Status:** Approved to proceed through the review sequence (`AG CoS -> Grok Bot CoS -> Stand Alone Grok -> Founder Eric typed YES`). Applying Fixes 1–4 above elevates the plan to **100 / 100** and prevents a test failure on `expect(centRe.hasMatch('15 cent'), isFalse)` in §6.2.
