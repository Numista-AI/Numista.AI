/// Single source of truth for determining whether a `users/{email}/review_queue`
/// document is actively waiting for user review.
bool isPendingReviewItem(Map<String, dynamic> data) {
  final status = (data['status'] ?? 'pending').toString().toLowerCase();
  return status == 'pending';
}

/// Counts pending review items from raw document maps.
int countPendingReviewItems(Iterable<Map<String, dynamic>> docs) {
  return docs.where(isPendingReviewItem).length;
}
