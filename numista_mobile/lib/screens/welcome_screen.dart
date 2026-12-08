import 'package:flutter/material.dart';
import '../widgets/morgan_greeter.dart';

/// WelcomeScreen is the entry point called from main.dart.
/// It now delegates entirely to MorganGreeter for a rich, guided experience.
///
/// The [onDone] callback accepts an optional route string:
///   - non-null  → navigate to that BaseLayout route after dismissal
///   - null      → just enter the app on the Home Dashboard
class WelcomeScreen extends StatefulWidget {
  /// Called when Morgan routes the user somewhere (or they dismiss).
  /// The parent (main.dart / AuthGate) calls setState(_welcomeDone = true).
  final VoidCallback onDone;

  /// Optionally carry the chosen route up to BaseLayout.
  /// Set by the MorganGreeter tile tap, consumed in BaseLayout.initState.
  static String? pendingRoute;
  static String? pendingTabName;
  static String? pendingInventoryContainerId;
  static bool pendingShowChooser = false;
  /// R5-08: Captures Stripe Checkout return status ('success' | 'cancel') from
  /// initial URL before BaseLayout syncs browser history to ?route=Settings.
  static String? pendingStripeStatus;

  @visibleForTesting
  final bool? initialShowSubMenu;

  const WelcomeScreen({
    super.key,
    required this.onDone,
    this.initialShowSubMenu,
  });

  /// Returns true when Morgan should greet the user on this startup.
  ///
  /// First visit (no explicit preference and not yet seen): true.
  /// A previous dismiss writes `show_on_startup` false and stays hidden.
  /// Settings → "Greet me when I log in" (`setShowOnStartup(true)`) wins
  /// even after the user has been seen. This replaces the 13 Oct 2026
  /// "every login" default.
  static Future<bool> shouldShow() async {
    if (pendingShowChooser) return true;
    if (pendingRoute != null) return false;
    return MorganGreeter.shouldShow();
  }

  static Future<void> markSeen() => MorganGreeter.markSeen();

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  late final bool _showSubMenu;

  @override
  void initState() {
    super.initState();
    _showSubMenu = widget.initialShowSubMenu ?? WelcomeScreen.pendingShowChooser;
    WelcomeScreen.pendingShowChooser = false;
  }

  @override
  Widget build(BuildContext context) {
    // Delegate entirely to MorganGreeter.
    // When the user picks an action tile, we stash the route in pendingRoute
    // so BaseLayout.initState() can deep-link to it, then call onDone() to
    // dismiss this screen and enter the main app.
    return MorganGreeter(
      isFirstVisit: !_showSubMenu,
      initialShowSubMenu: _showSubMenu,
      onAction: (route, tabName) {
        WelcomeScreen.pendingRoute = route;   // consumed by BaseLayout
        WelcomeScreen.pendingTabName = tabName; // consumed by BaseLayout
        widget.onDone();               // triggers AuthGate setState → BaseLayout
      },
    );
  }
}
