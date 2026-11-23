/// Numista.AI Canonical US Mint Denominations (GI-NOM-01)
/// Authoritative client-side constants for formal US Mint nomenclature.
///
/// Colloquial mappings are generated from the single shared registry
/// (`numista_backend/data/collector_search_aliases.json`) via
/// `tools/catalog/build_public_catalog.py` (Coin Nicknames Plan v1.1 §2 & Rule 1).
library;

import 'generated_collector_aliases.dart';

class DenominationCanon {
  static const String cent          = 'Cent';
  static const String fiveCents     = 'Five Cents';
  static const String dime          = 'Dime';
  static const String quarterDollar = 'Quarter Dollar';
  static const String halfDollar    = 'Half Dollar';
  static const String dollar        = 'Dollar';

  /// Primary active US circulating denominations
  static const List<String> usCirculating = [
    cent,
    fiveCents,
    dime,
    quarterDollar,
    halfDollar,
    dollar,
  ];

  /// Colloquial -> Canonical mapping dictionary (auto-generated from shared registry; never hand-edited)
  static const Map<String, String> colloquialMap = kGeneratedDenominationColloquials;

  static const Set<String> _usCountryNames = {
    '',
    'us',
    'usa',
    'u.s.',
    'u.s.a.',
    'united states',
    'united states of america',
    'united states mint',
  };

  /// Normalizes a raw string to canonical form if recognized as US denomination.
  /// Guards banknotes and non-US coins (returns trimmed original unchanged).
  static String normalize(
    String? raw, {
    String? country,
    String? itemType,
    bool? isForeign,
  }) {
    if (raw == null) return '';
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';

    // Guard 1: Paper currency / banknotes
    final itemLower = (itemType ?? '').trim().toLowerCase();
    if (itemLower.contains('paper') || itemLower == 'banknote' || itemLower == 'currency') {
      return trimmed;
    }
    if (RegExp(r'^\$[2-9]\d*(\.\d+)?$').hasMatch(trimmed) ||
        RegExp(r'^\$1\d+(\.\d+)?$').hasMatch(trimmed)) {
      return trimmed;
    }

    // Guard 2: Explicit non-US coin
    if (isForeign == true) return trimmed;
    if (country != null) {
      final cLower = country.trim().toLowerCase();
      if (cLower.isNotEmpty && !_usCountryNames.contains(cLower)) {
        return trimmed;
      }
    }

    // Strip parenthetical suffixes like (25C) and collapse spaces before ¢/₵ ('.25 ₵' -> '.25₵')
    var clean = trimmed
        .replaceAll(RegExp(r'\s*\(\s*\d+\s*[c¢₵\w\s]*\)', caseSensitive: false), '')
        .replaceAllMapped(RegExp(r'\s+([¢₵])'), (m) => m.group(1)!)
        .trim();
    final lower = clean.toLowerCase();

    if (lower == 'quarter dollar dollar') return quarterDollar;
    if (lower == 'dollar dollar') return dollar;
    if (lower == 'cent cent') return cent;

    return colloquialMap[lower] ?? trimmed;
  }

  /// Autocomplete suggestions for 60+ collectors entering denominations.
  /// e.g. "penn" -> ["Cent (Penny)"], "quart" -> ["Quarter Dollar (Quarter)"]
  static List<String> getSuggestions(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return usCirculating;

    final results = <String>{};
    for (final formal in usCirculating) {
      if (formal.toLowerCase().contains(q)) {
        results.add(formal);
      }
    }

    colloquialMap.forEach((alias, formal) {
      if (alias.contains(q) && !results.contains(formal)) {
        results.add('$formal ($alias)');
      }
    });

    return results.toList();
  }
}
