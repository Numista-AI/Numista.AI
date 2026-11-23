/// Shared collector nickname & `search_aliases` resolver for Flutter
/// (Coin Nicknames System-Wide Plan v1.1, Phase 1).
///
/// Reads from the build-generated bundle `assets/catalog/collector_search_aliases.json`
/// (with synchronous bootstrap from `generated_collector_aliases.dart`, both emitted
/// by `tools/catalog/build_public_catalog.py` from `numista_backend/data/collector_search_aliases.json`).
///
/// Enforces:
/// - Rule 1: Single shared source across Catalog Search, My Collection, and Wishlist.
/// - Rule 2: Denomination + series matching together.
/// - Rule 3: Clarifying choices for ambiguous nicknames (never a silent guess).
/// - Rule 4: Official title / name / series rank strictly above alias-only matches;
///           deduplicate by `nac_code`.
/// - Rule 5: `search_aliases` are search-only and never rendered in display widgets.
/// - Gemini Review Guard: My Collection nickname expansion is strictly scoped to
///   `users/{uid}/coins` rows so banknotes (`currency`) and `world_items` are never
///   cross-contaminated.
library;

import 'dart:convert';
import 'package:flutter/services.dart';
import '../constants/generated_collector_aliases.dart';

class AliasEntry {
  final String canonicalId;
  final String? denomination;
  final String? officialSeries;
  final List<String> aliases;
  final List<String> misspellings;
  final bool ambiguous;
  final List<String> clarificationChoices;
  final List<String> excludeNacs;
  final List<String> excludeTerms;
  final List<String> requiredTextTerms;
  final List<String> matchSeriesTerms;

  const AliasEntry({
    required this.canonicalId,
    this.denomination,
    this.officialSeries,
    required this.aliases,
    required this.misspellings,
    required this.ambiguous,
    required this.clarificationChoices,
    this.excludeNacs = const [],
    this.excludeTerms = const [],
    this.requiredTextTerms = const [],
    this.matchSeriesTerms = const [],
  });

  factory AliasEntry.fromJson(Map<String, dynamic> m) {
    List<String> strList(dynamic raw) {
      if (raw is List) {
        return raw.map((e) => e.toString().trim()).where((s) => s.isNotEmpty).toList();
      }
      return const [];
    }

    return AliasEntry(
      canonicalId: (m['canonical_id'] ?? '').toString(),
      denomination: m['denomination']?.toString(),
      officialSeries: m['official_series']?.toString(),
      aliases: strList(m['aliases']),
      misspellings: strList(m['misspellings']),
      ambiguous: m['ambiguous'] == true,
      clarificationChoices: strList(m['clarification_choices']),
      excludeNacs: strList(m['exclude_nacs']),
      excludeTerms: strList(m['exclude_terms']),
      requiredTextTerms: strList(m['required_text_terms']),
      matchSeriesTerms: strList(m['match_series_terms']),
    );
  }
}

class AliasResolutionResult {
  final String rawQuery;
  final String normalizedQuery;
  final List<AliasEntry> matchedEntries;
  final bool ambiguous;
  final List<String> clarificationChoices;
  final String? canonicalDenomination;
  final String? canonicalSeries;
  final String? denominationBucket;
  final Set<String> excludeNacs;
  final Set<String> excludeTerms;
  final Set<String> requiredTextTerms;

  const AliasResolutionResult({
    required this.rawQuery,
    required this.normalizedQuery,
    this.matchedEntries = const [],
    this.ambiguous = false,
    this.clarificationChoices = const [],
    this.canonicalDenomination,
    this.canonicalSeries,
    this.denominationBucket,
    this.excludeNacs = const {},
    this.excludeTerms = const {},
    this.requiredTextTerms = const {},
  });
}

class CatalogMapSearchResult {
  final List<Map<String, dynamic>> items;
  final AliasResolutionResult resolution;

  const CatalogMapSearchResult({
    required this.items,
    required this.resolution,
  });
}

class SearchAliasService {
  SearchAliasService._() {
    _loadFromJsonString(kGeneratedCollectorAliasesJson);
  }

  static final SearchAliasService instance = SearchAliasService._();

  bool _assetLoaded = false;
  List<AliasEntry> _entries = const [];
  Map<String, List<AliasEntry>> _aliasIndex = const {};
  Set<String> _shortTokens = const {};
  Map<String, List<String>> _nacSearchAliases = const {};
  Map<String, String> _denominationColloquials = kGeneratedDenominationColloquials;

  static final RegExp _nonAlnumKeepDollar = RegExp(r'[^a-z0-9$¢₵\s]+');
  static final RegExp _multiSpace = RegExp(r'\s+');

  /// Section 5 normalization: lowercase, trim, collapse whitespace, strip hyphens/apostrophes.
  static String normalizeQuery(String? text) {
    if (text == null || text.isEmpty) return '';
    var s = text.trim().toLowerCase();
    s = s.replaceAll("'", '').replaceAll('\u2019', '');
    s = s.replaceAll('-', ' ').replaceAll('/', ' ').replaceAll('.', ' ');
    s = s.replaceAll(_nonAlnumKeepDollar, ' ');
    s = s.replaceAll(_multiSpace, ' ').trim();
    return s;
  }

  /// Optionally reload from runtime Flutter asset bundle (`assets/catalog/collector_search_aliases.json`).
  Future<void> ensureLoaded() async {
    if (_assetLoaded) return;
    try {
      final raw = await rootBundle.loadString('assets/catalog/collector_search_aliases.json');
      _loadFromJsonString(raw);
      _assetLoaded = true;
    } catch (_) {
      // Fallback already hydrated synchronously from kGeneratedCollectorAliasesJson
    }
  }

  void _loadFromJsonString(String rawJson) {
    final decoded = json.decode(rawJson) as Map<String, dynamic>;
    final rawEntries = (decoded['entries'] as List<dynamic>? ?? const []);
    final entries = rawEntries
        .whereType<Map>()
        .map((m) => AliasEntry.fromJson(Map<String, dynamic>.from(m)))
        .toList();

    final shortTokens = <String>{};
    for (final t in (decoded['short_tokens_exact_only'] as List<dynamic>? ?? const [])) {
      final norm = normalizeQuery(t.toString());
      if (norm.isNotEmpty) shortTokens.add(norm);
    }

    final index = <String, List<AliasEntry>>{};
    for (final entry in entries) {
      final keys = <String>{};
      for (final raw in [...entry.aliases, ...entry.misspellings]) {
        final norm = normalizeQuery(raw);
        if (norm.isNotEmpty) keys.add(norm);
      }
      for (final k in keys) {
        index.putIfAbsent(k, () => <AliasEntry>[]).add(entry);
      }
    }

    final nacMap = <String, List<String>>{};
    final rawNac = decoded['nac_search_aliases'];
    if (rawNac is Map) {
      rawNac.forEach((k, v) {
        if (v is List) {
          nacMap[k.toString()] = v.map((e) => e.toString().trim()).where((s) => s.isNotEmpty).toList();
        }
      });
    }

    final denomMap = <String, String>{};
    final rawDenoms = decoded['denomination_colloquials'];
    if (rawDenoms is Map) {
      rawDenoms.forEach((k, v) {
        denomMap[k.toString().toLowerCase()] = v.toString();
      });
    }

    _entries = entries;
    _aliasIndex = index;
    _shortTokens = shortTokens;
    _nacSearchAliases = nacMap;
    if (denomMap.isNotEmpty) {
      _denominationColloquials = denomMap;
    }
  }

  Map<String, String> get denominationColloquials => _denominationColloquials;

  List<String> aliasesForNac(String? nacCode, [dynamic inlineAliases]) {
    final out = <String>[];
    if (inlineAliases is List) {
      for (final a in inlineAliases) {
        final s = a.toString().trim();
        if (s.isNotEmpty && !out.contains(s)) out.add(s);
      }
    }
    if (nacCode != null && nacCode.isNotEmpty) {
      final extra = _nacSearchAliases[nacCode];
      if (extra != null) {
        for (final a in extra) {
          if (a.isNotEmpty && !out.contains(a)) out.add(a);
        }
      }
    }
    return out;
  }

  static String? denominationBucket(String? raw) {
    if (raw == null) return null;
    final low = raw.trim().toLowerCase();
    if (low.isEmpty) return null;
    if (low.contains('g\$2') || low.contains('2.50') || low.contains('quarter eagle') || low == 'gd2h') {
      return 'GD2H';
    }
    if (low.contains('half eagle') || low.contains('\$5') || low == 'gd5' || low == '5d') {
      return 'GD5';
    }
    if (low.contains('\$20') || low.contains('double eagle') || low == 'gd20') {
      return 'GD20';
    }
    if (low.contains('\$10') || low.contains('10 eagle') || low == 'gd10' || low == 'eagle') {
      return 'GD10';
    }
    if (low.contains('half cent') || low.contains('halfcent')) return '0.5C';
    if (low.contains('half dime') || low.contains('halfdime')) return 'H10C';
    if (low.contains('twenty cent') || low == '20c' || low == '20 cents') return '20C';
    if (low.contains('two cent') || low == '2c' || low == '2 cents') return '2C';
    if (low.contains('three cent') || low == '3c' || low == '3 cents' || low == 'trime') return '3C';
    if (low.contains('three dollar') || low.contains('\$3') || low == 'gd3') return 'GD3';
    if (low.contains('half dollar') || low == '50c' || low == '50 cents' || low == 'half') return '50C';
    if (low.contains('quarter') || low == '25c' || low == '25 cents') return '25C';
    if (low.contains('dime') || low == '10c' || low == '10 cents') return '10C';
    if (low.contains('five cent') || low.contains('5 cent') || low.contains('nickel') || low == '5c') return '5C';
    if (low.contains('cent') || low.contains('penny') || low == '1c') return '1C';
    if (low.contains('dollar') || low == '\$1' || low == '1\$' || low == '1d') return '1D';
    return null;
  }

  static String? extractQueryDenominationBucket(String query) {
    final ql = query.trim().toLowerCase();
    if (ql.isEmpty) return null;
    if (RegExp(r'\$20\b|\bdouble\s+eagle\b').hasMatch(ql)) return 'GD20';
    if (RegExp(r'\$10\b|\bten\s+dollar').hasMatch(ql)) return 'GD10';
    if (RegExp(r'\$5\b|\bhalf\s+eagle\b|\bfive\s+dollar').hasMatch(ql)) return 'GD5';
    if (RegExp(r'\$2\.50\b|\bquarter\s+eagle\b').hasMatch(ql)) return 'GD2H';
    if (RegExp(r'\bhalf\s+cent\b').hasMatch(ql)) return '0.5C';
    if (RegExp(r'\bhalf\s+dime\b').hasMatch(ql)) return 'H10C';
    if (RegExp(r'\b(?:quarter|25c|25\s*cent|atb|national\s+park\s+quarter)\b').hasMatch(ql)) return '25C';
    if (RegExp(r'\b(?:half\s+dollar|50c|50\s*cent)\b|\b(?:barber|kennedy|franklin|walker|seated|jfk)\s+half\b').hasMatch(ql)) {
      return '50C';
    }
    if (RegExp(r'\b(?:dime|10c|10\s*cent)\b').hasMatch(ql)) return '10C';
    if (RegExp(r'\b(?:nickel|nickle|5c|5\s*cent|five\s+cent)\b').hasMatch(ql)) return '5C';
    if (RegExp(r'\b(?:penny|pennies|cent|1c)\b').hasMatch(ql)) return '1C';
    if (RegExp(r'\$1\b|\b1\$\b|\bdollar\b|\bdol\b').hasMatch(ql)) return '1D';
    return null;
  }

  static bool _wholeWordMatch(String haystack, String token) {
    if (haystack == token) return true;
    final escaped = RegExp.escape(token);
    return RegExp('(?<![a-z0-9])$escaped(?![a-z0-9])').hasMatch(haystack);
  }

  bool _textContainsTerm(String normHaystack, String compactHaystack, String term) {
    final nt = normalizeQuery(term);
    if (nt.isEmpty) return false;
    if (_shortTokens.contains(nt)) {
      return _wholeWordMatch(normHaystack, nt);
    }
    if (normHaystack.contains(nt)) return true;
    final ct = nt.replaceAll(' ', '');
    if (ct.length >= 6 && compactHaystack.contains(ct)) return true;
    return false;
  }

  AliasResolutionResult resolveQuery(String? query, {String? denominationHint}) {
    final raw = (query ?? '').trim();
    final norm = normalizeQuery(raw);
    if (norm.isEmpty) {
      return AliasResolutionResult(rawQuery: raw, normalizedQuery: norm);
    }

    final queryDenomBucket = denominationHint != null
        ? denominationBucket(denominationHint)
        : extractQueryDenominationBucket(raw);

    List<AliasEntry> matched = const [];
    String? matchedTerm;

    if (_aliasIndex.containsKey(norm)) {
      matched = List<AliasEntry>.from(_aliasIndex[norm]!);
      matchedTerm = norm;
    } else {
      var bestLen = 0;
      String? bestKey;
      _aliasIndex.forEach((aliasKey, entries) {
        if (aliasKey.isEmpty) return;
        if (!_wholeWordMatch(norm, aliasKey)) return;
        if (aliasKey.length > bestLen) {
          bestLen = aliasKey.length;
          bestKey = aliasKey;
        }
      });
      if (bestKey != null) {
        matched = List<AliasEntry>.from(_aliasIndex[bestKey]!);
        matchedTerm = bestKey;
      }
    }

    if (matched.isEmpty) {
      return AliasResolutionResult(
        rawQuery: raw,
        normalizedQuery: norm,
        denominationBucket: queryDenomBucket,
      );
    }

    if (queryDenomBucket != null && matched.any((e) => e.ambiguous)) {
      final narrowed = <AliasEntry>[];
      for (final e in _entries) {
        if (e.ambiguous) continue;
        if (denominationBucket(e.denomination) != queryDenomBucket) continue;
        final eAliases = [...e.aliases, ...e.misspellings].map(normalizeQuery).toSet();
        final sharesTerm = matchedTerm != null && eAliases.any((a) => a.contains(matchedTerm!));
        final sharesSeries = matched.any((m) =>
            m.officialSeries != null &&
            e.officialSeries != null &&
            m.officialSeries!.toLowerCase() == e.officialSeries!.toLowerCase());
        if (sharesTerm || sharesSeries) {
          narrowed.add(e);
        }
      }
      if (narrowed.length == 1) {
        matched = narrowed;
      }
    }

    final excludeNacs = <String>{};
    final excludeTerms = <String>{};
    final requiredTextTerms = <String>{};
    for (final e in matched) {
      excludeNacs.addAll(e.excludeNacs);
      excludeTerms.addAll(e.excludeTerms.map((t) => t.toLowerCase()));
      requiredTextTerms.addAll(e.requiredTextTerms.map((t) => t.toLowerCase()));
    }

    final isAmbiguous = matched.any((e) => e.ambiguous) || matched.length > 1;
    if (isAmbiguous) {
      final choices = <String>[];
      for (final e in matched) {
        for (final ch in e.clarificationChoices) {
          if (!choices.contains(ch)) choices.add(ch);
        }
      }
      final seriesSet = matched
          .map((e) => e.officialSeries)
          .whereType<String>()
          .where((s) => s.isNotEmpty)
          .toSet();
      return AliasResolutionResult(
        rawQuery: raw,
        normalizedQuery: norm,
        matchedEntries: matched,
        ambiguous: true,
        clarificationChoices: choices,
        canonicalSeries: seriesSet.length == 1 ? seriesSet.first : null,
        denominationBucket: queryDenomBucket,
        excludeNacs: excludeNacs,
        excludeTerms: excludeTerms,
        requiredTextTerms: requiredTextTerms,
      );
    }

    final entry = matched.first;
    return AliasResolutionResult(
      rawQuery: raw,
      normalizedQuery: norm,
      matchedEntries: matched,
      ambiguous: false,
      canonicalDenomination: entry.denomination,
      canonicalSeries: entry.officialSeries,
      denominationBucket: queryDenomBucket,
      excludeNacs: excludeNacs,
      excludeTerms: excludeTerms,
      requiredTextTerms: requiredTextTerms,
    );
  }

  String? _itemDenomBucket(Map<String, dynamic> item) {
    final b1 = denominationBucket(item['denomination']?.toString());
    if (b1 != null) return b1;
    final b2 = denominationBucket(item['denomination_class']?.toString());
    if (b2 != null) return b2;
    final nac = item['nac_code']?.toString() ?? '';
    final parts = nac.split('.');
    if (parts.length >= 4) {
      return denominationBucket(parts[3]);
    }
    return null;
  }

  int _scoreMapItem(Map<String, dynamic> item, String normQ, AliasResolutionResult res) {
    final nac = (item['nac_code'] ?? '').toString().trim();
    if (nac.isNotEmpty && res.excludeNacs.contains(nac)) return 0;

    final title = (item['title'] ?? '').toString();
    final name = (item['name'] ?? '').toString();
    final series = (item['series'] ?? '').toString();
    final subtitle = (item['subtitle'] ?? '').toString();
    final denomStr = (item['denomination'] ?? item['denomination_class'] ?? '').toString();
    final yearStr = (item['year'] ?? item['year_display'] ?? '').toString().trim().toLowerCase();

    final officialRaw = '$title $name $series $subtitle'.trim();
    final officialNorm = normalizeQuery(officialRaw);
    final officialCompact = officialNorm.replaceAll(' ', '');
    final denomNorm = normalizeQuery(denomStr);
    final nacNorm = normalizeQuery(nac);
    final fullOfficialNorm = '$officialNorm $denomNorm $yearStr $nacNorm'.trim();
    final itemBucket = _itemDenomBucket(item);

    if (res.excludeTerms.isNotEmpty) {
      final combinedLow = '$officialRaw $denomStr $nac'.toLowerCase();
      for (final ex in res.excludeTerms) {
        if (combinedLow.contains(ex)) return 0;
      }
    }

    if (res.requiredTextTerms.isNotEmpty) {
      final combinedLow = '$officialRaw $denomStr'.toLowerCase();
      for (final req in res.requiredTextTerms) {
        if (!combinedLow.contains(req)) return 0;
      }
    }

    // Rule 2: Explicit 4-digit year token(s) in query (e.g. "Morgan dollar 1881", "1842 Liberty Seated dollar")
    final queryYears = RegExp(r'\b(1[7-9]\d{2}|20\d{2})\b')
        .allMatches(normQ)
        .map((m) => m.group(1)!)
        .toList();
    if (queryYears.isNotEmpty) {
      final yearHay = '$yearStr $officialNorm $nacNorm';
      if (!queryYears.every((yr) => yearHay.contains(yr))) {
        return 0;
      }
    }

    String? requiredBucket = res.denominationBucket;
    if (requiredBucket == null && !res.ambiguous && res.canonicalDenomination != null) {
      requiredBucket = denominationBucket(res.canonicalDenomination);
    }
    if (requiredBucket != null && itemBucket != null && itemBucket != requiredBucket) {
      return 0;
    }

    final matchedIds = res.matchedEntries.map((e) => e.canonicalId).toSet();
    final itemAliases = aliasesForNac(nac, item['search_aliases']);
    final aliasNorms = itemAliases.map(normalizeQuery).where((s) => s.isNotEmpty).toList();

    if (matchedIds.contains('AMBIGUOUS.TURBAN_HEAD') ||
        matchedIds.contains('US.GD5.CAPPED_BUST_RIGHT') ||
        matchedIds.contains('US.GD10.CAPPED_BUST_RIGHT') ||
        matchedIds.contains('US.GD2H.CAPPED_BUST_RIGHT')) {
      final isCbrOfficial = officialNorm.contains('capped bust right');
      final isCbrAlias = aliasNorms.any(
        (a) => a == 'turban head' || a == 'capped bust to right' || a == 'capped bust right',
      );
      if (!isCbrOfficial && !isCbrAlias) return 0;
      if (requiredBucket != null && itemBucket != requiredBucket) return 0;
      return isCbrOfficial ? 100 : 30;
    }

    // Tier 1 (100): Direct official title / name / series match
    if (_textContainsTerm(officialNorm, officialCompact, normQ)) {
      return 100;
    }

    // Check resolved canonical entries
    for (final entry in res.matchedEntries) {
      final entryBucket = denominationBucket(entry.denomination);
      if (entryBucket != null && itemBucket != null && itemBucket != entryBucket) {
        continue;
      }
      final seriesTerms = <String>[
        ...entry.matchSeriesTerms,
        if (entry.officialSeries != null) entry.officialSeries!,
      ];
      for (final st in seriesTerms) {
        if (_textContainsTerm(officialNorm, officialCompact, st)) {
          if (entry.canonicalId == 'US.5C.JEFFERSON_WAR_NICKEL') {
            final yr = item['year'] is int ? item['year'] as int : int.tryParse(yearStr);
            final isWarYr = yr != null && yr >= 1942 && yr <= 1945;
            final compLow = (item['composition'] ?? '').toString().toLowerCase();
            if (!isWarYr && !officialNorm.contains('war') && !compLow.contains('35%')) {
              continue;
            }
          }
          if (entry.canonicalId == 'US.1C.LINCOLN_STEEL') {
            final yr = item['year'] is int ? item['year'] as int : int.tryParse(yearStr);
            final compLow = (item['composition'] ?? '').toString().toLowerCase();
            if (yr != 1943 && !officialNorm.contains('steel') && !compLow.contains('steel')) {
              continue;
            }
          }
          return 30;
        }
      }
      if (entry.ambiguous) {
        for (final ca in entry.aliases) {
          if (_textContainsTerm(officialNorm, officialCompact, ca)) {
            return officialNorm.contains(normQ) ? 100 : 60;
          }
        }
      }
    }

    // Tier 2 (60): Official multi-token match
    final tokens = normQ.split(' ').where((t) => t.isNotEmpty).toList();
    if (tokens.length > 1) {
      final fullCompact = fullOfficialNorm.replaceAll(' ', '');
      if (tokens.every((t) => _textContainsTerm(fullOfficialNorm, fullCompact, t))) {
        return 60;
      }
    } else if (tokens.length == 1 && !_shortTokens.contains(tokens.first)) {
      if (nacNorm.contains(tokens.first) || yearStr == tokens.first) {
        return 60;
      }
    }

    // Tier 3 (30): Item search_aliases match (strictly ranked below official matches)
    if (aliasNorms.isNotEmpty) {
      for (final an in aliasNorms) {
        if (_shortTokens.contains(normQ)) {
          if (_wholeWordMatch(an, normQ)) return 30;
        } else if (normQ == an || an.contains(normQ)) {
          return 30;
        }
      }
      for (final entry in res.matchedEntries) {
        for (final ca in entry.aliases) {
          final caNorm = normalizeQuery(ca);
          if (caNorm.isNotEmpty && aliasNorms.any((an) => an == caNorm || an.contains(caNorm))) {
            return 30;
          }
        }
      }
    }

    return 0;
  }

  /// Search catalog map records with Rules 2, 3, 4, 5 enforced.
  CatalogMapSearchResult searchCatalogMaps(
    List<Map<String, dynamic>> items,
    String? query,
  ) {
    final rawQ = (query ?? '').trim();
    final res = resolveQuery(rawQ);
    if (rawQ.isEmpty) {
      return CatalogMapSearchResult(items: List<Map<String, dynamic>>.from(items), resolution: res);
    }

    final bestByNac = <String, (int, int, Map<String, dynamic>)>{};
    final noNac = <(int, int, Map<String, dynamic>)>[];

    for (var i = 0; i < items.length; i++) {
      final it = items[i];
      final score = _scoreMapItem(it, res.normalizedQuery, res);
      if (score <= 0) continue;
      final nac = (it['nac_code'] ?? '').toString().trim();
      if (nac.isNotEmpty) {
        final prev = bestByNac[nac];
        if (prev == null || score > prev.$1) {
          bestByNac[nac] = (score, i, it);
        }
      } else {
        noNac.add((score, i, it));
      }
    }

    final scored = [...bestByNac.values, ...noNac];
    scored.sort((a, b) {
      final cmp = b.$1.compareTo(a.$1);
      return cmp != 0 ? cmp : a.$2.compareTo(b.$2);
    });

    return CatalogMapSearchResult(
      items: scored.map((e) => e.$3).toList(),
      resolution: res,
    );
  }

  /// Collection Separation Guard (Gemini Review Non-Blocking Note #1):
  /// Returns true ONLY for `users/{uid}/coins` records. Banknotes (`currency`),
  /// medals, tokens, bullion bars, exonumia, and `world_items` return false so
  /// coin-series aliases NEVER cross-contaminate non-coin collections or valuation math.
  static bool isCoinCollectionRecord(Map<String, dynamic> data) {
    final col = (data['collection'] ?? data['target_collection'] ?? '').toString().trim().toLowerCase();
    if (col == 'currency' || col == 'world_items' || col == 'banknotes') {
      return false;
    }
    final kind = (data['kind'] ?? '').toString().trim().toUpperCase();
    if (kind == 'BN' || kind == 'MD' || kind == 'TK' || kind == 'ST') {
      return false;
    }
    final itemType = (data['item_type'] ?? data['Item Type'] ?? data['type'] ?? '').toString().trim().toLowerCase();
    const nonCoinTypes = {
      'banknote',
      'paper_currency',
      'paper currency',
      'currency',
      'note',
      'medal',
      'token',
      'bar',
      'bullion_bar',
      'exonumia',
      'stamp',
      'supply',
      'world_item',
    };
    if (nonCoinTypes.contains(itemType)) return false;
    if (itemType.contains('banknote') || itemType.contains('paper') || itemType.contains('currency')) {
      return false;
    }
    return true;
  }

  /// Match a My Collection row against a collector query.
  /// Enforces Collection Separation Guard: coin nickname expansion runs ONLY on coin rows
  /// (`users/{uid}/coins`), never on `currency` (banknotes) or `world_items` (medals/tokens/bars).
  bool matchesCollectionRow(
    Map<String, dynamic> m,
    String rawQuery,
    List<String> searchableKeys,
  ) {
    final trimmed = rawQuery.trim();
    if (trimmed.isEmpty) return true;
    final lowerQ = trimmed.toLowerCase();

    // 1. Direct literal substring match across row fields (applies to all items)
    for (final k in searchableKeys) {
      final val = m[k]?.toString().toLowerCase() ?? '';
      if (val.contains(lowerQ)) return true;
    }

    // 2. Collection Separation Guard: NEVER apply coin nickname/denomination expansion to banknotes/world_items
    if (!isCoinCollectionRecord(m)) {
      return false;
    }

    // 3. Generated formal denomination colloquial match (from shared bundle)
    final denomCanonical = _denominationColloquials[lowerQ];
    if (denomCanonical != null) {
      final denomVal = (m['Denomination'] ?? m['denomination'] ?? '').toString().toLowerCase();
      if (denomVal.contains(denomCanonical.toLowerCase())) {
        return true;
      }
    }

    // 4. Shared collector alias resolver match (Rule 2 + Rule 3: respects denom + series)
    final normalizedRow = <String, dynamic>{
      'nac_code': m['nac_code'] ?? '',
      'title': m['Theme/Subject'] ?? m['theme_subject'] ?? '',
      'name': '${m['Year'] ?? m['year'] ?? ''} ${m['Program/Series'] ?? m['program_series'] ?? ''} ${m['Theme/Subject'] ?? m['theme_subject'] ?? ''}'.trim(),
      'series': m['Program/Series'] ?? m['program_series'] ?? '',
      'denomination': m['Denomination'] ?? m['denomination'] ?? '',
      'year': m['Year'] ?? m['year'],
      'composition': m['Metal Content'] ?? m['metal_content'] ?? '',
      'search_aliases': m['search_aliases'],
    };
    final res = resolveQuery(trimmed);
    if (res.matchedEntries.isEmpty) return false;
    return _scoreMapItem(normalizedRow, res.normalizedQuery, res) > 0;
  }
}
