import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'auth_service.dart';
import 'guest_seed_service.dart';
import 'set_expansion_helper.dart';
import '../utils/sold_item.dart';

class OwnedItemPrice {
  final double amount;
  final bool usedAiEstimate;
  final bool excluded;
  final double costBasis;

  const OwnedItemPrice({
    required this.amount,
    required this.usedAiEstimate,
    required this.excluded,
    required this.costBasis,
  });
}

class TabPortfolioTotals {
  final String label;
  final int itemCount;
  final double retailValue;
  final double aiEstimateValue;

  const TabPortfolioTotals({
    required this.label,
    required this.itemCount,
    required this.retailValue,
    required this.aiEstimateValue,
  });

  double get portfolioValue => retailValue + aiEstimateValue;
}

class CollectionPortfolioTotals {
  final int itemCount;
  final double retailValue;
  final double aiEstimateValue;
  final int unlabeledZeroCount;
  final double costBasis;
  final TabPortfolioTotals coins;
  final TabPortfolioTotals currency;
  final TabPortfolioTotals other;

  const CollectionPortfolioTotals({
    required this.itemCount,
    required this.retailValue,
    required this.aiEstimateValue,
    required this.unlabeledZeroCount,
    required this.costBasis,
    required this.coins,
    required this.currency,
    required this.other,
  });

  /// Coins + banknotes + other items. This is the Home / All / Morgan number.
  double get portfolioValue => retailValue + aiEstimateValue;
}

class CollectionStatsService {
  /// Legacy non-coin types that can still sit in the coins collection.
  static const Set<String> nonCoinItemTypes = {
    'paper_currency',
    'medal',
    'token',
    'bar',
    'exonumia',
    'other',
  };

  static const Set<String> legacyOtherItemTypes = {
    'medal',
    'token',
    'bar',
    'exonumia',
    'other',
  };

  /// Non-destructive read fallback: classifies whether a doc in users/{uid}/coins
  /// belongs to coin counts/melt math vs legacy misfiled currency/world_items (AI-3 / AI-4).
  static bool isOwnedCoinOrSetDoc(Map<String, dynamic> d) {
    if (isInactiveCollectionItem(d)) return false;
    final itemType = (d['item_type'] ?? d['Item Type'] ?? '').toString().toLowerCase().trim();
    if (d['is_supply'] == true || itemType == 'supply') return false;
    if (nonCoinItemTypes.contains(itemType)) return false;
    return true;
  }

  /// Single deterministic counting contract shared by CollectionStatsService,
  /// MyCollectionScreen, and HomeDashboard (AI-3 / AI-4).
  /// - Includes Pending-valuation items and unexpanded sets as 1 lot in [ownedCoinLots].
  /// - Excludes currency & world_items (and legacy fallback docs) from coin counts.
  static ({
    int ownedCoinLots,
    int expandedCoins,
    int currencyCount,
    int otherItemsCount,
    int supplyCount,
    int totalOwnedItems,
  }) computeUnifiedCounts({
    required List<Map<String, dynamic>> coinsDocs,
    required List<Map<String, dynamic>> currencyDocs,
    required int worldDocsCount,
  }) {
    int ownedCoinLots = 0;
    int fallbackCurrency = 0;
    int fallbackWorld = 0;
    int supplyCount = 0;
    final coinOnlyDocs = <Map<String, dynamic>>[];
    final coinOnlyIds = <String>[];

    for (int i = 0; i < coinsDocs.length; i++) {
      final d = coinsDocs[i];
      if (isInactiveCollectionItem(d)) continue;
      final itemType = (d['item_type'] ?? d['Item Type'] ?? '').toString().toLowerCase().trim();
      if (d['is_supply'] == true || itemType == 'supply') {
        supplyCount++;
        continue;
      }
      if (itemType == 'paper_currency') {
        fallbackCurrency++;
        continue;
      }
      if (nonCoinItemTypes.contains(itemType)) {
        fallbackWorld++;
        continue;
      }
      ownedCoinLots++;
      coinOnlyDocs.add(d);
      coinOnlyIds.add((d['id'] ?? 'c_$i').toString());
    }

    final expansion = expandCollection(coinOnlyDocs, coinOnlyIds);
    final activeCurrencyCount =
        currencyDocs.where((d) => !isInactiveCollectionItem(d)).length;
    final currencyCount = activeCurrencyCount + fallbackCurrency;
    final otherItemsCount = worldDocsCount + fallbackWorld + supplyCount;
    final totalOwnedItems = ownedCoinLots + currencyCount + otherItemsCount;

    return (
      ownedCoinLots: ownedCoinLots,
      expandedCoins: expansion.totalCoins,
      currencyCount: currencyCount,
      otherItemsCount: otherItemsCount,
      supplyCount: supplyCount,
      totalOwnedItems: totalOwnedItems,
    );
  }

  /// Canonical active item count across coins, currency, and world_items.
  /// Excludes sold, voided, and undone items via [isInactiveCollectionItem].
  static int countActiveCollectionItems({
    required List<Map<String, dynamic>> coinsDocs,
    List<Map<String, dynamic>> currencyDocs = const [],
    List<Map<String, dynamic>> worldDocs = const [],
  }) {
    final activeWorldCount =
        worldDocs.where((d) => !isInactiveCollectionItem(d)).length;
    return computeUnifiedCounts(
      coinsDocs: coinsDocs,
      currencyDocs: currencyDocs,
      worldDocsCount: activeWorldCount,
    ).totalOwnedItems;
  }

  static double _parseNumber(dynamic val) {
    if (val == null) return 0.0;
    if (val is num) return val.toDouble();
    final s = val.toString().replaceAll(RegExp(r'[^\d.]'), '');
    return double.tryParse(s) ?? 0.0;
  }

  static double _parseAiValue(String raw) {
    if (raw.isEmpty || raw == 'Pending' || raw == 'null') return 0.0;
    final norm = raw
        .replaceAll(',', '')
        .replaceAll('\u2013', '-')
        .replaceAll('\u2014', '-')
        .replaceAll('\u2012', '-');
    final rangeMatch = RegExp(r'(\d+\.?\d*)\s*-\s*[^0-9]*(\d+\.?\d*)').firstMatch(norm);
    if (rangeMatch != null) {
      final a = double.tryParse(rangeMatch.group(1)!) ?? 0.0;
      return a > 100000 ? 0.0 : a;
    }
    final v = double.tryParse(norm.replaceAll(RegExp(r'[^\d.]'), '')) ?? 0.0;
    return v > 100000 ? 0.0 : v;
  }

  /// One-shot aggregation rebuild of collection_stats.
  /// Reads ALL docs (no 500 limit — Dimes Bug v2.2).
  /// Uses expansion-aware counting via set_expansion_helper.
  /// Writes exclusively to canonical 4-segment path: users/{uid}/metadata/collection_stats.
  static Future<Map<String, dynamic>> rebuildAndUpsertStats() async {
    final user = FirebaseAuth.instance.currentUser;
    final isRealUser = user != null && !user.isAnonymous;
    if (!isRealUser || GuestSeedService.isBrowseDemoMode || AuthService.coinsPath.contains('unknown')) {
      return {'coin_count': 0, 'supply_count': 0, 'est_value': 0.0};
    }

    final db = FirebaseFirestore.instance;
    final allSnap = await db.collection(AuthService.coinsPath).get();  // no .limit(500)
    // R3 / Wave 4 Fix 3b: Sold and voided/undone items keep their doc but are not part of the owned collection.
    final liveDocs = allSnap.docs.where((d) => !isInactiveCollectionItem(d.data())).toList();

    // Build expansion-aware counts
    final docs = liveDocs.map((d) => d.data()).toList();
    final docIds = liveDocs.map((d) => d.id).toList();
    final expansion = expandCollection(docs, docIds);

    int coinCount = 0;
    int supplyCount = 0;
    double faceValue = 0.0;
    double meltValue = 0.0;
    double acquisitionCost = 0.0;
    double cpgTotal = 0.0;

    // Iterate original docs for value aggregation (lot_value per lot)
    // Iterate expanded items for counting (excluding supplies & legacy non-coin fallback docs)
    for (final item in expansion.allItems) {
      final itemType = (item['item_type'] ?? item['Item Type'] ?? '').toString().toLowerCase().trim();
      final isSupply = item['is_supply'] == true || itemType == 'supply';
      if (isSupply) {
        supplyCount++;
        continue;
      }
      if (nonCoinItemTypes.contains(itemType)) {
        continue;
      }
      if (isPhysicalCoin(item)) {
        coinCount++;
      }
    }

    // Value aggregation: iterate original docs for lot_value
    for (final doc in liveDocs) {
      final d = doc.data();
      if (!isOwnedCoinOrSetDoc(d)) continue;

      faceValue += _parseNumber(d['Face Value'] ?? d['face_value'] ?? d['Denomination']);
      meltValue += _parseNumber(d['Melt Value'] ?? d['melt_value']);
      acquisitionCost += _parseNumber(d['Cost'] ?? d['purchase_price']);

      final cpg = _parseNumber(d['cpgRetail']);
      final aiVal = _parseAiValue((d['AI Estimated Value'] ?? d['ai_value'] ?? '').toString());
      final baseVal = cpg > 0 ? cpg : aiVal;

      cpgTotal += baseVal;
    }

    final stats = {
      'item_count': expansion.totalCoins,
      'coin_count': coinCount,
      'supply_count': supplyCount,
      'total_lots': expansion.totalLots,
      'set_count': expansion.setCount,
      'face_value': double.parse(faceValue.toStringAsFixed(2)),
      'melt_value': double.parse(meltValue.toStringAsFixed(2)),
      'acquisition_cost': double.parse(acquisitionCost.toStringAsFixed(2)),
      'cpg_total': double.parse(cpgTotal.toStringAsFixed(2)),
      'est_value': double.parse(cpgTotal.toStringAsFixed(2)),
      'last_updated': DateTime.now().toUtc().toIso8601String(),
    };

    try {
      await db.doc(AuthService.statsDocPath).set(stats, SetOptions(merge: true));
    } catch (_) {}

    return stats;
  }

  static String itemTypeOf(Map<String, dynamic> data) =>
      (data['item_type'] ?? data['Item Type'] ?? '').toString().toLowerCase().trim();

  static bool isTransferredItem(Map<String, dynamic> data) =>
      (data['transferStatus'] ?? '').toString() == 'transferred';

  /// Sold, voided/undone, supply, and transferred items are left out of owned counts and value.
  static bool isExcludedFromOwnedTotals(Map<String, dynamic> data) {
    if (isInactiveCollectionItem(data)) return true;
    if (isTransferredItem(data)) return true;
    final itemType = itemTypeOf(data);
    if (data['is_supply'] == true || itemType == 'supply') return true;
    return false;
  }

  /// Portfolio value of one item. CPG retail if it is above zero, otherwise the
  /// AI estimate, otherwise zero. Face value, cost, melt, and greysheet fields
  /// are never used.
  static OwnedItemPrice ownedItemPrice(Map<String, dynamic> data) {
    final cost = _parseNumber(
      data['Cost'] ?? data['cost'] ?? data['purchase_price'] ?? data['purchase_cost'] ?? data['Purchase Cost'],
    );
    if (isExcludedFromOwnedTotals(data)) {
      return OwnedItemPrice(amount: 0, usedAiEstimate: false, excluded: true, costBasis: 0);
    }
    final cpg = _parseNumber(data['cpgRetail'] ?? data['cpg_retail']);
    if (cpg > 0) {
      return OwnedItemPrice(amount: cpg, usedAiEstimate: false, excluded: false, costBasis: cost);
    }
    final ai = _firstPositiveAi(data);
    if (ai > 0) {
      return OwnedItemPrice(amount: ai, usedAiEstimate: true, excluded: false, costBasis: cost);
    }
    return OwnedItemPrice(amount: 0, usedAiEstimate: false, excluded: false, costBasis: cost);
  }

  static double _firstPositiveAi(Map<String, dynamic> data) {
    // estimated_value is the estimate stored on world items. It is not cost, face, or melt.
    for (final key in ['AI Estimated Value', 'ai_estimated_value', 'ai_value', 'estimated_value']) {
      if (!data.containsKey(key) || data[key] == null) continue;
      final raw = data[key].toString().trim();
      if (raw.isEmpty) continue;
      return _parseAiValue(raw);
    }
    return 0;
  }

  /// Legacy docs that still live in the coins collection but belong on another tab.
  static List<Map<String, dynamic>> visibleLegacyDocsForTab(
    String tab,
    List<Map<String, dynamic>> coinsDocs,
  ) {
    final wantCurrency = tab == 'Currency';
    final wantOther = tab == 'Non-Legal Tender' || tab == 'World & Specialty';
    final wantCoins = tab == 'Coins';
    final out = <Map<String, dynamic>>[];
    for (final doc in coinsDocs) {
      if (isExcludedFromOwnedTotals(doc)) continue;
      final itemType = itemTypeOf(doc);
      if (wantCurrency && itemType == 'paper_currency') {
        out.add(doc);
      } else if (wantOther && legacyOtherItemTypes.contains(itemType)) {
        out.add(doc);
      } else if (wantCoins && isOwnedCoinOrSetDoc(doc)) {
        out.add(doc);
      }
    }
    return out;
  }

  /// One portfolio total for Home, All, and Morgan, plus per-tab subtotals.
  /// Legacy paper money and medals sitting in the coins collection are counted
  /// on Banknotes / Other, not on Coins.
  static CollectionPortfolioTotals computeTotals({
    required List<Map<String, dynamic>> coinsDocs,
    required List<Map<String, dynamic>> currencyDocs,
    required List<Map<String, dynamic>> worldItems,
  }) {
    var coinCount = 0, currencyCount = 0, otherCount = 0;
    var coinRetail = 0.0, coinAi = 0.0;
    var currencyRetail = 0.0, currencyAi = 0.0;
    var otherRetail = 0.0, otherAi = 0.0;
    var zeros = 0;
    var cost = 0.0;

    void add(OwnedItemPrice price, String bucket) {
      if (price.excluded) return;
      cost += price.costBasis;
      if (price.amount <= 0) zeros++;
      final retail = price.usedAiEstimate ? 0.0 : price.amount;
      final ai = price.usedAiEstimate ? price.amount : 0.0;
      switch (bucket) {
        case 'currency':
          currencyCount++;
          currencyRetail += retail;
          currencyAi += ai;
        case 'other':
          otherCount++;
          otherRetail += retail;
          otherAi += ai;
        default:
          coinCount++;
          coinRetail += retail;
          coinAi += ai;
      }
    }

    for (final doc in coinsDocs) {
      final price = ownedItemPrice(doc);
      final itemType = itemTypeOf(doc);
      if (itemType == 'paper_currency') {
        add(price, 'currency');
      } else if (legacyOtherItemTypes.contains(itemType)) {
        add(price, 'other');
      } else {
        add(price, 'coin');
      }
    }
    for (final doc in currencyDocs) {
      add(ownedItemPrice(doc), 'currency');
    }
    for (final doc in worldItems) {
      final itemType = itemTypeOf(doc);
      if (itemType == 'paper_currency') {
        add(ownedItemPrice(doc), 'currency');
      } else {
        add(ownedItemPrice(doc), 'other');
      }
    }

    return CollectionPortfolioTotals(
      itemCount: coinCount + currencyCount + otherCount,
      retailValue: coinRetail + currencyRetail + otherRetail,
      aiEstimateValue: coinAi + currencyAi + otherAi,
      unlabeledZeroCount: zeros,
      costBasis: cost,
      coins: TabPortfolioTotals(
        label: 'Coins only',
        itemCount: coinCount,
        retailValue: coinRetail,
        aiEstimateValue: coinAi,
      ),
      currency: TabPortfolioTotals(
        label: 'Banknotes only',
        itemCount: currencyCount,
        retailValue: currencyRetail,
        aiEstimateValue: currencyAi,
      ),
      other: TabPortfolioTotals(
        label: 'Other items only',
        itemCount: otherCount,
        retailValue: otherRetail,
        aiEstimateValue: otherAi,
      ),
    );
  }
}
