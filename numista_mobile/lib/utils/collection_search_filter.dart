import '../constants/denomination_canon.dart';
import '../models/coin_model.dart';
import '../models/collection_row.dart';
import 'cert_normalizer.dart';
import 'collection_search_index.dart';
import 'mint_helpers.dart';
import 'related_coins_finder.dart';

enum ParsedTokenKind {
  standard,
  varietyCode,
}

class ParsedQueryToken {
  final ParsedTokenKind kind;
  final String value;
  final bool forceStrictMint;
  final String compact;
  final bool isNumericOnly;
  final bool isShortNumeric;
  final String strippedDigits;
  final PreparedCertQuery preparedCert;
  final String? pureDenomTarget;
  final List<String>? seriesAliases;
  final RegExp? singleCharRe;

  const ParsedQueryToken({
    required this.kind,
    required this.value,
    this.forceStrictMint = false,
    this.compact = '',
    this.isNumericOnly = false,
    this.isShortNumeric = false,
    this.strippedDigits = '',
    this.preparedCert = PreparedCertQuery.empty,
    this.pureDenomTarget,
    this.seriesAliases,
    this.singleCharRe,
  });
}

class ParsedSearchQuery {
  final String rawTrimmedLower;
  final String? purePhraseDenomLower;
  final List<ParsedQueryToken> tokens;
  final bool isMultiToken;

  const ParsedSearchQuery({
    required this.rawTrimmedLower,
    required this.purePhraseDenomLower,
    required this.tokens,
    required this.isMultiToken,
  });

  bool get isEmpty => rawTrimmedLower.isEmpty;
}

/// Stateless search, normalization & filter helper for My Collection
/// (Coins tab + HeaderStatsBar + CollectionSearchIndex).
///
/// Serves as the single source of truth for `_filteredRows()`, `_filtered()`,
/// snapshot indexing, tiered cert ranking, and read-time NGC submission prefix.
class CollectionSearchFilter {
  static const String kNoMintMarkKey = 'NMM';

  static const Set<String> _usMintCodes = {
    'p',
    'd',
    's',
    'o',
    'w',
    'c',
    'cc',
  };

  static const List<String> _mintDisplayOrder = [
    kNoMintMarkKey,
    'P',
    'D',
    'S',
    'O',
    'CC',
    'W',
    'C',
  ];

  static const List<String> _denomDisplayOrder = [
    DenominationCanon.cent,
    DenominationCanon.fiveCents,
    DenominationCanon.dime,
    DenominationCanon.quarterDollar,
    DenominationCanon.halfDollar,
    DenominationCanon.dollar,
    'Two Dollars',
    'Quarter Eagle',
    'Three Dollars',
    'Half Eagle',
    'Eagle',
    'Double Eagle',
    'Set',
  ];

  /// Pure denomination-only phrases/aliases (explicitly EXCLUDES series-named
  /// phrases such as "morgan dollar", "peace dollar", "lincoln cent",
  /// "buffalo nickel", "mercury dime", "walking liberty half", "wheatie").
  static const Map<String, String> pureDenominationPhrases = {
    // Cent
    'penny': DenominationCanon.cent,
    'pennies': DenominationCanon.cent,
    'one cent': DenominationCanon.cent,
    '1 cent': DenominationCanon.cent,
    '1c': DenominationCanon.cent,
    '1¢': DenominationCanon.cent,
    '1₵': DenominationCanon.cent,
    r'$0.01': DenominationCanon.cent,
    '0.01': DenominationCanon.cent,
    '.01': DenominationCanon.cent,
    '.01¢': DenominationCanon.cent,
    '.01₵': DenominationCanon.cent,
    'cent': DenominationCanon.cent,
    // Five Cents
    'nickel': DenominationCanon.fiveCents,
    'nickels': DenominationCanon.fiveCents,
    'nickles': DenominationCanon.fiveCents,
    '5 cents': DenominationCanon.fiveCents,
    '5c': DenominationCanon.fiveCents,
    '5¢': DenominationCanon.fiveCents,
    '5₵': DenominationCanon.fiveCents,
    r'$0.05': DenominationCanon.fiveCents,
    '0.05': DenominationCanon.fiveCents,
    '.05': DenominationCanon.fiveCents,
    '.05¢': DenominationCanon.fiveCents,
    '.05₵': DenominationCanon.fiveCents,
    'five cent': DenominationCanon.fiveCents,
    'five cents': DenominationCanon.fiveCents,
    // Dime
    'dime': DenominationCanon.dime,
    'one dime': DenominationCanon.dime,
    'ten cents': DenominationCanon.dime,
    '10 cents': DenominationCanon.dime,
    '10c': DenominationCanon.dime,
    '10¢': DenominationCanon.dime,
    '10₵': DenominationCanon.dime,
    r'$0.10': DenominationCanon.dime,
    '0.10': DenominationCanon.dime,
    '.10': DenominationCanon.dime,
    '.10¢': DenominationCanon.dime,
    '.10₵': DenominationCanon.dime,
    // Quarter Dollar
    'quarter': DenominationCanon.quarterDollar,
    'quarters': DenominationCanon.quarterDollar,
    'quarter dollar': DenominationCanon.quarterDollar,
    'two bits': DenominationCanon.quarterDollar,
    '25 cents': DenominationCanon.quarterDollar,
    '25c': DenominationCanon.quarterDollar,
    '25¢': DenominationCanon.quarterDollar,
    '25₵': DenominationCanon.quarterDollar,
    '.25¢': DenominationCanon.quarterDollar,
    '.25₵': DenominationCanon.quarterDollar,
    '0.25¢': DenominationCanon.quarterDollar,
    '0.25₵': DenominationCanon.quarterDollar,
    r'$0.25': DenominationCanon.quarterDollar,
    '0.25': DenominationCanon.quarterDollar,
    '.25': DenominationCanon.quarterDollar,
    // Half Dollar
    'half': DenominationCanon.halfDollar,
    'halves': DenominationCanon.halfDollar,
    'half dollar': DenominationCanon.halfDollar,
    'fifty cent piece': DenominationCanon.halfDollar,
    '50 cent piece': DenominationCanon.halfDollar,
    '50 cents': DenominationCanon.halfDollar,
    '50c': DenominationCanon.halfDollar,
    '50¢': DenominationCanon.halfDollar,
    '50₵': DenominationCanon.halfDollar,
    '.50¢': DenominationCanon.halfDollar,
    '.50₵': DenominationCanon.halfDollar,
    r'$0.50': DenominationCanon.halfDollar,
    '0.50': DenominationCanon.halfDollar,
    '.50': DenominationCanon.halfDollar,
    // Dollar
    'dollar': DenominationCanon.dollar,
    'dollar coin': DenominationCanon.dollar,
    'one dollar': DenominationCanon.dollar,
    '1 dollar': DenominationCanon.dollar,
    r'$1': DenominationCanon.dollar,
    r'$1 coin': DenominationCanon.dollar,
    r'$1.00': DenominationCanon.dollar,
    '1.00': DenominationCanon.dollar,
    'buck': DenominationCanon.dollar,
    'silver dollar': DenominationCanon.dollar,
  };

  /// Collector shorthand aliases that expand to series keywords (never generic
  /// denominations) so shorthand stays accurate without cross-series leakage.
  static const Map<String, List<String>> _seriesTokenAliases = {
    'ike': ['eisenhower', 'ike'],
    'jfk': ['kennedy', 'jfk'],
    'merc': ['mercury', 'winged liberty'],
    'sba': ['susan b', 'anthony'],
  };

  static const List<String> retailerItemKeys = [
    'Retailer Item No.',
    'Retailer Item Number',
    'retailer_item_no',
    'retailer_item_num',
    'retailerItemNo',
    'item_number',
    'Item No',
    'Item #',
    'sku',
    'SKU',
    'mint_product_id',
    'mintProductId',
    'Mint Product ID',
    'Retailer Invoice #',
    'retailer_invoice_num',
    'retailer_invoice_no',
    'invoice_number',
    'retailerInvoiceNo',
    'Retailer/Website',
    'retailer_website',
    'retailer',
    'Retailer/Dealer',
  ];

  static const List<String> certKeys = [
    ...CertNormalizer.slabCertKeys,
    ...CertNormalizer.pcgsCatalogKeys,
  ];

  static const List<String> serviceKeys = CertNormalizer.serviceKeys;

  /// Searchable text keys across My Collection (includes Description, Original
  /// Description from source, CoinName, Title, name, Strike Type, Die Variety,
  /// and Series Name added in INVENTORY-SEARCH-UPGRADE).
  static const List<String> generalTextKeys = [
    'Year',
    'year',
    'Denomination',
    'denomination',
    'Mint Mark',
    'mint_mark',
    'mint',
    'Mint',
    'Country',
    'country',
    'Program/Series',
    'program_series',
    'programSeries',
    'ProgramSeries',
    'Series Name',
    'Theme/Subject',
    'theme_subject',
    'themeSubject',
    'Variety',
    'variety',
    'Die Variety',
    'die_variety',
    'Strike Type',
    'strike_type',
    'strikeType',
    'Description',
    'description',
    'Original Description from source',
    'originalDescription',
    'original_description',
    'CoinName',
    'coinName',
    'coin_name',
    'Title',
    'title',
    'name',
    'Name',
    'Condition',
    'condition',
    'Metal Content',
    'metalContent',
    'Melt Value',
    'meltValue',
    'AI Estimated Value',
    'ai_estimated_value',
    'Storage Location',
    'storage_location',
    'storageLocation',
    'Personal Reference #',
    'personalRef',
    'Personal Notes I',
    'Personal Notes',
    'personalNotes',
    'personal_notes',
    'Notes',
    'notes',
  ];

  static final RegExp _combinedYearMintSplitRe = RegExp(
    r'^(\d{4}(?:-\d{4})?)\s*[-/]?\s*(cc|[a-wy-z])$',
    caseSensitive: false,
  );

  static final RegExp _queryYearMintExpandRe = RegExp(
    r'^(\d{4}(?:-\d{4})?)[-/]?(cc|p|d|s|o|w|c)$',
    caseSensitive: false,
  );

  /// Bidirectional variety / list code pattern with strict word boundaries
  /// so "VAM-21" (`vam21`) NEVER matches "VAM-210" (`vam210`).
  static final RegExp varietyCodeRe = RegExp(
    r'\b(vam|fs|ddr|ddo|rpm|omm|mpd|rpd|wb|hot|top|hit)[\s\-]*(\d+[a-z0-9]*)\b',
    caseSensitive: false,
  );

  static final RegExp _varietyCodeLowerRe = RegExp(
    r'\b(vam|fs|ddr|ddo|rpm|omm|mpd|rpd|wb|hot|top|hit)[\s\-]*(\d+[a-z0-9]*)\b',
  );

  static final RegExp _quotesStripRe = RegExp('["\'`]+');

  static String compactId(String raw) => CertNormalizer.compactId(raw);

  static String? submissionPrefix(Map<String, dynamic> m) =>
      CertNormalizer.submissionPrefix(m);

  static int? submissionLineNumber(Map<String, dynamic> m) =>
      CertNormalizer.submissionLineNumber(m);

  static String _cleanValue(dynamic raw) => CertNormalizer.cleanValue(raw);

  static String _firstNonEmpty(Map<String, dynamic> m, List<String> keys) {
    for (final k in keys) {
      final v = _cleanValue(m[k]);
      if (v.isNotEmpty) return v;
    }
    return '';
  }

  static String _normalizeYear(String rawYear) {
    var y = rawYear.trim();
    if (y.endsWith('.0')) {
      y = y.substring(0, y.length - 2);
    }
    return y;
  }

  static (String year, String rawMintMark) _extractYearAndRawMint(
    Map<String, dynamic> m,
  ) {
    var year = _normalizeYear(_firstNonEmpty(m, const ['Year', 'year']));
    var rawMm = MintHelpers.readMintMark(m);
    if (rawMm.isEmpty && year.isNotEmpty) {
      final match = _combinedYearMintSplitRe.firstMatch(year);
      if (match != null) {
        year = match.group(1)!;
        rawMm = match.group(2)!.toUpperCase();
      }
    }
    return (year, rawMm);
  }

  static ({String mint, String mintMark, int ruleId}) _resolveMint(
    Map<String, dynamic> m,
  ) {
    final (year, rawMm) = _extractYearAndRawMint(m);
    final rawMint = MintHelpers.readMintFacility(m);
    final series = _firstNonEmpty(
      m,
      const ['Program/Series', 'program_series', 'programSeries'],
    );
    final denom = _firstNonEmpty(m, const ['Denomination', 'denomination']);
    final country = _firstNonEmpty(m, const ['Country', 'country']);
    final variety = _firstNonEmpty(m, const ['Variety', 'variety']);
    final strikeType =
        _firstNonEmpty(m, const ['Strike Type', 'strike_type', 'strikeType']);
    final metal = _firstNonEmpty(m, const ['Metal Content', 'metalContent']);
    final itemNo = _firstNonEmpty(m, retailerItemKeys);

    return MintHelpers.resolveTwoFieldMint(
      rawMintMark: rawMm,
      rawMint: rawMint,
      year: year,
      series: series,
      denomination: denom,
      country: country.isEmpty ? 'United States' : country,
      variety: variety,
      strikeType: strikeType,
      metalContent: metal,
      retailerItemNo: itemNo,
    );
  }

  /// Resolves canonical mint mark filter key for a coin map.
  /// Returns `'NMM'` when the coin has no mint mark (blank mint stays blank in
  /// storage/display per Eric's blank-mint rule).
  static String resolveMintMarkKey(Map<String, dynamic> m) {
    final resolved = _resolveMint(m);
    final mm = resolved.mintMark.trim().toUpperCase();
    return mm.isNotEmpty ? mm : kNoMintMarkKey;
  }

  static String formatMintMarkOptionLabel(String key) {
    switch (key.toUpperCase()) {
      case kNoMintMarkKey:
        return 'No Mint Mark (NMM)';
      case 'P':
        return 'P — Philadelphia';
      case 'D':
        return 'D — Denver / Dahlonega';
      case 'S':
        return 'S — San Francisco';
      case 'O':
        return 'O — New Orleans';
      case 'CC':
        return 'CC — Carson City';
      case 'W':
        return 'W — West Point';
      case 'C':
        return 'C — Charlotte';
      default:
        return key;
    }
  }

  static List<String> sortMintMarkKeys(Set<String> keys) {
    final list = keys.toList();
    list.sort((a, b) {
      final ia = _mintDisplayOrder.indexOf(a);
      final ib = _mintDisplayOrder.indexOf(b);
      if (ia != -1 && ib != -1) return ia.compareTo(ib);
      if (ia != -1) return -1;
      if (ib != -1) return 1;
      return a.compareTo(b);
    });
    return list;
  }

  static List<String> sortDenominationKeys(Set<String> keys) {
    final list = keys.toList();
    list.sort((a, b) {
      final ia = _denomDisplayOrder.indexOf(a);
      final ib = _denomDisplayOrder.indexOf(b);
      if (ia != -1 && ib != -1) return ia.compareTo(ib);
      if (ia != -1) return -1;
      if (ib != -1) return 1;
      return a.toLowerCase().compareTo(b.toLowerCase());
    });
    return list;
  }

  static const Map<String, String> _unambiguousUsMintFacility = {
    'P': 'Philadelphia',
    'S': 'San Francisco',
    'O': 'New Orleans',
    'CC': 'Carson City',
    'W': 'West Point',
  };

  /// Resolves canonical denomination filter key for a coin map.
  static String resolveDenominationKey(
    Map<String, dynamic> m, {
    Map<String, String>? cache,
  }) {
    final raw = _firstNonEmpty(m, const ['Denomination', 'denomination']);
    if (raw.isEmpty) return '';
    final country = _firstNonEmpty(m, const ['Country', 'country']);
    final itemType = _firstNonEmpty(m, const ['item_type', 'Item Type']);
    final isForeign = m['is_foreign'] is bool ? m['is_foreign'] as bool : null;

    if (cache != null) {
      final cacheKey = '$raw|$country|$itemType|$isForeign';
      final cached = cache[cacheKey];
      if (cached != null) return cached;
      final norm = DenominationCanon.normalize(
        raw,
        country: country,
        itemType: itemType,
        isForeign: isForeign,
      );
      cache[cacheKey] = norm;
      return norm;
    }

    return DenominationCanon.normalize(
      raw,
      country: country,
      itemType: itemType,
      isForeign: isForeign,
    );
  }

  static bool matchesMintMark(
    Map<String, dynamic> m,
    String? selectedMintMark,
  ) {
    if (selectedMintMark == null || selectedMintMark.trim().isEmpty) {
      return true;
    }
    return resolveMintMarkKey(m) == selectedMintMark.trim().toUpperCase();
  }

  static bool matchesDenomination(
    Map<String, dynamic> m,
    String? selectedDenomination,
  ) {
    if (selectedDenomination == null || selectedDenomination.trim().isEmpty) {
      return true;
    }
    return resolveDenominationKey(m).toLowerCase() ==
        selectedDenomination.trim().toLowerCase();
  }

  static List<String> availableMintMarks(
    Iterable<Map<String, dynamic>> visibleItems, {
    String? activeSelection,
  }) {
    final keys = <String>{};
    for (final m in visibleItems) {
      final k = resolveMintMarkKey(m);
      if (k.isNotEmpty) keys.add(k);
    }
    if (activeSelection != null && activeSelection.trim().isNotEmpty) {
      keys.add(activeSelection.trim().toUpperCase());
    }
    return sortMintMarkKeys(keys);
  }

  static List<String> availableDenominations(
    Iterable<Map<String, dynamic>> visibleItems, {
    String? activeSelection,
  }) {
    final keys = <String>{};
    for (final m in visibleItems) {
      final k = resolveDenominationKey(m);
      if (k.isNotEmpty) keys.add(k);
    }
    if (activeSelection != null && activeSelection.trim().isNotEmpty) {
      keys.add(activeSelection.trim());
    }
    return sortDenominationKeys(keys);
  }

  static Set<String> extractVarietyTokens(String text) {
    final out = <String>{};
    final lower = text.toLowerCase();
    for (final m in _varietyCodeLowerRe.allMatches(lower)) {
      out.add('${m.group(1)!}${m.group(2)!}');
    }
    return out;
  }

  static Set<String> _extractVarietyTokensLower(String lowerText) {
    final out = <String>{};
    for (final m in _varietyCodeLowerRe.allMatches(lowerText)) {
      out.add('${m.group(1)!}${m.group(2)!}');
    }
    return out;
  }

  static final Set<String> _generalTextKeySet = generalTextKeys.toSet();
  static final Set<String> _retailerItemKeySet = retailerItemKeys.toSet();
  static final Set<String> _pcgsCatalogKeySet =
      CertNormalizer.pcgsCatalogKeys.toSet();
  static final Set<String> _serviceKeySet = serviceKeys.toSet();

  /// Precomputes an immutable [IndexedCoinRow] for a [CollectionRow] once per
  /// snapshot (zero per-keystroke re-parsing).
  static IndexedCoinRow indexRow(
    CollectionRow row, {
    Map<String, String>? denomCache,
    Map<String, ({String mint, String mintMark, int ruleId})>? mintCache,
  }) {
    final m = row.data;
    final (year, rawMm) = _extractYearAndRawMint(m);
    final rawMmUpper = rawMm.trim().toUpperCase();
    final String mintMarkKey;
    final String resolvedMintFacility;
    final fastFacility = _unambiguousUsMintFacility[rawMmUpper];
    if (fastFacility != null) {
      mintMarkKey = rawMmUpper;
      resolvedMintFacility = fastFacility;
    } else if (rawMmUpper == 'D' &&
        (int.tryParse(year) ?? 0) >= 1906) {
      mintMarkKey = 'D';
      resolvedMintFacility = 'Denver';
    } else {
      ({String mint, String mintMark, int ruleId}) resolvedMint;
      if (mintCache != null) {
        final rawMint = MintHelpers.readMintFacility(m);
        final series = _firstNonEmpty(
          m,
          const ['Program/Series', 'program_series', 'programSeries'],
        );
        final denom = _firstNonEmpty(m, const ['Denomination', 'denomination']);
        final country = _firstNonEmpty(m, const ['Country', 'country']);
        final variety = _firstNonEmpty(m, const ['Variety', 'variety']);
        final strikeType = _firstNonEmpty(
          m,
          const ['Strike Type', 'strike_type', 'strikeType'],
        );
        final metal = _firstNonEmpty(m, const ['Metal Content', 'metalContent']);
        final itemNo = _firstNonEmpty(m, retailerItemKeys);
        final mKey =
            '$rawMmUpper|$rawMint|$year|$series|$denom|$country|$variety|$strikeType|$metal|$itemNo';
        resolvedMint = mintCache.putIfAbsent(
          mKey,
          () => MintHelpers.resolveTwoFieldMint(
            rawMintMark: rawMm,
            rawMint: rawMint,
            year: year,
            series: series,
            denomination: denom,
            country: country.isEmpty ? 'United States' : country,
            variety: variety,
            strikeType: strikeType,
            metalContent: metal,
            retailerItemNo: itemNo,
          ),
        );
      } else {
        resolvedMint = _resolveMint(m);
      }
      final mmUpper = resolvedMint.mintMark.trim().toUpperCase();
      mintMarkKey = mmUpper.isNotEmpty ? mmUpper : kNoMintMarkKey;
      resolvedMintFacility = resolvedMint.mint;
    }

    final denomKey = resolveDenominationKey(m, cache: denomCache);
    final rawDenomLower =
        _firstNonEmpty(m, const ['Denomination', 'denomination']).toLowerCase();

    final certs = CertNormalizer.extractNormalizedCerts(m);

    String? ngcSub;
    int? ngcLine;
    for (final c in certs) {
      if (c.isNgcSubmission && c.submissionPrefix != null) {
        ngcSub = c.submissionPrefix;
        ngcLine = c.lineNumber;
        break;
      }
    }

    // Single pass over actual coin map entries (typically 10-18 keys) instead of
    // scanning 90+ possible key names per row.
    final pcgsCatalog = <String>[];
    final retailerRaw = <String>[];
    final retailerCompact = <String>[];
    final services = <String>{};
    final textBuf = StringBuffer();

    for (final kv in m.entries) {
      final k = kv.key;
      final isGeneral = _generalTextKeySet.contains(k);
      final isRetailer = _retailerItemKeySet.contains(k);
      final isPcgs = _pcgsCatalogKeySet.contains(k);
      final isService = _serviceKeySet.contains(k);
      if (!isGeneral && !isRetailer && !isPcgs && !isService) continue;

      final val = _cleanValue(kv.value);
      if (val.isEmpty) continue;

      if (isService) {
        services.add(val.toLowerCase());
      }
      if (isPcgs) {
        final c = compactId(val);
        if (c.isNotEmpty) pcgsCatalog.add(c);
      }
      if (isRetailer) {
        final low = val.toLowerCase();
        retailerRaw.add(low);
        final comp = compactId(low);
        if (comp.isNotEmpty) retailerCompact.add(comp);
      }
      if (isGeneral) {
        final normVal = (k == 'Year' || k == 'year') ? _normalizeYear(val) : val;
        textBuf.write(' ');
        final lowerVal = normVal.toLowerCase();
        if (lowerVal.contains('"') || lowerVal.contains("'")) {
          textBuf.write(lowerVal.replaceAll(_quotesStripRe, ''));
        } else {
          textBuf.write(lowerVal);
        }
      }
    }

    final hasCac = (m['cac_premium_flag'] as bool?) ??
        (m['hasCac'] as bool?) ??
        false;
    if ((services.isEmpty || hasCac) && certs.isNotEmpty) {
      final svc = _firstNonEmpty(
        m,
        const ['Grading Service', 'gradingService', 'grading_service', 'grader'],
      );
      final holder =
          _firstNonEmpty(m, const ['Holder Type', 'holderType', 'holder_type']);
      final inferred = CoinModel.resolveVerificationServiceLabel(
        certificationNumber: certs.first.raw,
        gradingService: svc,
        holderType: holder,
        hasCac: hasCac,
      );
      if (inferred != null && inferred.isNotEmpty) {
        services.add(inferred.toLowerCase());
      }
    }

    if (resolvedMintFacility.isNotEmpty) {
      textBuf.write(' ');
      textBuf.write(resolvedMintFacility.toLowerCase());
    }
    final haystack = textBuf.toString().trim();
    final varietyTokens = _extractVarietyTokensLower(haystack);

    final isSilverRaw = m['Is Silver'];
    final isSilver = isSilverRaw == true ||
        isSilverRaw?.toString().toLowerCase().trim() == 'yes';

    final rawInv = RelatedCoinsFinder.rawInvoice(m);
    final normInv = RelatedCoinsFinder.normalizeInvoiceRaw(rawInv);
    final rawDealer = RelatedCoinsFinder.rawDealer(m);
    final normDealer = RelatedCoinsFinder.normalizeDealerRaw(rawDealer);
    final normDate = RelatedCoinsFinder.normalizedPurchaseDateKey(m);
    final ddKey = (normDealer.isNotEmpty && normDate.isNotEmpty)
        ? '$normDealer|$normDate'
        : null;

    return IndexedCoinRow(
      id: row.id,
      row: row,
      data: m,
      mintMarkKey: mintMarkKey,
      rawMintMarkLower: rawMm.toLowerCase(),
      resolvedMintFacilityLower: resolvedMintFacility.toLowerCase().trim(),
      denominationKey: denomKey,
      denominationKeyLower: denomKey.toLowerCase(),
      rawDenominationLower: rawDenomLower,
      normalizedTextHaystack: haystack,
      varietyTokens: varietyTokens,
      normalizedCerts: certs,
      pcgsCatalogCompact: pcgsCatalog,
      ngcSubmissionPrefix: ngcSub,
      ngcSubmissionLine: ngcLine,
      retailerRawLower: retailerRaw,
      retailerCompactIds: retailerCompact,
      serviceLabels: services,
      normalizedInvoice: normInv,
      rawInvoice: rawInv,
      normalizedDealer: normDealer,
      rawDealer: rawDealer,
      normalizedPurchaseDate: normDate,
      dealerAndDateKey: ddKey,
      isSilver: isSilver,
      isInactive: RelatedCoinsFinder.isInactiveRecord(m),
    );
  }

  static ParsedQueryToken _makeStandardToken(
    String rawValue, {
    bool forceStrictMint = false,
  }) {
    final v = rawValue.toLowerCase().trim();
    final comp = compactId(v);
    final isNum = CertNormalizer.isNumericOnlyQuery(v);
    final stripped = isNum ? CertNormalizer.stripLeadingZeros(v) : '';
    final isShortNum =
        isNum && stripped.length < CertNormalizer.minNumericOnlyCertDigits;
    return ParsedQueryToken(
      kind: ParsedTokenKind.standard,
      value: v,
      forceStrictMint: forceStrictMint,
      compact: comp,
      isNumericOnly: isNum,
      isShortNumeric: isShortNum,
      strippedDigits: stripped,
      preparedCert: isShortNum
          ? PreparedCertQuery.empty
          : CertNormalizer.prepareQuery(v),
      pureDenomTarget: pureDenominationPhrases[v]?.toLowerCase(),
      seriesAliases: _seriesTokenAliases[v],
      singleCharRe: v.length == 1
          ? RegExp('(?<![a-z0-9])${RegExp.escape(v)}(?![a-z0-9])')
          : null,
    );
  }

  /// Parses a search query once before scanning rows: extracts pure denomination
  /// whole-phrase shortcut (never series-named phrases), merges bidirectional
  /// variety/list codes ("VAM 36A" -> `vam36a`), and expands Year+Mint tokens.
  static ParsedSearchQuery parseQuery(String query) {
    final trimmed = query
        .trim()
        .toLowerCase()
        .replaceAll(_quotesStripRe, '')
        .replaceAll(RegExp(r'\s+'), ' ');
    if (trimmed.isEmpty) {
      return const ParsedSearchQuery(
        rawTrimmedLower: '',
        purePhraseDenomLower: null,
        tokens: [],
        isMultiToken: false,
      );
    }

    final purePhraseDenom = pureDenominationPhrases[trimmed]?.toLowerCase();

    // Extract bidirectional variety/list codes first ("VAM 36A", "Hot 50",
    // "Top-100") so spaces between prefix and number stay bound together.
    final tokens = <ParsedQueryToken>[];
    final remainingBuf = StringBuffer();
    var cursor = 0;
    for (final m in varietyCodeRe.allMatches(trimmed)) {
      if (m.start > cursor) {
        remainingBuf.write(trimmed.substring(cursor, m.start));
        remainingBuf.write(' ');
      }
      final code = '${m.group(1)!.toLowerCase()}${m.group(2)!.toLowerCase()}';
      tokens.add(ParsedQueryToken(kind: ParsedTokenKind.varietyCode, value: code));
      cursor = m.end;
    }
    if (cursor < trimmed.length) {
      remainingBuf.write(trimmed.substring(cursor));
    }

    final rawWords = remainingBuf
        .toString()
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .toList();

    for (final raw in rawWords) {
      if (raw == 'wheatie') {
        tokens.add(_makeStandardToken('wheat'));
        tokens.add(_makeStandardToken('cent'));
        continue;
      }
      final parenMint = RegExp(r'^\((p|d|s|o|w|c|cc|m)\)$').firstMatch(raw);
      if (parenMint != null) {
        tokens.add(_makeStandardToken(parenMint.group(1)!, forceStrictMint: true));
        continue;
      }
      final ym = _queryYearMintExpandRe.firstMatch(raw);
      if (ym != null) {
        tokens.add(_makeStandardToken(ym.group(1)!));
        tokens.add(_makeStandardToken(ym.group(2)!, forceStrictMint: true));
      } else {
        tokens.add(_makeStandardToken(raw));
      }
    }

    return ParsedSearchQuery(
      rawTrimmedLower: trimmed,
      purePhraseDenomLower: purePhraseDenom,
      tokens: tokens,
      isMultiToken: tokens.length > 1,
    );
  }

  static bool _matchesStrictMintEntry(IndexedCoinRow entry, String mintToken) {
    final target = mintToken.toLowerCase().trim();
    if (target.isEmpty) return false;
    final resolvedMark = entry.mintMarkKey == kNoMintMarkKey
        ? ''
        : entry.mintMarkKey.toLowerCase();

    if (target == 'nmm') return resolvedMark.isEmpty;
    if (resolvedMark == target) return true;

    // Trusted US Mint facility NMM coins (e.g. Philadelphia -> "NMM (P)",
    // West Point -> "NMM (W)") also match their facility mint code.
    if (resolvedMark.isEmpty && entry.resolvedMintFacilityLower.isNotEmpty) {
      final trustedCompact = MintHelpers.trustedNmmLabelForFacility(
        entry.resolvedMintFacilityLower,
        compact: true,
      );
      if (trustedCompact != null &&
          trustedCompact.startsWith('NMM (') &&
          trustedCompact.endsWith(')')) {
        final facCode =
            trustedCompact.substring(5, trustedCompact.length - 1).toLowerCase();
        if (facCode == target) return true;
      }
    }

    if (entry.rawMintMarkLower == target) return true;
    return false;
  }

  static bool _matchesRetailerParsed(
    IndexedCoinRow entry,
    ParsedQueryToken tok, {
    required bool exactOnly,
  }) {
    if (entry.retailerRawLower.isEmpty || tok.isShortNumeric) return false;

    final lower = tok.value;
    final compact = tok.compact;

    for (var i = 0; i < entry.retailerRawLower.length; i++) {
      final raw = entry.retailerRawLower[i];
      final comp = entry.retailerCompactIds[i];
      if (exactOnly) {
        if (raw == lower || (compact.length >= 3 && comp == compact)) {
          return true;
        }
      } else if (tok.isNumericOnly) {
        if (comp.startsWith(tok.strippedDigits) || raw.startsWith(lower)) {
          return true;
        }
      } else {
        if (raw.contains(lower)) return true;
        if (compact.length >= 3 && comp.contains(compact)) return true;
      }
    }
    return false;
  }

  static bool _matchesPcgsCatalogParsed(
    IndexedCoinRow entry,
    ParsedQueryToken tok,
  ) {
    if (entry.pcgsCatalogCompact.isEmpty || tok.isShortNumeric) return false;
    final compact = tok.compact;
    if (compact.length < CertNormalizer.minNumericOnlyCertDigits) return false;
    for (final c in entry.pcgsCatalogCompact) {
      if (c == compact || c.startsWith(compact)) return true;
    }
    return false;
  }

  static SearchMatchTier? _matchSingleTokenEntry(
    IndexedCoinRow entry,
    ParsedQueryToken parsedToken, {
    required bool strictMintMode,
  }) {
    final t = parsedToken.value;
    if (t.isEmpty) return SearchMatchTier.general;

    // 1. Variety/list code: STRICT exact set membership (blocks VAM-21 -> VAM-210).
    if (parsedToken.kind == ParsedTokenKind.varietyCode) {
      return entry.varietyTokens.contains(t) ? SearchMatchTier.general : null;
    }

    if (t == 'nmm') {
      return entry.mintMarkKey == kNoMintMarkKey ? SearchMatchTier.general : null;
    }

    if (_usMintCodes.contains(t) || (parsedToken.forceStrictMint && t == 'm')) {
      if (_matchesStrictMintEntry(entry, t)) {
        return SearchMatchTier.general;
      }
      if (strictMintMode) return null;
    }

    // 2. Slab cert match (exact -> Tier 0, anchored 5+ prefix -> Tier 1).
    if (parsedToken.preparedCert.isMatchable) {
      final certKind = CertNormalizer.matchPrepared(
        entry.normalizedCerts,
        parsedToken.preparedCert,
        serviceLabels: entry.serviceLabels,
      );
      if (certKind == CertMatchKind.exact) return SearchMatchTier.exactCert;
      if (certKind == CertMatchKind.prefix) {
        return SearchMatchTier.certPrefixOrExactItem;
      }
    }

    // 3. PCGS catalog ID & retailer SKU / item / invoice match.
    if (_matchesPcgsCatalogParsed(entry, parsedToken)) {
      return SearchMatchTier.certPrefixOrExactItem;
    }
    if (_matchesRetailerParsed(entry, parsedToken, exactOnly: true)) {
      return SearchMatchTier.certPrefixOrExactItem;
    }
    if (_matchesRetailerParsed(entry, parsedToken, exactOnly: false)) {
      return SearchMatchTier.general;
    }

    // 4. Grading service & inferred service label ("NGC", "PCGS", "ANACS", "CACG").
    if (entry.serviceLabels.isNotEmpty) {
      for (final s in entry.serviceLabels) {
        if (s.contains(t)) return SearchMatchTier.general;
      }
    }

    // 5. Series shorthand aliases ("ike" -> eisenhower, "jfk" -> kennedy, etc.).
    final aliases = parsedToken.seriesAliases;
    if (aliases != null) {
      for (final a in aliases) {
        if (entry.normalizedTextHaystack.contains(a)) {
          return SearchMatchTier.general;
        }
      }
    }

    // 6. Pure colloquial denomination token (e.g. "penny", "nickel", "dollar").
    final pureTarget = parsedToken.pureDenomTarget;
    if (pureTarget != null &&
        (entry.denominationKeyLower == pureTarget ||
            entry.rawDenominationLower == pureTarget)) {
      return SearchMatchTier.general;
    }

    // 7. General text haystack (for single-letter non-mint tokens like "E" in
    //    `"E" CLASH` or "M" in `"GOUGE IN M"`, require word boundary).
    final singleRe = parsedToken.singleCharRe;
    if (singleRe != null) {
      if (singleRe.hasMatch(entry.normalizedTextHaystack)) {
        return SearchMatchTier.general;
      }
    } else if (entry.normalizedTextHaystack.contains(t)) {
      return SearchMatchTier.general;
    }

    // 8. Boolean silver flag.
    if (t == 'silver' && entry.isSilver) {
      return SearchMatchTier.general;
    }

    return null;
  }

  /// Evaluates a pre-parsed query against a pre-indexed row, returning the best
  /// [SearchMatchTier] if ALL tokens match, or `null` on no match.
  static SearchMatchTier? matchIndexedEntry(
    IndexedCoinRow entry,
    ParsedSearchQuery parsed,
  ) {
    if (parsed.isEmpty) return SearchMatchTier.general;

    // Whole-phrase pure denomination shortcut ONLY (e.g., "silver dollar",
    // "one cent", "two bits" — NEVER series-named phrases like "morgan dollar").
    if (parsed.purePhraseDenomLower != null) {
      if (entry.denominationKeyLower == parsed.purePhraseDenomLower ||
          entry.rawDenominationLower == parsed.purePhraseDenomLower) {
        return SearchMatchTier.general;
      }
      // Multi-word pure denomination phrases must not fall through to loose
      // substring matching (e.g. "silver dollar" matching "Quarter Dollar" or
      // "Half Dollar" via isSilver + "dollar" substring).
      if (parsed.isMultiToken) {
        return null;
      }
    }

    if (parsed.tokens.isEmpty) return SearchMatchTier.general;

    SearchMatchTier bestTier = SearchMatchTier.general;
    for (final token in parsed.tokens) {
      final tier = _matchSingleTokenEntry(
        entry,
        token,
        strictMintMode: token.forceStrictMint || parsed.isMultiToken,
      );
      if (tier == null) return null;
      if (tier.index < bestTier.index) {
        bestTier = tier;
      }
    }
    return bestTier;
  }

  /// Stateless cert/item single-token matcher (kept for direct unit tests).
  static bool matchesCertOrItemToken(Map<String, dynamic> m, String token) {
    final row = CollectionRow(id: '_tmp', data: m);
    final entry = indexRow(row);
    final parsedToken = _makeStandardToken(token);
    if (parsedToken.value.isEmpty) return false;
    final certKind = CertNormalizer.matchPrepared(
      entry.normalizedCerts,
      parsedToken.preparedCert,
      serviceLabels: entry.serviceLabels,
    );
    if (certKind != CertMatchKind.none) return true;
    if (_matchesPcgsCatalogParsed(entry, parsedToken)) return true;
    return _matchesRetailerParsed(entry, parsedToken, exactOnly: false);
  }

  /// Returns the match tier (`exactCert`, `certPrefixOrExactItem`, `general`)
  /// or `null` if the coin map does not match `query`.
  static SearchMatchTier? rankSearchQuery(
    Map<String, dynamic> m,
    String query,
  ) {
    final parsed = parseQuery(query);
    if (parsed.isEmpty) return SearchMatchTier.general;
    final row = CollectionRow(id: '_tmp', data: m);
    final entry = indexRow(row);
    return matchIndexedEntry(entry, parsed);
  }

  /// Multi-word AND search across slab certs, retailer item/SKU/invoice #,
  /// bidirectional variety codes, expanded text fields, and pure denominations.
  static bool matchesSearchQuery(Map<String, dynamic> m, String query) =>
      rankSearchQuery(m, query) != null;
}
