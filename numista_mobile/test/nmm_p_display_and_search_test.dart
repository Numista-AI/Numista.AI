import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/screens/catalog/catalog_browse_screen.dart';
import 'package:numista_ai/screens/my_collection_screen.dart';
import 'package:numista_ai/services/backup_export_service.dart';
import 'package:numista_ai/utils/mint_helpers.dart';

void main() {
  group('NMM (P) standard display, accuracy guard & search (plan 65ba2527)', () {
    final docEb509379 = <String, dynamic>{
      'id': 'eb509379',
      'Year': '1885',
      'year': '1885',
      'mint': 'Philadelphia',
      'mint_mark': '',
      'Mint Mark': '',
      'Denomination': 'Morgan Silver Dollar',
      'Program/Series': 'Morgan Silver Dollars',
      'Theme/Subject': 'Morgan Silver Dollar',
      'Country': 'United States',
    };

    final nonPhillyWestPointNmm = <String, dynamic>{
      'id': 'wp_26xe',
      'Year': '2026',
      'mint': 'West Point Mint',
      'mint_mark': '',
      'Denomination': 'Morgan Silver Dollar',
      'Theme/Subject': 'Enhanced Uncirculated',
    };

    final peace1921DCopper = <String, dynamic>{
      'id': 'peace_21d',
      'Year': '1921',
      'mint': 'Denver',
      'mint_mark': 'D',
      'Denomination': 'Peace Silver Dollar',
      'Variety': 'High Relief Copper Trial Proof',
    };

    test('doc eb509379 (1885 Morgan) formats consistently across helpers, card, and CSV', () {
      expect(
        MintHelpers.formatMintMarkForDisplay(
          MintHelpers.readMintFacility(docEb509379),
          MintHelpers.readMintMark(docEb509379),
        ),
        equals('NMM (P)'),
      );
      expect(
        MintHelpers.formatMintFacilityAndMark('Philadelphia', ''),
        equals('Philadelphia — NMM (P)'),
      );
      expect(
        collectionCardDisplayTitle(docEb509379),
        equals('1885 NMM (P) Morgan Silver Dollar'),
      );

      // GEM Note 2: CSV export keeps existing columns untouched & appends Mint Mark Display at the end
      final csv = BackupExportService.generateCsvStringFromPayload({
        'coins': [docEb509379],
      });
      final lines = csv.trim().split('\n');
      expect(lines.length, equals(2));
      final headers = lines[0].split(',');
      expect(headers.last, equals('Mint Mark Display'));
      expect(headers[1], equals('Mint'));
      expect(headers[2], equals('Mint Mark'));
      expect(lines[1], endsWith(',"NMM (P)"'));
      expect(lines[1], contains('"Philadelphia","",'));
    });

    test('never-guess accuracy guard for non-P US Mints, multi-mint, private, and unknown', () {
      expect(MintHelpers.formatMintMarkForDisplay('West Point Mint', ''), equals('NMM (W)'));
      expect(MintHelpers.formatMintMarkForDisplay('San Francisco', ''), equals('NMM (S)'));
      expect(MintHelpers.formatMintMarkForDisplay('Denver Mint', ''), equals('NMM (D)'));
      expect(MintHelpers.formatMintMarkForDisplay('New Orleans', ''), equals('NMM (O)'));
      expect(MintHelpers.formatMintMarkForDisplay('Carson City', ''), equals('NMM (CC)'));
      expect(MintHelpers.formatMintMarkForDisplay('Charlotte', ''), equals('NMM (C)'));
      expect(
        MintHelpers.formatMintMarkForDisplay('Dahlonega', '', compact: false),
        equals('NMM (D - Dahlonega)'),
      );
      expect(
        MintHelpers.formatMintMarkForDisplay('Manila Mint (United States Mint at Manila)', '', compact: false),
        equals('NMM (M - Manila)'),
      );

      // Fail closed to bare 'NMM' (when knownNoMintMark) or '' (un-enriched/non-coin)
      expect(
        MintHelpers.formatMintMarkForDisplay('', '', knownNoMintMark: true),
        equals('NMM'),
      );
      expect(
        MintHelpers.formatMintMarkForDisplay('', '', knownNoMintMark: false),
        equals(''),
      );
      expect(
        MintHelpers.formatMintMarkForDisplay(
          'West Point Mint (gold coin) and Philadelphia Mint (silver medal)',
          '',
          knownNoMintMark: true,
        ),
        equals('NMM'),
      );
      expect(
        MintHelpers.formatMintMarkForDisplay(
          'Private contractor for the Confederacy (often associated with Robert Lovett, Jr., Philadelphia); later restrikes exist',
          '',
          knownNoMintMark: true,
        ),
        equals('NMM'),
      );
      expect(
        MintHelpers.formatMintMarkForDisplay(
          'Moffat & Co., San Francisco (private; not a U.S. Mint)',
          '',
          knownNoMintMark: true,
        ),
        equals('NMM'),
      );
    });

    test('input sanitizer strips NMM labels back to blank mint_mark and never guesses Philly on bare NMM', () {
      expect(MintHelpers.readMintMark({'mint_mark': 'NMM (P)'}), equals(''));
      expect(MintHelpers.readMintMark({'Mint Mark': 'NMM (W)'}), equals(''));
      expect(MintHelpers.readMintMark({'Mint Mark': 'No Mint Mark'}), equals(''));

      final phillyFromNmmP = MintHelpers.resolveTwoFieldMint(rawMintMark: 'NMM (P)', rawMint: '');
      expect((phillyFromNmmP.mint, phillyFromNmmP.mintMark), equals(('Philadelphia', '')));

      final wpFromNmmW = MintHelpers.resolveTwoFieldMint(rawMintMark: 'NMM (W)', rawMint: '');
      expect((wpFromNmmW.mint, wpFromNmmW.mintMark), equals(('West Point', '')));

      final bareNmm = MintHelpers.resolveTwoFieldMint(rawMintMark: 'NMM', rawMint: '');
      expect((bareNmm.mint, bareNmm.mintMark, bareNmm.ruleId), equals(('', '', 11)));
    });

    test('collection search handles P, NMM, NMM (P), 1885 nmm (p), Philadelphia without Copper/Proof false matches (GEM Note 1)', () {
      for (final q in const [
        'P',
        'p',
        '(p)',
        'NMM',
        'NMM (P)',
        '1885 nmm (p)',
        '1885 p',
        '1885-p',
        'Philadelphia',
        '1885 philadelphia',
      ]) {
        expect(
          collectionRowMatchesSearch(docEb509379, q),
          isTrue,
          reason: 'Expected doc eb509379 to match query "$q"',
        );
      }

      // Single-letter "p" and "(p)" must NOT falsely match "Copper" or "Proof" on 1921-D
      expect(collectionRowMatchesSearch(peace1921DCopper, 'p'), isFalse);
      expect(collectionRowMatchesSearch(peace1921DCopper, '(p)'), isFalse);
      expect(collectionRowMatchesSearch(peace1921DCopper, 'nmm'), isFalse);
      expect(collectionRowMatchesSearch(peace1921DCopper, '1921 nmm (p)'), isFalse);

      // Non-Philadelphia NMM search isolation
      expect(collectionRowMatchesSearch(nonPhillyWestPointNmm, 'W'), isTrue);
      expect(collectionRowMatchesSearch(nonPhillyWestPointNmm, 'West Point'), isTrue);
      expect(collectionRowMatchesSearch(nonPhillyWestPointNmm, 'NMM'), isTrue);
      expect(collectionRowMatchesSearch(nonPhillyWestPointNmm, 'NMM (W)'), isTrue);
      expect(collectionRowMatchesSearch(nonPhillyWestPointNmm, '2026 nmm (w)'), isTrue);
      expect(collectionRowMatchesSearch(nonPhillyWestPointNmm, 'P'), isFalse);
      expect(collectionRowMatchesSearch(docEb509379, 'W'), isFalse);
    });

    test('catalog search handles NMM (P), NMM (W), NMM (S), Philadelphia, and 1885 nmm (p)', () {
      final manifest = jsonDecode(File('assets/catalog/catalog_manifest_v1.json').readAsStringSync()) as Map<String, dynamic>;
      final chunks = manifest['chunks'] as List<dynamic>;
      final allRows = <Map<String, dynamic>>[];
      for (final c in chunks) {
        final rel = (c as Map<String, dynamic>)['path'] as String;
        final list = jsonDecode(File('assets/catalog/$rel').readAsStringSync()) as List<dynamic>;
        for (final r in list) {
          allRows.add(Map<String, dynamic>.from(r as Map));
        }
      }

      final nmmP = CatalogBrowseScreen.filterEntriesForTest(
        allRows,
        selectedType: 'coin',
        selectedEra: 'all',
        photosOnly: false,
        query: '1885 nmm (p)',
      );
      expect(
        nmmP.any((r) => (r['nac_code'] as String).contains('.1885.P.')),
        isTrue,
      );
      expect(
        nmmP.any((r) => (r['nac_code'] as String).contains('.1885.CC.')),
        isFalse,
      );
      // Regression: explicit 'P'-marked coins mentioning 1885 in title (e.g. 2012-P Grover Cleveland 1885-89) must NOT match "1885 nmm (p)"
      expect(
        nmmP.any((r) => r['nac_code'] == 'NAC1.CN.US.1D.PRESIDENTI.2012.P.GROVERCLEV.G'),
        isFalse,
      );
      expect(
        nmmP.every((r) => (formatCatalogMintMarkDisplay(r) ?? '').startsWith('NMM')),
        isTrue,
      );

      final explicit2012P = CatalogBrowseScreen.filterEntriesForTest(
        allRows,
        selectedType: 'coin',
        selectedEra: 'all',
        photosOnly: false,
        query: '2012 p',
      );
      expect(
        explicit2012P.any((r) => r['nac_code'] == 'NAC1.CN.US.1D.PRESIDENTI.2012.P.GROVERCLEV.G'),
        isTrue,
      );

      final nmmW = CatalogBrowseScreen.filterEntriesForTest(
        allRows,
        selectedType: 'coin',
        selectedEra: 'all',
        photosOnly: false,
        query: 'NMM (W)',
      );
      expect(
        nmmW.map((r) => r['nac_code']).toList(),
        contains('NAC1.CN.US.1D.MORGANDOLL.2026.W.26XE.1'),
      );

      final nmmS = CatalogBrowseScreen.filterEntriesForTest(
        allRows,
        selectedType: 'coin',
        selectedEra: 'all',
        photosOnly: false,
        query: 'NMM (S)',
      );
      expect(
        nmmS.map((r) => r['nac_code']).toList(),
        contains('NAC1.CN.US.1C.LINCOLNCEN.1990.S.PRFNOS.1'),
      );
    });

    test('combined SD Lot + NMM (P) CSV export has 21 columns ending with Mint Mark Display and search supports both SKU and NMM (P)', () {
      final combinedDoc = <String, dynamic>{
        ...docEb509379,
        'Retailer Item No.': '#ST-78',
        'lot_number': '12',
        'lot_item_id': '12a',
        'source_filenames': ['IMG_0101.JPG'],
      };
      final csv = BackupExportService.generateCsvStringFromPayload({
        'coins': [combinedDoc],
      });
      final lines = csv.trim().split('\n');
      final headers = lines[0].split(',');
      expect(headers.length, 21);
      expect(headers.sublist(17), [
        'Lot Number',
        'Lot Item ID',
        'Source Filenames',
        'Mint Mark Display',
      ]);
      expect(lines[1], contains(',"12","12a","IMG_0101.JPG","NMM (P)"'));

      // Both Retailer Item No. token normalization AND NMM (P) word-boundary search work together
      expect(MyCollectionScreen.matchesCollectionSearchQuery(combinedDoc, 'ST78'), isTrue);
      expect(MyCollectionScreen.matchesCollectionSearchQuery(combinedDoc, '#ST-78'), isTrue);
      expect(MyCollectionScreen.matchesCollectionSearchQuery(combinedDoc, '1885 nmm (p)'), isTrue);
      expect(MyCollectionScreen.matchesCollectionSearchQuery({...peace1921DCopper, 'Retailer Item No.': '#ST-78'}, '1921 nmm (p)'), isFalse);
      expect(MyCollectionScreen.matchesCollectionSearchQuery({...peace1921DCopper, 'Retailer Item No.': '#ST-78'}, 'st78'), isTrue);
    });
  });
}
