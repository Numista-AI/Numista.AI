import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:numista_ai/screens/currency_collection_screen.dart';
import 'package:numista_ai/screens/home_dashboard.dart';
import 'package:numista_ai/screens/my_collection_screen.dart';
import 'package:numista_ai/services/guest_seed_service.dart';
import 'package:numista_ai/services/world_item_service.dart';
import 'package:numista_ai/utils/collection_item_labels.dart';
import 'package:numista_ai/utils/collection_valuation_label.dart';
import 'package:numista_ai/widgets/collection_card_valuation_row.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('valuation label', () {
    test('an AI amount wins over a Pending sibling and is not called Pending', () {
      final label = CollectionValuationLabel.fromMap({
        'ai_estimated_value': 'Pending',
        'AI Estimated Value': r'$85.00',
        'enrichment_status': 'pending',
        'Denomination': 'Dollar',
        'Melt Value': 46.33,
      });
      expect(label.amountText, r'$85.00');
      expect(label.isAiEstimate, isTrue);
      expect(label.amountText.contains('Pending'), isFalse);
    });

    test('CPG stands alone', () {
      final label = CollectionValuationLabel.fromMap({
        'cpgRetail': 12.5,
        'AI Estimated Value': '85.00',
      });
      expect(label.amountText, r'$12.50');
      expect(label.isAiEstimate, isFalse);
    });

    test('melt and face do not become a dollar next to Pending', () {
      final label = CollectionValuationLabel.fromMap({
        'cpgRetail': 0,
        'AI Estimated Value': 'Pending',
        'Denomination': 'Dollar',
        'Melt Value': 46.33,
      });
      expect(label.amountText, '—');
      expect(label.isAiEstimate, isFalse);
    });

    testWidgets('the card, the helper, and a second card agree on one fixture', (tester) async {
      const data = {
        'ai_value': 'Pending',
        'estValue': '85',
        'Denomination': 'Dollar',
      };
      await tester.pumpWidget(const MaterialApp(
        home: CollectionCardValuationRow(data: data),
      ));
      expect(find.text(r'$85.00'), findsOneWidget);
      expect(find.text('AI estimate'), findsOneWidget);
      expect(find.text('Pending'), findsNothing);
      expect(CollectionValuationLabel.fromMap(data).amountText, r'$85.00');
    });
  });

  group('currency title and delete target', () {
    test('a missing Description still uses the imported name', () {
      final data = {
        'Description': 'Banknote',
        'import_source_metadata': 'Name: FT-TEST \$100 Federal Reserve Note',
        'Personal Notes': 'FT-TEST paper note H-B2',
        'Year': '1996',
        'Denomination': r'$100',
      };
      expect(currencyDisplayTitle(data), 'FT-TEST \$100 Federal Reserve Note');
      expect(currencySearchText(data).contains('ft-test paper note'), isTrue);
      expect(deleteCollectionFor({...data, '_storage': 'currency'}), 'currency');
      expect(deleteCollectionFor({...data, '_storage': 'currency'}), isNot('coins'));
    });

    test('a world item delete target is world_items', () {
      expect(deleteCollectionFor({'item_type': 'medal', '_storage': 'world_items'}), 'world_items');
      expect(ownerMayDeleteRecord({'status': 'sold'}), isFalse);
      expect(ownerMayDeleteRecord({'transferStatus': 'pending'}), isFalse);
    });

    test('an older world item uses Description when name is absent', () {
      expect(
        worldItemDisplayName({'name': '', 'Description': 'Columbian Exposition Medal'}),
        'Columbian Exposition Medal',
      );
      expect(
        worldItemDisplayName({'Program/Series': 'Peace Medal'}),
        'Peace Medal',
      );
    });
  });

  group('currency tab', () {
    testWidgets('lists a note by its imported name and a load error is not an empty list', (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: CurrencyCollectionScreen(
            showAppBar: false,
            initialNotesForTest: [
              {
                'id': 'note-1',
                '_storage': 'currency',
                'Description': '',
                'import_source_metadata': 'Name: FT-TEST \$100 Federal Reserve Note',
                'Personal Notes': 'FT-TEST paper note H-B2',
                'Year': '1996',
              },
            ],
          ),
        ),
      ));
      expect(find.text('FT-TEST \$100 Federal Reserve Note'), findsOneWidget);
      expect(find.text('No currency notes found'), findsNothing);

      await tester.enterText(find.byType(TextField), 'paper note H-B2');
      await tester.pump();
      expect(find.text('FT-TEST \$100 Federal Reserve Note'), findsOneWidget);

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: CurrencyCollectionScreen(
            key: const ValueKey('currency-error'),
            showAppBar: false,
            loadErrorForTest: 'Could not load banknotes.',
          ),
        ),
      ));
      expect(find.byKey(const Key('currency_load_error')), findsOneWidget);
      expect(find.text('No currency notes found'), findsNothing);
    });

    testWidgets('confirming Delete asks the currency collection, not coins', (tester) async {
      String? collection;
      String? id;
      await tester.pumpWidget(MaterialApp(
        home: NoteDetailDialog(
          note: const {
            'id': 'note-1',
            '_storage': 'currency',
            'Description': 'FT-TEST \$100 Federal Reserve Note',
          },
          typeLabel: 'Federal Reserve Note',
          typeColor: Colors.green,
          denomination: r'$100',
          kBg: Colors.white,
          kSurface: Colors.white,
          kBorder: Colors.grey,
          kText: Colors.black,
          kSubtext: Colors.black54,
          kAccent: Colors.indigo,
          kGreen: Colors.green,
          onDelete: (target, docId) {
            collection = target;
            id = docId;
          },
        ),
      ));
      expect(find.byKey(const Key('note_detail_delete')), findsOneWidget);
      await tester.tap(find.byKey(const Key('note_detail_delete')));
      await tester.pumpAndSettle();
      expect(find.textContaining('FT-TEST \$100 Federal Reserve Note'), findsWidgets);
      await tester.tap(find.byKey(const Key('note_detail_delete_confirm')));
      await tester.pumpAndSettle();
      expect(collection, 'currency');
      expect(id, 'note-1');
    });

    testWidgets('world item detail delete stays on world items', (tester) async {
      String? deletedId;
      await tester.pumpWidget(MaterialApp(
        home: WorldItemDetailDialog(
          item: const WorldItem(
            id: 'medal-1',
            itemCategory: WorldItemType.specialtyCollectible,
            name: 'Columbian Exposition Medal',
          ),
          onDelete: (docId) => deletedId = docId,
        ),
      ));
      expect(find.byKey(const Key('world_item_delete')), findsOneWidget);
      await tester.tap(find.byKey(const Key('world_item_delete')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Columbian Exposition Medal'), findsWidgets);
      await tester.tap(find.byKey(const Key('world_item_delete_confirm')));
      await tester.pumpAndSettle();
      expect(deletedId, 'medal-1');
      expect(deleteCollectionFor({'item_type': 'medal'}), 'world_items');
    });
  });

  group('dashboard cards and first paint', () {
    testWidgets('Paper Banknotes requests the Currency tab', (tester) async {
      tester.view.physicalSize = const Size(1440, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final prev = FlutterError.onError;
      FlutterError.onError = (FlutterErrorDetails details) {
        final text = details.exceptionAsString();
        if (text.contains('A RenderFlex overflowed') || text.contains('Firebase')) return;
        prev?.call(details);
      };
      addTearDown(() => FlutterError.onError = prev);

      SharedPreferences.setMockInitialValues({});
      String? requested;
      await tester.pumpWidget(MaterialApp(
        home: SizedBox(
          width: 1440,
          height: 1600,
          child: MyCollectionScreen(
            initialTab: kCollectionTabAll,
            onTabChanged: (tab) => requested = tab,
            initialDocsForTest: [
              DemoDocumentSnapshot('owned', {
                'Year': '1921',
                'Denomination': 'Dollar',
                'cpgRetail': 10,
                'item_type': 'coin',
              }),
            ],
          ),
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byKey(const Key('dashboard_card_currency')), findsOneWidget);
      await tester.tap(find.byKey(const Key('dashboard_card_currency')));
      await tester.pump();
      expect(requested, kCollectionTabCurrency);
      expect(find.byType(CurrencyCollectionScreen), findsOneWidget);
    });

    testWidgets('All counts stay on the loading skeleton before the streams count', (tester) async {
      tester.view.physicalSize = const Size(390, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(MaterialApp(
        home: SizedBox(
          width: 390,
          height: 800,
          child: MyCollectionScreen(
            initialTab: kCollectionTabAll,
            holdCountsForTest: true,
            initialDocsForTest: [
              DemoDocumentSnapshot('owned', {
                'Year': '1921',
                'Denomination': 'Dollar',
                'cpgRetail': 10,
                'item_type': 'coin',
              }),
            ],
          ),
        ),
      ));
      await tester.pump();
      expect(find.byKey(const Key('collection_counts_loading')), findsOneWidget);
      expect(find.text('Loading your collection'), findsOneWidget);
      expect(find.textContaining(r'$0.00'), findsNothing);
      expect(find.textContaining('0 items'), findsNothing);
      expect(find.textContaining('Recent 0 of 0'), findsNothing);
    });

    testWidgets('Home shows a loading state before the combined stream emits', (tester) async {
      final pending = StreamController<CombinedDashboardData>();
      addTearDown(pending.close);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: HomeDashboard(testStream: pending.stream)),
      ));
      await tester.pump();
      expect(find.text('Loading your home'), findsOneWidget);
      expect(find.textContaining(r'$0.00'), findsNothing);
      expect(find.textContaining('0 items'), findsNothing);
      expect(find.textContaining('Recent 0 of 0'), findsNothing);

      pending.add(CombinedDashboardData(coins: const [], currency: const [], worldItems: const []));
      await tester.pump();
      expect(find.text('Loading your home'), findsNothing);
    });
  });

  test('counts stay hidden until auth and all three streams are ready', () {
    expect(
      collectionCountsReady(
        authResolved: false,
        coinsReady: true,
        currencyReady: true,
        worldReady: true,
      ),
      isFalse,
    );
    expect(
      collectionStreamReady(subscribed: true, hasData: false, finished: false),
      isFalse,
    );
    expect(
      collectionCountsReady(
        authResolved: true,
        coinsReady: true,
        currencyReady: collectionStreamReady(subscribed: true, hasData: true, finished: false),
        worldReady: collectionStreamReady(subscribed: false, hasData: false, finished: false),
      ),
      isTrue,
    );
  });
}
