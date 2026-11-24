import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:numista_ai/screens/base_layout.dart';
import 'package:numista_ai/screens/public_info_screens.dart';
import 'package:numista_ai/services/demo_test_coin_migration.dart';
import 'package:numista_ai/services/guest_seed_service.dart';
import 'package:numista_ai/services/http_auth_client.dart';
import 'package:numista_ai/widgets/demo_try_coin_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    DemoTestCoinMigration.resetForTest();
    await GuestSeedService.resetTestCoinsForTest();
    GuestSeedService.setDemoActiveForTest(false);
  });

  tearDown(() async {
    HttpAuthClient.httpClientOverride = null;
    DemoTestCoinMigration.resetForTest();
    await GuestSeedService.resetTestCoinsForTest();
    GuestSeedService.setDemoActiveForTest(false);
  });

  group('Demo Test Your Own Coin & Guest Retirement (T-DT-1..7)', () {
    test('T-DT-1: Reactive DemoQuerySnapshot supports .first, .asBroadcastStream, IDs, and 3-coin cap', () async {
      GuestSeedService.setDemoActiveForTest(true);
      GuestSeedService.setDemoCoinCacheForTest([
        {'Year': '1986', 'Denomination': 'Silver Dollar \$1', 'Program/Series': 'American Silver Eagle'},
      ]);

      final firstSnap = await GuestSeedService.getDemoCoinsStream().first;
      expect(firstSnap, isA<QuerySnapshot<Map<String, dynamic>>>());
      expect(firstSnap.docs.length, 1);
      expect(firstSnap.docs.first.id, 'demo_0');

      final emittedCounts = <int>[];
      final broadcastSub = GuestSeedService.getDemoCoinsStream()
          .asBroadcastStream()
          .listen((snap) => emittedCounts.add(snap.docs.length));

      for (var i = 0; i < 3; i++) {
        final added = await GuestSeedService.addDemoTestCoin({
          'Year': '${1921 + i}',
          'Denomination': 'Dollar \$1',
          'Program/Series': 'Morgan Dollar',
          'Metal Content': '0.900 Silver',
          'is_demo': true,
        });
        expect(added, isTrue);
      }

      await pumpEventQueue();
      expect(GuestSeedService.demoTestCoinCount, 3);
      expect(emittedCounts.last, 4);

      final latestSnap = await GuestSeedService.getDemoCoinsStream().first;
      expect(latestSnap.docs.first.id, 'demo_user_0');
      expect(latestSnap.docs.first.data()['_demo_user_test'], isTrue);
      expect(latestSnap.docs.first.data().containsKey('is_demo'), isFalse);
      expect(latestSnap.docs.last.id, 'demo_0');
      expect(GuestSeedService.demoCoinCache.length, 4);

      // 4th addition hits cap 3 cleanly
      final fourth = await GuestSeedService.addDemoTestCoin({
        'Year': '1924',
        'Denomination': 'Dollar \$1',
        'Program/Series': 'Peace Dollar',
      });
      expect(fourth, isFalse);

      await broadcastSub.cancel();
    });

    testWidgets('T-DT-2: Offline MeltValueService fallback + live preview + mandatory disclaimer + 0 HTTP calls', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      var httpCalls = 0;
      HttpAuthClient.httpClientOverride = MockClient((_) async {
        httpCalls++;
        return http.Response('{}', 200);
      });

      final sampleCatalog = [
        {
          'nac_code': 'NAC1.US.D1.MORGAN.1921.P',
          'type': 'coin',
          'name': '1921 Morgan Dollar',
          'year': 1921,
          'series': 'Morgan Dollar',
          'denomination': 'Dollar \$1',
          'mint_mark_on_coin': 'P',
          'composition': '0.900 Silver',
          'weight_g': 26.73,
        },
        {
          'nac_code': 'NAC1.US.C25.WASH.1965.P',
          'type': 'coin',
          'name': '1965 Washington Quarter',
          'year': 1965,
          'series': 'Washington Quarter',
          'denomination': 'Quarter \$0.25',
          'mint_mark_on_coin': 'P',
          'composition': 'Copper-Nickel Clad',
          'weight_g': 5.67,
        },
        {
          'nac_code': 'NAC1.US.C1.LINC.1909.P',
          'type': 'coin',
          'name': '1909 Lincoln Cent',
          'year': 1909,
          'series': 'Lincoln Cent',
          'denomination': 'Cent \$0.01',
          'mint_mark_on_coin': 'P',
          'composition': null,
        },
        {
          'nac_code': 'NAC1.US.C1.ND.1800',
          'type': 'coin',
          'name': 'ND Draped Bust',
          'year': 'ND',
          'series': 'Draped Bust',
          'denomination': 'Cent \$0.01',
        },
      ];

      // 1) Offline spotPrices = const {} with silver catalog coin -> Precious Metal + offline fallback, NEVER $0.00 melt
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DemoTryCoinSheet(
              spotPrices: const {},
              catalogLoaderOverride: () async => sampleCatalog,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Minor #5 checks: 4-digit year filter skips ND item; null composition leaves clean subtitle
      expect(find.text('ND Draped Bust'), findsNothing);
      expect(find.text('1909 Lincoln Cent'), findsOneWidget);
      expect(find.text('Cent \$0.01'), findsOneWidget);
      expect(find.textContaining('Cent \$0.01 •'), findsNothing);

      expect(find.textContaining('Precious Metal: Silver'), findsOneWidget);
      expect(find.textContaining('Spot prices offline'), findsOneWidget);
      expect(find.textContaining(r'Est. Melt Value: $0.00'), findsNothing);
      expect(find.textContaining('Preview estimate (melt & catalog data only).'), findsOneWidget);

      // Select base-metal quarter in catalog
      await tester.tap(find.text('1965 Washington Quarter'));
      await tester.pumpAndSettle();
      expect(find.textContaining(r'Face Value: $0.25'), findsOneWidget);

      // 2) Live spotPrices computes exact silver melt ($30 * 0.77344 = $23.20)
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DemoTryCoinSheet(
              key: const ValueKey('live_preview'),
              spotPrices: const {'Silver': 30.0, 'Gold': 2600.0},
              catalogLoaderOverride: () async => sampleCatalog,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining(r'Est. Melt Value: $23.20'), findsOneWidget);
      expect(httpCalls, 0);
    });

    test('T-DT-3: removeDemoTestCoin deletes only demo_user_* and keeps bundled demo_* immutable', () async {
      GuestSeedService.setDemoActiveForTest(true);
      GuestSeedService.setDemoCoinCacheForTest([
        {'Year': '1986', 'Denomination': 'Silver Dollar \$1', 'Program/Series': 'American Silver Eagle'},
      ]);
      await GuestSeedService.addDemoTestCoin({
        'Year': '1921',
        'Denomination': 'Dollar \$1',
        'Program/Series': 'Morgan Dollar',
      });
      expect(GuestSeedService.demoTestCoinCount, 1);

      final bundledRemoved = await GuestSeedService.removeDemoTestCoin('demo_0');
      expect(bundledRemoved, isFalse);
      expect(GuestSeedService.demoCoinCache.length, 2);

      final userRemoved = await GuestSeedService.removeDemoTestCoin('demo_user_0');
      expect(userRemoved, isTrue);
      expect(GuestSeedService.demoTestCoinCount, 0);
      expect(GuestSeedService.demoCoinCache.length, 1);
    });

    test('T-DT-4: SharedPreferences demo_test_coins_v1 survives auth navigation, clears only on Exit Demo', () async {
      GuestSeedService.setDemoActiveForTest(true);
      await GuestSeedService.addDemoTestCoin({
        'Year': '1921',
        'Denomination': 'Dollar \$1',
        'Program/Series': 'Morgan Dollar',
      });
      await GuestSeedService.addDemoTestCoin({
        'Year': '1964',
        'Denomination': 'Half Dollar \$0.50',
        'Program/Series': 'Kennedy Half Dollar',
      });

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('demo_test_coins_v1'), isNotNull);

      // Default deactivate (e.g., user tapped Create Free Account) preserves pending coins
      GuestSeedService.deactivateBrowseDemo();
      await pumpEventQueue();
      expect(GuestSeedService.demoTestCoinCount, 2);
      expect(prefs.getString('demo_test_coins_v1'), isNotNull);

      // Explicit Exit Demo clears both memory and SharedPreferences key
      GuestSeedService.deactivateBrowseDemo(clearTestCoins: true);
      await pumpEventQueue();
      expect(GuestSeedService.demoTestCoinCount, 0);
      expect(prefs.getString('demo_test_coins_v1'), isNull);
    });

    test('T-DT-5: Sanitization + new-account auto migration clears prefs only on commit success & refuses anonymous', () async {
      final sanitized = DemoTestCoinMigration.sanitizeCoinForFirestore(
        {
          '_demo_user_test': true,
          '_demo': true,
          'demo_source': 'user_test',
          'id': 'demo_user_0',
          'is_demo': true,
          'is_demo_cleared': true,
          'locked_pending_upgrade': true,
          'Year': '1921',
          'Program/Series': 'Morgan Dollar',
          'Denomination': 'Dollar \$1',
        },
        createdAtOverride: 'SERVER_TS',
      );
      expect(sanitized.containsKey('_demo_user_test'), isFalse);
      expect(sanitized.containsKey('_demo'), isFalse);
      expect(sanitized.containsKey('demo_source'), isFalse);
      expect(sanitized.containsKey('id'), isFalse);
      expect(sanitized['is_demo_cleared'], isFalse);
      expect(sanitized.containsKey('locked_pending_upgrade'), isFalse);
      expect(sanitized['is_demo'], isFalse);
      expect(sanitized['source'], 'demo_carryover');

      await GuestSeedService.addDemoTestCoin({
        'Year': '1921',
        'Denomination': 'Dollar \$1',
        'Program/Series': 'Morgan Dollar',
      });
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('demo_test_coins_v1'), isNotNull);

      // Minor #4: Simulate page reload wiping memory while prefs survive
      GuestSeedService.clearInMemoryTestCoinsOnlyForTest();
      expect(GuestSeedService.demoTestCoinCount, 0);

      // Anonymous token executes 0 writes
      var writes = 0;
      final anonRes = await DemoTestCoinMigration.handlePostAuth(
        isAnonymous: true,
        coinsPath: 'users/anon_1/coins',
        existingCountLoader: () async => 0,
        batchWriter: (_) async => writes++,
      );
      expect(anonRes.migratedCount, 0);
      expect(writes, 0);
      expect(prefs.getString('demo_test_coins_v1'), isNotNull);

      // Failed commit keeps demo_test_coins_v1 intact (hydrated from prefs!)
      final failRes = await DemoTestCoinMigration.handlePostAuth(
        isAnonymous: false,
        coinsPath: 'users/real@example.com/coins',
        existingCountLoader: () async => 0,
        batchWriter: (_) async => throw Exception('offline'),
        force: true,
      );
      expect(failRes.error, isNotNull);
      expect(failRes.migratedCount, 0);
      expect(prefs.getString('demo_test_coins_v1'), isNotNull);
      expect(GuestSeedService.demoTestCoinCount, 1);

      // Successful commit writes sanitized list and clears demo_test_coins_v1
      List<Map<String, dynamic>>? committed;
      final okRes = await DemoTestCoinMigration.handlePostAuth(
        isAnonymous: false,
        coinsPath: 'users/real@example.com/coins',
        existingCountLoader: () async => 0,
        batchWriter: (rows) async {
          committed = rows;
        },
        force: true,
      );
      expect(okRes.error, isNull);
      expect(okRes.migratedCount, 1);
      expect(DemoTestCoinMigration.lastAutoMigratedCount.value, 1);
      expect(committed, hasLength(1));
      expect(committed!.single['is_demo'], isFalse);
      expect(committed!.single['is_demo_cleared'], isFalse);
      expect(committed!.single.containsKey('_demo_user_test'), isFalse);
      expect(GuestSeedService.demoTestCoinCount, 0);
      expect(prefs.getString('demo_test_coins_v1'), isNull);
    });

    testWidgets('T-DT-5b: Empty-vault auto-migration notice renders SnackBar on both desktop and mobile BaseLayout', (tester) async {
      DemoTestCoinMigration.lastAutoMigratedCount.value = 2;
      tester.view.physicalSize = const Size(1280, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        MaterialApp(
          home: BaseLayout(
            isDemoMode: false,
            testSkipFirebase: true,
            testRouteBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Saved 2 test coin(s) to your new Free Vault.'), findsOneWidget);
      expect(DemoTestCoinMigration.lastAutoMigratedCount.value, 0);

      // Mobile viewport check (< 900 triggers phone scaffold cleanly under Ahem font)
      DemoTestCoinMigration.lastAutoMigratedCount.value = 1;
      tester.view.physicalSize = const Size(480, 844);
      await tester.pumpWidget(
        MaterialApp(
          key: const ValueKey('mobile_notice'),
          home: BaseLayout(
            isDemoMode: false,
            testSkipFirebase: true,
            testRouteBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Saved 1 test coin(s) to your new Free Vault.'), findsOneWidget);
    });

    test('T-DT-6: Existing vault (existingCount > 0) makes 0 auto-writes until user confirms and enforces Free cap', () async {
      await GuestSeedService.addDemoTestCoin({
        'Year': '1921',
        'Denomination': 'Dollar \$1',
        'Program/Series': 'Morgan Dollar',
      });

      var autoWrites = 0;
      final res = await DemoTestCoinMigration.handlePostAuth(
        isAnonymous: false,
        coinsPath: 'users/existing@example.com/coins',
        existingCountLoader: () async => 4,
        batchWriter: (_) async => autoWrites++,
      );
      expect(autoWrites, 0);
      expect(res.migratedCount, 0);
      expect(res.promptNeeded, isTrue);
      expect(DemoTestCoinMigration.pendingConfirmationCoins.value.length, 1);

      // Free-tier 10-coin limit guard blocks write when vault already at 10
      var blockedWrites = 0;
      final capBlocked = await DemoTestCoinMigration.confirmSavePending(
        isAnonymousOverride: false,
        coinsPathOverride: 'users/existing@example.com/coins',
        totalCountLoader: () async => 10,
        isFreeTierLoader: () async => true,
        batchWriter: (_) async => blockedWrites++,
      );
      expect(blockedWrites, 0);
      expect(capBlocked.migratedCount, 0);
      expect(capBlocked.promptNeeded, isTrue);
      expect(capBlocked.error, contains('Free vault limit (10 items)'));
      expect(DemoTestCoinMigration.pendingConfirmationCoins.value.length, 1);

      List<Map<String, dynamic>>? confirmedRows;
      final confirmRes = await DemoTestCoinMigration.confirmSavePending(
        isAnonymousOverride: false,
        coinsPathOverride: 'users/existing@example.com/coins',
        totalCountLoader: () async => 4,
        isFreeTierLoader: () async => true,
        batchWriter: (rows) async => confirmedRows = rows,
      );
      expect(confirmRes.migratedCount, 1);
      expect(confirmedRows?.single['is_demo'], isFalse);
      expect(confirmedRows?.single['is_demo_cleared'], isFalse);
      expect(DemoTestCoinMigration.pendingConfirmationCoins.value, isEmpty);
      expect(GuestSeedService.demoTestCoinCount, 0);
    });

    testWidgets('T-DT-7 (P10 Display Scan): Demo UI live banner reactivity, 3/3 cap sheet, and FAQ contain zero Guest strings or raw internals', (tester) async {
      tester.view.physicalSize = const Size(1280, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      GuestSeedService.setDemoActiveForTest(true);

      // 1) Demo BaseLayout banner starts at 0/3 and updates reactively on addDemoTestCoin (Minor #3)
      await tester.pumpWidget(
        MaterialApp(
          home: BaseLayout(
            isDemoMode: true,
            testSkipFirebase: true,
            testRouteBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));

      expect(find.byKey(const Key('demo_banner_try_coin_btn')), findsOneWidget);
      expect(find.text('Test Your Coin'), findsOneWidget);

      for (var i = 0; i < 3; i++) {
        await GuestSeedService.addDemoTestCoin({
          'Year': '${1921 + i}',
          'Denomination': 'Dollar \$1',
          'Program/Series': 'Morgan Dollar',
        });
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));

      expect(find.textContaining('Test Your Coin (3/3)'), findsOneWidget);
      expect(find.textContaining('Save / Create Account'), findsOneWidget);

      // 2) 3/3 Cap modal CTA
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DemoTryCoinSheet(
              spotPrices: const {},
              catalogLoaderOverride: () async => const [],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('demo_test_limit_signup_btn')), findsOneWidget);
      expect(find.textContaining('3 of 3 free test coins used'), findsOneWidget);

      // 3) FAQ screen
      await tester.pumpWidget(
        const MaterialApp(
          home: PublicInfoShell(targetRoute: '/faq'),
        ),
      );
      await tester.pumpAndSettle();

      final texts = tester
          .widgetList<Text>(find.byType(Text))
          .map((w) => w.data ?? '')
          .where((s) => s.isNotEmpty)
          .join('\n');

      for (final forbidden in ['Guest', 'guest', 'Exit Guest', '30 days', '_demo_user_test', 'demo_user_0']) {
        expect(texts.contains(forbidden), isFalse, reason: 'Found forbidden string "$forbidden" in UI');
      }
      expect(find.text('5. Does the Demo Vault save my coins?'), findsOneWidget);
    });
  });
}
