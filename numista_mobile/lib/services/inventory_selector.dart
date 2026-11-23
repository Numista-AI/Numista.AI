import 'dart:math' as math;
import '../models/coin_model.dart';
import '../models/inventory_models.dart';

/// Pure Dart mirror of Plan B v1.2 logical whole-group selection (B-A1 + B-A2).
///
/// Used for:
/// - In-memory Demo read-only Sample Count Sheet preview (zero Firestore/API calls)
/// - Signed-in Free read-only preview on their own collection
/// - Deterministic Flutter unit tests for grouping, rounding, carry-over, and high-value
class InventorySelector {
  static const int itemsPerPage = 6;

  static const Map<String, double> _usFaceValues = {
    'half cent': 0.005,
    'cent': 0.01,
    'small cent': 0.01,
    'large cent': 0.01,
    'two cent': 0.02,
    'three cent': 0.03,
    'nickel': 0.05,
    'five cents': 0.05,
    'dime': 0.10,
    'quarter': 0.25,
    'quarter dollar': 0.25,
    'half dollar': 0.50,
    'dollar': 1.00,
    'silver dollar': 1.00,
    'gold dollar': 1.00,
    'quarter eagle': 2.50,
    'half eagle': 5.00,
    'eagle': 10.00,
    'double eagle': 20.00,
  };

  static double _parseMoney(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return 0.0;
    final lower = text.toLowerCase();
    if (lower == 'n/a' || lower == 'pending' || lower == 'none' || lower == '—') {
      return 0.0;
    }
    final range = RegExp(r'^\$?\s*([\d,]+(?:\.\d+)?)\s*[-–]\s*\$?\s*([\d,]+(?:\.\d+)?)$')
        .firstMatch(text);
    if (range != null) {
      final v1 = double.tryParse(range.group(1)!.replaceAll(',', '')) ?? 0.0;
      final v2 = double.tryParse(range.group(2)!.replaceAll(',', '')) ?? 0.0;
      return math.max(0.0, (v1 + v2) / 2.0);
    }
    final cleaned = text.replaceAll(RegExp(r'[^0-9.]'), '');
    return math.max(0.0, double.tryParse(cleaned) ?? 0.0);
  }

  /// Mirrors CollectionCardValuationRow precedence (CPG Retail > AI Est > max(Melt, Face)).
  /// NEVER uses Greysheet wholesale Bid/Ask!
  static double resolveEffectiveValueUsd(CoinModel coin) {
    if (coin.cpgRetail > 0) return coin.cpgRetail;
    final ai = _parseMoney(coin.aiEstimatedValue);
    if (ai > 0) return ai;
    final melt = _parseMoney(coin.meltValue);
    final face = _usFaceValues[coin.denomination.trim().toLowerCase()] ?? 0.0;
    return math.max(melt, face);
  }

  static String _decadeBucket(String yearRaw) {
    final m = RegExp(r'(\d{4})').firstMatch(yearRaw);
    if (m == null) return 'Undated';
    final yr = int.parse(m.group(1)!);
    final start = (yr ~/ 10) * 10;
    return '$start–${start + 9}';
  }

  static String buildTitleSnapshot(CoinModel coin) {
    final datePart = (coin.year.isNotEmpty && coin.mintMark.isNotEmpty)
        ? '${coin.year}-${coin.mintMark}'
        : coin.year;
    final parts = <String>[
      if (datePart.isNotEmpty) datePart,
      if (coin.programSeries.isNotEmpty)
        coin.programSeries
      else if (coin.denomination.isNotEmpty)
        coin.denomination,
      if (coin.variety.isNotEmpty) coin.variety,
      if (coin.condition.isNotEmpty && coin.condition.toLowerCase() != 'ungraded')
        '(${coin.condition})',
    ];
    return parts.isNotEmpty
        ? parts.join(' ')
        : (coin.originalDescription.isNotEmpty ? coin.originalDescription : 'Coin');
  }

  static _GroupMeta _primaryGroup(CoinModel coin) {
    final loc = coin.storageLocation.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (loc.isNotEmpty) {
      return _GroupMeta('loc:${loc.toLowerCase()}', loc, 'location');
    }
    final series = coin.programSeries.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (series.isNotEmpty) {
      return _GroupMeta('series:${series.toLowerCase()}', series, 'series');
    }
    final denom = coin.denomination.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (denom.isNotEmpty) {
      return _GroupMeta('denom:${denom.toLowerCase()}', denom, 'denomination');
    }
    final dec = _decadeBucket(coin.year);
    return _GroupMeta('decade:${dec.toLowerCase()}', dec, 'decade');
  }

  static String _dominantSeries(List<CoinModel> coins) {
    final counts = <String, int>{};
    for (final c in coins) {
      final s = c.programSeries.trim();
      if (s.isNotEmpty) counts[s] = (counts[s] ?? 0) + 1;
    }
    if (counts.isEmpty) return '';
    final sorted = counts.entries.toList()
      ..sort((a, b) => b.value != a.value ? b.value.compareTo(a.value) : a.key.compareTo(b.key));
    return sorted.first.key;
  }

  static String _formatPickReason(
    String label,
    String kind,
    int count, {
    String dominantSeries = '',
    bool isCarriedOver = false,
    bool isHighValue = false,
    double thresholdUsd = 500.0,
  }) {
    final noun = count == 1 ? 'coin' : 'coins';
    if (isCarriedOver) {
      return 'Carried over from last checkup — $label ($count $noun skipped previously)';
    }
    if (isHighValue) {
      return 'High-Value Check — $label ($count $noun ≥ \$${thresholdUsd.toStringAsFixed(0)})';
    }
    if (kind == 'location') {
      if (dominantSeries.isNotEmpty &&
          !label.toLowerCase().contains(dominantSeries.toLowerCase())) {
        return '$label — $dominantSeries ($count $noun, stored together)';
      }
      return '$label ($count $noun, stored together)';
    }
    if (kind == 'series') {
      return 'No location listed — $label ($count $noun, grouped by series)';
    }
    if (kind == 'denomination') {
      return 'No location listed — $label ($count $noun, grouped by denomination)';
    }
    return 'No location listed — $label ($count $noun, grouped by decade)';
  }

  static InventoryCycle generateCycle({
    required List<CoinModel> coins,
    required InventoryConfig config,
    String cycleId = 'sample_preview',
    int? cycleYear,
  }) {
    final year = cycleYear ?? DateTime.now().year;
    final total = coins.length;
    if (total == 0) {
      return InventoryCycle(
        cycleId: cycleId,
        cycleYear: year,
        scheduleType: config.scheduleType,
        status: 'completed',
        yearComplete: true,
        completionMessage: 'Your collection has no coins to check yet.',
      );
    }

    final counted = config.countedItemIds.toSet();
    final skipped = config.skippedItemIds.toSet();
    final hvCounted = config.highValueCountedThisPeriod.toSet();
    final hvIds = coins
        .where((c) => resolveEffectiveValueUsd(c) >= config.highValueThresholdUsd)
        .map((c) => c.id)
        .toSet();

    final groups = <InventoryCycleGroup>[];
    final items = <InventoryCycleItem>[];
    final pickedIds = <String>{};

    // 1. High-value monthly bucket under 'both_hv_monthly_rest_quarterly'
    if (config.scheduleType == 'both_hv_monthly_rest_quarterly') {
      final dueHv = coins
          .where((c) => hvIds.contains(c.id) && !hvCounted.contains(c.id))
          .toList();
      final byGroup = <String, _GroupBucket>{};
      for (final c in dueHv) {
        final meta = _primaryGroup(c);
        byGroup.putIfAbsent(meta.key, () => _GroupBucket(meta)).coins.add(c);
      }
      for (final key in byGroup.keys.toList()..sort()) {
        final b = byGroup[key]!;
        final hvKey = 'hv::${b.meta.key}';
        groups.add(InventoryCycleGroup(
          groupKey: hvKey,
          groupLabel: b.meta.label,
          pickReason: _formatPickReason(
            b.meta.label,
            b.meta.kind,
            b.coins.length,
            isHighValue: true,
            thresholdUsd: config.highValueThresholdUsd,
          ),
          isHighValueGroup: true,
          coinIds: b.coins.map((c) => c.id).toList(),
        ));
        for (final c in b.coins) {
          items.add(_toItem(c, hvKey, isHighValue: true));
          pickedIds.add(c.id);
        }
      }
    }

    final stdEligible = config.scheduleType == 'both_hv_monthly_rest_quarterly'
        ? coins.where((c) => !hvIds.contains(c.id)).toList()
        : coins;
    final rate = config.scheduleType == 'monthly_10' ? 0.10 : 0.25;
    final uncountedStd = stdEligible
        .where((c) => !counted.contains(c.id) && !pickedIds.contains(c.id))
        .toList();

    if (uncountedStd.isEmpty && items.isEmpty) {
      return InventoryCycle(
        cycleId: cycleId,
        cycleYear: year,
        scheduleType: config.scheduleType,
        status: 'completed',
        yearComplete: true,
        completionMessage: 'All $total coins verified for this cycle year!',
        totalCollectionSizeAtStart: total,
      );
    }

    if (uncountedStd.isNotEmpty) {
      final target = math.min(
        uncountedStd.length,
        math.max(1, (stdEligible.length * rate).ceil()),
      );
      final tolerance = math.min(5, (target * 0.25).ceil());
      final maxAllowed = target + tolerance;

      final carried = uncountedStd.where((c) => skipped.contains(c.id)).toList();
      final regular = uncountedStd.where((c) => !skipped.contains(c.id)).toList();
      var pickedCount = 0;

      // 2a. Carried-over skipped items first
      if (carried.isNotEmpty) {
        final carryMap = <String, _GroupBucket>{};
        for (final c in carried) {
          final meta = _primaryGroup(c);
          carryMap.putIfAbsent(meta.key, () => _GroupBucket(meta)).coins.add(c);
        }
        for (final key in carryMap.keys.toList()..sort()) {
          final b = carryMap[key]!;
          final cgKey = 'carry::${b.meta.key}';
          groups.add(InventoryCycleGroup(
            groupKey: cgKey,
            groupLabel: b.meta.label,
            pickReason: _formatPickReason(
              b.meta.label,
              b.meta.kind,
              b.coins.length,
              dominantSeries: _dominantSeries(b.coins),
              isCarriedOver: true,
            ),
            carriedOver: true,
            coinIds: b.coins.map((c) => c.id).toList(),
          ));
          for (final c in b.coins) {
            items.add(_toItem(c, cgKey, isHighValue: hvIds.contains(c.id), carriedOver: true));
            pickedIds.add(c.id);
          }
          pickedCount += b.coins.length;
        }
      }

      // 2b. Fill target using whole groups
      if (pickedCount < target && regular.isNotEmpty) {
        final rawMap = <String, _GroupBucket>{};
        for (final c in regular) {
          final meta = _primaryGroup(c);
          rawMap.putIfAbsent(meta.key, () => _GroupBucket(meta)).coins.add(c);
        }

        final candidates = <_SubGroup>[];
        for (final key in rawMap.keys.toList()..sort()) {
          final b = rawMap[key]!;
          if (b.coins.length <= maxAllowed) {
            candidates.add(_SubGroup(b.meta.key, b.meta.label, b.meta.kind, _dominantSeries(b.coins), b.coins));
          } else {
            // Sub-group oversized location by series -> denomination -> decade
            final subMap = <String, List<CoinModel>>{};
            for (final c in b.coins) {
              final sub = c.programSeries.trim().isNotEmpty
                  ? c.programSeries.trim()
                  : (c.denomination.trim().isNotEmpty ? c.denomination.trim() : _decadeBucket(c.year));
              subMap.putIfAbsent(sub, () => []).add(c);
            }
            for (final sub in subMap.keys.toList()..sort()) {
              final members = subMap[sub]!;
              if (members.length <= maxAllowed) {
                candidates.add(_SubGroup('${b.meta.key}::${sub.toLowerCase()}', b.meta.label, b.meta.kind, sub, members));
              } else {
                var part = 1;
                for (var i = 0; i < members.length; i += maxAllowed) {
                  final slice = members.sublist(i, math.min(i + maxAllowed, members.length));
                  candidates.add(_SubGroup('${b.meta.key}::${sub.toLowerCase()}#p$part', '${b.meta.label} (Part $part)', b.meta.kind, sub, slice));
                  part++;
                }
              }
            }
          }
        }

        final used = <int>{};
        while (pickedCount < target) {
          final remaining = target - pickedCount;
          int? bestIdx;
          int bestDist = 1 << 30;
          for (var i = 0; i < candidates.length; i++) {
            if (used.contains(i)) continue;
            final len = candidates[i].coins.length;
            if (pickedCount + len <= maxAllowed) {
              final dist = (len - remaining).abs();
              if (bestIdx == null || dist < bestDist) {
                bestDist = dist;
                bestIdx = i;
              }
            }
          }
          if (bestIdx != null) {
            used.add(bestIdx);
            final g = candidates[bestIdx];
            groups.add(InventoryCycleGroup(
              groupKey: g.key,
              groupLabel: g.label,
              pickReason: _formatPickReason(g.label, g.kind, g.coins.length, dominantSeries: g.dominantSeries),
              coinIds: g.coins.map((c) => c.id).toList(),
            ));
            for (final c in g.coins) {
              items.add(_toItem(c, g.key, isHighValue: hvIds.contains(c.id)));
              pickedIds.add(c.id);
            }
            pickedCount += g.coins.length;
          } else {
            if (pickedCount == 0 && candidates.isNotEmpty) {
              final g = candidates.first;
              final slice = g.coins.take(target).toList();
              groups.add(InventoryCycleGroup(
                groupKey: g.key,
                groupLabel: g.label,
                pickReason: _formatPickReason(g.label, g.kind, slice.length, dominantSeries: g.dominantSeries),
                coinIds: slice.map((c) => c.id).toList(),
              ));
              for (final c in slice) {
                items.add(_toItem(c, g.key, isHighValue: hvIds.contains(c.id)));
                pickedIds.add(c.id);
              }
            }
            break;
          }
        }
      }
    }

    final pages = <InventoryCyclePage>[];
    if (items.isNotEmpty) {
      final totalPages = (items.length / itemsPerPage).ceil();
      for (var p = 0; p < totalPages; p++) {
        final chunk = items.sublist(
          p * itemsPerPage,
          math.min((p + 1) * itemsPerPage, items.length),
        );
        pages.add(InventoryCyclePage(
          pageNumber: p + 1,
          totalPages: totalPages,
          qrToken: 'numista:inv:v1:$cycleId:p${p + 1}',
          coinIds: chunk.map((it) => it.coinId).toList(),
        ));
      }
    }

    return InventoryCycle(
      cycleId: cycleId,
      cycleYear: year,
      scheduleType: config.scheduleType,
      status: 'open',
      createdAt: DateTime.now().toUtc().toIso8601String(),
      totalCollectionSizeAtStart: total,
      selectedCount: items.length,
      groups: groups,
      pages: pages,
      items: items,
    );
  }

  static InventoryCycleItem _toItem(
    CoinModel coin,
    String groupKey, {
    required bool isHighValue,
    bool carriedOver = false,
  }) {
    return InventoryCycleItem(
      coinId: coin.id,
      groupKey: groupKey,
      titleSnapshot: buildTitleSnapshot(coin),
      year: coin.year,
      mintMark: coin.mintMark,
      denomination: coin.denomination,
      programSeries: coin.programSeries,
      variety: coin.variety,
      condition: coin.condition,
      storageLocation: coin.storageLocation,
      certNumber: coin.certificationNumber,
      imageUrlObverse: coin.imageUrlObverse,
      isHighValue: isHighValue,
      carriedOver: carriedOver,
    );
  }
}

class _GroupMeta {
  final String key;
  final String label;
  final String kind;
  const _GroupMeta(this.key, this.label, this.kind);
}

class _GroupBucket {
  final _GroupMeta meta;
  final List<CoinModel> coins = [];
  _GroupBucket(this.meta);
}

class _SubGroup {
  final String key;
  final String label;
  final String kind;
  final String dominantSeries;
  final List<CoinModel> coins;
  const _SubGroup(this.key, this.label, this.kind, this.dominantSeries, this.coins);
}
