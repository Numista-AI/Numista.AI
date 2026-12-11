import '../models/collection_row.dart';
import 'cert_normalizer.dart';

enum RelatedReasonKind {
  ngcSubmission,
  retailerInvoice,
  dealerAndDate,
}

class RelatedReason {
  final RelatedReasonKind kind;
  final String label;

  const RelatedReason({
    required this.kind,
    required this.label,
  });
}

class RelatedCoinMatch {
  final String id;
  final Map<String, dynamic> data;
  final CollectionRow? row;
  final List<RelatedReason> reasons;
  final int? ngcSubmissionLine;

  const RelatedCoinMatch({
    required this.id,
    required this.data,
    this.row,
    required this.reasons,
    this.ngcSubmissionLine,
  });

  int get primaryPriority => reasons.isEmpty ? 99 : reasons.first.kind.index;
}

class RelatedCoinCandidate {
  final String id;
  final Map<String, dynamic> data;
  final CollectionRow? row;

  const RelatedCoinCandidate({
    required this.id,
    required this.data,
    this.row,
  });
}

/// Pure, read-time related-coin matcher for physical inventory & collection view.
///
/// Groups coins that share ANY of:
/// 1. Same verified NGC submission prefix (never groups PCGS by cert)
/// 2. Same non-empty `'Retailer Invoice #'`
/// 3. Same non-empty `'Purchase Date'` AND same non-empty `'Retailer/Website'`
///
/// Always excludes the target coin itself, sold/transferred/supply items, and
/// blank/sentinel values. Zero Firestore reads or writes.
class RelatedCoinsFinder {
  RelatedCoinsFinder._();

  static const List<String> invoiceKeys = [
    'Retailer Invoice #',
    'retailer_invoice_num',
    'retailer_invoice_no',
    'invoice_number',
    'retailerInvoiceNo',
  ];

  static const List<String> dealerKeys = [
    'Retailer/Website',
    'retailer_website',
    'retailer',
    'Retailer/Dealer',
  ];

  static const List<String> purchaseDateKeys = [
    'Purchase Date',
    'purchaseDate',
    'purchase_date',
  ];

  static final RegExp _isoDateRe = RegExp(r'^(\d{4})[-/](\d{1,2})[-/](\d{1,2})');
  static final RegExp _usDateRe = RegExp(r'^(\d{1,2})[-/](\d{1,2})[-/](\d{4})$');
  static final RegExp _wsRe = RegExp(r'\s+');

  static String _firstClean(Map<String, dynamic> m, List<String> keys) {
    for (final k in keys) {
      final v = CertNormalizer.cleanValue(m[k]);
      if (v.isNotEmpty) return v;
    }
    return '';
  }

  static String rawInvoice(Map<String, dynamic> m) => _firstClean(m, invoiceKeys);

  static String normalizeInvoiceRaw(String raw) {
    if (raw.isEmpty) return '';
    return raw.toLowerCase().replaceAll(_wsRe, '');
  }

  static String normalizedInvoiceKey(Map<String, dynamic> m) =>
      normalizeInvoiceRaw(rawInvoice(m));

  static String rawDealer(Map<String, dynamic> m) => _firstClean(m, dealerKeys);

  static String normalizeDealerRaw(String raw) {
    if (raw.isEmpty) return '';
    return raw.toLowerCase().replaceAll(_wsRe, ' ');
  }

  static String normalizedDealerKey(Map<String, dynamic> m) =>
      normalizeDealerRaw(rawDealer(m));

  static String rawPurchaseDate(Map<String, dynamic> m) =>
      _firstClean(m, purchaseDateKeys);

  /// Normalizes common date strings (`YYYY-MM-DD`, `MM/DD/YYYY`, ISO timestamps)
  /// to canonical `YYYY-MM-DD` for reliable dealer+date grouping.
  static String normalizedPurchaseDateKey(Map<String, dynamic> m) {
    final raw = rawPurchaseDate(m);
    if (raw.isEmpty) return '';
    final iso = _isoDateRe.firstMatch(raw);
    if (iso != null) {
      final y = iso.group(1)!;
      final mo = iso.group(2)!.padLeft(2, '0');
      final d = iso.group(3)!.padLeft(2, '0');
      return '$y-$mo-$d';
    }
    final us = _usDateRe.firstMatch(raw);
    if (us != null) {
      final mo = us.group(1)!.padLeft(2, '0');
      final d = us.group(2)!.padLeft(2, '0');
      final y = us.group(3)!;
      return '$y-$mo-$d';
    }
    return raw.toLowerCase().replaceAll(_wsRe, ' ');
  }

  static String? dealerAndDateCompositeKey(Map<String, dynamic> m) {
    final dealer = normalizedDealerKey(m);
    final date = normalizedPurchaseDateKey(m);
    if (dealer.isEmpty || date.isEmpty) return null;
    return '$dealer|$date';
  }

  static bool isInactiveRecord(Map<String, dynamic> m) {
    final status = (m['status'] ?? '').toString().toLowerCase().trim();
    if (status == 'sold') return true;
    final tStatus = (m['transferStatus'] ?? '').toString().toLowerCase().trim();
    if (tStatus == 'transferred') return true;
    final itemType = (m['item_type'] ?? '').toString().toLowerCase().trim();
    if (m['is_supply'] == true || itemType == 'supply') return true;
    return false;
  }

  static int compareMatches(RelatedCoinMatch a, RelatedCoinMatch b) {
    final pCmp = a.primaryPriority.compareTo(b.primaryPriority);
    if (pCmp != 0) return pCmp;
    if (a.primaryPriority == RelatedReasonKind.ngcSubmission.index) {
      final al = a.ngcSubmissionLine;
      final bl = b.ngcSubmissionLine;
      if (al != null && bl != null && al != bl) {
        return al.compareTo(bl);
      }
    }
    final ay = (a.data['Year'] ?? a.data['year'] ?? '').toString();
    final by = (b.data['Year'] ?? b.data['year'] ?? '').toString();
    final yCmp = ay.compareTo(by);
    if (yCmp != 0) return yCmp;
    return a.id.compareTo(b.id);
  }

  /// Stateless scan fallback (used when no prebuilt `CollectionSearchIndex` is
  /// available, e.g., standalone unit tests or isolated detail modals).
  static List<RelatedCoinMatch> findRelated({
    required String targetId,
    required Map<String, dynamic> targetData,
    required Iterable<RelatedCoinCandidate> candidates,
  }) {
    final targetSub = CertNormalizer.submissionPrefix(targetData);
    final targetInvKey = normalizedInvoiceKey(targetData);
    final targetInvRaw = rawInvoice(targetData);
    final targetDealerDateKey = dealerAndDateCompositeKey(targetData);
    final targetDealerRaw = rawDealer(targetData);
    final targetDateDisplay = normalizedPurchaseDateKey(targetData);

    if (targetSub == null &&
        targetInvKey.isEmpty &&
        targetDealerDateKey == null) {
      return const [];
    }

    final seenIds = <String>{targetId};
    final results = <RelatedCoinMatch>[];

    for (final c in candidates) {
      if (c.id.isEmpty || !seenIds.add(c.id)) continue;
      if (c.data.isEmpty || isInactiveRecord(c.data)) continue;

      final reasons = <RelatedReason>[];
      int? lineNo;

      if (targetSub != null) {
        final otherSub = CertNormalizer.submissionPrefix(c.data);
        if (otherSub != null && otherSub == targetSub) {
          lineNo = CertNormalizer.submissionLineNumber(c.data);
          reasons.add(
            RelatedReason(
              kind: RelatedReasonKind.ngcSubmission,
              label: 'Same NGC Submission #$targetSub',
            ),
          );
        }
      }

      if (targetInvKey.isNotEmpty) {
        final otherInvKey = normalizedInvoiceKey(c.data);
        if (otherInvKey.isNotEmpty && otherInvKey == targetInvKey) {
          reasons.add(
            RelatedReason(
              kind: RelatedReasonKind.retailerInvoice,
              label: 'Same Invoice: $targetInvRaw',
            ),
          );
        }
      }

      if (targetDealerDateKey != null) {
        final otherDD = dealerAndDateCompositeKey(c.data);
        if (otherDD != null && otherDD == targetDealerDateKey) {
          reasons.add(
            RelatedReason(
              kind: RelatedReasonKind.dealerAndDate,
              label: 'Same Dealer & Date: $targetDealerRaw · $targetDateDisplay',
            ),
          );
        }
      }

      if (reasons.isNotEmpty) {
        results.add(
          RelatedCoinMatch(
            id: c.id,
            data: c.data,
            row: c.row,
            reasons: reasons,
            ngcSubmissionLine: lineNo,
          ),
        );
      }
    }

    results.sort(compareMatches);
    return results;
  }
}
