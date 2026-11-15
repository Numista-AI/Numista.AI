# Plan v2: Catalog Enrichment & US/Territory Legal Tender Gap Audit

**Date:** 2026-11-13  
**Target Database:** `numista_backend/database/numista_coins.db`  
**Status:** PLAN ONLY — Zero database writes until Phase 1 report is reviewed and `--dry-run` is verified.  
**Constraint:** Non-US coins and tokens/exonumia are **ALLOWED** and must **NEVER** be deleted from `coins` or `definitive_reference`.

---

## 1. Live Database Schemas (MF-1)

Verified via `PRAGMA table_info` on `numista_backend/database/numista_coins.db`:

### `coins` (10,007 rows)
```sql
-- PRAGMA table_info("coins")
id            INTEGER  PRIMARY KEY
title         TEXT
issuer        TEXT
value         TEXT
composition   TEXT
mintage       INTEGER
also_known_as TEXT
category      TEXT
```

### `definitive_reference` (5,902 rows)
```sql
-- PRAGMA table_info("definitive_reference")
id              INTEGER  PRIMARY KEY
year            TEXT
denomination    TEXT
mint_mark       TEXT
variety         TEXT
note            TEXT
series          TEXT
category        TEXT
doc_id          TEXT     -- links to coins.id as 'ref_coin_type_<id>'
design_obverse  TEXT
design_reverse  TEXT
composition     TEXT
```

---

## Phase 1 — Read-Only Audit of the 4,105 Un-Enriched `coins` Rows

### 1.1 Exact SQL Diff Query (MF-1)
```sql
SELECT
    CASE
        WHEN c.issuer = 'United States' THEN 'United States'
        WHEN c.issuer IN ('Philippines', 'Puerto Rico', 'Hawaii', 'Panama Canal Zone', 'Danish West Indies', 'Guam') THEN 'US Territory'
        ELSE 'Foreign / Other'
    END AS issuer_bucket,
    COALESCE(NULLIF(TRIM(c.category), ''), '(empty)') AS category,
    COUNT(*) AS total_rows,
    SUM(CASE WHEN TRIM(COALESCE(c.title, '')) = '' THEN 1 ELSE 0 END) AS missing_title,
    SUM(CASE WHEN TRIM(COALESCE(c.composition, '')) = '' THEN 1 ELSE 0 END) AS missing_composition,
    SUM(CASE WHEN COALESCE(c.mintage, 0) = 0 THEN 1 ELSE 0 END) AS missing_mintage
FROM coins c
LEFT JOIN definitive_reference dr
    ON dr.doc_id = 'ref_coin_type_' || CAST(c.id AS TEXT)
WHERE dr.id IS NULL
GROUP BY issuer_bucket, category
ORDER BY total_rows DESC;
```

### 1.2 Phase 1 Output Schema & Sample Rows (MF-2)
The Phase 1 report will output a summary table with these exact columns:
- `issuer_bucket` (`United States` | `US Territory` | `Foreign / Other`)
- `category` (`TEXT`)
- `total_rows` (`INTEGER`)
- `missing_title` (`INTEGER`)
- `missing_composition` (`INTEGER`)
- `missing_mintage` (`INTEGER`)
- `already_in_json_but_not_loaded` (`INTEGER` — matched against `definitive_catalog_full.json`, `us_mint_sets_catalog.json`, `usmint_2026_catalog.json`)

**Sample Output Format (illustrative):**
| issuer_bucket | category | total_rows | missing_title | missing_composition | missing_mintage | already_in_json_but_not_loaded |
|---|---|---:|---:|---:|---:|---:|
| United States | dollar | 120 | 0 | 45 | 80 | 12 |
| US Territory | coin | 85 | 0 | 30 | 50 | 4 |
| Foreign / Other | (empty) | 3900 | 2 | 1500 | 2800 | 0 |

**Gate:** Phase 1 is strictly read-only. No writes occur until the Phase 1 report is reviewed.

---

## Phase 2 — Safe, Deterministic Enrichment (MF-3, MF-5)

### 2.1 Mandatory Backup & Rollback Guardrail
- **No-Delete Guarantee (MF-5):** Phase 2 **never deletes** rows from `coins` or `definitive_reference`.
- **Pre-Execution Backup:** Before any write, copy `numista_backend/database/numista_coins.db` to a timestamped backup in `numista_backend/database/backups/numista_coins_YYYYMMDD_HHMMSS.db.bak` (covering both `coins` and `definitive_reference`).

### 2.2 Script Signature & Flags (MF-3)
New script: `numista_backend/scripts/enrich_catalog.py`
```bash
# Step 1: Dry-run (default, US & US Territory only) — prints planned inserts/updates, writes nothing
python numista_backend/scripts/enrich_catalog.py --dry-run --scope us-only

# Step 2: Execute — creates timestamped .bak first, then commits in a single transaction
python numista_backend/scripts/enrich_catalog.py --execute --scope us-only
```
*(Optional `--scope all` flag may be passed only when explicitly intending to promote `Foreign / Other` rows.)*

### 2.3 Deterministic Eligibility & Schema Mapping Rules
A `coins` row not in `definitive_reference` is **eligible for promotion** if:
1. **Scope Filter:** `issuer_bucket IN ('United States', 'US Territory')` when `--scope us-only` (default) is active. `Foreign / Other` rows remain untouched in `coins`.
2. `TRIM(coins.title) != ''` and `TRIM(coins.issuer) != ''`
3. A valid `year` (or date range) can be parsed from `title` or matched from `definitive_catalog_full.json` / `us_mint_sets_catalog.json` / `usmint_2026_catalog.json`.
4. **Two-Layer Deduplication:**
   - Primary: `doc_id` is set deterministically to `'ref_coin_type_' || coins.id` (no duplicate `doc_id` allowed).
   - Secondary: Before inserting, check `definitive_reference` for an existing `(year, denomination, mint_mark, variety, series)` tuple so legacy rows with `NULL` or non-standard `doc_id` are never duplicated.
5. **Mint Mapping:** Populate `definitive_reference.mint_mark` using standardized mint-mark extraction (aligning with existing mint/mint-mark conventions in `catalog_service.py`).
6. Rows missing `composition` or `mintage` *may* still be promoted if `title`, `issuer`, and `year` are present, with `composition` left as `''` (never fabricating data).

---

## Phase 3 — US & US-Territory Legal Tender Gap Analysis (MF-4)

### 3.1 Canonical Taxonomy File
To avoid text-matching false negatives (e.g., `"Half Cent"` vs. `"1/2 Cent"`), Phase 3 will define a canonical JSON taxonomy:
`numista_backend/data/us_legal_tender_taxonomy.json`
Each entry specifies: `series_id`, `era_or_bucket`, `canonical_series`, `denomination_aliases`, `year_start`, `year_end`, `issuer_pattern`.

### 3.2 Field Mapping to `definitive_reference` (MF-4)
| Checklist Category | `definitive_reference` Fields Queried | Notes |
|---|---|---|
| Federal US Coinage | `series`, `denomination`, `year`, `category` | Cross-check `doc_id` → `coins.issuer = 'United States'` |
| US Paper Money / Notes | `series`, `denomination`, `year`, `category` | Note if paper money lives outside `coins` |
| Colonial / Continental | `series`, `denomination`, `year`, `variety` | Flag if absent from both tables |
| US Territories (US-Administered) | `doc_id` → `coins.issuer`, `series`, `year` | Philippines (1898–1946), Puerto Rico, Hawaii, Panama Canal Zone, Danish West Indies/USVI, Guam |

### 3.3 Missing Legal Tender Checklist Output Schema
Output file: `For SAG/13 NOV 2026/enriched Catalog/MISSING_LEGAL_TENDER_CHECKLIST.md` (and `.csv`), with columns:
- `series_id`
- `era_or_bucket`
- `canonical_series`
- `denomination`
- `expected_years`
- `found_count_in_definitive_ref`
- `status` (`MISSING` | `PARTIAL` | `COMPLETE`)
- `priority` (`P0` Federal/Major | `P1` Territorial/Notes | `P2` Colonial/Specialty)
