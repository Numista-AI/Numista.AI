import '../models/inventory_container_model.dart';

class ParsedQuickAddQuery {
  final String itemKind; // 'coin' | 'currency'
  final String year;
  final String mintMark;
  final String denomination;
  final String seriesOrDescription;
  final String rawQuery;

  const ParsedQuickAddQuery({
    required this.itemKind,
    required this.year,
    required this.mintMark,
    required this.denomination,
    required this.seriesOrDescription,
    required this.rawQuery,
  });
}

class InventorySearchParser {
  static final RegExp _currencyKeywordRe = RegExp(
    r'\b(silver\s+cert(?:ificate)?|gold\s+cert(?:ificate)?|federal\s+reserve|reserve\s+note|legal\s+tender|national\s+bank|bank\s+note|banknote|currency|star\s+note|fractional|confederate|mpc|bill|note)\b',
    caseSensitive: false,
  );

  static final RegExp _yearRe = RegExp(r'\b(1[789]\d{2}|20\d{2})\b');

  // Supports "1899 Morgan Dollar CC", "1921 Peace Dollar S", "1878-S Quarter"
  // without matching letters embedded inside words like "Dollar" or "Silver".
  static final RegExp _hyphenMintRe = RegExp(
    r'\b(?:1[789]\d{2}|20\d{2})[-/](CC|S|D|O|W|P)\b',
    caseSensitive: false,
  );
  static final RegExp _standaloneMintRe = RegExp(
    r'(?:^|\s)(CC|S|D|O|W|P)(?=\s|$)',
    caseSensitive: false,
  );

  static final RegExp _dollarDenomRe = RegExp(r'\$(\d+(?:\.\d+)?)');

  static const List<String> _wordDenominations = [
    'Double Eagle',
    'Half Eagle',
    'Quarter Eagle',
    'Half Dollar',
    'Trade Dollar',
    'Dollar',
    'Quarter',
    'Twenty Cent',
    'Dime',
    'Half Dime',
    'Nickel',
    'Three Cent',
    'Two Cent',
    'Half Cent',
    'Cent',
    'Penny',
    'Eagle',
  ];

  static ParsedQuickAddQuery parse(String query) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      return const ParsedQuickAddQuery(
        itemKind: 'coin',
        year: '',
        mintMark: '',
        denomination: '',
        seriesOrDescription: '',
        rawQuery: '',
      );
    }

    final isCurrency = _currencyKeywordRe.hasMatch(trimmed);
    final itemKind = isCurrency ? 'currency' : 'coin';

    var working = trimmed;

    var year = '';
    final ymMatch = _hyphenMintRe.firstMatch(working);
    var mint = '';
    if (!isCurrency && ymMatch != null) {
      mint = ymMatch.group(1)!.toUpperCase();
      final full = ymMatch.group(0)!;
      year = full.substring(0, 4);
      working = working.replaceFirst(full, ' ');
    } else {
      final yMatch = _yearRe.firstMatch(working);
      if (yMatch != null) {
        year = yMatch.group(1)!;
        working = working.replaceFirst(yMatch.group(0)!, ' ');
      }
      if (!isCurrency) {
        // Check from end of string so trailing mint marks ("1921 Peace Dollar S") win cleanly.
        final matches = _standaloneMintRe.allMatches(working).toList();
        if (matches.isNotEmpty) {
          final last = matches.last;
          mint = last.group(1)!.toUpperCase();
          working = working.replaceRange(last.start, last.end, ' ');
        }
      }
    }

    var denomination = '';
    final dollarMatch = _dollarDenomRe.firstMatch(working);
    if (dollarMatch != null) {
      denomination = '\$${dollarMatch.group(1)}';
    } else if (!isCurrency) {
      for (final d in _wordDenominations) {
        final dRe = RegExp('\\b${RegExp.escape(d)}\\b', caseSensitive: false);
        if (dRe.hasMatch(working)) {
          denomination = d;
          break;
        }
      }
    }

    final seriesOrDescription =
        working.replaceAll(RegExp(r'\s+'), ' ').trim();

    return ParsedQuickAddQuery(
      itemKind: itemKind,
      year: year,
      mintMark: mint,
      denomination: denomination,
      seriesOrDescription:
          seriesOrDescription.isEmpty ? trimmed : seriesOrDescription,
      rawQuery: trimmed,
    );
  }

  static String buildHaystack(Map<String, dynamic> data) =>
      InventoryItemRecord.buildHaystack(data);

  static List<InventoryItemRecord> filterAndSort(
    List<InventoryItemRecord> items, {
    String query = '',
    String filterMode = 'All', // 'All' | 'Un-inventoried' | 'Inventoried' | 'Coins' | 'Currency' | 'World' | 'In Active Container' | 'Needs Valuation/Photo'
    String? activeContainerId,
  }) {
    final tokens = query
        .toLowerCase()
        .trim()
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .toList();
    final normTokens = tokens
        .map(InventoryItemRecord.normalizeSearchToken)
        .toList(growable: false);

    final results = <InventoryItemRecord>[];
    for (final item in items) {
      if (item.isVoided) continue;

      switch (filterMode) {
        case 'Un-inventoried':
          if (item.inventoried) continue;
        case 'Inventoried':
          if (!item.inventoried) continue;
        case 'Coins':
          if (item.collection != 'coins') continue;
        case 'Currency':
          if (item.collection != 'currency') continue;
        case 'World':
          if (item.collection != 'world_items') continue;
        case 'In Active Container':
          if (activeContainerId == null ||
              item.containerId != activeContainerId) {
            continue;
          }
        case 'Needs Valuation/Photo':
          if (!item.needsValuation && !item.needsPhoto) continue;
        default:
          break;
      }

      if (tokens.isNotEmpty) {
        final nh = item.normHaystack.isNotEmpty
            ? item.normHaystack
            : InventoryItemRecord.normalizeSearchToken(item.haystack);
        var allMatch = true;
        for (var i = 0; i < tokens.length; i++) {
          final token = tokens[i];
          if (!item.haystack.contains(token)) {
            final normToken = normTokens[i];
            if (normToken.isEmpty || !nh.contains(normToken)) {
              allMatch = false;
              break;
            }
          }
        }
        if (!allMatch) continue;
      }

      results.add(item);
    }

    // Sort un-inventoried first, read-only sold/pending after active un-inventoried,
    // and preserve deterministic alphabetical tie-breaker.
    results.sort((a, b) {
      if (a.inventoried != b.inventoried) {
        return a.inventoried ? 1 : -1;
      }
      if (a.isReadOnly != b.isReadOnly) {
        return a.isReadOnly ? 1 : -1;
      }
      return a.title.compareTo(b.title);
    });

    return results;
  }
}
