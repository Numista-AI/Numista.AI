import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/screens/ai_chat_screen.dart';
import 'package:numista_ai/screens/estate_planning_screen.dart';
import 'package:numista_ai/services/melt_value_service.dart';
import 'package:numista_ai/services/morgan_chat_context.dart';
import 'package:numista_ai/services/portfolio_snapshot_service.dart';
import 'package:numista_ai/utils/collection_valuation_label.dart';
import 'package:numista_ai/widgets/collection_card_valuation_row.dart';

void main() {
  group('D3 — Word-boundary face value parser & lookup priority', () {
    test('handles 25 cent, Quarter Eagle, \$50, \$100 and never zeros around/mint mark', () {
      expect(MeltValueService.parseFaceValue('25 cent'), 0.25);
      expect(MeltValueService.parseFaceValue('Twenty-Five Cents'), 0.25);
      expect(MeltValueService.parseFaceValue('Quarter Eagle'), 2.50);
      expect(MeltValueService.parseFaceValue(r'$50'), 50.0);
      expect(MeltValueService.parseFaceValue(r'$100'), 100.0);
      expect(MeltValueService.parseFaceValue('Quarter around 1964'), 0.25);
      expect(MeltValueService.parseFaceValue('Dime with D mint mark'), 0.10);
      expect(MeltValueService.parseFaceValue('1/2 Dollar'), 0.50);

      // Non-legal-tender and foreign remain 0.0
      expect(MeltValueService.parseFaceValue('Silver Round'), 0.0);
      expect(MeltValueService.parseFaceValue('Commemorative Medal'), 0.0);
      expect(MeltValueService.parseFaceValue('50 Centimes'), 0.0);
      expect(MeltValueService.parseFaceValue('1 Deutsche Mark'), 0.0);
    });

    test('resolveEffectiveFaceValue prefers client denomination lookup over stale stored face_value', () {
      expect(
        CollectionCardValuationRow.resolveEffectiveFaceValue({
          'Country': 'USA',
          'Denomination': 'Quarter Eagle',
          'face_value': 0.25,
        }),
        2.50,
      );
      expect(
        CollectionCardValuationRow.resolveEffectiveFaceValue({
          'Country': 'United States',
          'Denomination': r'$100',
          'face_value': 1.0,
        }),
        100.0,
      );
      expect(
        CollectionCardValuationRow.resolveEffectiveFaceValue({
          'Country': 'Canada',
          'Denomination': '1 Cent',
          'face_value': 0.01,
        }),
        0.0,
      );
    });
  });

  group('D4 — AI ranges & no face-value relabeling', () {
    test('preserves low and high bounds and suppresses AI estimate chip on face_value_floor', () {
      final rangeLabel = CollectionValuationLabel.fromMap({
        'cpgRetail': 0.0,
        'AI Estimated Value': r'$15.00 - $25.00',
      });
      expect(rangeLabel.amountText, r'$15.00 - $25.00');
      expect(rangeLabel.isAiEstimate, isTrue);

      final faceFloor = CollectionValuationLabel.fromMap({
        'cpgRetail': 0.0,
        'valuation_source': 'face_value_floor',
        'AI Estimated Value': 'Pending',
        'estimated_value': 0.25,
      });
      expect(faceFloor.isAiEstimate, isFalse);
      expect(faceFloor.amountText, '—');
    });
  });

  group('D9 — Snapshot outlier guard detector', () {
    test('flags spike (>3x), drop (<0.2x), ignores small baseline (<100), allows normal', () {
      expect(
        PortfolioSnapshotService.detectSnapshotOutlier(candidateValue: 350.0, baselineValue: 100.0),
        'spike',
      );
      expect(
        PortfolioSnapshotService.detectSnapshotOutlier(candidateValue: 15.0, baselineValue: 100.0),
        'drop',
      );
      expect(
        PortfolioSnapshotService.detectSnapshotOutlier(candidateValue: 500.0, baselineValue: 50.0),
        isNull,
      );
      expect(
        PortfolioSnapshotService.detectSnapshotOutlier(candidateValue: 220.0, baselineValue: 200.0),
        isNull,
      );
    });
  });

  group('D11 — Awaited valuation_state & stale session gate', () {
    test('MorganChatContextService.load awaits valuationStateFetcher in parallel', () async {
      final ctx = await MorganChatContextService.load(
        overrideUserName: 'Collector',
        collectionFetcher: (path) async {
          if (path.endsWith('coins')) {
            return [
              {
                'id': 'c1',
                'Year': '1921',
                'Denomination': 'Dollar',
                'Program/Series': 'Morgan Dollar',
                'cpgRetail': 45.0,
              }
            ];
          }
          return [];
        },
        valuationStateFetcher: () async => {
          'stale_sessions_before': '2026-12-03T12:00:00Z',
          'valuation_date': '2026-12-02',
          'status': 'reconciled',
        },
      );

      expect(ctx.staleSessionsBefore, DateTime.utc(2026, 12, 3, 12));
      expect(ctx.valuationStateNote, contains('valuation_date=2026-12-02'));
      expect(ctx.systemPrompt, contains('VALUATION STATE:'));
    });

    test('isMorganSessionStale catches sessions prior to stale_sessions_before', () {
      final cutoff = DateTime.utc(2026, 12, 3, 12);
      expect(
        isMorganSessionStale(sessionUpdatedAt: DateTime.utc(2026, 12, 1), staleBefore: cutoff),
        isTrue,
      );
      expect(
        isMorganSessionStale(sessionUpdatedAt: null, staleBefore: cutoff),
        isTrue,
      );
      expect(
        isMorganSessionStale(sessionUpdatedAt: DateTime.utc(2026, 12, 4), staleBefore: cutoff),
        isFalse,
      );
      expect(
        isMorganSessionStale(sessionUpdatedAt: DateTime.utc(2026, 12, 1), staleBefore: null),
        isFalse,
      );
    });
  });

  group('D12 — Estate identity synthetic validator', () {
    test('blocks synthetic names and email domains while allowing real identities', () {
      expect(validateEstateIdentityField(value: 'John Doe'), isNotNull);
      expect(validateEstateIdentityField(value: 'Test User'), isNotNull);
      expect(validateEstateIdentityField(value: 'lawyer@example.com', isEmail: true), isNotNull);
      expect(validateEstateIdentityField(value: 'Arthur Collector'), isNull);
      expect(validateEstateIdentityField(value: 'counsel@apexlegal.com', isEmail: true), isNull);
    });
  });
}
