import 'package:firebase_core/firebase_core.dart';
// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/screens/my_collection_screen.dart';
import 'package:numista_ai/services/guest_seed_service.dart';
import 'package:numista_ai/utils/collection_search_filter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupFirebaseCoreMocks();

  setUpAll(() async {
    await Firebase.initializeApp();
  });

  group('CollectionSearchFilter — Retailer Item No., SKU, mint_product_id, Invoice #', () {
    test('matches canonical and legacy retailer item number keys, SKU, mint_product_id, and invoice #', () {
      final canonicalItem = {
        'Year': '2026',
        'Denomination': 'Dollar',
        'Retailer Item No.': '26XF-01',
        'Retailer Invoice #': 'INV-99012',
        'Retailer/Dealer': 'US Mint Direct',
      };
      final legacySnake = {
        'year': '2025',
        'denomination': 'Half Dollar',
        'retailer_item_num': 'APX-44120',
        'invoice_number': 'ORD-7711',
      };
      final legacyCamel = {
        'Year': '2024',
        'Denomination': 'Quarter Dollar',
        'item_number': 'JM-8821',
        'retailerItemNo': 'RET-3309',
        'sku': 'SKU-USM-24W',
        'mint_product_id': '24XE',
        'Personal Notes I': 'Box A4-12 special strike',
      };

      expect(CollectionSearchFilter.matchesSearchQuery(canonicalItem, '26XF-01'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(canonicalItem, '26xf01'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(canonicalItem, '#26XF-01'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(canonicalItem, 'INV-99012'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(canonicalItem, 'us mint direct'), isTrue);

      expect(CollectionSearchFilter.matchesSearchQuery(legacySnake, 'APX-44120'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(legacySnake, 'apx44120'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(legacySnake, 'ORD-7711'), isTrue);

      expect(CollectionSearchFilter.matchesSearchQuery(legacyCamel, 'JM-8821'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(legacyCamel, 'RET-3309'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(legacyCamel, 'SKU-USM-24W'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(legacyCamel, '24XE'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(legacyCamel, 'A4-12'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(legacyCamel, '26XF-01'), isFalse);
    });
  });

  group('CollectionSearchFilter — NGC, PCGS, ANACS, CACG Certification Numbers', () {
    test('NGC cert lookup is bidirectional with hyphens and supports service inference', () {
      final ngcCompact = {
        'Year': '1883',
        'Mint Mark': 'O',
        'Denomination': 'Dollar',
        'Program/Series': 'Morgan Dollar',
        'Certification Number': '8321797003',
        // Blank Grading Service: inferred from format or matched directly
      };
      final ngcHyphenated = {
        'Year': '1883',
        'Mint Mark': 'CC',
        'Denomination': 'Dollar',
        'Program/Series': 'Morgan Dollar',
        'Grading Service': 'NGC',
        'Certification Number': '8321797-003',
      };

      expect(CollectionSearchFilter.matchesSearchQuery(ngcCompact, '8321797-003'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(ngcCompact, '8321797003'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(ngcHyphenated, '8321797003'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(ngcHyphenated, '8321797-003'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(ngcHyphenated, '8321797'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(ngcHyphenated, 'NGC 8321797'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(ngcHyphenated, 'PCGS 8321797'), isFalse);
    });

    test('PCGS cert lookup is bidirectional across barcode slash format', () {
      final pcgsPlain = {
        'Year': '1921',
        'Mint Mark': 'S',
        'Denomination': 'Dollar',
        'Program/Series': 'Morgan Dollar',
        'Grading Service': 'PCGS',
        'Certification Number': '53652580',
      };
      final pcgsBarcode = {
        'Year': '1921',
        'Mint Mark': 'D',
        'Denomination': 'Dollar',
        'Program/Series': 'Morgan Dollar',
        'Grading Service': 'PCGS',
        'cert_number': '986403.70/53652580',
      };

      expect(CollectionSearchFilter.matchesSearchQuery(pcgsPlain, '986403.70/53652580'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(pcgsPlain, '53652580'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(pcgsBarcode, '53652580'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(pcgsBarcode, '986403.70/53652580'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(pcgsBarcode, 'PCGS 53652580'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(pcgsBarcode, 'NGC 53652580'), isFalse);
    });

    test('ANACS and CACG cert lookup across canonical and legacy keys', () {
      final anacsCoin = {
        'Year': '1883',
        'Denomination': 'Five Cents',
        'Grading Service': 'ANACS',
        'Grading Cert #': 'AN-1234567',
      };
      final cacgCoin = {
        'Year': '1883',
        'Denomination': 'Dollar',
        'Grading Service': 'CACG',
        'Cert #': '99887766',
      };

      expect(CollectionSearchFilter.matchesSearchQuery(anacsCoin, 'ANACS 1234567'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(anacsCoin, '1234567'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(anacsCoin, 'CACG 1234567'), isFalse);

      expect(CollectionSearchFilter.matchesSearchQuery(cacgCoin, 'CACG 99887766'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(cacgCoin, '99887766'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(cacgCoin, 'NGC 99887766'), isFalse);
    });
  });

  group('CollectionSearchFilter — Multi-Word AND & Strict Mint Mark Precision', () {
    final morganO = {
      'Year': '1883',
      'Mint Mark': 'O',
      'Denomination': 'Dollar',
      'Program/Series': 'Morgan Dollar',
      'Country': 'United States',
    };
    final morganCC = {
      'Year': '1883',
      'Mint Mark': 'CC',
      'Denomination': 'Dollar',
      'Program/Series': 'Morgan Dollar',
      'Country': 'United States',
    };
    final morganS = {
      'Year': '1883',
      'Mint Mark': 'S',
      'Denomination': 'Dollar',
      'Program/Series': 'Morgan Dollar',
      'Country': 'United States',
    };
    final morganPhillyNmm = {
      'Year': '1883',
      'Mint Mark': '',
      'Denomination': 'Dollar',
      'Program/Series': 'Morgan Dollar',
      'Country': 'United States',
    };
    final nickelCC = {
      'Year': '1883',
      'Mint Mark': 'CC',
      'Denomination': 'Five Cents',
      'Program/Series': 'Liberty Head Nickel',
      'Country': 'United States',
    };
    final centNmm = {
      'Year': '1883',
      'Mint Mark': '',
      'Denomination': 'Cent',
      'Program/Series': 'Indian Head Cent',
      'Country': 'United States',
    };

    test('"1883 O" matches ONLY 1883-O (does not false-match Morgan/Dollar)', () {
      expect(CollectionSearchFilter.matchesSearchQuery(morganO, '1883 O'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(morganO, '1883-O'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(morganCC, '1883 O'), isFalse);
      expect(CollectionSearchFilter.matchesSearchQuery(morganS, '1883 O'), isFalse);
      expect(CollectionSearchFilter.matchesSearchQuery(morganPhillyNmm, '1883 O'), isFalse);
    });

    test('"1883-CC Morgan" matches ONLY 1883-CC Morgan Dollar', () {
      expect(CollectionSearchFilter.matchesSearchQuery(morganCC, '1883-CC Morgan'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(morganCC, '1883 CC Morgan'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(morganO, '1883-CC Morgan'), isFalse);
      expect(CollectionSearchFilter.matchesSearchQuery(nickelCC, '1883-CC Morgan'), isFalse);
    });

    test('"1883 P" matches pre-1980 Philadelphia NMM while "1883 NMM" matches only NMM', () {
      expect(CollectionSearchFilter.matchesSearchQuery(morganPhillyNmm, '1883 P'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(morganPhillyNmm, '1883 NMM'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(morganO, '1883 P'), isFalse);
      expect(CollectionSearchFilter.matchesSearchQuery(morganCC, '1883 NMM'), isFalse);
    });

    test('colloquial denominations match exact canonical denomination only', () {
      expect(CollectionSearchFilter.matchesSearchQuery(centNmm, '1883 penny'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(nickelCC, '1883 penny'), isFalse);
      expect(CollectionSearchFilter.matchesSearchQuery(nickelCC, '1883 nickel'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(centNmm, '1883 nickel'), isFalse);
    });
  });

  group('CollectionSearchFilter — Mint Mark & Denomination Filter Resolvers', () {
    test('resolves NMM, O, CC and normalizes Dollar variants', () {
      final philly = {
        'Year': '1883',
        'Mint Mark': 'None',
        'Denomination': 'One Dollar',
        'Country': 'United States',
      };
      final newOrleans = {
        'Year': '1883',
        'Mint Mark': 'O',
        'Denomination': 'Silver Dollar',
        'Country': 'United States',
      };
      final dollarSign = {
        'Year': '1883',
        'Mint Mark': 'S',
        'Denomination': r'$1',
        'Country': 'United States',
      };

      expect(CollectionSearchFilter.resolveMintMarkKey(philly), 'NMM');
      expect(CollectionSearchFilter.matchesMintMark(philly, 'NMM'), isTrue);
      expect(CollectionSearchFilter.matchesMintMark(newOrleans, 'O'), isTrue);
      expect(CollectionSearchFilter.matchesMintMark(newOrleans, 'NMM'), isFalse);

      expect(CollectionSearchFilter.resolveDenominationKey(philly), 'Dollar');
      expect(CollectionSearchFilter.resolveDenominationKey(newOrleans), 'Dollar');
      expect(CollectionSearchFilter.resolveDenominationKey(dollarSign), 'Dollar');
      expect(CollectionSearchFilter.matchesDenomination(philly, 'Dollar'), isTrue);
      expect(CollectionSearchFilter.matchesDenomination(newOrleans, 'Dollar'), isTrue);
      expect(CollectionSearchFilter.matchesDenomination(dollarSign, 'Dollar'), isTrue);
    });
  });

  group('MyCollectionScreen Widget Tests — Search, Dropdowns, Match Count & Clear Filters', () {
    List<DemoDocumentSnapshot> buildInventoryFixtureDocs() => [
          DemoDocumentSnapshot('coin_1883_o_ngc', {
            'Country': 'United States',
            'Year': '1883',
            'Mint Mark': 'O',
            'Denomination': 'Dollar',
            'Program/Series': 'Morgan Dollar',
            'Condition': 'MS64',
            'Grading Service': 'NGC',
            'Certification Number': '8321797003',
            'Retailer Item No.': 'INV-1883O-01',
            'item_type': 'coin',
          }),
          DemoDocumentSnapshot('coin_1883_cc_pcgs', {
            'Country': 'United States',
            'Year': '1883',
            'Mint Mark': 'CC',
            'Denomination': 'One Dollar',
            'Program/Series': 'Morgan Dollar',
            'Condition': 'MS63',
            'Grading Service': 'PCGS',
            'Certification Number': '986403.70/53652580',
            'Retailer Item No.': 'APX-1883CC',
            'item_type': 'coin',
          }),
          DemoDocumentSnapshot('coin_1883_nmm_cent', {
            'Country': 'United States',
            'Year': '1883',
            'Mint Mark': '',
            'Denomination': 'Cent',
            'Program/Series': 'Indian Head Cent',
            'Condition': 'XF45',
            'Retailer Item No.': '26XF-01',
            'sku': 'SKU-IHC-1883',
            'item_type': 'coin',
          }),
          DemoDocumentSnapshot('coin_1921_s_dollar', {
            'Country': 'United States',
            'Year': '1921',
            'Mint Mark': 'S',
            'Denomination': 'Dollar',
            'Program/Series': 'Morgan Dollar',
            'Condition': 'AU58',
            'Retailer Item No.': 'RET-1921S',
            'item_type': 'coin',
          }),
        ];

    Future<void> pumpFrames(WidgetTester tester) async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 250));
    }

    Future<void> pumpCollection(
      WidgetTester tester, {
      Size size = const Size(1280, 900),
      void Function(String)? onNavigate,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: MyCollectionScreen(
            initialTab: 'Coins',
            initialDocsForTest: buildInventoryFixtureDocs(),
            holdCountsForTest: true,
            onNavigate: onNavigate,
          ),
        ),
      );
      await pumpFrames(tester);
    }

    testWidgets('cert number search, retailer item search, dropdown filters, match count & Clear Filters', (tester) async {
      await pumpCollection(tester);

      // Baseline match count: 4 coins
      final matchCountFinder = find.byKey(const Key('collection_match_count'));
      expect(matchCountFinder, findsOneWidget);
      expect(
        find.descendant(of: matchCountFinder, matching: find.text('4 coins')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('collection_clear_filters_button')), findsNothing);

      // 1. Search by hyphenated NGC cert -> finds stored 8321797003
      await tester.enterText(find.byType(TextField), '8321797-003');
      await pumpFrames(tester);
      expect(find.text('Showing 1 of 4'), findsOneWidget);
      expect(find.text('1883O Morgan Dollar'), findsOneWidget);
      expect(find.byKey(const Key('collection_clear_filters_button')), findsOneWidget);

      // Clear Filters resets everything
      await tester.tap(find.byKey(const Key('collection_clear_filters_button')));
      await pumpFrames(tester);
      expect(
        find.descendant(of: matchCountFinder, matching: find.text('4 coins')),
        findsOneWidget,
      );

      // 2. Search by retailer item number (hyphen-insensitive)
      await tester.enterText(find.byType(TextField), '26XF01');
      await pumpFrames(tester);
      expect(find.text('Showing 1 of 4'), findsOneWidget);
      expect(find.text('1883 Indian Head Cent'), findsOneWidget);

      await tester.tap(find.byKey(const Key('collection_clear_filters_button')));
      await pumpFrames(tester);

      // 3. Year 1883 + Mint Mark O + Denomination Dollar dropdown filters
      await tester.enterText(find.byType(TextField), '1883');
      await pumpFrames(tester);
      expect(find.text('Showing 3 of 4'), findsOneWidget);

      await tester.tap(find.byKey(const Key('collection_mint_mark_filter')));
      await pumpFrames(tester);
      await tester.tap(find.text('O — New Orleans').last);
      await pumpFrames(tester);
      expect(find.text('Showing 1 of 4'), findsOneWidget);
      expect(find.text('1883O Morgan Dollar'), findsOneWidget);

      await tester.tap(find.byKey(const Key('collection_denomination_filter')));
      await pumpFrames(tester);
      await tester.tap(find.text('Dollar').last);
      await pumpFrames(tester);
      expect(find.text('Showing 1 of 4'), findsOneWidget);

      // Verify NMM (No Mint Mark) filter option works cleanly
      await tester.tap(find.byKey(const Key('collection_clear_filters_button')));
      await pumpFrames(tester);
      await tester.tap(find.byKey(const Key('collection_mint_mark_filter')));
      await pumpFrames(tester);
      await tester.tap(find.text('No Mint Mark (NMM)').last);
      await pumpFrames(tester);
      expect(find.text('Showing 1 of 4'), findsOneWidget);
      expect(find.text('1883 Indian Head Cent'), findsOneWidget);
    });

    testWidgets('390x844 mobile layout renders full-width search, unclipped AI Reference Search, and filters with zero overflow', (tester) async {
      await pumpCollection(
        tester,
        size: const Size(390, 844),
        onNavigate: (_) {},
      );
      expect(tester.takeException(), isNull);

      final searchRect = tester.getRect(find.byType(TextField));
      expect(searchRect.width, greaterThanOrEqualTo(300));

      final aiBtnFinder = find.text('AI Reference Search');
      expect(aiBtnFinder, findsOneWidget);
      expect(tester.getTopRight(aiBtnFinder).dx, lessThanOrEqualTo(390.0));

      expect(find.byKey(const Key('collection_mint_mark_filter')), findsOneWidget);
      expect(find.byKey(const Key('collection_denomination_filter')), findsOneWidget);
      expect(find.byKey(const Key('collection_match_count')), findsOneWidget);
    });
  });
}
