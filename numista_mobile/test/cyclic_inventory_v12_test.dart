import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:numista_ai/models/coin_model.dart';
import 'package:numista_ai/models/inventory_models.dart';
import 'package:numista_ai/screens/cyclic_inventory_screen.dart';
import 'package:numista_ai/services/guest_seed_service.dart';
import 'package:numista_ai/services/http_auth_client.dart';
import 'package:numista_ai/services/inventory_pdf_service.dart';
import 'package:numista_ai/services/inventory_selector.dart';
import 'package:numista_ai/services/inventory_service.dart';

/// Minimal valid 1x1 red PNG image bytes for embedded thumbnail PDF test.
final Uint8List _kSample1x1Png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

void main() {
  group('Plan B Cyclic Inventory v1.2 — Selection, Rounding & High-Value (B-A1)', () {
    test('hierarchical grouping falls back location -> series -> denomination -> decade', () {
      final coins = [
        CoinModel(id: 'c1', storageLocation: 'Box 3', programSeries: 'Morgan Dollars', year: '1881'),
        CoinModel(id: 'c2', storageLocation: 'Box 3', programSeries: 'Morgan Dollars', year: '1882'),
        CoinModel(id: 'c3', storageLocation: '', programSeries: 'Peace Dollars', year: '1922'),
        CoinModel(id: 'c4', storageLocation: '', programSeries: '', denomination: 'Half Dollar', year: '1942'),
        CoinModel(id: 'c5', storageLocation: '', programSeries: '', denomination: '', year: '1925'),
      ];

      final counted = <String>[];
      final reasons = <String>[];
      for (var i = 0; i < 8; i++) {
        final cyc = InventorySelector.generateCycle(
          coins: coins,
          config: InventoryConfig(scheduleType: 'quarterly_25', countedItemIds: counted),
        );
        if (cyc.yearComplete) break;
        for (final g in cyc.groups) {
          expect(g.pickReason, isNotEmpty);
          reasons.add(g.pickReason);
        }
        for (final it in cyc.items) {
          expect(counted.contains(it.coinId), isFalse);
          counted.add(it.coinId);
        }
      }
      expect(counted.toSet(), equals({'c1', 'c2', 'c3', 'c4', 'c5'}));
      final joined = reasons.join(' | ');
      expect(joined, contains('Box 3'));
      expect(joined, contains('Peace Dollars'));
      expect(joined, contains('Half Dollar'));
      expect(joined, contains('1920–1929'));
    });

    test('small collection N=7 monthly 10% ([1x7], 0 repeats) and quarterly 25% ([2,2,2,1])', () {
      final coins = List.generate(
        7,
        (i) => CoinModel(id: 'coin_${i + 1}', storageLocation: 'Slot ${i + 1}', year: '${1901 + i}'),
      );

      // Monthly 10%
      final countedM = <String>[];
      final countsM = <int>[];
      for (var i = 0; i < 7; i++) {
        final cyc = InventorySelector.generateCycle(
          coins: coins,
          config: InventoryConfig(scheduleType: 'monthly_10', countedItemIds: countedM),
        );
        expect(cyc.yearComplete, isFalse);
        countsM.add(cyc.selectedCount);
        for (final it in cyc.items) {
          expect(countedM.contains(it.coinId), isFalse);
          countedM.add(it.coinId);
        }
      }
      expect(countsM, equals([1, 1, 1, 1, 1, 1, 1]));
      final month8 = InventorySelector.generateCycle(
        coins: coins,
        config: InventoryConfig(scheduleType: 'monthly_10', countedItemIds: countedM),
      );
      expect(month8.yearComplete, isTrue);
      expect(month8.completionMessage, contains('All 7 coins verified for this cycle year!'));

      // Quarterly 25%
      final countedQ = <String>[];
      final countsQ = <int>[];
      for (var i = 0; i < 4; i++) {
        final cyc = InventorySelector.generateCycle(
          coins: coins,
          config: InventoryConfig(scheduleType: 'quarterly_25', countedItemIds: countedQ),
        );
        countsQ.add(cyc.selectedCount);
        for (final it in cyc.items) {
          expect(countedQ.contains(it.coinId), isFalse);
          countedQ.add(it.coinId);
        }
      }
      expect(countsQ, equals([2, 2, 2, 1]));
      expect(countedQ.toSet().length, equals(7));
    });

    test('high-value uses CPG/AI retail and never Greysheet wholesale Bid/Ask', () {
      final wholesaleOnly = CoinModel(
        id: 'w1',
        greysheetBid: 950.0,
        greysheetAsk: 1100.0,
        cpgRetail: 45.0,
      );
      expect(InventorySelector.resolveEffectiveValueUsd(wholesaleOnly), equals(45.0));

      final coins = [
        CoinModel(id: 'hv1', storageLocation: 'Safe 1', cpgRetail: 850.0, year: '1893'),
        CoinModel(id: 'std1', storageLocation: 'Box A', cpgRetail: 30.0, year: '1921'),
        CoinModel(id: 'std2', storageLocation: 'Box B', cpgRetail: 30.0, year: '1922'),
        CoinModel(id: 'std3', storageLocation: 'Box C', cpgRetail: 30.0, year: '1923'),
        CoinModel(id: 'std4', storageLocation: 'Box D', cpgRetail: 30.0, year: '1924'),
      ];
      final cyc = InventorySelector.generateCycle(
        coins: coins,
        config: const InventoryConfig(
          scheduleType: 'both_hv_monthly_rest_quarterly',
          highValueThresholdUsd: 500.0,
        ),
      );
      expect(cyc.items.any((it) => it.coinId == 'hv1'), isTrue);
      expect(cyc.groups.any((g) => g.pickReason.contains('High-Value Check')), isTrue);
    });

    test('skip carry-over offers skipped items first on next cycle', () {
      final coins = [
        CoinModel(id: 'a1', storageLocation: 'Tube 1', year: '1921'),
        CoinModel(id: 'b1', storageLocation: 'Tube 2', year: '1935'),
        CoinModel(id: 'c1', storageLocation: 'Tube 3', year: '1950'),
        CoinModel(id: 'd1', storageLocation: 'Tube 4', year: '1964'),
      ];
      final cyc = InventorySelector.generateCycle(
        coins: coins,
        config: const InventoryConfig(
          scheduleType: 'quarterly_25',
          skippedItemIds: ['c1'],
        ),
      );
      expect(cyc.groups.first.carriedOver, isTrue);
      expect(cyc.groups.first.pickReason, contains('Carried over from last checkup'));
      expect(cyc.items.first.coinId, equals('c1'));
    });

    test('D1 standing rule grants Founding Beta Lifetime & Estate regardless of stripe_tier', () {
      expect(hasCyclicInventoryAccess({'stripe_tier': 'free', 'beta_tester': true}), isTrue);
      expect(hasCyclicInventoryAccess({'stripe_tier': 'free', 'is_lifetime_family_estate': true}), isTrue);
      expect(hasCyclicInventoryAccess({'stripe_tier': 'free'}, isBetaByDate: true), isTrue);
      expect(hasCyclicInventoryAccess({'stripe_tier': 'pro'}), isTrue);
      expect(hasCyclicInventoryAccess({'stripe_tier': 'free'}), isFalse);
    });
  });

  group('Plan B Cyclic Inventory v1.2 — PDF Count Sheet Layout, Embedded Thumbnails & N2', () {
    test('generates large-print PDF with QR, NOTES box, embedded MemoryImage bytes, ZERO signed URLs, and N2 ZERO email in header', () async {
      final signedUrl =
          'https://storage.googleapis.com/numista-uploads/users/u1/coin_1.png?X-Goog-Signature=LEAKED_TOKEN_123';
      final cycle = InventoryCycle(
        cycleId: 'cyc_pdf_test_1',
        cycleYear: 2026,
        scheduleType: 'monthly_10',
        groups: const [
          InventoryCycleGroup(
            groupKey: 'loc:box 3',
            groupLabel: 'Box 3',
            pickReason: 'Box 3 — Morgan Dollars (1 coin, stored together)',
            coinIds: ['coin_1'],
          ),
        ],
        pages: const [
          InventoryCyclePage(
            pageNumber: 1,
            totalPages: 1,
            qrToken: 'numista:inv:v1:cyc_pdf_test_1:p1',
            coinIds: ['coin_1'],
          ),
        ],
        items: [
          InventoryCycleItem(
            coinId: 'coin_1',
            groupKey: 'loc:box 3',
            titleSnapshot: '1881-S Morgan Dollar (MS-64)',
            year: '1881',
            mintMark: 'S',
            denomination: 'Dollar',
            programSeries: 'Morgan Dollars',
            condition: 'MS-64',
            storageLocation: 'Box 3',
            certNumber: 'PCGS-123456',
            imageUrlObverse: signedUrl,
          ),
        ],
      );

      var fetchedUrls = <String>[];
      final pdfBytes = await InventoryPdfService.buildCountSheetPdf(
        cycle: cycle,
        // Intentionally pass an email address to verify N2 strips it cleanly!
        collectorLabel: 'eric.collector@example.com',
        printDate: DateTime(2026, 11, 23),
        compressPdf: false,
        thumbnailFetcher: (url) async {
          fetchedUrls.add(url);
          return _kSample1x1Png;
        },
      );

      expect(pdfBytes.length, greaterThan(500));
      final pdfLatin1 = latin1.decode(pdfBytes, allowInvalid: true);

      // Extract PDF TJ text tokens into readable text string for layout assertions
      final extractedTokens = RegExp(r'\[\(([^)]*)\)\]TJ')
          .allMatches(pdfLatin1)
          .map((m) => m.group(1)!.replaceAll(r'\(', '(').replaceAll(r'\)', ')'))
          .join(' ');

      // Valid PDF header
      expect(pdfLatin1.startsWith('%PDF-'), isTrue);

      // N2: Collector email MUST NOT appear anywhere in the printed count sheet!
      expect(pdfLatin1, isNot(contains('eric.collector@example.com')));
      expect(extractedTokens, isNot(contains('eric.collector@example.com')));
      expect(extractedTokens, contains('Collector: My Collection'));

      // Plan v1.2 N4: Thumbnail bytes embedded as PDF Image XObject; ZERO live signed URLs!
      expect(fetchedUrls, equals([signedUrl]));
      expect(pdfLatin1, contains('/Subtype/Image'));
      expect(pdfLatin1, isNot(contains('X-Goog-Signature')));
      expect(pdfLatin1, isNot(contains('storage.googleapis.com')));

      // Required Count Sheet layout elements (B-A3)
      expect(extractedTokens, contains('Collection Checkup'));
      expect(extractedTokens, contains('Page 1 of 1'));
      expect(extractedTokens, contains('Box 3'));
      expect(extractedTokens, contains('1881-S Morgan Dollar'));
      expect(extractedTokens, contains('Found'));
      expect(extractedTokens, contains('Not found'));
      expect(extractedTokens, contains('Moved'));
      expect(extractedTokens, contains('Condition changed'));
      expect(extractedTokens, contains('NOTES:'));
      expect(extractedTokens, contains('Free Notes'));
      expect(extractedTokens, contains('Counted by:'));
      expect(extractedTokens, contains('Initials:'));
    });
  });

  group('Plan B Cyclic Inventory v1.2 — N3 Demo Mode Isolation & Print/Download/API Block', () {
    testWidgets('Demo mode blocks Print, Download, Save, Upload & Schedule with zero API calls (N3)', (tester) async {
      // N3 REQUIRED: setDemoActiveForTest(true) + reset to false in addTearDown!
      GuestSeedService.setDemoActiveForTest(true);
      GuestSeedService.setDemoCoinCacheForTest([
        {
          'Year': '1881',
          'Mint Mark': 'S',
          'Program/Series': 'Morgan Dollars',
          'Denomination': 'Dollar',
          'Storage Location': 'Box 3',
          'Condition': 'MS-64',
          'AI Estimated Value': '\$120',
        },
        {
          'Year': '1922',
          'Mint Mark': 'P',
          'Program/Series': 'Peace Dollars',
          'Denomination': 'Dollar',
          'Storage Location': 'Box 3',
          'Condition': 'MS-62',
          'AI Estimated Value': '\$55',
        },
      ]);
      var httpCalls = 0;
      HttpAuthClient.httpClientOverride = MockClient((req) async {
        httpCalls++;
        return http.Response('{}', 500);
      });

      addTearDown(() {
        GuestSeedService.setDemoActiveForTest(false);
        HttpAuthClient.httpClientOverride = null;
      });

      // 1. Service-layer blocks throw DemoModeBlockedException with 0 HTTP calls
      final sampleCycle = InventoryService.buildDemoSampleCycle();
      expect(sampleCycle.items, isNotEmpty);

      await expectLater(
        () => InventoryPdfService.buildCountSheetPdf(cycle: sampleCycle, collectorLabel: 'Demo'),
        throwsA(isA<DemoModeBlockedException>()),
      );
      await expectLater(
        () => InventoryPdfService.printCountSheet(cycle: sampleCycle, collectorLabel: 'Demo'),
        throwsA(isA<DemoModeBlockedException>()),
      );
      await expectLater(
        () => InventoryPdfService.downloadCountSheet(cycle: sampleCycle, collectorLabel: 'Demo'),
        throwsA(isA<DemoModeBlockedException>()),
      );
      await expectLater(
        () => InventoryService.updateConfig(const InventoryConfig(enabled: true)),
        throwsA(isA<DemoModeBlockedException>()),
      );
      await expectLater(
        () => InventoryService.generateCycle(),
        throwsA(isA<DemoModeBlockedException>()),
      );
      await expectLater(
        () => InventoryService.uploadScan(
          cycleId: 'demo',
          bytes: _kSample1x1Png,
          filename: 'scan.png',
        ),
        throwsA(isA<DemoModeBlockedException>()),
      );

      // 2. UI widget renders in-memory preview and blocks Print / Download / Upload cleanly
      await tester.pumpWidget(const MaterialApp(home: CyclicInventoryScreen()));
      await tester.pumpAndSettle();

      expect(find.textContaining('Sample Preview (Demo Mode)'), findsOneWidget);
      expect(find.textContaining('1881-S Morgan Dollars'), findsOneWidget);

      await tester.tap(find.byKey(const Key('btn_print_count_sheet')));
      await tester.pump();
      expect(
        find.text('Create a free account to start your own Collection Checkup schedule.'),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('btn_download_count_sheet')));
      await tester.pump();
      expect(
        find.text('Create a free account to start your own Collection Checkup schedule.'),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('btn_upload_filled_scan')));
      await tester.pump();
      expect(
        find.text('Create a free account to start your own Collection Checkup schedule.'),
        findsOneWidget,
      );

      expect(httpCalls, equals(0), reason: 'Demo mode MUST make zero API/GCS/OCR calls!');
    });
  });
}
