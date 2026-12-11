/// Pure, zero-UI certification number normalizer and NGC submission helper.
///
/// Designed with zero Flutter widget dependencies so both My Collection
/// (`CollectionSearchFilter` / `CollectionSearchIndex`) and Physical Inventory
/// (`InventoryItemRecord.buildHaystack()`, out of scope for this build) can
/// share identical cert-normalization and anti-noise rules.
///
/// Verified public grading-service rules (10 Dec 2026):
/// - NGC (https://www.ngccoin.com/certlookup): 6-to-8 digit submission/invoice
///   number + optional hyphen + 3-digit coin line number (e.g., `2115555-078`).
///   Coins sharing the same NGC submission prefix belong to the same submission.
/// - PCGS (https://www.pcgs.com/cert): `CoinSpec.Grade/CertNumber` where the
///   7-to-9 digit cert number is a unique specimen serial number (NOT a
///   submission prefix). PCGS coins are NEVER grouped by cert prefix.
library;

enum CertMatchKind {
  none,
  prefix,
  exact,
}

enum _PreparedCertQueryKind {
  none,
  ngcDashed,
  pureNumeric,
  alphanumeric,
}

/// Pre-parsed cert query token created ONCE per search query so evaluating
/// 5,000+ rows performs zero regexes and zero allocations.
class PreparedCertQuery {
  final _PreparedCertQueryKind _kind;
  final String? wantedService;
  final String normalizedValue;

  const PreparedCertQuery._(
    this._kind, {
    this.wantedService,
    this.normalizedValue = '',
  });

  static const PreparedCertQuery empty =
      PreparedCertQuery._(_PreparedCertQueryKind.none);

  bool get isMatchable => _kind != _PreparedCertQueryKind.none;
}

class NormalizedCert {
  final String raw;
  final String canonicalFullCompact;
  final String? canonicalDashed;
  final String? submissionPrefix;
  final int? lineNumber;
  final String? linePadded3;
  final String? numericTail;
  final String compactAlnum;
  final bool isNgcSubmission;

  const NormalizedCert({
    required this.raw,
    required this.canonicalFullCompact,
    this.canonicalDashed,
    this.submissionPrefix,
    this.lineNumber,
    this.linePadded3,
    this.numericTail,
    required this.compactAlnum,
    required this.isNgcSubmission,
  });
}

class CertNormalizer {
  CertNormalizer._();

  static const Set<String> sentinelEmpty = {
    '',
    'null',
    'none',
    '(none)',
    'n/a',
    'nan',
    '--',
    'unknown',
  };

  /// All slab certification number field names written across manual add,
  /// scan/Photo ID, PCGS import, backend CSV import, and legacy paths.
  static const List<String> slabCertKeys = [
    'Certification Number',
    'cert_number',
    'Cert #',
    'certNo',
    'Grading Cert #',
    'Grading Certification Number',
    'Certification #',
    'certificationNumber',
    'certification_number',
    'certNumber',
    'Cert#',
    'Cert No',
    'cert_no',
    'ngc_cert',
    'ngc_cert_number',
    'pcgs_cert',
    'pcgs_cert_number',
    'anacs_cert',
    'cacg_cert',
  ];

  /// PCGS catalog Coin/Spec ID keys (shared by every coin of that type/year,
  /// NOT a unique slab cert and NEVER an NGC submission prefix).
  static const List<String> pcgsCatalogKeys = [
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

  /// Minimum significant digit count for numeric-only cert/item queries.
  /// Blocks years (1787-2026), grades (1-70), and VAM/Hot/Top numbers (21, 50,
  /// 100) from falsely matching inside certification or invoice numbers.
  static const int minNumericOnlyCertDigits = 5;

  static final RegExp _barcodeSlashRe = RegExp(
    r'^[\d.]+\/([a-z0-9\-]+)$',
    caseSensitive: false,
  );

  static final RegExp _graderPrefixCertRe = RegExp(
    r'^(ngc|pcgs|anacs|cacg|cac)[#:\-\s]+(\d[\d\-\/\.]{4,})$',
    caseSensitive: false,
  );

  static final RegExp _graderCompactPrefixRe = RegExp(
    r'^(ngc|pcgs|anacs|cacg|cac)[#:\-](\d[\d\-\/\.]{4,})$',
    caseSensitive: false,
  );

  /// Symmetric NGC dashed regex (6-8 significant submission digits + 1-3 line
  /// digits, tolerating leading zeros on either side: `0002115555-78`).
  static final RegExp _ngcDashedRe = RegExp(r'^0*(\d{6,8})-0*(\d{1,3})$');

  /// Pure numeric string (allowing leading zeros).
  static final RegExp _pureDigitsRe = RegExp(r'^\d+$');

  /// Leading-zero-stripped 9-11 digit compact NGC cert (used ONLY when grading
  /// service / holder explicitly names NGC).
  static final RegExp _ngcCompactDigitsRe = RegExp(r'^0*(\d{9,11})$');

  /// Trailing numeric block in alphanumeric certs like `AN-1234567`.
  static final RegExp _trailingDigitsRe = RegExp(r'(\d{5,12})$');

  static String cleanValue(dynamic raw) {
    if (raw == null) return '';
    final str = raw is String ? raw : raw.toString();
    if (str.isEmpty) return '';
    final trimmed = str.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.length <= 11 && sentinelEmpty.contains(trimmed.toLowerCase())) {
      return '';
    }
    return trimmed;
  }

  static String compactId(String raw) {
    if (raw.isEmpty) return '';
    final buf = StringBuffer();
    for (var i = 0; i < raw.length; i++) {
      var c = raw.codeUnitAt(i);
      if (c >= 65 && c <= 90) c += 32; // A-Z -> a-z
      if ((c >= 97 && c <= 122) || (c >= 48 && c <= 57)) {
        buf.writeCharCode(c);
      }
    }
    return buf.toString();
  }

  static String stripLeadingZeros(String digits) {
    var i = 0;
    final len = digits.length;
    while (i < len && digits.codeUnitAt(i) == 48) {
      i++;
    }
    if (i == len) return '0';
    return i == 0 ? digits : digits.substring(i);
  }

  static bool isNumericOnlyQuery(String token) {
    final t = token.trim();
    if (t.isEmpty) return false;
    return _pureDigitsRe.hasMatch(t);
  }

  static bool isShortNumericToken(String token) {
    final t = token.trim();
    if (!isNumericOnlyQuery(t)) return false;
    return stripLeadingZeros(t).length < minNumericOnlyCertDigits;
  }

  static bool _serviceContains(String combinedServiceUpper, String needle) =>
      combinedServiceUpper.contains(needle);

  /// Parses a single raw certification number into canonical search & grouping
  /// metadata. Returns `null` for blank or sentinel values.
  static NormalizedCert? parse(
    String rawCert, {
    String gradingService = '',
    String holderType = '',
  }) {
    final cleaned = cleanValue(rawCert);
    if (cleaned.isEmpty) return null;

    var core = cleaned;
    if (core.contains('/')) {
      final slashMatch = _barcodeSlashRe.firstMatch(core);
      if (slashMatch != null) {
        core = slashMatch.group(1)!.trim();
      }
    }

    final svcUpper = '${gradingService.trim()} ${holderType.trim()}'.toUpperCase();
    final isExplicitNgc = _serviceContains(svcUpper, 'NGC');
    final isExplicitNonNgc = _serviceContains(svcUpper, 'PCGS') ||
        _serviceContains(svcUpper, 'ANACS') ||
        _serviceContains(svcUpper, 'CACG') ||
        (_serviceContains(svcUpper, 'CAC') && !isExplicitNgc);

    // 1. NGC hyphenated form: e.g. 2115555-078, 0002115555-078, 2115555-78.
    final ngcDash = core.contains('-') ? _ngcDashedRe.firstMatch(core) : null;
    if (ngcDash != null) {
      final sub = ngcDash.group(1)!;
      final lineInt = int.tryParse(ngcDash.group(2)!) ?? 0;
      final line3 = lineInt.toString().padLeft(3, '0');
      final fullCompact = '$sub$line3';
      final dashed = '$sub-$line3';
      final isNgc = !isExplicitNonNgc;
      return NormalizedCert(
        raw: cleaned,
        canonicalFullCompact: fullCompact,
        canonicalDashed: dashed,
        submissionPrefix: isNgc ? sub : null,
        lineNumber: isNgc ? lineInt : null,
        linePadded3: isNgc ? line3 : null,
        numericTail: fullCompact,
        compactAlnum: fullCompact,
        isNgcSubmission: isNgc,
      );
    }

    // 2. NGC undashed compact form (9-11 significant digits) ONLY when grading
    //    service/holder explicitly identifies NGC. Never guesses on blank or
    //    PCGS-labeled 8-digit certs.
    if (isExplicitNgc && !isExplicitNonNgc) {
      final ngcCompact = _ngcCompactDigitsRe.firstMatch(core);
      if (ngcCompact != null) {
        final digits = ngcCompact.group(1)!;
        final sub = digits.substring(0, digits.length - 3);
        final lineStr = digits.substring(digits.length - 3);
        final lineInt = int.tryParse(lineStr) ?? 0;
        final line3 = lineInt.toString().padLeft(3, '0');
        final fullCompact = '$sub$line3';
        return NormalizedCert(
          raw: cleaned,
          canonicalFullCompact: fullCompact,
          canonicalDashed: '$sub-$line3',
          submissionPrefix: sub,
          lineNumber: lineInt,
          linePadded3: line3,
          numericTail: fullCompact,
          compactAlnum: fullCompact,
          isNgcSubmission: true,
        );
      }
    }

    // 3. Generic numeric cert (PCGS 7-9 digits, CACG 8 digits, numeric ANACS,
    //    or unlabeled compact cert). Never assigned an NGC submission prefix.
    if (_pureDigitsRe.hasMatch(core)) {
      final digits = stripLeadingZeros(core);
      return NormalizedCert(
        raw: cleaned,
        canonicalFullCompact: digits,
        canonicalDashed: null,
        submissionPrefix: null,
        lineNumber: null,
        linePadded3: null,
        numericTail: digits,
        compactAlnum: digits,
        isNgcSubmission: false,
      );
    }

    // 4. Alphanumeric cert (e.g. ANACS `AN-1234567`).
    final compact = compactId(core);
    if (compact.isEmpty) return null;
    final tailMatch = _trailingDigitsRe.firstMatch(core);
    final tailDigits = tailMatch != null
        ? stripLeadingZeros(tailMatch.group(1)!)
        : null;
    return NormalizedCert(
      raw: cleaned,
      canonicalFullCompact: compact,
      canonicalDashed: null,
      submissionPrefix: null,
      lineNumber: null,
      linePadded3: null,
      numericTail: tailDigits,
      compactAlnum: compact,
      isNgcSubmission: false,
    );
  }

  static String _firstNonEmpty(Map<String, dynamic> m, List<String> keys) {
    for (final k in keys) {
      final v = cleanValue(m[k]);
      if (v.isNotEmpty) return v;
    }
    return '';
  }

  /// Extracts all unique parsed slab certification numbers from a coin map
  /// across every canonical and legacy cert key.
  static List<NormalizedCert> extractNormalizedCerts(Map<String, dynamic> coin) {
    final svc = _firstNonEmpty(
      coin,
      const ['Grading Service', 'gradingService', 'grading_service', 'grader'],
    );
    final holder = _firstNonEmpty(
      coin,
      const ['Holder Type', 'holderType', 'holder_type'],
    );
    final seenRaw = <String>{};
    final out = <NormalizedCert>[];
    for (final k in slabCertKeys) {
      final raw = cleanValue(coin[k]);
      if (raw.isEmpty || !seenRaw.add(raw)) continue;
      final parsed = parse(raw, gradingService: svc, holderType: holder);
      if (parsed != null) out.add(parsed);
    }
    return out;
  }

  /// Pure read-time helper deriving the NGC submission/invoice prefix (6-8
  /// significant digits, leading zeros stripped) from a coin map.
  ///
  /// Returns `null` for PCGS, ANACS, CACG, uncertified, or ambiguous certs.
  /// Performs zero Firestore reads or writes.
  static String? submissionPrefix(Map<String, dynamic> coin) {
    for (final cert in extractNormalizedCerts(coin)) {
      if (cert.isNgcSubmission &&
          cert.submissionPrefix != null &&
          cert.submissionPrefix!.isNotEmpty) {
        return cert.submissionPrefix;
      }
    }
    return null;
  }

  /// Pure read-time helper returning the 1-based coin line number inside an
  /// NGC submission (e.g., `78` for `2115555-078`, `148` for `2115555-148`),
  /// or `null` if not an NGC submission cert.
  static int? submissionLineNumber(Map<String, dynamic> coin) {
    for (final cert in extractNormalizedCerts(coin)) {
      if (cert.isNgcSubmission && cert.lineNumber != null) {
        return cert.lineNumber;
      }
    }
    return null;
  }

  /// Pre-parses a single cert query token ONCE so `matchPrepared` runs in pure
  /// O(certs) string equality / prefix checks with zero regex overhead.
  static PreparedCertQuery prepareQuery(String rawToken) {
    var t = rawToken.trim().toLowerCase();
    if (t.isEmpty) return PreparedCertQuery.empty;

    if (t.startsWith('#')) {
      t = t.substring(1).trim();
      if (t.isEmpty) return PreparedCertQuery.empty;
    }

    String? wantedService;
    final prefixed =
        _graderCompactPrefixRe.firstMatch(t) ?? _graderPrefixCertRe.firstMatch(t);
    if (prefixed != null) {
      wantedService = prefixed.group(1)!.toLowerCase();
      t = prefixed.group(2)!.trim();
      if (t.isEmpty) return PreparedCertQuery.empty;
    }

    if (t.contains('/')) {
      final slash = _barcodeSlashRe.firstMatch(t);
      if (slash != null) {
        t = slash.group(1)!.trim();
      }
    }

    if (t.contains('-')) {
      final qDash = _ngcDashedRe.firstMatch(t);
      if (qDash != null) {
        final qSub = qDash.group(1)!;
        final qLineInt = int.tryParse(qDash.group(2)!) ?? 0;
        final qLine3 = qLineInt.toString().padLeft(3, '0');
        return PreparedCertQuery._(
          _PreparedCertQueryKind.ngcDashed,
          wantedService: wantedService,
          normalizedValue: '$qSub$qLine3',
        );
      }
    }

    if (_pureDigitsRe.hasMatch(t)) {
      final qDigits = stripLeadingZeros(t);
      if (qDigits.length < minNumericOnlyCertDigits) {
        return PreparedCertQuery.empty;
      }
      return PreparedCertQuery._(
        _PreparedCertQueryKind.pureNumeric,
        wantedService: wantedService,
        normalizedValue: qDigits,
      );
    }

    final qCompact = compactId(t);
    if (qCompact.length < minNumericOnlyCertDigits) {
      return PreparedCertQuery.empty;
    }
    return PreparedCertQuery._(
      _PreparedCertQueryKind.alphanumeric,
      wantedService: wantedService,
      normalizedValue: qCompact,
    );
  }

  /// Fast zero-regex cert matcher using a pre-parsed [PreparedCertQuery].
  static CertMatchKind matchPrepared(
    List<NormalizedCert> storedCerts,
    PreparedCertQuery q, {
    Set<String>? serviceLabels,
  }) {
    if (storedCerts.isEmpty || !q.isMatchable) return CertMatchKind.none;
    if (q.wantedService != null &&
        serviceLabels != null &&
        !serviceLabels.any((s) => s.contains(q.wantedService!))) {
      return CertMatchKind.none;
    }

    final val = q.normalizedValue;
    switch (q._kind) {
      case _PreparedCertQueryKind.none:
        return CertMatchKind.none;
      case _PreparedCertQueryKind.ngcDashed:
        for (final cert in storedCerts) {
          if (cert.canonicalFullCompact == val || cert.numericTail == val) {
            return CertMatchKind.exact;
          }
        }
        return CertMatchKind.none;
      case _PreparedCertQueryKind.pureNumeric:
        var best = CertMatchKind.none;
        for (final cert in storedCerts) {
          if (cert.canonicalFullCompact == val || cert.numericTail == val) {
            return CertMatchKind.exact;
          }
          if (cert.canonicalFullCompact.startsWith(val) ||
              (cert.submissionPrefix != null &&
                  cert.submissionPrefix!.startsWith(val)) ||
              (cert.numericTail != null && cert.numericTail!.startsWith(val))) {
            best = CertMatchKind.prefix;
          }
        }
        return best;
      case _PreparedCertQueryKind.alphanumeric:
        var best = CertMatchKind.none;
        for (final cert in storedCerts) {
          if (cert.compactAlnum == val) {
            return CertMatchKind.exact;
          }
          if (cert.compactAlnum.startsWith(val)) {
            best = CertMatchKind.prefix;
          }
        }
        return best;
    }
  }

  /// Matches a single query token against a coin's pre-parsed slab certs.
  ///
  /// Enforces:
  /// - Leading-zero tolerance (`0002115555-078`, `2115555-78`, `0053652580`)
  /// - Anti-noise: numeric-only tokens under 5 digits NEVER match
  /// - Start-anchored prefix matching for 5+ digit numeric prefixes (NEVER
  ///   arbitrary middle substring matching)
  /// - Optional grader prefix (`NGC#2115555`, `PCGS:53652580`)
  static CertMatchKind matchToken(
    List<NormalizedCert> storedCerts,
    String rawToken, {
    Set<String>? serviceLabels,
  }) {
    if (storedCerts.isEmpty) return CertMatchKind.none;
    return matchPrepared(
      storedCerts,
      prepareQuery(rawToken),
      serviceLabels: serviceLabels,
    );
  }

  /// Handoff helper for future reuse by Physical Inventory (`buildHaystack()`):
  /// returns normalized searchable cert tokens (dashed, compact, submission
  /// prefix, and leading-zero-free forms) across all `slabCertKeys`.
  static List<String> indexTokensForMap(Map<String, dynamic> coin) {
    final tokens = <String>{};
    for (final cert in extractNormalizedCerts(coin)) {
      tokens.add(cert.canonicalFullCompact);
      tokens.add(cert.compactAlnum);
      if (cert.canonicalDashed != null) tokens.add(cert.canonicalDashed!);
      if (cert.submissionPrefix != null) tokens.add(cert.submissionPrefix!);
      if (cert.numericTail != null) tokens.add(cert.numericTail!);
    }
    return tokens.toList();
  }
}
