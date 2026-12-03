import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:numista_ai/screens/coin_detail_screen.dart';
import 'package:numista_ai/screens/home_dashboard.dart';
import 'package:numista_ai/screens/my_collection_screen.dart';
import 'package:numista_ai/screens/unified_coin_detail_screen.dart';
import 'package:numista_ai/services/collection_stats_service.dart';
import 'package:numista_ai/services/display_preferences_service.dart';
import 'package:numista_ai/services/guest_seed_service.dart';
import 'package:numista_ai/services/morgan_chat_context.dart';
import 'package:numista_ai/utils/collection_item_labels.dart';
import 'package:numista_ai/widgets/collection_card_valuation_row.dart';
import 'package:numista_ai/widgets/header_stats_bar.dart';
import 'package:numista_ai/services/batch_valuation_service.dart';

class _FeaturesBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => ByteData(0);

  @override
  Future<String> loadString(String key, {bool cache = true}) async {
    if (key == 'assets/config/features.json') {
      return jsonEncode({'unified_details_view_v1': false});
    }
    return '{}';
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupFirebaseCoreMocks();

  setUpAll(() async {
    await Firebase.initializeApp();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    DisplayPreferencesService.instance.resetForTest(initialValue: true);
    UnifiedDetailsGate.debugReset();
    UnifiedDetailsGate.debugBundle = _FeaturesBundle();
    MorganChatContextService.invalidate();
  });

  tearDown(() {
    UnifiedDetailsGate.debugBundle = null;
    UnifiedDetailsGate.debugReset();
  });

  group('recent N matches the tiles', () {
    test('sold and supply records are the extras the tiles already leave out', () {
      final owned = {'item_type': 'coin', 'cpgRetail': 5};
      final setMember = {'item_type': 'coin', 'cpgRetail': 7, 'parent_set_id': 'set-1'};
      final medal = {'item_type': 'medal', 'cpgRetail': 2};
      final sold = {'item_type': 'coin', 'cpgRetail': 99, 'status': 'sold'};
      final supply = {'item_type': 'supply', 'is_supply': true, 'cpgRetail': 4};
      final coins = [owned, setMember, medal, sold, supply];

      final totals = CollectionStatsService.computeTotals(
        coinsDocs: coins,
        currencyDocs: const [],
        worldItems: const [],
      );
      final listed = coins.where((d) => !CollectionStatsService.isExcludedFromOwnedTotals(d)).toList();

      expect(totals.coins.itemCount, 2);
      expect(totals.other.itemCount, 1);
      expect(totals.itemCount, 3);
      expect(listed.length, totals.itemCount);
      expect(coins.length - listed.length, 2);
      expect(totals.portfolioValue, closeTo(14, 0.001));
      expect(totals.coins.portfolioValue, closeTo(12, 0.001));
    });
  });

  group('one Coins only number', () {
    testWidgets('header prices set members and does not call a mixed total an AI estimate', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: HeaderStatsBar(
            docs: [
              DemoDocumentSnapshot('set', {'item_type': 'coin', 'cpgRetail': 10, 'is_set': true}),
              DemoDocumentSnapshot('member', {
                'item_type': 'coin',
                'cpgRetail': 76.50,
                'parent_set_id': 'set',
              }),
              DemoDocumentSnapshot('ai', {'item_type': 'coin', 'AI Estimated Value': '5.00'}),
              DemoDocumentSnapshot('sold', {'item_type': 'coin', 'cpgRetail': 999, 'status': 'sold'}),
              DemoDocumentSnapshot('medal', {'item_type': 'medal', 'cpgRetail': 40}),
            ],
            totalCoinsCount: 3,
            spotPrices: const {},
            valuation: const BatchValuationProgress(),
            onRunValuation: () {},
            isFiltered: false,
          ),
        ),
      ));

      expect(find.textContaining('Coins only'), findsWidgets);
      expect(find.textContaining(r'$91.50'), findsWidgets);
      expect(find.textContaining(r'$999'), findsNothing);
      expect(find.textContaining(r'$40.00'), findsNothing);
      expect(find.textContaining('· AI estimate'), findsNothing);
    });
  });

  group('per item AI estimate', () {
    testWidgets('an estimate is labeled AI estimate and Pending is only the empty case', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Column(children: const [
          CollectionCardValuationRow(data: {
            'cpgRetail': 0,
            'AI Estimated Value': '18.00',
            'enrichment_status': 'pending',
            'Denomination': 'Dime',
          }),
          CollectionCardValuationRow(data: {
            'cpgRetail': 0,
            'Denomination': 'Dime',
          }),
        ]),
      ));

      expect(find.text(r'$18.00'), findsOneWidget);
      expect(find.text('AI estimate'), findsOneWidget);
      expect(find.text('—'), findsOneWidget);
      expect(find.text('Pending'), findsNothing);
    });
  });

  group('provenance method from the stored fields', () {
    test('a csv source file and an invoice batch name the method', () {
      final added = DateTime.utc(2026, 9, 10, 15, 15);
      final sentence = provenanceAddedSentence(
        added: added,
        source: '',
        sourceFile: 'imports/Coin 9 SEP 26 1515hrs.csv',
        importBatch: 'Invoice Import Batch',
      );
      expect(sentence, 'Added on ${formatAddedDate(added)} via invoice import');

      final unnamed = provenanceAddedSentence(
        added: added,
        source: '',
        sourceFile: '',
        importBatch: '',
      );
      expect(unnamed, 'Added on ${formatAddedDate(added)}');
    });
  });

  group('Morgan greeting uses the shared total', () {
    test('opening message includes the portfolio dollar and replaces a stale hello', () async {
      final morgan = await MorganChatContextService.load(
        forceRefresh: true,
        overrideUserName: 'Collector',
        collectionFetcher: (path) async {
          if (!path.endsWith('/coins')) return [];
          return [
            {'item_type': 'coin', 'cpgRetail': 10, 'status': 'sold'},
            {'item_type': 'coin', 'cpgRetail': 4},
            {'item_type': 'medal', 'cpgRetail': 2},
          ];
        },
      );

      expect(morgan.portfolioValue, closeTo(6, 0.001));
      expect(morgan.totalOwnedItems, 2);
      expect(morgan.openingMessage, contains(r'estimated value: $6.00'));

      const stale = "Hi Collector! I'm Morgan, your AI numismatist. "
          'You have 331 items (329 coins, 0 notes, 2 other) in your collection. '
          'How can I help you today?';
      expect(stale.contains('coins in your collection'), isFalse);
      expect(isReplaceableMorganOpener(stale), isTrue);
    });

    testWidgets('the Home greeting shows the same portfolio dollar', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: HomeDashboard(
            testStream: Stream<CombinedDashboardData>.value(
              CombinedDashboardData(
                coins: const [
                  {'item_type': 'coin', 'cpgRetail': 10},
                  {'item_type': 'medal', 'cpgRetail': 2},
                ],
                currency: const [],
                worldItems: const [],
              ),
            ),
          ),
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text(r'Your collection is worth $12.00.'), findsOneWidget);
      expect(find.byKey(const Key('morgan_greeting_total')), findsOneWidget);
    });
  });

  group('All tab recent rows', () {
    testWidgets('N matches the tiles, a sold coin is left out, and a row opens that coin', (tester) async {
      tester.view.physicalSize = const Size(1440, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final prev = FlutterError.onError;
      FlutterError.onError = (FlutterErrorDetails details) {
        if (details.exceptionAsString().contains('A RenderFlex overflowed')) return;
        prev?.call(details);
      };
      addTearDown(() => FlutterError.onError = prev);

      await tester.pumpWidget(MaterialApp(
        home: SizedBox(
          width: 1440,
          height: 1600,
          child: MyCollectionScreen(
            initialTab: 'All',
            initialDocsForTest: [
              DemoDocumentSnapshot('owned', {
                'Year': '1921',
                'Denomination': 'Dollar',
                'Program/Series': 'Morgan Dollar',
                'cpgRetail': 10,
                'item_type': 'coin',
              }),
              DemoDocumentSnapshot('member', {
                'Year': '2020',
                'Denomination': 'Quarter',
                'Theme/Subject': 'Set Member Quarter',
                'cpgRetail': 76.50,
                'parent_set_id': 'owned',
                'item_type': 'coin',
              }),
              DemoDocumentSnapshot('medal', {
                'Theme/Subject': 'Exhibition Medal',
                'item_type': 'medal',
                'cpgRetail': 40,
              }),
              DemoDocumentSnapshot('sold', {
                'Year': '1909',
                'Denomination': 'Cent',
                'Theme/Subject': 'Sold Lincoln',
                'status': 'sold',
                'cpgRetail': 999,
                'item_type': 'coin',
              }),
            ],
          ),
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.text('Recent additions (3 of 3)'), findsOneWidget);
      expect(find.textContaining('Coins only · \$86.50'), findsOneWidget);
      expect(find.textContaining('Coins only · \$126.50'), findsNothing);
      expect(find.textContaining('Coins, banknotes, and other items'), findsOneWidget);
      expect(find.textContaining(r'$126.50'), findsWidgets);
      expect(find.text('Sold Lincoln'), findsNothing);

      await tester.ensureVisible(find.byKey(const Key('recent_addition_member')));
      await tester.tap(find.byKey(const Key('recent_addition_member')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.byType(CoinDetailScreen), findsOneWidget);
      expect(find.textContaining('Set Member Quarter'), findsWidgets);
    });

    testWidgets('the Coins tab header uses the same Coins only dollar as the tile', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final prev = FlutterError.onError;
      FlutterError.onError = (FlutterErrorDetails details) {
        if (details.exceptionAsString().contains('A RenderFlex overflowed')) return;
        prev?.call(details);
      };
      addTearDown(() => FlutterError.onError = prev);

      await tester.pumpWidget(MaterialApp(
        home: SizedBox(
          width: 1440,
          height: 900,
          child: MyCollectionScreen(
            initialTab: 'Coins',
            initialDocsForTest: [
              DemoDocumentSnapshot('owned', {
                'Year': '1921',
                'Denomination': 'Dollar',
                'cpgRetail': 10,
                'item_type': 'coin',
              }),
              DemoDocumentSnapshot('member', {
                'Year': '2020',
                'Denomination': 'Quarter',
                'cpgRetail': 76.50,
                'parent_set_id': 'owned',
                'item_type': 'coin',
              }),
              DemoDocumentSnapshot('sold', {
                'status': 'sold',
                'cpgRetail': 999,
                'item_type': 'coin',
              }),
            ],
          ),
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.textContaining(r'$86.50'), findsWidgets);
      expect(find.textContaining(r'$999'), findsNothing);
      expect(find.textContaining('Coins only'), findsWidgets);
    });
  });
}
