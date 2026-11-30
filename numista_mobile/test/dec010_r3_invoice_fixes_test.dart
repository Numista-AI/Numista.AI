import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:numista_ai/models/coin_model.dart';
import 'package:numista_ai/screens/coin_detail_screen.dart';
import 'package:numista_ai/screens/review_hub_screen.dart';
import 'package:numista_ai/services/http_auth_client.dart';

CoinModel _usMintCoinWithFee() {
  return CoinModel.fromMap({
    'Year': '2026',
    'Mint Mark': 'S',
    'mint': 'San Francisco',
    'Denomination': 'Set',
    'Program/Series': '2026 United States Mint Proof Set',
    'Quantity': 2,
    'Cost': 107.0,
    'Purchase Cost': 107.0,
    'allocated_fees': 9.95,
    'shipping_fee': 9.95,
    'allocated_fee_cents': 995,
    'allocated_fee_per_unit_cents': [498, 497],
    'allocated_fee_scope': 'order_line',
    'Purchase Date': '2026-11-18',
    'Retailer/Website': 'United States Mint',
    'Retailer Invoice #': 'USM25258130',
    'Retailer Item No.': '26RG',
    'ai_estimated_value': r'$125.00',
    'source': 'bulk_import',
    'source_file': 'invoice_fixture.pdf',
    'import_session_id': 'sess_1795908248446_1hf3jp',
    'receipt_id': 'rec_invoice_fixture_o2',
  }, '26efeb1b511debf5ffbf2a0c092837758b72fa35');
}

CoinModel _usMintCoinNoFee() {
  return CoinModel.fromMap({
    'Year': '2026',
    'Mint Mark': 'S',
    'mint': 'San Francisco',
    'Denomination': 'Set',
    'Program/Series': '2026 United States Mint Proof Set',
    'Quantity': 2,
    'Cost': 107.0,
    'Purchase Cost': 107.0,
    'allocated_fees': 0.0,
    'allocated_fee_cents': 0,
    'allocated_fee_per_unit_cents': [0, 0],
    'allocated_fee_scope': 'order_line',
    'Purchase Date': '2026-11-19',
    'Retailer/Website': 'United States Mint',
    'Retailer Invoice #': 'USM25343756',
    'Retailer Item No.': '26RG',
    'source': 'bulk_import',
    'source_file': 'invoice_fixture.pdf',
    'import_session_id': 'sess_1795908248446_1hf3jp',
    'receipt_id': 'rec_invoice_fixture_o1',
  }, '53b39c78451e75d65c478f3a9d039a80f99befd5');
}

void main() {
  tearDown(() {
    HttpAuthClient.httpClientOverride = null;
    HttpAuthClient.tokenProviderOverride = null;
  });

  group('T1 — U8 CoinModel & CoinDetailScreen fee-inclusive cost and \$ formatting', () {
    test('CoinModel parses and preserves allocated fee fields in toFirestore()', () {
      final coin = _usMintCoinWithFee();
      expect(coin.purchaseCost, '107.0');
      expect(coin.allocatedFees, closeTo(9.95, 0.001));
      expect(coin.allocatedFeeCents, 995);
      expect(coin.allocatedFeePerUnitCents, [498, 497]);
      expect(coin.allocatedFeeScope, 'order_line');
      expect(coin.effectiveQuantity, 2);
      expect(coin.effectivePerUnitFee, closeTo(4.98, 0.001));
      expect(coin.feeInclusiveUnitCost, closeTo(111.98, 0.001));
      expect(coin.totalLandedOrderCost, closeTo(223.95, 0.001));
      expect(CoinModel.formatDollarString('107'), r'$107.00');
      expect(CoinModel.formatDollarString('UKN'), 'UKN');

      final serialized = coin.toFirestore();
      expect(serialized['allocated_fees'], closeTo(9.95, 0.001));
      expect(serialized['allocated_fee_cents'], 995);
      expect(serialized['allocated_fee_per_unit_cents'], [498, 497]);
      expect(serialized['allocated_fee_scope'], 'order_line');
    });

    testWidgets('FinancialsTab and ProvenanceTab show \$111.98 + \$9.95 fee breakdown and \$107.00 without fee', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final withFee = _usMintCoinWithFee();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FinancialsTab(
              coin: withFee,
              spotPrices: const {},
              onCacToggled: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text(r'$111.98'), findsOneWidget);
      expect(find.text('107'), findsNothing);
      final breakdownFinder = find.byKey(const Key('acquisition_cost_fee_breakdown'));
      expect(breakdownFinder, findsOneWidget);
      final breakdownText = tester.widget<Text>(breakdownFinder).data ?? '';
      expect(breakdownText, r'$107.00 + $9.95 order fee ($4.98/ea)');
      expect(breakdownText.contains(r'$19.90'), isFalse);

      // ProvenanceTab for fee-bearing order
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProvenanceTab(
              coin: withFee,
              skipFirestoreRefresh: true,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text(r'$107.00 ($107.00 x 2 = $214.00)'), findsOneWidget);
      expect(find.text('Shipping / Order Fee:'), findsOneWidget);
      expect(find.text(r'$9.95 order fee ($4.98/ea)'), findsOneWidget);
      expect(find.text('Total Landed Cost:'), findsOneWidget);
      expect(find.text(r'$223.95 ($111.98/ea)'), findsOneWidget);

      // Coin with zero allocated fee renders clean $107.00 and no fee rows
      final noFee = _usMintCoinNoFee();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FinancialsTab(
              coin: noFee,
              spotPrices: const {},
              onCacToggled: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text(r'$107.00'), findsOneWidget);
      expect(find.byKey(const Key('acquisition_cost_fee_breakdown')), findsNothing);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProvenanceTab(
              coin: noFee,
              skipFirestoreRefresh: true,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Shipping / Order Fee:'), findsNothing);
      expect(find.text(r'$107.00 ($107.00 x 2 = $214.00)'), findsOneWidget);
    });
  });

  group('T2 — Review Hub Paper Trail drawer grammar & totals', () {
    test('formatPaperTrailSubtitle and formatPaperTrailHeaderSummary format singular/plural and totals', () {
      expect(
        ReviewHubScreen.formatPaperTrailSubtitle({
          'invoice_number': 'USM25258130',
          'total_amount': 223.95,
          'linked_units_count': 2,
          'linked_coins_count': 1,
        }, '2026-11-18'),
        r'Ingested: 2026-11-18 • USM25258130 • Total: $223.95 • Linked: 2 coins',
      );
      expect(
        ReviewHubScreen.formatPaperTrailSubtitle({
          'invoice_number': 'USM25343756',
          'total_amount': 214.0,
          'linked_units_count': 1,
          'linked_coins_count': 1,
        }, '2026-11-19'),
        r'Ingested: 2026-11-19 • USM25343756 • Total: $214.00 • Linked: 1 coin',
      );
      expect(
        ReviewHubScreen.formatPaperTrailHeaderSummary([
          {'total_amount': 223.95},
          {'total_amount': 214.0},
        ]),
        r'2 documents • Combined Total: $437.95',
      );
    });

    testWidgets('PaperTrailReceiptsDialogContent renders singular/plural grammar, row totals, and combined header', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      HttpAuthClient.tokenProviderOverride = () async => 'test-token';
      HttpAuthClient.httpClientOverride = MockClient((req) async {
        expect(req.method, 'GET');
        return http.Response(
          jsonEncode({
            'receipts': [
              {
                'receipt_id': 'rec_invoice_fixture_o2',
                'original_filename': 'invoice_fixture.pdf',
                'uploaded_at': '2026-11-28T12:00:00Z',
                'invoice_number': 'USM25258130',
                'total_amount': 223.95,
                'linked_units_count': 2,
                'linked_coins_count': 1,
              },
              {
                'receipt_id': 'rec_invoice_fixture_o1',
                'original_filename': 'invoice_fixture.pdf',
                'uploaded_at': '2026-11-28T12:00:00Z',
                'invoice_number': 'USM25343756',
                'total_amount': 214.00,
                'linked_units_count': 1,
                'linked_coins_count': 1,
              },
            ],
          }),
          200,
        );
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: PaperTrailReceiptsDialogContent(
              userEmail: 'collector-test-r3',
              apiUrl: 'https://api.example.invalid',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final headerText = tester.widget<Text>(find.byKey(const Key('paper_trail_summary_header'))).data ?? '';
      expect(headerText, r'2 documents • Combined Total: $437.95');
      expect(find.textContaining('Linked: 2 coins'), findsOneWidget);
      expect(find.textContaining('Linked: 1 coin'), findsOneWidget);
      expect(find.textContaining('1 coins'), findsNothing);
      expect(find.textContaining(r'Total: $223.95'), findsOneWidget);
      expect(find.textContaining(r'Total: $214.00'), findsOneWidget);
    });
  });

  group('T3 — Plain-English Provenance without raw sess_ or rec_ IDs', () {
    testWidgets('ProvenanceTab renders zero sess_ or rec_ substrings and shows plain-English labels', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final coin = _usMintCoinWithFee();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProvenanceTab(
              coin: coin,
              skipFirestoreRefresh: true,
            ),
          ),
        ),
      );
      await tester.pump();

      final allTexts = tester.widgetList<Text>(find.byType(Text)).map((t) => t.data ?? '').toList();
      for (final t in allTexts) {
        expect(t.contains('sess_'), isFalse, reason: 'Unexpected raw session ID in Provenance text: $t');
        expect(t.contains('rec_'), isFalse, reason: 'Unexpected raw receipt ID in Provenance text: $t');
      }
      expect(find.text('Bulk Invoice Upload'), findsOneWidget);
      expect(find.text('Invoice Import (2026-11-18)'), findsOneWidget);
      expect(find.text('United States Mint • Invoice USM25258130'), findsOneWidget);
    });
  });

  group('T4 — Paper Trail Drawer Delete Action', () {
    testWidgets('Delete button sends authenticated DELETE ?purge_blob=true and updates UI', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final capturedRequests = <http.Request>[];
      HttpAuthClient.tokenProviderOverride = () async => 'test-bearer-token';
      HttpAuthClient.httpClientOverride = MockClient((req) async {
        capturedRequests.add(req);
        if (req.method == 'GET') {
          return http.Response(
            jsonEncode({
              'receipts': [
                {
                  'receipt_id': 'rec_invoice_fixture_o2',
                  'original_filename': 'invoice_fixture.pdf',
                  'uploaded_at': '2026-11-28T12:00:00Z',
                  'invoice_number': 'USM25258130',
                  'total_amount': 223.95,
                  'linked_units_count': 2,
                  'linked_coins_count': 1,
                },
                {
                  'receipt_id': 'rec_invoice_fixture_o1',
                  'original_filename': 'invoice_fixture_other.pdf',
                  'uploaded_at': '2026-11-28T12:00:00Z',
                  'invoice_number': 'USM25343756',
                  'total_amount': 214.00,
                  'linked_units_count': 1,
                  'linked_coins_count': 1,
                },
              ],
            }),
            200,
          );
        }
        if (req.method == 'DELETE') {
          return http.Response(
            jsonEncode({
              'status': 'success',
              'receipt_id': 'rec_invoice_fixture_o2',
              'gcs_blob_deleted': true,
              'retained_reason': null,
            }),
            200,
          );
        }
        return http.Response('Not found', 404);
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: PaperTrailReceiptsDialogContent(
              userEmail: 'collector-test-r3',
              apiUrl: 'https://api.example.invalid',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final delBtn = find.byKey(const Key('paper_trail_delete_btn_rec_invoice_fixture_o2'));
      expect(delBtn, findsOneWidget);
      await tester.tap(delBtn);
      await tester.pumpAndSettle();

      expect(find.text('Delete Document from Paper Trail?'), findsOneWidget);
      await tester.tap(find.widgetWithText(ElevatedButton, 'Delete'));
      await tester.pumpAndSettle();

      final deleteReqs = capturedRequests.where((r) => r.method == 'DELETE').toList();
      expect(deleteReqs.length, 1);
      expect(deleteReqs.first.url.path, '/api/receipts/collector-test-r3/rec_invoice_fixture_o2');
      expect(deleteReqs.first.url.queryParameters['purge_blob'], 'true');
      expect(deleteReqs.first.headers['Authorization'], 'Bearer test-bearer-token');

      expect(find.byKey(const Key('paper_trail_delete_btn_rec_invoice_fixture_o2')), findsNothing);
      expect(
        tester.widget<Text>(find.byKey(const Key('paper_trail_summary_header'))).data,
        r'1 document • Combined Total: $214.00',
      );
      expect(find.text('Document and stored scan deleted from Paper Trail'), findsOneWidget);
    });
  });
}
