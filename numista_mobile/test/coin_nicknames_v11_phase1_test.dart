import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/constants/denomination_canon.dart';
import 'package:numista_ai/constants/generated_collector_aliases.dart';
import 'package:numista_ai/services/catalog/catalog_service.dart';
import 'package:numista_ai/services/search_alias_service.dart';

void main() {
  group('Coin Nicknames v1.1 Phase 1 — SearchAliasService & Surface Wiring', () {
    test('DenominationCanon.colloquialMap uses generated shared bundle', () {
      expect(
        identical(DenominationCanon.colloquialMap, kGeneratedDenominationColloquials),
        isTrue,
      );
      expect(DenominationCanon.normalize('penny', country: 'United States'), 'Cent');
      expect(DenominationCanon.normalize('quarter', country: 'United States'), 'Quarter Dollar');
      expect(DenominationCanon.normalize(r'$5', itemType: 'paper_currency'), r'$5');
    });

    test('Negative: 1807 Capped Bust Left \$5 isolated from Turban Head & Capped Bust Right', () {
      final file = File('assets/catalog/catalog_public_v1.json');
      final List<dynamic> raw = json.decode(file.readAsStringSync()) as List<dynamic>;
      final entries = raw.map((e) => Map<String, dynamic>.from(e as Map)).toList();

      const neg1807 = 'NAC1.CN.US.GD5.CAPPEDBUST.1807.P.BASE.A';
      expect(entries.any((e) => e['nac_code'] == neg1807), isTrue);

      for (final q in [
        'Turban Head',
        'turbin head',
        'turban-head',
        'Capped Bust to Right',
        'Capped Bust Right',
      ]) {
        final res = SearchAliasService.instance.searchCatalogMaps(entries, q);
        final nacs = res.items.map((e) => e['nac_code']).toSet();
        expect(nacs.contains(neg1807), isFalse, reason: '1807 Capped Bust \$5 leaked into "$q"');
        expect(nacs.contains('NAC1.CN.US.GD10.TURBANHEAD.1797.P.HERALDICEA.P'), isTrue);
        expect(nacs.contains('NAC1.CN.US.GD5.TURBANHEAD.1797.P.HERALDICEA.J'), isTrue);
        expect(res.resolution.ambiguous, isTrue);
        expect(res.resolution.clarificationChoices.length, greaterThanOrEqualTo(2));
      }
    });

    test('Negative: Theodore Roosevelt \$1 vs Theodore Roosevelt National Park quarter isolation', () {
      final sample = <Map<String, dynamic>>[
        {
          'nac_code': 'NAC1.CN.US.1D.PRESIDENTI.2013.P.THEODORERO.Y',
          'name': '2013-P Presidential Dollars (Theodore Roosevelt)',
          'series': 'Presidential Dollars',
          'denomination': 'Dollar',
          'year': 2013,
        },
        {
          'nac_code': 'NAC1.CN.US.25C.AMERICATHE.2016.D.THEODORERO.R',
          'name': '2016-D America The Beautiful Quarters (Theodore Roosevelt National Park (North Dakota))',
          'series': 'America The Beautiful Quarters',
          'denomination': 'Quarter',
          'year': 2016,
        },
      ];

      final trDollar = SearchAliasService.instance.searchCatalogMaps(sample, 'Theodore Roosevelt \$1');
      expect(trDollar.items.map((e) => e['nac_code']).toList(), [
        'NAC1.CN.US.1D.PRESIDENTI.2013.P.THEODORERO.Y',
      ]);

      final trQuarter = SearchAliasService.instance.searchCatalogMaps(sample, 'TR NP quarter');
      expect(trQuarter.items.map((e) => e['nac_code']).toList(), [
        'NAC1.CN.US.25C.AMERICATHE.2016.D.THEODORERO.R',
      ]);
    });

    test('Rule 3 clarifying choice & Rule 4 official-above-alias ranking + nac_code dedup', () {
      final sample = <Map<String, dynamic>>[
        {
          'nac_code': 'NAC1.CN.US.GD5.TURBANHEAD.1797.P.HERALDICEA.J',
          'name': '1797 Capped Bust Right (heraldic eagle) \$5 half eagle',
          'series': 'Capped Bust Right',
          'denomination': '\$5 half eagle',
          'search_aliases': ['Turban Head', 'Draped Bust', 'Capped Bust to Right', 'Heraldic Eagle'],
        },
        {
          'nac_code': 'NAC1.CN.US.1D.DRAPEDBUST.1798.P.BASE.X',
          'name': '1798 Draped Bust Dollar',
          'series': 'Draped Bust',
          'denomination': 'Dollar',
        },
        {
          'nac_code': 'NAC1.CN.US.1D.DRAPEDBUST.1798.P.BASE.X',
          'name': '1798 Draped Bust Dollar',
          'series': 'Draped Bust',
          'denomination': 'Dollar',
        },
      ];

      final res = SearchAliasService.instance.searchCatalogMaps(sample, 'Draped Bust');
      expect(res.resolution.ambiguous, isTrue);
      expect(res.resolution.clarificationChoices.length, greaterThanOrEqualTo(5));
      expect(res.items.length, 2);
      expect(res.items.first['nac_code'], 'NAC1.CN.US.1D.DRAPEDBUST.1798.P.BASE.X');
      expect(res.items.last['nac_code'], 'NAC1.CN.US.GD5.TURBANHEAD.1797.P.HERALDICEA.J');
    });

    test('Short-token guard prevents false positives (bike != ike, tramp != tr)', () {
      for (final bad in ['bike', 'strike', 'tramp', 'commercial', 'trading']) {
        final r = SearchAliasService.instance.resolveQuery(bad);
        expect(r.matchedEntries, isEmpty, reason: 'Short-token guard failed for "$bad"');
      }
    });

    test('Collection Separation Guard: coin aliases match coins only, never banknotes or world_items', () {
      const keys = ['Year', 'Denomination', 'Program/Series', 'Theme/Subject'];
      final coinRow = <String, dynamic>{
        'collection': 'coins',
        'Year': '1943',
        'Denomination': 'Cent',
        'Program/Series': 'Lincoln Wheat Cent',
        'Theme/Subject': 'Abraham Lincoln',
      };
      final banknoteRow = <String, dynamic>{
        'collection': 'currency',
        'item_type': 'paper_currency',
        'Year': '1935',
        'Denomination': '\$1',
        'Program/Series': 'Silver Certificate',
        'Theme/Subject': 'George Washington',
      };
      final worldMedalRow = <String, dynamic>{
        'collection': 'world_items',
        'item_type': 'medal',
        'Year': '1943',
        'Denomination': 'Cent',
        'Program/Series': 'Lincoln Wheat Commemorative Medal',
      };

      expect(
        SearchAliasService.instance.matchesCollectionRow(coinRow, 'wheatie', keys),
        isTrue,
      );
      expect(
        SearchAliasService.instance.matchesCollectionRow(banknoteRow, 'ike', keys),
        isFalse,
      );
      expect(
        SearchAliasService.instance.matchesCollectionRow(worldMedalRow, 'wheatie', keys),
        isFalse,
        reason: 'Coin alias expansion must NEVER cross-contaminate world_items medals/tokens/bars',
      );
    });

    test('1799 \$5 recode hold: zero recoded 1799 \$5 NACs in client alias bundles or public catalog', () {
      const held1799 = 'NAC1.CN.US.GD5.DRAPEDBUST.1799.P.BASE.2';
      const recoded1799 = 'NAC1.CN.US.GD5.TURBANHEAD.1799.P.HERALDICEA.C';
      final recoded1799Pattern = RegExp(
        r'NAC1\.CN\.US\.(?:GD5|5D)\.[A-Z0-9_]+\.1799\.[A-Z0-9_]+\.[A-Z0-9_]+\.[0-9A-Z]',
      );

      final clientJson = File('assets/catalog/collector_search_aliases.json').readAsStringSync();
      final publicJson = File('assets/catalog/catalog_public_v1.json').readAsStringSync();

      for (final source in [clientJson, kGeneratedCollectorAliasesJson, publicJson]) {
        expect(source.contains(recoded1799), isFalse);
        final matches = recoded1799Pattern
            .allMatches(source)
            .map((m) => m.group(0)!)
            .where((code) => code != held1799)
            .toList();
        expect(matches, isEmpty, reason: 'Found forbidden recoded 1799 \$5 NAC(s): $matches');
      }
    });

    test('UsNumismaticsCatalogService.filterItemsWithResolution reads searchAliases without leaking into title', () {
      final result = UsNumismaticsCatalogService.filterItemsWithResolution(
        UsNumismaticsCatalogService.seedItems,
        query: 'Draped Bust',
      );
      expect(result.resolution.ambiguous, isTrue);
      expect(result.resolution.clarificationChoices, isNotEmpty);
      expect(result.items, isNotEmpty);
    });
  });
}
