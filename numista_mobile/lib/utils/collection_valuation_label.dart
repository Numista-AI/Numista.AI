import 'package:intl/intl.dart' as intl;

import '../services/coin_data_normalizer.dart';

/// One collection-value label for every surface.
///
/// 1. CPG retail above zero: that amount. No AI label.
/// 2. Else a real AI estimate: that amount, labeled "AI estimate".
/// 3. Else an em dash. Melt and face are not used, and the word Pending is not used.
class CollectionValuationLabel {
  final String amountText;
  final bool isAiEstimate;

  const CollectionValuationLabel({
    required this.amountText,
    required this.isAiEstimate,
  });

  static const List<String> aiKeys = [
    'AI Estimated Value',
    'ai_estimated_value',
    'ai_value',
    'aiValue',
    'estimated_value',
    'estValue',
    'ai_est_value',
  ];

  static final intl.NumberFormat _fmt =
      intl.NumberFormat.currency(symbol: r'$', decimalDigits: 2);

  static CollectionValuationLabel fromMap(Map<String, dynamic> data) {
    final cpg = _parseNumber(data['cpg_retail'] ?? data['cpgRetail']);
    if (cpg > 0) {
      return CollectionValuationLabel(amountText: _fmt.format(cpg), isAiEstimate: false);
    }
    final valSource = (data['valuation_source'] ?? '').toString().trim();
    if (valSource == 'face_value_floor' && _firstValidAi({'AI Estimated Value': data['AI Estimated Value']}) == null) {
      return const CollectionValuationLabel(amountText: '—', isAiEstimate: false);
    }
    final ai = _firstValidAi(data);
    if (ai != null) {
      return CollectionValuationLabel(amountText: ai, isAiEstimate: true);
    }
    return const CollectionValuationLabel(amountText: '—', isAiEstimate: false);
  }

  /// The first AI field that is a real amount, skipping Pending and other sentinels.
  /// A sibling key that still says Pending does not hide a dollar amount on another key.
  static String? firstValidAiRaw(Map<String, dynamic> data) => _firstValidAi(data);

  static String? _firstValidAi(Map<String, dynamic> data) {
    for (final key in aiKeys) {
      if (!data.containsKey(key) || data[key] == null) continue;
      final raw = data[key].toString().trim();
      if (raw.isEmpty || CoinDataNormalizer.isZeroOrInvalidAiEstimate(raw)) continue;
      final range = RegExp(r'^\$?(\d+(?:\.\d+)?)\s*[-–]\s*\$?(\d+(?:\.\d+)?)$').firstMatch(raw);
      if (range != null) {
        final a = double.tryParse(range.group(1)!);
        final b = double.tryParse(range.group(2)!);
        if (a == null || b == null || (a <= 0 && b <= 0)) continue;
        return '\$${a.toStringAsFixed(2)} - \$${b.toStringAsFixed(2)}';
      }
      final amount = _parseNumber(raw);
      if (amount <= 0) continue;
      return _fmt.format(amount);
    }
    return null;
  }

  static double _parseNumber(dynamic val) {
    if (val == null) return 0.0;
    if (val is num) return val.toDouble();
    final match = RegExp(r'^\$?\s*(\d+(?:,\d{3})*(?:\.\d+)?)$').firstMatch(val.toString().trim());
    if (match == null) return 0.0;
    return double.tryParse(match.group(1)!.replaceAll(',', '')) ?? 0.0;
  }
}

/// Counts stay hidden until auth is resolved and each collection has a first snapshot.
bool collectionCountsReady({
  required bool authResolved,
  required bool coinsReady,
  required bool currencyReady,
  required bool worldReady,
}) {
  return authResolved && coinsReady && currencyReady && worldReady;
}

/// A stream we chose not to open is a definite empty. A live stream is ready
/// once it has data or has finished.
bool collectionStreamReady({
  required bool subscribed,
  required bool hasData,
  required bool finished,
}) {
  if (!subscribed) return true;
  return hasData || finished;
}
