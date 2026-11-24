import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:numista_ai/constants.dart';
import 'package:numista_ai/models/custom_report_models.dart';
import 'package:numista_ai/screens/custom_reports_screen.dart';
import 'package:numista_ai/services/custom_report_engine.dart';
import 'package:numista_ai/services/custom_report_entitlement.dart';
import 'package:numista_ai/services/custom_report_exporter.dart';
import 'package:numista_ai/services/custom_report_service.dart';
import 'package:numista_ai/services/guest_seed_service.dart';
import 'package:numista_ai/services/http_auth_client.dart';
import 'package:numista_ai/services/melt_value_service.dart';

/// Automated P10 all-rows display scanner for report outputs (Plan A v1.1 §7.3).
/// Returns list of any display-hygiene violations found; 0 findings = PASS.
List<String> runP10DisplayScan({
  required List<String> lines,
  required List<String> forbiddenWholesaleSentinels,
}) {
  final findings = <String>[];
  final rawBoolRe = RegExp(r'\b(true|false)\b', caseSensitive: false);
  final rawNullRe = RegExp(r'\b(null|none|nan|undefined)\b', caseSensitive: false);
  final rawIdRe = RegExp(r'\b(doc_|demo_|rpt_)[A-Za-z0-9_\-]+\b|users/[A-Za-z0-9@._\-]+');
  final firestoreUidRe = RegExp(r'\b(?=[A-Za-z0-9]{20,28}\b)(?=.*[a-z])(?=.*[A-Z])(?=.*\d)[A-Za-z0-9]{20,28}\b');
  // Unformatted currency >= 1000 without comma (e.g. $1250.00)
  final unformattedCurrencyRe = RegExp(r'\$\d{4,}(?:\.\d{2})?');
  // Unformatted integer count >= 1000 outside years/URLs/timestamps
  final unformattedCountRe = RegExp(r'(?:^|\s|,)(\d{4,})(?:\s|,|$)');

  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (rawBoolRe.hasMatch(line)) {
      findings.add('Line ${i + 1}: raw boolean token in "$line"');
    }
    if (rawNullRe.hasMatch(line)) {
      findings.add('Line ${i + 1}: raw null/None/NaN token in "$line"');
    }
    if (rawIdRe.hasMatch(line)) {
      findings.add('Line ${i + 1}: internal ID token in "$line"');
    }
    if (firestoreUidRe.hasMatch(line)) {
      findings.add('Line ${i + 1}: Firestore-like UID token in "$line"');
    }
    if (unformattedCurrencyRe.hasMatch(line)) {
      findings.add('Line ${i + 1}: unformatted currency >= 1000 in "$line"');
    }
    for (final m in unformattedCountRe.allMatches(line)) {
      final token = m.group(1)!;
      final asInt = int.tryParse(token);
      // Allow 4-digit calendar/coin years (1700–2099)
      if (asInt != null && asInt >= 1700 && asInt <= 2099) continue;
      findings.add('Line ${i + 1}: unformatted number >= 1000 ("$token") in "$line"');
    }
    for (final secret in forbiddenWholesaleSentinels) {
      if (line.contains(secret)) {
        findings.add('Line ${i + 1}: forbidden Greysheet wholesale sentinel "$secret" leaked in "$line"');
      }
    }
  }
  return findings;
}

void main() {
  final fixedNowUtc = DateTime.utc(2026, 11, 23, 21, 5, 0);
  final fixedSpot = SpotPricesMeta(
    prices: const {
      'Silver': 35.0,
      'Gold': 3100.0,
      'Platinum': 1000.0,
      'Palladium': 1000.0,
    },
    asOfUtc: DateTime.utc(2026, 11, 23, 20, 50, 0),
    isDemoSample: false,
  );

  /// Deterministic 8-item fixture per Plan A v1.1 §7.2 (plus Q3 currency check).
  List<ReportSourceItem> buildDeterministicFixture() {
    return [
      // 1. 2x 1921 Morgan Dollars (0.77344 oz each = 1.54688 oz Ag)
      ReportSourceItem(
        docId: 'doc_morgan_1921',
        category: 'coin',
        isWishlist: false,
        rawData: {
          'Year': '1921',
          'Mint Mark': 'S',
          'Denomination': 'Dollar',
          'Program/Series': 'Morgan Dollar',
          'Metal Content': '90% Silver',
          'Condition': 'MS64',
          'Grading Service': 'PCGS',
          'Quantity': 2,
          'Purchase Cost': '40.00',
          'AI Estimated Value': '\$60.00',
          'greysheetBid': 41.23,
          'greysheetAsk': 45.67,
          'Storage Location': 'Home Safe #1',
          'Notes': 'Nice luster',
          'Country': 'USA',
        },
      ),
      // 2. 1x 2024 Silver Eagle (1.0 oz Ag)
      ReportSourceItem(
        docId: 'doc_ase_2024',
        category: 'coin',
        isWishlist: false,
        rawData: {
          'Year': '2024',
          'Mint Mark': 'W',
          'Denomination': 'Dollar',
          'Program/Series': 'American Silver Eagle',
          'Metal Content': '.999 Fine Silver',
          'Condition': 'MS70',
          'Grading Service': 'NGC',
          'Quantity': 1,
          'Purchase Cost': '38.00',
          'AI Estimated Value': '\$42.00',
          'Storage Location': 'Home Safe #1',
          'Notes': 'First strike',
          'Country': 'USA',
        },
      ),
      // 3. 1x 1908 St. Gaudens $20 Gold (0.96750 oz Au)
      ReportSourceItem(
        docId: 'doc_stgaudens_1908',
        category: 'coin',
        isWishlist: false,
        rawData: {
          'Year': '1908',
          'Mint Mark': '',
          'Denomination': '\$20',
          'Program/Series': 'St. Gaudens Double Eagle',
          'Metal Content': '90% Gold',
          'Condition': 'MS63',
          'Grading Service': 'PCGS',
          'Quantity': 1,
          'Purchase Cost': '2100.00',
          'AI Estimated Value': '\$3,250.00',
          'Storage Location': 'Bank Box A',
          'Notes': 'No motto',
          'Country': 'USA',
        },
      ),
      // 4. 1x Clad Quarter (0 oz)
      ReportSourceItem(
        docId: 'doc_clad_1995',
        category: 'coin',
        isWishlist: false,
        rawData: {
          'Year': '1995',
          'Mint Mark': 'D',
          'Denomination': 'Quarter Dollar',
          'Program/Series': 'Washington Quarter',
          'Metal Content': 'Copper-Nickel Clad',
          'Condition': 'Ungraded',
          'Quantity': 1,
          'Purchase Cost': '0.25',
          'AI Estimated Value': 'Pending',
          'Storage Location': 'Binder 2',
          'Notes': '',
          'Country': 'USA',
        },
      ),
      // 5. 1x Stale CPG coin (priceLastUpdated = 48h ago; legacy Bid-CPG range must NOT leak)
      ReportSourceItem(
        docId: 'doc_stale_cpg_coin',
        category: 'coin',
        isWishlist: false,
        rawData: {
          'Year': '1922',
          'Mint Mark': 'P',
          'Denomination': 'Dollar',
          'Program/Series': 'Peace Dollar',
          'Metal Content': '90% Silver',
          'Condition': 'AU58',
          'Quantity': 1,
          'Purchase Cost': '30.00',
          'cpgRetail': 99.99,
          'greysheetBid': 66.66,
          'greysheetAsk': 77.77,
          'AI Estimated Value': '\$66.66 - \$99.99',
          'priceLastUpdated': fixedNowUtc.subtract(const Duration(hours: 48)),
          'Storage Location': 'Home Safe #1',
          'Notes': 'Inherited',
          'Country': 'USA',
        },
      ),
      // 6. 1x Fresh CPG coin (priceLastUpdated = 2h ago)
      ReportSourceItem(
        docId: 'doc_fresh_cpg_coin',
        category: 'coin',
        isWishlist: false,
        rawData: {
          'Year': '1964',
          'Mint Mark': 'D',
          'Denomination': 'Half Dollar',
          'Program/Series': 'Kennedy Half Dollar',
          'Metal Content': '90% Silver',
          'Condition': 'MS65',
          'Quantity': 1,
          'Purchase Cost': '15.00',
          'cpgRetail': 25.00,
          'greysheetBid': 16.51,
          'greysheetAsk': 18.73,
          'priceLastUpdated': fixedNowUtc.subtract(const Duration(hours: 2)),
          'Storage Location': 'Home Safe #1',
          'Notes': '=SUM(A1:A2) formula test',
          'Country': 'USA',
        },
      ),
      // 7. 1x Banknote / Currency (Q3 Option A)
      ReportSourceItem(
        docId: 'doc_note_1934',
        category: 'currency',
        isWishlist: false,
        rawData: {
          'Year': '1934',
          'Denomination': '\$20 Silver Certificate',
          'Program/Series': 'US Silver Certificates',
          'Condition': 'EPQ65',
          'Grading Service': 'PMG',
          'Quantity': 1,
          'Purchase Cost': '120.00',
          'AI Estimated Value': '\$185.00',
          'Storage Location': 'Bank Box A',
          'Notes': 'Crisp note',
          'Country': 'USA',
        },
      ),
      // 8. 1x Wishlist item (excluded from default Owned report)
      ReportSourceItem(
        docId: 'doc_wish_1893s',
        category: 'coin',
        isWishlist: true,
        rawData: {
          'Year': '1893',
          'Mint Mark': 'S',
          'Denomination': 'Dollar',
          'Program/Series': 'Morgan Dollar',
          'Metal Content': '90% Silver',
          'Condition': 'VF20',
          'Quantity': 1,
          'Purchase Cost': '0.00',
          'AI Estimated Value': '\$4,500.00',
          'Storage Location': '',
          'Notes': 'Key date wishlist',
          'Country': 'USA',
        },
      ),
    ];
  }

  group('Plan A §7.2 — Deterministic 8-Item Fixture Numeric Totals & CPG Compliance', () {
    test('Exact troy oz weights for 2x 1921 Morgan + 1x 2024 ASE and 1x 1908 St. Gaudens', () {
      final morganOz = MeltValueService.troyOzPureMetal(
        metalContent: '90% Silver',
        denomination: 'Dollar',
        programSeries: 'Morgan Dollar',
        qty: 2,
      );
      final aseOz = MeltValueService.troyOzPureMetal(
        metalContent: '.999 Fine Silver',
        denomination: 'Dollar',
        programSeries: 'American Silver Eagle',
        qty: 1,
      );
      final stGaudensOz = MeltValueService.troyOzPureMetal(
        metalContent: '90% Gold',
        denomination: '\$20',
        programSeries: 'St. Gaudens Double Eagle',
        qty: 1,
      );
      final cladOz = MeltValueService.troyOzPureMetal(
        metalContent: 'Copper-Nickel Clad',
        denomination: 'Quarter Dollar',
        qty: 1,
      );

      expect(morganOz, closeTo(1.54688, 0.00001));
      expect(aseOz, closeTo(1.0, 0.00001));
      expect((morganOz ?? 0) + (aseOz ?? 0), closeTo(2.54688, 0.00001));
      expect(stGaudensOz, closeTo(0.96750, 0.00001));
      expect(cladOz, isNull);
    });

    test('Full owned report computes exact weights, melt USD, cost sum, value sum, excludes stale CPG and wholesale', () async {
      final items = buildDeterministicFixture();
      final def = CustomReportDefinition(
        id: 'test_full_owned',
        name: 'Full Owned Collection Audit',
        filters: const ReportFilter(ownership: 'owned'),
        columns: ReportColumn.values,
        sortBy: ReportSortBy.yearAsc,
        groupBy: ReportGroupBy.series,
        includeTotals: true,
      );

      final result = CustomReportEngine.evaluate(
        definition: def,
        items: items,
        spotMeta: fixedSpot,
        nowUtc: fixedNowUtc,
      );

      // 7 owned items (wishlist item #8 excluded); 2x Morgan -> total qty = 8
      expect(result.rows.length, 7);
      expect(result.grandTotals.uniqueItemCount, 7);
      expect(result.grandTotals.totalQuantity, 8);

      // Silver oz: 2*0.77344 (Morgan) + 1.0 (ASE) + 0.77344 (Peace) + 0.36169 (1964 Half) = 3.68201 oz
      expect(result.grandTotals.totalSilverOz, closeTo(3.68201, 0.0001));
      // Gold oz: 1 * 0.96750 (St. Gaudens $20)
      expect(result.grandTotals.totalGoldOz, closeTo(0.96750, 0.0001));

      // Exact melt USD at Ag=$35, Au=$3100:
      // Silver melt = 3.68201 * 35 = 128.87035
      // Gold melt = 0.96750 * 3100 = 2999.25
      // Total melt = 3128.12035
      expect(result.grandTotals.totalMeltUsd, closeTo(3128.12035, 0.01));

      // Exact purchase cost sum:
      // 2*40 + 38 + 2100 + 0.25 + 30 + 15 + 120 = 2383.25
      expect(result.grandTotals.totalCostUsd, closeTo(2383.25, 0.001));

      // Stale CPG Peace Dollar (48h old):
      // - MUST be excluded from CPG ($99.99) AND MUST NOT use legacy range ($66.66 - $99.99)
      // - Falls back to live melt = 0.77344 * 35 = 27.0704
      expect(result.staleCpgCoinIds, equals(['doc_stale_cpg_coin']));
      final staleRow = result.rows.firstWhere((r) => r.docId == 'doc_stale_cpg_coin');
      expect(staleRow.isStaleCpg, isTrue);
      expect(staleRow.isFreshCpg, isFalse);
      expect(staleRow.estimatedUsd, closeTo(27.0704, 0.01));
      expect(staleRow.notesDisplay, contains('CPG price >24h old — not shown'));

      // Fresh CPG Kennedy Half (2h old) uses CPG Retail $25.00
      final freshRow = result.rows.firstWhere((r) => r.docId == 'doc_fresh_cpg_coin');
      expect(freshRow.isFreshCpg, isTrue);
      expect(freshRow.isStaleCpg, isFalse);
      expect(freshRow.estimatedUsd, closeTo(25.00, 0.001));
      expect(result.hasFreshCpgPrices, isTrue);

      // Exact Estimated Value sum:
      // Morgan 2*60=120 + ASE 42 + StGaudens 3250 + Clad face 0.25 + Stale Peace melt 27.0704 + Fresh Half CPG 25 + Note 185 = 3649.3204
      expect(result.grandTotals.totalEstimatedUsd, closeTo(3649.3204, 0.01));

      // Verify CSV + PDF outputs + P10 all-rows display scan
      final csv = CustomReportExporter.buildCsv(result);
      final pdfLines = CustomReportExporter.extractPdfRenderedLines(result);
      final pdfBytes = await CustomReportExporter.buildPdfBytes(result);

      expect(pdfBytes.length, greaterThan(500));
      expect(String.fromCharCodes(pdfBytes.take(5)), '%PDF-');
      expect(csv.startsWith('\uFEFF'), isTrue);

      // Formula injection neutralization in CSV
      expect(csv, contains("'=SUM(A1:A2) formula test"));

      // Mandatory header & attribution checks in CSV & PDF
      expect(csv, contains('Full Owned Collection Audit'));
      expect(csv, contains('Spot prices as of'));
      expect(csv, contains('Greysheet.com'));
      expect(csv, contains('https://www.greysheet.com'));

      final pdfJoined = pdfLines.join('\n');
      expect(pdfJoined, contains('Full Owned Collection Audit'));
      expect(pdfJoined, contains('Spot prices as of'));
      expect(pdfJoined, contains('Greysheet.com'));
      expect(pdfJoined, contains('https://www.greysheet.com'));

      // Forbidden Greysheet wholesale Bid/Ask & stale CPG sentinels
      const forbidden = ['41.23', '45.67', '66.66', '77.77', '99.99', '16.51', '18.73'];

      // Run P10 scan on ALL preview rows, PDF rendered lines, and CSV lines
      final previewCellLines = result.rows
          .map((r) => def.columns
              .map((c) => r.cellValue(c, CustomReportEngine.formatInt))
              .join(' | '))
          .toList();

      expect(
        runP10DisplayScan(lines: previewCellLines, forbiddenWholesaleSentinels: forbidden),
        isEmpty,
        reason: 'P10 scan on on-screen preview rows must have 0 findings',
      );
      expect(
        runP10DisplayScan(lines: pdfLines, forbiddenWholesaleSentinels: forbidden),
        isEmpty,
        reason: 'P10 scan on PDF rendered text lines must have 0 findings',
      );
      expect(
        runP10DisplayScan(
          lines: csv.replaceFirst('\uFEFF', '').split('\n'),
          forbiddenWholesaleSentinels: forbidden,
        ),
        isEmpty,
        reason: 'P10 scan on CSV output lines must have 0 findings',
      );
    });

    test('Wishlist filter returns wishlist item only when selected', () {
      final items = buildDeterministicFixture();
      final wishDef = CustomReportDefinition(
        id: 'test_wish',
        name: 'My Silver Wishlist',
        filters: const ReportFilter(metals: ['silver'], ownership: 'wishlist'),
        columns: const [ReportColumn.name, ReportColumn.year, ReportColumn.estimatedValue],
      );
      final res = CustomReportEngine.evaluate(
        definition: wishDef,
        items: items,
        spotMeta: fixedSpot,
        nowUtc: fixedNowUtc,
      );
      expect(res.rows.length, 1);
      expect(res.rows.first.year, '1893');
      expect(res.rows.first.estimatedDisplay, '\$4,500.00');
    });

    test('All 4 ready-made starters exist with expected first starter name', () {
      expect(CustomReportDefinition.builtInStarters.length, 4);
      expect(
        CustomReportDefinition.builtInStarters.first.name,
        'All Silver Coins with Weights & Prices',
      );
    });
  });

  group('Plan A §6.1 — Founding Beta Lifetime Standing Rule (Bigger-Wins)', () {
    test('Founding Beta / Lifetime / Estate accounts get full access even when stripe_tier is absent or free', () {
      final cases = [
        CustomReportEntitlement.resolve(
          isDemoMode: false,
          userDocData: {'beta_tester': true, 'stripe_tier': 'free'},
        ),
        CustomReportEntitlement.resolve(
          isDemoMode: false,
          userDocData: {'is_lifetime_family_estate': true},
        ),
        CustomReportEntitlement.resolve(
          isDemoMode: false,
          userDocData: {'is_ai_qc_account': true, 'stripe_tier': 'free'},
        ),
        CustomReportEntitlement.resolve(
          isDemoMode: false,
          userDocData: const {},
          authCreationUtc: DateTime.utc(2026, 12, 15, 4, 59, 59),
          isAnonymous: false,
        ),
        CustomReportEntitlement.resolve(
          isDemoMode: false,
          userDocData: {'stripe_tier': 'estate'},
        ),
        CustomReportEntitlement.resolve(
          isDemoMode: false,
          userDocData: {'stripe_tier': 'pro'},
        ),
      ];

      for (final ent in cases) {
        expect(ent.hasFullAccess, isTrue);
        expect(ent.canPrint, isTrue);
        expect(ent.canUseCustomBuilder, isTrue);
        expect(ent.canSaveOrEdit, isTrue);
        expect(ent.canDownloadPdf, isTrue);
        expect(ent.canDownloadCsv, isTrue);
      }
    });

    test('Post-cutoff Free account gets Q1 Option A (4 starters + Print, gated PDF/CSV/Save)', () {
      final ent = CustomReportEntitlement.resolve(
        isDemoMode: false,
        userDocData: {'stripe_tier': 'free'},
        authCreationUtc: DateTime.utc(2026, 12, 15, 5, 0, 0),
        isAnonymous: false,
      );
      expect(ent.isDemo, isFalse);
      expect(ent.hasFullAccess, isFalse);
      expect(ent.canRunStarters, isTrue);
      expect(ent.canPrint, isTrue);
      expect(ent.canUseCustomBuilder, isFalse);
      expect(ent.canSaveOrEdit, isFalse);
      expect(ent.canDownloadPdf, isFalse);
      expect(ent.canDownloadCsv, isFalse);
    });
  });

  group('Plan A §7.1 — P5 Exact-Request Outbound HTTP Tests', () {
    tearDown(() {
      HttpAuthClient.tokenProviderOverride = null;
      HttpAuthClient.httpClientOverride = null;
      GuestSeedService.setDemoActiveForTest(false);
    });

    test('P5: fetchSpotPricesWithMeta sends exact GET /api/v1/spot_prices/meta request', () async {
      GuestSeedService.setDemoActiveForTest(false);
      http.Request? captured;
      final mockClient = MockClient((req) async {
        captured = req;
        return http.Response(
          jsonEncode({
            'prices': {'Gold': 3125.0, 'Silver': 36.5, 'Platinum': 1020.0, 'Palladium': 990.0},
            'updated_at': 1763931000.0,
            'as_of_iso': '2026-11-23T20:50:00Z',
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      HttpAuthClient.tokenProviderOverride = () async => null;
      final meta = await CustomReportService.fetchSpotPricesWithMeta(client: mockClient);

      expect(captured, isNotNull);
      expect(captured!.method, 'GET');
      expect(captured!.url.toString(), '$kApiBaseUrl/api/v1/spot_prices/meta');
      expect(captured!.headers['Content-Type'], contains('application/json'));
      expect(meta.isDemoSample, isFalse);
      expect(meta.prices['Silver'], 36.5);
      expect(meta.prices['Gold'], 3125.0);
      expect(meta.asOfUtc, DateTime.utc(2026, 11, 23, 20, 50, 0));
    });

    test('P5: refreshStaleCpgPrices sends exact POST /api/greysheet/refresh with Bearer token & body', () async {
      GuestSeedService.setDemoActiveForTest(false);
      final captured = <http.Request>[];
      final mockClient = MockClient((req) async {
        captured.add(req);
        return http.Response(jsonEncode({'status': 'ok'}), 200);
      });

      HttpAuthClient.tokenProviderOverride = () async => 'firebase_test_jwt_123';
      final refreshed = await CustomReportService.refreshStaleCpgPrices(
        userId: 'collector@example.com',
        coinIds: const ['coin_stale_a', 'coin_stale_b'],
        client: mockClient,
      );

      expect(refreshed, 2);
      expect(captured.length, 2);
      expect(captured[0].method, 'POST');
      expect(captured[0].url.toString(), '$kApiBaseUrl/api/greysheet/refresh');
      expect(captured[0].headers['Authorization'], 'Bearer firebase_test_jwt_123');
      expect(captured[0].headers['Content-Type'], contains('application/json'));
      expect(
        jsonDecode(captured[0].body),
        equals({'user_id': 'collector@example.com', 'coin_id': 'coin_stale_a'}),
      );
      expect(
        jsonDecode(captured[1].body),
        equals({'user_id': 'collector@example.com', 'coin_id': 'coin_stale_b'}),
      );
    });
  });

  group('Plan A §7.4 + CoS/SAG/Gemini N1 — Demo Mode Isolation & Exact CTA', () {
    testWidgets(
      'Demo mode via setDemoActiveForTest(true) shows read-only sample preview, zero HTTP/Firestore calls, and blocks Print/Save/Edit/PDF/CSV with exact CTA',
      (tester) async {
        int httpCallCount = 0;
        HttpAuthClient.httpClientOverride = MockClient((req) async {
          httpCallCount++;
          throw StateError('Demo mode must make ZERO HTTP calls! Tried: ${req.url}');
        });

        // CoS N1 / SAG N1 / Gemini Advisory 1: explicitly activate Demo via setDemoActiveForTest(true)
        GuestSeedService.setDemoActiveForTest(true);
        GuestSeedService.setDemoCoinCacheForTest([
          {
            'Year': '1921',
            'Mint Mark': 'S',
            'Denomination': 'Dollar',
            'Program/Series': 'Morgan Dollar',
            'Metal Content': '90% Silver',
            'Condition': 'MS64',
            'Quantity': '1',
            'Purchase Cost': '45.00',
            'AI Estimated Value': '\$62.00',
            'Storage Location': 'Demo Safe',
            'Country': 'USA',
          },
        ]);

        addTearDown(() {
          GuestSeedService.setDemoActiveForTest(false);
          HttpAuthClient.httpClientOverride = null;
        });

        expect(GuestSeedService.isBrowseDemoMode, isTrue);

        tester.view.physicalSize = const Size(1440, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(body: CustomReportsScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // Zero backend HTTP calls during load
        expect(httpCallCount, 0);

        // Read-only on-screen sample preview rendered from cachedDemoSnapshot with Demo Sample Prices
        expect(find.textContaining('Demo Sample Prices'), findsOneWidget);
        expect(find.textContaining('1921 Morgan Dollar'), findsWidgets);

        // Service-level hard guards also block in Demo mode
        expect(
          () => CustomReportService.saveReport(CustomReportDefinition.builtInStarters.first),
          throwsStateError,
        );
        expect(
          () => CustomReportService.deleteReport('rpt_1'),
          throwsStateError,
        );
        expect(
          () => CustomReportService.refreshStaleCpgPrices(
            userId: 'demo',
            coinIds: const ['coin_1'],
          ),
          throwsStateError,
        );

        // Tap EVERY blocked button: Print, Download PDF, Download CSV, Save Report, Edit
        for (final keyName in [
          'custom_reports_print_btn',
          'custom_reports_pdf_btn',
          'custom_reports_csv_btn',
          'custom_reports_save_btn',
          'custom_reports_edit_btn',
        ]) {
          final finder = find.byKey(Key(keyName));
          await tester.ensureVisible(finder);
          await tester.tap(finder);
          await tester.pumpAndSettle();

          expect(
            find.text('Create a free account to generate reports.'),
            findsOneWidget,
            reason: 'Button $keyName must display exact Demo CTA',
          );

          // Dismiss dialog
          await tester.tap(find.text('Keep Browsing'));
          await tester.pumpAndSettle();
        }

        // Still ZERO HTTP calls after all interactions
        expect(httpCallCount, 0);
      },
    );
  });

  group('Plan A Q2 & Gemini Advisory 3 — Manual Stale CPG Banner & 60+ Accessibility', () {
    testWidgets(
      'Shows manual refresh banner with ZERO silent auto-refresh; button height >= 56px',
      (tester) async {
        GuestSeedService.setDemoActiveForTest(false);
        int manualRefreshCalls = 0;
        List<String> refreshedIds = const [];

        tester.view.physicalSize = const Size(1440, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: CustomReportsScreen(
                initialItems: buildDeterministicFixture(),
                initialSpotMeta: fixedSpot,
                initialEntitlement: CustomReportEntitlement.resolve(
                  isDemoMode: false,
                  userDocData: {'is_lifetime_family_estate': true},
                ),
                initialSavedReports: const [],
                onRefreshCpgOverride: (ids) async {
                  manualRefreshCalls++;
                  refreshedIds = ids;
                  return ids.length;
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // ZERO silent auto-refresh on load
        expect(manualRefreshCalls, 0);

        // Manual refresh banner visible
        expect(find.byKey(const Key('stale_cpg_refresh_banner')), findsOneWidget);
        expect(
          find.textContaining('have prices older than 24 hours — click Refresh CPG Prices'),
          findsOneWidget,
        );

        // Verify Gemini Advisory 3: primary action buttons are 56px tall
        for (final keyName in [
          'custom_reports_print_btn',
          'custom_reports_pdf_btn',
          'custom_reports_csv_btn',
          'custom_reports_save_btn',
        ]) {
          final size = tester.getSize(find.byKey(Key(keyName)));
          expect(size.height, greaterThanOrEqualTo(56.0),
              reason: '$keyName must be >= 56px tall for 60+ accessibility');
        }

        // Clicking manual button triggers refresh exactly once with stale coin ID
        final refreshBtn = find.byKey(const Key('refresh_cpg_prices_btn'));
        await tester.ensureVisible(refreshBtn);
        await tester.tap(refreshBtn);
        await tester.pumpAndSettle();

        expect(manualRefreshCalls, 1);
        expect(refreshedIds, equals(['doc_stale_cpg_coin']));
      },
    );
  });
}
