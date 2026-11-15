# Implementation Plan: UX-HOME-SIDEBAR v2.1 (PLAN ONLY)

**Order:** `AG_ORDER_UX-HOME-SIDEBAR_v2.1_PLAN_20261114.md`
**Author:** Antigravity CoS
**Date:** 2026-11-14
**Status:** PLAN ONLY — No code, no branch, no deploy.
**Base Commit:** `ca4e3d33` (`chore: auto-backup 2026-11-03 18:00`).
*(Note: Current `origin/dev` / `HEAD` is `d1ee299d`; diff between `ca4e3d33` and `d1ee299d` is 2 lines in `base_layout.dart` and 3 lines in `home_dashboard.dart`, so all target line ranges below apply cleanly to `ca4e3d33` with ±3 line offset on `d1ee299d`.)*

---

## 0. Scope & Non-Negotiable Rules

1. **No concept SVG coins in production:** Never ship the 4 SVG coin drawings from the concept PNGs. `Recently added` must render real user/catalog photos via `CollectionCardImage` / `SignedStorageImage` / catalog `primary_image`, and fall back to the `No photo yet` dashed-circle camera tile when no photo exists.
2. **Collection value hidden by default:** Zero dollar figures (`$`, numeric valuations, or `estVal` trailing text in `Recently added`) may render on Home until the user explicitly taps `Show value`.
3. **Accessibility & AAA Contrast (Spec Section 5):**
   - All text `>= 18px` (`20px` for body/secondary copy).
   - All interactive tap targets `>= 56px` tall.
   - Every icon has a visible text label.
   - Spec palette (AAA verified in `contrast_output.md`):
     - Navy text: `#0B1A2E`
     - Blue (buttons, badge, action borders): `#1D4F91`
     - Gold marker (6px active left bar only — **never text**): `#C9A400`
     - Border / skeleton: `#D5DEEA`
     - Page background: `#EEF3F8`
     - Sidebar background: `#F7F9FC`
     - Card / white: `#FFFFFF`
     - Active / next-action background: `#E8F0FB`
     - Value-card background: `#F3F6FA`
     - Error text / border: `#6B1A1A`
     - Error background: `#FFF5F5`
4. **Preserve all existing pages:** Do not rename or remove any existing page or route in `BaseLayout._buildBodyForRoute()` (`numista_mobile/lib/screens/base_layout.dart:323-456`); only regroup navigation items per `SPEC_v2_1.md`.
5. **Out of scope:** Wishlist auto-fill from coin programs (covered by separate plan `PLAN_WISHLIST_AUTOFILL_20261114.md`).

---

## 1. Piece 1: Sidebar & Phone Menu

### 1.1 Navigation Structure (`SPEC_v2_1.md` Section 1)

**Top-level items (exact order):**
1. `Add to collection` (primary solid `#1D4F91` button) -> routes to `'Add New Coins'`
2. `Home` -> routes to `'Home Dashboard'` (active marker: 6px `#C9A400` left bar + `#E8F0FB` fill)
3. `My Collection` -> routes to `'My Collection'`
4. `Coin Programs` -> routes to `'Coin Programs'`
5. `Wishlist` -> routes to `'My Wishlist'` (top-level per Eric t2796u)
6. `Review` (with `#1D4F91` count badge from `users/{email}/review_queue` stream; badge hidden during loading or when count == 0) -> routes to `'Review Hub'`

**Accordion / Drill-in Groups (one open at a time on desktop; drill-in with `< Back` on phone):**
- **Research**
  - `Coin Search` -> `'Coin Search'`
  - `Numista Lookup` -> `'🔍 Numista Lookup'` (keep internal route key; display label `'Numista Lookup'`)
  - `AI Deepdive` -> `'AI Deepdive'`
  - `Glossary Academy` -> `'Glossary Academy'`
  - `Error Library` -> `'Error Library'`
  - `Upcoming Releases` -> `'Upcoming Releases'`
- **Estate & Transfers**
  - `Estate Planning` -> `'Estate Planning'`
  - `Attorney Portal` -> `'Attorney Portal'`
  - `Lateral Transfer` -> `'Lateral Transfer'`
  - `Claim Transfer` -> `'Claim Transfer'`
- **Settings & Help**
  - `Settings & Backup` -> `'Settings & Backup'`
  - `Customer Service` -> `'Customer Service'`
  - `My Tickets` -> `'My Tickets'`
  - `Our Team` -> `'Our Team'`
  - `Send Feedback` -> opens `BetaFeedbackWidget` / feedback drawer

*(Admin-only items `AI Trainer Board`, `Admin Grade Flags`, `Beta Feedback Inbox`, `Admin: Support Portal` remain gated behind `AuthService.isAdmin` inside a secondary admin footer or `Settings & Help` when `isAdmin == true` so no existing page is removed.)*

### 1.2 Exact `file:line` Changes — Piece 1

| File | Lines | Change |
|---|---|---|
| `numista_mobile/lib/screens/base_layout.dart` | `60-76` | Add `String? _openAccordionGroup;` state (values: `null`, `'Research'`, `'Estate & Transfers'`, `'Settings & Help'`) and `bool _isPhoneMenuOpen = false; String? _phoneDrillGroup;` for 390px menu + drill-in state. |
| `numista_mobile/lib/screens/base_layout.dart` | `561-675` (`_buildMobileLayout`) | Replace the 5-tab `bottomNavigationBar` + unlabelled FABs on phone (`< 800px`) with the `SPEC_v2_1.md` phone header (`Numista.Ai` wordmark + labeled `Menu` button, min height `56px`). When `_isPhoneMenuOpen` is true, render full-screen `_PhoneMenuOverlay` (with `X Close` button, greeting, `Add to collection` CTA + `"Save a coin to your collection."` 20px microcopy, top-level items, and group rows). Tapping a group sets `_phoneDrillGroup` and renders the drill-in screen with `< Back` button (`56px` min height) and group children. |
| `numista_mobile/lib/screens/base_layout.dart` | `678-960` (`_buildDesktopLayout`) | Update sidebar container background to `#F7F9FC` (`BorderSide(color: Color(0xFFD5DEEA))`), header to `Numista.Ai` + `"Hello, <displayName>"`, and `ListView` children to the exact 6 top-level items + 3 `_SidebarAccordionGroup` widgets (`_openAccordionGroup == groupName` controls expansion so only one group is open at a time, chevron rotates down when open, and `Scrollbar` is always visible on overflow at `1024x768`). |
| `numista_mobile/lib/screens/base_layout.dart` | `1139-1200` (`_buildNavItem`) | Enforce `minHeight: 56.0`, `fontSize: 18.0`–`20.0`, `#0B1A2E` text, 6px `#C9A400` left active bar + `#E8F0FB` active fill, and visible text label for every icon. |
| `numista_mobile/lib/screens/base_layout.dart` | `1462-1499` (`_MoreSection`) | Replace `_MoreSection` (`ExpansionTile` "More") with `_SidebarAccordionGroup` supporting controlled single-open state (`isExpanded`, `onToggle`). |

---

## 2. Piece 2: Home Screen (`HomeDashboard`)

### 2.1 Layout & Cards (`SPEC_v2_1.md` Sections 2–5)

1. **Phone-only Top CTA** (`< 800px`, above Ask Morgan):
   - Full-width `Add to collection` button (`#1D4F91`, `>= 56px` height, `18px+` white bold text) -> navigates to `'Add New Coins'`.
   - 20px `#0B1A2E` subtext: `"Save a coin to your collection."`
2. **Ask Morgan Card** (top card on all viewports):
   - `#FFFFFF` card, `1.5px` `#1D4F91` border, blue-outline owl icon, `"Ask Morgan"` heading + `"Type a question, or use the buttons. Morgan will help."` (`20px`).
   - Text input (`"Type or say your question..."`, `56px` height) + `Microphone` button (`56px` height, labeled) + `Photo` button (`56px` height, labeled, routes to `'Take a photo'`).
   - 20px microcopy below row: `"Take a photo and Morgan will tell you what coin it is"`.
3. **Two-Column Row on Desktop/Tablet (`>= 800px`), Stacked on Phone (`< 800px`):**
   - **Collection value card** (`#F3F6FA` background, dashed `#1D4F91` border):
     - Default state (`_showValue == false`): `"Collection value"`, `"Hidden for your safety"`, and `Show value` outlined button (`56px` height). **No `$` or numeric total rendered in widget tree.**
     - Revealed state (`_showValue == true`): `"Collection value"`, formatted dollar amount in plain words/figures without `$` or per user collection value (`<amount> dollars`), and `Hide value` button (`56px` height).
     - Empty state (`totalCoins == 0`): `"No coins yet. Value stays hidden for your safety once you add some."` — `Show value` button omitted.
   - **Coin program card** (`#FFFFFF` card, `#D5DEEA` border):
     - Active program: `"Coin program"`, `"<Program Name>: <found> of <total> found"`, `#1D4F91` progress bar on `#D5DEEA` track.
     - Empty state (`0` programs started): `"No program started yet. Programs help you track a set, like State Quarters."` with empty bar.
4. **Your next action card** (`#E8F0FB` background, `#1D4F91` border):
   - If `reviewQueueCount > 0`: `"Your next action"` / `"<N> coins are waiting for your OK"` + solid `#1D4F91` `Review now` button (`56px` height) -> `'Review Hub'`.
   - If `totalCoins == 0`: `"Your next action"` / `"Add your first coin"` / `"Start with one coin you have nearby."` + `Add to collection` button (`56px` height).
   - Otherwise: next actionable step (e.g., `"Browse your collection"` / `"Explore Coin Programs"`).
5. **Recently added card** (`#FFFFFF` card, `#D5DEEA` border):
   - Heading: `"Recently added"`.
   - Up to 5 tiles (5-column row on desktop, 2-column grid on phone).
   - Each tile shows:
     - Real photo via `CollectionCardImage` / `SignedStorageImage` (checking `image_url_obverse`, `imageUrlObverse`, `primary_image`, `referenceImagePath`).
     - If no photo URL resolves: `No photo yet` tile (dashed `#1D4F91` circle, camera-off/camera icon, `18px` `"No photo yet"` label).
     - Coin name (`>= 18px` bold `#0B1A2E`) and year (`>= 18px` `#0B1A2E`). **No dollar value.**
   - Empty state: dashed `#1D4F91` inner box with `"No coins yet. Add your first coin to see it here."` (`20px`).

### 2.2 Loading & Error States (`SPEC_v2_1.md` Section 3)

- **Loading** (`!snapshot.hasData && snapshot.connectionState == ConnectionState.waiting`):
  - Render `"Loading your home"` + `"This may take a moment."` with `#D5DEEA` skeleton bars matching the 4 card regions. No text inside skeleton bars. Review badge hidden until data arrives.
- **Error** (`snapshot.hasError`):
  - Render `#FFF5F5` card with `#6B1A1A` border and text: `"We couldn't load your home."` / `"Please try again. Your coins are safe."` + `56px` `#1D4F91` `Try again` button that re-triggers `_refreshDashboardStream()`.

### 2.3 Exact `file:line` Changes — Piece 2

| File | Lines | Change |
|---|---|---|
| `numista_mobile/lib/screens/home_dashboard.dart` | `31-48` | Add `VoidCallback? onAddCoin`, `VoidCallback? onTakePhoto`, `VoidCallback? onOpenReview`, `int reviewQueueCount` parameters to `HomeDashboard`. |
| `numista_mobile/lib/screens/home_dashboard.dart` | `62-75` | Add `bool _showCollectionValue = false;` (default `false`, never persisted as `true`) and `_streamKey` for `Try again` retry. |
| `numista_mobile/lib/screens/home_dashboard.dart` | `310-335` | Replace spinner + generic error with `_buildLoadingHome()` (skeleton cards + `"Loading your home"`) and `_buildErrorHome()` (`#FFF5F5` / `#6B1A1A` + `Try again` button). |
| `numista_mobile/lib/screens/home_dashboard.dart` | `512-907` | Replace legacy `DASHBOARD` header, `Category Breakdown`, `Metric cards`, `PortfolioChartsPanel`, and `Recently Added` list with the 5 `SPEC_v2_1.md` sections: Phone `Add to collection` CTA (when `< 800px`), `_AskMorganHomeCard`, `Collection value` + `Coin program` row/column, `Your next action` card, and `Recently added` photo-or-`No photo yet` grid (zero dollar figures). |
| `numista_mobile/lib/screens/home_dashboard.dart` | `7779-7950` (`_MorganDashboardCard`) | Update to light-theme `#FFFFFF` / `#1D4F91` / `#0B1A2E` `Ask Morgan` card matching `home_1440.png` with inline question `TextField`, `Microphone` button, `Photo` button, and 20px `"Take a photo and Morgan will tell you what coin it is"` line. |
| `numista_mobile/lib/screens/base_layout.dart` | `325-345` | Pass `onAddCoin: () => _navigateTo('Add New Coins')`, `onTakePhoto: () => _navigateTo('Take a photo')`, `onOpenReview: () => _navigateTo('Review Hub')`, and `reviewQueueCount` to `HomeDashboard`. |

---

## 3. Verification, Tests & Screenshots Plan

### 3.1 Widget & Screen Tests (`numista_mobile/test/home_sidebar_v21_test.dart`)
1. **Media rule test:** Verify `Recently added` renders `SignedStorageImage` / `CollectionCardImage` when `image_url_obverse` or `primary_image` is present, and renders `"No photo yet"` tile when absent; assert zero `SvgPicture` concept coins exist.
2. **Hidden value default test:** Pump `HomeDashboard` with non-zero coin values; assert `"Hidden for your safety"` and `"Show value"` are present, and no `$` or numeric total appears in `find.byType(Text)` until `"Show value"` is tapped; tap `"Show value"`, assert `"Hide value"` appears; tap `"Hide value"`, assert value is hidden again.
3. **Typography & Tap Target test:** Assert every `Text` style in Home & Sidebar has `fontSize >= 18.0` and every `ElevatedButton` / `OutlinedButton` / nav row has `minHeight >= 56.0`.
4. **Accordion single-open test (1440 & 1024):** Tap `"Research"` -> children visible; tap `"Estate & Transfers"` -> `"Research"` collapses and `"Estate & Transfers"` expands; tap `"Estate & Transfers"` again -> collapses.
5. **Phone Menu & Drill-in test (390px):** Tap `"Menu"` -> full-screen menu opens; tap `"Research"` -> drill-in shows `"Back"` button and 6 Research items; tap `"Back"` -> returns to main menu.
6. **States test:** Verify Empty (`0` coins, no `Show value`, no Review badge), Loading (`"Loading your home"`, no Review badge), and Error (`"We couldn't load your home."` + `"Try again"` button).

### 3.2 Screenshot Plan (Playwright / Flutter Web)
Capture and visually inspect at:
- **1440×900:** Default (value hidden, groups collapsed), `Estate & Transfers` expanded, `Show value` revealed, Empty, Loading, Error.
- **1024×768:** Default, `Research` expanded + sidebar scrolled to bottom (`Settings & Help` fully visible, no clipped rows).
- **390×844:** Phone Home (with `Add to collection` CTA), Phone Menu, and `Research` / `Estate & Transfers` / `Settings & Help` drill-ins.

---

## 4. Rollback & Gates

- **Rollback:** All changes are isolated to `base_layout.dart`, `home_dashboard.dart`, and the new test file `test/home_sidebar_v21_test.dart`. `git revert <commit_sha>` cleanly restores the prior layout with zero backend or Firestore schema changes.
- **Gates:**
  1. CoS review score `95+` on this plan.
  2. Full-plan SAG review score `95+`.
  3. Eric's typed `YES` (visible to Desk) before any code/branch work.
  4. Field Tester scores the preview, then UX Designer reviews it.
  5. Separate typed `YES` from Eric before any deploy.
