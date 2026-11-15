# PLAN: Two-Field Mint Model (`mint` + `mint_mark`) — Follow-on to NET-810

- **Version:** v1.0
- **Date:** 2026-11-13
- **Status:** **PLAN ONLY — FOR REVIEW** (Zero code changes, zero Firestore writes, zero deploys)
- **Target Review Folder:** `For SAG/13 NOV 2026/NMM/`
- **Baseline Branch:** `dev` (strictly no `main` touches; `origin/main` locked)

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

### 2.1 Golden Firestore Schema (snake_case + legacy compatibility)
Each coin document in Firestore will carry:
- `mint`: `String` (e.g. `"Philadelphia"`, `"Denver"`, `"San Francisco"`, `"West Point"`, `""`)
- `mint_mark`: `String` (e.g. `"P"`, `"D"`, `"S"`, `"W"`, `""`)
- Legacy `'Mint Mark'` may continue to be written during the transition window if required by unmigrated readers, or synced from `mint_mark` until all readers are updated, then deprecated.

### 2.2 `CoinModel` (`numista_mobile/lib/models/coin_model.dart`)
- **Current state:** `CoinModel` has `final String mintMark;` (line 8) defaulting to `''` (line 84), read in `fromMap` (lines 171–174) via `data['Mint Mark'] ?? data['mintMark'] ?? data['MintMark'] ?? ''`, and written in `toFirestore` (line 251) as `'Mint Mark': mintMark`.
- **Planned changes:**
  1. Add `final String mint;` to `CoinModel` fields and constructor (`this.mint = ''`).
  2. Update `CoinModel.fromMap` to use the new dual-key reader helpers (`readMintFacility(data)` and `readMintMark(data)`), reading `mint` and `mint_mark` first before falling back to `'Mint Mark'`, `'mintMark'`, `'MintMark'`.
  3. Update `CoinModel.toFirestore()` to emit:
     ```dart
     'mint': mint,
     'mint_mark': mintMark,
     'Mint Mark': mintMark, // transitional dual-write for legacy readers until Phase 6
     ```
  4. Update `_splitYearMint(String rawYear, String rawMint)` so combined strings like `"2006D"` extract `mint_mark = "D"` without mutating `mint` unless `mint` is empty (in which case `deriveFacilityFromMintMark` may populate `mint` on write/import, not silently on read).

### 2.3 Canonical Mint Normalization Table (Shared Dart & Python Rules)
| `mint_mark` (on coin) | Context (Country / Year / Series) | Derived `mint` (facility) |
|---|---|---|
| `"P"` | US Coin | `"Philadelphia"` |
| `"D"` | US Coin, `year >= 1906` | `"Denver"` |
| `"D"` | US Coin, `1838 <= year <= 1861` (gold) | `"Dahlonega"` |
| `"C"` | US Coin, `1838 <= year <= 1861` (gold) | `"Charlotte"` |
| `"S"` | US Coin | `"San Francisco"` |
| `"W"` | US Coin | `"West Point"` |
| `"O"` | US Coin | `"New Orleans"` |
| `"CC"` | US Coin | `"Carson City"` |
| `""` (blank) | US Coin, series/year indicates Philadelphia NMM (or `catalog_public_v1.json` unique match with `mint_facility == "Philadelphia"` and `mint_mark_on_coin == false/null`) | `"Philadelphia"` (`mint_mark` stays `""`) |
| `""` (blank) | US Coin, `EU` / West Point NMM (e.g. 2026 Morgan/Peace Enhanced Unc `26XE`/`26XH`) | `"West Point"` (`mint_mark` stays `""`) |
| `""` (blank) | Non-US or ambiguous/insufficient metadata | `""` (`mint_mark` stays `""`) |

*Sanitization rule for legacy dirty values:* If incoming `Mint Mark` / `mint_mark` is `"None"`, `"none"`, `"(none)"`, `"NMM"`, `"No Mint Mark"`, or `"Philadelphia"`, sanitize `mint_mark` to `""` (and set `mint = "Philadelphia"` if `"Philadelphia"` or `"NMM"`/`"No Mint Mark"` in US context).

---

## 3. Deliverable 2: Dual-Key Reader Helpers

### 3.1 Dart Helper (`numista_mobile/lib/utils/mint_helpers.dart` — new utility)
All Dart readers will call centralized, null-safe helpers instead of ad-hoc `data['Mint Mark'] ?? data['mint_mark']` chains:

```dart
class MintHelpers {
  static const Map<String, String> _markToFacility = {
    'P': 'Philadelphia',
    'S': 'San Francisco',
    'W': 'West Point',
    'O': 'New Orleans',
    'CC': 'Carson City',
  };

  /// Dual-key reader for on-coin mint mark.
  /// Priority: snake_case `mint_mark` -> legacy `Mint Mark` -> `mintMark` -> `MintMark`.
  /// Sanitizes placeholder strings ("none", "null", "n/a", "nmm", "no mint mark") to "".
  static String readMintMark(Map<String, dynamic> data) { ... }

  /// Dual-key reader for mint facility.
  /// Priority: snake_case `mint` -> `mint_facility` -> `Mint` (only if full facility name).
  /// Never invents a facility on read if absent; returns "" when unmigrated.
  static String readMintFacility(Map<String, dynamic> data) { ... }

  /// Display formatter:
  /// - compact=true (badges/chips/table): "NMM" when mint=="Philadelphia" && mint_mark=="", else mint_mark
  /// - compact=false (detail view): "No Mint Mark" when mint=="Philadelphia" && mint_mark==""
  /// - formatWithFacility: always includes facility when known (e.g., "Philadelphia (NMM)", "Denver (D)")
  static String formatMintMarkForDisplay(String mint, String mintMark, {bool compact = false}) { ... }
  static String formatMintFacilityAndMark(String mint, String mintMark) { ... }
}
```

### 3.2 Python Helper (`numista_backend/services/mint_helpers.py` — new module)
Mirror the exact priority order in Python for all backend routes, import parsers, and migration scripts:

```python
def read_mint_mark(doc: dict) -> str:
    """Read `mint_mark` first, then `Mint Mark`, `mintMark`, `MintMark`. Sanitize 'none'/'null'/'nmm' -> ''."""

def read_mint_facility(doc: dict) -> str:
    """Read `mint` first, then `mint_facility`. Returns '' if absent."""

def resolve_two_field_mint(
    raw_mint_mark: str = "",
    raw_mint: str = "",
    year: str = "",
    series: str = "",
    denomination: str = "",
    country: str = "United States",
    variety: str = "",
    strike_type: str = "",
) -> tuple[str, str]:
    """
    Returns (mint_facility, mint_mark) for write/import/migration paths.
    - Preserves on-coin mint_mark (never invents 'P' when blank).
    - Derives 'Philadelphia' when US coin + blank mint_mark + series/year indicates Philly NMM.
    """
```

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
   - Update `resolve_coin_catalog_metadata` to return both `mint` and `mint_mark`, and write both to Firestore.

---

## 5. Deliverable 4: Migration Script (Dry-Run Capable)

**Target Path:** `numista_backend/scripts/migrate_two_field_mint.py`

### 5.1 Behavior & Safety Controls
- **Default mode is `--dry-run`** (zero Firestore writes). Live writes require explicit `--execute --confirm-token=YES` AND Founder Eric's typed `YES` prior to invocation.
- **Idempotent:** Skips documents that already have both `mint` (key present) and `mint_mark` (key present) unless `--force-recheck` is passed.
- **Zero PII:** Logs only anonymized counters, doc IDs (never user emails, names, notes, costs, or storage locations), and aggregate rule-hit breakdowns.
- **Scope:** Scans `coins` collection (and any collection-group `coins` if applicable, configurable via `--collection`).

### 5.2 Resolution Algorithm per Document
1. Read `raw_mm = read_mint_mark(doc)` and `raw_mint = read_mint_facility(doc)`.
2. Read `year`, `program_series`, `denomination`, `country`, `variety`, `strike_type`.
3. Compute `(new_mint, new_mm) = resolve_two_field_mint(...)`:
   - `new_mm` preserves the original on-coin mark (blank stays `""`; dirty `"None"`/`"NMM"`/`"No Mint Mark"` → `""`).
   - `new_mint` is derived from `new_mm` + `year` + `country` (for explicit marks) OR from US Philadelphia NMM rules / `catalog_public_v1.json` lookup (when `new_mm == ""` and US coin).
   - If `new_mm == ""` and series/year is ambiguous or non-US, set `new_mint = ""` and log to `ambiguous_count` (never guess).
4. **Dry-Run Report Output:**
   - Total documents scanned
   - Already migrated (skipped)
   - Would update:
     - Explicit mark → facility mapped (broken down by facility: Philadelphia, Denver, San Francisco, West Point, New Orleans, Carson City, etc.)
     - Blank `mint_mark` → `mint = "Philadelphia"`, `mint_mark = ""`
     - Blank `mint_mark` → `mint = "West Point"` (e.g. 2026 EU)
     - Dirty `mint_mark` sanitized (`"None"`/`"NMM"` → `""`)
     - Ambiguous / Non-US left `mint = ""`
   - Sample anonymized before/after pairs (up to 10 per category, zero PII).
5. **Batching:** In `--execute` mode, writes via Firestore `WriteBatch` (max 400 ops/batch) with a rollback snapshot JSONL (`scratch/mint_migration_backup_<timestamp>.jsonl`, gitignored) storing `{doc_path, prev_mint, prev_mint_mark, prev_Mint_Mark}` before any mutation.

---

## 6. Deliverable 5: List of Files Needing Reader / Logic Updates

### 6.1 Flutter / Dart (`numista_mobile/lib/`)
| File | Current Usage | Planned Update |
|---|---|---|
| `models/coin_model.dart` | Single `mintMark` field; `fromMap` / `toFirestore` | Add `mint` field; dual-key readers in `fromMap`; write `mint` + `mint_mark` in `toFirestore` |
| `utils/mint_helpers.dart` *(new)* | N/A | Centralized `readMintMark`, `readMintFacility`, `formatMintMarkForDisplay`, `formatMintFacilityAndMark` |
| `utils/slot_resolver.dart` | `_mintMark()` + 15+ `mintMark.isEmpty \|\| mintMark == 'NONE'` branches (lines 198, 735–844) | Read both `mint` and `mint_mark`; match Philadelphia NMM slots via `mint == 'Philadelphia' && mintMark.isEmpty` (and legacy fallback during transition) |
| `services/mint_product_lookup_service.dart` *(NET-810)* | Blank `mintMark` → `'Philadelphia'` heuristic (§5.2 / §7.1) | **Phase 6:** Remove blank→Philly heuristic; join directly on `coin.mint` (`mint_facility`) |
| `screens/coin_detail_screen.dart` | Displays `coin.mintMark` only (lines 361, 729, 1000, 1528, 2907, 2917); edits `'Mint Mark'` (line 427) | Display facility + NMM/mark (see §7); edit both `mint` and `mint_mark` |
| `screens/my_collection_screen.dart` | `_F.mintMark`, `_rowField(m, 'mint_mark', _F.mintMark)`, composite dedup key (lines 52, 578, 691, 879, 1038, 2999, 3243, 3431, 4167, 4439) | Use `MintHelpers.readMintMark` / `readMintFacility`; show facility & NMM in table/cards |
| `inventory_gallery.dart` | `data['Mint Mark']` (lines 143–168) | Use `MintHelpers.readMintMark` + `readMintFacility`; render NMM/facility cleanly |
| `screens/home_dashboard.dart` | `data['Mint Mark']` (line 800) | Use `MintHelpers.readMintMark` |
| `screens/program_manager_screen.dart` | `variety.label == 'No Mint Mark' ? 'NMM'`, batch-add payload `mint_mark` (lines 1481, 2127) | Send both `mint` and `mint_mark` on batch-add; use `MintHelpers` |
| `screens/add_coins_hub.dart` | Manual, camera, cert, CSV import paths (lines 73, 333, 477, 758, 2134, 2309, 4212, 4725, 5919, 6208) | Populate both `mint` and `mint_mark` on all write/import paths |
| `services/pcgs_import_service.dart` | `mapToFirestoreSchema` sets `'Mint Mark': mintMark` (line 251) | Emit `mint` + `mint_mark` |
| `services/backup_export_service.dart` | CSV export reads `map['Mint Mark'] ?? map['mint_mark']` (line 267) | Export `Mint` (facility) column + `Mint Mark` (via `MintHelpers`) |
| `services/coin_search_service.dart` | Search/filter on mint mark | Dual-key read `mint` and `mint_mark` |
| `services/set_expansion_helper.dart` & `set_grouping_service.dart` | Set child mint inheritance / grouping | Preserve/propagate `mint` + `mint_mark` |
| `services/epn_service.dart` & `wishlist_service.dart` | Query/match coins | Dual-key read via `MintHelpers` |

### 6.2 Python Backend (`numista_backend/`)
| File | Current Usage | Planned Update |
|---|---|---|
| `services/mint_helpers.py` *(new)* | N/A | `read_mint_mark`, `read_mint_facility`, `resolve_two_field_mint` |
| `services/mint_nomenclature_service.py` | `resolve_coin_catalog_metadata` returns `mint_mark` only (line 132) | Return both `mint` and `mint_mark` |
| `services/checklist_parser.py` | Defaults missing `mint_mark` to `"P"` (line 312) | Use `resolve_two_field_mint` (blank stays `""`, `mint = "Philadelphia"`) |
| `services/duplicate_check.py` | Queries `Mint Mark` / `mint_mark` (lines 43, 54, 71) | Use `read_mint_mark` + `read_mint_facility` for duplicate matching |
| `routes/import_routes.py` | Reads `mint_mark` / `Mint Mark` (lines 126, 177) | Populate and normalize both `mint` and `mint_mark` |
| `main.py` | Golden schema mapping, batch-add, cert lookup, AI identify, CSV export, `execute_add_coin` | Use `mint_helpers.py` on all read/write/export endpoints |
| `services/greysheet_service.py`, `us_mint_catalog_service.py`, `catalog_verifier.py` | Lookup by `mint_mark` | Accept `mint` + `mint_mark` |
| `scan_service/collection_inventory.py`, `estate_pdf_builder.py`, `services/passport_pdf_generator.py` | Render coin mint in reports/PDFs | Use `read_mint_facility` + `read_mint_mark` (render NMM when Philly + blank) |
| `scripts/migrate_two_field_mint.py` *(new)* | N/A | Dry-run-capable Firestore backfill script |

---

## 7. Deliverable 6: Display Layer Note — Rendering `NMM` & Facility

**Rule:** Always show the facility when known; when `mint_mark` is blank (`""`) and `mint` is `"Philadelphia"`, render `"NMM"` (compact) or `"No Mint Mark"` (detail).

- **Detail Screen (`_DetailsTab` in `coin_detail_screen.dart`):**
  - Show two distinct, clear tiles (or combined facility + mark):
    - `Mint Facility`: `coin.mint` (e.g. `"Philadelphia"`, `"Denver"`) — shown whenever `coin.mint.isNotEmpty`.
    - `Mint Mark`: `coin.mintMark.isNotEmpty ? coin.mintMark : (coin.mint == 'Philadelphia' ? 'No Mint Mark' : '')`.
  - In prose/summary headers (e.g. `coin_detail_screen.dart:361, 729, 2907` and `inventory_gallery.dart:163`):
    - If `mintMark.isNotEmpty`: `1921-D Morgan Dollar` (or `Denver (D)`).
    - If `mintMark.isEmpty && mint == 'Philadelphia'`: `1921 (NMM) Morgan Dollar` / `Philadelphia (NMM)` (never `1921-P`!).
    - If `mintMark.isEmpty && mint.isEmpty`: `1921 Morgan Dollar` (omit mark & facility cleanly).
- **Compact Chips / Table Columns (`my_collection_screen.dart`, `program_manager_screen.dart`):**
  - Mint column / variety chip: show `"NMM"` when `mint == "Philadelphia" && mint_mark == ""`, otherwise `mint_mark`. Tooltip or secondary label shows `"Philadelphia (No Mint Mark)"`.

---

## 8. Phased Execution & NET-810 Cleanup Sequence

1. **Phase 1 — Helpers & Schema:** Add `mint_helpers.dart`, `mint_helpers.py`, and update `CoinModel` (`mint` + `mint_mark` with dual-key readers and transitional dual-write).
2. **Phase 2 — Write & Import Paths:** Update manual entry, CSV, PCGS, checklist/batch-add, and backend ingest to write both `mint` and `mint_mark`.
3. **Phase 3 — Readers, Counting, Matching & Display:** Update `SlotResolver`, collection screens, duplicate check, and UI display (`NMM` / `No Mint Mark` + facility).
4. **Phase 4 — Migration Dry-Run:** Run `migrate_two_field_mint.py --dry-run`; review counts and anonymized sample diffs with Founder Eric.
5. **Phase 5 — Migration Execute (Gated):** Only after Founder Eric's explicit typed `YES`, run `migrate_two_field_mint.py --execute --confirm-token=YES` with backup snapshot. Verify 100% coverage of US coins.
6. **Phase 6 — Remove NET-810 Workaround:** Remove the blank `mintMark == ''` → `'Philadelphia'` fallback in `MintProductLookupService.lookupForCoin` (NET-810 §5.2 / §7.1) and join directly on `coin.mint` (`mint_facility`). Remove legacy `mintMark.isEmpty` Philadelphia assumptions in `SlotResolver`.

---

## 9. Deliverable 7: Rollback Notes

- **Code Rollback (Phases 1–3, 6):**
  - Because Phase 1–3 readers are **dual-key** (reading `mint` / `mint_mark` first, falling back to `'Mint Mark'` / `mintMark`), reverting any UI, `SlotResolver`, or NET-810 commit via `git revert <sha>` on `dev` is safe and non-destructive — legacy `'Mint Mark'` remains intact on existing and newly written documents during the transition.
  - Phase 6 (removing NET-810's blank→Philly heuristic) MUST NOT be merged until Phase 5 migration is verified; if an issue is found post-Phase 6, `git revert` of the Phase 6 commit immediately restores the heuristic.
- **Data Rollback (Phase 5 Migration):**
  - `migrate_two_field_mint.py --execute` writes a local pre-mutation backup (`scratch/mint_migration_backup_<timestamp>.jsonl`) recording each modified document's path and prior `mint`, `mint_mark`, and `Mint Mark` values.
  - A `--rollback --backup-file=<path>` flag on `migrate_two_field_mint.py` restores every modified document to its exact pre-migration state in `WriteBatch` chunks (also gated by `--confirm-token=YES`).
- **Branch Safety:** All work stays on `dev` (or a feature branch off `dev`); `main` is never touched.
