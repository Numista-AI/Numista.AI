import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/screens/add_coins_hub.dart';
import 'package:numista_ai/screens/my_collection_screen.dart';
import 'package:numista_ai/services/collection_stats_service.dart';
import 'package:numista_ai/services/morgan_chat_context.dart';
import 'package:numista_ai/utils/collection_item_labels.dart';
import 'package:numista_ai/widgets/header_stats_bar.dart';
import 'package:numista_ai/services/batch_valuation_service.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

class _Doc implements QueryDocumentSnapshot<Map<String, dynamic>> {
  @override
  final String id;
  final Map<String, dynamic> _data;
  _Doc(this.id, this._data);
  @override
  Map<String, dynamic> data() => _data;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final coin = {
    'id': 'coin-1',
    'Year': '2024',
    'Denomination': 'Dollar',
    'Theme/Subject': 'American Silver Eagle',
    'cpgRetail': 8314.50,
    'item_type': 'coin',
  };
  final legacyNote = {
    'id': 'note-1',
    'item_type': 'paper_currency',
    'Denomination': '\$100',
    'cpgRetail': 1000,
  };
  final legacyMedal = {
    'id': 'medal-1',
    'item_type': 'medal',
    'Theme/Subject': 'Exhibition medal',
    'cpgRetail': 40,
  };

  CollectionPortfolioTotals totalsOf({
    List<Map<String, dynamic>> coins = const [],
    List<Map<String, dynamic>> currency = const [],
    List<Map<String, dynamic>> world = const [],
  }) {
    return CollectionStatsService.computeTotals(
      coinsDocs: coins,
      currencyDocs: currency,
      worldItems: world,
    );
  }

  group('B1 legacy tabs', () {
    test('a note and a medal in the coins collection show on the other tabs', () {
      final coins = [coin, legacyNote, legacyMedal];
      expect(CollectionStatsService.visibleLegacyDocsForTab('Currency', coins), [legacyNote]);
      expect(CollectionStatsService.visibleLegacyDocsForTab('Non-Legal Tender', coins), [legacyMedal]);
      expect(CollectionStatsService.visibleLegacyDocsForTab('Coins', coins), [coin]);
      final counts = CollectionStatsService.computeUnifiedCounts(
        coinsDocs: coins,
        currencyDocs: const [],
        worldDocsCount: 0,
      );
      expect(counts.currencyCount, 1);
      expect(counts.otherItemsCount, 1);
      expect(counts.ownedCoinLots, 1);
    });
  });

  group('B3 locked totals', () {
    test('T1 and T2 Home, All, and Morgan share one number and the coin header does not', () async {
      final coins = [coin, legacyNote];
      final totals = totalsOf(coins: coins);
      expect(totals.portfolioValue, closeTo(9314.50, 0.001));
      expect(totals.coins.portfolioValue, closeTo(8314.50, 0.001));
      expect(totals.coins.label, 'Coins only');
      expect(totals.currency.portfolioValue, closeTo(1000, 0.001));
      expect(totals.currency.label, 'Banknotes only');

      MorganChatContextService.invalidate();
      final morgan = await MorganChatContextService.load(
        forceRefresh: true,
        overrideUserName: 'Collector',
        collectionFetcher: (path) async => path.endsWith('/coins') ? coins : <Map<String, dynamic>>[],
      );
      expect(morgan.portfolioValue, closeTo(totals.portfolioValue, 0.001));
    });

    test('T3 an AI estimate is counted and labeled', () {
      final totals = totalsOf(coins: [
        {'item_type': 'coin', 'cpgRetail': 0, 'AI Estimated Value': '25.50'},
      ]);
      expect(totals.portfolioValue, closeTo(25.50, 0.001));
      expect(totals.aiEstimateValue, closeTo(25.50, 0.001));
      expect(totals.retailValue, 0);
    });

    test('T4 face value and cost are not portfolio value', () {
      final totals = totalsOf(coins: [
        {'item_type': 'coin', 'Denomination': '\$1', 'Face Value': 1, 'Cost': 40},
      ]);
      expect(totals.portfolioValue, 0);
      expect(totals.unlabeledZeroCount, 1);
      expect(totals.costBasis, 40);
    });

    test('T5 sold, supply, and transferred items are excluded', () {
      final totals = totalsOf(coins: [
        {'item_type': 'coin', 'cpgRetail': 10, 'status': 'sold'},
        {'item_type': 'supply', 'is_supply': true, 'cpgRetail': 8},
        {'item_type': 'coin', 'cpgRetail': 12, 'transferStatus': 'transferred'},
        {'item_type': 'coin', 'cpgRetail': 5},
      ]);
      expect(totals.itemCount, 1);
      expect(totals.portfolioValue, 5);
    });

    test('T6 melt is not added when it is higher than the AI estimate', () {
      final price = CollectionStatsService.ownedItemPrice({
        'item_type': 'coin',
        'AI Estimated Value': '10',
        'Melt Value': '80',
      });
      expect(price.amount, 10);
      expect(price.usedAiEstimate, isTrue);
    });

    test('T7 greysheet alone does not add value', () {
      final totals = totalsOf(coins: [
        {'item_type': 'coin', 'greysheet_retail': 999},
      ]);
      expect(totals.portfolioValue, 0);
    });

    test('T8 Morgan cache refreshes after invalidate', () async {
      Future<List<Map<String, dynamic>>> fetch(String path) async {
        if (!path.endsWith('/coins')) return [];
        return [
          {'item_type': 'coin', 'cpgRetail': 10},
        ];
      }

      MorganChatContextService.invalidate();
      final first = await MorganChatContextService.load(
        forceRefresh: true,
        overrideUserName: 'Collector',
        collectionFetcher: fetch,
      );
      expect(first.portfolioValue, 10);
      MorganChatContextService.invalidate();
      final second = await MorganChatContextService.load(
        forceRefresh: true,
        overrideUserName: 'Collector',
        collectionFetcher: (path) async {
          if (!path.endsWith('/coins')) return [];
          return [
            {'item_type': 'coin', 'cpgRetail': 10},
            {'item_type': 'coin', 'cpgRetail': 4},
          ];
        },
      );
      expect(second.portfolioValue, 14);
    });

    testWidgets('coin header is labeled Coins only and shows an AI estimate', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: HeaderStatsBar(
            docs: [
              _Doc('c1', {'item_type': 'coin', 'AI Estimated Value': '125.00', 'Quantity': 1}),
              _Doc('n1', {'item_type': 'paper_currency', 'cpgRetail': 1000}),
            ],
            totalCoinsCount: 1,
            spotPrices: const {'silver': 30},
            valuation: const BatchValuationProgress(),
            onRunValuation: () {},
            isFiltered: false,
          ),
        ),
      ));
      expect(find.textContaining('Coins only'), findsWidgets);
      expect(find.textContaining('AI estimate'), findsWidgets);
      expect(find.textContaining('\$125.00'), findsWidgets);
      expect(find.textContaining('\$1,125.00'), findsNothing);
      expect(find.textContaining('\$1,000.00'), findsNothing);
    });
  });

  group('B2 import buttons', () {
    test('the three import paths are invoice, spreadsheet, and no mode', () {
      const email = 'person@example.com';
      expect(
        buildAddCoinsHtmlPath(email, mode: 'invoice', from: 'add_coins'),
        '/add_coins.html?email=person%40example.com&mode=invoice&from=add_coins',
      );
      expect(
        buildAddCoinsHtmlPath(email, mode: 'spreadsheet', from: 'add_coins'),
        contains('mode=spreadsheet'),
      );
      expect(buildAddCoinsHtmlPath(email, from: 'add_coins'), isNot(contains('mode=')));
    });
  });

  group('B4 labels', () {
    test('card titles use the design name', () {
      expect(
        collectionCardDisplayTitle({
          'Year': '2026',
          'Denomination': 'Dollar',
          'Theme/Subject': 'American Silver Eagle',
        }),
        '2026 American Silver Eagle',
      );
      expect(
        collectionCardDisplayTitle({'Year': '2026', 'Denomination': 'Dollar', 'Program/Series': 'Morgan Silver Dollar'}),
        '2026 Morgan Silver Dollar',
      );
    });

    testWidgets('provenance row and reference label', (tester) async {
      final added = provenanceAddedSentence(
        added: DateTime.utc(2026, 3, 4),
        source: 'manual',
      );
      final noMethod = provenanceAddedSentence(
        added: DateTime.utc(2026, 3, 4),
        source: '',
      );
      await tester.pumpWidget(MaterialApp(
        home: Column(children: [
          Text(added!),
          Text(noMethod!),
          if (showsReferenceImageLabel(hasUserPhoto: false, visibleUrl: 'https://catalog.example/a.jpg', referenceUrl: 'https://catalog.example/a.jpg'))
            const Text(referenceImageLabel),
          if (showsReferenceImageLabel(hasUserPhoto: true, visibleUrl: 'https://owner.example/a.jpg', referenceUrl: 'https://catalog.example/a.jpg'))
            const Text('should-not-show'),
        ]),
      ));
      expect(find.text('Added on 4 Mar 2026 via manual entry'), findsOneWidget);
      expect(find.text('Added on 4 Mar 2026'), findsOneWidget);
      expect(find.text(referenceImageLabel), findsOneWidget);
      expect(find.text('should-not-show'), findsNothing);
    });

    test('invoice number that matches the product code is hidden', () {
      expect(visibleInvoiceNumber(invoice: '26EA', sku: '26EA', mintProductId: ''), isNull);
      expect(visibleInvoiceNumber(invoice: '26ea', sku: '', mintProductId: '26EA'), isNull);
      expect(
        visibleInvoiceNumber(invoice: 'USM-26-QA-748291', sku: '26EA', mintProductId: '26EA'),
        'USM-26-QA-748291',
      );
      expect(
        guardedInvoiceWrite(invoice: '26EA', sku: '26EA', mintProductId: '26EA'),
        '',
      );
    });
  });

  group('B5 insights copy', () {
    test('grade descriptions do not call uncirculated coins circulated', () {
      expect(gradeDescription('MS-65'), 'exceptional mint-state preservation');
      expect(gradeDescription('PR-70'), 'premium proof quality');
      expect(gradeDescription('UNC'), 'uncirculated condition');
      expect(gradeDescription('Uncirculated'), 'uncirculated condition');
      expect(gradeDescription('Ungraded'), 'condition not yet graded');
      expect(gradeDescription('VF-20'), 'very fine condition');
      expect(gradeDescription(''), 'condition not yet graded');
      expect(gradeDescription('Uncirculated'), isNot(contains('collectible circulated')));
    });

    test('insights header does not name a model', () {
      final src = File('lib/screens/coin_detail_screen.dart').readAsStringSync();
      final header = src.substring(src.indexOf("Text('AI Numismatic Deepdive'"));
      expect(header, isNot(contains('Gemini 3.8 Flash • AI Numismatic Deepdive')));
      expect(src, contains("Text('AI Numismatic Deepdive'"));
    });
  });
}
