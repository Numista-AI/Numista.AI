/// Centralized two-field mint helpers (`mint` facility + `mint_mark` on-coin mark).
///
/// Mirrors `numista_backend/services/mint_helpers.py` and implements the
/// dual-key reader + display rules from PLAN_TWO_FIELD_MINT_MODEL_v3.0.md.
class MintHelpers {
  static const Set<String> _dirtyPlaceholders = {
    'none',
    '(none)',
    'null',
    'n/a',
    'nan',
  };

  static const Set<String> _phillyTextAliases = {
    'philadelphia',
  };

  static const Set<String> _bareNmmTokens = {
    'nmm',
    'no mint mark',
    'no mint mark on coin',
    'no mint mark on specimen',
  };

  static const Map<String, String> _syntheticNmmToFacility = {
    'nmm (p)': 'Philadelphia',
    'none (p)': 'Philadelphia',
    'philadelphia (nmm)': 'Philadelphia',
    'philadelphia — nmm (p)': 'Philadelphia',
    'philadelphia - nmm (p)': 'Philadelphia',
    'nmm (w)': 'West Point',
    'west point (nmm)': 'West Point',
    'west point — nmm (w)': 'West Point',
    'nmm (s)': 'San Francisco',
    'san francisco (nmm)': 'San Francisco',
    'san francisco — nmm (s)': 'San Francisco',
    'nmm (d)': 'Denver',
    'denver (nmm)': 'Denver',
    'denver — nmm (d)': 'Denver',
    'nmm (o)': 'New Orleans',
    'new orleans (nmm)': 'New Orleans',
    'nmm (cc)': 'Carson City',
    'carson city (nmm)': 'Carson City',
    'nmm (c)': 'Charlotte',
    'charlotte (nmm)': 'Charlotte',
    'nmm (d - dahlonega)': 'Dahlonega',
    'nmm (m)': 'Manila',
    'nmm (m - manila)': 'Manila',
  };

  static const Map<String, ({String canonical, String code, String fullDisplay, String compactDisplay})>
      _trustedFacilityPrefixes = {
    'philadelphia': (
      canonical: 'Philadelphia',
      code: 'P',
      fullDisplay: 'NMM (P)',
      compactDisplay: 'NMM (P)',
    ),
    'west point': (
      canonical: 'West Point',
      code: 'W',
      fullDisplay: 'NMM (W)',
      compactDisplay: 'NMM (W)',
    ),
    'san francisco': (
      canonical: 'San Francisco',
      code: 'S',
      fullDisplay: 'NMM (S)',
      compactDisplay: 'NMM (S)',
    ),
    'denver': (
      canonical: 'Denver',
      code: 'D',
      fullDisplay: 'NMM (D)',
      compactDisplay: 'NMM (D)',
    ),
    'new orleans': (
      canonical: 'New Orleans',
      code: 'O',
      fullDisplay: 'NMM (O)',
      compactDisplay: 'NMM (O)',
    ),
    'carson city': (
      canonical: 'Carson City',
      code: 'CC',
      fullDisplay: 'NMM (CC)',
      compactDisplay: 'NMM (CC)',
    ),
    'charlotte': (
      canonical: 'Charlotte',
      code: 'C',
      fullDisplay: 'NMM (C)',
      compactDisplay: 'NMM (C)',
    ),
    'dahlonega': (
      canonical: 'Dahlonega',
      code: 'D',
      fullDisplay: 'NMM (D - Dahlonega)',
      compactDisplay: 'NMM (D)',
    ),
    'manila': (
      canonical: 'Manila',
      code: 'M',
      fullDisplay: 'NMM (M - Manila)',
      compactDisplay: 'NMM (M)',
    ),
  };

  static const Set<String> _singleCharMintCodes = {
    'p',
    'd',
    's',
    'o',
    'w',
    'c',
    'm',
  };

  static final RegExp _yearHyphenMintTokenRe =
      RegExp(r'^(\d{4})-(p|d|s|o|cc|w|c|m)$');

  static bool _isSyntheticNmmToken(String raw) {
    final lower = raw.trim().toLowerCase();
    return _bareNmmTokens.contains(lower) ||
        _syntheticNmmToFacility.containsKey(lower);
  }

  static String? _parseSyntheticNmmFacility(String raw) {
    return _syntheticNmmToFacility[raw.trim().toLowerCase()];
  }

  static ({String canonical, String code, String fullDisplay, String compactDisplay})?
      _matchTrustedFacility(String mintFacility) {
    final s = mintFacility.trim().toLowerCase();
    if (s.isEmpty) return null;
    // Fail closed on multi-mint sets, private contractors, confederacy issues, or assay offices.
    if (s.contains(' and ') ||
        s.contains(' & ') ||
        s.contains('/') ||
        s.contains('multiple') ||
        s.contains('private') ||
        s.contains('contractor') ||
        s.contains('confederacy') ||
        s.contains('assay office')) {
      return null;
    }
    for (final entry in _trustedFacilityPrefixes.entries) {
      final k = entry.key;
      if (s == k ||
          s == '$k mint' ||
          s.startsWith('$k (') ||
          s.startsWith('$k mint (')) {
        return entry.value;
      }
    }
    return null;
  }

  /// Returns `"NMM (<fac>)"` when [mintFacility] unambiguously identifies a
  /// single U.S. Mint facility, or `null` otherwise (fail-closed accuracy guard).
  static String? trustedNmmLabelForFacility(
    String mintFacility, {
    bool compact = false,
  }) {
    final match = _matchTrustedFacility(mintFacility);
    if (match == null) return null;
    return compact ? match.compactDisplay : match.fullDisplay;
  }

  static const Map<String, String> _facilityNames = {
    'denver': 'Denver',
    'san francisco': 'San Francisco',
    'west point': 'West Point',
    'new orleans': 'New Orleans',
    'carson city': 'Carson City',
    'charlotte': 'Charlotte',
    'dahlonega': 'Dahlonega',
  };
  static const Set<String> _usCountries = {
    'usa',
    'us',
    'united states',
    '',
  };

  static final RegExp _yearRe = RegExp(r'^(\d{4})');

  /// Dual-key reader for on-coin mint mark.
  /// Priority: `mint_mark` -> `'Mint Mark'` -> `mintMark` -> `MintMark`.
  /// Sanitizes placeholder strings ("none", "(none)", "null", "n/a", "nmm",
  /// "no mint mark", "philadelphia") to "".
  static String readMintMark(Map<String, dynamic> data) {
    String raw = '';
    if (data.containsKey('mint_mark') && data['mint_mark'] != null) {
      raw = data['mint_mark'].toString().trim();
    } else {
      for (final key in const ['Mint Mark', 'mintMark', 'MintMark']) {
        final val = data[key];
        if (val != null && val.toString().trim().isNotEmpty) {
          raw = val.toString().trim();
          break;
        }
      }
    }
    if (raw.isEmpty) return '';
    final lower = raw.toLowerCase();
    if (_dirtyPlaceholders.contains(lower) ||
        _phillyTextAliases.contains(lower) ||
        _isSyntheticNmmToken(lower)) {
      return '';
    }
    return raw.toUpperCase();
  }

  /// Dual-key reader for mint facility.
  /// Priority: `mint` -> `mint_facility` -> `Mint` -> `Mint Facility`.
  /// Returns "" if absent or placeholder.
  static String readMintFacility(Map<String, dynamic> data) {
    for (final key in const ['mint', 'mint_facility', 'Mint', 'Mint Facility']) {
      final val = data[key];
      if (val != null) {
        final s = val.toString().trim();
        if (s.isNotEmpty && !_dirtyPlaceholders.contains(s.toLowerCase())) {
          return s;
        }
      }
    }
    return '';
  }

  /// Exact programmatic implementation of Table §2.3 Rule 9 (West Point NMM).
  static bool isWestPointNmm({
    String year = '',
    String series = '',
    String denomination = '',
    String variety = '',
    String strikeType = '',
    String retailerItemNo = '',
    String country = 'United States',
  }) {
    final isUs = _usCountries.contains(country.trim().toLowerCase());
    if (!isUs) return false;

    final itemNoUpper = retailerItemNo.trim().toUpperCase();
    if (itemNoUpper == '26XE' || itemNoUpper == '26XH') {
      return true;
    }

    final yearStr = year.trim();
    final seriesOrDenomLower =
        '${series.trim().toLowerCase()} ${denomination.trim().toLowerCase()}';
    final strikeLower = strikeType.trim().toLowerCase();
    final varietyLower = variety.trim().toLowerCase();

    return yearStr == '2026' &&
        (seriesOrDenomLower.contains('morgan') ||
            seriesOrDenomLower.contains('peace')) &&
        (strikeLower.contains('enhanced') ||
            varietyLower.contains('enhanced') ||
            strikeLower == 'eu' ||
            varietyLower == 'eu');
  }

  /// Deterministic two-field mint resolver returning `(mint, mintMark, ruleId)`.
  /// Mirrors Python `resolve_two_field_mint` in `mint_helpers.py`.
  static ({String mint, String mintMark, int ruleId}) resolveTwoFieldMint({
    String rawMintMark = '',
    String rawMint = '',
    String year = '',
    String series = '',
    String denomination = '',
    String country = 'United States',
    String variety = '',
    String strikeType = '',
    String metalContent = '',
    String retailerItemNo = '',
    bool catalogPhillyNmm = false,
  }) {
    final isUs = _usCountries.contains(country.trim().toLowerCase());
    final yearMatch = _yearRe.firstMatch(year.trim());
    final intYear = yearMatch != null ? int.tryParse(yearMatch.group(1)!) : null;

    final rawMmClean = rawMintMark.trim();
    final rawMmLower = rawMmClean.toLowerCase();
    var rawMintClean = rawMint.trim();
    if (_dirtyPlaceholders.contains(rawMintClean.toLowerCase())) {
      rawMintClean = '';
    }

    String mm;
    final syntheticFacility = _parseSyntheticNmmFacility(rawMmLower);
    if (_dirtyPlaceholders.contains(rawMmLower)) {
      mm = '';
    } else if (_facilityNames.containsKey(rawMmLower)) {
      // Facility name typed into the mark field (e.g. 'Denver'): facility, not a mark.
      mm = '';
      if (rawMintClean.isEmpty) rawMintClean = _facilityNames[rawMmLower]!;
    } else if (syntheticFacility != null) {
      mm = '';
      if (isUs && rawMintClean.isEmpty) {
        rawMintClean = syntheticFacility;
      }
    } else if (_bareNmmTokens.contains(rawMmLower)) {
      // Bare NMM never guesses Philadelphia on its own; Rules 9-10 inspect metadata.
      mm = '';
    } else if (_phillyTextAliases.contains(rawMmLower)) {
      mm = '';
      if (isUs && rawMintClean.isEmpty) {
        rawMintClean = 'Philadelphia';
      }
    } else {
      mm = rawMmClean.toUpperCase();
    }

    if (isUs) {
      if (mm == 'P') return (mint: 'Philadelphia', mintMark: 'P', ruleId: 1);
      if (mm == 'D' && intYear != null && intYear >= 1838 && intYear <= 1861) {
        return (mint: 'Dahlonega', mintMark: 'D', ruleId: 2);
      }
      if (mm == 'D' && (intYear == null || intYear >= 1906)) {
        return (mint: 'Denver', mintMark: 'D', ruleId: 3);
      }
      if (mm == 'C' && intYear != null && intYear >= 1838 && intYear <= 1861) {
        return (mint: 'Charlotte', mintMark: 'C', ruleId: 4);
      }
      if (mm == 'S') return (mint: 'San Francisco', mintMark: 'S', ruleId: 5);
      if (mm == 'W') return (mint: 'West Point', mintMark: 'W', ruleId: 6);
      if (mm == 'O') return (mint: 'New Orleans', mintMark: 'O', ruleId: 7);
      if (mm == 'CC') return (mint: 'Carson City', mintMark: 'CC', ruleId: 8);
    }

    if (mm.isEmpty) {
      if (isWestPointNmm(
        year: year,
        series: series,
        denomination: denomination,
        variety: variety,
        strikeType: strikeType,
        retailerItemNo: retailerItemNo,
        country: country,
      )) {
        return (mint: 'West Point', mintMark: '', ruleId: 9);
      }

      if (isUs) {
        final seriesOrDenomLower =
            '${series.trim().toLowerCase()} ${denomination.trim().toLowerCase()}';
        final strikeLower = strikeType.trim().toLowerCase();
        final varietyLower = variety.trim().toLowerCase();
        final metalLower = metalContent.trim().toLowerCase();
        final itemNoUpper = retailerItemNo.trim().toUpperCase();

        final isWarNickelAmbiguous = intYear != null &&
            intYear >= 1942 &&
            intYear <= 1945 &&
            (seriesOrDenomLower.contains('nickel') ||
                seriesOrDenomLower.contains('jefferson') ||
                seriesOrDenomLower.contains('5c') ||
                seriesOrDenomLower.contains('5 cent')) &&
            (varietyLower.contains('war') ||
                metalLower.contains('silver') ||
                intYear >= 1943);

        final pre1980PhillyNmm =
            intYear != null && intYear <= 1979 && !isWarNickelAmbiguous;

        final strikeOrVarietyPhillyNmm =
            strikeLower.contains('reverse proof') ||
                varietyLower.contains('reverse proof') ||
                strikeLower.contains('congratulations') ||
                varietyLower.contains('congratulations') ||
                ((strikeLower == 'proof' ||
                        strikeLower == 'pr' ||
                        strikeLower == 'pf') &&
                    (intYear == null ||
                        intYear <= 1964 ||
                        itemNoUpper == '26XF' ||
                        itemNoUpper == '26XL' ||
                        itemNoUpper == '26RF'));

        final explicitPhillyFacility =
            rawMintClean.toLowerCase() == 'philadelphia';

        if (catalogPhillyNmm ||
            explicitPhillyFacility ||
            pre1980PhillyNmm ||
            strikeOrVarietyPhillyNmm) {
          return (mint: 'Philadelphia', mintMark: '', ruleId: 10);
        }
      }
    }

    // Rule 11: preserve any facility already on the document (F1 parity with Python).
    return (mint: rawMintClean, mintMark: mm, ruleId: 11);
  }

  /// Display formatter:
  /// - Explicit physical mint_mark -> uppercase mark (e.g. "S", "D", "CC", "P")
  /// - No physical mint_mark + unambiguous US Mint facility -> `"NMM (<fac>)"`,
  ///   e.g. "NMM (P)" for Philadelphia, "NMM (W)" for West Point, "NMM (S)" for San Francisco.
  /// - No physical mint_mark + verified no-mint-mark + unknown/private/multi-mint facility -> "NMM".
  /// - Otherwise -> "".
  static String formatMintMarkForDisplay(
    String mint,
    String mintMark, {
    bool compact = false,
    bool knownNoMintMark = false,
  }) {
    final rawMm = mintMark.trim();
    if (rawMm.isNotEmpty &&
        !_isSyntheticNmmToken(rawMm) &&
        !_dirtyPlaceholders.contains(rawMm.toLowerCase())) {
      return rawMm.toUpperCase();
    }
    final effectiveFacility = mint.trim().isNotEmpty
        ? mint.trim()
        : (_parseSyntheticNmmFacility(rawMm) ?? '');
    final facilityNmm = trustedNmmLabelForFacility(
      effectiveFacility,
      compact: compact,
    );
    if (facilityNmm != null) return facilityNmm;
    if (knownNoMintMark || _isSyntheticNmmToken(rawMm)) {
      return 'NMM';
    }
    return '';
  }

  /// Combined facility + mark display, e.g. "Philadelphia — NMM (P)" or "Denver (D)".
  static String formatMintFacilityAndMark(
    String mint,
    String mintMark, {
    bool knownNoMintMark = false,
  }) {
    final facility = mint.trim();
    final rawMm = mintMark.trim();
    final isSynthetic = _isSyntheticNmmToken(rawMm);
    final mm = (rawMm.isEmpty ||
            isSynthetic ||
            _dirtyPlaceholders.contains(rawMm.toLowerCase()))
        ? ''
        : rawMm.toUpperCase();
    if (facility.isNotEmpty && mm.isNotEmpty) {
      return '$facility ($mm)';
    }
    final facilityNmm = trustedNmmLabelForFacility(facility);
    if (facilityNmm != null) {
      return '$facility — $facilityNmm';
    }
    if (knownNoMintMark || isSynthetic) {
      return facility.isNotEmpty ? '$facility — NMM' : 'NMM';
    }
    if (facility.isNotEmpty) return facility;
    return mm;
  }

  /// Normalized lowercase search tokens for a record's mint facility + mark.
  /// Lets search match "P", "NMM", "NMM (P)", "Philadelphia" (and "W"/"West Point", etc.).
  static Set<String> mintSearchTokens(
    String mint,
    String mintMark, {
    bool knownNoMintMark = false,
  }) {
    final tokens = <String>{};
    final rawMm = mintMark.trim();
    final mmClean = (rawMm.isEmpty ||
            _isSyntheticNmmToken(rawMm) ||
            _dirtyPlaceholders.contains(rawMm.toLowerCase()))
        ? ''
        : rawMm.toUpperCase();
    final facMatch = _matchTrustedFacility(mint);

    if (mmClean.isNotEmpty) {
      final low = mmClean.toLowerCase();
      tokens.add(low);
      tokens.add('($low)');
      if (facMatch != null) {
        final canon = facMatch.canonical.toLowerCase();
        tokens.add(canon);
        tokens.addAll(canon.split(' ').where((w) => w.isNotEmpty));
      }
      return tokens;
    }

    if (facMatch != null) {
      final codeLow = facMatch.code.toLowerCase();
      final canon = facMatch.canonical.toLowerCase();
      tokens.addAll({
        'nmm',
        'no mint mark',
        facMatch.fullDisplay.toLowerCase(),
        facMatch.compactDisplay.toLowerCase(),
        codeLow,
        '($codeLow)',
        canon,
        ...canon.split(' ').where((w) => w.isNotEmpty),
      });
      return tokens;
    }

    if (knownNoMintMark || _isSyntheticNmmToken(rawMm)) {
      tokens.addAll({'nmm', 'no mint mark'});
    }
    return tokens;
  }

  static String _stripOuterParens(String token) =>
      token.replaceAll(RegExp(r'^[()]+|[()]+$'), '');

  /// Word-boundary-safe mint + metadata search matcher (handles parenthesized "(p)"
  /// in queries like "1885 nmm (p)" while preventing single-letter "p" from matching
  /// unrelated substrings like "Copper" or "Proof").
  static bool matchesMintAwareSearch(
    String query,
    List<String> metadataFields, {
    required String mint,
    required String mintMark,
    bool knownNoMintMark = false,
    Set<String>? extraMintTokens,
    String? denomCanonical,
  }) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;

    final tokens = mintSearchTokens(
      mint,
      mintMark,
      knownNoMintMark: knownNoMintMark,
    );
    if (extraMintTokens != null) {
      tokens.addAll(extraMintTokens);
    }

    final cleanFields = metadataFields
        .map((f) => f.trim().toLowerCase())
        .where((f) => f.isNotEmpty)
        .toList();
    final haystack = cleanFields.join(' ');
    final canon = denomCanonical?.trim().toLowerCase();

    if (tokens.contains(q)) return true;

    // Split whitespace tokens and strip surrounding parens so "(p)" -> "p".
    final rawParts = q.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    if (rawParts.length == 1) {
      final singleRaw = rawParts.first;
      final ymMatch = _yearHyphenMintTokenRe.firstMatch(singleRaw);
      if (ymMatch == null) {
        final single = _stripOuterParens(singleRaw);
        if (_singleCharMintCodes.contains(single)) {
          return tokens.contains(single);
        }
        if (tokens.contains(singleRaw) || tokens.contains(single)) return true;
        if (cleanFields.any((f) => f.contains(q) || (single.isNotEmpty && f.contains(single)))) {
          return true;
        }
        if (canon != null && canon.isNotEmpty && haystack.contains(canon)) {
          return true;
        }
        return false;
      }
    }

    final parts = <String>[];
    for (final rp in rawParts) {
      final ymMatch = _yearHyphenMintTokenRe.firstMatch(rp);
      if (ymMatch != null) {
        parts.add(ymMatch.group(1)!);
        parts.add(ymMatch.group(2)!);
      } else {
        final cleaned = _stripOuterParens(rp);
        if (cleaned.isNotEmpty) parts.add(cleaned);
      }
    }
    if (parts.isEmpty) return false;

    return parts.every((tok) {
      if (_singleCharMintCodes.contains(tok)) {
        return tokens.contains(tok);
      }
      if (tokens.contains(tok) || tokens.contains('($tok)')) return true;
      if (haystack.contains(tok)) return true;
      if (canon != null && canon.isNotEmpty && haystack.contains(canon)) return true;
      return false;
    });
  }
}
