import 'dart:math' as math;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:intl/intl.dart' as intl;
import '../constants/denomination_canon.dart';
import 'coin_data_normalizer.dart';
import 'melt_value_service.dart';

/// Attribution source for a resolved retail/estimated valuation.
enum ValuationSource {
  cpgRetail,
  aiEstimate,
  meltOrFace,
  none,
}

/// Result of resolving an item's displayable retail/estimated value under
/// Plan A v1.1 §3 rules (strictly excluding Greysheet wholesale Bid/Ask and
/// enforcing 24-hour CPG freshness).
class ResolvedValuation {
  final double numericValue;
  final String displayValue;
  final ValuationSource source;
  final bool isStaleCpg;
  final DateTime? priceLastUpdated;

  const ResolvedValuation({
    required this.numericValue,
    required this.displayValue,
    required this.source,
    this.isStaleCpg = false,
    this.priceLastUpdated,
  });

  static const String staleCpgLabel = 'CPG price >24h old — not shown';

  String get sourceLabel {
    switch (source) {
      case ValuationSource.cpgRetail:
        return 'CPG Retail';
      case ValuationSource.aiEstimate:
        return 'AI Estimate';
      case ValuationSource.meltOrFace:
        return 'Melt / Face';
      case ValuationSource.none:
        return '—';
    }
  }
}

/// Shared valuation resolver used by Custom Reports and CollectionCardValuationRow
/// so card UI and reports never disagree.
///
/// Precedence (Plan A v1.1 §3):
///   1. Fresh CPG® Retail (`cpgRetail > 0` AND `priceLastUpdated` within 24h)
///   2. Valid AI Estimated Value (strictly excluding legacy Greysheet Bid-to-CPG range strings)
///   3. Floor of `max(Live Melt Value, US Face Value)`
///
/// Greysheet wholesale `greysheetBid` / `greysheetAsk` are NEVER returned or printed.
class ValuationResolver {
  ValuationResolver._();

  static const Duration cpgFreshnessWindow = Duration(hours: 24);

  static const String cpgAttributionText =
      'Coin, note & medal value estimates based on Red Book / CPG® Retail data from Greysheet.com';
  static const String cpgAttributionUrl = 'https://www.greysheet.com';

  static final intl.NumberFormat _currencyFmt =
      intl.NumberFormat.currency(symbol: '\$', decimalDigits: 2);

  static String formatCurrency(double amount) => _currencyFmt.format(amount);

  static double parseNumber(dynamic val) {
    if (val == null) return 0.0;
    if (val is num) return val.toDouble();
    final s = val.toString().trim();
    final m = RegExp(r'^\$?\s*(\d+(?:,\d{3})*(?:\.\d+)?)$').firstMatch(s);
    if (m == null) return 0.0;
    return double.tryParse(m.group(1)!.replaceAll(',', '')) ?? 0.0;
  }

  static DateTime? parseTimestamp(dynamic raw) {
    if (raw == null) return null;
    if (raw is DateTime) return raw;
    if (raw is Timestamp) return raw.toDate();
    if (raw is String && raw.trim().isNotEmpty) {
      return DateTime.tryParse(raw.trim());
    }
    return null;
  }

  /// Reads AI value across canonical and legacy Firestore keys, rejecting zero
  /// sentinels (`$0.00`, `0`, `Pending`, `null`, `—`).
  static String? extractValidAiValue(Map<String, dynamic> data) {
    final candidates = [
      data['AI Estimated Value'],
      data['ai_estimated_value'],
      data['ai_value'],
      data['aiValue'],
      data['estimated_value'],
    ];
    for (final raw in candidates) {
      if (raw == null) continue;
      final trimmed = raw.toString().trim();
      if (CoinDataNormalizer.isZeroOrInvalidAiEstimate(trimmed)) continue;
      return trimmed;
    }
    return null;
  }

  /// Exact US origin allowlist matching `CollectionCardValuationRow`.
  static const Set<String> _usAllowList = {
    'united states', 'usa', 'us', 'united states of america', 'u.s.', 'u.s.a.',
    'united states mint', 'puerto rico', 'guam', 'u.s. virgin islands', 'usvi',
    'american samoa', 'northern mariana islands', 'confederate states', 'csa',
    'us philippines',
  };

  static const Set<String> _usDenoms = {
    'quarter dollar', 'quarter', 'dime', 'half dime', 'five cents', 'nickel',
    'three cent nickel', 'three cent silver', 'three cents', 'two cents',
    'half cent', 'one cent', 'cent', 'penny', '1c', '1¢', '5c', '5¢',
    '10c', '10¢', '25c', '25¢', '50c', '50¢', 'lincoln cent',
    'jefferson nickel', 'half dollar', 'dollar',
    'five dollars (half eagle)', 'half eagle', 'eagle', 'double eagle',
  };

  static bool isUsOrigin(Map<String, dynamic> data) {
    if (data['is_foreign'] == true) return false;
    if (data['is_foreign'] == false) return true;
    final countryClean =
        (data['Country'] ?? data['country'] ?? '').toString().toLowerCase().trim();
    if (_usAllowList.contains(countryClean)) return true;
    if (countryClean.isEmpty || countryClean == 'none') {
      final denomClean = (data['Denomination'] ?? data['denomination'] ?? '')
          .toString()
          .toLowerCase()
          .trim();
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

  static double resolveFaceValue(String rawDenom) {
    final trimmed = rawDenom.trim();
    if (trimmed.isEmpty) return 0.0;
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
    return MeltValueService.parseFaceValue(trimmed, qty: 1);
  }

  /// Detects legacy `"$gs_bid - $cpg_retail"` range strings written by old batch
  /// scripts (`batch_greysheet_direct.py:187`) so wholesale Bid NEVER leaks into
  /// reports, including when CPG is stale (>24h).
  static bool isLegacyGreysheetRangeString(
    String aiStr, {
    required double cpgRetail,
    required double greysheetBid,
  }) {
    final rangeMatch = RegExp(
      r'^\$?\s*(\d+(?:,\d{3})*(?:\.\d+)?)\s*[-–]\s*\$?\s*(\d+(?:,\d{3})*(?:\.\d+)?)$',
    ).firstMatch(aiStr.trim());
    if (rangeMatch == null) return false;
    if (greysheetBid > 0 || cpgRetail > 0) {
      return true;
    }
    return false;
  }

  /// Resolves the compliant retail/estimated valuation for a single item
  /// (multiplied by [quantity] for total line-item valuation).
  static ResolvedValuation resolve({
    required Map<String, dynamic> data,
    required Map<String, double> spotPrices,
    int quantity = 1,
    DateTime? nowUtc,
    bool enforce24hCpgFreshness = true,
  }) {
    final qty = quantity > 0 ? quantity : 1;
    final now = (nowUtc ?? DateTime.now().toUtc()).toUtc();

    final cpgUnit = parseNumber(data['cpg_retail'] ?? data['cpgRetail']);
    final gsBid = parseNumber(data['greysheet_bid'] ?? data['greysheetBid']);
    final priceLastUpdated = parseTimestamp(
      data['priceLastUpdated'] ?? data['price_last_updated'],
    );

    bool isStaleCpg = false;
    if (cpgUnit > 0) {
      if (enforce24hCpgFreshness) {
        if (priceLastUpdated == null ||
            now.difference(priceLastUpdated.toUtc()) > cpgFreshnessWindow) {
          isStaleCpg = true;
        }
      }
      if (!isStaleCpg) {
        final totalCpg = cpgUnit * qty;
        return ResolvedValuation(
          numericValue: totalCpg,
          displayValue: formatCurrency(totalCpg),
          source: ValuationSource.cpgRetail,
          isStaleCpg: false,
          priceLastUpdated: priceLastUpdated,
        );
      }
    }

    // Priority 2: Valid AI Estimated Value (ONLY if it does not embed Greysheet wholesale Bid)
    final validAiStr = extractValidAiValue(data);
    if (validAiStr != null &&
        !isLegacyGreysheetRangeString(
          validAiStr,
          cpgRetail: cpgUnit,
          greysheetBid: gsBid,
        )) {
      final rangeMatch = RegExp(
        r'^\$?\s*(\d+(?:,\d{3})*(?:\.\d+)?)\s*[-–]\s*\$?\s*(\d+(?:,\d{3})*(?:\.\d+)?)$',
      ).firstMatch(validAiStr);
      if (rangeMatch != null) {
        final v1 = double.tryParse(rangeMatch.group(1)!.replaceAll(',', ''));
        final v2 = double.tryParse(rangeMatch.group(2)!.replaceAll(',', ''));
        if (v1 != null && v2 != null && (v1 > 0 || v2 > 0)) {
          final midTotal = ((v1 + v2) / 2.0) * qty;
          return ResolvedValuation(
            numericValue: midTotal,
            displayValue: formatCurrency(midTotal),
            source: ValuationSource.aiEstimate,
            isStaleCpg: isStaleCpg,
            priceLastUpdated: priceLastUpdated,
          );
        }
      } else {
        final parsedAi = parseNumber(validAiStr);
        if (parsedAi > 0) {
          final totalAi = parsedAi * qty;
          return ResolvedValuation(
            numericValue: totalAi,
            displayValue: formatCurrency(totalAi),
            source: ValuationSource.aiEstimate,
            isStaleCpg: isStaleCpg,
            priceLastUpdated: priceLastUpdated,
          );
        }
      }
    }

    // Priority 3: Floor of max(Live Melt Value, US Face Value)
    final rawDenom =
        (data['Denomination'] ?? data['denomination'] ?? '').toString();
    final isUs = isUsOrigin(data);
    final canonicalDenom = DenominationCanon.normalize(
      rawDenom,
      country: (data['Country'] ?? data['country'] ?? '').toString(),
      itemType: (data['item_type'] ?? data['Item Type'] ?? '').toString(),
      isForeign: !isUs,
    );
    final yearStr = (data['Year'] ?? data['year'] ?? '').toString();
    final rawMetal = (data['Metal Content'] ??
            data['metalContent'] ??
            data['metal_content'] ??
            '')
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
    final parsedStaticMelt =
        parseNumber(data['Melt Value'] ?? data['melt_value']) * qty;
    final effectiveMelt = math.max(computedMelt, parsedStaticMelt);

    final faceUnit = isUs
        ? resolveFaceValue(canonicalDenom.isNotEmpty ? canonicalDenom : rawDenom)
        : 0.0;
    final faceTotal = faceUnit * qty;

    final floorVal = math.max(effectiveMelt, faceTotal);
    if (floorVal > 0) {
      return ResolvedValuation(
        numericValue: floorVal,
        displayValue: formatCurrency(floorVal),
        source: ValuationSource.meltOrFace,
        isStaleCpg: isStaleCpg,
        priceLastUpdated: priceLastUpdated,
      );
    }

    return ResolvedValuation(
      numericValue: 0.0,
      displayValue: '—',
      source: ValuationSource.none,
      isStaleCpg: isStaleCpg,
      priceLastUpdated: priceLastUpdated,
    );
  }
}
