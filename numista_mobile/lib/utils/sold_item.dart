/// "Mark Sold, never delete" (R3, PLAN v1.2): a sold item keeps its doc with status == "sold".
/// Sold is keyed on `status`, never `transferStatus` (which moves to "pending" during a buyer transfer).
bool isSoldItem(Map<String, dynamic> data) =>
    (data['status'] ?? '').toString().trim().toLowerCase() == 'sold';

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

/// Returns true only after a transfer completes (`transferStatus == "transferred"`).
/// Items with `transferStatus == "pending"` stay active per R3.
bool isTransferredItem(Map<String, dynamic> data) =>
    (data['transferStatus'] ?? '').toString().trim().toLowerCase() == 'transferred';

/// Returns true when a document represents collector supplies rather than an owned collectible.
bool isSupplyItem(Map<String, dynamic> data) {
  if (data['is_supply'] == true) return true;
  final itemType =
      (data['item_type'] ?? data['Item Type'] ?? '').toString().trim().toLowerCase();
  return itemType == 'supply';
}

/// Convenience predicate for inactive records (sold, voided, undone, or transferred).
bool isInactiveCollectionItem(Map<String, dynamic> data) =>
    isSoldItem(data) || isVoidedItem(data) || isTransferredItem(data);

/// Canonical KMA3 predicate for records excluded from active collection views,
/// counts, stats, Estate totals, Analytics, CSV exports, and Danger Zone delete totals.
bool isExcludedFromActiveCollection(Map<String, dynamic> data) =>
    isInactiveCollectionItem(data) || isSupplyItem(data);

/// Free-tier overflow lock set by the server after a claim or a downgrade.
bool isLockedItem(Map<String, dynamic> data) => data['locked_pending_upgrade'] == true;
