import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/services/portfolio_snapshot_service.dart';

void main() {
  group('Fix 3: PortfolioSnapshotService outlier filter', () {
    test('Filters out documents flagged with is_outlier == true while preserving normal/legacy snapshots', () {
      final filtered = PortfolioSnapshotService.filterActiveSnapshots([
        {'date': '2026-12-02', 'totalCoins': 10, 'portfolioValue': 500.0},
        {'date': '2026-12-03', 'totalCoins': 10, 'portfolioValue': 999999.0, 'is_outlier': true},
        {'date': '2026-12-04', 'totalCoins': 11, 'portfolioValue': 515.0, 'is_outlier': false},
      ]);

      expect(filtered.length, 2);
      expect(filtered.map((s) => s.date), equals(['2026-12-02', '2026-12-04']));
    });
  });
}
