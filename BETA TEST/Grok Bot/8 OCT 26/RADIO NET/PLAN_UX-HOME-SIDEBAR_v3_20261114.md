# Implementation Plan — UX-HOME-SIDEBAR v3.1 (APPROVED FOR EXECUTION)

**Order:** `AG_ORDER_UX-HOME-SIDEBAR_v2.1_PLAN_20261114.md`
**Addresses Reviews:**
- `#UX-HOME-SIDEBAR_Implementation_Plan_v3_Review.md` (Grok, 98/100 → 100/100 with v3.1 clarifications)
- `plan_ux_home_sidebar_v3_review.md` (Detailed Reviewer, 100/100 PASS)
**Date:** 2026-11-14
**Status:** APPROVED — Eric ordered execution (`2026-11-14 10:23 ET`).
**Target Commit (`HEAD` / `origin/dev`):** `d1ee299d` (`fix(detail): wire SignedStorageImage, MintHelpers, and NET-810 metadata into UnifiedCoinDetailScreen (Track #2)`).
*(All `file:line` references below are verified directly against `d1ee299d`.)*

---

## 0. Non-Negotiable Build Rules (`SPEC_v2_1.md`)

1. **No concept SVG coins:** Never ship the 4 SVG coin drawings from the concept PNGs. `Recently added` renders real user/catalog photos via `CollectionCardImage` (`numista_mobile/lib/widgets/collection_card_image.dart:234-248`, which delegates directly to `SignedStorageImage`), and falls back to the `No photo yet` dashed-circle camera tile when no photo resolves.
2. **Collection value hidden by default:** Zero dollar figures (`$`, numeric totals, or `estVal` trailing text in `Recently added`) render on Home until the user taps `Show value`.
3. **Typography, Tap Targets & AAA Palette:**
   - Every `Text` style on Home and Sidebar/Menu uses `fontSize >= 18.0` (`20.0` for body/secondary copy).
   - Every interactive button and nav row has `minHeight: 56.0`.
   - Every icon has a visible text label.
   - Palette (AAA verified in `contrast_output.md`):
     - Navy text: `Color(0xFF0B1A2E)`
     - Blue (primary buttons, badge, action borders): `Color(0xFF1D4F91)`
     - Gold active marker (6px left bar only — **never text**): `Color(0xFFC9A400)`
     - Border / skeleton: `Color(0xFFD5DEEA)`
     - Page background: `Color(0xFFEEF3F8)`
     - Sidebar background: `Color(0xFFF7F9FC)`
     - Card / white: `Color(0xFFFFFFFF)`
     - Active / next-action background: `Color(0xFFE8F0FB)`
     - Value-card background: `Color(0xFFF3F6FA)`
     - Error text / border: `Color(0xFF6B1A1A)`
     - Error background: `Color(0xFFFFF5F5)`
4. **Preserve all existing pages:** All `switch (_activeRoute)` cases in `BaseLayout._buildBodyForRoute()` (`numista_mobile/lib/screens/base_layout.dart:323-456`) remain intact.
5. **Out of scope:** Wishlist auto-fill from coin programs (separate plan `PLAN_WISHLIST_AUTOFILL_20261114.md`).

---

## 1. Definitive Runtime Wiring Decisions (Closing All Review Ambiguities)

1. **`reviewQueueCount` stream source:** `base_layout.dart:869-883` already streams `FirebaseFirestore.instance.collection('users').doc(email).collection('review_queue').snapshots()`. Move that `StreamBuilder` up to wrap `_buildDesktopLayout` / `_buildMobileLayout` (or compute `reviewQueueCount` in a shared helper method `_reviewQueueStream(String email)`) so both the `Review` nav badge and `HomeDashboard(reviewQueueCount: count, isReviewCountLoading: isLoading)` receive the identical live count. Hide the badge while `snapshot.connectionState == ConnectionState.waiting` or `count == 0`.
2. **`CollectionCardImage` & `SignedStorageImage`:** Verified at `numista_mobile/lib/widgets/collection_card_image.dart:234-248` that `CollectionCardImage` already delegates to `SignedStorageImage` (handling `gs://`, `/users/...`, and catalog `CoinImageService` lookups). Add an optional `WidgetBuilder? emptyPlaceholderBuilder` parameter to `CollectionCardImage` (`collection_card_image.dart:115, 215`) so `HomeDashboard` passes `_buildNoPhotoYetTile` without breaking existing callers.
3. **`Ask Morgan` Submit, Microphone & Photo:**
   - **Text submit (`TextField.onSubmitted`):** Calls `widget.onAskMorganWithQuery?.call(text.trim())` when non-empty.
   - **Microphone button:** No `speech_to_text` service exists in `numista_mobile/lib/`. Tapping `Microphone` shows a `SnackBar` (`"Voice input coming soon — type your question above."`) and focuses the question `TextField`. The button remains rendered, labeled `"Microphone"`, and `56px` tall.
   - **Photo button:** Calls `widget.onTakePhoto?.call()`, which navigates to `'Take a photo'` (`base_layout.dart:385-391`).
4. **Card & Tile Taps:**
   - `Coin program` card: Tapping calls `widget.onOpenPrograms?.call()`, which navigates to `'Coin Programs'`.
   - `Recently added` coin tile: Tapping calls `widget.onNavigateToCollection?.call()`, navigating to `'My Collection'`.
5. **Admin items placement (definitive):** When `AuthService.isAdmin == true`, render `AI Trainer Board`, `Admin Grade Flags`, `Beta Feedback Inbox`, and `Admin: Support Portal` at the bottom of the `Settings & Help` group (both in desktop accordion and phone `Settings & Help` drill-in), below a divider.
6. **`Your next action` when `totalCoins > 0 && reviewQueueCount == 0` (definitive):**
   - Eyebrow: `"Your next action"`
   - Headline: `"Explore your collection"`
   - Subtext: `"You have $totalCoins coin${totalCoins == 1 ? '' : 's'} saved. Open your collection or track a coin program."`
   - Button (`56px`, `#1D4F91`): `"My Collection"` -> `widget.onNavigateToCollection?.call()`.

---

## 2. Piece 1: Sidebar & Phone Menu (`base_layout.dart`)

### 2.1 Verbatim Anchors & `file:line` Targets (`d1ee299d`)

- `numista_mobile/lib/screens/base_layout.dart:60-76` — `_BaseLayoutState` fields (`_activeRoute`, `_isSidebarCollapsed`). Add:
  ```dart
  String? _openAccordionGroup; // null | 'Research' | 'Estate & Transfers' | 'Settings & Help'
  bool _isPhoneMenuOpen = false;
  String? _phoneDrillGroup; // null | 'Research' | 'Estate & Transfers' | 'Settings & Help'
  ```
- `numista_mobile/lib/screens/base_layout.dart:561-675` — `_buildMobileLayout(String email)` (currently uses `bottomNavigationBar: NavigationBar(...)` and unlabelled `_MorganFab` / `FloatingActionButton`). Replace with `SPEC_v2_1.md` phone header (`Numista.Ai` + labeled `Menu` button, `56px` min height) and conditional full-screen `_PhoneMenuOverlay`.
- `numista_mobile/lib/screens/base_layout.dart:678-960` — `_buildDesktopLayout(String email, String displayName)`. Update sidebar `Container` to `Color(0xFFF7F9FC)` with `BorderSide(color: Color(0xFFD5DEEA))`, wrap `ListView` in `Scrollbar(thumbVisibility: true)` for `1024x768` overflow visibility, and render the 6 top-level items (`Add to collection`, `Home`, `My Collection`, `Coin Programs`, `Wishlist`, `Review`) + 3 `_SidebarAccordionGroup` widgets.
- `numista_mobile/lib/screens/base_layout.dart:1139-1200` — `_buildNavItem(String title, ...)`. Enforce `minHeight: 56.0`, `fontSize: 18.0`, `#0B1A2E` text, `6.0px` `#C9A400` left active bar, and `#E8F0FB` active fill.
- `numista_mobile/lib/screens/base_layout.dart:1462-1499` — Replace `_MoreSection` (`ExpansionTile` "More") with `_SidebarAccordionGroup`.

### 2.2 Dart Widget Skeletons — Piece 1

```dart
class _SidebarAccordionGroup extends StatelessWidget {
  final String title;
  final IconData icon;
  final bool isExpanded;
  final VoidCallback onToggle;
  final List<Widget> children;

  const _SidebarAccordionGroup({
    required this.title,
    required this.icon,
    required this.isExpanded,
    required this.onToggle,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: onToggle,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  Icon(icon, size: 22, color: const Color(0xFF0B1A2E)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      title,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: isExpanded ? FontWeight.w700 : FontWeight.w500,
                        color: const Color(0xFF0B1A2E),
                      ),
                    ),
                  ),
                  Icon(
                    isExpanded ? Icons.keyboard_arrow_down : Icons.chevron_right,
                    size: 22,
                    color: const Color(0xFF0B1A2E),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (isExpanded)
          Padding(
            padding: const EdgeInsets.only(left: 16),
            child: Column(children: children),
          ),
      ],
    );
  }
}
```

```dart
class _PhoneMenuOverlay extends StatelessWidget {
  final String displayName;
  final String activeRoute;
  final int reviewCount;
  final bool isReviewLoading;
  final String? drillGroup;
  final VoidCallback onClose;
  final VoidCallback onBack;
  final ValueChanged<String> onOpenGroup;
  final ValueChanged<String> onSelectRoute;

  const _PhoneMenuOverlay({
    required this.displayName,
    required this.activeRoute,
    required this.reviewCount,
    required this.isReviewLoading,
    required this.drillGroup,
    required this.onClose,
    required this.onBack,
    required this.onOpenGroup,
    required this.onSelectRoute,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFFF7F9FC),
      child: SafeArea(
        child: Column(
          children: [
            // Header: Menu + Close (or < Back + Group Title when drilled in)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: const BoxDecoration(
                color: Color(0xFFFFFFFF),
                border: Border(bottom: BorderSide(color: Color(0xFFD5DEEA))),
              ),
              child: Row(
                children: [
                  if (drillGroup != null) ...[
                    OutlinedButton.icon(
                      onPressed: onBack,
                      icon: const Icon(Icons.chevron_left, color: Color(0xFF0B1A2E)),
                      label: const Text('Back', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: Color(0xFF0B1A2E))),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 56),
                        side: const BorderSide(color: Color(0xFF1D4F91), width: 1.5),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(drillGroup!, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: Color(0xFF0B1A2E))),
                    ),
                  ] else ...[
                    const Expanded(
                      child: Text('Menu', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: Color(0xFF0B1A2E))),
                    ),
                    OutlinedButton.icon(
                      onPressed: onClose,
                      icon: const Icon(Icons.close, color: Color(0xFF0B1A2E)),
                      label: const Text('Close', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: Color(0xFF0B1A2E))),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 56),
                        side: const BorderSide(color: Color(0xFF1D4F91), width: 1.5),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                // _buildTopLevelItems() and _buildGroupChildren() reuse the same shared
                // ordered route tables (_kTopLevelNavItems / _kNavGroups) as the desktop sidebar.
                children: drillGroup == null
                    ? _buildTopLevelItems()
                    : _buildGroupChildren(drillGroup!),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
```

---

## 3. Piece 2: Home Screen (`home_dashboard.dart`)

### 3.1 Verbatim Anchors & `file:line` Targets (`d1ee299d`)

- `numista_mobile/lib/screens/base_layout.dart:325-345` — Pass `onAddCoin: () => _navigateTo('Add New Coins')`, `onTakePhoto: () => _navigateTo('Take a photo')`, `onOpenReview: () => _navigateTo('Review Hub')`, `onOpenPrograms: () => _navigateTo('Coin Programs')`, `reviewQueueCount: reviewCount`, and `isReviewCountLoading: isReviewLoading` to `HomeDashboard`.
- `numista_mobile/lib/screens/home_dashboard.dart:31-48` — Add those constructor parameters to `HomeDashboard`.
- `numista_mobile/lib/screens/home_dashboard.dart:62-75` — Add `bool _showCollectionValue = false;`, `final TextEditingController _morganQueryCtrl = TextEditingController();`, `final FocusNode _morganFocusNode = FocusNode();`, and `int _streamNonce = 0;` (for `Try again`). Dispose `_morganQueryCtrl.dispose()` and `_morganFocusNode.dispose()` in `HomeDashboard`'s `dispose()`.
- Dashed borders: Use a solid `1.5px` `#1D4F91` border for v1 on `_buildCollectionValueCard` and `_buildNoPhotoYetTile` (dashed `CustomPainter` is a follow-up), keeping all AAA contrast and layout identical.
- `numista_mobile/lib/screens/home_dashboard.dart:314-335` — Replace `CircularProgressIndicator` and `"Dashboard unavailable"` with `_buildLoadingHome()` and `_buildErrorHome()`.
- `numista_mobile/lib/screens/home_dashboard.dart:512-907` — Replace legacy `DASHBOARD` header, `Category Breakdown`, `Metric cards`, `PortfolioChartsPanel`, and `Recently Added` list (specifically removing `trailing: Text(estVal)` at lines `888-892` and `_CoinThumbnail` at lines `874-877`) with the 5 `SPEC_v2_1.md` sections.
- `numista_mobile/lib/screens/home_dashboard.dart:7779-7950` — Update `_MorganDashboardCard` to the light `#FFFFFF` / `#1D4F91` / `#0B1A2E` `Ask Morgan` card.
- `numista_mobile/lib/widgets/collection_card_image.dart:115, 215` — Add optional `WidgetBuilder? emptyPlaceholderBuilder` so `No photo yet` renders cleanly when no photo resolves.

### 3.2 Dart Widget Skeletons — Piece 2

```dart
Widget _buildLoadingHome() {
  return SingleChildScrollView(
    padding: const EdgeInsets.all(20),
    child: Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFFFF),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF1D4F91), width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 3, color: Color(0xFF1D4F91))),
              SizedBox(width: 14),
              Text('Loading your home', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: Color(0xFF0B1A2E))),
            ],
          ),
          const SizedBox(height: 6),
          const Text('This may take a moment.', style: TextStyle(fontSize: 20, color: Color(0xFF0B1A2E))),
          const SizedBox(height: 16),
          Container(height: 18, width: double.infinity, decoration: BoxDecoration(color: const Color(0xFFD5DEEA), borderRadius: BorderRadius.circular(8))),
          const SizedBox(height: 12),
          Container(height: 44, width: 160, decoration: BoxDecoration(color: const Color(0xFFD5DEEA), borderRadius: BorderRadius.circular(8))),
        ],
      ),
    ),
  );
}

Widget _buildErrorHome() {
  return Padding(
    padding: const EdgeInsets.all(20),
    child: Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF5F5),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF6B1A1A), width: 1.5),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text("We couldn't load your home", style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: Color(0xFF6B1A1A))),
          const SizedBox(height: 8),
          const Text('Please try again. Your coins are safe.', style: TextStyle(fontSize: 20, color: Color(0xFF0B1A2E))),
          const SizedBox(height: 18),
          ElevatedButton(
            onPressed: () => setState(() => _streamNonce++),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF1D4F91),
              foregroundColor: const Color(0xFFFFFFFF),
              minimumSize: const Size(140, 56),
            ),
            child: const Text('Try again', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    ),
  );
}
```

```dart
Widget _buildCollectionValueCard(int totalCoins, double portfolioValue) {
  final formattedWords = '${intl.NumberFormat('#,##0').format(portfolioValue.round())} dollars';
  return Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: const Color(0xFFF3F6FA),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: const Color(0xFF1D4F91), width: 1.5), // dashed custom painter in build
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Collection value', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: Color(0xFF0B1A2E))),
        const SizedBox(height: 8),
        if (totalCoins == 0)
          const Text(
            'No coins yet. Value stays hidden for your safety once you add some.',
            style: TextStyle(fontSize: 20, color: Color(0xFF0B1A2E)),
          )
        else if (!_showCollectionValue) ...[
          const Text('Hidden for your safety', style: TextStyle(fontSize: 20, color: Color(0xFF0B1A2E))),
          const SizedBox(height: 14),
          OutlinedButton(
            onPressed: () => setState(() => _showCollectionValue = true),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(140, 56),
              side: const BorderSide(color: Color(0xFF1D4F91), width: 1.5),
            ),
            child: const Text('Show value', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: Color(0xFF0B1A2E))),
          ),
        ] else ...[
          Text(formattedWords, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: Color(0xFF0B1A2E))),
          const SizedBox(height: 14),
          OutlinedButton(
            onPressed: () => setState(() => _showCollectionValue = false),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(140, 56),
              side: const BorderSide(color: Color(0xFF1D4F91), width: 1.5),
            ),
            child: const Text('Hide value', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: Color(0xFF0B1A2E))),
          ),
        ],
      ],
    ),
  );
}

Widget _buildNoPhotoYetTile() {
  return Container(
    width: 96,
    height: 96,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      border: Border.all(color: const Color(0xFF1D4F91), width: 2), // dashed circle painter in build
    ),
    child: const Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(Icons.no_photography_outlined, size: 22, color: Color(0xFF1D4F91)),
        SizedBox(height: 4),
        Text('No photo\nyet', textAlign: TextAlign.center, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: Color(0xFF0B1A2E), height: 1.1)),
      ],
    ),
  );
}
```

---

## 4. Verification: Runnable Test Skeletons, CLI & Git Gate

### 4.1 `numista_mobile/test/home_sidebar_v21_test.dart` (Skeletons)

```dart
void main() {
  testWidgets('1. Media rule: real photo or No photo yet, zero concept SVGs', (tester) async {
    await tester.pumpWidget(_wrapTestHome(coins: [_coinWithoutPhoto, _coinWithPhoto]));
    await tester.pumpAndSettle();
    expect(find.byType(CollectionCardImage), findsWidgets);
    expect(find.textContaining('No photo'), findsOneWidget);
    expect(find.textContaining(r'$'), findsNothing);
  });

  testWidgets('2. Value hidden by default; Show value reveals and Hide value hides', (tester) async {
    await tester.pumpWidget(_wrapTestHome(coins: [_coinValued12400]));
    await tester.pumpAndSettle();
    expect(find.text('Hidden for your safety'), findsOneWidget);
    expect(find.textContaining('12,400'), findsNothing);
    await tester.tap(find.text('Show value'));
    await tester.pump();
    expect(find.textContaining('12,400 dollars'), findsOneWidget);
    expect(find.text('Hide value'), findsOneWidget);
    await tester.tap(find.text('Hide value'));
    await tester.pump();
    expect(find.text('Hidden for your safety'), findsOneWidget);
  });

  testWidgets('3. Typography >= 18px and tap targets >= 56px', (tester) async {
    await tester.pumpWidget(_wrapTestHome(coins: [_coinValued12400]));
    await tester.pumpAndSettle();
    for (final w in tester.widgetList<Text>(find.byType(Text))) {
      final size = w.style?.fontSize;
      if (size != null) expect(size, greaterThanOrEqualTo(18.0));
    }
    expect(tester.getSize(find.widgetWithText(OutlinedButton, 'Show value')).height, greaterThanOrEqualTo(56.0));
  });

  testWidgets('4. Desktop accordion: single group open at a time', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(_wrapTestShell());
    await tester.tap(find.text('Research'));
    await tester.pump();
    expect(find.text('Coin Search'), findsOneWidget);
    await tester.tap(find.text('Estate & Transfers'));
    await tester.pump();
    expect(find.text('Coin Search'), findsNothing);
    expect(find.text('Estate Planning'), findsOneWidget);
  });

  testWidgets('5. Phone 390px menu & drill-in Back', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(_wrapTestShell());
    await tester.tap(find.text('Menu'));
    await tester.pump();
    expect(find.text('Close'), findsOneWidget);
    await tester.tap(find.text('Research'));
    await tester.pump();
    expect(find.text('Back'), findsOneWidget);
    expect(find.text('Coin Search'), findsOneWidget);
    await tester.tap(find.text('Back'));
    await tester.pump();
    expect(find.text('Close'), findsOneWidget);
  });

  testWidgets('6. Empty, Loading, and Error states', (tester) async {
    await tester.pumpWidget(_wrapTestHome(isLoading: true));
    expect(find.text('Loading your home'), findsOneWidget);
    await tester.pumpWidget(_wrapTestHome(hasError: true));
    expect(find.text("We couldn't load your home"), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
    await tester.pumpWidget(_wrapTestHome(coins: []));
    expect(find.text('Add your first coin'), findsOneWidget);
    expect(find.text('Show value'), findsNothing);
  });
}
```

### 4.2 CLI Verification & Screenshot Matrix (Post-Approval Execution)

```bash
cd numista_mobile
flutter analyze
flutter test test/home_sidebar_v21_test.dart
```

Playwright / Flutter Web visual verification at:
- `1440×900`: Default (value hidden), `Estate & Transfers` expanded, `Show value` revealed, Empty, Loading, Error.
- `1024×768`: Default, `Research` expanded + sidebar scrolled to bottom (`Settings & Help` visible, no clipping).
- `390×844`: Phone Home (`Add to collection` CTA), Phone Menu, `Research` / `Estate & Transfers` / `Settings & Help` drill-ins.

### 4.3 `git add` Manifest & Rollback
- **Files to stage:**
  - `numista_mobile/lib/screens/base_layout.dart`
  - `numista_mobile/lib/screens/home_dashboard.dart`
  - `numista_mobile/lib/widgets/collection_card_image.dart`
  - `numista_mobile/test/home_sidebar_v21_test.dart`
- **Rollback:** `git revert <commit_sha>` cleanly restores all 3 modified source files with zero backend or Firestore schema changes.
- **Gates:** CoS `95+`, SAG `95+`, Eric's typed `YES` before any code/branch; Field Tester + UX Designer preview review; separate typed `YES` before deploy.
