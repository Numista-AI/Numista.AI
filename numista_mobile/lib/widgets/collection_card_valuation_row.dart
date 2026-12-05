import 'package:flutter/material.dart';
import 'package:numista_ai/constants/denomination_canon.dart';
import 'package:numista_ai/services/melt_value_service.dart';
import 'package:numista_ai/utils/collection_valuation_label.dart';
import 'package:numista_ai/widgets/grade_badge_widget.dart';

/// Production valuation row extracted for testability and WCAG contrast compliance.
///
/// 1. CPG retail above zero: that amount. No AI label and no Pending.
/// 2. A real AI estimate: that amount with an "AI estimate" chip. Never Pending.
///    A sibling key that still says Pending does not hide the amount.
/// 3. Otherwise an em dash. Melt and face stay off this row.
///
/// WCAG Contrast across themes (MF-C6'):
/// - Dark Mode (v2.2): `#E0BC4A` against `#1E2937` (8.03:1) and `#0D1520` (10.01:1; also the opaque dark chip fill) -> PASSES AAA (>= 7.0:1).
/// - Light Mode: `#856404` against `#FFFFFF` (5.49:1), `#F5F5F0` (5.02:1), and light chip fill `#FFF3CD` (4.96:1) -> PASSES AA (>= 4.5:1).
class CollectionCardValuationRow extends StatelessWidget {
  final Map<String, dynamic> data;
  final String condition;
  final Map<String, double> spotPrices;

  const CollectionCardValuationRow({
    super.key,
    required this.data,
    this.condition = '',
    this.spotPrices = const {},
  });

  /// Reads AI value across canonical and legacy Firestore keys, rejecting zero
  /// sentinels (`$0.00`, `0`, `Pending`, `null`, `—`).
  static String? extractValidAiValue(Map<String, dynamic> data) {
    return CollectionValuationLabel.firstValidAiRaw(data);
  }

  /// Exact US origin allowlist matching `my_collection_screen.dart` (`usAllowList`).
  static const Set<String> _usAllowList = {
    'united states', 'usa', 'us', 'united states of america', 'u.s.', 'u.s.a.',
    'united states mint', 'puerto rico', 'guam', 'u.s. virgin islands', 'usvi',
    'american samoa', 'northern mariana islands', 'confederate states', 'csa', 'us philippines',
  };

  static const Set<String> _usDenoms = {
    'quarter dollar', 'quarter', 'dime', 'half dime', 'five cents', 'nickel',
    'three cent nickel', 'three cent silver', 'three cents', 'two cents',
    'half cent', 'one cent', 'cent', 'penny', '1c', '1¢', '5c', '5¢',
    '10c', '10¢', '25c', '25¢', '50c', '50¢', 'lincoln cent',
    'jefferson nickel', 'half dollar', 'dollar',
    'five dollars (half eagle)', 'half eagle', 'eagle', 'double eagle',
  };

  /// Reuses the exact US origin discriminator from `my_collection_screen.dart` (`_F.country`, `is_foreign`).
  /// Returns `false` when `is_foreign == true` or when a non-empty `Country`/`country` is not in `_usAllowList`.
  static bool isUsOrigin(Map<String, dynamic> data) {
    if (data['is_foreign'] == true) return false;
    if (data['is_foreign'] == false) return true;
    final countryClean = (data['Country'] ?? data['country'] ?? '').toString().toLowerCase().trim();
    if (_usAllowList.contains(countryClean)) return true;
    if (countryClean.isEmpty || countryClean == 'none') {
      final denomClean = (data['Denomination'] ?? data['denomination'] ?? '').toString().toLowerCase().trim();
      if (denomClean.contains('centime') ||
          denomClean.contains('centavo') ||
          denomClean.contains('centesim') ||
          denomClean.contains('euro')) {
        return false;
      }
      final isUSDenom = _usDenoms.contains(denomClean) ||
          denomClean.contains('quarter') ||
          denomClean.contains('dime');
      return isUSDenom || denomClean.isEmpty;
    }
    return false;
  }

  /// Resolves face value in USD for canonical (`DenominationCanon`), colloquial,
  /// and historical US denominations (`Half Dime`, `Three Cent Nickel`).
  static double resolveFaceValue(String rawDenom) {
    final trimmed = rawDenom.trim();
    if (trimmed.isEmpty) return 0.0;

    // 1. Exact check against DenominationCanon constants
    switch (trimmed) {
      case DenominationCanon.cent:
        return 0.01;
      case DenominationCanon.fiveCents:
        return 0.05;
      case DenominationCanon.dime:
        return 0.10;
      case DenominationCanon.quarterDollar:
        return 0.25;
      case DenominationCanon.halfDollar:
        return 0.50;
      case DenominationCanon.dollar:
        return 1.00;
    }

    // 2. Delegate to MeltValueService.parseFaceValue (patched for multi-word order)
    return MeltValueService.parseFaceValue(trimmed, qty: 1);
  }

  /// Resolves face value preferring the client denomination lookup over any stale stored `face_value` (D3).
  static double resolveEffectiveFaceValue(Map<String, dynamic> data) {
    if (!isUsOrigin(data)) return 0.0;
    final rawDenom = (data['Denomination'] ?? data['denomination'] ?? '').toString().trim();
    final lookup = resolveFaceValue(rawDenom);
    if (lookup > 0.0) return lookup;

    final rawStored = data['face_value'] ?? data['Face Value'] ?? data['faceValue'];
    if (rawStored is num && rawStored.toDouble() > 0.0) return rawStored.toDouble();
    if (rawStored != null) {
      final parsed = double.tryParse(rawStored.toString().replaceAll(r'$', '').replaceAll(',', '').trim());
      if (parsed != null && parsed > 0.0) return parsed;
    }
    return 0.0;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    // v2.2 MF-SAG-C3: dark text #E0BC4A (#D4AF37 was 6.9956:1 on #1E2937); dark chip fill opaque #0D1520 (:3031)
    final chipTextColor = isDark ? const Color(0xFFE0BC4A) : const Color(0xFF856404);
    final chipBgColor = isDark ? const Color(0xFF0D1520) : const Color(0xFFFFF3CD);
    final chipBorderColor = isDark ? const Color(0xFFD4AF37).withAlpha(120) : const Color(0xFFFFEEBA);

    final label = CollectionValuationLabel.fromMap(data);
    final displayValue = label.amountText;
    final showAiEstimateLabel = label.isAiEstimate;

    final priceWidget = Text(
      displayValue,
      maxLines: 1,
      softWrap: false,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.bold,
        color: chipTextColor,
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final content = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            priceWidget,
            if (showAiEstimateLabel) ...[
              const SizedBox(width: 4),
              Tooltip(
                message: 'AI estimate',
                child: Container(
                  key: const Key('valuation_ai_estimate_chip'),
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                  decoration: BoxDecoration(
                    color: chipBgColor,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: chipBorderColor),
                  ),
                  child: Text(
                    'AI estimate',
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(
                      fontSize: 10,
                      color: chipTextColor,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
            ],
            if (condition.isNotEmpty) ...[
              const SizedBox(width: 6),
              GradeBadgeWidget(
                gradeCode: condition,
                compact: true,
              ),
            ],
          ],
        );
        return SizedBox(
          width: constraints.maxWidth.isFinite ? constraints.maxWidth : null,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: content,
          ),
        );
      },
    );
  }
}
