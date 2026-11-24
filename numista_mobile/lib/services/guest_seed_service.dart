import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
import 'dart:async';
import '../services/auth_service.dart';

/// Manages the in-memory Browse Demo vault and up to [maxDemoTestCoins]
/// user-added "Test Your Own Coin" entries persisted locally in
/// [SharedPreferences] so they carry seamlessly into a Free account on signup.
///
/// Zero Firebase anonymous sign-in and zero Firestore writes while in Demo mode.
class GuestSeedService {

  // ─── Demo mode flag ───────────────────────────────────────────────────────
  static const int maxDemoTestCoins = 3;
  static const String _prefDemoActiveKey = 'browse_demo_active';
  static const String _prefTestCoinsKey = 'demo_test_coins_v1';

  static bool _browseDemoActive = false;
  static List<Map<String, dynamic>> _bundledDemoCache = [];
  static final List<Map<String, dynamic>> _userTestCoins = [];
  static int _snapshotVersion = 0;
  static int _builtSnapshotVersion = -1;
  static DemoQuerySnapshot? _cachedDemoSnapshot;

  static final StreamController<QuerySnapshot<Map<String, dynamic>>> _demoStreamCtrl =
      StreamController<QuerySnapshot<Map<String, dynamic>>>.broadcast();

  static bool get isBrowseDemoMode => _browseDemoActive;

  static int get demoTestCoinCount => _userTestCoins.length;

  static List<Map<String, dynamic>> get pendingTestCoinsForSignup =>
      List<Map<String, dynamic>>.unmodifiable(_userTestCoins);

  /// Returns the cached DemoQuerySnapshot, placing user test coins first
  /// with stable `demo_user_*` IDs followed by bundled `demo_*` coins.
  static DemoQuerySnapshot get cachedDemoSnapshot {
    final total = _userTestCoins.length + _bundledDemoCache.length;
    if (_cachedDemoSnapshot != null &&
        _builtSnapshotVersion == _snapshotVersion &&
        _cachedDemoSnapshot!.docs.length == total) {
      return _cachedDemoSnapshot!;
    }
    final snapshots = <QueryDocumentSnapshot<Map<String, dynamic>>>[
      for (var i = 0; i < _userTestCoins.length; i++)
        DemoDocumentSnapshot('demo_user_$i', Map<String, dynamic>.from(_userTestCoins[i])),
      for (var i = 0; i < _bundledDemoCache.length; i++)
        DemoDocumentSnapshot('demo_$i', Map<String, dynamic>.from(_bundledDemoCache[i])),
    ];
    _cachedDemoSnapshot = DemoQuerySnapshot(snapshots);
    _builtSnapshotVersion = _snapshotVersion;
    return _cachedDemoSnapshot!;
  }

  static void _bumpAndEmit() {
    _snapshotVersion++;
    _cachedDemoSnapshot = null;
    if (!_demoStreamCtrl.isClosed) {
      _demoStreamCtrl.add(cachedDemoSnapshot);
    }
  }

  static Future<void> _persistUserTestCoins() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_userTestCoins.isEmpty) {
        await prefs.remove(_prefTestCoinsKey);
      } else {
        await prefs.setString(_prefTestCoinsKey, jsonEncode(_userTestCoins));
      }
    } catch (_) {}
  }

  static Future<void> _hydrateUserTestCoins() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefTestCoinsKey);
      if (raw == null || raw.trim().isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      _userTestCoins
        ..clear()
        ..addAll(
          decoded
              .whereType<Map>()
              .take(maxDemoTestCoins)
              .map((e) {
                final copy = Map<String, dynamic>.from(e);
                copy['_demo_user_test'] = true;
                copy['demo_source'] = 'user_test';
                return copy;
              }),
        );
    } catch (_) {}
  }

  /// Hydrates locally persisted user test coins from [SharedPreferences]
  /// if memory is empty (e.g. page reload on login before post-auth carry-over).
  static Future<void> hydratePendingTestCoins() async {
    if (_userTestCoins.isEmpty) {
      await _hydrateUserTestCoins();
    }
  }

  /// Activate Browse Demo: load sample JSON + any locally persisted user test coins.
  static Future<void> activateBrowseDemo() async {
    _browseDemoActive = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefDemoActiveKey, true);
    } catch (_) {}
    await _hydrateUserTestCoins();
    if (_bundledDemoCache.isEmpty) {
      try {
        final jsonStr = await rootBundle.loadString('assets/guest_demo_coins.json');
        _bundledDemoCache = List<Map<String, dynamic>>.from(jsonDecode(jsonStr));
      } catch (_) {}
    }
    _bumpAndEmit();
  }

  /// Leaves Browse Demo mode. By default (`clearTestCoins: false`), pending
  /// user test coins stay intact so signup / OAuth carry-over can migrate them.
  /// Pass `clearTestCoins: true` on explicit "Exit Demo" to discard them.
  static void deactivateBrowseDemo({bool clearTestCoins = false}) {
    _browseDemoActive = false;
    _bundledDemoCache = [];
    if (clearTestCoins) {
      _userTestCoins.clear();
    }
    SharedPreferences.getInstance().then((prefs) async {
      await prefs.setBool(_prefDemoActiveKey, false);
      if (clearTestCoins) {
        await prefs.remove(_prefTestCoinsKey);
      }
    }).catchError((_) {});
    _bumpAndEmit();
  }

  /// Adds one user test coin in memory + SharedPreferences (capped at [maxDemoTestCoins]).
  /// Returns true when added, or false if the cap is reached or required fields fail.
  static Future<bool> addDemoTestCoin(Map<String, dynamic> coin) async {
    if (_userTestCoins.length >= maxDemoTestCoins) {
      return false;
    }
    final yearStr = (coin['Year'] ?? '').toString().trim();
    final denomStr = (coin['Denomination'] ?? '').toString().trim();
    final seriesStr = (coin['Program/Series'] ?? '').toString().trim();
    if (!RegExp(r'^\d{4}$').hasMatch(yearStr) ||
        denomStr.isEmpty ||
        seriesStr.isEmpty) {
      return false;
    }
    final sanitized = Map<String, dynamic>.from(coin);
    sanitized['Year'] = yearStr;
    sanitized['Denomination'] = denomStr;
    sanitized['Program/Series'] = seriesStr;
    sanitized.remove('is_demo');
    sanitized.remove('is_demo_cleared');
    sanitized.remove('locked_pending_upgrade');
    sanitized['_demo_user_test'] = true;
    sanitized['demo_source'] = 'user_test';
    _userTestCoins.add(sanitized);
    await _persistUserTestCoins();
    _bumpAndEmit();
    return true;
  }

  /// Removes a single user-added test coin (`demo_user_*`). Bundled `demo_*`
  /// sample coins are immutable and return false.
  static Future<bool> removeDemoTestCoin(String docId) async {
    final m = RegExp(r'^demo_user_(\d+)$').firstMatch(docId);
    if (m == null) return false;
    final idx = int.tryParse(m.group(1)!);
    if (idx == null || idx < 0 || idx >= _userTestCoins.length) return false;
    _userTestCoins.removeAt(idx);
    await _persistUserTestCoins();
    _bumpAndEmit();
    return true;
  }

  /// Clears all pending user test coins from memory and [SharedPreferences].
  static Future<void> clearDemoTestCoins() async {
    _userTestCoins.clear();
    await _persistUserTestCoins();
    _bumpAndEmit();
  }

  /// FOR TESTS ONLY. Sets _browseDemoActive without requiring rootBundle
  /// (Flutter asset loading). Not for production use.
  @visibleForTesting
  static void setDemoActiveForTest(bool value) {
    _browseDemoActive = value;
    if (!value) _bundledDemoCache = [];
    _bumpAndEmit();
  }

  /// FOR TESTS ONLY. Sets bundled demo cache directly without rootBundle.
  @visibleForTesting
  static void setDemoCoinCacheForTest(List<Map<String, dynamic>> coins) {
    _bundledDemoCache = coins;
    _bumpAndEmit();
  }

  /// FOR TESTS ONLY. Clears persisted and in-memory user test coins.
  @visibleForTesting
  static Future<void> resetTestCoinsForTest() async {
    _userTestCoins.clear();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_prefTestCoinsKey);
    } catch (_) {}
    _bumpAndEmit();
  }

  /// FOR TESTS ONLY. Clears in-memory test coin cache while leaving SharedPreferences intact.
  @visibleForTesting
  static void clearInMemoryTestCoinsOnlyForTest() {
    _userTestCoins.clear();
    _bumpAndEmit();
  }

  /// Returns the combined in-memory demo coin list (user test coins + bundled samples).
  static List<Map<String, dynamic>> get demoCoinCache =>
      List<Map<String, dynamic>>.unmodifiable([..._userTestCoins, ..._bundledDemoCache]);

  // ─── Permission helpers ───────────────────────────────────────────────────

  /// True when the current user is allowed to download data (never in Demo or anonymous).
  static bool get canDownload =>
      !_browseDemoActive && !AuthService.isAnonymousUser;

  /// True when the current user can share their wishlist externally.
  static bool get canShareWishlist =>
      !_browseDemoActive && !AuthService.isAnonymousUser;

  // ─── Demo spreadsheet ─────────────────────────────────────────────────────

  /// Loads the bundled demo CSV bytes for use in the wizard upload step.
  static Future<Uint8List> loadDemoSpreadsheetBytes() async {
    final byteData = await rootBundle.load('assets/demo_spreadsheet.csv');
    return byteData.buffer.asUint8List();
  }

  /// Returns a reactive broadcast replay stream that immediately emits
  /// [cachedDemoSnapshot] upon subscription and pushes live updates whenever
  /// user test coins or bundled demo coins change.
  static Stream<QuerySnapshot<Map<String, dynamic>>> getDemoCoinsStream() {
    return Stream.multi((controller) {
      controller.add(cachedDemoSnapshot);
      final sub = _demoStreamCtrl.stream.listen(
        (snap) {
          if (!controller.isClosed) {
            controller.add(snap);
          }
        },
        onError: (Object err, StackTrace st) {
          if (!controller.isClosed) {
            controller.addError(err, st);
          }
        },
      );
      controller.onCancel = sub.cancel;
    }, isBroadcast: true);
  }

  /// Returns a future that resolves to a `DemoQuerySnapshot` containing the
  /// in-memory cached demo coins + user test coins.
  static Future<QuerySnapshot<Map<String, dynamic>>> getDemoCoinsFuture() async {
    return Future.value(cachedDemoSnapshot);
  }
}

// ignore: subtype_of_sealed_class
class DemoDocumentSnapshot implements QueryDocumentSnapshot<Map<String, dynamic>> {
  @override
  final String id;
  final Map<String, dynamic> _data;

  DemoDocumentSnapshot(this.id, this._data);

  @override
  Map<String, dynamic> data([SnapshotOptions? options]) => _data;

  @override
  dynamic operator [](Object field) => _data[field];

  @override
  dynamic get(Object field) => _data[field];

  @override
  bool get exists => true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class DemoQuerySnapshot implements QuerySnapshot<Map<String, dynamic>> {
  @override
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> docs;

  DemoQuerySnapshot(this.docs);

  bool get isEmpty => docs.isEmpty;

  @override
  int get size => docs.length;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
