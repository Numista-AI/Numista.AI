# BUILD REVIEW — Security commits + Two-Field Mint Migration (13 Nov 2026)

Reviewer: Antigravity (Claude Sonnet 5.5), Priority 1 of quota plan. Branch `p7-v8.9` @ `4796ee52`.
Scope: `d271667f` (signed photo URLs), `2c0a9938` (image proxy), `8d5ab66c` + `8c0108a1` (two-field mint, migration script).
Method: read built code, ran probes against real functions. Quotes are verbatim.
**Nothing was modified, committed, or run against Firestore.**

## HANDOFF STATUS (for the next model)
- DONE: review of `photo_routes.py`, `coin_image_service.py`, `grade_review_routes.py` (lines 40-216), `mint_helpers.py`, `migrate_two_field_mint.py`; legacy-key consumer grep in `main.py`.
- NOT DONE: Flutter diffs (`signed_photo_url_service.dart`, `storage_service.dart`, `mint_helpers.dart` vs Python parity); `import_routes.py`, `checklist_parser.py`, `duplicate_check.py` diffs; `mint_nomenclature_service.py`; no fixes written.
- Suggested next: fix F1 + F2 first (tests first), then re-run the probe below.

## Test status
- `tests/test_migrate_two_field_mint.py` + `tests/test_mint_helpers.py`: **7 passed** (so tests did NOT catch F1).
- `tests/test_expiring_photo_links.py`, `tests/test_coin_image_privacy.py`: **fail at collection** locally with `UnicodeDecodeError ... 0x97` raised inside `dotenv` via `main.py:100 -> routes/payment_routes.py:13 -> stripe_config.py:9 (load_dotenv)`. Cause is a non-UTF-8 byte (cp1252 em dash) in a local `.env` file (not opened by me, secrets). Environment issue, but it means **the security tests have not been verified here**. Fix: re-save the `.env` as UTF-8 (Eric) then rerun.

## FINDINGS (severity order)

### F1 — HIGH (data loss): migration wipes an existing `mint` facility
`numista_backend/services/mint_helpers.py:218`
```python
    return ("", mm, 11)
```
Rule 11 discards `raw_mint_clean`, which the function already computed. Migration payload (`migrate_two_field_mint.py:87-91`) then writes the blank:
```python
    payload = {
        "mint": new_mint,
        "mint_mark": new_mm,
        "Mint Mark": new_mm,
    }
```
Probe results (run against the real functions):
```
canada existing mint: ('', '', 11)            # input raw_mint="Royal Canadian Mint"
US D 1900:            ('', 'D', 11)           # input raw_mint="Denver"
US D 1862:            ('', 'D', 11)
US mint=Denver no mm: ({'mint': '', 'mint_mark': '', 'Mint Mark': ''}, 11, 'rule_11')
US mint=San Francisco, blank mm, 1990 Proof -> mint ''  (same)
"Mint Mark"="Denver" -> ('', 'DENVER', 11)    # text facility stored as a mark
```
Gate: `has_mint and has_mm` (`migrate_two_field_mint.py:60`) only skips docs that already have BOTH fields, so docs with `mint` but no `mint_mark` are rewritten and lose `mint`. Foreign coins and US coins outside rules 1-10 are the exposure.
Fix: Rule 11 returns `(raw_mint_clean, mm, 11)`; additionally never let `compute_migration_update` overwrite a non-empty existing `mint` with `""`. Add fixtures for each probe above (F15 gap from the v3.0 feedback applies too).

### F2 — HIGH (breaks Phase 7 / new data): `main.py` still reads and writes only legacy `"Mint Mark"`
`main.py:2733` `.where('Mint Mark', '==', clean_mint) \`
`main.py:2743` `"Mint Mark": clean_mint,`
`main.py:5531` `.where("Mint Mark",    "==", mint)`
`main.py:5564` `"Mint Mark":           mint,`
`main.py:4235` / `4351` `mint    = str(d.get('Mint Mark', '')).strip()`
`grade_review_routes.py:121` `'mint_mark': d.get('Mint Mark', ''),`
Docs created via these paths after migration have no `mint`/`mint_mark`, and duplicate-check queries filter on the legacy key, so `--prune-legacy-key` (Phase 7) would silently break duplicate detection and the grade queue. Also `main.py:740` maps `"mint": "Mint Mark"` in the import header alias table (facility column imported as a mark). Needs a consumer audit before any prune; do not run Phase 7 until closed.

### F3 — MEDIUM: rollback leaves residue and clobbers newer edits
`migrate_two_field_mint.py:210-211`
```python
            if rec.get("had_legacy_mint_mark"):
                restore_payload["Mint Mark"] = rec.get("prev_legacy_mint_mark")
```
If the doc had no legacy key, forward wrote `"Mint Mark": new_mm` (line 90) but rollback never deletes it -> not a true restore. Rollback also overwrites any user edit made after migration with no current-value check.
Fix: else-branch `restore_payload["Mint Mark"] = delete_sentinel`; skip (and report) docs whose current values differ from what the migration wrote.

### F4 — MEDIUM: backup durability and PII
`migrate_two_field_mint.py:155` `backup_fh.write(json.dumps(backup_record) + "\n")` with no flush/fsync before `batch.commit()` (line 159). A crash mid-run can leave committed batches with no backup records. The JSONL holds full `doc_path` (includes the user email) in `scratch/` (gitignored, local). Fix: `backup_fh.flush(); os.fsync(...)` before each commit; restrict/encrypt location; document handling.

### F5 — LOW/MEDIUM: signed-URL endpoint
`photo_routes.py:56-58` rate cap increments once per request but a request can sign 50 URLs (600/day x 50 = 30k). `coin_image_service.py:206-207` `creds.refresh(auth_req)` runs per URL (up to 50 blocking token refreshes per request). Per-URL `errors` map distinguishes `"forbidden"` vs `"invalid"` (`photo_routes.py:90`), minor oracle for path probing. Fix: refresh once per request, count per URL against the cap.

### F6 — LOW: owner prefix match is case-insensitive
`coin_image_service.py:106-109`
```python
    owners = {o.strip().lower() for o in allowed_owners if o and o.strip()}
    ...
        norm_blob.lower().startswith(f"users/{o}/") for o in owners
```
Fine for lowercase emails; Firebase UIDs are case-sensitive, so uid `AbC` would also match `users/abc/...`. Impractical to exploit but should compare exact case for uids.

### F7 — LOW: image decode DoS headroom
`coin_image_service.py:152` sets `Image.MAX_IMAGE_PIXELS = 40_000_000` (module global set per call); Pillow only warns between 1x-2x and errors above 2x, so ~80M px (~240 MB RGB) can still be decoded; `img.convert("RGB")` happens before any check. Fix: check `img.size` after `Image.open` and reject over limit; escalate warnings to errors.

## VERIFIED OK (no action)
- `parse_and_validate_storage_url`: bucket allowlist is exact-match; single-decode, double-encoding, `%`, backslash, NUL, leading slash, `.`/`..`/empty segments, and `normpath` mismatch all fail closed. Query/fragment stripped. Good.
- `photo_routes.create_signed_photo_urls`: anonymous and `dev_guest_uid` (prod) blocked; admin `owner_hint` is audit-logged; batch cap 50.
- `get_grade_review_image`: assignment is bound to `reviewer_uid`, 24 h expiry enforced, 404 (not 403) on mismatch, `Cache-Control: private, no-store`, EXIF stripped on re-encode. Queue only exposes `coin_id`/raw URLs for the caller's own coins (`is_own`).
- Migration CLI: dry-run default; `--execute` without `YES` returns exit 2; zero-write unless confirmed.

## Next actions (ordered)
1. Fix F1 with tests; re-run probe. 2. Audit F2 consumers (no Phase 7 until done). 3. Fix F3/F4. 4. Eric: re-save `.env` as UTF-8, run security tests. 5. Review remaining unreviewed diffs listed under HANDOFF STATUS.
Git hygiene reminder (AGENTS.md Rule 4): `numista_backend/database/numista_coins.db` shows modified; do not commit it.
