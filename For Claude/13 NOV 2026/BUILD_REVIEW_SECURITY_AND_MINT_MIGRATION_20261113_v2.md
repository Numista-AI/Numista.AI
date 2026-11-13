# BUILD REVIEW v2 — Security commits + Two-Field Mint Migration (13 Nov 2026)

Supersedes `BUILD_REVIEW_SECURITY_AND_MINT_MIGRATION_20261113.md` (v1, scored 78 by coach feedback / 72 by Grok).
Reviewer: Antigravity (Claude Sonnet 5.5). Branch `p7-v8.9` @ `4796ee52` + **uncommitted working-tree changes** (see Patch).
Patch (all code + test changes, applies to `p7-v8.9`): `v2_fixes_F1-F4_F2.patch` in this folder.
**Nothing committed or pushed. Nothing run against Firestore.** Awaiting Eric/Grok review before commit (AGENTS.md: dev branch only).

## How v2 addresses the feedback

| Feedback requirement (Grok / coach) | Status |
|---|---|
| Tested code patches for F1, F2, F3, F4 | DONE (patch file; sections below) |
| Regression fixtures for the F1 probe cases | DONE: 4 Python + 1 Dart, plus F3 x2 and F4 x1 |
| Rule 11 return + "never overwrite non-empty mint" guard pasted | DONE (F1) |
| Every remaining `"Mint Mark"` read/write site listed | DONE (F2 table) |
| Rollback DELETE_FIELD else-branch + flush/fsync pasted | DONE (F3, F4) |
| Review remaining unreviewed diffs | DONE (see "Remaining diffs") |
| Verify all test suites / `.env` issue | DONE with disclosed shim (see Tests) |

## Tests (command, result)
`.env` has a non-UTF-8 byte (0x97) that crashes `dotenv.load_dotenv()` during `main.py` import. I did **not** open or modify `.env` (secrets). To run the suites I used a pytest plugin that no-ops `load_dotenv` (`scratch/noenv_plugin.py`, `-p noenv_plugin`). The `.env` still needs re-saving as UTF-8 by Eric; the shim only proves code behaviour, not that the real `.env` loads.

- `pytest tests/test_expiring_photo_links.py tests/test_coin_image_privacy.py tests/test_migrate_two_field_mint.py tests/test_mint_helpers.py -p noenv_plugin` -> **40 passed** (security tests now verified: they were previously uncollectable).
- Wider run (17 files matching mint|dup|import|checklist|grade|image|photo|privacy) -> **109 passed, 2 failed**:
  - `test_container_import_path.py`: subprocess re-hits the same `.env` decode error (environmental, shim does not reach the subprocess).
  - `test_us_mint_catalog.py::test_11_sku_catalog_thumbnails`: `26RJ` has `thumbnail_url None`. Catalog-data issue in `us_mint_catalog_service`, a file this patch does not touch. Not verified on a clean baseline; treat as pre-existing until proven otherwise.
- Flutter: see "Flutter test" at the bottom.

## F1 — FIXED (data loss in Rule 11)
`services/mint_helpers.py`
```python
    # Rule 11: Non-US coin or US coin with insufficient/ambiguous metadata.
    # F1 fix: preserve any facility already on the document (never blank it).
    return (raw_mint_clean, mm, 11)
```
Facility text typed into the mark field (`"Denver"`) is now a facility, not a mark:
```python
    elif raw_mm_lower in _FACILITY_NAMES:
        mm = ""
        if not raw_mint_clean:
            raw_mint_clean = _FACILITY_NAMES[raw_mm_lower]
```
Defense in depth in `scripts/migrate_two_field_mint.py::compute_migration_update`:
```python
    # F1 guard: never overwrite a non-empty existing facility with "".
    if not new_mint and raw_mint:
        new_mint = raw_mint
```
Re-run of the original probes (now fixtures): Canada keeps `Royal Canadian Mint`; US `D` 1900 with `mint=Denver` -> `("Denver","D",11)`; `mint=San Francisco` + blank mark keeps facility; `Mint Mark="Denver"` -> `("Denver","",11)`.
The same bug existed in Dart (`numista_mobile/lib/utils/mint_helpers.dart`, `return (mint: '', mintMark: mm, ruleId: 11);`). Fixed for parity (`rawMintClean`, `_facilityNames`). The import path (`routes/import_routes.py:185-198`) and `checklist_parser.py` also call this resolver, so they were exposed too and are covered by the fix.

## F2 — site audit, partially fixed; Phase 7 still gated
Fixed (dual-write via new `build_mint_write_fields()` in `mint_helpers.py`, returns `mint`, `mint_mark`, legacy `Mint Mark`):
- `main.py` coin-create path (was line 2743 `"Mint Mark": clean_mint,`)
- `main.py` binder-scan review_queue doc (was line 5564 `"Mint Mark":           mint,`)

Fixed (dual-key read via `read_mint_mark`): `main.py` 4235 and 4351 (duplicate grouping), `grade_review_routes.py:121` (queue payload).

Already dual-written/dual-read (verified, no change): `checklist_parser.py:382-383`, `main.py` checklist batch write (`'mint'`, `'mint_mark'`, `'Mint Mark'`), `import_routes.py:130` (`read_mint_mark`), `duplicate_check.py:48` (reader).

**Still legacy-only (must change before `--prune-legacy-key`):**

| Site | Why it blocks Phase 7 |
|---|---|
| `main.py:2733` `.where('Mint Mark', '==', clean_mint)` | dup check by legacy key |
| `main.py:5531` `.where("Mint Mark", "==", mint)` | binder cross-location dup check |
| `services/duplicate_check.py:59` `.where("Mint Mark", "==", mint_val)` | attribute dup check; fallback queries lowercase `mint_mark` only on exception |
| `main.py:3632` `'mint_mark': 'Mint Mark'` field map; `main.py:740` alias `"mint": "Mint Mark"` | import normalisation maps to legacy key (and the `"mint"` alias maps a facility column into the mark) |
| `main.py:1530-1532`, `2109-2114`, `9736` (`uc.get("Mint Mark")`) and `_scripts/*` | other legacy readers/writers |

Firestore equality queries cannot dual-key, so the queries must move to `mint_mark` only after migration is complete and verified, with a fallback for unmigrated docs. Design is Eric/CoS decision; **do not run Phase 7**.

New finding **F8 (MEDIUM, from code, not probed):** `services/mint_nomenclature_service.py::resolve_coin_catalog_metadata` (commit `8d5ab66c`) calls `resolve_two_field_mint(...)` without a `country`, so the default `"United States"` applies; a non-US coin with an empty mark and year <= 1979 would resolve to `Philadelphia` (Rule 10). Pass the country once known, or resolve after `country` is computed.

## F3 — FIXED (rollback)
```python
                "Mint Mark": (
                    rec.get("prev_legacy_mint_mark")
                    if rec.get("had_legacy_mint_mark")
                    else delete_sentinel
                ),
```
Forward run now records what it wrote (`new_mint`, `new_mint_mark`, `new_legacy_mint_mark`). Rollback reads the current doc and **skips** any whose values differ (`stats["skipped_modified_since_migration"]`, anonymised ids in `skipped_modified`), unless `--rollback-force`. Older backups without `new_*` fields restore as before. Tests: `test_f3_rollback_deletes_legacy_key_it_created`, `test_f3_rollback_skips_docs_edited_after_migration`.

## F4 — FIXED (backup durability)
```python
def _durable_flush(fh: Any) -> None:
    fh.flush()
    os.fsync(fh.fileno())
```
Called immediately before every `batch.commit()` (full batches and the final partial one). Backup file is `chmod 0600`. Test `test_f4_backup_fsynced_before_each_commit` asserts the event order `fsync, commit, fsync, commit` with `BATCH_LIMIT=2`. Residual: `doc_path` (contains user email) is still stored in the JSONL because rollback needs it; keep the file off shared drives.

## Remaining diffs (previously NOT DONE)
- `signed_photo_url_service.dart`: sound. 12-min client TTL vs 15-min server expiry, 25 ms coalescing, 50-URL batches, in-flight dedupe, evicts and returns `null` on failure. Notes (LOW): no retry/backoff after a 429 or network error, so images show broken until the next resolve; `needsSigning` relies on `contains('/users/')` after `decodeFull`, consistent with the server prefix rule. Client sends one request per <=50 URLs, which matches the server's per-request rate cap, so F5's "cap counts requests not URLs" is lower priority than v1 implied.
- `mint_nomenclature_service.py` (`8d5ab66c`): real change is +14/-1 lines (the whole-file diff is a CRLF->LF line-ending rewrite). Adds the resolver call; see F8.
- `import_routes.py`, `checklist_parser.py`, `duplicate_check.py`: reviewed; they already use the helpers (see F2). `duplicate_check` is the open legacy-query site.
- **Process note (LOW):** commits `2c0a9938`, `d271667f`, `8d5ab66c` rewrote line endings in several files (`grade_review_routes.py` 1003 lines, `route_snapshot_baseline.json` 2083, `storage_service.dart` 646). Review with `git diff --ignore-cr-at-eol` (real change in `storage_service.dart` is 3 lines). Add a `.gitattributes` to stop this.

## Unchanged from v1
F5, F6, F7 (LOW, signed-URL rate/refresh, UID case, decode headroom) not addressed in this round; Grok marked them non-blocking.

## Readiness
| Gate | State |
|---|---|
| F1 data-loss fix + fixtures | closed, tests green |
| F3/F4 rollback + backup | closed, tests green |
| F2 dual-write for new docs | closed; legacy queries remain |
| Phase 7 prune | **blocked** (F2 query sites, F8) |
| Security tests | green under dotenv shim; Eric must fix `.env` encoding |
| `--execute` migration | still needs Eric's typed YES and a Firestore dry-run count review |

Housekeeping: `numista_backend/database/numista_coins.db` was already modified before my changes; do not commit it. `enrich_catalog.py` and `us_legal_tender_taxonomy.json` remain untracked/unreviewed (Priority 3).

## Flutter test
`flutter test --no-pub test/mint_helpers_test.dart` -> **All tests passed (4/4)**, including the new `F1 parity` group. (Plain `flutter test` failed on a Windows `.plugin_symlinks` delete during `pub get`; environmental.)


## v2.1 addendum (F8 + F2 import mapping) - see v3_fixes_F1-F4_F2_F8.patch
- F8: `resolve_coin_catalog_metadata` now takes `country` (default United States), passes it to `resolve_two_field_mint` and sets `country`/`is_foreign`. The `execute_add_coin` caller still passes none (US-only chat path).
- F2 import: `LOCAL_HEADER_MAP['mint']` -> `'Mint'`; new `apply_imported_mint_fields` routes facility vs mark by value and dual-writes `mint`, `mint_mark`, legacy `Mint Mark`; applied at spreadsheet import (non-currency) and at review-queue commit (replaces `'mint_mark': 'Mint Mark'` in `_FIELD_MAP`).
- Tests: `pytest tests/test_mint_helpers.py tests/test_migrate_two_field_mint.py` -> 19 passed. Not run this round: full suite, Flutter. Phase 7 still blocked by the legacy `.where('Mint Mark')` dup-check queries.
