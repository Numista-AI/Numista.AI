import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';
import '../constants.dart';
import '../models/custom_report_models.dart';
import 'auth_service.dart';
import 'custom_report_entitlement.dart';
import 'guest_seed_service.dart';
import 'http_auth_client.dart';

/// Data, persistence, and manual refresh service for Plan A Custom Reports v1.1.
///
/// Strict Invariants:
/// - In Demo mode (`GuestSeedService.isBrowseDemoMode == true`): ZERO Firestore
///   reads/writes and ZERO backend HTTP calls. Reads strictly from in-memory
///   `GuestSeedService.cachedDemoSnapshot` and bundled Demo spot prices.
/// - Manual CPG Refresh ONLY: `refreshStaleCpgPrices` is invoked exclusively by
///   an explicit user click on the manual refresh banner — NEVER automatically.
/// - Zero Sensitive Logging: NEVER logs Greysheet values, API keys, or quota
///   internals.
class CustomReportService {
  CustomReportService._();

  static const int maxManualRefreshPerClick = 25;

  /// Fetches live metal spot prices + timestamp from `GET /api/v1/spot_prices/meta`.
  /// In Demo mode: makes ZERO HTTP calls and returns bundled demo spot prices.
  static Future<SpotPricesMeta> fetchSpotPricesWithMeta({
    http.Client? client,
  }) async {
    if (GuestSeedService.isBrowseDemoMode) {
      return SpotPricesMeta.demoDefault;
    }

    final uri = Uri.parse('$kApiBaseUrl/api/v1/spot_prices/meta');
    try {
      final resp = await HttpAuthClient.get(uri, client: client);
      if (resp.statusCode == 200) {
        final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
        final rawPrices = decoded['prices'] as Map<String, dynamic>? ?? {};
        final prices = <String, double>{
          'Gold': (rawPrices['Gold'] as num?)?.toDouble() ?? 3100.0,
          'Silver': (rawPrices['Silver'] as num?)?.toDouble() ?? 35.0,
          'Platinum': (rawPrices['Platinum'] as num?)?.toDouble() ?? 1000.0,
          'Palladium': (rawPrices['Palladium'] as num?)?.toDouble() ?? 1000.0,
        };
        DateTime? asOf;
        final iso = decoded['as_of_iso']?.toString();
        if (iso != null && iso.isNotEmpty) {
          asOf = DateTime.tryParse(iso)?.toUtc();
        }
        if (asOf == null && decoded['updated_at'] is num) {
          final ms = ((decoded['updated_at'] as num).toDouble() * 1000).round();
          asOf = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
        }
        return SpotPricesMeta(
          prices: prices,
          asOfUtc: asOf ?? DateTime.now().toUtc(),
          isDemoSample: false,
        );
      }
    } catch (_) {
      // Safe fallback — never log sensitive payloads
      debugPrint('[CustomReportService] Spot price metadata fetch fell back to defaults.');
    }

    return SpotPricesMeta(
      prices: SpotPricesMeta.demoDefault.prices,
      asOfUtc: DateTime.now().toUtc(),
      isDemoSample: false,
    );
  }

  /// Manual-only CPG refresh for stale coins (>24h old).
  /// Calls existing `POST /api/greysheet/refresh` within GreysheetQuotaService caps.
  /// Returns count of coins refreshed. Never logs Greysheet values, keys, or quota.
  static Future<int> refreshStaleCpgPrices({
    required String userId,
    required List<String> coinIds,
    http.Client? client,
  }) async {
    if (GuestSeedService.isBrowseDemoMode) {
      throw StateError(CustomReportEntitlement.demoBlockedCta);
    }
    if (userId.trim().isEmpty || coinIds.isEmpty) return 0;

    final uri = Uri.parse('$kApiBaseUrl/api/greysheet/refresh');
    int refreshed = 0;
    final capped = coinIds.take(maxManualRefreshPerClick);
    for (final coinId in capped) {
      if (coinId.trim().isEmpty) continue;
      try {
        final resp = await HttpAuthClient.post(
          uri,
          client: client,
          body: jsonEncode({
            'user_id': userId,
            'coin_id': coinId,
          }),
        );
        if (resp.statusCode == 200) {
          refreshed++;
        } else if (resp.statusCode == 429) {
          // Stop cleanly on quota cap without logging quota internals
          break;
        }
      } catch (_) {
        // Continue to next item without logging pricing details
      }
    }
    return refreshed;
  }

  /// Resolves the current user's Custom Reports entitlement using bigger-wins
  /// helpers (`founding_beta`, `family_estate`, Estate-access helper), never
  /// `stripe_tier` alone. Makes zero Firestore reads in Demo mode.
  static Future<CustomReportEntitlement> loadEntitlement({
    FirebaseFirestore? firestore,
  }) async {
    if (GuestSeedService.isBrowseDemoMode) {
      return CustomReportEntitlement.resolve(isDemoMode: true);
    }

    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return CustomReportEntitlement.resolve(isDemoMode: true);
    }

    Map<String, dynamic> docData = {};
    try {
      final fs = firestore ?? FirebaseFirestore.instance;
      final snap = await fs.doc(AuthService.userDocPath).get();
      if (snap.exists && snap.data() != null) {
        docData = Map<String, dynamic>.from(snap.data()!);
      }
    } catch (_) {
      // Fail-open only for auth-date beta check below; never fabricate stripe_tier
    }

    return CustomReportEntitlement.resolve(
      isDemoMode: false,
      userDocData: docData,
      userEmail: user.email ?? '',
      authCreationUtc: user.metadata.creationTime?.toUtc(),
      isAnonymous: user.isAnonymous,
    );
  }

  /// Loads all reportable items (Coins, Banknotes/Currency, World Items, Wishlist).
  /// In Demo mode: reads strictly from in-memory `GuestSeedService.cachedDemoSnapshot`
  /// with ZERO Firestore reads/writes and ZERO HTTP calls.
  static Future<List<ReportSourceItem>> loadReportItems({
    FirebaseFirestore? firestore,
  }) async {
    if (GuestSeedService.isBrowseDemoMode) {
      final docs = GuestSeedService.cachedDemoSnapshot.docs;
      return docs.map((d) {
        final raw = Map<String, dynamic>.from(d.data());
        final isSet = raw['is_set'] == true ||
            raw['item_type'] == 'set' ||
            raw['Denomination'] == 'Set';
        final isCurrency = raw['Is Currency'] == true ||
            raw['Category'] == 'Currency' ||
            (raw['Denomination']?.toString().contains('Note') ?? false);
        return ReportSourceItem(
          docId: d.id,
          category: isCurrency ? 'currency' : (isSet ? 'set' : 'coin'),
          isWishlist: false,
          rawData: raw,
        );
      }).toList();
    }

    final fs = firestore ?? FirebaseFirestore.instance;
    final userDoc = fs.doc(AuthService.userDocPath);
    if (AuthService.userDocPath.contains('unknown')) return const [];

    Future<List<QueryDocumentSnapshot<Map<String, dynamic>>>> safeGet(
      String sub,
    ) async {
      try {
        final snap = await userDoc.collection(sub).get();
        return snap.docs;
      } catch (_) {
        return const [];
      }
    }

    final results = await Future.wait([
      safeGet('coins'),
      safeGet('currency'),
      safeGet('world_items'),
      safeGet('wishlist'),
    ]);

    final items = <ReportSourceItem>[];

    // Coins & Sets
    for (final doc in results[0]) {
      final data = doc.data();
      final isSet = data['is_set'] == true ||
          data['item_type'] == 'set' ||
          data['Denomination'] == 'Set';
      items.add(ReportSourceItem(
        docId: doc.id,
        category: isSet ? 'set' : 'coin',
        isWishlist: false,
        rawData: data,
      ));
    }

    // Banknotes / Currency
    for (final doc in results[1]) {
      items.add(ReportSourceItem(
        docId: doc.id,
        category: 'currency',
        isWishlist: false,
        rawData: doc.data(),
      ));
    }

    // World Items / Medals
    for (final doc in results[2]) {
      items.add(ReportSourceItem(
        docId: doc.id,
        category: 'world',
        isWishlist: false,
        rawData: doc.data(),
      ));
    }

    // Wishlist (individual coin entries)
    for (final doc in results[3]) {
      final data = doc.data();
      final coinData = data['coin'];
      if (coinData is Map<String, dynamic>) {
        items.add(ReportSourceItem(
          docId: doc.id,
          category: 'coin',
          isWishlist: true,
          rawData: coinData,
        ));
      }
    }

    return items;
  }

  /// Lists saved reports from `users/{userIdentifier}/custom_reports` ordered
  /// by `updated_at` descending. Zero Firestore reads in Demo mode.
  static Future<List<CustomReportDefinition>> loadSavedReports({
    FirebaseFirestore? firestore,
  }) async {
    if (GuestSeedService.isBrowseDemoMode) return const [];
    if (AuthService.userDocPath.contains('unknown')) return const [];

    try {
      final fs = firestore ?? FirebaseFirestore.instance;
      final snap = await fs
          .doc(AuthService.userDocPath)
          .collection('custom_reports')
          .orderBy('updated_at', descending: true)
          .get();
      return snap.docs
          .map((d) => CustomReportDefinition.fromMap(d.data(), d.id))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// Creates or updates a saved report in `users/{userIdentifier}/custom_reports/{id}`.
  /// Strictly blocked in Demo mode (zero Firestore writes).
  static Future<CustomReportDefinition> saveReport(
    CustomReportDefinition def, {
    FirebaseFirestore? firestore,
  }) async {
    if (GuestSeedService.isBrowseDemoMode) {
      throw StateError(CustomReportEntitlement.demoBlockedCta);
    }
    final trimmedName = def.name.trim();
    if (trimmedName.isEmpty || trimmedName.length > 100) {
      throw ArgumentError('Report name must be between 1 and 100 characters.');
    }
    if (def.columns.isEmpty) {
      throw ArgumentError('Select at least one column.');
    }

    final isNew = def.isStarter || def.id.isEmpty || def.id.startsWith('starter_');
    final reportId = isNew ? 'rpt_${const Uuid().v4()}' : def.id;
    final saved = def.copyWith(
      id: reportId,
      name: trimmedName,
      isStarter: false,
      updatedAt: DateTime.now().toUtc(),
    );

    final fs = firestore ?? FirebaseFirestore.instance;
    await fs
        .doc(AuthService.userDocPath)
        .collection('custom_reports')
        .doc(reportId)
        .set(saved.toFirestore(isNew: isNew), SetOptions(merge: !isNew));

    return saved;
  }

  /// Deletes a saved report. Strictly blocked in Demo mode.
  static Future<void> deleteReport(
    String reportId, {
    FirebaseFirestore? firestore,
  }) async {
    if (GuestSeedService.isBrowseDemoMode) {
      throw StateError(CustomReportEntitlement.demoBlockedCta);
    }
    final fs = firestore ?? FirebaseFirestore.instance;
    await fs
        .doc(AuthService.userDocPath)
        .collection('custom_reports')
        .doc(reportId)
        .delete();
  }
}
