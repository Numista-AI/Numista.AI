# Implementation Plan: Wishlist Auto-Fill from Coin Programs (PLAN ONLY)

**Order:** `AG_ORDER_WISHLIST_AUTOFILL_PLAN_20261114.md`
**Author:** Antigravity CoS
**Date:** 2026-11-14
**Status:** PLAN ONLY — No code, no branch, no deploy.
**Base Commit:** `ca4e3d33` (`chore: auto-backup 2026-11-03 18:00`).
*(Note: `wishlist_service.dart` and `wishlist_screen.dart` have 0 diff between `ca4e3d33` and `origin/dev` `d1ee299d`; `program_manager_screen.dart` has a 17-line delta.)*

---

## 1. Problem & Data Path Resolution (Email vs UID Split)

- Today, `WishlistService._wishlistRef` (`numista_mobile/lib/services/wishlist_service.dart:63-64`) writes to `users/${AuthService.userEmail}/wishlist`.
- `AuthService.coinsPath` (`numista_mobile/lib/services/auth_service.dart:80-86`) uses `user.email.trim().toLowerCase()` for signed-in users and `user.uid` for anonymous users, whereas `AuthService.userEmail` (`auth_service.dart:63-68`) returns `'guest'` for anonymous users.
- **Decision:** Keep signed-in users on `users/{email}/wishlist` (matching `firestore.rules:108-115` `isOwner(email)` and `numista_backend/main.py:12862-12865` `/api/wishlist/create-share`), and route anonymous users to `users/{uid}/wishlist` via a shared `AuthService.wishlistPath` helper mirroring `AuthService.coinsPath`.
- **Today's gap:** `WishlistScreen._getTrackedPrograms` / `_userHasProgramCoin` (`numista_mobile/lib/screens/wishlist_screen.dart:68-91`) only checks `pc.name` / `pc.year` in memory, ignores mint marks (`ChecklistVariety`), never persists to `users/{email}/wishlist`, and cannot remember user deletions. Meanwhile `WishlistService.checkMatchAndMarkAsFound` (`wishlist_service.dart:140`) hardcodes `'5state'` (typo for `'50state'`) and only checks `50 State Quarters`.

---

## 2. Computing Missing Coins per Program & Mint Mark

Reuse `SlotResolver.isMatch(coinData, program, programCoin)` and `SlotResolver.matchesVariety(coinData, variety)` (`numista_mobile/lib/utils/slot_resolver.dart:135`, already used in `numista_mobile/lib/screens/program_manager_screen.dart:439-442`):

1. Load user's coins from `AuthService.coinsPath` (and saved program goals from `program_goals` if set; default `'Full Master Set'`).
2. Identify **started programs**: any `CoinProgram` in `CoinProgramsData.usPrograms` (`numista_mobile/lib/services/coin_programs_data.dart:19`) where `>= 1` user coin satisfies `SlotResolver.isMatch(coinData, program, programCoin)`.
3. For each started program, iterate `program.coins` (skipping `"Pending"` placeholders) and each `ChecklistVariety` in `coin.varieties` (e.g., `P-UNC`, `D-UNC`, `S-PROOF`, `S-SILVER`, `S-SATIN`, `W`, etc.; if `varieties.isEmpty`, treat as single default variety):
   - If `SlotResolver.isMatch(c, program, coin) && SlotResolver.matchesVariety(c, variety)` is **false** for all owned coins, that `(program.id, coin.id, variety.id)` slot is **missing** (needed).

---

## 3. Auto-Fill Lifecycle & Respecting User Deletions

Use **deterministic document IDs** in `users/{email}/wishlist` for auto-filled slots:
`docId = "auto_${program.id}_${coin.id}_${variety.id}"` (sanitized for Firestore doc IDs).

Schema fields on auto-filled docs:
- `type`: `'program_slot'`
- `source`: `'auto_program'`
- `programId`, `programName`, `coinId`, `coinName`, `year`, `varietyId`, `varietyLabel`, `mintMark`
- `status`: `'wanted'` | `'found'` | `'dismissed'`
- `timestamp`: `FieldValue.serverTimestamp()`

**When auto-fill runs:**
1. On `WishlistScreen.initState` (`wishlist_screen.dart:37-40`) via `WishlistService.syncProgramWishlist()`.
2. After a coin is added or deleted in `AddCoinsHub` / `ProgramManagerScreen._confirmAddSelectedCoins` (`program_manager_screen.dart:1681`).

**Never re-add deleted coins:**
- When the user deletes an auto-filled (`source == 'auto_program'`) item in `WishlistScreen` / `WishlistService.removeFromWishlist(id)` (`wishlist_service.dart:99-101`), **update** `status: 'dismissed'` instead of deleting the doc (or if manually added `type == 'individual'`, delete normally).
- `WishlistService.syncProgramWishlist()` reads existing `auto_program` docs first:
  - If `status == 'dismissed'` -> **skip** (never overwrite or re-add).
  - If missing in collection and no doc exists -> create with `status: 'wanted'`.
  - If newly owned in collection and doc has `status == 'wanted'` -> update to `status: 'found'`.
- `getWishlistStream()` filters out `status == 'dismissed'` from the active Wishlist UI, while keeping a subtle "Restore dismissed" option if the user wants to undo later.

---

## 4. Keeping Sync When a Coin Is Found

- Update `WishlistService.checkMatchAndMarkAsFound(CoinModel foundCoin)` (`wishlist_service.dart:127-158`) to:
  1. Match `type == 'individual'` items by year, denomination, and mint mark (`foundCoin.mintMark`).
  2. Match `type == 'program_slot'` items using `SlotResolver.isMatch` + `SlotResolver.matchesVariety` across **all** `CoinProgramsData.usPrograms` (removing the broken `'5state'` hardcode), updating matching docs to `status: 'found'`.
- On `WishlistScreen`, show active `status == 'wanted'` items grouped by program (showing mint mark badge e.g. `P Unc`, `D Unc`, `S Proof`) and allow users to still manually add (`addToWishlist`) or delete (`removeFromWishlist`) any coin.

---

## 5. Share Link Showing Full Wishlist (with Mint Marks)

- Update `WishlistScreen._handleShareWishlist` (`wishlist_screen.dart:95-140`):
  - Read active (`status == 'wanted'`, non-dismissed) items from `WishlistService` (both manual `individual` coins and `auto_program` missing slots).
  - Include `mint_mark`, `variety_label`, `program_name`, `coin_name`, `year`, and formatted `title` (e.g. `"50 State Quarters: Delaware (1999) — D Unc"`) in `items` sent to `POST /api/wishlist/create-share` (`numista_backend/main.py:12851-12890`).
  - Remove the hardcoded `'1921 Morgan Silver Dollar'` fallback (`wishlist_screen.dart:125-131`) when real wishlist items exist; if truly empty, prompt the user instead of sharing fake data.
- Update `PublicWishlistViewScreen` (`numista_mobile/lib/screens/public_wishlist_view_screen.dart`) to display `variety_label` / `mint_mark` clearly on each gift row so family/friends buy the exact needed mint mark.

---

## 6. Exact `file:line` Summary

| File | Lines | Change |
|---|---|---|
| `numista_mobile/lib/services/auth_service.dart` | `80-86` | Add `static String get wishlistPath` matching `coinsPath` email/uid convention. |
| `numista_mobile/lib/services/wishlist_service.dart` | `63-64, 99-101, 127-158` | Use `AuthService.wishlistPath`; add `syncProgramWishlist()`; soft-dismiss `auto_program` deletes (`status: 'dismissed'`); fix `checkMatchAndMarkAsFound` to use `SlotResolver` across all programs. |
| `numista_mobile/lib/screens/wishlist_screen.dart` | `37-140, 207-250` | Trigger `syncProgramWishlist()` on load; render persisted `auto_program` + `individual` items with mint mark chips; update `_handleShareWishlist` to serialize active items with mint marks. |
| `numista_mobile/lib/screens/program_manager_screen.dart` | `1681-1692` | Trigger `WishlistService.syncProgramWishlist()` after saving coins to collection. |
| `numista_mobile/lib/screens/public_wishlist_view_screen.dart` | `1-80+` | Render `variety_label` / `mint_mark` on shared gift list items. |

---

## 7. Tests, Rollback & Gates

### 7.1 Tests (`numista_mobile/test/wishlist_autofill_test.dart`)
1. **Per-program & mint-mark diff:** Mock user owning `1999 Delaware P` only -> assert `D-UNC` (and applicable proof/satin varieties) are computed as missing, while `P-UNC` is not.
2. **Delete persistence:** Delete/dismiss `1999 Delaware D-UNC`, re-run `syncProgramWishlist()` -> assert `D-UNC` remains `dismissed` and is **never** re-added.
3. **Found sync:** Add `1999 Delaware D-UNC` to collection -> `checkMatchAndMarkAsFound` / `syncProgramWishlist()` marks it `found` and removes it from active wanted items.
4. **Share payload:** Verify `_handleShareWishlist` payload includes `mint_mark` / `variety_label` and excludes `dismissed` and `found` items.
5. **Email vs UID path:** Verify `AuthService.wishlistPath` returns `users/{email}/wishlist` for signed-in users and `users/{uid}/wishlist` for anonymous users.

### 7.2 Rollback & Gates
- **Rollback:** All changes are client-side in 5 Dart files + 1 test file; `numista_backend/main.py` `/api/wishlist/create-share` already accepts arbitrary `List[dict]` items (`main.py:12849`). `git revert <commit_sha>` cleanly reverts.
- **Gates:** CoS score `95+`, SAG score `95+`, then Eric's typed `YES` before any build. Deploy requires a separate typed `YES`.
