import 'package:intl/intl.dart' as intl;
import '../constants/denomination_canon.dart';
import '../models/coin_model.dart';
import '../models/custom_report_models.dart';
import '../utils/mint_helpers.dart';
import '../utils/text_sanitizer.dart';
import 'coin_data_normalizer.dart';
import 'melt_value_service.dart';
import 'valuation_resolver.dart';

/// Deterministic client-side Custom Report evaluation engine (Plan A v1.1).
///
/// - Evaluates all 10 filter dimensions (AND across categories, OR within multi-select)
/// - Computes pure precious metal weight via `MeltValueService.troyOzPureMetal`
/// - Computes live melt via `MeltValueService.compute`
/// - Resolves retail/estimated value via `ValuationResolver.resolve` (enforcing
///   24h CPG freshness & strictly excluding Greysheet wholesale Bid/Ask)
/// - Produces P10-clean, comma-formatted display cells with zero raw booleans,
///   zero raw IDs, and zero literal `null`/`None`/`NaN` tokens.
class CustomReportEngine {
  CustomReportEngine._();

  static final intl.NumberFormat _intFmt = intl.NumberFormat('#,##0');
  static final intl.NumberFormat _currencyFmt =
      intl.NumberFormat.currency(symbol: '\$', decimalDigits: 2);
  static final intl.NumberFormat _ozFmt = intl.NumberFormat('#,##0.000');

  static String formatInt(int value) => _intFmt.format(value);
  static String formatCurrency(double value) => _currencyFmt.format(value);
  static String formatOz(double oz) => _ozFmt.format(oz);

  /// Evaluates a [CustomReportDefinition] against [items] and [spotMeta].
  static EvaluatedReportResult evaluate({
    required CustomReportDefinition definition,
    required List<ReportSourceItem> items,
    required SpotPricesMeta spotMeta,
    DateTime? nowUtc,
  }) {
    final runTime = nowUtc ?? DateTime.now().toUtc();
    final filter = definition.filters;

    final List<EvaluatedReportRow> matchedRows = [];
    final List<String> staleCpgIds = [];
    bool hasFreshCpg = false;
    DateTime? latestCpgDate;

    for (final item in items) {
      if (!_matchesOwnership(item, filter.ownership)) continue;

      final evaluated = _evaluateItem(
        item: item,
        spotPrices: spotMeta.prices,
        nowUtc: runTime,
      );

      if (!_matchesFilters(item, evaluated, filter)) continue;

      matchedRows.add(evaluated);
      if (evaluated.isStaleCpg && !item.isWishlist) {
        staleCpgIds.add(item.docId);
      }
      if (evaluated.isFreshCpg) {
        hasFreshCpg = true;
        if (evaluated.priceLastUpdated != null &&
            (latestCpgDate == null ||
                evaluated.priceLastUpdated!.isAfter(latestCpgDate))) {
          latestCpgDate = evaluated.priceLastUpdated;
        }
      }
    }

    _sortRows(matchedRows, definition.sortBy);

    final groups = _groupRows(matchedRows, definition.groupBy);
    final grandTotals = _computeTotals(matchedRows);

    return EvaluatedReportResult(
      definition: definition,
      rows: matchedRows,
      groups: groups,
      grandTotals: grandTotals,
      spotMeta: spotMeta,
      generatedAt: runTime,
      staleCpgCoinIds: staleCpgIds,
      hasFreshCpgPrices: hasFreshCpg,
      latestCpgUpdatedAt: latestCpgDate,
    );
  }

  /// Collects distinct plain-English filter choices from a user's items so
  /// Step 1 dropdowns/chips stay tailored to their actual collection.
  static Map<String, List<String>> extractDistinctFilterOptions(
    List<ReportSourceItem> items,
  ) {
    final denoms = <String>{...DenominationCanon.usCirculating};
    final seriesSet = <String>{};
    final countries = <String>{'USA'};
    final locations = <String>{};
    bool hasNoLocation = false;

    for (final item in items) {
      final data = item.rawData;
      final isUs = ValuationResolver.isUsOrigin(data);
      final rawDenom =
          (data['Denomination'] ?? data['denomination'] ?? '').toString().trim();
      final normDenom = DenominationCanon.normalize(
        rawDenom,
        country: (data['Country'] ?? data['country'] ?? '').toString(),
        itemType: (data['item_type'] ?? data['Item Type'] ?? '').toString(),
        isForeign: !isUs,
      );
      if (normDenom.isNotEmpty) denoms.add(normDenom);

      final s = _cleanText(
        data['Program/Series'] ?? data['programSeries'] ?? data['program_series'],
      );
      if (s.isNotEmpty) seriesSet.add(s);

      final c = _normalizeCountry(data);
      if (c.isNotEmpty) countries.add(c);

      final loc = _cleanText(
        data['Storage Location'] ??
            data['storageLocation'] ??
            data['storage_location'],
      );
      if (loc.isEmpty) {
        hasNoLocation = true;
      } else {
        locations.add(loc);
      }
    }

    final sortedLocations = locations.toList()..sort();
    if (hasNoLocation) {
      sortedLocations.add(ReportFilter.noLocationToken);
    }

    return {
      'denominations': denoms.toList()..sort(),
      'series': seriesSet.toList()..sort(),
      'countries': countries.toList()..sort(),
      'storageLocations': sortedLocations,
    };
  }

  static bool _matchesOwnership(ReportSourceItem item, String ownership) {
    switch (ownership.toLowerCase()) {
      case 'wishlist':
        return item.isWishlist;
      case 'both':
        return true;
      case 'owned':
      default:
        return !item.isWishlist;
    }
  }

  static EvaluatedReportRow _evaluateItem({
    required ReportSourceItem item,
    required Map<String, double> spotPrices,
    required DateTime nowUtc,
  }) {
    final data = item.rawData;
    final coin = CoinModel.fromMap(data, item.docId);
    final isUs = ValuationResolver.isUsOrigin(data);

    final rawDenom = coin.denomination.trim().isNotEmpty
        ? coin.denomination.trim()
        : _cleanText(data['Denomination'] ?? data['denomination']);
    final canonicalDenom = DenominationCanon.normalize(
      rawDenom,
      country: coin.country,
      itemType: (data['item_type'] ?? data['Item Type'] ?? '').toString(),
      isForeign: !isUs,
    );
    final effectiveDenom =
        canonicalDenom.isNotEmpty ? canonicalDenom : rawDenom;

    final yearClean = _cleanYear(coin.year);
    final yearNumeric = _extractYearInt(yearClean);

    final mintMark = MintHelpers.readMintMark(data).trim();
    final mintFacility = MintHelpers.readMintFacility(data).trim();
    final mintDisplay = mintMark.isNotEmpty
        ? mintMark
        : (mintFacility.isNotEmpty ? mintFacility : 'No Mint Mark');

    final qty = _parseQty(data['Quantity'] ?? data['quantity'] ?? coin.quantity);

    final rawMetal = coin.metalContent.trim().isNotEmpty
        ? coin.metalContent.trim()
        : _cleanText(data['Metal Content'] ?? data['metal_content']);
    final normMetal = CoinDataNormalizer.normalizeMetal(
      rawMetal,
      year: yearClean,
      canonicalDenom: effectiveDenom,
      isUsCoin: isUs,
    );

    final preciousMetal = item.category == 'currency'
        ? null
        : MeltValueService.metalOf(
            metalContent: normMetal.isNotEmpty ? normMetal : rawMetal,
            denomination: effectiveDenom,
            programSeries: coin.programSeries,
            themeSubject: coin.themeSubject,
            coinData: data,
          );

    final pureOz = (item.category == 'currency')
        ? null
        : MeltValueService.troyOzPureMetal(
            metalContent: normMetal.isNotEmpty ? normMetal : rawMetal,
            denomination: effectiveDenom,
            programSeries: coin.programSeries,
            themeSubject: coin.themeSubject,
            qty: qty,
            coinData: data,
          );

    final meltUsd = (item.category == 'currency')
        ? null
        : MeltValueService.compute(
            metalContent: normMetal.isNotEmpty ? normMetal : rawMetal,
            denomination: effectiveDenom,
            spotPrices: spotPrices,
            programSeries: coin.programSeries,
            themeSubject: coin.themeSubject,
            qty: qty,
            coinData: data,
          );

    final costUnit = _parseCost(
      data['Cost'] ?? data['Purchase Cost'] ?? data['purchaseCost'] ?? coin.purchaseCost,
    );
    final costTotal = costUnit * qty;

    final resolved = ValuationResolver.resolve(
      data: data,
      spotPrices: spotPrices,
      quantity: qty,
      nowUtc: nowUtc,
      enforce24hCpgFreshness: true,
    );

    final gradeDisplay = _formatGrade(coin, data);
    final displayName = _buildDisplayName(
      item: item,
      coin: coin,
      year: yearClean,
      denomination: effectiveDenom,
    );

    final weightDisplay = _formatWeight(pureOz, preciousMetal);
    final metalContentDisplay = normMetal.isNotEmpty
        ? normMetal
        : (rawMetal.isNotEmpty ? rawMetal : (item.category == 'currency' ? 'Paper Currency' : '—'));
    final meltDisplay =
        (meltUsd != null && meltUsd > 0) ? formatCurrency(meltUsd) : '—';
    final costDisplay = formatCurrency(costTotal);

    final storageLoc = _cleanText(
      data['Storage Location'] ??
          data['storageLocation'] ??
          data['storage_location'] ??
          coin.storageLocation,
    );
    final notesBase = _cleanText(
      data['Notes'] ??
          data['notes'] ??
          data['Personal Notes'] ??
          data['Personal Notes I'] ??
          data['personalNotes'] ??
          coin.personalNotes,
    );
    final notesDisplay = resolved.isStaleCpg
        ? (notesBase.isEmpty
            ? ResolvedValuation.staleCpgLabel
            : '$notesBase (${ResolvedValuation.staleCpgLabel})')
        : (notesBase.isEmpty ? '—' : notesBase);

    final seriesDisplay = _cleanText(
      coin.programSeries.isNotEmpty
          ? coin.programSeries
          : (data['currency_type'] ?? data['series'] ?? ''),
    );

    return EvaluatedReportRow(
      docId: item.docId,
      displayName: displayName,
      year: yearClean,
      yearNumeric: yearNumeric,
      mint: mintDisplay,
      grade: gradeDisplay,
      quantity: qty,
      pureMetalOz: pureOz,
      preciousMetal: preciousMetal,
      weightDisplay: weightDisplay,
      metalContentDisplay: metalContentDisplay,
      meltUsd: meltUsd,
      meltDisplay: meltDisplay,
      costUsd: costTotal,
      costDisplay: costDisplay,
      estimatedUsd: resolved.numericValue,
      estimatedDisplay: resolved.displayValue,
      valueSourceLabel: resolved.sourceLabel,
      isFreshCpg: resolved.source == ValuationSource.cpgRetail,
      isStaleCpg: resolved.isStaleCpg,
      priceLastUpdated: resolved.priceLastUpdated,
      notesDisplay: notesDisplay,
      storageLocationDisplay:
          storageLoc.isEmpty ? ReportFilter.noLocationToken : storageLoc,
      seriesDisplay: seriesDisplay.isEmpty ? 'General' : seriesDisplay,
      denominationDisplay:
          effectiveDenom.isEmpty ? 'Unspecified' : effectiveDenom,
      countryDisplay: _normalizeCountry(data),
      categoryDisplay: _categoryLabel(item.category),
      ownershipDisplay: item.isWishlist ? 'My Wishlist' : 'My Collection',
    );
  }

  static bool _matchesFilters(
    ReportSourceItem item,
    EvaluatedReportRow row,
    ReportFilter filter,
  ) {
    // 1. Metal / Composition
    if (filter.metals.isNotEmpty) {
      final bucket = _metalBucket(row);
      final wanted = filter.metals.map((m) => m.toLowerCase().trim()).toSet();
      if (!wanted.contains(bucket)) return false;
    }

    // 2. Denomination
    if (filter.denominations.isNotEmpty) {
      final wanted =
          filter.denominations.map((d) => d.toLowerCase().trim()).toSet();
      if (!wanted.contains(row.denominationDisplay.toLowerCase().trim())) {
        return false;
      }
    }

    // 3. Series / Program
    if (filter.series.isNotEmpty) {
      final wanted = filter.series.map((s) => s.toLowerCase().trim()).toSet();
      if (!wanted.contains(row.seriesDisplay.toLowerCase().trim())) {
        return false;
      }
    }

    // 4. Year Range
    if (filter.yearMin != null) {
      if (row.yearNumeric == null || row.yearNumeric! < filter.yearMin!) {
        return false;
      }
    }
    if (filter.yearMax != null) {
      if (row.yearNumeric == null || row.yearNumeric! > filter.yearMax!) {
        return false;
      }
    }

    // 5. Mint / Mint Mark
    if (filter.mints.isNotEmpty) {
      final wanted = filter.mints.map((m) => m.toLowerCase().trim()).toSet();
      final rowMint = row.mint.toLowerCase().trim();
      final matched = wanted.any((w) =>
          rowMint == w ||
          (w == 'no mint mark' && (rowMint.isEmpty || rowMint == 'no mint mark')) ||
          (w.length == 1 && rowMint == w));
      if (!matched) return false;
    }

    // 6. Grade / Condition
    if (filter.grades.isNotEmpty) {
      final gradeUpper = row.grade.toUpperCase();
      final matched = filter.grades.any((g) {
        final gl = g.toLowerCase().trim();
        if (gl == 'certified ms') {
          return RegExp(r'\bMS\s*\d').hasMatch(gradeUpper);
        }
        if (gl == 'certified pf') {
          return RegExp(r'\b(PF|PR)\s*\d').hasMatch(gradeUpper);
        }
        if (gl == 'raw / ungraded') {
          return gradeUpper.contains('UNGRADED') ||
              gradeUpper.contains('RAW') ||
              (!RegExp(r'\b(PCGS|NGC|ANACS|CACG|CAC|PMG)\b').hasMatch(gradeUpper) &&
                  !RegExp(r'\b(MS|PF|PR|AU|XF|EF|VF|VG|AG|FR|PO)\s*\d')
                      .hasMatch(gradeUpper));
        }
        if (gl == 'circulated') {
          return RegExp(r'\b(AU|XF|EF|VF|F|VG|G|AG|FR|PO)\s*\d')
              .hasMatch(gradeUpper);
        }
        return gradeUpper.contains(g.toUpperCase());
      });
      if (!matched) return false;
    }

    // 7. Country
    if (filter.countries.isNotEmpty) {
      final wanted =
          filter.countries.map((c) => c.toLowerCase().trim()).toSet();
      if (!wanted.contains(row.countryDisplay.toLowerCase().trim())) {
        return false;
      }
    }

    // 8. Category
    if (filter.categories.isNotEmpty) {
      final wanted =
          filter.categories.map((c) => c.toLowerCase().trim()).toSet();
      if (!wanted.contains(item.category.toLowerCase())) return false;
    }

    // 9. Storage Location
    if (filter.storageLocations.isNotEmpty) {
      final wanted =
          filter.storageLocations.map((l) => l.toLowerCase().trim()).toSet();
      if (!wanted.contains(row.storageLocationDisplay.toLowerCase().trim())) {
        return false;
      }
    }

    return true;
  }

  static String _metalBucket(EvaluatedReportRow row) {
    if (row.preciousMetal == 'silver') return 'silver';
    if (row.preciousMetal == 'gold') return 'gold';
    if (row.preciousMetal == 'platinum') return 'platinum';
    final mc = row.metalContentDisplay.toLowerCase();
    if (mc.contains('copper') ||
        mc.contains('nickel') ||
        mc.contains('clad') ||
        mc.contains('zinc') ||
        mc.contains('brass') ||
        mc.contains('bronze') ||
        mc.contains('steel')) {
      return 'base';
    }
    return 'other';
  }

  static void _sortRows(List<EvaluatedReportRow> rows, ReportSortBy sortBy) {
    rows.sort((a, b) {
      int cmp;
      switch (sortBy) {
        case ReportSortBy.nameAsc:
          cmp = a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
          break;
        case ReportSortBy.yearAsc:
          cmp = (a.yearNumeric ?? 99999).compareTo(b.yearNumeric ?? 99999);
          break;
        case ReportSortBy.yearDesc:
          cmp = (b.yearNumeric ?? -1).compareTo(a.yearNumeric ?? -1);
          break;
        case ReportSortBy.denominationAsc:
          cmp = a.denominationDisplay
              .toLowerCase()
              .compareTo(b.denominationDisplay.toLowerCase());
          break;
        case ReportSortBy.seriesAsc:
          cmp = a.seriesDisplay
              .toLowerCase()
              .compareTo(b.seriesDisplay.toLowerCase());
          break;
        case ReportSortBy.storageLocationAsc:
          cmp = a.storageLocationDisplay
              .toLowerCase()
              .compareTo(b.storageLocationDisplay.toLowerCase());
          break;
        case ReportSortBy.estimatedValueDesc:
          cmp = b.estimatedUsd.compareTo(a.estimatedUsd);
          break;
        case ReportSortBy.estimatedValueAsc:
          cmp = a.estimatedUsd.compareTo(b.estimatedUsd);
          break;
        case ReportSortBy.meltValueDesc:
          cmp = (b.meltUsd ?? 0.0).compareTo(a.meltUsd ?? 0.0);
          break;
        case ReportSortBy.meltValueAsc:
          cmp = (a.meltUsd ?? 0.0).compareTo(b.meltUsd ?? 0.0);
          break;
        case ReportSortBy.purchaseCostDesc:
          cmp = b.costUsd.compareTo(a.costUsd);
          break;
        case ReportSortBy.purchaseCostAsc:
          cmp = a.costUsd.compareTo(b.costUsd);
          break;
      }
      if (cmp != 0) return cmp;
      return a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
    });
  }

  static List<EvaluatedReportGroup> _groupRows(
    List<EvaluatedReportRow> rows,
    ReportGroupBy groupBy,
  ) {
    if (groupBy == ReportGroupBy.none) {
      return [
        EvaluatedReportGroup(
          label: '',
          rows: rows,
          subtotals: _computeTotals(rows),
        ),
      ];
    }

    final Map<String, List<EvaluatedReportRow>> buckets = {};
    for (final row in rows) {
      final key = _groupKey(row, groupBy);
      buckets.putIfAbsent(key, () => []).add(row);
    }

    final sortedKeys = buckets.keys.toList()..sort();
    return sortedKeys
        .map(
          (k) => EvaluatedReportGroup(
            label: k,
            rows: buckets[k]!,
            subtotals: _computeTotals(buckets[k]!),
          ),
        )
        .toList();
  }

  static String _groupKey(EvaluatedReportRow row, ReportGroupBy groupBy) {
    switch (groupBy) {
      case ReportGroupBy.none:
        return '';
      case ReportGroupBy.series:
        return row.seriesDisplay;
      case ReportGroupBy.storageLocation:
        return row.storageLocationDisplay;
      case ReportGroupBy.metal:
        switch (_metalBucket(row)) {
          case 'silver':
            return 'Silver';
          case 'gold':
            return 'Gold';
          case 'platinum':
            return 'Platinum';
          case 'base':
            return 'Copper / Nickel / Clad';
          default:
            return 'Other';
        }
      case ReportGroupBy.denomination:
        return row.denominationDisplay;
      case ReportGroupBy.country:
        return row.countryDisplay;
      case ReportGroupBy.ownership:
        return row.ownershipDisplay;
    }
  }

  static ReportTotals _computeTotals(List<EvaluatedReportRow> rows) {
    int totalQty = 0;
    double silverOz = 0.0;
    double goldOz = 0.0;
    double platinumOz = 0.0;
    double meltUsd = 0.0;
    double estUsd = 0.0;
    double costUsd = 0.0;

    for (final row in rows) {
      totalQty += row.quantity;
      if (row.pureMetalOz != null && row.pureMetalOz! > 0) {
        if (row.preciousMetal == 'silver') {
          silverOz += row.pureMetalOz!;
        } else if (row.preciousMetal == 'gold') {
          goldOz += row.pureMetalOz!;
        } else if (row.preciousMetal == 'platinum') {
          platinumOz += row.pureMetalOz!;
        }
      }
      if (row.meltUsd != null && row.meltUsd! > 0) {
        meltUsd += row.meltUsd!;
      }
      estUsd += row.estimatedUsd;
      costUsd += row.costUsd;
    }

    return ReportTotals(
      totalQuantity: totalQty,
      uniqueItemCount: rows.length,
      totalSilverOz: silverOz,
      totalGoldOz: goldOz,
      totalPlatinumOz: platinumOz,
      totalMeltUsd: meltUsd,
      totalEstimatedUsd: estUsd,
      totalCostUsd: costUsd,
    );
  }

  static String _formatWeight(double? pureOz, String? preciousMetal) {
    if (pureOz == null || pureOz <= 0 || preciousMetal == null) return '—';
    final sym = switch (preciousMetal) {
      'silver' => 'Ag',
      'gold' => 'Au',
      'platinum' => 'Pt',
      _ => '',
    };
    return sym.isEmpty ? '${formatOz(pureOz)} oz' : '${formatOz(pureOz)} oz $sym';
  }

  static String _formatGrade(CoinModel coin, Map<String, dynamic> data) {
    final cond = _cleanText(coin.condition);
    final svc = _cleanText(coin.gradingService);
    final base = cond.isEmpty ? 'Ungraded' : cond;
    final parts = <String>[];
    if (svc.isNotEmpty && !base.toUpperCase().contains(svc.toUpperCase())) {
      parts.add(svc);
    }
    parts.add(base);
    if (coin.hasCac) {
      parts.add('CAC');
    }
    return parts.join(' ');
  }

  static String _buildDisplayName({
    required ReportSourceItem item,
    required CoinModel coin,
    required String year,
    required String denomination,
  }) {
    final data = item.rawData;
    final series = _cleanText(coin.programSeries);
    final theme = _cleanText(coin.themeSubject);
    final title = _cleanText(data['title'] ?? data['name'] ?? data['currency_type']);

    final parts = <String>[];
    if (year.isNotEmpty) parts.add(year);
    if (series.isNotEmpty) {
      parts.add(series);
    } else if (theme.isNotEmpty) {
      parts.add(theme);
    } else if (title.isNotEmpty) {
      parts.add(title);
    }
    if (denomination.isNotEmpty &&
        !parts.join(' ').toLowerCase().contains(denomination.toLowerCase())) {
      parts.add(denomination);
    }
    if (parts.isEmpty) {
      return _categoryLabel(item.category);
    }
    return parts.join(' ');
  }

  static String _normalizeCountry(Map<String, dynamic> data) {
    if (ValuationResolver.isUsOrigin(data)) return 'USA';
    final c = _cleanText(data['Country'] ?? data['country']);
    return c.isEmpty ? 'World' : c;
  }

  static String _categoryLabel(String cat) {
    switch (cat.toLowerCase()) {
      case 'currency':
        return 'Banknotes / Currency';
      case 'set':
        return 'Sets';
      case 'world':
        return 'Medals / World Items';
      case 'coin':
      default:
        return 'Coins';
    }
  }

  static String _cleanText(dynamic val) {
    if (val == null) return '';
    final raw = TextSanitizer.fixMojibake(val.toString()).trim();
    final lower = raw.toLowerCase();
    if (lower.isEmpty ||
        lower == 'null' ||
        lower == 'none' ||
        lower == 'nan' ||
        lower == 'undefined') {
      return '';
    }
    return raw;
  }

  static String _cleanYear(String raw) {
    final cleaned = _cleanText(raw).replaceAll(RegExp(r'\.0$'), '');
    return cleaned;
  }

  static int? _extractYearInt(String yearStr) {
    final m = RegExp(r'\b(1\d{3}|20\d{2})\b').firstMatch(yearStr);
    if (m != null) return int.tryParse(m.group(1)!);
    return int.tryParse(yearStr);
  }

  static int _parseQty(dynamic val) {
    if (val == null) return 1;
    if (val is num) {
      final i = val.toInt();
      return i > 0 ? i : 1;
    }
    final i = int.tryParse(val.toString().trim()) ??
        double.tryParse(val.toString().trim())?.toInt() ??
        1;
    return i > 0 ? i : 1;
  }

  static double _parseCost(dynamic val) {
    if (val == null) return 0.0;
    if (val is num) return val.toDouble();
    final raw = val.toString().replaceAll(r'$', '').replaceAll(',', '').trim();
    return double.tryParse(raw) ?? 0.0;
  }
}
