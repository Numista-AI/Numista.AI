import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' as intl;
import 'package:numista_ai/constants/denomination_canon.dart';
import 'package:numista_ai/services/coin_data_normalizer.dart';
import 'package:numista_ai/services/melt_value_service.dart';
import 'package:numista_ai/services/valuation_resolver.dart';
import 'package:numista_ai/widgets/grade_badge_widget.dart';

/// Production valuation row extracted for testability and WCAG contrast compliance.
///
/// Implements B05N-8 valuation precedence and MF-C2'/MF-C3' requirements:
/// 1. CPG Retail override (`valCpg > 0`) -> Formatted currency (`$12.50`), no pending chip
///    (intentional B05N-8 change vs shipped `:3170`: verified CPG retail is authoritative
///    even when `enrichment_status == 'pending'`).
/// 2. AI Estimate (`data['AI Estimated Value'] ?? data['ai_estimated_value'] ?? data['ai_value'] ?? data['aiValue']`) ->
///    Filtered against sentinels (`Pending`, `null`, `—`, `none`, `nan`, empty).
///    Supports range strings (`12.00 - 15.00` -> `$12.00 - $15.00`) matching table column `:3345-3355`.
///    Shows `'Value pending AI estimate'` chip iff `enrichment_status == 'pending'`.
/// 3. Fallback -> Face value from denomination via `resolveFaceValue` + `MeltValueService.parseFaceValue`.
///    If `faceValue > 0` -> formatted face value with `'Value pending AI estimate'` chip.
///    If `faceValue <= 0` -> `'—'` with `'Value pending AI estimate'` chip (never `'$0.00'`).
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

  static double _parseNumber(dynamic val) => ValuationResolver.parseNumber(val);

  /// Reads AI value across canonical and legacy Firestore keys, rejecting zero
  /// sentinels (`$0.00`, `0`, `Pending`, `null`, `—`).
  static String? extractValidAiValue(Map<String, dynamic> data) =>
      ValuationResolver.extractValidAiValue(data);

  /// Reuses the exact US origin discriminator from `ValuationResolver`.
  static bool isUsOrigin(Map<String, dynamic> data) =>
      ValuationResolver.isUsOrigin(data);

  /// Resolves face value in USD via shared `ValuationResolver`.
  static double resolveFaceValue(String rawDenom) =>
      ValuationResolver.resolveFaceValue(rawDenom);

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    // v2.2 MF-SAG-C3: dark text #E0BC4A (#D4AF37 was 6.9956:1 on #1E2937); dark chip fill opaque #0D1520 (:3031)
    final chipTextColor = isDark ? const Color(0xFFE0BC4A) : const Color(0xFF856404);
    final chipBgColor = isDark ? const Color(0xFF0D1520) : const Color(0xFFFFF3CD);
    final chipBorderColor = isDark ? const Color(0xFFD4AF37).withAlpha(120) : const Color(0xFFFFEEBA);

    final valCpg = _parseNumber(data['cpg_retail'] ?? data['cpgRetail']);
    final validAiStr = extractValidAiValue(data);
    final enrichmentStatus = data['enrichment_status']?.toString().toLowerCase().trim() ?? '';
    final rawDenom = (data['Denomination'] ?? data['denomination'] ?? '').toString();
    final isUs = isUsOrigin(data);
    final canonicalDenom = DenominationCanon.normalize(
      rawDenom,
      country: (data['Country'] ?? data['country'] ?? '').toString(),
      itemType: (data['item_type'] ?? data['Item Type'] ?? '').toString(),
      isForeign: !isUs,
    );
    final yearStr = (data['Year'] ?? data['year'] ?? '').toString();
    final rawMetal =
        (data['Metal Content'] ?? data['metalContent'] ?? data['metal_content'] ?? '')
            .toString();
    final normMetal = CoinDataNormalizer.normalizeMetal(
      rawMetal,
      year: yearStr,
      canonicalDenom: canonicalDenom,
      isUsCoin: isUs,
    );
    final rawSeries = (data['Program/Series'] ??
            data['program_series'] ??
            data['programSeries'] ??
            '')
        .toString();
    final rawTheme =
        (data['Theme/Subject'] ?? data['theme_subject'] ?? '').toString();
    final qty =
        int.tryParse((data['Quantity'] ?? data['quantity'] ?? '1').toString()) ??
            1;
    final computedMelt = MeltValueService.compute(
          metalContent: normMetal,
          denomination: canonicalDenom.isNotEmpty ? canonicalDenom : rawDenom,
          spotPrices: spotPrices,
          programSeries: rawSeries,
          themeSubject: rawTheme,
          qty: qty,
          coinData: data,
        ) ??
        0.0;
    final parsedStaticMelt = _parseNumber(data['Melt Value'] ?? data['melt_value']);
    final effectiveMelt = math.max(computedMelt, parsedStaticMelt);

    final fmt = intl.NumberFormat.currency(symbol: '\$');

    String displayValue;
    bool showPendingChip = false;

    if (valCpg > 0) {
      // 1. CPG Retail override takes top precedence and suppresses pending chip
      displayValue = fmt.format(valCpg);
      showPendingChip = false;
    } else if (validAiStr != null) {
      // 2. Valid positive AI Estimate present
      final rangeMatch = RegExp(r'^\$?(\d+(?:\.\d+)?)\s*[-–]\s*\$?(\d+(?:\.\d+)?)$').firstMatch(validAiStr);
      if (rangeMatch != null) {
        final v1 = double.tryParse(rangeMatch.group(1)!);
        final v2 = double.tryParse(rangeMatch.group(2)!);
        if (v1 != null && v2 != null && (v1 > 0 || v2 > 0)) {
          displayValue = '\$${v1.toStringAsFixed(2)} - \$${v2.toStringAsFixed(2)}';
        } else {
          final faceValue = isUs
              ? resolveFaceValue(canonicalDenom.isNotEmpty ? canonicalDenom : rawDenom)
              : 0.0;
          final floorVal = math.max(effectiveMelt, faceValue);
          displayValue = floorVal > 0 ? fmt.format(floorVal) : '—';
        }
      } else {
        final parsedAi = _parseNumber(validAiStr);
        displayValue = parsedAi > 0
            ? fmt.format(parsedAi)
            : (validAiStr.startsWith('\$') ? validAiStr : '\$$validAiStr');
      }
      showPendingChip = (enrichmentStatus == 'pending');
    } else {
      // 3. Fallback to max(Live Melt, Face Value), never $0.00
      final faceValue = isUs
          ? resolveFaceValue(canonicalDenom.isNotEmpty ? canonicalDenom : rawDenom)
          : 0.0;
      final floorVal = math.max(effectiveMelt, faceValue);
      displayValue = floorVal > 0 ? fmt.format(floorVal) : '—';
      showPendingChip = true;
    }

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
            if (showPendingChip) ...[
              const SizedBox(width: 4),
              Tooltip(
                message: 'Value pending AI estimate',
                child: Container(
                  key: const Key('valuation_pending_chip'), // v2.1 MF-SAG-C3
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                  decoration: BoxDecoration(
                    color: chipBgColor,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: chipBorderColor),
                  ),
                  child: Text(
                    'Pending',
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
