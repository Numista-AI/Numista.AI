import 'package:flutter/foundation.dart';
import 'web_history_helper_stub.dart'
    if (dart.library.js_interop) 'web_history_helper_web.dart' as impl;

/// Deterministic in-app route history and browser history helpers (R2 D1).
class AppHistoryHelper {
  AppHistoryHelper._();

  @visibleForTesting
  static void Function(String url, bool replace)? testHistoryRecorder;

  /// Builds the initial `_routeHistory` stack when deep-linking into [BaseLayout].
  static List<String> buildInitialRouteHistory(
    String activeRoute, {
    bool fromChooser = false,
  }) {
    if (activeRoute.isEmpty || activeRoute == 'Home Dashboard') {
      return <String>['Home Dashboard'];
    }
    if (activeRoute == 'Add to Collection') {
      return <String>['Home Dashboard', 'Add to Collection'];
    }
    if (fromChooser) {
      return <String>['Home Dashboard', 'Add to Collection', activeRoute];
    }
    return <String>['Home Dashboard', activeRoute];
  }

  /// Strict guard: the "You're on the Home screen..." toast may ONLY show on
  /// `Home Dashboard` at root depth, never on `Add New Coins` or the chooser.
  static bool shouldShowHomeExitToast({
    required String activeRoute,
    required int historyLength,
    bool inChooser = false,
  }) {
    return activeRoute == 'Home Dashboard' && historyLength <= 1 && !inChooser;
  }

  /// Maps an internal route or chooser state to a deterministic browser URL.
  static String historyUrlForRoute(
    String route, {
    bool inChooser = false,
  }) {
    if (inChooser || route == 'Add to Collection') {
      return '/?view=add_chooser';
    }
    if (route.isEmpty || route == 'Home Dashboard') {
      return '/';
    }
    return '/?route=${Uri.encodeComponent(route)}';
  }

  /// Synchronizes browser `window.history` with the active in-app route/chooser.
  static void syncWebRouteHistory(
    String route, {
    bool inChooser = false,
    bool replace = false,
  }) {
    final url = historyUrlForRoute(route, inChooser: inChooser);
    testHistoryRecorder?.call(url, replace);
    if (replace) {
      impl.replaceWebHistoryState(url);
    } else {
      impl.pushWebHistoryState(url);
    }
  }

  /// Pushes a raw path/query URL (e.g. '/pricing') onto browser history.
  static void pushRawUrl(String url) {
    testHistoryRecorder?.call(url, false);
    impl.pushWebHistoryState(url);
  }

  /// Replaces the current browser history entry with a raw path/query URL.
  static void replaceRawUrl(String url) {
    testHistoryRecorder?.call(url, true);
    impl.replaceWebHistoryState(url);
  }

  /// Registers a browser `popstate` listener and returns a disposer callback.
  static VoidCallback addPopStateListener(VoidCallback onPopState) {
    return impl.addWebPopStateListener(onPopState);
  }
}
