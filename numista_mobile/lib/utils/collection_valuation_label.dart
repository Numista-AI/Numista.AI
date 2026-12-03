import 'package:intl/intl.dart' as intl;

import '../services/coin_data_normalizer.dart';
import 'collection_item_labels.dart';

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

  /// Photo ID identify/save. Only a positive CPG retail amount is countable.
  /// A source whose provenance method is `photo` counts, including
  /// `AI Photo Identifier`, `photo_id`, and `photo`.
  static bool isPhotoIdRecord(Map<String, dynamic> data) {
    final source = (data['source'] ?? '').toString().trim();
    final savePath = (data['save_path'] ?? data['savePath'] ?? '').toString().trim();
    if (savePath == 'photo_id_fast_save') return true;
    return provenanceMethodLabel(source) == 'photo';
  }

  /// First CPG field above zero. `cpgRetail: 250` still counts when
  /// `cpg_retail` is 0 or empty. Junk strings are skipped, not concatenated.
  static double positiveCpg(Map<String, dynamic> data) => _positiveCpg(data);

  static double _positiveCpg(Map<String, dynamic> data) {
    for (final key in const ['cpgRetail', 'cpg_retail']) {
      if (!data.containsKey(key)) continue;
      final value = _strictPositive(data[key]);
      if (value != null) return value;
    }
    return 0;
  }

  /// Dollars added to Home, All, the coin header, Estate, Morgan, and stats.
  /// Display text and this amount come from the same AI resolution.
  /// Unconfirmed Photo ID adds zero unless CPG retail is above zero.
  /// Greysheet, cost, face, and melt are never used.
  static double countableAmount(Map<String, dynamic> data) {
    final cpg = _positiveCpg(data);
    if (cpg > 0) return cpg;
    if (isPhotoIdRecord(data)) return 0;
    return _resolveAi(data).countedAmount;
  }

  /// Whole-string amount. A range or a phrase is zero, never concatenated.
  static double strictAmount(dynamic val) => _parseNumber(val);

  /// Estate line value. A user-entered FMV override wins, including on Photo ID.
  static double estateCountableFmv({
    required String source,
    required String savePath,
    required double cpgRetail,
    required String aiEstimatedValue,
    double? fmvOverride,
  }) {
    if (fmvOverride != null) return fmvOverride;
    return countableAmount({
      'source': source,
      'save_path': savePath,
      'cpgRetail': cpgRetail,
      'AI Estimated Value': aiEstimatedValue,
    });
  }

  static CollectionValuationLabel fromMap(Map<String, dynamic> data) {
    final cpg = _positiveCpg(data);
    if (cpg > 0) {
      return CollectionValuationLabel(amountText: _fmt.format(cpg), isAiEstimate: false);
    }
    if (isPhotoIdRecord(data)) {
      return const CollectionValuationLabel(amountText: '—', isAiEstimate: false);
    }
    final ai = _resolveAi(data);
    if (ai.displayText != null && ai.displayText != '—') {
      return CollectionValuationLabel(amountText: ai.displayText!, isAiEstimate: true);
    }
    return const CollectionValuationLabel(amountText: '—', isAiEstimate: false);
  }

  /// The first AI field that resolves. A Pending sibling does not hide a later amount.
  /// The text is the same string [fromMap] shows.
  static String? firstValidAiRaw(Map<String, dynamic> data) {
    final ai = _resolveAi(data);
    if (ai.displayText == null || ai.displayText == '—') return null;
    return ai.displayText;
  }

  /// One pass over [aiKeys]. The first field that parses wins for both the
  /// label and the dollars added to a total.
  static _AiResolution _resolveAi(Map<String, dynamic> data) {
    for (final key in aiKeys) {
      if (!data.containsKey(key)) continue;
      final resolved = _parseAiField(data[key]);
      if (resolved != null) return resolved;
    }
    return const _AiResolution();
  }

  /// Clean single amount, clean range (count the low end), or `~` / `about`.
  /// A value above 100,000 resolves to an em dash and zero. Junk returns null
  /// so a later key can still resolve. Nothing here strips leftover digits.
  static _AiResolution? _parseAiField(dynamic raw) {
    if (raw == null) return null;
    var text = raw.toString().trim();
    if (text.isEmpty || CoinDataNormalizer.isZeroOrInvalidAiEstimate(text)) return null;

    var tilde = false;
    final about = RegExp(r'^about\s+', caseSensitive: false).firstMatch(text);
    if (text.startsWith('~')) {
      tilde = true;
      text = text.substring(1).trim();
    } else if (about != null) {
      tilde = true;
      text = text.substring(about.end).trim();
    }

    if (!tilde) {
      final range = _rangePattern.firstMatch(text);
      if (range != null) {
        final low = _strictPositive(range.group(1));
        final high = _strictPositive(range.group(2));
        if (low == null || high == null) return null;
        if (low > _aiCap || high > _aiCap) {
          return const _AiResolution(displayText: '—', countedAmount: 0);
        }
        return _AiResolution(
          displayText: '${_fmt.format(low)}–${_fmt.format(high)}',
          countedAmount: low,
        );
      }
    }

    final amount = _strictPositive(text);
    if (amount == null) return null;
    if (amount > _aiCap) {
      return const _AiResolution(displayText: '—', countedAmount: 0);
    }
    final formatted = _fmt.format(amount);
    return _AiResolution(
      displayText: tilde ? '~$formatted' : formatted,
      countedAmount: amount,
    );
  }

  static const double _aiCap = 100000;

  static final RegExp _rangePattern = RegExp(
    r'^\$?\s*(\d{1,3}(?:,\d{3})+(?:\.\d+)?|\d+(?:\.\d+)?)\s*[-–—]\s*\$?\s*(\d{1,3}(?:,\d{3})+(?:\.\d+)?|\d+(?:\.\d+)?)$',
  );

  /// A positive number, or null when the value is zero, empty, or not a clean amount.
  static double? _strictPositive(dynamic val) {
    if (val == null || val is bool) return null;
    if (val is num) {
      final number = val.toDouble();
      return number > 0 ? number : null;
    }
    final match = RegExp(
      r'^\$?\s*(\d{1,3}(?:,\d{3})+(?:\.\d+)?|\d+(?:\.\d+)?)$',
    ).firstMatch(val.toString().trim());
    if (match == null) return null;
    final number = double.tryParse(match.group(1)!.replaceAll(',', ''));
    if (number == null || number <= 0) return null;
    return number;
  }

  static double _parseNumber(dynamic val) {
    if (val == null) return 0.0;
    if (val is num) return val.toDouble();
    final match = RegExp(r'^\$?\s*(\d+(?:,\d{3})*(?:\.\d+)?)$').firstMatch(val.toString().trim());
    if (match == null) return 0.0;
    return double.tryParse(match.group(1)!.replaceAll(',', '')) ?? 0.0;
  }
}

class _AiResolution {
  final String? displayText;
  final double countedAmount;

  const _AiResolution({this.displayText, this.countedAmount = 0});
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
