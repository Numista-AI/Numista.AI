/// "Mark Sold, never delete" (R3, PLAN v1.2): a sold item keeps its doc with status == "sold".
/// Sold is keyed on `status`, never `transferStatus` (which moves to "pending" during a buyer transfer).
bool isSoldItem(Map<String, dynamic> data) => data['status']?.toString() == 'sold';

/// Returns true when a collection document has been voided or undone
/// (e.g., undone Inventory Quick-Add or voided record) and must be excluded
/// from all active counts, lists, stats, and Morgan context.
bool isVoidedItem(Map<String, dynamic> data) {
  final status = (data['status'] ?? '').toString().trim().toLowerCase();
  if (status == 'voided' || status == 'undone') return true;
  return data['voided'] == true ||
      data['is_voided'] == true ||
      data['undone'] == true;
}

/// Convenience predicate for items excluded from active collection views and counts.
bool isInactiveCollectionItem(Map<String, dynamic> data) =>
    isSoldItem(data) || isVoidedItem(data);

/// Free-tier overflow lock set by the server after a claim or a downgrade.
bool isLockedItem(Map<String, dynamic> data) => data['locked_pending_upgrade'] == true;
