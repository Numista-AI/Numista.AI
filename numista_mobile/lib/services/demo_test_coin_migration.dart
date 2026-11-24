import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'auth_service.dart';
import 'guest_seed_service.dart';

class DemoMigrationResult {
  final int migratedCount;
  final bool promptNeeded;
  final String? error;

  const DemoMigrationResult({
    required this.migratedCount,
    required this.promptNeeded,
    this.error,
  });
}

/// Carries Demo "Test Your Own Coin" entries into a signed-in user's real
/// Firestore vault after signup or login, with strict sanitization and
/// empty-vs-existing vault safeguards.
class DemoTestCoinMigration {
  static const int freeTierCoinLimit = 10;

  static final ValueNotifier<List<Map<String, dynamic>>> pendingConfirmationCoins =
      ValueNotifier<List<Map<String, dynamic>>>(const []);

  /// Emits count > 0 when an empty vault receives auto-migrated demo test coins
  /// so [BaseLayout] can render the confirmation snackbar.
  static final ValueNotifier<int> lastAutoMigratedCount = ValueNotifier<int>(0);

  static bool _inFlight = false;
  static String? _handledForPath;

  static const Set<String> _strippedKeys = {
    '_demo_user_test',
    '_demo',
    'demo_source',
    'id',
    'is_demo',
    'is_demo_cleared',
    'locked_pending_upgrade',
  };

  static void clearAutoMigratedNotice() {
    lastAutoMigratedCount.value = 0;
  }

  /// Strips internal demo/protected fields and stamps `is_demo: false` and
  /// `is_demo_cleared: false` so every carry-over coin complies with `firestore.rules`.
  static Map<String, dynamic> sanitizeCoinForFirestore(
    Map<String, dynamic> raw, {
    Object? createdAtOverride,
  }) {
    final clean = <String, dynamic>{};
    for (final entry in raw.entries) {
      if (_strippedKeys.contains(entry.key)) continue;
      clean[entry.key] = entry.value;
    }
    clean['is_demo'] = false;
    clean['is_demo_cleared'] = false;
    clean['source'] = 'demo_carryover';
    clean['created_at'] = createdAtOverride ?? FieldValue.serverTimestamp();
    return clean;
  }

  static Future<int> _defaultExistingCount(String coinsPath) async {
    final snap = await FirebaseFirestore.instance.collection(coinsPath).limit(1).get();
    return snap.docs.length;
  }

  static Future<int> _defaultTotalCount(String coinsPath) async {
    final snap = await FirebaseFirestore.instance.collection(coinsPath).limit(freeTierCoinLimit + 1).get();
    return snap.docs.length;
  }

  static Future<bool> _defaultIsFreeTier() async {
    try {
      if (AuthService.isBetaTester) return false;
      final docPath = AuthService.userDocPath;
      if (docPath.contains('unknown')) return true;
      final snap = await FirebaseFirestore.instance.doc(docPath).get();
      final data = snap.data() ?? {};
      if (data['beta_tester'] == true || data['is_lifetime_family_estate'] == true) {
        return false;
      }
      final tier = (data['stripe_tier'] ?? data['tier'] ?? 'free').toString().toLowerCase();
      return tier.isEmpty || tier == 'free';
    } catch (_) {
      return true;
    }
  }

  static Future<void> _defaultBatchWrite(
    String coinsPath,
    List<Map<String, dynamic>> sanitizedCoins,
  ) async {
    final col = FirebaseFirestore.instance.collection(coinsPath);
    final batch = FirebaseFirestore.instance.batch();
    for (final coin in sanitizedCoins) {
      batch.set(col.doc(), coin);
    }
    await batch.commit();
  }

  /// Runs once per authenticated real-user session when pending Demo test
  /// coins exist (hydrating from [SharedPreferences] first in case the user reloaded
  /// before logging in). Returns migrated count or raises confirmation banner if
  /// the user already has an established vault (`existingCount > 0`).
  static Future<DemoMigrationResult> handlePostAuth({
    required bool isAnonymous,
    required String coinsPath,
    Future<int> Function()? existingCountLoader,
    Future<void> Function(List<Map<String, dynamic>> sanitized)? batchWriter,
    bool force = false,
  }) async {
    if (isAnonymous || coinsPath.trim().isEmpty || coinsPath.contains('unknown')) {
      return const DemoMigrationResult(migratedCount: 0, promptNeeded: false);
    }
    if (!force && (_inFlight || _handledForPath == coinsPath)) {
      return const DemoMigrationResult(migratedCount: 0, promptNeeded: false);
    }

    _inFlight = true;
    try {
      await GuestSeedService.hydratePendingTestCoins();
      final pending = GuestSeedService.pendingTestCoinsForSignup;
      if (pending.isEmpty) {
        _handledForPath = coinsPath;
        return const DemoMigrationResult(migratedCount: 0, promptNeeded: false);
      }

      final existingCount = existingCountLoader != null
          ? await existingCountLoader()
          : await _defaultExistingCount(coinsPath);

      if (existingCount > 0) {
        pendingConfirmationCoins.value =
            List<Map<String, dynamic>>.unmodifiable(pending);
        _handledForPath = coinsPath;
        return const DemoMigrationResult(migratedCount: 0, promptNeeded: true);
      }

      final toWrite = pending
          .take(GuestSeedService.maxDemoTestCoins)
          .map((c) => sanitizeCoinForFirestore(c))
          .toList();

      if (batchWriter != null) {
        await batchWriter(toWrite);
      } else {
        await _defaultBatchWrite(coinsPath, toWrite);
      }

      // Only clear demo_test_coins_v1 AFTER verified commit returns without error.
      await GuestSeedService.clearDemoTestCoins();
      pendingConfirmationCoins.value = const [];
      lastAutoMigratedCount.value = toWrite.length;
      _handledForPath = coinsPath;
      return DemoMigrationResult(migratedCount: toWrite.length, promptNeeded: false);
    } catch (e) {
      // Fail closed cleanly without wiping local pending coins so user never loses work.
      debugPrint('[DemoTestCoinMigration] Failed: $e');
      return DemoMigrationResult(migratedCount: 0, promptNeeded: false, error: '$e');
    } finally {
      _inFlight = false;
    }
  }

  /// User-confirmed carry-over into an existing non-empty vault, respecting the
  /// Free tier 10-item limit.
  static Future<DemoMigrationResult> confirmSavePending({
    bool? isAnonymousOverride,
    String? coinsPathOverride,
    Future<int> Function()? totalCountLoader,
    Future<bool> Function()? isFreeTierLoader,
    Future<void> Function(List<Map<String, dynamic>> sanitized)? batchWriter,
  }) async {
    final isAnon = isAnonymousOverride ?? AuthService.isAnonymousUser;
    final path = coinsPathOverride ?? AuthService.coinsPath;
    if (isAnon || path.trim().isEmpty || path.contains('unknown')) {
      return const DemoMigrationResult(migratedCount: 0, promptNeeded: false);
    }
    await GuestSeedService.hydratePendingTestCoins();
    final pending = GuestSeedService.pendingTestCoinsForSignup;
    if (pending.isEmpty) {
      pendingConfirmationCoins.value = const [];
      return const DemoMigrationResult(migratedCount: 0, promptNeeded: false);
    }
    try {
      final isFree = isFreeTierLoader != null
          ? await isFreeTierLoader()
          : await _defaultIsFreeTier();
      var takeCount = pending.length.clamp(0, GuestSeedService.maxDemoTestCoins);
      if (isFree) {
        final currentCount = totalCountLoader != null
            ? await totalCountLoader()
            : await _defaultTotalCount(path);
        final remainingSlots = freeTierCoinLimit - currentCount;
        if (remainingSlots <= 0) {
          return const DemoMigrationResult(
            migratedCount: 0,
            promptNeeded: true,
            error: 'Free vault limit (10 items) reached. Upgrade or remove a coin to save your test coins.',
          );
        }
        if (takeCount > remainingSlots) {
          takeCount = remainingSlots;
        }
      }

      final toWrite = pending
          .take(takeCount)
          .map((c) => sanitizeCoinForFirestore(c))
          .toList();
      if (batchWriter != null) {
        await batchWriter(toWrite);
      } else {
        await _defaultBatchWrite(path, toWrite);
      }
      await GuestSeedService.clearDemoTestCoins();
      pendingConfirmationCoins.value = const [];
      return DemoMigrationResult(migratedCount: toWrite.length, promptNeeded: false);
    } catch (e) {
      debugPrint('[DemoTestCoinMigration] confirmSavePending failed: $e');
      return DemoMigrationResult(migratedCount: 0, promptNeeded: true, error: '$e');
    }
  }

  static Future<void> discardPending() async {
    pendingConfirmationCoins.value = const [];
    await GuestSeedService.clearDemoTestCoins();
  }

  @visibleForTesting
  static void resetForTest() {
    _inFlight = false;
    _handledForPath = null;
    pendingConfirmationCoins.value = const [];
    lastAutoMigratedCount.value = 0;
  }
}
