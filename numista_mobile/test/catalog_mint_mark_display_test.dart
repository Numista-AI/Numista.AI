import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/screens/catalog/catalog_browse_screen.dart';
import 'package:numista_ai/screens/unified_coin_detail_screen.dart'
    show UnifiedDetailsGate;
import 'package:numista_ai/services/catalog/catalog_asset_loader.dart';
import 'package:numista_ai/utils/mint_helpers.dart';

List<Map<String, dynamic>> _loadAllBundledShardedRows() {
  final manifestFile = File('assets/catalog/catalog_manifest_v1.json');
  expect(manifestFile.existsSync(), isTrue, reason: 'Bundled catalog manifest must exist');
  final manifest = jsonDecode(manifestFile.readAsStringSync()) as Map<String, dynamic>;
  final chunks = manifest['chunks'] as List<dynamic>;
  final rows = <Map<String, dynamic>>[];
  for (final rawChunk in chunks) {
    final chunkMap = rawChunk as Map<String, dynamic>;
    final relPath = chunkMap['path'] as String;
    final chunkFile = File('assets/catalog/$relPath');
    expect(chunkFile.existsSync(), isTrue, reason: 'Missing chunk $relPath');
    final decoded = jsonDecode(chunkFile.readAsStringSync()) as List<dynamic>;
    for (final entry in decoded) {
      rows.add(Map<String, dynamic>.from(entry as Map));
    }
  }
  return rows;
}

String _csvEscape(String value) {
  if (value.contains(',') || value.contains('"') || value.contains('\n') || value.contains('\r')) {
    return '"${value.replaceAll('"', '""')}"';
  }
  return value;
}

final Map<String, ByteData> _realDiskAssetCache = <String, ByteData>{};

void _installFastRealDiskAssetHandler() {
  final emptyManifestBin =
      const StandardMessageCodec().encodeMessage(<Object?, Object?>{})!;
  final emptyJsonObj = ByteData.sublistView(Uint8List.fromList(utf8.encode('{}')));
  final emptyJsonArr = ByteData.sublistView(Uint8List.fromList(utf8.encode('[]')));

  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMessageHandler('flutter/assets', (ByteData? message) async {
    if (message == null) return null;
    final key = utf8.decode(
      message.buffer.asUint8List(message.offsetInBytes, message.lengthInBytes),
    );
    if (key == 'AssetManifest.bin') return emptyManifestBin;
    if (key == 'AssetManifest.json') return emptyJsonObj;
    if (key == 'FontManifest.json') return emptyJsonArr;
    final cached = _realDiskAssetCache[key];
    if (cached != null) return cached;
    final file = File(key);
    if (!file.existsSync()) return null;
    final bytes = file.readAsBytesSync();
    final data = ByteData.sublistView(Uint8List.fromList(bytes));
    _realDiskAssetCache[key] = data;
    return data;
  });
}

Future<void> _pumpCatalogModal(WidgetTester tester, String nacCode) async {
  tester.view.physicalSize = const Size(1280, 960);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);

  _installFastRealDiskAssetHandler();
  rootBundle.clear();
  CatalogAssetLoader.instance.resetForTesting();
  UnifiedDetailsGate.debugReset();

  await tester.pumpWidget(
    MaterialApp(
      key: ValueKey<String>('app_$nacCode'),
      home: CatalogBrowseScreen(
        key: ValueKey<String>(nacCode),
        initialQuery: nacCode,
        initialNacCode: nacCode,
      ),
    ),
  );

  for (var i = 0; i < 40; i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    if (find.byKey(const Key('catalog_modal_add_wishlist_button')).evaluate().isNotEmpty) {
      break;
    }
  }
  await tester.pump(const Duration(milliseconds: 100));
  expect(
    find.byKey(const Key('catalog_modal_add_wishlist_button')),
    findsOneWidget,
    reason: 'Expected detail modal to open for $nacCode',
  );
}

void main() {
  group('catalogMarkIsHistoricallyPlausible (M1, m-v11-1 / MUSE-1, MUSE-2)', () {
    test('Philadelphia P windows: cents only 2017, 1979 only 1D SBA, 1942-45 5C war nickels', () {
      // Cents (1C): only 2017 carries P
      expect(catalogMarkIsHistoricallyPlausible('P', 1943, 'NAC1.CN.US.1C.LINCOLNCEN.1943.P.BASE.2'), isFalse);
      expect(catalogMarkIsHistoricallyPlausible('P', 1982, 'NAC1.CN.US.1C.LINCOLNCEN.1982.P.BASE.T'), isFalse);
      expect(catalogMarkIsHistoricallyPlausible('P', 2009, 'NAC1.CN.US.1C.LINCOLNCEN.2009.P.LINCOLNBIC.Z'), isFalse);
      expect(catalogMarkIsHistoricallyPlausible('P', 2010, 'NAC1.CN.US.1C.LINCOLNCEN.2010.P.BASE.A'), isFalse);
      expect(catalogMarkIsHistoricallyPlausible('P', 2017, 'NAC1.CN.US.1C.LINCOLNHEA.2017.P.BASE.T'), isTrue);

      // 1979: P only on 1D SBA dollar, not 25C/10C/50C
      expect(catalogMarkIsHistoricallyPlausible('P', 1979, 'NAC1.CN.US.25C.WASHINGTON.1979.P.BASE.0'), isFalse);
      expect(catalogMarkIsHistoricallyPlausible('P', 1979, 'NAC1.CN.US.1D.SUSANBANTH.1979.P.BASE.2'), isTrue);

      // Pre-1979 non-war-nickels rejected; 1942-45 5C war nickels preserved; 1980+ non-1C preserved
      expect(catalogMarkIsHistoricallyPlausible('P', 1978, 'NAC1.CN.US.10C.ROOSEVELTD.1978.P.BASE.0'), isFalse);
      expect(catalogMarkIsHistoricallyPlausible('P', 1980, 'NAC1.CN.US.10C.ROOSEVELTD.1980.P.BASE.V'), isTrue);
      expect(catalogMarkIsHistoricallyPlausible('P', 1942, 'NAC1.CN.US.5C.JEFFERSONW.1942.P.BASE.1'), isTrue);
      expect(catalogMarkIsHistoricallyPlausible('P', 1945, 'NAC1.CN.US.5C.JEFFERSONN.1945.P.BASE.0'), isTrue);
      expect(catalogMarkIsHistoricallyPlausible('P', 1942, 'NAC1.CN.US.50C.LIBERTYWAL.1942.P.BASE.Y'), isFalse);
      expect(catalogMarkIsHistoricallyPlausible('P', 1945, 'NAC1.CN.US.50C.LIBERTYWAL.1945.P.BASE.E'), isFalse);
    });

    test('Branch mint exact operating windows & closure holes (MUSE-2)', () {
      // Denver (D): 1906+
      expect(catalogMarkIsHistoricallyPlausible('D', 1905, 'NAC1.CN.US.25C.BARBERSILV.1905.D.BASE.0'), isFalse);
      expect(catalogMarkIsHistoricallyPlausible('D', 1906, 'NAC1.CN.US.25C.BARBERSILV.1906.D.BASE.0'), isTrue);

      // New Orleans (O): 1838-1861 and 1879-1909 (closed 1862-1878)
      expect(catalogMarkIsHistoricallyPlausible('O', 1837, 'NAC1.CN.US.10C.SEATEDLIBE.1837.O.BASE.0'), isFalse);
      expect(catalogMarkIsHistoricallyPlausible('O', 1838, 'NAC1.CN.US.10C.SEATEDLIBE.1838.O.BASE.0'), isTrue);
      expect(catalogMarkIsHistoricallyPlausible('O', 1861, 'NAC1.CN.US.50C.SEATEDLIBE.1861.O.BASE.0'), isTrue);
      expect(catalogMarkIsHistoricallyPlausible('O', 1870, 'NAC1.CN.US.50C.SEATEDLIBE.1870.O.BASE.0'), isFalse);
      expect(catalogMarkIsHistoricallyPlausible('O', 1879, 'NAC1.CN.US.1D.MORGANSILV.1879.O.BASE.0'), isTrue);
      expect(catalogMarkIsHistoricallyPlausible('O', 1909, 'NAC1.CN.US.25C.BARBERSILV.1909.O.BASE.0'), isTrue);
      expect(catalogMarkIsHistoricallyPlausible('O', 1910, 'NAC1.CN.US.25C.BARBERSILV.1910.O.BASE.0'), isFalse);

      // Carson City (CC): 1870-1885 and 1889-1893 (closed 1886-1888)
      expect(catalogMarkIsHistoricallyPlausible('CC', 1869, 'NAC1.CN.US.1D.SEATEDLIBE.1869.CC.BASE.0'), isFalse);
      expect(catalogMarkIsHistoricallyPlausible('CC', 1870, 'NAC1.CN.US.1D.SEATEDLIBE.1870.CC.BASE.0'), isTrue);
      expect(catalogMarkIsHistoricallyPlausible('CC', 1885, 'NAC1.CN.US.1D.MORGANSILV.1885.CC.BASE.0'), isTrue);
      expect(catalogMarkIsHistoricallyPlausible('CC', 1887, 'NAC1.CN.US.1D.MORGANSILV.1887.CC.BASE.0'), isFalse);
      expect(catalogMarkIsHistoricallyPlausible('CC', 1889, 'NAC1.CN.US.1D.MORGANSILV.1889.CC.BASE.0'), isTrue);
      expect(catalogMarkIsHistoricallyPlausible('CC', 1893, 'NAC1.CN.US.1D.MORGANSILV.1893.CC.BASE.0'), isTrue);
      expect(catalogMarkIsHistoricallyPlausible('CC', 1894, 'NAC1.CN.US.1D.MORGANSILV.1894.CC.BASE.0'), isFalse);

      // San Francisco (S): 1854+ excluding 1956-1967 closure
      expect(catalogMarkIsHistoricallyPlausible('S', 1853, 'NAC1.CN.US.GD20.LIBERTYHEA.1853.S.BASE.0'), isFalse);
      expect(catalogMarkIsHistoricallyPlausible('S', 1854, 'NAC1.CN.US.GD20.LIBERTYHEA.1854.S.BASE.0'), isTrue);
      expect(catalogMarkIsHistoricallyPlausible('S', 1955, 'NAC1.CN.US.1C.LINCOLNCEN.1955.S.BASE.0'), isTrue);
      expect(catalogMarkIsHistoricallyPlausible('S', 1960, 'NAC1.CN.US.1C.LINCOLNCEN.1960.S.BASE.0'), isFalse);
      expect(catalogMarkIsHistoricallyPlausible('S', 1968, 'NAC1.CN.US.1C.LINCOLNCEN.1968.S.BASE.0'), isTrue);

      // Charlotte (C) & Dahlonega (DD): 1838-1861
      expect(catalogMarkIsHistoricallyPlausible('C', 1837, 'NAC1.CN.US.GD2H.CLASSICHEA.1837.C.BASE.0'), isFalse);
      expect(catalogMarkIsHistoricallyPlausible('C', 1838, 'NAC1.CN.US.GD2H.CLASSICHEA.1838.C.BASE.0'), isTrue);
      expect(catalogMarkIsHistoricallyPlausible('DD', 1861, 'NAC1.CN.US.GD5.LIBHEADNM.1861.DD.BASE.0'), isTrue);
      expect(catalogMarkIsHistoricallyPlausible('DD', 1862, 'NAC1.CN.US.GD5.LIBHEADNM.1862.DD.BASE.0'), isFalse);

      // West Point (W): 1984+; Manila (PH): 1920-1941
      expect(catalogMarkIsHistoricallyPlausible('W', 1983, 'NAC1.CN.US.GD10.OLYMPIC.1983.W.BASE.0'), isFalse);
      expect(catalogMarkIsHistoricallyPlausible('W', 1984, 'NAC1.CN.US.GD10.OLYMPIC.1984.W.BASE.0'), isTrue);
      expect(catalogMarkIsHistoricallyPlausible('PH', 1919, 'NAC1.CN.US.10C.USPHIL.1919.PH.BASE.0'), isFalse);
      expect(catalogMarkIsHistoricallyPlausible('PH', 1920, 'NAC1.CN.US.10C.USPHIL.1920.PH.BASE.N'), isTrue);
      expect(catalogMarkIsHistoricallyPlausible('PH', 1941, 'NAC1.CN.US.10C.USPHIL.1941.PH.BASE.0'), isTrue);
      expect(catalogMarkIsHistoricallyPlausible('PH', 1942, 'NAC1.CN.US.10C.USPHIL.1942.PH.BASE.0'), isFalse);
    });
  });

  group('formatCatalogMintMarkDisplay (m1, m4, Muse n3)', () {
    test('strict P1 and P5 pass-through rejects boolean/dirty strings and aliases', () {
      // P1: clean explicit mint_mark passes through uppercased
      expect(formatCatalogMintMarkDisplay({'mint_mark': 'cc'}), equals('CC'));
      // P1 filters NMM aliases/placeholders and falls through to mint_mark_on_coin
      expect(
        formatCatalogMintMarkDisplay({
          'mint_mark': 'nmm',
          'mint_mark_on_coin': false,
        }),
        equals('NMM'),
      );
      expect(
        formatCatalogMintMarkDisplay({
          'mint_mark': 'nmm',
          'mint_facility': 'Philadelphia Mint',
          'mint_mark_on_coin': false,
        }),
        equals('NMM (P)'),
      );
      expect(
        formatCatalogMintMarkDisplay({
          'mint_mark': 'Philadelphia',
          'mint_mark_on_coin': null,
        }),
        isNull,
      );
      expect(
        formatCatalogMintMarkDisplay({
          'mint_mark': 'true',
          'mint_mark_on_coin': null,
        }),
        isNull,
      );

      // P5: strict regex rejects yes/no/0/1/xyz, accepts only ^(P|D|S|O|CC|W|C|M)$
      for (final bad in const ['yes', 'no', '0', '1', 'xyz', 'none', 'NMM']) {
        expect(
          formatCatalogMintMarkDisplay({'mint_mark_on_coin': bad}),
          isNull,
          reason: 'P5 must reject $bad',
        );
      }
      for (final ok in const ['p', 'D', 's', 'O', 'cc', 'W', 'C', 'm']) {
        expect(
          formatCatalogMintMarkDisplay({'mint_mark_on_coin': ok}),
          equals(ok.toUpperCase()),
        );
      }

      // P2: null returns null (row hidden, never NMM)
      expect(formatCatalogMintMarkDisplay({'mint_mark_on_coin': null}), isNull);

      // P3/P4: string 'false' -> 'NMM' without facility, 'NMM (P)' with Philadelphia;
      // Muse n3 keeps DD/PH suffixes; plausibility guard returns 'NMM (P)' for implausible P.
      expect(
        formatCatalogMintMarkDisplay({'mint_mark_on_coin': 'FALSE'}),
        equals('NMM'),
      );
      expect(
        formatCatalogMintMarkDisplay({
          'nac_code': 'NAC1.CN.US.1D.MORGANDOLL.2026.W.26XE.1',
          'mint_facility': 'West Point Mint',
          'mint_mark_on_coin': false,
        }),
        equals('NMM (W)'),
      );
      expect(
        formatCatalogMintMarkDisplay({
          'nac_code': 'NAC1.CN.US.1C.LINCOLNCEN.1990.S.PRFNOS.1',
          'mint_facility': 'San Francisco',
          'mint_mark_on_coin': false,
        }),
        equals('NMM (S)'),
      );
      expect(
        formatCatalogMintMarkDisplay({
          'nac_code': 'NAC1.CN.US.1C.CSACENT.1861.XX.BASE.P',
          'mint_facility': 'Private contractor for the Confederacy (often associated with Robert Lovett, Jr., Philadelphia); later restrikes exist',
          'mint_mark_on_coin': false,
        }),
        equals('NMM'),
      );
      expect(
        formatCatalogMintMarkDisplay({
          'nac_code': 'NAC1.CN.US.GD2H.LIBERTYHEA.1849.DD.BASE.G',
          'year': 1849,
          'mint_mark_on_coin': true,
        }),
        equals('D (Dahlonega)'),
      );
      expect(
        formatCatalogMintMarkDisplay({
          'nac_code': 'NAC1.CN.US.10C.USPHIL.1920.PH.BASE.N',
          'year': 1920,
          'mint_mark_on_coin': true,
        }),
        equals('M (Manila)'),
      );
      // 2017-P cent stays 'P'; 1982-P / 2009-P / 2010-P cents show 'NMM (P)'
      expect(
        formatCatalogMintMarkDisplay({
          'nac_code': 'NAC1.CN.US.1C.LINCOLNHEA.2017.P.BASE.T',
          'year': 2017,
          'mint_mark_on_coin': true,
        }),
        equals('P'),
      );
      expect(
        formatCatalogMintMarkDisplay({
          'nac_code': 'NAC1.CN.US.1C.LINCOLNCEN.1982.P.BASE.T',
          'year': 1982,
          'mint_mark_on_coin': true,
        }),
        equals('NMM (P)'),
      );
    });
  });

  group('buildCatalogWishlistCoin (M2, n-v11-4, named live rows)', () {
    late Map<String, Map<String, dynamic>> byNac;

    setUpAll(() {
      byNac = {
        for (final r in _loadAllBundledShardedRows())
          (r['nac_code'] as String): r,
      };
    });

    test('preserves exact mint and mintMark across all named edge cases', () {
      // 2020-S Dime -> San Francisco / 'S'
      final dime2020S = buildCatalogWishlistCoin(
        byNac['NAC1.CN.US.10C.DIME.2020.S.BASE.M']!,
        idOverride: 'test_1',
      );
      expect(dime2020S.mint, equals('San Francisco'));
      expect(dime2020S.mintMark, equals('S'));

      // 1849-D Dahlonega Quarter Eagle (DD) -> Dahlonega / 'D' (bare code)
      final dahlonega1849 = buildCatalogWishlistCoin(
        byNac['NAC1.CN.US.GD2H.LIBERTYHEA.1849.DD.BASE.G']!,
        idOverride: 'test_2',
      );
      expect(dahlonega1849.mint, equals('Dahlonega'));
      expect(dahlonega1849.mintMark, equals('D'));

      // 1920-M Manila (PH) -> Manila Mint / 'M' (bare code)
      final manila1920M = buildCatalogWishlistCoin(
        byNac['NAC1.CN.US.10C.USPHIL.1920.PH.BASE.N']!,
        idOverride: 'test_3',
      );
      expect(manila1920M.mint, equals('Manila Mint (United States Mint at Manila)'));
      expect(manila1920M.mintMark, equals('M'));

      // 1921 Manila false -> skips resolver, preserves Manila Mint, blank mark
      final manila1921False = buildCatalogWishlistCoin(
        byNac['NAC1.CN.US.1C.USPHIL.1921.PH.BASE.Z']!,
        idOverride: 'test_4',
      );
      expect(manila1921False.mint, equals('Manila Mint (United States Mint at Manila)'));
      expect(manila1921False.mintMark, equals(''));

      // Bechtler gold dollar (false, XX) -> skips resolver, never 'Philadelphia'
      final bechtler = buildCatalogWishlistCoin(
        byNac['NAC1.CN.US.G1.BECHTLER.1831.XX.BASE.3']!,
        idOverride: 'test_5',
      );
      expect(bechtler.mint, startsWith('C. Bechtler'));
      expect(bechtler.mintMark, equals(''));

      // 26XE (false, W) -> skips resolver, keeps 'West Point Mint', blank mark
      final morgan26XE = buildCatalogWishlistCoin(
        byNac['NAC1.CN.US.1D.MORGANDOLL.2026.W.26XE.1']!,
        idOverride: 'test_6',
      );
      expect(morgan26XE.mint, equals('West Point Mint'));
      expect(morgan26XE.mintMark, equals(''));

      // 1804 Draped Bust large cent (false, P) -> Philadelphia / ''
      final cent1804 = buildCatalogWishlistCoin(
        byNac['NAC1.CN.US.1C.DRAPEDBUST.1804.P.BASE.M']!,
        idOverride: 'test_7',
      );
      expect(cent1804.mint, equals('Philadelphia'));
      expect(cent1804.mintMark, equals(''));

      // 1897-P Barber Dime (implausible P) -> Philadelphia / '' (never 'P')
      final barber1897P = buildCatalogWishlistCoin(
        byNac['NAC1.CN.US.10C.BARBERDIME.1897.P.BASE.K']!,
        idOverride: 'test_8',
      );
      expect(barber1897P.mint, equals('Philadelphia'));
      expect(barber1897P.mintMark, equals(''));

      // 1899-D Morgan (implausible D) -> Denver / '' (never 'D', never 'Philadelphia')
      final morgan1899D = buildCatalogWishlistCoin(
        byNac['NAC1.CN.US.1D.MORGANSILV.1899.D.LIBERTYHEA.P']!,
        idOverride: 'test_9',
      );
      expect(morgan1899D.mint, equals('Denver'));
      expect(morgan1899D.mintMark, equals(''));

      // 1982-P Lincoln Cent (m-v11-1 implausible 1C P) -> Philadelphia / ''
      final cent1982P = buildCatalogWishlistCoin(
        byNac['NAC1.CN.US.1C.LINCOLNCEN.1982.P.BASE.T']!,
        idOverride: 'test_10',
      );
      expect(cent1982P.mint, equals('Philadelphia'));
      expect(cent1982P.mintMark, equals(''));

      // 2017-P Lincoln Cent (plausible 1C P) -> Philadelphia / 'P'
      final cent2017P = buildCatalogWishlistCoin(
        byNac['NAC1.CN.US.1C.LINCOLNHEA.2017.P.BASE.T']!,
        idOverride: 'test_11',
      );
      expect(cent2017P.mint, equals('Philadelphia'));
      expect(cent2017P.mintMark, equals('P'));
    });
  });

  group('Real-path CatalogBrowseScreen(initialNacCode:) widget tests by row key (m2)', () {
    const mintMarkRowKey = Key('catalog_detail_row_Mint Mark');

    setUpAll(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      _installFastRealDiskAssetHandler();
      CatalogAssetLoader.instance.resetForTesting();
    });

    tearDownAll(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMessageHandler('flutter/assets', null);
      CatalogAssetLoader.instance.resetForTesting();
    });

    testWidgets('1804 Draped Bust large cent shows "NMM (P)" (never "false")', (tester) async {
      await _pumpCatalogModal(tester, 'NAC1.CN.US.1C.DRAPEDBUST.1804.P.BASE.M');
      expect(find.byKey(mintMarkRowKey), findsOneWidget);
      expect(
        find.descendant(of: find.byKey(mintMarkRowKey), matching: find.text('NMM (P)')),
        findsOneWidget,
      );
      expect(find.text('false'), findsNothing);
    });

    testWidgets('2020-S Dime shows "S" inside Mint Mark row (never "true")', (tester) async {
      await _pumpCatalogModal(tester, 'NAC1.CN.US.10C.DIME.2020.S.BASE.M');
      expect(find.byKey(mintMarkRowKey), findsOneWidget);
      expect(
        find.descendant(of: find.byKey(mintMarkRowKey), matching: find.text('S')),
        findsOneWidget,
      );
      expect(find.text('true'), findsNothing);
    });

    testWidgets('1849-D Dahlonega Quarter Eagle shows "D (Dahlonega)" (Muse n3)', (tester) async {
      await _pumpCatalogModal(tester, 'NAC1.CN.US.GD2H.LIBERTYHEA.1849.DD.BASE.G');
      expect(find.byKey(mintMarkRowKey), findsOneWidget);
      expect(
        find.descendant(of: find.byKey(mintMarkRowKey), matching: find.text('D (Dahlonega)')),
        findsOneWidget,
      );
    });

    testWidgets('1920-M Manila 10 centavos shows "M (Manila)" (Muse n3)', (tester) async {
      await _pumpCatalogModal(tester, 'NAC1.CN.US.10C.USPHIL.1920.PH.BASE.N');
      expect(find.byKey(mintMarkRowKey), findsOneWidget);
      expect(
        find.descendant(of: find.byKey(mintMarkRowKey), matching: find.text('M (Manila)')),
        findsOneWidget,
      );
    });

    testWidgets('1897-P Barber Dime (implausible P) shows "NMM (P)" (not "P")', (tester) async {
      await _pumpCatalogModal(tester, 'NAC1.CN.US.10C.BARBERDIME.1897.P.BASE.K');
      expect(find.byKey(mintMarkRowKey), findsOneWidget);
      expect(
        find.descendant(of: find.byKey(mintMarkRowKey), matching: find.text('NMM (P)')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: find.byKey(mintMarkRowKey), matching: find.text('P')),
        findsNothing,
      );
    });

    testWidgets('1899-D Morgan Dollar (implausible D) hides Mint Mark row', (tester) async {
      await _pumpCatalogModal(tester, 'NAC1.CN.US.1D.MORGANSILV.1899.D.LIBERTYHEA.P');
      expect(find.byKey(mintMarkRowKey), findsNothing);
    });

    testWidgets('2025 NY \$100 Note Sheet (banknote, null) hides Mint Mark row', (tester) async {
      await _pumpCatalogModal(tester, 'NAC1.BN.US.100.NOTESHEET.2025.NY.B7800.R');
      expect(find.byKey(mintMarkRowKey), findsNothing);
    });

    testWidgets('2017-P Lincoln Cent stays "P" (m-v11-1 / MUSE-1)', (tester) async {
      await _pumpCatalogModal(tester, 'NAC1.CN.US.1C.LINCOLNHEA.2017.P.BASE.T');
      expect(
        find.descendant(of: find.byKey(mintMarkRowKey), matching: find.text('P')),
        findsOneWidget,
      );
    });

    testWidgets('1982-P Lincoln Cent shows "NMM (P)" (m-v11-1 / MUSE-1)', (tester) async {
      await _pumpCatalogModal(tester, 'NAC1.CN.US.1C.LINCOLNCEN.1982.P.BASE.T');
      expect(
        find.descendant(of: find.byKey(mintMarkRowKey), matching: find.text('NMM (P)')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: find.byKey(mintMarkRowKey), matching: find.text('P')),
        findsNothing,
      );
    });

    testWidgets('1958-S Lincoln Memorial Cent (MUSE-2 S closure hole) hides Mint Mark row', (tester) async {
      await _pumpCatalogModal(tester, 'NAC1.CN.US.1C.LINCOLNMEM.1958.S.BASE.2');
      expect(find.byKey(mintMarkRowKey), findsNothing);
    });

    testWidgets('1864-O Seated Liberty Half Dollar (MUSE-2 O closure hole) hides Mint Mark row', (tester) async {
      await _pumpCatalogModal(tester, 'NAC1.CN.US.50C.LIBERTYSEA.1864.O.BASE.V');
      expect(find.byKey(mintMarkRowKey), findsNothing);
    });
  });

  group('P10 Full-Corpus Sweep across all 5,339 bundled sharded catalog rows (m3, m5, m-v11-1, MUSE-2)', () {
    test('pins exact display & wishlist histograms, 91-row guard, and 0 invariant violations', () {
      final rows = _loadAllBundledShardedRows();
      expect(rows.length, equals(5339));

      final displayHist = <String, int>{};
      final wishlistMarkHist = <String, int>{};
      final wishlistMintHist = <String, int>{};
      int guardedImplausibleCount = 0;
      int beforePhillyViolations = 0;
      int afterPhillyViolations = 0;
      int afterMarkViolations = 0;
      int displayWishlistMismatches = 0;

      final csvPath = Platform.environment['EXPORT_P10_SCAN_CSV'];
      final csvLines = csvPath != null
          ? <String>[
              'nac_code,type,year,fac,mint_facility,mint_mark_on_coin,plausible,before_display,after_display,before_wishlist_mint,before_wishlist_mark,after_wishlist_mint,after_wishlist_mark',
            ]
          : null;

      for (final row in rows) {
        final nac = (row['nac_code'] as String? ?? '').trim();
        final type = (row['type'] as String? ?? '').trim();
        final rawYear = row['year']?.toString() ?? '';
        final yearInt = row['year'] is int
            ? row['year'] as int
            : int.tryParse(RegExp(r'^(\d{4})').firstMatch(rawYear.trim())?.group(1) ?? '');
        final parts = nac.toUpperCase().split('.');
        final fac = parts.length == 9 ? parts[6].trim() : '';
        final rawFacility = MintHelpers.readMintFacility(row);
        final isPhillyFac =
            fac == 'P' || rawFacility.toLowerCase().startsWith('philadelphia');
        final mmFlag = row['mint_mark_on_coin'];
        final isPlausibleTrue =
            mmFlag == true && catalogMarkIsHistoricallyPlausible(fac, yearInt, nac);
        if (mmFlag == true && !isPlausibleTrue) {
          guardedImplausibleCount++;
        }

        // BEFORE display & wishlist (legacy 6c94f764 behavior)
        final beforeDisplay = mmFlag?.toString() ?? '';
        final beforeResolved = MintHelpers.resolveTwoFieldMint(
          rawMintMark: row['mint_mark']?.toString() ?? '',
          year: rawYear,
          series: row['series']?.toString() ?? (row['name']?.toString() ?? 'Catalog Coin'),
          denomination: row['denomination']?.toString() ?? '',
        );
        if (beforeResolved.mint == 'Philadelphia' && !isPhillyFac) {
          beforePhillyViolations++;
        }

        // AFTER display & wishlist (v1.1 + ride-along fixes)
        final afterDisplay = formatCatalogMintMarkDisplay(row);
        if (afterDisplay != null) {
          final low = afterDisplay.trim().toLowerCase();
          expect(low == 'true' || low == 'false', isFalse,
              reason: 'Raw boolean leaked on $nac: $afterDisplay');
          expect(afterDisplay, isNot(equals('Yes (mint mark on coin)')),
              reason: 'Fallback hit on $nac');
          expect(afterDisplay, isNot(equals('No Mint Mark')),
              reason: 'Legacy No Mint Mark leaked on $nac');
          expect(afterDisplay, isNot(equals('None (P)')),
              reason: 'Legacy None (P) leaked on $nac');
        }
        if (isPlausibleTrue) {
          expect(afterDisplay!.startsWith('NMM'), isFalse,
              reason: 'Plausible true row rendered NMM: $nac -> $afterDisplay');
        }
        final dispKey = afterDisplay ?? '<hidden>';
        displayHist[dispKey] = (displayHist[dispKey] ?? 0) + 1;

        final coin = buildCatalogWishlistCoin(row, idOverride: 'sweep');
        if (coin.mint == 'Philadelphia' && !isPhillyFac) {
          afterPhillyViolations++;
        }
        if (coin.mintMark.isNotEmpty && !isPlausibleTrue) {
          afterMarkViolations++;
        }
        // Display mark letter and wishlist mark code must agree on every row
        final expectedMarkFromDisplay = switch (afterDisplay) {
          null => '',
          final s when s.startsWith('NMM') => '',
          'D (Dahlonega)' => 'D',
          'M (Manila)' => 'M',
          final s => s,
        };
        if (coin.mintMark != expectedMarkFromDisplay) {
          displayWishlistMismatches++;
        }

        wishlistMarkHist[coin.mintMark] = (wishlistMarkHist[coin.mintMark] ?? 0) + 1;
        wishlistMintHist[coin.mint] = (wishlistMintHist[coin.mint] ?? 0) + 1;

        if (csvLines != null) {
          csvLines.add([
            nac,
            type,
            rawYear,
            fac,
            rawFacility,
            mmFlag == null ? 'null' : mmFlag.toString(),
            mmFlag == true ? (isPlausibleTrue ? 'true' : 'false') : 'n/a',
            beforeDisplay,
            afterDisplay ?? '',
            beforeResolved.mint,
            beforeResolved.mintMark,
            coin.mint,
            coin.mintMark,
          ].map(_csvEscape).join(','));
        }
      }

      if (csvPath != null && csvLines != null) {
        final outFile = File(csvPath);
        outFile.parent.createSync(recursive: true);
        outFile.writeAsStringSync('${csvLines.join('\n')}\n');
      }

      // Guard count: 86 CoS CSV + 3 post-1979 Philadelphia cents (m-v11-1 / MUSE-1)
      // + 2 MUSE-2 closure-hole rows (1958-S Lincoln Memorial Cent, 1864-O Seated Half) = 91
      expect(guardedImplausibleCount, equals(91));
      // n-v11-1: exact BEFORE Invariant-1 violation baseline = 2,751
      expect(beforePhillyViolations, equals(2751));
      // AFTER invariants = 0 violations
      expect(afterPhillyViolations, equals(0));
      expect(afterMarkViolations, equals(0));
      expect(displayWishlistMismatches, equals(0));

      // Exact re-pinned NMM (<fac>) display histogram across all 5,339 rows (100% conserved)
      expect(
        displayHist,
        equals(<String, int>{
          '<hidden>': 1651,
          'S': 1153,
          'NMM (P)': 826,
          'D': 685,
          'P': 414,
          'O': 248,
          'CC': 108,
          'D (Dahlonega)': 55,
          'W': 52,
          'NMM': 47,
          'M (Manila)': 47,
          'C': 47,
          'NMM (M - Manila)': 4,
          'NMM (W)': 1,
          'NMM (S)': 1,
        }),
      );

      // Exact re-pinned wishlist mintMark histogram (5,339 rows)
      expect(
        wishlistMarkHist,
        equals(<String, int>{
          '': 2530,
          'S': 1153,
          'D': 740,
          'P': 414,
          'O': 248,
          'CC': 108,
          'W': 52,
          'M': 47,
          'C': 47,
        }),
      );

      // Spot-check key AFTER wishlist mint totals
      expect(wishlistMintHist[''], equals(1326));
      expect(wishlistMintHist['Philadelphia'], equals(1309));
      expect(wishlistMintHist['San Francisco'], equals(1155));
      expect(wishlistMintHist['Denver'], equals(688));
      expect(wishlistMintHist['New Orleans'], equals(253));
      expect(wishlistMintHist['Bureau of Engraving and Printing'], equals(110));
      expect(wishlistMintHist['Carson City'], equals(108));
      expect(wishlistMintHist['Dahlonega'], equals(55));
      expect(wishlistMintHist['West Point'], equals(52));
      expect(wishlistMintHist['Manila Mint (United States Mint at Manila)'], equals(51));
      expect(wishlistMintHist['Charlotte'], equals(47));
    });
  });
}
