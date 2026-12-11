import '../models/collection_row.dart';
import 'cert_normalizer.dart';
import 'collection_search_filter.dart';
import 'related_coins_finder.dart';

enum SearchMatchTier {
  exactCert,
  certPrefixOrExactItem,
  general,
}

class RankedRowResult {
  final CollectionRow row;
  final SearchMatchTier tier;
  final String? ngcSubmissionPrefix;
  final int? ngcSubmissionLine;

  const RankedRowResult({
    required this.row,
    required this.tier,
    this.ngcSubmissionPrefix,
    this.ngcSubmissionLine,
  });
}

/// Precomputed immutable search metadata for a single coin row.
/// Built once per snapshot inside `CollectionSearchIndex.build`.
class IndexedCoinRow {
  final String id;
  final CollectionRow row;
  final Map<String, dynamic> data;
  final String mintMarkKey;
  final String rawMintMarkLower;
  final String resolvedMintFacilityLower;
  final String denominationKey;
  final String denominationKeyLower;
  final String rawDenominationLower;
  final String normalizedTextHaystack;
  final Set<String> varietyTokens;
  final List<NormalizedCert> normalizedCerts;
  final List<String> pcgsCatalogCompact;
  final String? ngcSubmissionPrefix;
  final int? ngcSubmissionLine;
  final List<String> retailerRawLower;
  final List<String> retailerCompactIds;
  final Set<String> serviceLabels;
  final String normalizedInvoice;
  final String rawInvoice;
  final String normalizedDealer;
  final String rawDealer;
  final String normalizedPurchaseDate;
  final String? dealerAndDateKey;
  final bool isSilver;
  final bool isInactive;

  const IndexedCoinRow({
    required this.id,
    required this.row,
    required this.data,
    required this.mintMarkKey,
    required this.rawMintMarkLower,
    required this.resolvedMintFacilityLower,
    required this.denominationKey,
    required this.denominationKeyLower,
    required this.rawDenominationLower,
    required this.normalizedTextHaystack,
    required this.varietyTokens,
    required this.normalizedCerts,
    required this.pcgsCatalogCompact,
    required this.ngcSubmissionPrefix,
    required this.ngcSubmissionLine,
    required this.retailerRawLower,
    required this.retailerCompactIds,
    required this.serviceLabels,
    required this.normalizedInvoice,
    required this.rawInvoice,
    required this.normalizedDealer,
    required this.rawDealer,
    required this.normalizedPurchaseDate,
    required this.dealerAndDateKey,
    required this.isSilver,
    required this.isInactive,
  });
}

/// Snapshot-scoped search index, dropdown option memoizer, and O(1) related-coin
/// bucket map for collections of 5,000+ rows.
class CollectionSearchIndex {
  final List<IndexedCoinRow> entries;
  final List<String> _baseMintMarks;
  final List<String> _baseDenominations;
  final Map<String, List<IndexedCoinRow>> byNgcSubmission;
  final Map<String, List<IndexedCoinRow>> byInvoice;
  final Map<String, List<IndexedCoinRow>> byDealerAndDate;
  final Map<String, IndexedCoinRow> byId;

  CollectionSearchIndex._({
    required this.entries,
    required List<String> baseMintMarks,
    required List<String> baseDenominations,
    required this.byNgcSubmission,
    required this.byInvoice,
    required this.byDealerAndDate,
    required this.byId,
  })  : _baseMintMarks = baseMintMarks,
        _baseDenominations = baseDenominations;

  static CollectionSearchIndex build(List<CollectionRow> rows) {
    final entries = <IndexedCoinRow>[];
    final mintSet = <String>{};
    final denomSet = <String>{};
    final byNgc = <String, List<IndexedCoinRow>>{};
    final byInv = <String, List<IndexedCoinRow>>{};
    final byDD = <String, List<IndexedCoinRow>>{};
    final byId = <String, IndexedCoinRow>{};
    final denomCache = <String, String>{};
    final mintCache = <String, ({String mint, String mintMark, int ruleId})>{};

    for (final row in rows) {
      final entry = CollectionSearchFilter.indexRow(
        row,
        denomCache: denomCache,
        mintCache: mintCache,
      );
      entries.add(entry);
      if (entry.mintMarkKey.isNotEmpty) mintSet.add(entry.mintMarkKey);
      if (entry.denominationKey.isNotEmpty) denomSet.add(entry.denominationKey);

      // Deduplicate buckets by id & skip inactive (sold/transferred/supply)
      if (!entry.isInactive && entry.id.isNotEmpty && !byId.containsKey(entry.id)) {
        byId[entry.id] = entry;
        if (entry.ngcSubmissionPrefix != null) {
          byNgc.putIfAbsent(entry.ngcSubmissionPrefix!, () => []).add(entry);
        }
        if (entry.normalizedInvoice.isNotEmpty) {
          byInv.putIfAbsent(entry.normalizedInvoice, () => []).add(entry);
        }
        if (entry.dealerAndDateKey != null) {
          byDD.putIfAbsent(entry.dealerAndDateKey!, () => []).add(entry);
        }
      }
    }

    return CollectionSearchIndex._(
      entries: entries,
      baseMintMarks: CollectionSearchFilter.sortMintMarkKeys(mintSet),
      baseDenominations: CollectionSearchFilter.sortDenominationKeys(denomSet),
      byNgcSubmission: byNgc,
      byInvoice: byInv,
      byDealerAndDate: byDD,
      byId: byId,
    );
  }

  /// Memoized Mint Mark dropdown options (O(1) unless activeSelection is absent).
  List<String> availableMintMarks({String? activeSelection}) {
    if (activeSelection == null || activeSelection.trim().isEmpty) {
      return _baseMintMarks;
    }
    final upper = activeSelection.trim().toUpperCase();
    if (_baseMintMarks.contains(upper)) return _baseMintMarks;
    return CollectionSearchFilter.sortMintMarkKeys({..._baseMintMarks, upper});
  }

  /// Memoized Denomination dropdown options (O(1) unless activeSelection is absent).
  List<String> availableDenominations({String? activeSelection}) {
    if (activeSelection == null || activeSelection.trim().isEmpty) {
      return _baseDenominations;
    }
    final trimmed = activeSelection.trim();
    if (_baseDenominations.contains(trimmed)) return _baseDenominations;
    return CollectionSearchFilter.sortDenominationKeys({
      ..._baseDenominations,
      trimmed,
    });
  }

  /// Fast snapshot-indexed filter & match-tier classifier (zero re-parsing).
  List<RankedRowResult> filterAndRank({
    required String query,
    String? selectedMintMark,
    String? selectedDenomination,
    Set<String>? allowedIds,
  }) {
    final mintFilter = selectedMintMark?.trim().toUpperCase();
    final denomFilter = selectedDenomination?.trim().toLowerCase();
    final hasMint = mintFilter != null && mintFilter.isNotEmpty;
    final hasDenom = denomFilter != null && denomFilter.isNotEmpty;
    final hasAllowed = allowedIds != null && allowedIds.isNotEmpty;
    final parsedQuery = CollectionSearchFilter.parseQuery(query);

    final out = <RankedRowResult>[];
    for (final entry in entries) {
      if (hasAllowed && !allowedIds.contains(entry.id)) continue;
      if (hasMint && entry.mintMarkKey != mintFilter) continue;
      if (hasDenom && entry.denominationKeyLower != denomFilter) continue;

      final tier = CollectionSearchFilter.matchIndexedEntry(entry, parsedQuery);
      if (tier == null) continue;

      out.add(
        RankedRowResult(
          row: entry.row,
          tier: tier,
          ngcSubmissionPrefix: entry.ngcSubmissionPrefix,
          ngcSubmissionLine: entry.ngcSubmissionLine,
        ),
      );
    }
    return out;
  }

  /// O(1) related-coin lookup using prebuilt NGC submission, invoice, and
  /// dealer+date buckets.
  List<RelatedCoinMatch> findRelatedFor(
    String targetId,
    Map<String, dynamic> targetData,
  ) {
    final targetEntry = byId[targetId];
    final targetSub = targetEntry != null
        ? targetEntry.ngcSubmissionPrefix
        : CertNormalizer.submissionPrefix(targetData);
    final targetInvKey = targetEntry != null
        ? targetEntry.normalizedInvoice
        : RelatedCoinsFinder.normalizedInvoiceKey(targetData);
    final targetInvRaw = targetEntry != null
        ? targetEntry.rawInvoice
        : RelatedCoinsFinder.rawInvoice(targetData);
    final targetDDKey = targetEntry != null
        ? targetEntry.dealerAndDateKey
        : RelatedCoinsFinder.dealerAndDateCompositeKey(targetData);
    final targetDealerRaw = targetEntry != null
        ? targetEntry.rawDealer
        : RelatedCoinsFinder.rawDealer(targetData);
    final targetDateDisplay = targetEntry != null
        ? targetEntry.normalizedPurchaseDate
        : RelatedCoinsFinder.normalizedPurchaseDateKey(targetData);

    if (targetSub == null && targetInvKey.isEmpty && targetDDKey == null) {
      return const [];
    }

    final reasonsById = <String, List<RelatedReason>>{};
    final entryById = <String, IndexedCoinRow>{};

    void record(IndexedCoinRow other, RelatedReason reason) {
      if (other.id == targetId || other.isInactive) return;
      entryById[other.id] = other;
      reasonsById.putIfAbsent(other.id, () => []).add(reason);
    }

    if (targetSub != null) {
      for (final other in byNgcSubmission[targetSub] ?? const <IndexedCoinRow>[]) {
        record(
          other,
          RelatedReason(
            kind: RelatedReasonKind.ngcSubmission,
            label: 'Same NGC Submission #$targetSub',
          ),
        );
      }
    }

    if (targetInvKey.isNotEmpty) {
      for (final other in byInvoice[targetInvKey] ?? const <IndexedCoinRow>[]) {
        record(
          other,
          RelatedReason(
            kind: RelatedReasonKind.retailerInvoice,
            label: 'Same Invoice: $targetInvRaw',
          ),
        );
      }
    }

    if (targetDDKey != null) {
      for (final other in byDealerAndDate[targetDDKey] ?? const <IndexedCoinRow>[]) {
        record(
          other,
          RelatedReason(
            kind: RelatedReasonKind.dealerAndDate,
            label: 'Same Dealer & Date: $targetDealerRaw · $targetDateDisplay',
          ),
        );
      }
    }

    final results = <RelatedCoinMatch>[];
    for (final kv in entryById.entries) {
      final other = kv.value;
      results.add(
        RelatedCoinMatch(
          id: other.id,
          data: other.data,
          row: other.row,
          reasons: reasonsById[other.id]!,
          ngcSubmissionLine: other.ngcSubmissionLine,
        ),
      );
    }
    results.sort(RelatedCoinsFinder.compareMatches);
    return results;
  }

  /// Fast O(1) related-coin count for button badges (`Find Related (N)`).
  int relatedCountFor(String targetId, Map<String, dynamic> targetData) {
    final targetEntry = byId[targetId];
    final targetSub = targetEntry != null
        ? targetEntry.ngcSubmissionPrefix
        : CertNormalizer.submissionPrefix(targetData);
    final targetInvKey = targetEntry != null
        ? targetEntry.normalizedInvoice
        : RelatedCoinsFinder.normalizedInvoiceKey(targetData);
    final targetDDKey = targetEntry != null
        ? targetEntry.dealerAndDateKey
        : RelatedCoinsFinder.dealerAndDateCompositeKey(targetData);

    if (targetSub == null && targetInvKey.isEmpty && targetDDKey == null) {
      return 0;
    }

    final ids = <String>{};
    if (targetSub != null) {
      for (final other in byNgcSubmission[targetSub] ?? const <IndexedCoinRow>[]) {
        if (other.id != targetId && !other.isInactive) ids.add(other.id);
      }
    }
    if (targetInvKey.isNotEmpty) {
      for (final other in byInvoice[targetInvKey] ?? const <IndexedCoinRow>[]) {
        if (other.id != targetId && !other.isInactive) ids.add(other.id);
      }
    }
    if (targetDDKey != null) {
      for (final other in byDealerAndDate[targetDDKey] ?? const <IndexedCoinRow>[]) {
        if (other.id != targetId && !other.isInactive) ids.add(other.id);
      }
    }
    return ids.length;
  }
}
