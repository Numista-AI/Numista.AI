import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/models/inventory_container_model.dart';
import 'package:numista_ai/screens/analytics_screen.dart';
import 'package:numista_ai/screens/estate_planning_screen.dart';
import 'package:numista_ai/screens/settings_screen.dart';
import 'package:numista_ai/services/analytics_calculator.dart';
import 'package:numista_ai/services/collection_stats_service.dart';
import 'package:numista_ai/utils/sold_item.dart';

void main() {
  group('KMA3 canonical active-item contract (Dart <-> JSON vectors)', () {
    late Map<String, dynamic> fixture;

    setUpAll(() {
      final candidate = File('../numista_tests/fixtures/active_item_contract_vectors.json');
      expect(candidate.existsSync(), isTrue, reason: 'Shared KMA3 fixture must exist');
      fixture = jsonDecode(candidate.readAsStringSync()) as Map<String, dynamic>;
    });

    test('matches all shared contract vectors byte-for-byte with Python rules', () {
      final vectors = (fixture['vectors'] as List).cast<Map<String, dynamic>>();
      var activeCoins = 0;
      var activeTotal = 0;

      for (final v in vectors) {
        final name = v['name'].toString();
        final col = v['collection'].toString();
        final doc = Map<String, dynamic>.from(v['doc'] as Map);
        final expectedInactive = v['expected_inactive'] as bool;
        final expectedExcluded = v['expected_excluded'] as bool;

        expect(
          isInactiveCollectionItem(doc),
          expectedInactive,
          reason: 'isInactiveCollectionItem mismatch on vector "$name"',
        );
        expect(
          isExcludedFromActiveCollection(doc),
          expectedExcluded,
          reason: 'isExcludedFromActiveCollection mismatch on vector "$name"',
        );
        expect(
          CollectionStatsService.isExcludedFromOwnedTotals(doc),
          expectedExcluded,
          reason: 'isExcludedFromOwnedTotals mismatch on vector "$name"',
        );

        if (!expectedExcluded) {
          activeTotal++;
          if (col == 'coins') activeCoins++;
        }
      }

      expect(activeCoins, fixture['expected_active_coins']);
      expect(activeTotal, fixture['expected_active_total']);
    });

    test('5 screens + Analytics CSV + Option A 355 pieces stay locked when supplies, voided, sold & transferred docs exist', () {
      // Mirrors grokbot@numista.ai shape:
      // 329 active coins (incl. 3 superseded parent sets, qty sum across non-superseded active coins = 353)
      // + 2 voided + 2 supplies (a4e3e8e3/cc0340e7 shape) + 1 transferred + 1 sold
      // + 2 active world_items (qty 1 each) = 331 active items, 355 Option A physical pieces.
      final coinsDocs = <Map<String, dynamic>>[];
      // 3 parent sets (with child items below, so superseded in piece calculation)
      for (int s = 0; s < 3; s++) {
        coinsDocs.add({
          'id': 'set_$s',
          'Year': '2026',
          'Denomination': 'Set',
          'Program/Series': '2026 US Mint Silver Proof Set',
          'is_set': true,
          'item_type': 'set',
          'Quantity': '1',
          'cpgRetail': 130.0,
        });
      }
      // 3 child coins (1 per set)
      for (int c = 0; c < 3; c++) {
        coinsDocs.add({
          'id': 'child_$c',
          'Year': '2026',
          'Denomination': 'Dime',
          'parent_set_id': 'set_$c',
          'item_type': 'coin',
          'Quantity': '1',
          'cpgRetail': 10.0,
        });
      }
      // 1 lot with Quantity=25 (+24 extra pieces) + 1 lot with Quantity=4 (+3 extra pieces)
      // so 329 + 24 + 3 - 3 superseded parent sets = 353 non-superseded active coin pieces
      coinsDocs.add({
        'id': 'lot_25',
        'Year': '1964',
        'Denomination': 'Dime',
        'item_type': 'coin',
        'Quantity': '25',
        'cpgRetail': 60.0,
      });
      coinsDocs.add({
        'id': 'lot_4',
        'Year': '1964',
        'Denomination': 'Quarter Dollar',
        'item_type': 'coin',
        'Quantity': '4',
        'cpgRetail': 24.0,
      });
      // Remaining 321 qty-1 coins -> 3 + 3 + 1 + 1 + 321 = 329 active coins docs
      for (int i = 0; i < 321; i++) {
        coinsDocs.add({
          'id': 'c_$i',
          'Year': '1921',
          'Denomination': 'Dollar',
          'item_type': 'coin',
          'Quantity': '1',
          'cpgRetail': i < 197 ? 40.0 : 0.0,
        });
      }
      // Excluded records (MUST never affect 331 or 355!)
      coinsDocs.addAll([
        {'id': 'voided_1', 'Year': '1899', 'Denomination': 'Dollar', 'status': 'voided', 'transferStatus': 'none', 'Quantity': '1'},
        {'id': 'voided_2', 'Year': '1899', 'Denomination': 'Dollar', 'status': 'undone', 'Quantity': '1'},
        {'id': 'supply_1', 'Denomination': 'Coin Tube', 'item_type': 'supply', 'transferStatus': 'none', 'Quantity': '1'},
        {'id': 'supply_2', 'Denomination': 'Storage Box', 'is_supply': true, 'Quantity': '1'},
        {'id': 'sold_1', 'Year': '1922', 'Denomination': 'Dollar', 'status': 'sold', 'Quantity': '1'},
        {'id': 'transferred_1', 'Year': '1904', 'Denomination': 'Dollar', 'transferStatus': 'transferred', 'Quantity': '1'},
      ]);

      final worldDocs = <Map<String, dynamic>>[
        {'id': 'w_1', 'Country': 'World', 'Title': 'Commemorative Medal 1', 'item_type': 'medal', 'cpgRetail': 50.0},
        {'id': 'w_2', 'Country': 'World', 'Title': 'Commemorative Medal 2', 'item_type': 'other', 'cpgRetail': 50.0},
        {'id': 'w_supply', 'Country': 'World', 'Title': 'Display Case', 'item_type': 'supply'},
        {'id': 'w_transferred', 'Country': 'World', 'Title': 'Sent Medal', 'transferStatus': 'transferred'},
      ];

      // 1. My Collection & Home (computeUnifiedCounts)
      final myCollectionCount = CollectionStatsService.countActiveCollectionItems(
        coinsDocs: coinsDocs,
        currencyDocs: const [],
        worldDocs: worldDocs,
      );

      // 2. Physical Inventory
      final inventoryRecords = <InventoryItemRecord>[
        for (final d in coinsDocs)
          if (!isVoidedItem(d) && !isTransferredItem(d) && !isSupplyItem(d) && !isSoldItem(d))
            InventoryItemRecord.fromMap(collection: 'coins', id: d['id'].toString(), data: d),
        for (final d in worldDocs)
          if (!isVoidedItem(d) && !isTransferredItem(d) && !isSupplyItem(d) && !isSoldItem(d))
            InventoryItemRecord.fromMap(collection: 'world_items', id: d['id'].toString(), data: d),
      ];
      final inventoryCount = inventoryRecords.length;

      // 3. Estate Planning
      final estateCount = EstatePlanningScreen.countActiveEstateItems(
        coinsDocs: coinsDocs,
        currencyDocs: const [],
        worldDocs: worldDocs,
      );

      // 4. Analytics & CSV
      final analyticsCoins = AnalyticsScreen.buildActiveAnalyticsCoins(
        coinsDocs: coinsDocs,
        currencyDocs: const [],
        worldDocs: worldDocs,
      );
      final summary = AnalyticsCalculator.buildSummary(analyticsCoins, advancedMode: true);
      final csvRows = AnalyticsCalculator.exportSummaryCsv(summary)
          .split('\n')
          .where((l) => l.trim().isNotEmpty)
          .length - 1;

      // 5. Settings Danger Zone
      final settingsCount = SettingsScreen.extractCollectionItemCount({
        'owner': 'grokbot@numista.ai',
        'coins': 353,
        'lots': 329,
        'sets': 3,
        'currency': 0,
        'world_items': 2,
        'active_items': 331,
        'excluded_supplies': 2,
      });

      expect(myCollectionCount, 331);
      expect(inventoryCount, 331);
      expect(estateCount, 331);
      expect(summary.totalItems, 331);
      expect(csvRows, 331);
      expect(settingsCount, 331);
      expect(summary.totalPieces, 355, reason: 'Option A: 353 active coin pieces + 2 world items, excluding 3 parent set containers');
    });
  });
}
