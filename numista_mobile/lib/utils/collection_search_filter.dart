import '../constants/denomination_canon.dart';
import '../models/coin_model.dart';
import 'mint_helpers.dart';

/// Stateless search & filter helper for My Collection (Coins tab + HeaderStatsBar).
///
/// Serves as the single source of truth for both `_filteredRows()` (CollectionRow
/// cards/table) and `_filtered()` (QueryDocumentSnapshot stats bar).
class CollectionSearchFilter {
  static const String kNoMintMarkKey = 'NMM';

  static const Set<String> _sentinelEmpty = {
    '',
    'null',
    'none',
    '(none)',
    'n/a',
    'nan',
  };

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
    'Certification Number',
    'Grading Cert #',
    'Grading Certification Number',
    'Certification #',
    'certificationNumber',
    'certification_number',
    'cert_number',
    'certNumber',
    'Cert #',
    'Cert#',
    'Cert No',
    'cert_no',
    'certNo',
    'ngc_cert',
    'ngc_cert_number',
    'pcgs_cert',
    'pcgs_cert_number',
    'anacs_cert',
    'cacg_cert',
    'PCGS Number',
    'pcgs_number',
    'pcgsNumber',
  ];

  static const List<String> serviceKeys = [
    'Grading Service',
    'gradingService',
    'grading_service',
    'grader',
    'Holder Type',
    'holderType',
    'holder_type',
  ];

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
    'Theme/Subject',
    'theme_subject',
    'themeSubject',
    'Variety',
    'variety',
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

  static final RegExp _barcodeSlashRe = RegExp(
    r'^[\d.]+\/([a-z0-9\-]+)$',
    caseSensitive: false,
  );

  static final RegExp _graderPrefixCertRe = RegExp(
    r'^(ngc|pcgs|anacs|cacg|cac)[#:\-]?(\d[\d\-\/\.]{4,})$',
    caseSensitive: false,
  );

  static String compactId(String raw) =>
      raw.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

  static String _cleanValue(dynamic raw) {
    if (raw == null) return '';
    final trimmed = raw.toString().trim();
    if (_sentinelEmpty.contains(trimmed.toLowerCase())) return '';
    return trimmed;
  }

  static String _firstNonEmpty(Map<String, dynamic> m, List<String> keys) {
    for (final k in keys) {
      final v = _cleanValue(m[k]);
      if (v.isNotEmpty) return v;
    }
    return '';
  }

  static List<String> _allNonEmpty(Map<String, dynamic> m, List<String> keys) {
    final out = <String>[];
    final seen = <String>{};
    for (final k in keys) {
      final v = _cleanValue(m[k]);
      if (v.isNotEmpty && seen.add(v)) {
        out.add(v);
      }
    }
    return out;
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
    final series =
        _firstNonEmpty(m, const ['Program/Series', 'program_series', 'programSeries']);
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
  /// Returns `'NMM'` when the coin has no mint mark (e.g. Philadelphia NMM).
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

  /// Resolves canonical denomination filter key for a coin map.
  static String resolveDenominationKey(Map<String, dynamic> m) {
    final raw = _firstNonEmpty(m, const ['Denomination', 'denomination']);
    if (raw.isEmpty) return '';
    final country = _firstNonEmpty(m, const ['Country', 'country']);
    final itemType = _firstNonEmpty(m, const ['item_type', 'Item Type']);
    final isForeign = m['is_foreign'] is bool ? m['is_foreign'] as bool : null;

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

  static Set<String> _serviceLabelsFor(Map<String, dynamic> m) {
    final labels = <String>{};
    for (final v in _allNonEmpty(m, serviceKeys)) {
      labels.add(v.toLowerCase());
    }
    final primaryCert = _firstNonEmpty(m, certKeys);
    if (primaryCert.isNotEmpty) {
      final svc = _firstNonEmpty(
        m,
        const ['Grading Service', 'gradingService', 'grading_service', 'grader'],
      );
      final holder =
          _firstNonEmpty(m, const ['Holder Type', 'holderType', 'holder_type']);
      final hasCac = (m['cac_premium_flag'] as bool?) ??
          (m['hasCac'] as bool?) ??
          false;
      final inferred = CoinModel.resolveVerificationServiceLabel(
        certificationNumber: primaryCert,
        gradingService: svc,
        holderType: holder,
        hasCac: hasCac,
      );
      if (inferred != null && inferred.isNotEmpty) {
        labels.add(inferred.toLowerCase());
      }
    }
    return labels;
  }

  static Set<String> _storedCertCandidates(String raw) {
    final lower = raw.toLowerCase().trim();
    final set = <String>{lower};
    final compact = compactId(lower);
    if (compact.isNotEmpty) set.add(compact);
    if (lower.contains('/')) {
      final tail = lower.split('/').last.trim();
      if (tail.isNotEmpty) {
        set.add(tail);
        final tailCompact = compactId(tail);
        if (tailCompact.isNotEmpty) set.add(tailCompact);
      }
    }
    return set;
  }

  static Set<String> _queryIdCandidates(String token) {
    final lower = token.toLowerCase().trim();
    final set = <String>{lower};
    final compact = compactId(lower);
    if (compact.length >= 3) {
      set.add(compact);
    }
    final slashMatch = _barcodeSlashRe.firstMatch(lower);
    if (slashMatch != null) {
      final tail = slashMatch.group(1)!.trim();
      if (tail.isNotEmpty) {
        set.add(tail);
        final tailCompact = compactId(tail);
        if (tailCompact.length >= 3) {
          set.add(tailCompact);
        }
      }
    }
    return set;
  }

  static bool _matchesCertValues(Map<String, dynamic> m, String token) {
    final certs = _allNonEmpty(m, certKeys);
    if (certs.isEmpty) return false;
    final querySet = _queryIdCandidates(token);
    for (final cert in certs) {
      final storedSet = _storedCertCandidates(cert);
      for (final s in storedSet) {
        for (final q in querySet) {
          if (q.isNotEmpty && s.contains(q)) {
            return true;
          }
        }
      }
    }
    return false;
  }

  static bool _matchesRetailerValues(Map<String, dynamic> m, String token) {
    final items = _allNonEmpty(m, retailerItemKeys);
    if (items.isEmpty) return false;
    final lower = token.toLowerCase().trim();
    final compact = compactId(lower);
    for (final item in items) {
      final itemLower = item.toLowerCase();
      if (itemLower.contains(lower)) return true;
      if (compact.length >= 3 && compactId(itemLower).contains(compact)) {
        return true;
      }
    }
    return false;
  }

  /// Matches certification numbers (NGC/PCGS/ANACS/CACG, bidirectional hyphen/slash)
  /// or retailer item/SKU/invoice numbers for a single query token.
  static bool matchesCertOrItemToken(Map<String, dynamic> m, String token) {
    final t = token.toLowerCase().trim();
    if (t.isEmpty) return false;

    final prefixed = _graderPrefixCertRe.firstMatch(t);
    if (prefixed != null) {
      final wantedService = prefixed.group(1)!.toLowerCase();
      final certPart = prefixed.group(2)!;
      final services = _serviceLabelsFor(m);
      final serviceMatches = services.any((s) => s.contains(wantedService));
      return serviceMatches && _matchesCertValues(m, certPart);
    }

    if (_matchesCertValues(m, t)) return true;
    return _matchesRetailerValues(m, t);
  }

  static bool _matchesStrictMintToken(Map<String, dynamic> m, String mintToken) {
    final target = mintToken.toLowerCase().trim();
    if (target.isEmpty) return false;

    final resolved = _resolveMint(m);
    final resolvedMark = resolved.mintMark.toLowerCase().trim();
    final resolvedFacility = resolved.mint.toLowerCase().trim();

    if (target == 'nmm') {
      return resolvedMark.isEmpty;
    }

    if (resolvedMark == target) return true;

    // Pre-1980 / explicit Philadelphia NMM coins also match "P" queries.
    if (target == 'p' &&
        resolvedMark.isEmpty &&
        resolvedFacility == 'philadelphia') {
      return true;
    }

    final (_, rawMm) = _extractYearAndRawMint(m);
    if (rawMm.toLowerCase() == target) return true;

    return false;
  }

  static bool _matchesSingleToken(
    Map<String, dynamic> m,
    String token, {
    required bool strictMintMode,
  }) {
    final t = token.toLowerCase().trim();
    if (t.isEmpty) return true;

    if (t == 'nmm') {
      return resolveMintMarkKey(m) == kNoMintMarkKey;
    }

    if (strictMintMode && _usMintCodes.contains(t)) {
      return _matchesStrictMintToken(m, t);
    }

    if (matchesCertOrItemToken(m, t)) return true;

    // Check grading service & inferred service label (e.g. "NGC", "PCGS").
    final services = _serviceLabelsFor(m);
    if (services.any((s) => s.contains(t))) return true;

    // Check general coin text fields (Year normalized for ".0", canonical & raw denom).
    final canonicalDenom = resolveDenominationKey(m).toLowerCase();
    final colloquialTarget = DenominationCanon.colloquialMap[t]?.toLowerCase();
    if (colloquialTarget != null &&
        canonicalDenom.isNotEmpty &&
        canonicalDenom == colloquialTarget) {
      return true;
    }

    for (final k in generalTextKeys) {
      var val = _cleanValue(m[k]);
      if (val.isEmpty) continue;
      if (k == 'Year' || k == 'year') {
        val = _normalizeYear(val);
      }
      final valLower = val.toLowerCase();
      if (valLower.contains(t)) return true;
      if (colloquialTarget != null &&
          (k == 'Denomination' || k == 'denomination') &&
          valLower == colloquialTarget) {
        return true;
      }
    }

    // Check resolved mint facility name (e.g. "Carson City", "New Orleans").
    final resolved = _resolveMint(m);
    if (resolved.mint.isNotEmpty &&
        resolved.mint.toLowerCase().contains(t)) {
      return true;
    }

    // Check boolean silver flag.
    final isSilver = m['Is Silver'];
    if (t == 'silver' &&
        (isSilver == true ||
            isSilver?.toString().toLowerCase().trim() == 'yes')) {
      return true;
    }

    return false;
  }

  /// Multi-word AND search across retailer item/SKU/invoice #, NGC/PCGS/ANACS/CACG
  /// cert numbers (bidirectional hyphen/slash), and general coin fields.
  static bool matchesSearchQuery(Map<String, dynamic> m, String query) {
    final trimmed = query.trim().toLowerCase();
    if (trimmed.isEmpty) return true;

    // Whole-phrase colloquial denomination support (e.g. "two bits", "silver dollar").
    final phraseDenom = DenominationCanon.colloquialMap[trimmed]?.toLowerCase();
    if (phraseDenom != null) {
      final rawDenom =
          _firstNonEmpty(m, const ['Denomination', 'denomination']).toLowerCase();
      final canonDenom = resolveDenominationKey(m).toLowerCase();
      if (canonDenom == phraseDenom || rawDenom == phraseDenom) {
        return true;
      }
    }

    final rawTokens =
        trimmed.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    if (rawTokens.isEmpty) return true;

    // Expand combined Year+Mint tokens like "1883-cc", "1883-o", "2006d".
    final expanded = <({String token, bool forceStrictMint})>[];
    for (final raw in rawTokens) {
      final ym = _queryYearMintExpandRe.firstMatch(raw);
      if (ym != null) {
        expanded.add((token: ym.group(1)!, forceStrictMint: false));
        expanded.add((token: ym.group(2)!.toLowerCase(), forceStrictMint: true));
      } else {
        expanded.add((token: raw, forceStrictMint: false));
      }
    }

    final isMultiToken = expanded.length > 1;
    return expanded.every(
      (entry) => _matchesSingleToken(
        m,
        entry.token,
        strictMintMode: entry.forceStrictMint || isMultiToken,
      ),
    );
  }
}
