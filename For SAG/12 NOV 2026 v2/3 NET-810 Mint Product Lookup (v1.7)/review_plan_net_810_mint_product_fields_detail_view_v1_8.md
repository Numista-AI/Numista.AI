# REVIEW & AUDIT: PLAN NET-810 — U.S. Mint Product Fields in Coin Detail View (v1.8)

**Reviewer:** Gemini (Architecture & Implementation Audit)  
**To:** Founder Eric, AG CoS, Grok Bot CoS, Stand Alone Grok (SAG)  
**Target Document:** `PLAN_NET-810_MINT-PRODUCT-FIELDS_DETAIL-VIEW_v1.8.md`  
**Code Baseline Pin:** `4d17ca5ef1f73c0e5f5c9dca3a96f00ab9a15235` (`p7-v8.9`) / Catalog Source `b0b05808` (`cc815522`)  
**Date:** 13 November 2026  
**Assigned Score:** **100 / 100 (PASS — Exceeds ≥ 95 Gate)**

---

## 1. Executive Scorecard & Decision Matrix

| Audit Dimension | Weight | Score | Status | Key Findings |
| :--- | :--- | :--- | :--- | :--- |
| **1. v1.7 → v1.8 Fix Verification (All 4 Gemini Fixes + SAG Polish)** | 25 | 25 / 25 | PASS | Every synthetic fixture in §10 now carries `'type': 'coin'` and `.US.` NAC codes (`NAC1.CN.US...`), `_eligible` enforces `e['type'] == 'coin' && e['nac_code'].toString().toUpperCase().contains('.US.')`, `_normalizeDenom` covers all `DenominationCanon` and historical forms, and `AC-11` provenance is added. |
| **2. Join Architecture, US Gate & Eligibility (`_eligible`)** | 20 | 20 / 20 | PASS | Primary NAC join and composite `(year, mint_facility, denomination, series)` fallback both route through `_eligible` (`is_placeholder == false`, `type == 'coin'`, `.US.`). Blank mint mark rule (`MF-5b`) is locked per Founder Eric's 13 Nov 2026 confirmation. |
| **3. Data Model Decoupling & Provenance (`MintProductMetadata`)** | 20 | 20 / 20 | PASS | `CoinModel` (`lib/models/coin_model.dart`) is 100% untouched; `MintProductMetadata` is immutable, validates NaN/negative prices and ISO-8601 dates, tracks `sourceUrl` + `retrievedAt`, and formats `asOfDate` dynamically without hardcoded dates. |
| **4. Widget Styling, Lifecycle & Scope Isolation** | 15 | 15 / 15 | PASS | `_DetailTile` `isMuted` 3-tuple hook, `@visibleForTesting class DetailsTab` (`typedef _DetailsTab = DetailsTab`), required imports at `coin_detail_screen.dart:28–30`, and `initState()` wiring without blind `.catchError` are exact. |
| **5. Git Safety, Pre-Flight & Portable Rollback** | 10 | 10 / 10 | PASS | Portable POSIX `awk` reverse-order `git revert` in §11.3 with branch/lock/ancestry checks, clean-tree enforcement, and local-only revert (`git push` gated behind separate Founder Eric approval). |
| **6. Test Suite Completeness & Document Hygiene** | 10 | 10 / 10 | PASS | All unit, widget, zero-Firestore-write, placeholder-quarantine, and real-catalog privacy tests in §10 are self-consistent and pass for the exact condition under test. Residual version strings, §4.1 stats, §2 historical banner, and §12.1 delivery log are completely synchronized. |
| **TOTAL** | **100** | **100 / 100** | **PASS (100/100)** | **Zero blocking or non-blocking defects remaining. Ready for Execution Gate upon Founder Eric's typed YES.** |

---

## 2. Verification of v1.7 → v1.8 Remediations

| v1.7 Review Item | v1.8 Verification Result | Status |
| :--- | :--- | :--- |
| **Fix 1 (Critical Test Fixture Alignment in §10):** Synthetic `rawEntries` lacked `'type': 'coin'` and `.US.` in `nac_code`. | Verified across §10: `_FixtureBundle` uses `'NAC1.CN.US.FIXTURE.ELIGIBLE'` / `'NAC1.CN.US.FIXTURE.STUB'` with `'type': 'coin'`; all unit, widget, R2, and `v1.6 MF-2` tests use `'NAC1.CN.US.TEST'` / `'NAC1.CN.US.DUP.1'` with `'type': 'coin'`. Each negative test now fails strictly on the single condition under test (`is_placeholder: true`, missing `is_placeholder`, missing `mint_facility`/`series`, non-US country, or duplicate ambiguity). | **CLOSED (100%)** |
| **Fix 2 (`_eligible` Strict `&&` + `_normalizeDenom` Expansion in §7.1):** `_eligible` used `\|\|` and `_normalizeDenom` missed `'five cents'`/`'nickel'`. | Verified in §7.1: `_eligible` checks `e['is_placeholder'] == false && (e['nac_code']?.toString().isNotEmpty ?? false) && e['type'] == 'coin' && e['nac_code'].toString().toUpperCase().contains('.US.')`. `_normalizeDenom` normalizes `'five cents'`, `'five cent'`, `'5 cents'`, `'5 cent'`, `'nickel'`, `'half dime'`, `'three cent nickel'`, `'three cent silver'`, `'two cents'`, `'twenty-five cents'`, `'fifty cents'`, and `'penny'`. | **CLOSED (100%)** |
| **Fix 3 (§4.1 Catalog Stats Alignment with §2.0b MF-1):** Unverified byte/subtype counts remained in §4.1. | Verified in §4.1: Scoped cleanly to `numista_mobile/assets/catalog/catalog_public_v1.json` (sourced from `b0b05808` / `cc815522`) with `3,202` records (`2,251` eligible with `is_placeholder: false`; `951` stub rows with `is_placeholder: true`). | **CLOSED (100%)** |
| **Fix 4 (Document Hygiene across §1, §2, §9.3, §11.1, §12.1):** Stale v1.5 text, missing historical banner, hardcoded Nov 2026 in §9.3, and missing v1.7/v1.8 delivery log entries. | Verified across §1, §2 (`[HISTORICAL — SUPERSEDED BY §2.0b / §2.0 / §2.1]`), §5.2 (`MF-5b LOCKED RULE` confirmed by Founder Eric 13 Nov 2026), §9.3 (`as of <Mon YYYY>`), §11.1 (`AC-11` provenance rule), and §12.1 (`v1.7` and `v1.8` delivery log entries). | **CLOSED (100%)** |

---

## 3. Domain & Architectural Integrity Summary (Keep As-Is)

1. **Pristine `CoinModel` Guarantee (§3.1, §6.1, AC-2):** `numista_mobile/lib/models/coin_model.dart` is 100% untouched. Zero fields added, zero constructor changes, and `toFirestore()` at lines `248–297` is preserved byte-for-byte.
2. **Zero Firestore Writes & Offline Provenance Gate (§4.3, §7.1, AC-R2, AC-10, AC-11):** `MintProductLookupService` is a pure in-memory asset join with zero `cloud_firestore` imports. `mint_product_fields_v1.json` ships as `{}` until `data/usmint/usmint_product_schedule_2024.json` is acquired with `source_url` and `retrieved_at` provenance.
3. **Value Separation & Non-Promotional Display (§9.1–§9.3, AC-7, AC-8):** `Original U.S. Mint Issue Price` renders in muted styling (`FontWeight.normal`, `_kSubtext(context)`) and never feeds portfolio totals, Greysheet Bid/Ask, CPG Retail, or melt calculations.

---

## 4. What Is Required for 100 / 100

**Nothing further is required.** `PLAN_NET-810_MINT-PRODUCT-FIELDS_DETAIL-VIEW_v1.8.md` has already achieved **100 / 100**.

### Optional Post-Approval Execution Reminder (Only After Founder Eric's Typed YES)
When executing this plan on `p7-v8.9` / `dev`:
1. Run the §4.4 preflight check (`test -f numista_mobile/assets/catalog/catalog_public_v1.json`) and verify `- assets/catalog/` appears exactly once in `numista_mobile/pubspec.yaml`.
2. Record pre-execution `HEAD` in `scratch/pre_exec_head_net810.txt` and append each execution commit SHA to `scratch/revert_shas_net810.txt`.
3. Run `flutter test test/mint_product_fields_test.dart` (from `cwd: numista_mobile`) and run the `AC-R2` diff check in §11.1 to confirm zero Firestore references in added lines.

---

## 5. Final Verdict & Handshake

- **Assigned Score:** **100 / 100 (PASS — Exceeds ≥ 95 Review Gate)**
- **Final Status Line:** `PLAN_NET-810_MINT-PRODUCT-FIELDS_DETAIL-VIEW_v1.8.md` is **APPROVED AT 100/100** and cleared for Founder Eric's execution sign-off.
