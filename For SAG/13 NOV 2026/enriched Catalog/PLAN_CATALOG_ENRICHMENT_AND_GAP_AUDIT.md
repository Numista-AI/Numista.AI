# Plan: Catalog Enrichment & US/Territory Legal Tender Gap Audit

**Date:** 2026-11-13  
**Target Database:** `numista_backend/database/numista_coins.db`  
**Constraint:** Non-US coins and tokens/exonumia are **ALLOWED** and must **NOT** be deleted. US & US-territory legal tender is the primary focus.

---

## Phase 1 — Audit the 4,105 Un-Enriched `coins` Rows
**Goal:** Understand why 4,105 of 10,007 rows in `coins` are not in `definitive_reference` (5,902 rows).

1. **Diff Query (`coins` vs `definitive_reference`):**
   - Join `coins.id` against `definitive_reference.doc_id` (`ref_coin_type_<id>`).
   - Break down the 4,105 un-enriched rows by:
     - `issuer` (United States vs. territories vs. foreign)
     - `category`
     - Presence of empty/missing fields (`title`, `value`, `composition`, `mintage`).
2. **Cross-Check Existing Catalog Artifacts:**
   - Compare un-enriched rows against `numista_backend/definitive_catalog_full.json`, `numista_backend/data/us_mint_sets_catalog.json`, and `numista_backend/usmint_2026_catalog.json`.
   - Identify any US/territory coins that are already in JSON/reference files but failed to load into `definitive_reference`.
3. **Output:**
   - Summary breakdown table of the 4,105 rows (US legal tender vs. US territories vs. non-US/tokens/exonumia).

---

## Phase 2 — Enrich Eligible Un-Enriched Rows
**Goal:** Promote and enrich valid US/territory (and other eligible) rows into `definitive_reference` without deleting non-US/exonumia rows.

1. **Automated Enrichment:**
   - Run/extend `load_definitive_catalog.py` / `generate_definitive_catalog.py` (or a dedicated enrichment script) to populate `year`, `denomination`, `mint_mark`, `variety`, `series`, `design_obverse`, `design_reverse`, and `composition` for un-enriched `coins` rows where data is available.
2. **Preserve Non-US & Exonumia:**
   - Leave all non-US coins and tokens/exonumia intact in `coins` (and optionally tag/categorize them clearly so they don't clutter US-focused audits).
3. **Verification:**
   - Re-run row counts on `coins` and `definitive_reference` and spot-check newly enriched records.

---

## Phase 3 — US & US-Territory Legal Tender Gap Analysis (Smithsonian-Level)
**Goal:** Identify every form of current or former legal tender used in the USA and US territories (while under US administration) that is missing from `definitive_reference`.

1. **Scope Checklist:**
   - **Federal US Coinage:** Half Cents through Double Eagles ($20), modern circulating/bullion/commemoratives, early US Mint issues.
   - **US Paper Money / Notes:** Demand Notes, Legal Tender (United States Notes), National Bank Notes, Silver/Gold Certificates, Federal Reserve Notes, Fractional Currency, Treasury/Coin Notes.
   - **Colonial, Continental & Early State Issues:** Continental Currency, Fugio Cent, state coppers.
   - **US Territories (while part of/administered by the US):**
     - Philippines (US-administered 1898–1946)
     - Puerto Rico (US-administered issues)
     - Hawaii (Kingdom/Republic/Territory issues & WWII Hawaii overprint notes)
     - Panama Canal Zone
     - Danish West Indies / US Virgin Islands, Guam, American Samoa, etc. (as applicable)
2. **Gap Detection:**
   - Query `definitive_reference` by `series`, `denomination`, `year`, and `issuer` against the checklist.
   - Flag missing series, missing date/mintmark runs, and missing paper-money/territorial categories.
3. **Output:**
   - A structured **Missing Legal Tender Checklist** prioritized by category/era, ready for either immediate ingestion or handoff to Grok Bot on Sunday.

---

## Next Step
- Review this plan. Once approved, I will execute **Phase 1** first and report the exact breakdown of the 4,105 un-enriched rows before modifying any database records.
