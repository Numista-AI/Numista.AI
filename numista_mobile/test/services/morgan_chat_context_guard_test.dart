import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/services/morgan_chat_context.dart';

void main() {
  group('Fix 5: MorganChatContext valuation completeness & P/L guard', () {
    test('Detects incomplete valuation via unvaluedCount, failed, completed<total, and >30d stale updatedAt', () {
      final now = DateTime.utc(2026, 12, 5);
      expect(
        MorganChatContextService.computeIsValuationIncomplete(
          unvaluedCount: 0,
          valuationState: {'completed': 100, 'failed': 0, 'total': 100, 'updatedAt': DateTime.utc(2026, 12, 4)},
          nowUtc: now,
        ),
        isFalse,
      );
      expect(MorganChatContextService.computeIsValuationIncomplete(unvaluedCount: 1), isTrue);
      expect(
        MorganChatContextService.computeIsValuationIncomplete(
          unvaluedCount: 0,
          valuationState: {'completed': 99, 'failed': 1, 'total': 100},
        ),
        isTrue,
      );
      expect(
        MorganChatContextService.computeIsValuationIncomplete(
          unvaluedCount: 0,
          valuationState: {'completed': 50, 'failed': 0, 'total': 100},
        ),
        isTrue,
      );
      expect(
        MorganChatContextService.computeIsValuationIncomplete(
          unvaluedCount: 0,
          valuationState: {'completed': 100, 'failed': 0, 'total': 100, 'updatedAt': DateTime.utc(2026, 10, 1)},
          nowUtc: now,
        ),
        isTrue,
      );
    });

    test('Suppresses false P/L dollar loss headline when valuation is incomplete', () {
      const ctx = MorganCollectionContext(
        totalCoins: 100,
        portfolioValue: 5000.0,
        acquisitionCost: 12000.0,
        profit: -7000.0,
        topCoinsByValue: [],
        recentlyAdded: [],
        byDenomination: {},
        bySeries: {},
        metals: {},
        gradeCount: 0,
        verifiedCount: 0,
        unverifiedCount: 100,
        isValuationIncomplete: true,
        unvaluedCount: 40,
        userName: 'Collector',
      );
      expect(ctx.systemPrompt, contains('Pending full catalog valuation'));
      expect(ctx.systemPrompt, isNot(contains('-\$7000.00')));
      expect(ctx.openingMessage, contains('some items still awaiting valuation'));
      expect(ctx.openingMessage, isNot(contains('-\$7000')));
    });
  });
}
