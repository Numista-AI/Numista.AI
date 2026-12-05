// melt_value_service.dart
//
// Standardized Valuation Service for Numista.AI
// Calculates real-time face value and melt value for coins:
//   - Field precedence: Uses explicit numeric fields (denomination_numeric, troy_oz_pure_metal) when available
//   - Fallback normalization: Normalizes truncated/dirty strings ("Five Dollars (Hal..." -> $5.00)
//   - Spot price resilience: Live spot prices with cached fallback and offline indicator support

class MeltValueService {
  // ── Silver (Ag) troy oz per coin by denomination ───────────────────────────
  static const _ag90 = {
    'half dime':   0.03617,   // Nominal 1.25g (1853+ 1.24g) × 90% ÷ 31.1035
    'dime':        0.07234,   // 2.5g × 90% = 2.25g Ag ÷ 31.1035
    'quarter':     0.18084,   // 6.25g × 90% = 5.625g Ag ÷ 31.1035
    'half':        0.36169,   // 12.5g × 90% = 11.25g Ag ÷ 31.1035
    'half dollar': 0.36169,
    'dollar':      0.77344,   // Morgan / Peace: 26.73g × 90% ÷ 31.1035
  };

  static const _ag40 = {
    'half':        0.14792,
    'half dollar': 0.14792,
  };

  static const _ag35 = {
    'nickel': 0.05626,
  };

  static const double _silverEagleOz = 1.0;

  // ── Gold (Au) troy oz per coin by face value ───────────────────────────────
  static final _au90ByFaceValue = {
    1.0:  0.04837,   // $1 gold piece
    2.5:  0.12094,   // Quarter Eagle
    3.0:  0.14513,   // $3 gold piece
    5.0:  0.24188,   // Half Eagle
    10.0: 0.48375,   // Eagle
    20.0: 0.96750,   // Double Eagle
  };

  static final _au9167ByFaceValue = {
    5.0:  0.10,
    10.0: 0.25,
    25.0: 0.50,
    50.0: 1.00,
  };

  static const double _buffaloAuOz = 1.0;

  // ── Platinum (Pt) troy oz by face value: American Platinum Eagle (SILVER-EAGLE-MELT) ──
  static final _ptEagleOzByFaceValue = {
    100.0: 1.0,
    50.0:  0.5,
    25.0:  0.25,
    10.0:  0.1,
  };

  // ── Metal decision helpers (SILVER-EAGLE-MELT) ─────────────────────────────
  // The metal comes from the composition text, never from the word 'eagle'.
  static final _platingRe   = RegExp(r'\b(gold|silver|platinum|palladium)[\s-]*(plated|plate|gilt|gilded)\b');
  static final _metalWordRe = RegExp(r'\b(gold|silver|platinum|palladium)\b');
  static final _baseWordRe  = RegExp(r'\b(copper|nickel|cupro|cupronickel|zinc|brass|bronze|steel|aluminum|aluminium|manganese|clad|tin|billon)\b');
  static final _eagleWordRe = RegExp(r'\beagle\b');

  /// 'gold' | 'silver' | 'platinum' | 'palladium', or null when unknown or base metal.
  /// Never guesses gold: a bare 'eagle' counts as gold only for a pre-1934 $10 Eagle with a known year.
  static String? metalOf({
    required String metalContent,
    String denomination = '',
    String programSeries = '',
    String themeSubject = '',
    Map<String, dynamic>? coinData,
  }) {
    final rawMc = metalContent.trim().toLowerCase().replaceAll(_platingRe, ' ');
    // Base-metal nickel alloys ("nickel silver" / "german silver") contain zero silver.
    if (rawMc.contains('nickel silver') || rawMc.contains('german silver')) {
      return null;
    }
    // Normalize common metal typos at read time as defense-in-depth (e.g. "Silve" -> "silver").
    final mc = rawMc
        .replaceAll(RegExp(r'\b(silve|sliver|silvr|siver)\b'), 'silver')
        .replaceAll(RegExp(r'\b(platnium|platnum)\b'), 'platinum');
    final named = _metalWordRe.firstMatch(mc);
    if (named != null) return named.group(1);   // composition names a precious metal (first one wins)
    if (_baseWordRe.hasMatch(mc)) return null;   // composition says base metal
    // No usable composition (empty, 'Pending', 'Composition', ...): unambiguous names only.
    final denom = denomination.trim().toLowerCase();
    final t = '$mc $denom ${programSeries.trim().toLowerCase()} ${themeSubject.trim().toLowerCase()}'
        .replaceAll(_platingRe, ' ');
    if (t.contains('platinum eagle')) return 'platinum';
    if (t.contains('palladium eagle')) return 'palladium';
    if (t.contains('silver eagle')) return 'silver';
    final words = _metalWordRe.allMatches(t).map((m) => m.group(1)!).toSet();
    if (words.length == 1) return words.first;
    if (words.length > 1) return null;           // names two metals: ambiguous, no guess
    if (t.contains('double eagle') || t.contains('half eagle') || t.contains('quarter eagle')) return 'gold';
    if (t.contains('peace dollar') || t.contains('morgan')) return 'silver';
    if (_isClassicTenDollarEagle(t, denom, coinData)) return 'gold';
    return null;
  }

  static bool _isClassicTenDollarEagle(String t, String denom, Map<String, dynamic>? coinData) {
    if (!_eagleWordRe.hasMatch(t) || t.contains('american eagle') || t.contains('flying eagle')) return false;
    if (parseFaceValue(denom) != 10.0) return false;
    final rawYear = (coinData?['Year'] ?? coinData?['year'])?.toString() ?? '';
    final m = RegExp(r'\b(1\d{3}|20\d{2})\b').firstMatch(rawYear);
    final year = m != null ? int.tryParse(m.group(1)!) : int.tryParse(rawYear.replaceAll(RegExp(r'\.0$'), '').trim());
    return year != null && year >= 1795 && year <= 1933;   // US $10 gold Eagle mintage years
  }

  // ── Unified Face Value Parser ──────────────────────────────────────────────
  /// Parses denomination string to numerical USD value.
  /// Pre-processes dirty strings by stripping parenthetical notes and ellipses.
  /// Evaluates multi-word terms before generic single tokens.
  static double parseFaceValue(String rawDenom, {int qty = 1}) {
    final count = qty > 0 ? qty : 1;
    if (rawDenom.trim().isEmpty) return 0.0;

    // Normalization pipeline: lowercase, collapse whitespace, strip parenthetical & ellipses
    String s = rawDenom.toLowerCase().trim();

    // Multi-coin set detection BEFORE stripping parenthetical notes
    int setMultiplier = 1;
    final setMatch = RegExp(
      r'\(?(\d+|two|three|four|five)[- ]coin set\)?',
      caseSensitive: false,
    ).firstMatch(s);

    if (setMatch != null) {
      final token = setMatch.group(1)!.toLowerCase();
      switch (token) {
        case '2':
        case 'two':
          setMultiplier = 2;
          break;
        case '3':
        case 'three':
          setMultiplier = 3;
          break;
        case '4':
        case 'four':
          setMultiplier = 4;
          break;
        case '5':
        case 'five':
          setMultiplier = 5;
          break;
        default:
          setMultiplier = int.tryParse(token) ?? 1;
      }
    } else if (RegExp(r'\bset\b', caseSensitive: false).hasMatch(s) && !s.contains('offset')) {
      // Indeterminate multi-coin / collector set without specific count -> No face value chip (0.0)
      return 0.0;
    }

    s = s.replaceAll(RegExp(r'\(.*?\)'), '').trim();
    s = s.replaceAll(RegExp(r'\.{2,}'), '').trim();
    s = s.replaceAll('\u00bd', ' 1/2');
    s = s.replaceAll(RegExp(r'\s+'), ' ').trim();

    // Guard non-legal-tender blanks/tokens (word-boundary so "around" is never blocked),
    // non-USD units (word-boundary so "mint mark" is never blocked),
    // and multi-denomination sets/ranges ('$100/$50/$25/$10', '$1, $2, $5, $10', '3c-50c').
    final nonLegalTenderRe = RegExp(
      r'\b(medal|medallion|token|exonumia|round|rounds|ingot|bar|bars|replica|fantasy|planchet|stamp|supply|album|folder|capsule|slab)\b',
      caseSensitive: false,
    );
    final foreignUnitRe = RegExp(
      r'\b(centimes?|centavos?|centesimi?|euros?|pesos?|francs?|yen|yuan|rubles?|roubles?|rupees?|shillings?|pence|pounds?|kroner?|kronor|koruna|guilders?|florins?|dirhams?|dinars?|rials?|riyals?|won|baht|rand|shekels?|zloty|forint|drachma|lira|lire|escudo|peseta|reichsmark|deutsche\s*mark|markka|pfennig|kreuzer|thaler|taler|groschen|candareens?)\b',
      caseSensitive: false,
    );
    if (nonLegalTenderRe.hasMatch(s) ||
        foreignUnitRe.hasMatch(s) ||
        RegExp(r'\$\d[\d,]*(?:\.\d+)?\s*(?:/\s*\$?|,\s*\$)\s*\d').hasMatch(s) ||
        RegExp(r'\d\s*(?:\u00a2|c|cents?)?\s*[\u2013\-]\s*\d').hasMatch(s)) {
      return 0.0;
    }

    double value = 0.0;

    // 0. Leading/explicit numeric & fractional patterns (including '$50', '$100', '25 cent', '2 1/2 Dollars', 'G$2 1/2')
    final fracDollarMatch = RegExp(r'(?:g?\$|\b)\s*(\d+)\s+1/2(?:\s*dollars?)?\b').firstMatch(s);
    final symDollarMatch = RegExp(r'\$\s*(\d[\d,]*(?:\.\d+)?)\b').firstMatch(s);
    final leadDollarMatch = RegExp(r'^\$?\s*(\d[\d,]*(?:\.\d+)?)\s*(?:dollars?|\$)$').firstMatch(s);
    final centMatch = RegExp(r'\b(\d+(?:\.\d+)?)\s*(?:cents?|c|\u00a2)\b').firstMatch(s);

    if (fracDollarMatch != null) {
      value = (double.tryParse(fracDollarMatch.group(1)!) ?? 0.0) + 0.5;
    } else if (symDollarMatch != null) {
      value = double.tryParse(symDollarMatch.group(1)!.replaceAll(',', '')) ?? 0.0;
    } else if (leadDollarMatch != null) {
      value = double.tryParse(leadDollarMatch.group(1)!.replaceAll(',', '')) ?? 0.0;
    }

    // 1. Multi-word named gold/high denominations BEFORE generic 'quarter'/'eagle'/'dollar'
    else if (RegExp(r'\bquarter\s+eagle\b').hasMatch(s) || RegExp(r'\btwo\s+and\s+a\s+half\s+dollars?\b').hasMatch(s)) { value = 2.50; }
    else if (RegExp(r'\bdouble\s+eagle\b').hasMatch(s) || RegExp(r'\btwenty\s+dollars?\b').hasMatch(s)) { value = 20.00; }
    else if (RegExp(r'\bhalf\s+eagle\b').hasMatch(s) || RegExp(r'\bfive\s+dollars?\b').hasMatch(s)) { value = 5.00; }
    else if (RegExp(r'\bten\s+thousand\s+dollars?\b').hasMatch(s)) { value = 10000.00; }
    else if (RegExp(r'\b(?:one\s+)?thousand\s+dollars?\b').hasMatch(s)) { value = 1000.00; }
    else if (RegExp(r'\bfive\s+hundred\s+dollars?\b').hasMatch(s)) { value = 500.00; }
    else if (RegExp(r'\b(?:one\s+)?hundred\s+dollars?\b').hasMatch(s)) { value = 100.00; }
    else if (RegExp(r'\bfifty\s+dollars?\b').hasMatch(s)) { value = 50.00; }
    else if (RegExp(r'\bforty\s+dollars?\b').hasMatch(s)) { value = 40.00; }
    else if (RegExp(r'\btwenty[\s-]+five\s+dollars?\b').hasMatch(s)) { value = 25.00; }
    else if (RegExp(r'\bten\s+dollars?\b').hasMatch(s) || (RegExp(r'\beagle\b').hasMatch(s) && !s.contains('half') && !s.contains('quarter') && !s.contains('silver') && !s.contains('flying') && !s.contains('american'))) { value = 10.00; }
    else if (RegExp(r'\bfour\s+dollars?\b|\bstella\b').hasMatch(s)) { value = 4.00; }
    else if (RegExp(r'\bthree\s+dollars?\b').hasMatch(s)) { value = 3.00; }
    else if (RegExp(r'\btwo\s+dollars?\b').hasMatch(s)) { value = 2.00; }

    // 2. Explicit numeric cents (e.g. '25 cent', '25c', '50 cents')
    else if (centMatch != null) {
      value = (double.tryParse(centMatch.group(1)!) ?? 0.0) / 100.0;
    }

    // 3. Sub-Dollar & Standard Silver/Base Denominations (hyphen-safe longest-match order)
    else if (RegExp(r'\bhalf[\s-]+cent\b').hasMatch(s)) { value = 0.005; }
    else if (RegExp(r'\btwo[\s-]+cents?\b').hasMatch(s)) { value = 0.02; }
    else if (RegExp(r'\bthree[\s-]+cents?\b').hasMatch(s)) { value = 0.03; }
    else if (RegExp(r'\b(?:twenty[\s-]+five[\s-]+cents?|quarter\s+dollar|quarter)\b').hasMatch(s)) { value = 0.25; }
    else if (RegExp(r'\btwenty[\s-]+cents?\b').hasMatch(s)) { value = 0.20; }
    else if (RegExp(r'\b(?:fifty[\s-]+cents?|half\s+dollar|1/2\s+dollars?)\b').hasMatch(s)) { value = 0.50; }
    else if (RegExp(r'\bhalf[\s-]+dime\b').hasMatch(s)) { value = 0.05; }
    else if (RegExp(r'\b(?:ten[\s-]+cents?|dime)\b').hasMatch(s)) { value = 0.10; }
    else if (RegExp(r'\b(?:(?<!twenty[\s-])five[\s-]+cents?|nickel)\b').hasMatch(s)) { value = 0.05; }
    else if (RegExp(r'\b(?:(?:one[\s-]+|small\s+|large\s+)?cent|penny)\b').hasMatch(s)) { value = 0.01; }
    else if (RegExp(r'\b(\d[\d,]*(?:\.\d+)?)\s*dollars?\b').hasMatch(s)) {
      final m = RegExp(r'\b(\d[\d,]*(?:\.\d+)?)\s*dollars?\b').firstMatch(s)!;
      value = double.tryParse(m.group(1)!.replaceAll(',', '')) ?? 0.0;
    }
    else if (RegExp(r'\bdollar\b').hasMatch(s)) { value = 1.00; }

    // 4. Fallback: plain numeric parse
    else {
      final match = RegExp(r'\b\d+(?:\.\d+)?\b').firstMatch(s);
      if (match != null) {
        final parsed = double.tryParse(match.group(0)!) ?? 0.0;
        value = parsed <= 1000.0 ? parsed : 0.0;
      }
    }

    return value * count * setMultiplier;
  }

  // ── Public Melt Value Calculation API ──────────────────────────────────────
  /// Returns melt value in USD, or null for base-metal / non-precious coins.
  static double? compute({
    required String metalContent,
    required String denomination,
    required Map<String, double> spotPrices,
    String programSeries = '',
    String themeSubject = '',
    int qty = 1,
    Map<String, dynamic>? coinData,
  }) {
    final count = qty > 0 ? qty : 1;
    final ag = spotPrices['Silver'] ?? 0.0;
    final au = spotPrices['Gold']   ?? 0.0;

    if (ag == 0.0 && au == 0.0) return null;

    // Field Precedence: Check if backend numeric troy oz field is present
    if (coinData != null) {
      final ozNum = (coinData['troy_oz_pure_metal'] as num?)?.toDouble();
      final isGold = coinData['is_gold'] == true;
      final isSilver = coinData['is_silver'] == true;
      if (ozNum != null && ozNum > 0.0) {
        if (isGold && au > 0) return au * ozNum * count;
        if (isSilver && ag > 0) return ag * ozNum * count;
      }
    }

    final mc     = metalContent.trim().toLowerCase();
    final denom  = denomination.trim().toLowerCase();
    final series = programSeries.trim().toLowerCase();
    final theme  = themeSubject.trim().toLowerCase();
    final combined = '$mc $denom $series $theme';

    // ── Metal decision (SILVER-EAGLE-MELT): composition first, never the word 'eagle' ──
    final metal = metalOf(
      metalContent: metalContent,
      denomination: denomination,
      programSeries: programSeries,
      themeSubject: themeSubject,
      coinData: coinData,
    );
    if (metal == null || metal == 'palladium') return null;   // unknown or unsupported: show N/A, never a gold guess

    // ── Platinum (American Platinum Eagle sizes only) ───────────────────────
    if (metal == 'platinum') {
      final pt = spotPrices['Platinum'] ?? 0.0;
      final oz = _ptEagleOzByFaceValue[parseFaceValue(denom)];
      if (pt <= 0 || oz == null) return null;
      return pt * oz * count;
    }

    // ── Gold Detection ──────────────────────────────────────────────────────
    if (metal == 'gold') {
      final classicName = combined.contains('indian head gold') || combined.contains('pre-1933') || combined.contains('saint-gaudens') || combined.contains('liberty head');
      if (combined.contains('99.99') || combined.contains('buffalo')) {
        return au * _buffaloAuOz * count;
      }
      if (combined.contains('91.67') || combined.contains('american eagle') || combined.contains('american gold eagle') ||
          ('$denom $series $theme'.contains('gold eagle') && !classicName && !combined.contains('90%'))) {
        final fv = parseFaceValue(denom);
        final oz = _au9167ByFaceValue[fv] ?? 1.0;
        return au * oz * count;
      }
      if (combined.contains('90%') || classicName || combined.contains('eagle')) {
        final fv = parseFaceValue(denom);
        final oz = _au90ByFaceValue[fv] ?? 0.24188;
        return au * oz * count;
      }
      if (au > 0) return au * 0.24188 * count;
    }

    // ── Silver Detection ────────────────────────────────────────────────────
    if (metal == 'silver') {
      if (combined.contains('silver eagle') || combined.contains('american eagle') || combined.contains('99.9') || combined.contains('.999') || combined.contains('fine silver')) {
        return ag * _silverEagleOz * count;
      }
      if (combined.contains('90%') || combined.contains('half dime') || combined.contains('half-dime') || combined.contains('morgan') || combined.contains('peace') || combined.contains('barber') || combined.contains('walking liberty') || combined.contains('standing liberty') || combined.contains('mercury')) {
        final fv = parseFaceValue(denom);
        final isDollar = fv == 1.00 || combined.contains('dollar') || combined.contains('morgan') || combined.contains('peace');
        final oz = _matchDenom(_ag90, denom) ?? (isDollar ? 0.77344 : null);
        if (oz != null) return ag * oz * count;
        return null;
      }
      if (combined.contains('40%')) {
        final oz = _matchDenom(_ag40, denom) ?? 0.14792;
        return ag * oz * count;
      }
      if (combined.contains('35%') || ((combined.contains('war nickel') || combined.contains('wartime')) && parseFaceValue(denom) == 0.05)) {
        final oz = _matchDenom(_ag35, denom) ?? 0.05626;
        return ag * oz * count;
      }
      if (ag > 0) {
        final fv = parseFaceValue(denom);
        // N4: Route 5-cent wartime/war nickels without "35%" text to 35% war nickel weight
        if (fv == 0.05 && (combined.contains('nickel') || combined.contains('wartime') || (combined.contains('war') && !combined.contains('award') && !combined.contains('howard') && !combined.contains('edward')) || combined.contains('manganese'))) {
          return ag * 0.05626 * count;
        }
        final isDollar = fv == 1.00 || combined.contains('dollar') || combined.contains('morgan') || combined.contains('peace');
        final oz = _matchDenom(_ag90, denom) ?? (isDollar ? 0.77344 : null);
        if (oz != null) return ag * oz * count;
        return null;
      }
    }

    return null;
  }

  /// Formatted melt value string. Returns 'N/A' for non-precious coins.
  static String format({
    required String metalContent,
    required String denomination,
    required Map<String, double> spotPrices,
    String programSeries = '',
    String themeSubject = '',
    int qty = 1,
    Map<String, dynamic>? coinData,
  }) {
    final v = compute(
      metalContent: metalContent,
      denomination: denomination,
      spotPrices: spotPrices,
      programSeries: programSeries,
      themeSubject: themeSubject,
      qty: qty,
      coinData: coinData,
    );
    if (v == null) return 'N/A';
    return '\$${v.toStringAsFixed(2)}';
  }

  static double? _matchDenom(Map<String, double> table, String rawDenom) {
    final fv = parseFaceValue(rawDenom);
    if (fv == 1.00 && table.containsKey('dollar')) return table['dollar'];
    if (fv == 0.50 && table.containsKey('half')) return table['half'];
    if (fv == 0.25 && table.containsKey('quarter')) return table['quarter'];
    if (fv == 0.10 && table.containsKey('dime')) return table['dime'];
    if (fv == 0.05) {
      if (table.containsKey('half dime')) return table['half dime'];
      if (table.containsKey('nickel')) return table['nickel'];
    }
    return null;
  }
}
