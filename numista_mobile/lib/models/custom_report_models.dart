import 'package:cloud_firestore/cloud_firestore.dart';

/// All 12 user-selectable columns (Plan A v1.1 §2.2).
/// Greysheet wholesale `greysheetBid` and `greysheetAsk` are NEVER included.
enum ReportColumn {
  name('name', 'Name'),
  year('year', 'Year'),
  mint('mint', 'Mint'),
  grade('grade', 'Grade'),
  quantity('quantity', 'Quantity'),
  weight('weight', 'Weight'),
  metalContent('metal_content', 'Metal Content'),
  meltValue('melt_value', 'Melt Value'),
  userCost('user_cost', 'User Cost'),
  estimatedValue('estimated_value', 'Estimated Value'),
  notes('notes', 'Notes'),
  storageLocation('storage_location', 'Storage Location');

  final String key;
  final String label;
  const ReportColumn(this.key, this.label);

  static ReportColumn? fromKey(String raw) {
    for (final col in values) {
      if (col.key == raw) return col;
    }
    return null;
  }
}

/// Sort options (Plan A v1.1 §2.3).
enum ReportSortBy {
  nameAsc('name_asc', 'Name (A–Z)'),
  yearAsc('year_asc', 'Year (Oldest First)'),
  yearDesc('year_desc', 'Year (Newest First)'),
  denominationAsc('denomination_asc', 'Denomination'),
  seriesAsc('series_asc', 'Series / Program'),
  storageLocationAsc('storage_location_asc', 'Storage Location'),
  estimatedValueDesc('estimated_value_desc', 'Estimated Value (High to Low)'),
  estimatedValueAsc('estimated_value_asc', 'Estimated Value (Low to High)'),
  meltValueDesc('melt_value_desc', 'Melt Value (High to Low)'),
  meltValueAsc('melt_value_asc', 'Melt Value (Low to High)'),
  purchaseCostDesc('purchase_cost_desc', 'Purchase Cost (High to Low)'),
  purchaseCostAsc('purchase_cost_asc', 'Purchase Cost (Low to High)');

  final String key;
  final String label;
  const ReportSortBy(this.key, this.label);

  static ReportSortBy fromKey(String? raw) {
    for (final s in values) {
      if (s.key == raw) return s;
    }
    return ReportSortBy.yearAsc;
  }
}

/// Group-by options (Plan A v1.1 §2.3).
enum ReportGroupBy {
  none('none', 'None (Flat List)'),
  series('series', 'Series / Program'),
  storageLocation('storage_location', 'Storage Location'),
  metal('metal', 'Metal / Composition'),
  denomination('denomination', 'Denomination'),
  country('country', 'Country'),
  ownership('ownership', 'Owned vs. Wishlist');

  final String key;
  final String label;
  const ReportGroupBy(this.key, this.label);

  static ReportGroupBy fromKey(String? raw) {
    for (final g in values) {
      if (g.key == raw) return g;
    }
    return ReportGroupBy.none;
  }
}

/// Plain-English filter set (Plan A v1.1 §2.1).
/// AND across categories, OR within multi-select lists.
class ReportFilter {
  static const String noLocationToken = 'No location listed';

  final List<String> metals; // silver, gold, platinum, base, other
  final List<String> denominations;
  final List<String> series;
  final int? yearMin;
  final int? yearMax;
  final List<String> mints; // P, D, S, W, CC, O, No Mint Mark
  final List<String> grades; // Certified MS, Certified PF, Circulated, Raw / Ungraded
  final List<String> countries;
  final List<String> categories; // coin, currency, set, world
  final List<String> storageLocations;
  final String ownership; // owned, wishlist, both

  const ReportFilter({
    this.metals = const [],
    this.denominations = const [],
    this.series = const [],
    this.yearMin,
    this.yearMax,
    this.mints = const [],
    this.grades = const [],
    this.countries = const [],
    this.categories = const [],
    this.storageLocations = const [],
    this.ownership = 'owned',
  });

  ReportFilter copyWith({
    List<String>? metals,
    List<String>? denominations,
    List<String>? series,
    int? yearMin,
    bool clearYearMin = false,
    int? yearMax,
    bool clearYearMax = false,
    List<String>? mints,
    List<String>? grades,
    List<String>? countries,
    List<String>? categories,
    List<String>? storageLocations,
    String? ownership,
  }) {
    return ReportFilter(
      metals: metals ?? this.metals,
      denominations: denominations ?? this.denominations,
      series: series ?? this.series,
      yearMin: clearYearMin ? null : (yearMin ?? this.yearMin),
      yearMax: clearYearMax ? null : (yearMax ?? this.yearMax),
      mints: mints ?? this.mints,
      grades: grades ?? this.grades,
      countries: countries ?? this.countries,
      categories: categories ?? this.categories,
      storageLocations: storageLocations ?? this.storageLocations,
      ownership: ownership ?? this.ownership,
    );
  }

  Map<String, dynamic> toMap() => {
        'metals': metals,
        'denominations': denominations,
        'series': series,
        'year_min': yearMin,
        'year_max': yearMax,
        'mints': mints,
        'grades': grades,
        'countries': countries,
        'categories': categories,
        'storage_locations': storageLocations,
        'ownership': ownership,
      };

  factory ReportFilter.fromMap(Map<String, dynamic>? raw) {
    if (raw == null) return const ReportFilter();
    List<String> strList(dynamic v) =>
        (v is List) ? v.map((e) => e.toString()).toList() : const [];
    return ReportFilter(
      metals: strList(raw['metals']),
      denominations: strList(raw['denominations']),
      series: strList(raw['series']),
      yearMin: raw['year_min'] is int
          ? raw['year_min'] as int
          : int.tryParse(raw['year_min']?.toString() ?? ''),
      yearMax: raw['year_max'] is int
          ? raw['year_max'] as int
          : int.tryParse(raw['year_max']?.toString() ?? ''),
      mints: strList(raw['mints']),
      grades: strList(raw['grades']),
      countries: strList(raw['countries']),
      categories: strList(raw['categories']),
      storageLocations: strList(raw['storage_locations']),
      ownership: (raw['ownership']?.toString() ?? 'owned').toLowerCase(),
    );
  }
}

/// Saved or built-in Custom Report definition (Plan A v1.1 §5.1).
class CustomReportDefinition {
  final String id;
  final String name;
  final int schemaVersion;
  final ReportFilter filters;
  final List<ReportColumn> columns;
  final ReportSortBy sortBy;
  final ReportGroupBy groupBy;
  final bool includeTotals;
  final bool isStarter;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final DateTime? lastRunAt;

  const CustomReportDefinition({
    required this.id,
    required this.name,
    this.schemaVersion = 1,
    this.filters = const ReportFilter(),
    required this.columns,
    this.sortBy = ReportSortBy.yearAsc,
    this.groupBy = ReportGroupBy.none,
    this.includeTotals = true,
    this.isStarter = false,
    this.createdAt,
    this.updatedAt,
    this.lastRunAt,
  });

  CustomReportDefinition copyWith({
    String? id,
    String? name,
    ReportFilter? filters,
    List<ReportColumn>? columns,
    ReportSortBy? sortBy,
    ReportGroupBy? groupBy,
    bool? includeTotals,
    bool? isStarter,
    DateTime? createdAt,
    DateTime? updatedAt,
    DateTime? lastRunAt,
  }) {
    return CustomReportDefinition(
      id: id ?? this.id,
      name: name ?? this.name,
      schemaVersion: schemaVersion,
      filters: filters ?? this.filters,
      columns: columns ?? this.columns,
      sortBy: sortBy ?? this.sortBy,
      groupBy: groupBy ?? this.groupBy,
      includeTotals: includeTotals ?? this.includeTotals,
      isStarter: isStarter ?? this.isStarter,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      lastRunAt: lastRunAt ?? this.lastRunAt,
    );
  }

  /// Firestore payload matching Plan A v1.1 §5.1 schema and rules.
  Map<String, dynamic> toFirestore({bool isNew = false}) {
    return {
      'id': id,
      'name': name.trim(),
      'schema_version': schemaVersion,
      'filters': filters.toMap(),
      'columns': columns.map((c) => c.key).toList(),
      'sort_by': sortBy.key,
      'group_by': groupBy.key,
      'include_totals': includeTotals,
      if (isNew) 'created_at': FieldValue.serverTimestamp(),
      'updated_at': FieldValue.serverTimestamp(),
      if (lastRunAt != null) 'last_run_at': Timestamp.fromDate(lastRunAt!),
    };
  }

  static DateTime? _parseTs(dynamic val) {
    if (val is Timestamp) return val.toDate();
    if (val is DateTime) return val;
    if (val is String) return DateTime.tryParse(val);
    return null;
  }

  factory CustomReportDefinition.fromMap(Map<String, dynamic> data, String id) {
    final rawCols = (data['columns'] as List?) ?? const [];
    final cols = rawCols
        .map((c) => ReportColumn.fromKey(c.toString()))
        .whereType<ReportColumn>()
        .toList();

    return CustomReportDefinition(
      id: id,
      name: (data['name'] ?? 'Untitled Report').toString().trim(),
      schemaVersion: (data['schema_version'] as num?)?.toInt() ?? 1,
      filters: ReportFilter.fromMap(data['filters'] as Map<String, dynamic>?),
      columns: cols.isNotEmpty
          ? cols
          : const [
              ReportColumn.name,
              ReportColumn.year,
              ReportColumn.mint,
              ReportColumn.grade,
              ReportColumn.quantity,
              ReportColumn.estimatedValue,
            ],
      sortBy: ReportSortBy.fromKey(data['sort_by']?.toString()),
      groupBy: ReportGroupBy.fromKey(data['group_by']?.toString()),
      includeTotals: data['include_totals'] != false,
      isStarter: false,
      createdAt: _parseTs(data['created_at']),
      updatedAt: _parseTs(data['updated_at']),
      lastRunAt: _parseTs(data['last_run_at']),
    );
  }

  /// 4 Built-In Ready-Made Starters (Plan A v1.1 §2.4).
  static const List<CustomReportDefinition> builtInStarters = [
    CustomReportDefinition(
      id: 'starter_silver_coins',
      name: 'All Silver Coins with Weights & Prices',
      isStarter: true,
      filters: ReportFilter(metals: ['silver'], ownership: 'owned'),
      columns: [
        ReportColumn.name,
        ReportColumn.year,
        ReportColumn.mint,
        ReportColumn.grade,
        ReportColumn.quantity,
        ReportColumn.weight,
        ReportColumn.metalContent,
        ReportColumn.meltValue,
        ReportColumn.estimatedValue,
      ],
      sortBy: ReportSortBy.yearAsc,
      groupBy: ReportGroupBy.series,
      includeTotals: true,
    ),
    CustomReportDefinition(
      id: 'starter_full_insurance',
      name: 'Full Insurance List',
      isStarter: true,
      filters: ReportFilter(ownership: 'owned'),
      columns: [
        ReportColumn.name,
        ReportColumn.year,
        ReportColumn.mint,
        ReportColumn.grade,
        ReportColumn.quantity,
        ReportColumn.userCost,
        ReportColumn.estimatedValue,
        ReportColumn.storageLocation,
        ReportColumn.notes,
      ],
      sortBy: ReportSortBy.estimatedValueDesc,
      groupBy: ReportGroupBy.storageLocation,
      includeTotals: true,
    ),
    CustomReportDefinition(
      id: 'starter_by_storage',
      name: 'Coins by Storage Location',
      isStarter: true,
      filters: ReportFilter(ownership: 'owned'),
      columns: [
        ReportColumn.name,
        ReportColumn.year,
        ReportColumn.mint,
        ReportColumn.grade,
        ReportColumn.quantity,
        ReportColumn.estimatedValue,
        ReportColumn.notes,
      ],
      sortBy: ReportSortBy.nameAsc,
      groupBy: ReportGroupBy.storageLocation,
      includeTotals: true,
    ),
    CustomReportDefinition(
      id: 'starter_gold_holdings',
      name: 'Gold Holdings',
      isStarter: true,
      filters: ReportFilter(metals: ['gold'], ownership: 'owned'),
      columns: [
        ReportColumn.name,
        ReportColumn.year,
        ReportColumn.mint,
        ReportColumn.grade,
        ReportColumn.quantity,
        ReportColumn.weight,
        ReportColumn.metalContent,
        ReportColumn.meltValue,
        ReportColumn.estimatedValue,
        ReportColumn.storageLocation,
      ],
      sortBy: ReportSortBy.yearAsc,
      groupBy: ReportGroupBy.denomination,
      includeTotals: true,
    ),
  ];
}

/// Unified source item across Coins, Banknotes/Currency, Sets, World Items, and Wishlist.
class ReportSourceItem {
  final String docId;
  final String category; // 'coin', 'currency', 'set', 'world'
  final bool isWishlist;
  final Map<String, dynamic> rawData;

  const ReportSourceItem({
    required this.docId,
    required this.category,
    required this.isWishlist,
    required this.rawData,
  });
}

/// Spot prices bundle with timestamp metadata (or Demo label).
class SpotPricesMeta {
  final Map<String, double> prices;
  final DateTime? asOfUtc;
  final bool isDemoSample;

  const SpotPricesMeta({
    required this.prices,
    this.asOfUtc,
    this.isDemoSample = false,
  });

  static const SpotPricesMeta demoDefault = SpotPricesMeta(
    prices: {
      'Gold': 3100.0,
      'Silver': 35.0,
      'Platinum': 1000.0,
      'Palladium': 1000.0,
    },
    asOfUtc: null,
    isDemoSample: true,
  );
}

/// Evaluated row with formatted display strings (guaranteed P10 clean).
class EvaluatedReportRow {
  final String docId;
  final String displayName;
  final String year;
  final int? yearNumeric;
  final String mint;
  final String grade;
  final int quantity;
  final double? pureMetalOz;
  final String? preciousMetal; // 'silver', 'gold', 'platinum', null
  final String weightDisplay;
  final String metalContentDisplay;
  final double? meltUsd;
  final String meltDisplay;
  final double costUsd;
  final String costDisplay;
  final double estimatedUsd;
  final String estimatedDisplay;
  final String valueSourceLabel;
  final bool isFreshCpg;
  final bool isStaleCpg;
  final DateTime? priceLastUpdated;
  final String notesDisplay;
  final String storageLocationDisplay;
  final String seriesDisplay;
  final String denominationDisplay;
  final String countryDisplay;
  final String categoryDisplay;
  final String ownershipDisplay;

  const EvaluatedReportRow({
    required this.docId,
    required this.displayName,
    required this.year,
    required this.yearNumeric,
    required this.mint,
    required this.grade,
    required this.quantity,
    required this.pureMetalOz,
    required this.preciousMetal,
    required this.weightDisplay,
    required this.metalContentDisplay,
    required this.meltUsd,
    required this.meltDisplay,
    required this.costUsd,
    required this.costDisplay,
    required this.estimatedUsd,
    required this.estimatedDisplay,
    required this.valueSourceLabel,
    required this.isFreshCpg,
    required this.isStaleCpg,
    required this.priceLastUpdated,
    required this.notesDisplay,
    required this.storageLocationDisplay,
    required this.seriesDisplay,
    required this.denominationDisplay,
    required this.countryDisplay,
    required this.categoryDisplay,
    required this.ownershipDisplay,
  });

  String cellValue(ReportColumn col, String Function(int) formatInt) {
    switch (col) {
      case ReportColumn.name:
        return displayName;
      case ReportColumn.year:
        return year.isEmpty ? '—' : year;
      case ReportColumn.mint:
        return mint.isEmpty ? '—' : mint;
      case ReportColumn.grade:
        return grade.isEmpty ? 'Ungraded' : grade;
      case ReportColumn.quantity:
        return formatInt(quantity);
      case ReportColumn.weight:
        return weightDisplay;
      case ReportColumn.metalContent:
        return metalContentDisplay;
      case ReportColumn.meltValue:
        return meltDisplay;
      case ReportColumn.userCost:
        return costDisplay;
      case ReportColumn.estimatedValue:
        return estimatedDisplay;
      case ReportColumn.notes:
        return notesDisplay;
      case ReportColumn.storageLocation:
        return storageLocationDisplay;
    }
  }
}

class ReportTotals {
  final int totalQuantity;
  final int uniqueItemCount;
  final double totalSilverOz;
  final double totalGoldOz;
  final double totalPlatinumOz;
  final double totalMeltUsd;
  final double totalEstimatedUsd;
  final double totalCostUsd;

  const ReportTotals({
    required this.totalQuantity,
    required this.uniqueItemCount,
    required this.totalSilverOz,
    required this.totalGoldOz,
    required this.totalPlatinumOz,
    required this.totalMeltUsd,
    required this.totalEstimatedUsd,
    required this.totalCostUsd,
  });
}

class EvaluatedReportGroup {
  final String label;
  final List<EvaluatedReportRow> rows;
  final ReportTotals subtotals;

  const EvaluatedReportGroup({
    required this.label,
    required this.rows,
    required this.subtotals,
  });
}

class EvaluatedReportResult {
  final CustomReportDefinition definition;
  final List<EvaluatedReportRow> rows;
  final List<EvaluatedReportGroup> groups;
  final ReportTotals grandTotals;
  final SpotPricesMeta spotMeta;
  final DateTime generatedAt;
  final List<String> staleCpgCoinIds;
  final bool hasFreshCpgPrices;
  final DateTime? latestCpgUpdatedAt;

  const EvaluatedReportResult({
    required this.definition,
    required this.rows,
    required this.groups,
    required this.grandTotals,
    required this.spotMeta,
    required this.generatedAt,
    required this.staleCpgCoinIds,
    required this.hasFreshCpgPrices,
    required this.latestCpgUpdatedAt,
  });

  int get staleCpgCount => staleCpgCoinIds.length;
}
