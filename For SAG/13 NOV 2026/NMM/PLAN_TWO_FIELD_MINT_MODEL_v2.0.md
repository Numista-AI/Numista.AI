# PLAN: Two-Field Mint Model (`mint` + `mint_mark`) — Follow-on to NET-810

- **Version:** v2.0 *(addresses all items from `feedback_on_mint_model_plan_v1_1.md` + execution-readiness gates)*
- **Date:** 2026-11-13
- **Status:** **PLAN ONLY — FOR REVIEW** (Zero code changes, zero Firestore writes, zero deploys)
- **Target Review Folder:** `For SAG/13 NOV 2026/NMM/`
- **Baseline Branch:** `dev` (strictly no `main` touches; `origin/main` locked)

---

## Changelog (v1.1 → v2.0)
1. **Technical Debt Sunset (Phase 7 in §8):** Added an explicit decommissioning plan for the transitional `'Mint Mark'` dual-write in `CoinModel.toFirestore()` / backend writers and the `syncLegacyMintMarkOnUpdate` Cloud Function, with measurable exit criteria (14-day zero-legacy-write window + `0` unmigrated docs) and optional `--prune-legacy-key` cleanup.
2. **Python Type Strictness in Table §2.3:** Updated Rule 10 from `{false, null, ""}` to Python-native `{False, None, ""}` (and Rule 3 to `int_year is None`) so the specification is 100% consistent and unambiguous for Python implementation.
3. **Execution-Readiness Verification Matrix (§10):** Added concrete machine-checkable acceptance criteria (`flutter analyze`, `flutter test`, `pytest`, `--dry-run` invariants) required before any phase is marked complete.

---

## 1. Executive Summary & Architectural Goal

In NET-810 (`docs/PLAN_NET-810_MINT-PRODUCT-FIELDS_DETAIL-VIEW_v1.7.md`, §5.2 / §7.1), `MintProductLookupService.lookupForCoin` had to special-case blank `CoinModel.mintMark == ''` → `'Philadelphia'` (and gate on `mint_mark_on_coin`) because `CoinModel` and the Firestore coin schema conflated **mint facility** and **on-coin mint mark** into a single `'Mint Mark'` / `mintMark` field. Similarly, `SlotResolver`, collection grouping, and backend duplicate/checklist logic contain ad-hoc `mintMark.isEmpty || mintMark == 'NONE' || mintMark == 'PHILADELPHIA'` branches.

This plan introduces the **two-field mint model** (snake_case golden schema):
1. **`mint`** *(facility string)*: Official mint facility name, e.g. `"Philadelphia"`, `"Denver"`, `"San Francisco"`, `"West Point"`, `"New Orleans"`, `"Carson City"`, `"Dahlonega"`, `"Charlotte"`, or `""` when unknown / non-US / unentered.
2. **`mint_mark`** *(on-coin mark)*: Exact mark stamped on the coin, e.g. `"P"`, `"D"`, `"S"`, `"W"`, `"O"`, `"CC"`, `"C"`, or `""` for No Mint Mark (NMM).

**Core Invariants:**
- **Never invent a mint mark:** A 1921 Morgan Dollar, 1965–1979 Lincoln Cent, 1936–1964 Proof, or 2026 unmarked Morgan/Peace Reverse Proof has `mint = "Philadelphia"` and `mint_mark = ""` (never `mint_mark = "P"`).
- **CoinModel / Firestore collection documents remain the source of truth:** No client-side silent overrides of persisted coin data.
- **Zero PII** in migration logs, dry-run reports, or test fixtures.
- **Standing Locks:** No `main` branch merges/pushes; no live Firestore writes without Founder Eric's explicit typed `YES`.

---

## 2. Deliverable 1: Schema & Model Changes

### 2.1 Golden Firestore Schema (snake_case + transitional compatibility)
Each coin document in `users/{userId}/coins/{coinId}` will carry:
- `mint`: `String` (e.g. `"Philadelphia"`, `"Denver"`, `"San Francisco"`, `"West Point"`, `""`)
- `mint_mark`: `String` (e.g. `"P"`, `"D"`, `"S"`, `"W"`, `""`)
- `'Mint Mark'`: `String` — transitional dual-write kept in sync with `mint_mark` during Phases 1–6, then removed in **Phase 7 (Technical Debt Sunset)**.

### 2.2 `CoinModel` (`numista_mobile/lib/models/coin_model.dart`)
- **Current state:** `CoinModel` has `final String mintMark;` (line 7) defaulting to `''` (line 84), read in `fromMap` (lines 171–174) via `data['Mint Mark'] ?? data['mintMark'] ?? data['MintMark'] ?? ''`, and written in `toFirestore` (line 251) as `'Mint Mark': mintMark`.
- **Planned changes:**
  1. Add `final String mint;` to `CoinModel` fields and constructor (`this.mint = ''`).
  2. Update `CoinModel.fromMap` to use `MintHelpers.readMintFacility(data)` and `MintHelpers.readMintMark(data)`, reading `mint` and `mint_mark` first before falling back to `'Mint Mark'`, `'mintMark'`, `'MintMark'`.
  3. Update `CoinModel.toFirestore()` (Phases 1–6) to emit:
     ```dart
     'mint': mint,
     'mint_mark': mintMark,
     'Mint Mark': mintMark, // transitional dual-write; removed in Phase 7
     ```
  4. Update `_splitYearMint(String rawYear, String rawMint)` so combined strings like `"2006D"` extract `mint_mark = "D"` without mutating `mint` silently on read.

### 2.3 Canonical Mint Normalization Table (Deterministic Python Rules)
Evaluated in top-to-bottom order on write, import, and migration:

| # | `mint_mark` (normalized) | Exact Deterministic Predicate (`is_us = country in {"USA", "US", "United States", ""}`) | Derived `mint` (facility) |
|---|---|---|---|
| 1 | `"P"` | `is_us` | `"Philadelphia"` |
| 2 | `"D"` | `is_us and int_year is not None and 1838 <= int_year <= 1861` | `"Dahlonega"` |
| 3 | `"D"` | `is_us and (int_year is None or int_year >= 1906)` | `"Denver"` |
| 4 | `"C"` | `is_us and int_year is not None and 1838 <= int_year <= 1861` | `"Charlotte"` |
| 5 | `"S"` | `is_us` | `"San Francisco"` |
| 6 | `"W"` | `is_us` | `"West Point"` |
| 7 | `"O"` | `is_us` | `"New Orleans"` |
| 8 | `"CC"` | `is_us` | `"Carson City"` |
| 9 | `""` (blank) | **West Point NMM:** `is_us and (retailer_item_no.upper() in {"26XE", "26XH"} or (year == "2026" and ("morgan" in series_or_denom_lower or "peace" in series_or_denom_lower) and ("enhanced" in strike_type.lower() or "enhanced" in variety.lower() or strike_type.strip().upper() == "EU" or variety.strip().upper() == "EU")))` | `"West Point"` (`mint_mark` stays `""`) |
| 10 | `""` (blank) | **Philadelphia NMM:** `is_us and not rule_9 and (unique_catalog_match(mint_facility="Philadelphia", mint_mark_on_coin in {False, None, ""}) or (int_year is not None and int_year <= 1979 and not is_war_nickel_1942_1945_p) or (strike_type_or_variety_is_philly_nmm))` | `"Philadelphia"` (`mint_mark` stays `""`) |
| 11 | `""` (blank) | Non-US coin, or US coin with insufficient/ambiguous metadata | `""` (`mint_mark` stays `""`) |

*Sanitization rule for legacy dirty values:* Before evaluating rules 1–11, if raw `mint_mark.strip().lower()` is in `{"none", "(none)", "null", "n/a", "nmm", "no mint mark", "philadelphia"}`:
- Set `mint_mark = ""`.
- If raw value was `"nmm"`, `"no mint mark"`, or `"philadelphia"` (and `is_us` is `True`), pass `raw_mint = "Philadelphia"` so `mint` resolves to `"Philadelphia"` even if series/year is sparse.

---

## 3. Deliverable 2: Dual-Key Reader Helpers & Legacy Overwrite Protection

### 3.1 Dart Helper (`numista_mobile/lib/utils/mint_helpers.dart` — new utility)
All Dart readers will call centralized, null-safe helpers:

```dart
class MintHelpers {
  /// Dual-key reader for on-coin mint mark.
  /// Priority: `mint_mark` -> `'Mint Mark'` -> `mintMark` -> `MintMark`.
  /// Sanitizes placeholder strings ("none", "(none)", "null", "n/a", "nmm", "no mint mark") to "".
  static String readMintMark(Map<String, dynamic> data) { ... }

  /// Dual-key reader for mint facility.
  /// Priority: `mint` -> `mint_facility`. Returns "" if absent.
  static String readMintFacility(Map<String, dynamic> data) { ... }

  /// Display formatter:
  /// - compact=true (badges/chips/table): "NMM" when mint=="Philadelphia" && mint_mark=="", else mint_mark
  /// - compact=false (detail view): "No Mint Mark" when mint=="Philadelphia" && mint_mark==""
  static String formatMintMarkForDisplay(String mint, String mintMark, {bool compact = false}) { ... }
  static String formatMintFacilityAndMark(String mint, String mintMark) { ... }
}
```

### 3.2 Python Helper (`numista_backend/services/mint_helpers.py` — new module)
Mirrors the exact priority order and §2.3 normalization table:

```python
def read_mint_mark(doc: dict) -> str: ...
def read_mint_facility(doc: dict) -> str: ...

def is_west_point_nmm(
    year: str = "",
    series: str = "",
    denomination: str = "",
    variety: str = "",
    strike_type: str = "",
    retailer_item_no: str = "",
    country: str = "United States",
) -> bool:
    """Exact programmatic implementation of Table §2.3 Rule 9."""

def resolve_two_field_mint(
    raw_mint_mark: str = "",
    raw_mint: str = "",
    year: str = "",
    series: str = "",
    denomination: str = "",
    country: str = "United States",
    variety: str = "",
    strike_type: str = "",
    retailer_item_no: str = "",
) -> tuple[str, str]:
    """Returns (mint_facility, mint_mark) per Table §2.3."""
```

### 3.3 Legacy Overwrite Hazard Mitigation (Firestore Write-Sync)
**Hazard:** Mobile clients (`coin_detail_screen.dart:4546, 4600`) write directly to Firestore `users/{userId}/coins/{coinId}`. If an older app version updates `'Mint Mark'` on a document that *already* has `mint_mark` (from migration or a newer client), `mint_mark` would become stale and shadow the newer `'Mint Mark'` because `readMintMark` prefers `mint_mark`.

**Mitigation (Two-Layer Defense — Sunset in Phase 7):**
1. **Firestore Cloud Function Trigger (`syncLegacyMintMarkOnUpdate` on `users/{userId}/coins/{coinId}`):**
   - Fires on `onDocumentUpdated`.
   - Compares `before` and `after` snapshots:
     - **Case A (Legacy client write):** `after['Mint Mark'] != before['Mint Mark']` **AND** `after['mint_mark'] == before['mint_mark']` (meaning `'Mint Mark'` changed without touching `mint_mark`).
       - Action: Recompute `(new_mint, new_mm) = resolve_two_field_mint(raw_mint_mark=after['Mint Mark'], ...)` and perform a single idempotent `after.ref.update({'mint_mark': new_mm, 'mint': new_mint})`, emitting a structured metric log `legacy_mint_mark_sync_count` (zero PII).
     - **Case B (New client write):** `mint_mark` changed alongside `'Mint Mark'`, or both are equal → **no-op** (prevents infinite trigger loops).
2. **Backend Route Interceptor (`main.py` / `import_routes.py`):**
   - Any backend endpoint that updates a coin document must write `mint`, `mint_mark`, and `'Mint Mark'` together via `resolve_two_field_mint()`.
3. **Rollout Order:** Deploy the Cloud Function *before* running Phase 5 migration so any legacy client edits during or after migration are immediately synchronized.

---

## 4. Deliverable 3: Write & Import Path Updates

Every write and import path must populate **both** `mint` and `mint_mark` at ingestion time:
1. **Manual Entry & Edit** (`numista_mobile/lib/screens/add_coins_hub.dart`, `coin_detail_screen.dart` `_saveEdits`):
   - Add facility selector/auto-fill alongside Mint Mark input; if user leaves Mint Mark blank for a US Philadelphia NMM year/series, set `mint = "Philadelphia"`, `mint_mark = ""`.
2. **CSV Import** (`numista_mobile/lib/screens/add_coins_hub.dart` CSV wizard ~line 6128, `numista_backend/main.py` Golden Schema mapping ~line 715):
   - Accept optional `Mint` / `Mint Facility` column in addition to `Mint Mark`. Run `resolve_two_field_mint` per row.
3. **PCGS Import** (`numista_mobile/lib/services/pcgs_import_service.dart` `mapToFirestoreSchema` ~line 216):
   - Read `pcgsData['MintMark']` → `mint_mark` (leave blank if blank), derive `mint` via `resolveTwoFieldMint` using `year`, `seriesName`, `denomination`, `country`.
4. **Checklist / Program Batch Add** (`numista_mobile/lib/screens/program_manager_screen.dart` ~line 2127, `numista_backend/main.py` ~line 8918, `numista_backend/services/checklist_parser.py` ~line 312):
   - Stop defaulting blank checklist varieties to `mint_mark = "P"` in `checklist_parser.py`! Set `mint = "Philadelphia"`, `mint_mark = ""` for NMM slots, and `mint = "West Point"`, `mint_mark = ""` for `EU` slots.
5. **Backend Ingestion & AI Identify** (`numista_backend/routes/import_routes.py`, `numista_backend/services/mint_nomenclature_service.py`, `numista_backend/main.py`):
   - Update `resolve_coin_catalog_metadata` to return both `mint` and `mint_mark`, and write all three keys (`mint`, `mint_mark`, `'Mint Mark'`) to Firestore during Phases 1–6.

---

## 5. Deliverable 4: Migration Script (Dry-Run & Rollback Capable)

**Target Path:** `numista_backend/scripts/migrate_two_field_mint.py`

### 5.1 Behavior & Safety Controls
- **Default mode is `--dry-run`** (zero Firestore writes). Live writes require explicit `--execute --confirm-token=YES` AND Founder Eric's typed `YES` prior to invocation.
- **Idempotent:** Skips documents that already have both `mint` and `mint_mark` keys present unless `--force-recheck` is passed.
- **Zero PII:** Logs only anonymized counters, document IDs (never user emails, names, notes, costs, or storage locations — hash or omit user segment in console output), and aggregate rule-hit breakdowns.
- **Scope:** Queries Firestore `db.collection_group("coins")` (covering `users/{userId}/coins/{coinId}`), optionally scoped by `--limit N` for canary verification.

### 5.2 Forward Migration Algorithm (`--dry-run` / `--execute`)
1. Read `raw_mm = read_mint_mark(doc)` and `raw_mint = read_mint_facility(doc)`.
2. Read `year`, `program_series`, `denomination`, `country`, `variety`, `strike_type`, `retailer_item_no`.
3. Compute `(new_mint, new_mm) = resolve_two_field_mint(...)` per Table §2.3.
4. **Dry-Run Report Output:**
   - Total documents scanned
   - Already migrated (skipped)
   - Would update (broken down by rule #1–#11: explicit mark → facility, Philly NMM, West Point NMM, dirty `mint_mark` sanitized, ambiguous/non-US left `mint = ""`)
   - Sample anonymized before/after pairs (up to 10 per category, zero PII).
5. **Batching (`--execute`):** Writes via Firestore `WriteBatch` (max 400 ops/batch) after appending each pre-mutation record `{doc_path, had_mint, prev_mint, had_mint_mark, prev_mint_mark, prev_legacy_mint_mark}` to `scratch/mint_migration_backup_<timestamp>.jsonl` (gitignored).

### 5.3 Rollback Mode (`--rollback`)
- **CLI Arguments:** `python migrate_two_field_mint.py --rollback --backup-file=<path> --confirm-token=YES` (dry-run if `--confirm-token=YES` is omitted).
- **File-Reading Loop & Restoration Logic:**
  1. Validate `--backup-file` exists and is readable JSONL.
  2. Stream lines from the JSONL file; for each record:
     - Resolve `doc_ref = db.document(record["doc_path"])`.
     - Build `restore_payload`:
       - If `had_mint` is `True`, set `'mint': record['prev_mint']`; else set `'mint': firestore.DELETE_FIELD`.
       - If `had_mint_mark` is `True`, set `'mint_mark': record['prev_mint_mark']`; else set `'mint_mark': firestore.DELETE_FIELD`.
       - Restore `'Mint Mark': record['prev_legacy_mint_mark']` if present.
     - Queue `batch.update(doc_ref, restore_payload)`.
  3. Commit `WriteBatch` every 400 operations and flush remainder at EOF.
  4. Print summary: total records read, restored count, and any missing/failed doc paths.

---

## 6. Deliverable 5: List of Files Needing Reader / Logic Updates

### 6.1 Flutter / Dart (`numista_mobile/lib/`)
| File | Current Usage | Planned Update |
|---|---|---|
| `models/coin_model.dart` | Single `mintMark` field; `fromMap` / `toFirestore` | Add `mint` field; dual-key readers in `fromMap`; write `mint` + `mint_mark` (+ `'Mint Mark'` until Phase 7) in `toFirestore` |
| `utils/mint_helpers.dart` *(new)* | N/A | Centralized `readMintMark`, `readMintFacility`, `formatMintMarkForDisplay`, `formatMintFacilityAndMark` |
| `utils/slot_resolver.dart` | `_mintMark()` + 15+ `mintMark.isEmpty \|\| mintMark == 'NONE'` branches (lines 198, 735–844) | Read both `mint` and `mint_mark`; match Philadelphia NMM slots via `mint == 'Philadelphia' && mintMark.isEmpty` |
| `services/mint_product_lookup_service.dart` *(NET-810)* | Blank `mintMark` → `'Philadelphia'` heuristic (§5.2 / §7.1) | **Phase 6:** Remove blank→Philly heuristic; join directly on `coin.mint` (`mint_facility`) |
| `screens/coin_detail_screen.dart` | Displays `coin.mintMark` only (lines 361, 729, 1000, 1528, 2907, 2917); edits `'Mint Mark'` (line 427) | Display facility + NMM/mark (see §7); edit both `mint` and `mint_mark` |
| `screens/my_collection_screen.dart` | `_F.mintMark`, `_rowField(m, 'mint_mark', _F.mintMark)`, composite dedup key (lines 52, 578, 691, 879, 1038, 2999, 3243, 3431, 4167, 4439) | Use `MintHelpers.readMintMark` / `readMintFacility`; show facility & NMM in table/cards |
| `inventory_gallery.dart` | `data['Mint Mark']` (lines 143–168) | Use `MintHelpers.readMintMark` + `readMintFacility`; render NMM/facility cleanly |
| `screens/home_dashboard.dart` | `data['Mint Mark']` (line 800) | Use `MintHelpers.readMintMark` |
| `screens/program_manager_screen.dart` | `variety.label == 'No Mint Mark' ? 'NMM'`, batch-add payload `mint_mark` (lines 1481, 2127) | Send both `mint` and `mint_mark` on batch-add; use `MintHelpers` |
| `screens/add_coins_hub.dart` | Manual, camera, cert, CSV import paths (lines 73, 333, 477, 758, 2134, 2309, 4212, 4725, 5919, 6208) | Populate both `mint` and `mint_mark` on all write/import paths |
| `services/pcgs_import_service.dart` | `mapToFirestoreSchema` sets `'Mint Mark': mintMark` (line 251) | Emit `mint` + `mint_mark` (+ `'Mint Mark'` until Phase 7) |
| `services/backup_export_service.dart` | CSV export reads `map['Mint Mark'] ?? map['mint_mark']` (line 267) | Export `Mint` (facility) column + `Mint Mark` (via `MintHelpers`) |
| `services/coin_search_service.dart` | Search/filter on mint mark | Dual-key read `mint` and `mint_mark` |
| `services/set_expansion_helper.dart` & `set_grouping_service.dart` | Set child mint inheritance / grouping | Preserve/propagate `mint` + `mint_mark` |
| `services/epn_service.dart` & `wishlist_service.dart` | Query/match coins | Dual-key read via `MintHelpers` |

### 6.2 Python Backend & Cloud Functions (`numista_backend/`)
| File | Current Usage | Planned Update |
|---|---|---|
| `services/mint_helpers.py` *(new)* | N/A | `read_mint_mark`, `read_mint_facility`, `is_west_point_nmm`, `resolve_two_field_mint` |
| `services/mint_nomenclature_service.py` | `resolve_coin_catalog_metadata` returns `mint_mark` only (line 132) | Return both `mint` and `mint_mark` |
| `services/checklist_parser.py` | Defaults missing `mint_mark` to `"P"` (line 312) | Use `resolve_two_field_mint` (blank stays `""`, `mint = "Philadelphia"`) |
| `services/duplicate_check.py` | Queries `Mint Mark` / `mint_mark` (lines 43, 54, 71) | Use `read_mint_mark` + `read_mint_facility` for duplicate matching |
| `routes/import_routes.py` | Reads `mint_mark` / `Mint Mark` (lines 126, 177) | Populate and normalize `mint`, `mint_mark` (+ `'Mint Mark'` until Phase 7) |
| `main.py` | Golden schema mapping, batch-add, cert lookup, AI identify, CSV export, `execute_add_coin` | Use `mint_helpers.py` on all read/write/export endpoints |
| `services/greysheet_service.py`, `us_mint_catalog_service.py`, `catalog_verifier.py` | Lookup by `mint_mark` | Accept `mint` + `mint_mark` |
| `scan_service/collection_inventory.py`, `estate_pdf_builder.py`, `services/passport_pdf_generator.py` | Render coin mint in reports/PDFs | Use `read_mint_facility` + `read_mint_mark` (render NMM when Philly + blank) |
| `scripts/migrate_two_field_mint.py` *(new)* | N/A | Dry-run, execute, `--rollback`, and Phase 7 `--prune-legacy-key` |
| Cloud Function `syncLegacyMintMarkOnUpdate` *(new)* | N/A | Syncs legacy `'Mint Mark'` updates into `mint` + `mint_mark` (§3.3); sunset in Phase 7 |

---

## 7. Deliverable 6: Display Layer Note — Rendering `NMM` & Facility

**Rule:** Always show the facility when known; when `mint_mark` is blank (`""`) and `mint` is `"Philadelphia"`, render `"NMM"` (compact) or `"No Mint Mark"` (detail).

- **Detail Screen (`_DetailsTab` in `coin_detail_screen.dart`):**
  - Show two distinct, clear tiles:
    - `Mint Facility`: `coin.mint` (e.g. `"Philadelphia"`, `"Denver"`) — shown whenever `coin.mint.isNotEmpty`.
    - `Mint Mark`: `coin.mintMark.isNotEmpty ? coin.mintMark : (coin.mint == 'Philadelphia' ? 'No Mint Mark' : '')`.
  - In prose/summary headers (e.g. `coin_detail_screen.dart:361, 729, 2907` and `inventory_gallery.dart:163`):
    - If `mintMark.isNotEmpty`: `1921-D Morgan Dollar` (or `Denver (D)`).
    - If `mintMark.isEmpty && mint == 'Philadelphia'`: `1921 (NMM) Morgan Dollar` / `Philadelphia (NMM)` (never `1921-P`!).
    - If `mintMark.isEmpty && mint.isEmpty`: `1921 Morgan Dollar` (omit mark & facility cleanly).
- **Compact Chips / Table Columns (`my_collection_screen.dart`, `program_manager_screen.dart`):**
  - Mint column / variety chip: show `"NMM"` when `mint == "Philadelphia" && mint_mark == ""`, otherwise `mint_mark`. Tooltip or secondary label shows `"Philadelphia (No Mint Mark)"`.

---

## 8. Phased Execution, NET-810 Cleanup & Technical Debt Sunset

1. **Phase 1 — Helpers & Schema:** Add `mint_helpers.dart`, `mint_helpers.py`, and update `CoinModel` (`mint` + `mint_mark` with dual-key readers and transitional dual-write).
2. **Phase 2 — Write, Import & Legacy-Sync Paths:** Update manual entry, CSV, PCGS, checklist/batch-add, backend ingest, and deploy `syncLegacyMintMarkOnUpdate` (§3.3).
3. **Phase 3 — Readers, Counting, Matching & Display:** Update `SlotResolver`, collection screens, duplicate check, and UI display (`NMM` / `No Mint Mark` + facility).
4. **Phase 4 — Migration Dry-Run:** Run `migrate_two_field_mint.py --dry-run`; review counts and anonymized sample diffs with Founder Eric.
5. **Phase 5 — Migration Execute (Gated):** Only after Founder Eric's explicit typed `YES`, run `migrate_two_field_mint.py --execute --confirm-token=YES` with JSONL backup snapshot. Verify 100% coverage of US coins.
6. **Phase 6 — Remove NET-810 Workaround:** Remove the blank `mintMark == ''` → `'Philadelphia'` fallback in `MintProductLookupService.lookupForCoin` (NET-810 §5.2 / §7.1) and join directly on `coin.mint` (`mint_facility`). Remove legacy `mintMark.isEmpty` Philadelphia assumptions in `SlotResolver`.
7. **Phase 7 — Technical Debt Sunset (Decommission Dual-Write & Cloud Function):**
   - **Entry Gate (all 3 required):**
     1. Minimum mobile app version supporting two-field mint is enforced / all active clients upgraded.
     2. Cloud Function `syncLegacyMintMarkOnUpdate` metric `legacy_mint_mark_sync_count == 0` for **14 consecutive days**.
     3. `migrate_two_field_mint.py --dry-run` reports **0** documents missing `mint` or `mint_mark`.
   - **Sunset Actions:**
     1. Remove `'Mint Mark'` from `CoinModel.toFirestore()` and all backend/import writers (`main.py`, `import_routes.py`, `pcgs_import_service.dart`, `add_coins_hub.dart`).
     2. Delete / undeploy `syncLegacyMintMarkOnUpdate` Cloud Function to eliminate unnecessary compute.
     3. *(Optional, gated by Founder Eric's typed `YES`)* Run `migrate_two_field_mint.py --prune-legacy-key --confirm-token=YES` to `firestore.DELETE_FIELD` the deprecated `'Mint Mark'` key from existing documents. (Dual-key readers in `MintHelpers` remain safe no-ops if any historical export/backup still has `'Mint Mark'`.)

---

## 9. Deliverable 7: Rollback Notes

- **Code Rollback (Phases 1–3, 6):**
  - Because Phase 1–3 readers are **dual-key**, reverting any UI, `SlotResolver`, or NET-810 commit via `git revert <sha>` on `dev` is safe and non-destructive — legacy `'Mint Mark'` remains intact on existing and newly written documents during Phases 1–6.
  - Phase 6 (removing NET-810's blank→Philly heuristic) MUST NOT be merged until Phase 5 migration is verified; if an issue is found post-Phase 6, `git revert` of the Phase 6 commit immediately restores the heuristic.
- **Data Rollback (Phase 5 Migration):**
  - `migrate_two_field_mint.py --execute` writes `scratch/mint_migration_backup_<timestamp>.jsonl` before any mutation.
  - Running `migrate_two_field_mint.py --rollback --backup-file=<path> --confirm-token=YES` (§5.3) restores every modified document in `WriteBatch` chunks (400 ops/batch) and deletes `mint` / `mint_mark` via `firestore.DELETE_FIELD` if they were not present pre-migration.
- **Branch Safety:** All work stays on `dev` (or a feature branch off `dev`); `main` is never touched.

---

## 10. Execution-Readiness Verification Matrix

Before each phase is declared complete, the following machine-checkable commands must exit `0`:
- **Dart / Flutter (Phases 1–3, 6, 7):**
  - `flutter analyze` (in `numista_mobile/`) → 0 errors.
  - `flutter test test/mint_helpers_test.dart test/slot_resolver_phase4a_test.dart test/slot_resolver_washington_test.dart` → 100% pass (covering `MintHelpers` dual-key priority, dirty value sanitization, NMM display formatting, and `26XE`/`26XH` West Point NMM vs `1921` Morgan Philadelphia NMM).
- **Python Backend (Phases 1–5):**
  - `pytest numista_backend/tests/test_mint_helpers.py numista_backend/tests/test_checklist_parser.py numista_backend/tests/test_migrate_two_field_mint.py` → 100% pass (covering Rules 1–11, `--dry-run` zero-write guarantee, `--execute` backup JSONL creation, and `--rollback` field restoration).
- **Pre-Migration Live Gate (Phase 4 → Phase 5):**
  - `python numista_backend/scripts/migrate_two_field_mint.py --dry-run` completes with 0 unhandled exceptions and zero PII in output.
