import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/utils/review_queue_filter.dart';

void main() {
  group('review_queue_filter', () {
    test('counts only pending items in mixed-status review_queue docs', () {
      final mixedDocs = <Map<String, dynamic>>[
        {'id': 'rq1', 'status': 'pending'},
        {'id': 'rq2', 'status': 'committed'},
        {'id': 'rq3', 'status': 'approved'},
        {'id': 'rq4', 'status': 'rejected'},
        {'id': 'rq5', 'status': 'quarantined'},
        {'id': 'rq6', 'status': 'aborted'},
        {'id': 'rq7', 'status': 'superseded'},
      ];

      expect(countPendingReviewItems(mixedDocs), 1);
      expect(mixedDocs.where(isPendingReviewItem).length, 1);
    });

    test('returns 0 for 7 non-pending terminal docs already in collection', () {
      final allApproved7 = <Map<String, dynamic>>[
        {'id': 'rq1', 'status': 'committed'},
        {'id': 'rq2', 'status': 'committed'},
        {'id': 'rq3', 'status': 'approved'},
        {'id': 'rq4', 'status': 'approved'},
        {'id': 'rq5', 'status': 'committed'},
        {'id': 'rq6', 'status': 'approved'},
        {'id': 'rq7', 'status': 'committed'},
      ];

      expect(countPendingReviewItems(allApproved7), 0);
      expect(allApproved7.where(isPendingReviewItem).toList().isEmpty, isTrue);
    });

    test('treats legacy missing-status and uppercase PENDING as pending', () {
      final legacyMissing = <Map<String, dynamic>>[
        {'id': 'rq_legacy'},
      ];
      final upperPending = <Map<String, dynamic>>[
        {'id': 'rq_upper', 'status': 'PENDING'},
      ];

      expect(countPendingReviewItems(legacyMissing), 1);
      expect(legacyMissing.where(isPendingReviewItem).length, 1);

      expect(countPendingReviewItems(upperPending), 1);
      expect(upperPending.where(isPendingReviewItem).length, 1);
    });
  });
}
