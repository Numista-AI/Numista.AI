import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/models/estate_models.dart';
import 'package:numista_ai/models/inventory_container_model.dart';
import 'package:numista_ai/screens/ai_chat_screen.dart';
import 'package:numista_ai/screens/analytics_screen.dart';
import 'package:numista_ai/screens/coin_detail_screen.dart';
import 'package:numista_ai/screens/estate_planning_screen.dart';
import 'package:numista_ai/screens/physical_inventory_screen.dart';
import 'package:numista_ai/screens/settings_screen.dart';
import 'package:numista_ai/services/analytics_calculator.dart';
import 'package:numista_ai/services/collection_stats_service.dart';
import 'package:numista_ai/services/melt_value_service.dart';
import 'package:numista_ai/services/morgan_chat_context.dart';
import 'package:numista_ai/services/physical_inventory_service.dart';
import 'package:numista_ai/services/portfolio_snapshot_service.dart';
import 'package:numista_ai/utils/collection_valuation_label.dart';
import 'package:numista_ai/utils/sold_item.dart';
import 'package:numista_ai/widgets/collection_card_valuation_row.dart';
import 'package:numista_ai/widgets/signed_storage_image.dart';

class _StubInventoryDocStore implements InventoryDocStore {
  @override
  Object serverTimestampSentinel() => 'SERVER_TIMESTAMP';

  @override
  Future<String> addDoc(String collectionPath, Map<String, dynamic> data) async =>
      'stub_doc';

  @override
  Future<void> updateDoc(
    String collectionPath,
    String docId,
    Map<String, dynamic> data,
  ) async {}

  @override
  Future<void> commitUpdateBatches(
    List<BatchUpdateOp> ops, {
    int maxOpsPerBatch = 400,
  }) async {}

  @override
  Future<SingleContainerLookupResult> fetchSingleContainerSnapshot({
    required String userDocPath,
    required String containerId,
  }) async =>
      const SingleContainerLookupResult.notFoundOrNotAllowed();
}

void main() {
  group('D3 — Word-boundary face value parser & lookup priority', () {
    test('handles 25 cent, Quarter Eagle, \$50, \$100 and never zeros around/mint mark', () {
      expect(MeltValueService.parseFaceValue('25 cent'), 0.25);
      expect(MeltValueService.parseFaceValue('Twenty-Five Cents'), 0.25);
      expect(MeltValueService.parseFaceValue('Quarter Eagle'), 2.50);
      expect(MeltValueService.parseFaceValue(r'$50'), 50.0);
      expect(MeltValueService.parseFaceValue(r'$100'), 100.0);
      expect(MeltValueService.parseFaceValue('Quarter around 1964'), 0.25);
      expect(MeltValueService.parseFaceValue('Dime with D mint mark'), 0.10);
      expect(MeltValueService.parseFaceValue('1/2 Dollar'), 0.50);

      // Non-legal-tender and foreign remain 0.0
      expect(MeltValueService.parseFaceValue('Silver Round'), 0.0);
      expect(MeltValueService.parseFaceValue('Commemorative Medal'), 0.0);
      expect(MeltValueService.parseFaceValue('50 Centimes'), 0.0);
      expect(MeltValueService.parseFaceValue('1 Deutsche Mark'), 0.0);
    });

    test('resolveEffectiveFaceValue prefers client denomination lookup over stale stored face_value', () {
      expect(
        CollectionCardValuationRow.resolveEffectiveFaceValue({
          'Country': 'USA',
          'Denomination': 'Quarter Eagle',
          'face_value': 0.25,
        }),
        2.50,
      );
      expect(
        CollectionCardValuationRow.resolveEffectiveFaceValue({
          'Country': 'United States',
          'Denomination': r'$100',
          'face_value': 1.0,
        }),
        100.0,
      );
      expect(
        CollectionCardValuationRow.resolveEffectiveFaceValue({
          'Country': 'Canada',
          'Denomination': '1 Cent',
          'face_value': 0.01,
        }),
        0.0,
      );
    });

    test('resolveDetailEstValueDisplay shows face-value floor on CoinDetailScreen when CPG and AI are absent', () {
      // 2026D Roosevelt Dime (empty AI, Pending AI, $0.00 sentinel, or empty country)
      for (final aiRaw in ['', 'Pending', r'$0.00']) {
        final dime = CoinDetailScreen.resolveDetailEstValueDisplay(
          cpgRetail: 0.0,
          aiEstimatedValue: aiRaw,
          country: 'USA',
          denomination: 'Dime',
          programSeries: 'Roosevelt Dime',
        );
        expect(dime.amountText, r'$0.10');
        expect(dime.numericAmount, 0.10);
        expect(dime.subtext, 'Face value floor');
        expect(dime.subtextKey, const Key('est_value_face_floor_subtext'));
        expect(dime.isAiEstimate, isFalse);
        expect(dime.isFaceValueFloor, isTrue);
      }

      // Empty country with US Dime denomination also falls back cleanly to $0.10
      final dimeNoCountry = CoinDetailScreen.resolveDetailEstValueDisplay(
        cpgRetail: 0.0,
        aiEstimatedValue: '',
        country: '',
        denomination: 'Dime',
        programSeries: 'Roosevelt Dime',
      );
      expect(dimeNoCountry.amountText, r'$0.10');
      expect(dimeNoCountry.subtext, 'Face value floor');

      // Quarter Eagle -> $2.50 face floor
      final quarterEagle = CoinDetailScreen.resolveDetailEstValueDisplay(
        cpgRetail: 0.0,
        aiEstimatedValue: 'Pending',
        country: 'USA',
        denomination: 'Quarter Eagle',
      );
      expect(quarterEagle.amountText, r'$2.50');
      expect(quarterEagle.numericAmount, 2.50);
      expect(quarterEagle.subtext, 'Face value floor');
      expect(quarterEagle.isAiEstimate, isFalse);
      expect(quarterEagle.isFaceValueFloor, isTrue);

      // CPG takes precedence over AI and face floor
      final cpgCoin = CoinDetailScreen.resolveDetailEstValueDisplay(
        cpgRetail: 0.20,
        aiEstimatedValue: r'$1.00 - $2.00',
        country: 'USA',
        denomination: 'Cent',
      );
      expect(cpgCoin.amountText, r'$0.20');
      expect(cpgCoin.numericAmount, 0.20);
      expect(cpgCoin.subtext, isNull);
      expect(cpgCoin.isAiEstimate, isFalse);
      expect(cpgCoin.isFaceValueFloor, isFalse);

      // Valid AI range takes precedence over face floor with midpoint numeric value
      final aiCoin = CoinDetailScreen.resolveDetailEstValueDisplay(
        cpgRetail: 0.0,
        aiEstimatedValue: r'$1.00 - $2.00',
        country: 'USA',
        denomination: 'Dime',
      );
      expect(aiCoin.amountText, r'$1.00 - $2.00');
      expect(aiCoin.numericAmount, 1.50);
      expect(aiCoin.subtext, 'AI estimate');
      expect(aiCoin.isAiEstimate, isTrue);
      expect(aiCoin.isFaceValueFloor, isFalse);

      // Foreign coin and non-legal-tender bullion/medals remain em dash
      for (final item in [
        ('Canada', '1 Cent'),
        ('USA', 'Silver Round'),
        ('USA', 'Commemorative Medal'),
      ]) {
        final res = CoinDetailScreen.resolveDetailEstValueDisplay(
          cpgRetail: 0.0,
          aiEstimatedValue: '',
          country: item.$1,
          denomination: item.$2,
        );
        expect(res.amountText, '—');
        expect(res.numericAmount, 0.0);
        expect(res.subtext, isNull);
        expect(res.isFaceValueFloor, isFalse);
      }
    });
  });

  group('D4 — AI ranges & no face-value relabeling', () {
    test('preserves low and high bounds and suppresses AI estimate chip on face_value_floor', () {
      final rangeLabel = CollectionValuationLabel.fromMap({
        'cpgRetail': 0.0,
        'AI Estimated Value': r'$15.00 - $25.00',
      });
      expect(rangeLabel.amountText, r'$15.00 - $25.00');
      expect(rangeLabel.isAiEstimate, isTrue);

      final faceFloor = CollectionValuationLabel.fromMap({
        'cpgRetail': 0.0,
        'valuation_source': 'face_value_floor',
        'AI Estimated Value': 'Pending',
        'estimated_value': 0.25,
      });
      expect(faceFloor.isAiEstimate, isFalse);
      expect(faceFloor.amountText, '—');
    });
  });

  group('D9 — Snapshot outlier guard detector', () {
    test('flags spike (>3x), drop (<0.2x), ignores small baseline (<100), allows normal', () {
      expect(
        PortfolioSnapshotService.detectSnapshotOutlier(candidateValue: 350.0, baselineValue: 100.0),
        'spike',
      );
      expect(
        PortfolioSnapshotService.detectSnapshotOutlier(candidateValue: 15.0, baselineValue: 100.0),
        'drop',
      );
      expect(
        PortfolioSnapshotService.detectSnapshotOutlier(candidateValue: 500.0, baselineValue: 50.0),
        isNull,
      );
      expect(
        PortfolioSnapshotService.detectSnapshotOutlier(candidateValue: 220.0, baselineValue: 200.0),
        isNull,
      );
    });
  });

  group('D11 — Awaited valuation_state & stale session gate', () {
    test('MorganChatContextService.load awaits valuationStateFetcher in parallel', () async {
      final ctx = await MorganChatContextService.load(
        overrideUserName: 'Collector',
        collectionFetcher: (path) async {
          if (path.endsWith('coins')) {
            return [
              {
                'id': 'c1',
                'Year': '1921',
                'Denomination': 'Dollar',
                'Program/Series': 'Morgan Dollar',
                'cpgRetail': 45.0,
              }
            ];
          }
          return [];
        },
        valuationStateFetcher: () async => {
          'stale_sessions_before': '2026-12-03T12:00:00Z',
          'valuation_date': '2026-12-02',
          'status': 'reconciled',
        },
      );

      expect(ctx.staleSessionsBefore, DateTime.utc(2026, 12, 3, 12));
      expect(ctx.valuationStateNote, contains('valuation_date=2026-12-02'));
      expect(ctx.systemPrompt, contains('VALUATION STATE:'));
    });

    test('isMorganSessionStale catches sessions prior to stale_sessions_before', () {
      final cutoff = DateTime.utc(2026, 12, 3, 12);
      expect(
        isMorganSessionStale(sessionUpdatedAt: DateTime.utc(2026, 12, 1), staleBefore: cutoff),
        isTrue,
      );
      expect(
        isMorganSessionStale(sessionUpdatedAt: null, staleBefore: cutoff),
        isTrue,
      );
      expect(
        isMorganSessionStale(sessionUpdatedAt: DateTime.utc(2026, 12, 4), staleBefore: cutoff),
        isFalse,
      );
      expect(
        isMorganSessionStale(sessionUpdatedAt: DateTime.utc(2026, 12, 1), staleBefore: null),
        isFalse,
      );
    });
  });

  group('D12 — Estate identity synthetic validator', () {
    test('blocks synthetic names and email domains while allowing real identities', () {
      expect(validateEstateIdentityField(value: 'John Doe'), isNotNull);
      expect(validateEstateIdentityField(value: 'Test User'), isNotNull);
      expect(validateEstateIdentityField(value: 'lawyer@example.com', isEmail: true), isNotNull);
      expect(validateEstateIdentityField(value: 'Arthur Collector'), isNull);
      expect(validateEstateIdentityField(value: 'counsel@apexlegal.com', isEmail: true), isNull);
    });
  });

  group('P28 CORS — Kaggle/uploads preview image strategy & fetch guard', () {
    const kaggleUrl =
        'https://storage.googleapis.com/numista-uploads-studio-9101802118-8c9a8/kaggle/training/eisenhower_161.png';
    const refUrl =
        'https://storage.googleapis.com/numista-reference-library/us/dime.png';

    test('uses WebHtmlElementStrategy.prefer for numista-uploads-* on web', () {
      expect(
        SignedStorageImage.webStrategyForUrl(kaggleUrl, isWeb: true),
        WebHtmlElementStrategy.prefer,
      );
      expect(
        SignedStorageImage.webStrategyForUrl(kaggleUrl, isWeb: false),
        WebHtmlElementStrategy.never,
      );
      expect(
        SignedStorageImage.webStrategyForUrl(refUrl, isWeb: true),
        WebHtmlElementStrategy.never,
      );
      expect(
        SignedStorageImage.webStrategyForUrl('', isWeb: true),
        WebHtmlElementStrategy.never,
      );
    });

    test('skips browser http.get CORS fetch only for numista-uploads-* on preview channels', () {
      expect(
        CoinDetailScreen.shouldSkipWebCorsImageFetch(
          kaggleUrl,
          isWeb: true,
          pageHost: 'numista-vault--wave4-test-s0daysut.web.app',
        ),
        isTrue,
      );
      expect(
        CoinDetailScreen.shouldSkipWebCorsImageFetch(
          kaggleUrl,
          isWeb: true,
          pageHost: 'numista.ai',
        ),
        isFalse,
      );
      expect(
        CoinDetailScreen.shouldSkipWebCorsImageFetch(
          kaggleUrl,
          isWeb: false,
          pageHost: 'numista-vault--wave4-test-s0daysut.web.app',
        ),
        isFalse,
      );
      expect(
        CoinDetailScreen.shouldSkipWebCorsImageFetch(
          refUrl,
          isWeb: true,
          pageHost: 'numista-vault--wave4-test-s0daysut.web.app',
        ),
        isFalse,
      );
    });
  });

  group('Fix 3a — EstatePlanningScreen mounts Generate Report tab & _EphemeralWizardDialog', () {
    testWidgets('mounts 5 tabs including Generate Report and opens _EphemeralWizardDialog', (tester) async {
      tester.view.physicalSize = const Size(1280, 1800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final tierCtrl = StreamController<Map<String, dynamic>>.broadcast();
      final profileCtrl = StreamController<EstateProfile?>.broadcast();
      addTearDown(tierCtrl.close);
      addTearDown(profileCtrl.close);

      await tester.pumpWidget(
        MaterialApp(
          home: EstatePlanningScreen(
            tierStreamOverride: tierCtrl.stream,
            userEmailOverride: 'grokbot@numista.ai',
            userUidOverride: 'uid_grokbot',
            estateAccessFetcherOverride: (_) async => true,
            profileStreamOverride: (_) => profileCtrl.stream,
            coinCountLoaderOverride: (_) async => 331,
            reportHistoryLoaderOverride: (_) async => const [],
          ),
        ),
      );

      tierCtrl.add({'stripe_tier': 'estate', 'is_lifetime_family_estate': true});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(EstatePlanningScreen.tabLabels.length, 5);
      expect(find.text('Generate Report'), findsOneWidget);

      await tester.ensureVisible(find.text('Generate Report'));
      await tester.tap(find.text('Generate Report'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      profileCtrl.add(const EstateProfile(jurisdiction: 'NY'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));

      final genBtn = find.text('Generate Estate Report');
      final listScrollable = find.descendant(
        of: find.byType(ListView),
        matching: find.byType(Scrollable),
      );
      if (listScrollable.evaluate().isNotEmpty) {
        await tester.scrollUntilVisible(genBtn, 250, scrollable: listScrollable.last);
      }
      expect(genBtn, findsOneWidget);
      await tester.tap(genBtn);
      await tester.pumpAndSettle();

      // D12 _EphemeralWizardDialog opens at Step 1 of 3 ("Owner Identity")
      expect(find.text('Step 1 of 3'), findsOneWidget);
      expect(find.text('Owner Identity'), findsOneWidget);

      // Synthetic owner name is blocked inline on Step 1; real legal name advances to Step 2 & Step 3 ("Generate PDF")
      await tester.enterText(find.byType(TextFormField).first, 'John Doe');
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.text('Step 1 of 3'), findsOneWidget);

      // With no beneficiary aliases, _next() intentionally skips Step 2 and advances to Step 3 ("Executor & Counsel" + "Generate PDF")
      await tester.enterText(find.byType(TextFormField).first, 'Arthur Collector');
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.text('Step 3 of 3'), findsOneWidget);
      expect(find.text('Executor & Counsel'), findsOneWidget);
      expect(find.text('Generate PDF'), findsOneWidget);

      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Step 1 of 3'), findsOneWidget);
    });
  });

  group('Fix 3b — Voided & undone items excluded from counts, totals, and Morgan', () {
    test('isVoidedItem and isInactiveCollectionItem identify voided/undone variants without false positives', () {
      expect(isVoidedItem({'status': 'voided', 'Program/Series': 'FT-TEST 1899 Morgan Dollar CC'}), isTrue);
      expect(isVoidedItem({'status': 'undone'}), isTrue);
      expect(isVoidedItem({'status': 'VOIDED'}), isTrue);
      expect(isVoidedItem({'voided': true}), isTrue);
      expect(isVoidedItem({'is_voided': true}), isTrue);
      expect(isVoidedItem({'undone': true}), isTrue);

      expect(isVoidedItem({'status': 'sold'}), isFalse);
      expect(isInactiveCollectionItem({'status': 'sold'}), isTrue);
      expect(isInactiveCollectionItem({'status': 'voided'}), isTrue);
      expect(isInactiveCollectionItem({'status': 'staged'}), isFalse);
      expect(isInactiveCollectionItem({'status': 'pending'}), isFalse);
      expect(isInactiveCollectionItem({}), isFalse);
    });

    test('CollectionStatsService & MorganChatContextService exclude voided and undone items', () async {
      final sampleCoins = [
        {'id': 'c1', 'Year': '1921', 'Denomination': 'Dollar', 'Program/Series': 'Morgan Dollar', 'cpgRetail': 45.0},
        {'id': 'c2', 'Year': '2026', 'Denomination': 'Cent', 'Program/Series': 'Lincoln Cent', 'cpgRetail': 0.20},
        // Exact FT-TEST undone Quick-Add voided item from P28_SMOKE_WAVE4_d746c1a7_FAIL:
        {
          'id': '7YqFYwXb0UQal3Bm3n1b',
          'Program/Series': 'FT-TEST 1899 Morgan Dollar CC',
          'status': 'voided',
          'cpg_retail': 0,
          'estimated_value': 0,
          'valuation_source': 'inventory_quick_add_pending',
        },
        {'id': 'v2', 'Program/Series': 'Undone Test Coin', 'status': 'undone', 'cpgRetail': 999.0},
      ];

      final counts = CollectionStatsService.computeUnifiedCounts(
        coinsDocs: sampleCoins,
        currencyDocs: [
          {'id': 'n1', 'Denomination': r'$1 Note'},
          {'id': 'n_void', 'Denomination': r'$5 Note', 'status': 'voided'},
        ],
        worldDocsCount: 2,
      );
      expect(counts.ownedCoinLots, 2);
      expect(counts.currencyCount, 1);
      expect(counts.otherItemsCount, 2);
      expect(counts.totalOwnedItems, 5);

      expect(CollectionStatsService.isExcludedFromOwnedTotals({'status': 'voided'}), isTrue);
      expect(CollectionStatsService.isExcludedFromOwnedTotals({'status': 'undone'}), isTrue);

      final totals = CollectionStatsService.computeTotals(
        coinsDocs: sampleCoins,
        currencyDocs: const [],
        worldItems: const [],
      );
      expect(totals.coins.itemCount, 2);
      expect(totals.coins.portfolioValue, closeTo(45.20, 0.001));

      final ctx = await MorganChatContextService.load(
        overrideUserName: 'Grok',
        collectionFetcher: (path) async {
          if (path.endsWith('coins')) return sampleCoins;
          return [];
        },
        valuationStateFetcher: () async => null,
      );
      expect(ctx.ownedCoinLots, 2);
      expect(ctx.systemPrompt, isNot(contains('FT-TEST 1899 Morgan Dollar CC')));
      expect(ctx.systemPrompt, isNot(contains('Undone Test Coin')));
    });

    testWidgets('Fix 4: My Collection, Inventory, Estate, Analytics, and Settings agree on 331 active items & John Doe error is unclipped', (tester) async {
      // 326 loose coins (27 with Quantity=2 -> 27 extra pieces => 353 coin pieces; + 3 sets + 2 world = 358 pieces across 331 items)
      final coinsDocs = <Map<String, dynamic>>[
        for (int i = 0; i < 326; i++)
          {
            'id': 'c_$i',
            'Country': 'USA',
            'Year': '${1900 + (i % 120)}',
            'Denomination': 'Dollar',
            'Program/Series': 'Morgan Dollar',
            'Quantity': i < 27 ? '2' : '1',
            if (i < 200) 'cpgRetail': 45.0,
            if (i < 50) 'Cost': r'$30.00',
          },
        for (int s = 0; s < 3; s++)
          {
            'id': 'set_2026_$s',
            'Country': 'USA',
            'Year': '2026',
            'Denomination': 'Set',
            'Program/Series': '2026 US Mint Silver Proof Set',
            'is_set': true,
            'item_type': 'set',
            'Quantity': '1',
            'cpgRetail': 130.0,
            'Cost': r'$110.00',
          },
        // Excluded inactive items
        {'id': 'sold_1', 'Year': '1921', 'Denomination': 'Dollar', 'status': 'sold', 'cpgRetail': 99.0},
        {'id': 'voided_1', 'Year': '1899', 'Denomination': 'Dollar', 'status': 'voided', 'cpgRetail': 99.0},
        {'id': 'voided_flag', 'Year': '1898', 'Denomination': 'Dollar', 'voided': true, 'cpgRetail': 99.0},
        {'id': 'undone_1', 'Year': '1897', 'Denomination': 'Dollar', 'status': 'undone', 'cpgRetail': 99.0},
      ];
      final worldDocs = <Map<String, dynamic>>[
        for (int w = 0; w < 2; w++)
          {
            'id': 'w_$w',
            'Country': 'World',
            'Year': '2024',
            'Title': 'Silver Commemorative Medal $w',
            'item_type': 'medal',
            'cpgRetail': 50.0,
          },
        {'id': 'w_voided', 'Country': 'World', 'Title': 'Voided Medal', 'status': 'voided'},
      ];

      // 1. My Collection
      final myCollectionCount = CollectionStatsService.countActiveCollectionItems(
        coinsDocs: coinsDocs,
        currencyDocs: const [],
        worldDocs: worldDocs,
      );

      // 2. Inventory (exact same filtering rules as PhysicalInventoryScreen stream listeners)
      final inventoryRecords = <InventoryItemRecord>[
        for (final d in coinsDocs)
          if (!isInactiveCollectionItem(d))
            InventoryItemRecord.fromMap(collection: 'coins', id: d['id'].toString(), data: d),
        for (final d in worldDocs)
          if (!isInactiveCollectionItem(d))
            InventoryItemRecord.fromMap(collection: 'world_items', id: d['id'].toString(), data: d),
      ];
      final inventoryCount = inventoryRecords.length;

      // 3. Estate Planning
      final estateCount = EstatePlanningScreen.countActiveEstateItems(
        coinsDocs: coinsDocs,
        currencyDocs: const [],
        worldDocs: worldDocs,
      );

      // 4. Analytics (includes all 3 "2026 US Mint Silver Proof Set" items & world items)
      final analyticsCoins = AnalyticsScreen.buildActiveAnalyticsCoins(
        coinsDocs: coinsDocs,
        currencyDocs: const [],
        worldDocs: worldDocs,
      );
      final analyticsSummary = AnalyticsCalculator.buildSummary(
        analyticsCoins,
        advancedMode: true,
      );
      final analyticsItemCount = analyticsSummary.totalItems;
      final analyticsCsv = AnalyticsCalculator.exportSummaryCsv(analyticsSummary);
      expect(analyticsCsv.split('\n').where((l) => l.trim().isNotEmpty).length - 1, 331);
      expect('2026 US Mint Silver Proof Set'.allMatches(analyticsCsv).length, 3);

      // 5. Settings (consumes active_items matching My Collection / Inventory / Estate / Analytics)
      final settingsCount = SettingsScreen.extractCollectionItemCount({
        'owner': 'grokbot@numista.ai',
        'coins': 326,
        'lots': 329,
        'sets': 3,
        'currency': 0,
        'world_items': 2,
        'active_items': 331,
      });

      // Assert all 5 screens agree cleanly on 331 items!
      expect(myCollectionCount, 331);
      expect(inventoryCount, 331);
      expect(estateCount, 331);
      expect(analyticsItemCount, 331);
      expect(settingsCount, 331);
      expect({
        myCollectionCount,
        inventoryCount,
        estateCount,
        analyticsItemCount,
        settingsCount,
      }, equals({331}));
      expect(analyticsSummary.pricedItemsCount, 205);
      expect(analyticsSummary.costBasisItemsCount, 53);
      expect(analyticsSummary.totalPieces, 358);

      // Verify Inventory widget UI displays 331
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PhysicalInventoryScreen(
              service: PhysicalInventoryService(store: _StubInventoryDocStore()),
              initialContainersForTest: const [],
              initialItemsForTest: inventoryRecords,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('/ 331'), findsWidgets);

      // Verify Analytics widget UI displays 331 items & explicit pieces label
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AnalyticsScreen(
              initialCoins: analyticsCoins,
              initialAdvancedMode: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('205/331 items priced · 358 pieces'), findsOneWidget);
      expect(find.textContaining('53/331 items with cost'), findsOneWidget);

      // Verify Settings widget UI displays 331 items in Danger Zone
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsScreen(
              testSkipInitialLoad: true,
              initialClearCountOverride: settingsCount,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.textContaining('Permanently delete 331 items'), findsOneWidget);

      // Verify Estate Planning Generate tab displays 331 AND John Doe error is unclipped at desktop & 390px phone
      for (final sz in const [Size(1280, 720), Size(390, 844)]) {
        tester.view.physicalSize = sz;
        final tierCtrl = StreamController<Map<String, dynamic>>.broadcast();
        final profileCtrl = StreamController<EstateProfile?>.broadcast();
        addTearDown(tierCtrl.close);
        addTearDown(profileCtrl.close);

        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('estate_mat_${sz.width.toInt()}'),
            home: EstatePlanningScreen(
              tierStreamOverride: tierCtrl.stream,
              userEmailOverride: 'grokbot@numista.ai',
              userUidOverride: 'uid_grokbot',
              estateAccessFetcherOverride: (_) async => true,
              profileStreamOverride: (_) => profileCtrl.stream,
              coinCountLoaderOverride: (_) async => estateCount,
              reportHistoryLoaderOverride: (_) async => const [],
            ),
          ),
        );
        tierCtrl.add({'stripe_tier': 'estate', 'is_lifetime_family_estate': true});
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        await tester.ensureVisible(find.text('Generate Report'));
        await tester.tap(find.text('Generate Report'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));

        profileCtrl.add(const EstateProfile(jurisdiction: 'FL'));
        await tester.pump();
        await tester.pump(const Duration(seconds: 2));

        expect(find.textContaining('331 coins in collection'), findsOneWidget);

        final genBtn = find.text('Generate Estate Report');
        final lv = find.byType(ListView).last;
        if (genBtn.evaluate().isEmpty) {
          await tester.dragUntilVisible(genBtn, lv, const Offset(0, -150));
          await tester.pumpAndSettle();
        }
        await tester.ensureVisible(genBtn);
        await tester.pumpAndSettle();
        await tester.tap(genBtn);
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextFormField).first, 'John Doe');
        await tester.tap(find.text('Next'));
        await tester.pumpAndSettle();

        const fullErr = 'Please enter the real legal name (test/placeholder values are blocked).';
        final errFinder = find.text(fullErr);
        expect(errFinder, findsOneWidget);
        final errText = tester.widget<Text>(errFinder);
        expect(errText.maxLines, greaterThanOrEqualTo(2));
        expect(tester.takeException(), isNull, reason: 'No overflow at $sz');
      }
    });
  });
}
