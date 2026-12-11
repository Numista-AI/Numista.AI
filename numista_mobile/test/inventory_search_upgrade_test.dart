import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/models/coin_model.dart';
import 'package:numista_ai/models/collection_row.dart';
import 'package:numista_ai/screens/coin_detail_screen.dart';
import 'package:numista_ai/screens/my_collection_screen.dart';
import 'package:numista_ai/screens/unified_coin_detail_screen.dart';
import 'package:numista_ai/services/guest_seed_service.dart';
import 'package:numista_ai/services/set_expansion_helper.dart';
import 'package:numista_ai/utils/cert_normalizer.dart';
import 'package:numista_ai/utils/collection_search_filter.dart';
import 'package:numista_ai/utils/collection_search_index.dart';
import 'package:numista_ai/utils/related_coins_finder.dart';

/// Required real cert fixtures (cert + numismatic description only; zero PII).
Map<String, dynamic> buildFixture078({
  String certKey = 'Certification Number',
  String certValue = '2115555-078',
  Map<String, dynamic> extra = const {},
}) =>
    {
      'Year': '1883',
      'Mint Mark': 'O',
      'Denomination': 'Dollar',
      'Program/Series': 'Morgan Dollar',
      'Condition': 'MS63',
      'Grading Service': 'NGC',
      'Description': 'NGC MS63 1883-O \$1 VAM-36A E CLASH Hot-50',
      'item_type': 'coin',
      certKey: certValue,
      ...extra,
    };

Map<String, dynamic> buildFixture148({
  String certKey = 'Certification Number',
  String certValue = '2115555-148',
  Map<String, dynamic> extra = const {},
}) =>
    {
      'Year': '1886',
      'Mint Mark': '', // Blank mint rule: no invented Philadelphia / P
      'Denomination': 'Dollar',
      'Program/Series': 'Morgan Dollar',
      'Condition': 'MS63',
      'Grading Service': 'NGC',
      'Description': 'NGC MS63 1886 \$1 VAM-21 MPD GOUGE IN M Top-100',
      'item_type': 'coin',
      certKey: certValue,
      ...extra,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupFirebaseCoreMocks();

  setUpAll(() async {
    await Firebase.initializeApp();
  });

  group('Scope (i) & (iii) — CertNormalizer, all Fact-4 keys, leading zeros & submissionPrefix', () {
    const allFact4CertKeys = [
      'Certification Number',
      'cert_number',
      'Cert #',
      'certNo',
      'Grading Cert #',
      'Certification #',
    ];

    test('matches both real cert fixtures stored with-dash and without-dash across all 6 cert keys', () {
      for (final key in allFact4CertKeys) {
        for (final stored078 in const ['2115555-078', '2115555078']) {
          final coin078 = buildFixture078(certKey: key, certValue: stored078);
          expect(CollectionSearchFilter.matchesSearchQuery(coin078, '2115555-078'), isTrue, reason: '$key=$stored078');
          expect(CollectionSearchFilter.matchesSearchQuery(coin078, '2115555078'), isTrue, reason: '$key=$stored078');
          expect(CollectionSearchFilter.matchesSearchQuery(coin078, '2115555'), isTrue, reason: '$key=$stored078');
          expect(CollectionSearchFilter.matchesSearchQuery(coin078, '0002115555-078'), isTrue, reason: '$key=$stored078');
          expect(CollectionSearchFilter.matchesSearchQuery(coin078, '0002115555078'), isTrue, reason: '$key=$stored078');
          expect(CollectionSearchFilter.matchesSearchQuery(coin078, '2115555-78'), isTrue, reason: '$key=$stored078');
          expect(CollectionSearchFilter.matchesSearchQuery(coin078, '21155'), isTrue, reason: '$key=$stored078');
          expect(CollectionSearchFilter.submissionPrefix(coin078), equals('2115555'), reason: '$key=$stored078');
          expect(CollectionSearchFilter.submissionLineNumber(coin078), equals(78), reason: '$key=$stored078');
        }

        for (final stored148 in const ['2115555-148', '2115555148']) {
          final coin148 = buildFixture148(certKey: key, certValue: stored148);
          expect(CollectionSearchFilter.matchesSearchQuery(coin148, '2115555-148'), isTrue, reason: '$key=$stored148');
          expect(CollectionSearchFilter.matchesSearchQuery(coin148, '2115555148'), isTrue, reason: '$key=$stored148');
          expect(CollectionSearchFilter.matchesSearchQuery(coin148, '2115555'), isTrue, reason: '$key=$stored148');
          expect(CollectionSearchFilter.submissionPrefix(coin148), equals('2115555'), reason: '$key=$stored148');
          expect(CollectionSearchFilter.submissionLineNumber(coin148), equals(148), reason: '$key=$stored148');
        }
      }
    });

    test('exact cert match ranks Tier 0 FIRST ahead of prefix/general matches', () {
      final exactCoin = buildFixture078(certValue: '2115555-078');
      final noteMentionCoin = {
        'Year': '1884',
        'Mint Mark': 'O',
        'Denomination': 'Dollar',
        'Program/Series': 'Morgan Dollar',
        'Personal Notes': 'Compare with NGC cert 2115555-078 from friend',
        'item_type': 'coin',
      };
      final siblingCoin = buildFixture148(certValue: '2115555-148');

      expect(
        CollectionSearchFilter.rankSearchQuery(exactCoin, '2115555-078'),
        equals(SearchMatchTier.exactCert),
      );
      expect(
        CollectionSearchFilter.rankSearchQuery(exactCoin, '2115555078'),
        equals(SearchMatchTier.exactCert),
      );
      expect(
        CollectionSearchFilter.rankSearchQuery(exactCoin, '0002115555-78'),
        equals(SearchMatchTier.exactCert),
      );
      expect(
        CollectionSearchFilter.rankSearchQuery(noteMentionCoin, '2115555-078'),
        equals(SearchMatchTier.general),
      );
      expect(
        CollectionSearchFilter.rankSearchQuery(exactCoin, '2115555'),
        equals(SearchMatchTier.certPrefixOrExactItem),
      );
      expect(
        CollectionSearchFilter.rankSearchQuery(siblingCoin, '2115555'),
        equals(SearchMatchTier.certPrefixOrExactItem),
      );
    });

    test('CertNormalizer.indexTokensForMap handoff produces canonical, compact & prefix tokens', () {
      final tokens = CertNormalizer.indexTokensForMap(buildFixture078());
      expect(tokens, containsAll(['2115555-078', '2115555078', '2115555']));
    });

    test('blank mint mark stays blank — never invents Philadelphia or P in stored or dropdown fields', () {
      final blankMint1886 = buildFixture148();
      expect(blankMint1886['Mint Mark'], equals(''));
      expect(CollectionSearchFilter.resolveMintMarkKey(blankMint1886), equals('NMM'));
      expect(CollectionSearchFilter.matchesMintMark(blankMint1886, 'NMM'), isTrue);
      expect(CollectionSearchFilter.matchesMintMark(blankMint1886, 'P'), isFalse);
      expect(CollectionSearchFilter.matchesSearchQuery(blankMint1886, '1886'), isTrue);
      // Indexing never mutates the underlying map to invent 'P' or 'Philadelphia'
      final idx = CollectionSearchIndex.build([CollectionRow(id: 'c_148', data: blankMint1886)]);
      expect(blankMint1886['Mint Mark'], equals(''));
      expect(idx.availableMintMarks(), equals(['NMM']));
      // Post-1980 blank mint mark never invents Philadelphia in search either
      final modernBlank = {
        'Year': '1999',
        'Mint Mark': '',
        'Denomination': 'One Cent',
        'Program/Series': 'Lincoln Cent',
        'item_type': 'coin',
      };
      expect(CollectionSearchFilter.resolveMintMarkKey(modernBlank), equals('NMM'));
      expect(CollectionSearchFilter.matchesSearchQuery(modernBlank, 'philadelphia'), isFalse);
    });
  });

  group('Scope (iv) — Variety/slang normalization & 6 added text fields', () {
    test('normalizes VAM, Hot-50, Top-100, CLASH, MPD bidirectionally across dash/space variants', () {
      final coin078 = buildFixture078();
      final coin078NoDash = buildFixture078(
        extra: {'Description': 'NGC MS63 1883 O \$1 VAM36A E CLASH Hot 50'},
      );
      final coin148 = buildFixture148();

      for (final q in const ['VAM-36A', 'VAM 36A', 'vam36a', 'Hot-50', 'Hot 50', 'hot50', 'CLASH', 'e clash']) {
        expect(CollectionSearchFilter.matchesSearchQuery(coin078, q), isTrue, reason: 'dashed coin query=$q');
        expect(CollectionSearchFilter.matchesSearchQuery(coin078NoDash, q), isTrue, reason: 'undashed coin query=$q');
      }

      for (final q in const ['VAM-21', 'VAM 21', 'vam21', 'Top-100', 'Top 100', 'top100', 'MPD', 'GOUGE IN M']) {
        expect(CollectionSearchFilter.matchesSearchQuery(coin148, q), isTrue, reason: 'coin148 query=$q');
      }
    });

    test('searches all 6 newly added text fields (Description, Original Description, CoinName, Title, name, Strike Type)', () {
      expect(
        CollectionSearchFilter.matchesSearchQuery({'Description': 'Deep Mirror Prooflike'}, 'prooflike'),
        isTrue,
      );
      expect(
        CollectionSearchFilter.matchesSearchQuery({'Original Description from source': 'Auction Lot Cherrypicker FS-101'}, 'fs101'),
        isTrue,
      );
      expect(
        CollectionSearchFilter.matchesSearchQuery({'CoinName': '1883-O Carson Tribute'}, 'tribute'),
        isTrue,
      );
      expect(
        CollectionSearchFilter.matchesSearchQuery({'Title': 'Slabbed Specimen Registry'}, 'registry'),
        isTrue,
      );
      expect(
        CollectionSearchFilter.matchesSearchQuery({'name': 'Cabinet Tray Alpha'}, 'tray alpha'),
        isTrue,
      );
      expect(
        CollectionSearchFilter.matchesSearchQuery({'Strike Type': 'Reverse Proof'}, 'reverse proof'),
        isTrue,
      );
    });

    test('expandCollection propagates Retailer/Website, Purchase Date, cert keys, and text fields', () {
      final doc = {
        'Year': '2025',
        'Program/Series': 'US Mint Proof Set',
        'Retailer/Website': 'U.S. Mint',
        'Purchase Date': '2025-04-10',
        'Cert #': '2115555-078',
        'certNo': '2115555-078',
        'Description': 'Original Box Set Description',
        'Original Description from source': 'USM-25RG Source Desc',
        'CoinName': '2025 Proof Set',
        'Title': 'Proof Set Title',
        'name': 'Proof Set Name',
        'is_set': true,
        'set_contents': [
          {'denomination': 'Quarter Dollar', 'theme_subject': 'Juliette Gordon Low'},
        ],
      };

      final expanded = expandCollection([doc], ['set_1']);
      expect(expanded.allItems.length, equals(2));
      final parent = expanded.allItems[0];
      expect(parent['Retailer/Website'], equals('U.S. Mint'));
      expect(parent['Purchase Date'], equals('2025-04-10'));
      expect(parent['Cert #'], equals('2115555-078'));
      expect(parent['certNo'], equals('2115555-078'));
      expect(parent['Description'], equals('Original Box Set Description'));
      expect(parent['Original Description from source'], equals('USM-25RG Source Desc'));
      expect(parent['CoinName'], equals('2025 Proof Set'));
      expect(parent['Title'], equals('Proof Set Title'));
      expect(parent['name'], equals('Proof Set Name'));
    });
  });

  group('Scope (v) — Series-named phrases vs generic denomination phrases', () {
    final morgan = buildFixture078();
    final peace = {
      'Year': '1922',
      'Mint Mark': '',
      'Denomination': 'Dollar',
      'Program/Series': 'Peace Dollar',
      'Condition': 'MS64',
      'item_type': 'coin',
    };
    final lincoln = {
      'Year': '1909',
      'Mint Mark': 'S',
      'Denomination': 'One Cent',
      'Program/Series': 'Lincoln Cent',
      'item_type': 'coin',
    };
    final indian = {
      'Year': '1883',
      'Mint Mark': '',
      'Denomination': 'One Cent',
      'Program/Series': 'Indian Head Cent',
      'item_type': 'coin',
    };
    final buffalo = {
      'Year': '1937',
      'Mint Mark': 'D',
      'Denomination': 'Five Cents',
      'Program/Series': 'Buffalo Nickel',
      'item_type': 'coin',
    };
    final jefferson = {
      'Year': '1938',
      'Mint Mark': 'D',
      'Denomination': 'Five Cents',
      'Program/Series': 'Jefferson Nickel',
      'item_type': 'coin',
    };
    final quarter = {
      'Year': '1964',
      'Mint Mark': 'D',
      'Denomination': 'Quarter Dollar',
      'Program/Series': 'Washington Quarter',
      'item_type': 'coin',
    };

    test('series-named phrases require the series word as well as denomination', () {
      expect(CollectionSearchFilter.matchesSearchQuery(morgan, 'morgan dollar'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(peace, 'morgan dollar'), isFalse);

      expect(CollectionSearchFilter.matchesSearchQuery(peace, 'peace dollar'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(morgan, 'peace dollar'), isFalse);

      expect(CollectionSearchFilter.matchesSearchQuery(lincoln, 'lincoln cent'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(indian, 'lincoln cent'), isFalse);

      expect(CollectionSearchFilter.matchesSearchQuery(buffalo, 'buffalo nickel'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(jefferson, 'buffalo nickel'), isFalse);
    });

    test('pure denomination phrases continue working across series', () {
      expect(CollectionSearchFilter.matchesSearchQuery(morgan, 'silver dollar'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(peace, 'silver dollar'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(lincoln, 'one cent'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(indian, 'one cent'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(indian, '1883 penny'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(quarter, 'two bits'), isTrue);
    });
  });

  group('Scope (ii) — RelatedCoinsFinder (NGC submission, Invoice, Dealer & Date)', () {
    test('groups NGC submission siblings, same invoice, and same dealer+date with explicit reasons', () {
      final rows = [
        CollectionRow(
          id: 'c_078',
          data: buildFixture078(extra: {
            'Retailer Invoice #': 'INV-2026-88',
            'Purchase Date': '2026-05-01',
            'Retailer/Website': 'Heritage Auctions',
          }),
        ),
        CollectionRow(
          id: 'c_148',
          data: buildFixture148(extra: {
            'Retailer Invoice #': 'inv-2026-88',
          }),
        ),
        CollectionRow(
          id: 'c_dd',
          data: {
            'Year': '1890',
            'Denomination': 'Dollar',
            'Program/Series': 'Morgan Dollar',
            'Purchase Date': '05/01/2026', // Normalized date format match
            'Retailer/Website': '  heritage auctions ',
            'item_type': 'coin',
          },
        ),
        CollectionRow(
          id: 'c_sold',
          data: buildFixture148(
            certValue: '2115555-199',
            extra: {'status': 'sold'},
          ),
        ),
      ];

      final index = CollectionSearchIndex.build(rows);
      final matches = index.findRelatedFor('c_078', rows[0].data);

      // Excludes self (c_078) and sold (c_sold)
      expect(matches.map((m) => m.id).toList(), equals(['c_148', 'c_dd']));
      expect(index.relatedCountFor('c_078', rows[0].data), equals(2));

      // c_148 has both Same NGC Submission and Same Invoice reasons
      final m148 = matches.first;
      expect(
        m148.reasons.map((r) => r.kind),
        containsAll([RelatedReasonKind.ngcSubmission, RelatedReasonKind.retailerInvoice]),
      );
      expect(m148.reasons.first.label, equals('Same NGC Submission #2115555'));

      // c_dd has Same Dealer & Date reason
      final mDd = matches[1];
      expect(mDd.reasons.map((r) => r.kind), equals([RelatedReasonKind.dealerAndDate]));
      expect(mDd.reasons.first.label, contains('Same Dealer & Date'));
    });
  });

  group('Required Negative Tests (N1–N9)', () {
    test('N1: 2115556 must not match 2115555-078 or 2115555-148', () {
      expect(CollectionSearchFilter.matchesSearchQuery(buildFixture078(), '2115556'), isFalse);
      expect(CollectionSearchFilter.matchesSearchQuery(buildFixture148(), '2115556'), isFalse);
    });

    test('N2: short numeric "1883" must not match a coin whose cert merely contains 1883', () {
      final coin1921With1883InCert = {
        'Year': '1921',
        'Mint Mark': 'D',
        'Denomination': 'Dollar',
        'Program/Series': 'Morgan Dollar',
        'Grading Service': 'NGC',
        'Certification Number': '9188301-002',
        'item_type': 'coin',
      };
      expect(CollectionSearchFilter.matchesSearchQuery(coin1921With1883InCert, '1883'), isFalse);
      // Non-anchored 5+ digit substring inside cert also must NOT match
      expect(CollectionSearchFilter.matchesSearchQuery(coin1921With1883InCert, '18830'), isFalse);
      // Anchored 5+ digit prefix DOES match
      expect(CollectionSearchFilter.matchesSearchQuery(coin1921With1883InCert, '91883'), isTrue);
    });

    test('N3: PCGS 8-digit certs must NEVER be grouped as an NGC submission', () {
      final pcgsA = CollectionRow(id: 'p1', data: {
        'Year': '1921',
        'Denomination': 'Dollar',
        'Grading Service': 'PCGS',
        'Certification Number': '53652580',
        'item_type': 'coin',
      });
      final pcgsB = CollectionRow(id: 'p2', data: {
        'Year': '1921',
        'Denomination': 'Dollar',
        'Grading Service': 'PCGS',
        'Certification Number': '53652581',
        'item_type': 'coin',
      });
      final pcgsBarcode = CollectionRow(id: 'p3', data: {
        'Year': '1921',
        'Denomination': 'Dollar',
        'Grading Service': 'PCGS',
        'cert_number': '986403.70/53652582',
        'item_type': 'coin',
      });

      expect(CertNormalizer.submissionPrefix(pcgsA.data), isNull);
      expect(CertNormalizer.submissionPrefix(pcgsB.data), isNull);
      expect(CertNormalizer.submissionPrefix(pcgsBarcode.data), isNull);

      final index = CollectionSearchIndex.build([pcgsA, pcgsB, pcgsBarcode]);
      expect(index.findRelatedFor('p1', pcgsA.data), isEmpty);
      expect(index.relatedCountFor('p1', pcgsA.data), equals(0));
    });

    test('N4: empty or sentinel cert must never group', () {
      final a = CollectionRow(id: 'e1', data: {'Certification Number': '', 'item_type': 'coin'});
      final b = CollectionRow(id: 'e2', data: {'Certification Number': 'N/A', 'item_type': 'coin'});
      final c = CollectionRow(id: 'e3', data: {'Certification Number': null, 'item_type': 'coin'});

      final index = CollectionSearchIndex.build([a, b, c]);
      expect(index.findRelatedFor('e1', a.data), isEmpty);
      expect(index.findRelatedFor('e2', b.data), isEmpty);
      expect(index.findRelatedFor('e3', c.data), isEmpty);
    });

    test('N5: blank or sentinel Retailer Invoice # must not group', () {
      final a = CollectionRow(id: 'i1', data: {'Retailer Invoice #': '', 'item_type': 'coin'});
      final b = CollectionRow(id: 'i2', data: {'Retailer Invoice #': '   ', 'item_type': 'coin'});
      final c = CollectionRow(id: 'i3', data: {'Retailer Invoice #': 'N/A', 'item_type': 'coin'});
      final d = CollectionRow(id: 'i4', data: {'Retailer Invoice #': 'N/A', 'item_type': 'coin'});

      final index = CollectionSearchIndex.build([a, b, c, d]);
      expect(index.findRelatedFor('i1', a.data), isEmpty);
      expect(index.findRelatedFor('i3', c.data), isEmpty);
    });

    test('N6: different dealer on the same date (or same dealer on different date) must not be related', () {
      final a = CollectionRow(id: 'd1', data: {
        'Purchase Date': '2026-05-01',
        'Retailer/Website': 'Heritage Auctions',
        'item_type': 'coin',
      });
      final diffDealer = CollectionRow(id: 'd2', data: {
        'Purchase Date': '2026-05-01',
        'Retailer/Website': 'APMEX',
        'item_type': 'coin',
      });
      final diffDate = CollectionRow(id: 'd3', data: {
        'Purchase Date': '2026-05-02',
        'Retailer/Website': 'Heritage Auctions',
        'item_type': 'coin',
      });

      final index = CollectionSearchIndex.build([a, diffDealer, diffDate]);
      expect(index.findRelatedFor('d1', a.data), isEmpty);
    });

    test('N7: VAM-21 must NOT match VAM-210 (and VAM-3 must NOT match VAM-36A)', () {
      final vam210Coin = {
        'Year': '1886',
        'Denomination': 'Dollar',
        'Program/Series': 'Morgan Dollar',
        'Description': 'NGC MS63 1886 \$1 VAM-210 Top-100',
        'item_type': 'coin',
      };
      expect(CollectionSearchFilter.matchesSearchQuery(vam210Coin, 'VAM-21'), isFalse);
      expect(CollectionSearchFilter.matchesSearchQuery(vam210Coin, 'vam21'), isFalse);
      expect(CollectionSearchFilter.matchesSearchQuery(vam210Coin, 'VAM 21'), isFalse);
      expect(CollectionSearchFilter.matchesSearchQuery(vam210Coin, 'VAM-210'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(vam210Coin, 'vam210'), isTrue);

      final vam36aCoin = buildFixture078();
      expect(CollectionSearchFilter.matchesSearchQuery(vam36aCoin, 'VAM-3'), isFalse);
      expect(CollectionSearchFilter.matchesSearchQuery(vam36aCoin, 'vam3'), isFalse);
      expect(CollectionSearchFilter.matchesSearchQuery(vam36aCoin, 'VAM-36'), isFalse);
      expect(CollectionSearchFilter.matchesSearchQuery(vam36aCoin, 'VAM-36A'), isTrue);
    });

    test('N8: Peace dollar must NOT match "morgan dollar"', () {
      final peace = {
        'Year': '1922',
        'Denomination': 'Dollar',
        'Program/Series': 'Peace Dollar',
        'item_type': 'coin',
      };
      expect(CollectionSearchFilter.matchesSearchQuery(peace, 'morgan dollar'), isFalse);
    });

    test('N8b: "silver dollar" matches Dollar coins ONLY and excludes Quarter Dollar & Half Dollar', () {
      final silverQuarter = {
        'Year': '2026',
        'Denomination': 'Quarter Dollar',
        'Program/Series': 'Semiquincentennial Quarter Dollar',
        'Metal Content': '99.9% Silver',
        'Is Silver': true,
        'Description': '2026 Silver Proof Semiquincentennial Quarter Dollar',
        'item_type': 'coin',
      };
      final silverHalf = {
        'Year': '1943',
        'Denomination': 'Half Dollar',
        'Program/Series': 'Walking Liberty Half Dollar',
        'Metal Content': '90% Silver',
        'Is Silver': true,
        'Description': '1943 Walking Liberty Silver Half Dollar',
        'item_type': 'coin',
      };
      final morganDollar = {
        'Year': '1883',
        'Mint Mark': 'O',
        'Denomination': 'Dollar',
        'Program/Series': 'Morgan Dollar',
        'Is Silver': true,
        'item_type': 'coin',
      };
      final silverEagle = {
        'Year': '2025',
        'Mint Mark': 'W',
        'Denomination': r'$1',
        'Program/Series': 'American Silver Eagle',
        'Is Silver': true,
        'item_type': 'coin',
      };
      expect(CollectionSearchFilter.matchesSearchQuery(silverQuarter, 'silver dollar'), isFalse);
      expect(CollectionSearchFilter.matchesSearchQuery(silverHalf, 'silver dollar'), isFalse);
      expect(CollectionSearchFilter.matchesSearchQuery(morganDollar, 'silver dollar'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(silverEagle, 'silver dollar'), isTrue);
      // Verify "half dollar" and "quarter dollar" also stay strict to their denomination
      expect(CollectionSearchFilter.matchesSearchQuery(silverQuarter, 'half dollar'), isFalse);
      expect(CollectionSearchFilter.matchesSearchQuery(silverHalf, 'half dollar'), isTrue);
      expect(CollectionSearchFilter.matchesSearchQuery(silverHalf, 'quarter dollar'), isFalse);
      expect(CollectionSearchFilter.matchesSearchQuery(silverQuarter, 'quarter dollar'), isTrue);
    });

    test('N9: missing, null, or malformed fields never throw', () {
      final malformed = <String, dynamic>{
        'Year': null,
        'Mint Mark': 123,
        'Denomination': null,
        'Certification Number': ['not-a-string'],
        'Retailer Invoice #': null,
        'Purchase Date': 99999999,
        'Retailer/Website': null,
        'Description': null,
      };
      expect(() => CertNormalizer.extractNormalizedCerts(malformed), returnsNormally);
      expect(() => CertNormalizer.submissionPrefix(malformed), returnsNormally);
      expect(() => CollectionSearchFilter.matchesSearchQuery(malformed, '2115555-078'), returnsNormally);
      expect(() => CollectionSearchFilter.matchesSearchQuery(malformed, 'vam36a'), returnsNormally);
      expect(() => CollectionSearchFilter.matchesSearchQuery(malformed, 'morgan dollar'), returnsNormally);
      final idx = CollectionSearchIndex.build([CollectionRow(id: 'bad', data: malformed)]);
      expect(() => idx.findRelatedFor('bad', malformed), returnsNormally);
      expect(() => idx.filterAndRank(query: '2115555'), returnsNormally);
    });
  });

  group('Scope (vi) — 5,000-row synthetic performance benchmark', () {
    test('builds index, runs 20 queries, and looks up related coins within time budgets', () {
      const totalRows = 5000;
      final rows = <CollectionRow>[
        CollectionRow(id: 'real_078', data: buildFixture078()),
        CollectionRow(id: 'real_148', data: buildFixture148()),
      ];
      const seriesPool = ['Morgan Dollar', 'Peace Dollar', 'Lincoln Cent', 'Walking Liberty Half Dollar', 'Mercury Dime'];
      const denomPool = ['Dollar', 'Dollar', 'One Cent', 'Half Dollar', 'Dime'];
      const mintPool = ['', 'O', 'S', 'CC', 'D'];
      const dealerPool = ['Heritage Auctions', 'APMEX', 'GreatCollections', 'Stack\'s Bowers', 'US Mint'];

      for (var i = 2; i < totalRows; i++) {
        final sIdx = i % seriesPool.length;
        final subNum = 3000000 + (i ~/ 4);
        final lineNum = (i % 4) + 1;
        rows.add(
          CollectionRow(
            id: 'syn_$i',
            data: {
              'Year': '${1878 + (i % 148)}',
              'Mint Mark': mintPool[i % mintPool.length],
              'Denomination': denomPool[sIdx],
              'Program/Series': seriesPool[sIdx],
              'Condition': 'MS${60 + (i % 8)}',
              'Grading Service': i.isEven ? 'NGC' : 'PCGS',
              'Certification Number': i.isEven
                  ? '$subNum-${lineNum.toString().padLeft(3, '0')}'
                  : '${40000000 + i}',
              'Variety': 'VAM-${10 + (i % 200)}',
              'Retailer Invoice #': 'INV-${i ~/ 5}',
              'Purchase Date': '2026-0${(i % 9) + 1}-${((i % 28) + 1).toString().padLeft(2, '0')}',
              'Retailer/Website': dealerPool[i % dealerPool.length],
              'Description': 'Synthetic fixture coin $i ${seriesPool[sIdx]}',
              'item_type': 'coin',
            },
          ),
        );
      }

      // Warm up Dart VM JIT on 25 rows before timing steady-state 5,000-row build
      CollectionSearchIndex.build(rows.take(25).toList());

      // 1. Snapshot index build budget: < 500ms (single build per snapshot)
      final buildSw = Stopwatch()..start();
      final index = CollectionSearchIndex.build(rows);
      buildSw.stop();

      // 2. 20 diverse queries budget: average < 50ms per query
      const queries = [
        '2115555-078',
        '2115555078',
        '2115555',
        '0002115555-78',
        'vam36a',
        'VAM 21',
        'hot 50',
        'top 100',
        'morgan dollar',
        'peace dollar',
        '1883 o dollar',
        'silver dollar',
        '1883',
        'lincoln cent',
        '40001234',
        '3000100',
        'INV-120',
        'clash',
        'mpd',
        '2115556',
      ];
      final querySw = Stopwatch()..start();
      for (final q in queries) {
        index.filterAndRank(query: q);
      }
      querySw.stop();
      final avgQueryMs = querySw.elapsedMilliseconds / queries.length;

      // 3. Related lookup O(1) budget: < 10ms
      final relatedSw = Stopwatch()..start();
      final related = index.findRelatedFor('real_078', rows[0].data);
      final count = index.relatedCountFor('real_078', rows[0].data);
      relatedSw.stop();

      // Correctness sanity on the 5,000-row dataset
      expect(related.length, equals(1));
      expect(related.first.id, equals('real_148'));
      expect(count, equals(1));
      final exactHits = index.filterAndRank(query: '2115555-078');
      expect(exactHits.length, equals(1));
      expect(exactHits.first.tier, equals(SearchMatchTier.exactCert));

      // Verify budgets (print exact measured timings in test logs)
      // ignore: avoid_print
      print(
        'BENCHMARK_5000_ROWS: build=${buildSw.elapsedMilliseconds}ms (budget<500ms), '
        'avg_query=${avgQueryMs.toStringAsFixed(2)}ms (budget<50ms), '
        'related=${relatedSw.elapsedMicroseconds}us (budget<10ms)',
      );
      expect(buildSw.elapsedMilliseconds, lessThan(500));
      expect(avgQueryMs, lessThan(50.0));
      expect(relatedSw.elapsedMilliseconds, lessThan(10));
    });
  });

  group('UI Widget Tests — Exact Cert Ranking, Find Related Sheet & 60+ Touch Targets', () {
    List<DemoDocumentSnapshot> buildWidgetFixtureDocs() => [
          // Newer coin that only mentions 2115555-078 in Personal Notes (must rank BELOW exact cert!)
          DemoDocumentSnapshot('note_mention', {
            'Year': '1922',
            'Mint Mark': '',
            'Denomination': 'Dollar',
            'Program/Series': 'Peace Dollar',
            'Condition': 'MS64',
            'Personal Notes': 'Bought after seeing NGC 2115555-078',
            'Added': Timestamp.fromDate(DateTime.utc(2026, 12, 10)),
            'item_type': 'coin',
          }),
          // Older coin with exact cert 2115555-078 (must rank FIRST despite older Added timestamp!)
          DemoDocumentSnapshot(
            'coin_078',
            buildFixture078(extra: {
              'Added': Timestamp.fromDate(DateTime.utc(2026, 1, 1)),
            }),
          ),
          // Same NGC submission sibling 2115555-148
          DemoDocumentSnapshot(
            'coin_148',
            buildFixture148(extra: {
              'Added': Timestamp.fromDate(DateTime.utc(2026, 6, 1)),
            }),
          ),
        ];

    Future<void> pumpFrames(WidgetTester tester) async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 250));
    }

    testWidgets('exact cert ranks first in MyCollectionScreen & Find Related filters group cleanly', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: MyCollectionScreen(
            initialTab: 'Coins',
            initialDocsForTest: buildWidgetFixtureDocs(),
            holdCountsForTest: true,
          ),
        ),
      );
      await pumpFrames(tester);
      expect(tester.takeException(), isNull);

      // 1. Search exact cert 2115555-078: coin_078 MUST appear before note_mention, with exact-cert badge
      await tester.enterText(find.byType(TextField), '2115555-078');
      await pumpFrames(tester);
      expect(find.byKey(const Key('collection_exact_cert_rank_chip')), findsOneWidget);
      expect(find.text('Showing 2 of 3'), findsOneWidget);

      final rect078 = tester.getRect(find.text('1883O Morgan Dollar'));
      final rectNote = tester.getRect(find.text('1922 Peace Dollar'));
      // In a left-to-right GridView row, exact cert match appears first (leftmost / topmost)
      expect(rect078.top <= rectNote.top && rect078.left < rectNote.left, isTrue);

      // Clear search
      await tester.tap(find.byKey(const Key('collection_clear_filters_button')));
      await pumpFrames(tester);
      final matchCountFinder = find.byKey(const Key('collection_match_count'));
      expect(
        find.descendant(of: matchCountFinder, matching: find.text('3 coins')),
        findsOneWidget,
      );

      // 2. Tap card "Related (1)" pill on coin_078 -> opens FindRelatedCoinsSheet
      final cardRelatedBtn = find.byKey(const Key('coin_card_find_related_coin_078'));
      expect(cardRelatedBtn, findsOneWidget);
      await tester.ensureVisible(cardRelatedBtn);
      await pumpFrames(tester);
      await tester.tap(cardRelatedBtn);
      await pumpFrames(tester);

      expect(find.byKey(const Key('find_related_coins_sheet')), findsOneWidget);
      expect(find.text('Related Coins (1)'), findsOneWidget);
      expect(find.text('Same NGC Submission #2115555'), findsOneWidget);
      // Self (coin_078) must NOT appear as a related row; sibling (coin_148) MUST appear
      expect(find.byKey(const Key('find_related_row_coin_078')), findsNothing);
      final siblingRow = find.byKey(const Key('find_related_row_coin_148'));
      expect(siblingRow, findsOneWidget);
      expect(tester.getSize(siblingRow).height, greaterThanOrEqualTo(68.0));

      // Primary Filter button must be >= 56px tall for 60+ collectors
      final filterGroupBtn = find.byKey(const Key('find_related_filter_group_btn'));
      expect(filterGroupBtn, findsOneWidget);
      expect(tester.getSize(filterGroupBtn).height, greaterThanOrEqualTo(56.0));

      // Tap Filter Collection to These 2 Coins -> collection narrows to 2 of 3 + chip shown
      await tester.tap(filterGroupBtn);
      await pumpFrames(tester);
      expect(find.byKey(const Key('collection_related_filter_chip')), findsOneWidget);
      expect(find.text('Showing 2 of 3'), findsOneWidget);
      expect(find.text('1922 Peace Dollar'), findsNothing);

      // Clear Filters restores all 3
      await tester.tap(find.byKey(const Key('collection_clear_filters_button')));
      await pumpFrames(tester);
      expect(
        find.descendant(of: matchCountFinder, matching: find.text('3 coins')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('collection_related_filter_chip')), findsNothing);
    });

    testWidgets('390x844 mobile viewport renders Related badge and sheet with zero overflow', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: MyCollectionScreen(
            initialTab: 'Coins',
            initialDocsForTest: buildWidgetFixtureDocs(),
            holdCountsForTest: true,
          ),
        ),
      );
      await pumpFrames(tester);
      expect(tester.takeException(), isNull);

      final cardRelatedBtn = find.byKey(const Key('coin_card_find_related_coin_078'));
      expect(cardRelatedBtn, findsOneWidget);
      await tester.ensureVisible(cardRelatedBtn);
      await pumpFrames(tester);
      await tester.tap(cardRelatedBtn);
      await pumpFrames(tester);
      expect(tester.takeException(), isNull);
      expect(find.text('Related Coins (1)'), findsOneWidget);
    });

    testWidgets('CoinDetailScreen and UnifiedCoinDetailScreen render >=48px Find Related button', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      bool legacyTapped = false;
      final coin078 = CoinModel.fromMap(buildFixture078(), 'coin_078');
      final rows = [
        CollectionRow(id: 'coin_078', data: buildFixture078()),
        CollectionRow(id: 'coin_148', data: buildFixture148()),
      ];

      // 1. CoinDetailScreen
      await tester.pumpWidget(
        MaterialApp(
          home: CoinDetailScreen(
            coin: coin078,
            relatedCount: 1,
            onFindRelated: () => legacyTapped = true,
          ),
        ),
      );
      await pumpFrames(tester);
      final legacyBtn = find.byKey(const Key('coin_detail_find_related_btn'));
      expect(legacyBtn, findsOneWidget);
      expect(find.text('Find Related (1)'), findsOneWidget);
      expect(tester.getSize(legacyBtn).height, greaterThanOrEqualTo(48.0));
      await tester.tap(legacyBtn);
      await pumpFrames(tester);
      expect(legacyTapped, isTrue);

      // 2. UnifiedCoinDetailScreen (auto-computes from collectionRows and opens sheet)
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: UnifiedCoinDetailScreen(
              initialCoin: coin078,
              collectionRows: rows,
            ),
          ),
        ),
      );
      await pumpFrames(tester);
      final udvBtn = find.byKey(const Key('udv_find_related_btn'));
      expect(udvBtn, findsOneWidget);
      expect(find.text('Find Related (1)'), findsOneWidget);
      expect(tester.getSize(udvBtn).height, greaterThanOrEqualTo(48.0));
      await tester.tap(udvBtn);
      await pumpFrames(tester);
      expect(find.byKey(const Key('find_related_coins_sheet')), findsOneWidget);
      expect(find.text('Same NGC Submission #2115555'), findsOneWidget);
    });
  });

  group('Post-737fb4a3 Rebase Integration — NMM (P) + SD Lot SKU + NGC Cert & VAM', () {
    test('CollectionSearchIndex and matchesCollectionSearchQuery preserve NMM (P), NMM (W), Copper guard, SD SKU, NGC cert ranking, VAM, and GOUGE IN M simultaneously', () {
      final phillyVam148 = <String, dynamic>{
        'Year': '1886',
        'mint': 'Philadelphia',
        'Mint Mark': '',
        'Denomination': 'Dollar',
        'Program/Series': 'Morgan Dollar',
        'Grading Service': 'NGC',
        'Certification Number': '2115555-148',
        'Description': 'NGC MS63 1886 \$1 VAM-21 MPD GOUGE IN M Top-100',
        'Retailer Item No.': '#ST-78',
      };
      final westPointNmm = <String, dynamic>{
        'Year': '2026',
        'mint': 'West Point Mint',
        'mint_mark': '',
        'Denomination': 'Morgan Silver Dollar',
        'Theme/Subject': 'Enhanced Uncirculated',
      };
      final copper1921D = <String, dynamic>{
        'Year': '1921',
        'mint': 'Denver',
        'mint_mark': 'D',
        'Denomination': 'Peace Silver Dollar',
        'Variety': 'High Relief Copper Trial Proof',
      };

      expect(collectionCardDisplayTitle(phillyVam148), '1886 NMM (P) Morgan Dollar');
      for (final q in const [
        '2115555-148',
        '2115555148',
        'vam21',
        'VAM-21',
        'GOUGE IN M',
        'Top 100',
        'ST78',
        '#ST-78',
        'NMM (P)',
        '1886 nmm (p)',
        '(p)',
        'P',
      ]) {
        expect(
          MyCollectionScreen.matchesCollectionSearchQuery(phillyVam148, q),
          isTrue,
          reason: 'Expected phillyVam148 to match "$q"',
        );
      }
      expect(MyCollectionScreen.matchesCollectionSearchQuery(westPointNmm, 'NMM (W)'), isTrue);
      expect(MyCollectionScreen.matchesCollectionSearchQuery(westPointNmm, '2026 nmm (w)'), isTrue);
      expect(MyCollectionScreen.matchesCollectionSearchQuery(copper1921D, 'p'), isFalse);
      expect(MyCollectionScreen.matchesCollectionSearchQuery(copper1921D, '(p)'), isFalse);
      expect(MyCollectionScreen.matchesCollectionSearchQuery(copper1921D, '1921 nmm (p)'), isFalse);

      final index = CollectionSearchIndex.build([
        CollectionRow(id: 'wp', data: westPointNmm),
        CollectionRow(id: 'c21d', data: copper1921D),
        CollectionRow(id: 'p148', data: phillyVam148),
      ]);
      final nmmPRanked = index.filterAndRank(query: '1886 nmm (p)');
      expect(nmmPRanked.map((r) => r.row.id).toList(), ['p148']);
      final exactCertRanked = index.filterAndRank(query: '2115555-148');
      expect(exactCertRanked.first.row.id, 'p148');
      expect(exactCertRanked.first.tier, SearchMatchTier.exactCert);
    });
  });
}
