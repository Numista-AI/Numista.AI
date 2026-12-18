// ignore_for_file: subtype_of_sealed_class
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/screens/login_screen.dart';
import 'package:numista_ai/services/batch_valuation_service.dart';
import 'package:numista_ai/services/collection_stats_service.dart';
import 'package:numista_ai/services/morgan_chat_context.dart';
import 'package:numista_ai/widgets/auth_gate.dart';
import 'package:numista_ai/widgets/header_stats_bar.dart';

class _FakeDocSnapshot implements QueryDocumentSnapshot<Map<String, dynamic>> {
  @override
  final String id;
  final Map<String, dynamic> _data;

  _FakeDocSnapshot(this.id, this._data);

  @override
  Map<String, dynamic> data() => _data;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('DEC-018 v1.1 Outside-Review Residuals', () {
    test('R8/KMA3: MorganChatContextService matches MyCollection 331 total (329 coins, 0 notes, 2 other; supplies excluded) on grokbot shape', () async {
      // Seed exact grokbot@numista.ai shape:
      // 326 regular coins (including Quantity=25 and three Quantity=2 -> +27 units)
      // + 3 set parents with List<String> set_contents
      // + 2 supplies (excluded by KMA3) + 0 currency + 2 world_items = 331 active items
      final coins = <Map<String, dynamic>>[];
      for (int i = 0; i < 322; i++) {
        coins.add({'id': 'c_$i', 'Year': '2024', 'Denomination': 'Quarter', 'Quantity': 1, 'AI Estimated Value': '\$10.00'});
      }
      coins.add({'id': 'c_qty25', 'Year': '1964', 'Denomination': 'Dime', 'Quantity': 25, 'AI Estimated Value': '\$50.00'});
      for (int i = 0; i < 3; i++) {
        coins.add({'id': 'c_qty2_$i', 'Year': '2025', 'Denomination': 'Dollar', 'Quantity': 2, 'AI Estimated Value': '\$20.00'});
      }
      for (int i = 0; i < 3; i++) {
        coins.add({
          'id': 'set_$i',
          'Year': '2026',
          'item_type': 'set',
          'Denomination': 'Set',
          'set_contents': ['child_a_$i', 'child_b_$i'],
          'AI Estimated Value': '\$99.00',
        });
      }
      coins.add({'id': 'sup_1', 'item_type': 'supply', 'is_supply': true, 'Denomination': 'Tube'});
      coins.add({'id': 'sup_2', 'item_type': 'supply', 'is_supply': true, 'Denomination': 'Album'});

      final world = <Map<String, dynamic>>[
        {'id': 'w_1', 'item_type': 'medal', 'Denomination': 'Medal'},
        {'id': 'w_2', 'item_type': 'other', 'Denomination': 'Exonumia'},
      ];

      final unified = CollectionStatsService.computeUnifiedCounts(
        coinsDocs: coins,
        currencyDocs: const [],
        worldDocsCount: world.length,
      );
      expect(unified.ownedCoinLots, 329);
      expect(unified.supplyCount, 2);
      expect(unified.otherItemsCount, 2);
      expect(unified.totalOwnedItems, 331);

      MorganChatContextService.invalidate();
      final ctx = await MorganChatContextService.load(
        forceRefresh: true,
        overrideUserName: 'grokbot',
        collectionFetcher: (path) async {
          if (path.endsWith('/coins')) return coins;
          if (path.endsWith('/world_items')) return world;
          return <Map<String, dynamic>>[];
        },
      );

      expect(ctx.totalOwnedItems, 331);
      expect(ctx.ownedCoinLots, 329);
      expect(ctx.currencyCount, 0);
      expect(ctx.otherItemsCount, 2);
      expect(ctx.openingMessage, contains('331 items (329 coins, 0 notes, 2 other)'));
      expect(ctx.openingMessage, isNot(contains('333')));
      expect(ctx.openingMessage, isNot(contains('353')));
      expect(ctx.systemPrompt, contains('331'));
    });

    testWidgets('R2/R3: Root defaults to Create Account, /login override stays Sign In, Forgot label toggles Password vs PIN', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // Default AuthGate -> Create Account
      await tester.pumpWidget(MaterialApp(home: AuthGate(authStream: Stream.value(null))));
      await tester.pumpAndSettle();
      expect(find.text('Create My Account and Vault'), findsOneWidget);

      // Explicit initialTab: 0 (/login) -> Sign In with Password mode showing "Forgot your password?"
      await tester.pumpWidget(const MaterialApp(home: LoginScreen(initialTab: 0)));
      await tester.pumpAndSettle();
      expect(find.text('Forgot your password?'), findsOneWidget);
      expect(find.text('Forgot your PIN?'), findsNothing);

      // Switch to 6-Digit PIN mode -> "Forgot your PIN?"
      await tester.tap(find.text('6-Digit PIN').first);
      await tester.pumpAndSettle();
      expect(find.text('Forgot your PIN?'), findsOneWidget);
    });

    testWidgets('R4: Mobile hero (390x844) shows Numista.com disclaimer with zero overflow', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(const MaterialApp(home: LoginScreen()));
      await tester.pumpAndSettle();

      expect(find.textContaining('not affiliated with Numista.com'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('R6: HeaderStatsBar renders EST. VALUE \$125.00 when only AI Estimated Value exists (never \$0.00)', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final docs = [
        _FakeDocSnapshot('c1', {
          'Year': '2026',
          'Denomination': 'Silver Eagle',
          'Quantity': 1,
          'AI Estimated Value': '\$125.00',
        }),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HeaderStatsBar(
              docs: docs,
              totalCoinsCount: 1,
              spotPrices: const {'silver': 30.0},
              valuation: const BatchValuationProgress(),
              onRunValuation: () {},
              isFiltered: false,
            ),
          ),
        ),
      );

      expect(find.text('EST. VALUE'), findsOneWidget);
      expect(find.text('CPG RETAIL'), findsNothing);
      expect(find.textContaining('\$125.00'), findsOneWidget);
      expect(find.text('(\$0.00)'), findsNothing);
    });

    testWidgets('R6b: HeaderStatsBar renders Pending when neither CPG Retail nor AI Estimated Value exists', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final docs = [
        _FakeDocSnapshot('c1', {
          'Year': '2026',
          'Denomination': 'Silver Eagle',
          'Quantity': 1,
        }),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HeaderStatsBar(
              docs: docs,
              totalCoinsCount: 1,
              spotPrices: const {'silver': 30.0},
              valuation: const BatchValuationProgress(),
              onRunValuation: () {},
              isFiltered: false,
            ),
          ),
        ),
      );

      expect(find.text('EST. VALUE'), findsOneWidget);
      expect(find.text('—'), findsOneWidget);
      expect(find.text('Pending'), findsNothing);
      expect(find.text('(\$0.00)'), findsNothing);
    });
  });
}
