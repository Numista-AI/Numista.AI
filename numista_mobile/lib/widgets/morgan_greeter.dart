import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import '../constants.dart';
import '../screens/add_coins_hub.dart' show buildAddCoinsHtmlPath;
import '../services/auth_service.dart';
import '../services/morgan_prefs.dart';
import '../utils/web_history_helper.dart';
import 'morgan_setup_dialog.dart';
import 'morgan_guide_flow.dart';
import 'morgan_guides.dart';
import '../utils/platform_gate.dart';

/// Morgan — Numista.AI's AI concierge greeter.
///
/// Shown to new users (empty collection) on first login.
/// Can also be recalled at any time via the Morgan FAB button in BaseLayout.
///
/// Displays Morgan's avatar, a personal greeting, and 4 large plain-English
/// action tiles that route to the key app features.
class MorganGreeter extends StatefulWidget {
  /// Tracks whether the most recent navigation out of MorganGreeter came from
  /// the "Add to Collection" sub-menu chooser so BaseLayout builds exact Back history.
  static bool lastActionFromChooser = false;

  /// Called when the user picks an action tile or dismisses Morgan.
  /// [route] is the BaseLayout route string to navigate to,
  /// or null if the user tapped "Browse on my own".
  final void Function(String? route, String? tabName) onAction;

  /// Whether this is the very first time the user has seen Morgan.
  /// Affects the greeting message slightly.
  final bool isFirstVisit;

  /// Opens directly onto the "Add to Collection" sub-menu chooser (e.g. from /?view=add_chooser or Back).
  final bool initialShowSubMenu;

  /// Optional override when the chooser is embedded in BaseLayout and Back should pop to Home.
  final VoidCallback? onBackFromSubMenu;

  /// Optional test hook for intercepting direct importer launches.
  @visibleForTesting
  final Future<void> Function(Uri uri)? testLaunchUrl;

  const MorganGreeter({
    super.key,
    required this.onAction,
    this.isFirstVisit = true,
    this.initialShowSubMenu = false,
    this.onBackFromSubMenu,
    this.testLaunchUrl,
  });

  /// Dynamic display brand name (flips cleanly in Wave 3 via 1 constant/define).
  static const String brandDisplayName = String.fromEnvironment(
    'BRAND_DISPLAY_NAME',
    defaultValue: 'Numista.AI',
  );

  static const String _prefKey = 'morgan_greeter_seen';

  /// Show Morgan on the first visit, or when settings explicitly opt back in.
  ///
  /// Delegates to [MorganPrefs.showOnStartup]: an explicit boolean wins, and
  /// a null preference shows Morgan only when [MorganGreeter.markSeen] has
  /// not already written `morgan_greeter_seen`.
  static Future<bool> shouldShow() => MorganPrefs.showOnStartup();

  /// Marks the greeter as seen (`morgan_greeter_seen`).
  ///
  /// This alone is not the dismiss write. Every path that leaves the greeter
  /// and enters the app also calls [MorganPrefs.setShowOnStartup] false.
  static Future<void> markSeen() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefKey, true);
  }

  @override
  State<MorganGreeter> createState() => _MorganGreeterState();
}

class _MorganGreeterState extends State<MorganGreeter>
    with TickerProviderStateMixin {

  // ── Animation controllers ───────────────────────────────────────────────────
  late final AnimationController _fadeCtrl;
  late final AnimationController _bobCtrl;
  late final AnimationController _tilesCtrl;

  late final Animation<double> _fadeAnim;
  late final Animation<double> _bobAnim;
  late final Animation<double> _tilesAnim;

  // ── Colours ─────────────────────────────────────────────────────────────────
  Color get _bg => Theme.of(context).brightness == Brightness.dark ? const Color(0xFF0B1220) : const Color(0xFFF4F4F2);
  static const _teal    = Color(0xFF2DD4BF);   // teal accent (matches logo eyes)
  Color get _text => Theme.of(context).brightness == Brightness.dark ? Colors.white : const Color(0xFF0F172A);
  Color get _sub => Theme.of(context).brightness == Brightness.dark ? const Color(0xFF94A3B8) : const Color(0xFF5A5C69);

  // ── Greeting copy ───────────────────────────────────────────────────────────
  String _firstName = 'there'; // populated async in initState
  bool _showingSubMenu = false;

  @override
  void initState() {
    super.initState();
    _showingSubMenu = widget.initialShowSubMenu;
    if (_showingSubMenu) {
      AppHistoryHelper.syncWebRouteHistory('Add to Collection', inChooser: true, replace: true);
    }

    // Load preferred name async — rebuild once loaded
    MorganPrefs.getDisplayName().then((name) {
      if (mounted) setState(() => _firstName = name);
    });

    // Overall fade-in
    _fadeCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 600));
    _fadeAnim = CurvedAnimation(parent: _fadeCtrl, curve: Curves.easeOut);

    // Gentle avatar bob: up 4px → down 4px → repeat
    _bobCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 2800));
    _bobAnim = Tween<double>(begin: -4, end: 4).animate(
        CurvedAnimation(parent: _bobCtrl, curve: Curves.easeInOut));
    _bobCtrl.repeat(reverse: true);

    // Staggered tile slide-up
    _tilesCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 500));
    _tilesAnim = CurvedAnimation(parent: _tilesCtrl, curve: Curves.easeOut);

    // Start animations in sequence
    _fadeCtrl.forward().then((_) => _tilesCtrl.forward());
  }

  @override
  void dispose() {
    _fadeCtrl.dispose();
    _bobCtrl.dispose();
    _tilesCtrl.dispose();
    super.dispose();
  }

  String get _greeting {
    final hour = DateTime.now().hour;
    if (hour < 12) return 'Good morning';
    if (hour < 17) return 'Good afternoon';
    return 'Good evening';
  }

  String get _headlineText => widget.isFirstVisit
      ? '$_greeting, $_firstName — welcome to ${MorganGreeter.brandDisplayName}!'
      : '$_greeting, $_firstName — glad you stopped by!';

  String get _subText => widget.isFirstVisit
      ? "I'm Morgan, your concierge owl. Pull up a chair and let's get your American coins, notes, and medals organized the easy way."
      : "I've got you covered whenever you're ready — what should we look at next?";

  // ── Main Menu Tiles ──────────────────────────────────────────────────────────
  List<_ActionTile> get _mainTiles => [
    _ActionTile(
      tileId: 'add_collection',
      emoji: '➕',
      icon: Icons.add_circle_outline_rounded,
      color: const Color(0xFF10B981), // emerald green
      title: 'Add coins, notes, or medals',
      subtitle: 'Interactive tools: checklists, scanning, spreadsheets...',
      route: '',
    ),
    _ActionTile(
      tileId: 'dashboard',
      emoji: '🏠',
      icon: Icons.dashboard_rounded,
      color: const Color(0xFF3B82F6), // vibrant blue
      title: 'Go to Homepage / Dashboard',
      subtitle: 'Check portfolio value, market updates, and stats',
      route: 'Home Dashboard',
    ),
    _ActionTile(
      tileId: 'collection',
      emoji: '🗂️',
      icon: Icons.collections_bookmark_rounded,
      color: const Color(0xFF8B5CF6), // royal purple
      title: 'Browse my collection',
      subtitle: 'See everything you\'ve added so far',
      route: 'My Collection',
    ),
    _ActionTile(
      tileId: 'chat',
      emoji: '💬',
      icon: Icons.forum_rounded,
      color: _teal, // teal accent
      title: 'Chat with Morgan',
      subtitle: 'Ask me anything about coins, history, or values',
      route: 'AI Deepdive',
    ),
  ];

  // ── Sub-Menu Ingestion Tiles ────────────────────────────────────────────────
  List<_ActionTile> get _subTiles => [
    _ActionTile(
      tileId: 'programs',
      emoji: '📋',
      icon: Icons.playlist_add_check_rounded,
      color: const Color(0xFFF59E0B), // amber
      title: 'US Mint Coin Programs',
      subtitle: 'Interactive checklists for state quarters, dollars, etc.',
      route: 'Coin Programs',
    ),
    _ActionTile(
      tileId: 'invoice',
      emoji: '📄',
      icon: Icons.receipt_long_rounded,
      color: const Color(0xFF3B82F6), // blue
      title: 'Receipt or Invoice Scan',
      subtitle: 'Photo or PDF — I\'ll read and extract coins',
      route: 'Add New Coins',
      tabName: 'upload',
      directImporterMode: 'invoice',
    ),
    _ActionTile(
      tileId: 'spreadsheet',
      emoji: '📊',
      icon: Icons.table_chart_rounded,
      color: const Color(0xFF10B981), // emerald green
      title: 'Upload Spreadsheet or CSV',
      subtitle: 'Import list from Excel or CSV files',
      route: 'Add New Coins',
      tabName: 'upload',
      directImporterMode: 'spreadsheet',
    ),
    _ActionTile(
      tileId: 'camera_scanner',
      emoji: '📷',
      icon: Icons.photo_camera_rounded,
      color: const Color(0xFFEC4899), // pink
      title: isNativePhone ? 'Take Photo / Camera' : 'Webcam / Camera Scanner',
      subtitle: isNativePhone
          ? 'Snap obverse/reverse pictures using your phone camera'
          : 'Snap obverse/reverse pictures to add instantly',
      route: 'Add New Coins',
      tabName: 'camera',
    ),
    _ActionTile(
      tileId: 'manual',
      emoji: '✍️',
      icon: Icons.edit_note_rounded,
      color: const Color(0xFF8B5CF6), // purple
      title: 'Manual Form Entry',
      subtitle: 'Type coin, note, or medal details directly',
      route: 'Add New Coins',
      tabName: 'manual',
    ),
  ];

  // ── Build ───────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final isDesktop = MediaQuery.of(context).size.width >= 800;
    final maxWidth = isDesktop && _showingSubMenu ? 780.0 : 540.0;

    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_showingSubMenu) {
          if (widget.onBackFromSubMenu != null) {
            widget.onBackFromSubMenu!();
          } else {
            setState(() => _showingSubMenu = false);
            AppHistoryHelper.syncWebRouteHistory('Home Dashboard', replace: true);
          }
        }
      },
      child: Scaffold(
        backgroundColor: _bg,
        body: SafeArea(
          child: FadeTransition(
            opacity: _fadeAnim,
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 250),
                curve: Curves.easeInOut,
                constraints: BoxConstraints(maxWidth: maxWidth),
                child: ScrollConfiguration(
                  behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 350),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      transitionBuilder: (Widget child, Animation<double> animation) {
                        final isSubMenu = child.key == const ValueKey('sub_menu');
                        final beginOffset = isSubMenu ? const Offset(0.2, 0.0) : const Offset(-0.2, 0.0);
                        final slide = Tween<Offset>(begin: beginOffset, end: Offset.zero)
                            .animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic));
                        return FadeTransition(
                          opacity: animation,
                          child: SlideTransition(position: slide, child: child),
                        );
                      },
                      child: _showingSubMenu
                          ? _buildSubMenu(context, isDesktop)
                          : _buildMainMenu(context),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMainMenu(BuildContext context) {
    return Column(
      key: const ValueKey('main_menu'),
      children: [
        // ── Morgan avatar ──────────────────────────────────────
        AnimatedBuilder(
          animation: _bobAnim,
          builder: (_, child) => Transform.translate(
            offset: Offset(0, _bobAnim.value),
            child: child,
          ),
          child: _MorganAvatar(),
        ),
        const SizedBox(height: 20),

        // ── Greeting ───────────────────────────────────────────
        Text(
          _headlineText,
          style: TextStyle(
            color: _text,
            fontSize: 24,
            fontWeight: FontWeight.bold,
            height: 1.3,
            letterSpacing: -0.3,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        Text(
          _subText,
          style: TextStyle(
            color: _sub,
            fontSize: 14,
            height: 1.4,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 28),

        // ── Action tiles ───────────────────────────────────────
        AnimatedBuilder(
          animation: _tilesAnim,
          builder: (_, child) => Opacity(
            opacity: _tilesAnim.value,
            child: Transform.translate(
              offset: Offset(0, 15 * (1 - _tilesAnim.value)),
              child: child,
            ),
          ),
          child: Column(
            children: _mainTiles.map((tile) => Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _ActionTileCard(
                tile: tile,
                onTap: () => _onTileTap(tile),
              ),
            )).toList(),
          ),
        ),
        const SizedBox(height: 8),

        // ── "Browse on my own" link (SU-9: WCAG AA contrast >= 4.5:1) ──
        TextButton(
          onPressed: () async {
            await _dismissIntoApp();
            widget.onAction(null, null);
          },
          child: Text(
            'I\'ll browse on my own, thanks',
            style: TextStyle(
              color: Theme.of(context).brightness == Brightness.dark
                  ? const Color(0xFFE2E8F0)
                  : const Color(0xFF334155),
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(height: 12),

        // ── Morgan credit line ────────────────────────────────
        _buildCreditLine(),
      ],
    );
  }

  Widget _buildSubMenu(BuildContext context, bool isDesktop) {
    return Column(
      key: const ValueKey('sub_menu'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // ── Back Button & Header ───────────────────────────────
        Row(
          children: [
            IconButton(
              icon: Icon(Icons.arrow_back_rounded, color: _text, size: 24),
              onPressed: () {
                if (widget.onBackFromSubMenu != null) {
                  widget.onBackFromSubMenu!();
                } else {
                  setState(() => _showingSubMenu = false);
                  AppHistoryHelper.syncWebRouteHistory('Home Dashboard', replace: true);
                }
              },
              tooltip: 'Back to main menu',
            ),
            const SizedBox(width: 8),
            Text(
              'Add to Collection',
              style: TextStyle(
                color: _text,
                fontSize: 20,
                fontWeight: FontWeight.bold,
                letterSpacing: -0.2,
              ),
            ),
          ],
        ),
        Padding(
          padding: EdgeInsets.only(left: 12, top: 4, bottom: 20),
          child: Text(
            'Choose how you\'d like to add items.',
            style: TextStyle(color: _sub, fontSize: 13),
          ),
        ),

        // ── Sub-menu options (Responsive Grid / List) ──────────
        if (isDesktop)
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
              mainAxisExtent: 82, // tight height to fit on screen
            ),
            itemCount: _subTiles.length,
            itemBuilder: (context, index) {
              final tile = _subTiles[index];
              return _ActionTileCard(
                tile: tile,
                compact: true,
                onTap: () => _onTileTap(tile),
              );
            },
          )
        else
          Column(
            children: _subTiles.map((tile) => Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _ActionTileCard(
                tile: tile,
                compact: true,
                onTap: () => _onTileTap(tile),
              ),
            )).toList(),
          ),
        
        const SizedBox(height: 24),
        Center(child: _buildCreditLine()),
      ],
    );
  }

  Widget _buildCreditLine() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Container(
          width: 6, height: 6,
          decoration: BoxDecoration(
            color: _teal,
            shape: BoxShape.circle,
            boxShadow: [BoxShadow(
                color: _teal.withAlpha(150),
                blurRadius: 6,
                spreadRadius: 1)],
          ),
        ),
        const SizedBox(width: 6),
        Text(
          'Morgan • Your ${MorganGreeter.brandDisplayName} Concierge',
          style: TextStyle(color: _sub, fontSize: 12),
        ),
      ],
    );
  }

  /// Leaves the greeter and enters the app. Not used for the Add-to-Collection
  /// submenu, and not used by [PopScope] (that only backs out of the submenu).
  Future<void> _dismissIntoApp() async {
    await MorganPrefs.setShowOnStartup(false);
    await MorganGreeter.markSeen();
  }

  // ── Tile tap handler ──────────────────────────────────────────────────────
  Future<void> _onTileTap(_ActionTile tile) async {
    if (tile.tileId == 'add_collection') {
      setState(() {
        _showingSubMenu = true;
      });
      AppHistoryHelper.syncWebRouteHistory('Add to Collection', inChooser: true);
      return;
    }

    // Show name setup on very first tile tap. Dismissing the dialog stays
    // on the greeter, so it must not opt out of the next startup.
    final setupDone = await MorganPrefs.isSetupDone();
    if (!setupDone && mounted) {
      final confirmed = await showMorganSetup(context);
      await MorganPrefs.markSetupDone();
      if (!confirmed || !mounted) return;
    }

    await _dismissIntoApp();

    // Start the matching guide flow
    final guide = MorganGuides.forTileId(tile.tileId);
    if (guide != null) MorganGuideService.start(guide);

    // 1-click direct launch to focused importer for Receipt/Invoice Scan & Spreadsheet/CSV (D2/D3)
    if (tile.directImporterMode != null) {
      AppHistoryHelper.syncWebRouteHistory('Add to Collection', inChooser: true, replace: true);
      String email = '';
      try {
        email = AuthService.userEmail;
      } catch (_) {}
      final path = buildAddCoinsHtmlPath(
        email,
        mode: tile.directImporterMode,
        from: 'chooser',
      );
      final uri = kIsWeb
          ? Uri.base.resolve(path)
          : Uri.parse('https://$kAppPublicDomain$path');
      if (widget.testLaunchUrl != null) {
        await widget.testLaunchUrl!(uri);
        return;
      }
      if (kIsWeb) {
        await launchUrl(uri, webOnlyWindowName: '_self');
      } else {
        await launchUrl(uri, mode: LaunchMode.platformDefault);
      }
      return;
    }

    MorganGreeter.lastActionFromChooser = _showingSubMenu;
    // Navigate to the target screen
    if (mounted) widget.onAction(tile.route, tile.tabName);
  }
}

// ── Morgan Avatar widget ───────────────────────────────────────────────────────
class _MorganAvatar extends StatelessWidget {
  static const _gold = Color(0xFFD4A843);
  static const _teal = Color(0xFF2DD4BF);

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: Alignment.center,
      children: [
        // Outer glow ring
        Container(
          width: 116,
          height: 116,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(
              colors: [
                _teal.withAlpha(40),
                _gold.withAlpha(20),
                Colors.transparent,
              ],
            ),
          ),
        ),
        // Gold border ring
        Container(
          width: 104,
          height: 104,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: const LinearGradient(
              colors: [Color(0xFFD4A843), Color(0xFF8B6914)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            boxShadow: [
              BoxShadow(
                  color: _gold.withAlpha(80),
                  blurRadius: 16,
                  spreadRadius: 2),
              BoxShadow(
                  color: _teal.withAlpha(60),
                  blurRadius: 24,
                  spreadRadius: 0),
            ],
          ),
        ),
        // Avatar image
        ClipOval(
          child: Image.asset(
            'assets/morgan_avatar.png',
            width: 98,
            height: 98,
            fit: BoxFit.cover,
            errorBuilder: (context, error, stackTrace) => Container(
              width: 98,
              height: 98,
              color: const Color(0xFF162033),
              child: const Icon(Icons.smart_toy_rounded,
                  color: Color(0xFF2DD4BF), size: 48),
            ),
          ),
        ),
      ],
    );
  }
}

// ── Data class for action tiles ────────────────────────────────────────────────
class _ActionTile {
  final String tileId;  // used by MorganGuides.forTileId()
  final String emoji;
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final String route;
  final String? tabName;
  final String? directImporterMode;

  const _ActionTile({
    required this.tileId,
    required this.emoji,
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.route,
    this.tabName,
    this.directImporterMode,
  });
}

// ── Individual action tile card ────────────────────────────────────────────────
class _ActionTileCard extends StatefulWidget {
  final _ActionTile tile;
  final VoidCallback onTap;
  final bool compact;
  const _ActionTileCard({
    required this.tile,
    required this.onTap,
    this.compact = false,
  });

  @override
  State<_ActionTileCard> createState() => _ActionTileCardState();
}

class _ActionTileCardState extends State<_ActionTileCard> {
  bool _pressed = false;

  Color get _surface => Theme.of(context).brightness == Brightness.dark ? const Color(0xFF162033) : Colors.white;
  Color get _text => Theme.of(context).brightness == Brightness.dark ? Colors.white : const Color(0xFF0F172A);
  Color get _sub => Theme.of(context).brightness == Brightness.dark ? const Color(0xFF94A3B8) : const Color(0xFF5A5C69);

  @override
  Widget build(BuildContext context) {
    final compact = widget.compact;
    final colorAccent = widget.tile.color;
    final surfaceColor = _surface.withValues(alpha: 0.55);

    return GestureDetector(
      onTapDown:   (_) => setState(() => _pressed = true),
      onTapUp:     (_) => setState(() => _pressed = false),
      onTapCancel: ()  => setState(() => _pressed = false),
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _pressed ? 0.97 : 1.0,
        duration: const Duration(milliseconds: 100),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: EdgeInsets.all(compact ? 10 : 18),
          decoration: BoxDecoration(
            color: _pressed
                ? colorAccent.withValues(alpha: 0.15)
                : surfaceColor,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: _pressed
                  ? colorAccent.withValues(alpha: 0.8)
                  : colorAccent.withValues(alpha: 0.25),
              width: 1.5,
            ),
            boxShadow: [
              BoxShadow(
                color: colorAccent.withValues(alpha: _pressed ? 0.25 : 0.05),
                blurRadius: _pressed ? 16 : 8,
                spreadRadius: _pressed ? 2 : 0,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            children: [
              // Icon badge
              Container(
                width: compact ? 38 : 52,
                height: compact ? 38 : 52,
                decoration: BoxDecoration(
                  color: colorAccent.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                      color: colorAccent.withValues(alpha: 0.4), width: 1),
                ),
                child: Icon(widget.tile.icon,
                    color: colorAccent, size: compact ? 20 : 26),
              ),
              SizedBox(width: compact ? 12 : 16),
              // Text
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      widget.tile.title,
                      style: TextStyle(
                        color: _text,
                        fontSize: compact ? 13 : 15,
                        fontWeight: FontWeight.w600,
                        height: 1.2,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      widget.tile.subtitle,
                      style: TextStyle(
                          color: _sub, fontSize: compact ? 11 : 12, height: 1.3),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              // Chevron
              Icon(Icons.chevron_right_rounded,
                  color: colorAccent.withValues(alpha: 0.6), size: compact ? 18 : 22),
            ],
          ),
        ),
      ),
    );
  }
}
