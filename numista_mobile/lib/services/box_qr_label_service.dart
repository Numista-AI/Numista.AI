import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/inventory_container_model.dart';

enum BoxQrScanKind {
  plainTextLabel,
  scanUrl,
  scanCode,
  containerDeepLink,
  boxCodeOrNumber,
  unknown,
}

class BoxQrParsedScan {
  final String raw;
  final BoxQrScanKind kind;
  final String scanCode;
  final int? boxNumber;
  final String containerId;
  final String containerCode;
  final String printedDate;
  final String printedBy;

  const BoxQrParsedScan({
    required this.raw,
    required this.kind,
    this.scanCode = '',
    this.boxNumber,
    this.containerId = '',
    this.containerCode = '',
    this.printedDate = '',
    this.printedBy = '',
  });
}

class ContainerContentsSummary {
  final InventoryContainer container;
  final InventoryContainer? parentContainer;
  final List<InventoryItemRecord> items;
  final int totalPieces;
  final int coinsCount;
  final int notesCount;
  final int worldOtherCount;
  final double ownerTotalValue;
  final int valuedItemCount;

  const ContainerContentsSummary({
    required this.container,
    required this.parentContainer,
    required this.items,
    required this.totalPieces,
    required this.coinsCount,
    required this.notesCount,
    required this.worldOtherCount,
    required this.ownerTotalValue,
    required this.valuedItemCount,
  });
}

class BoxQrCodeParser {
  BoxQrCodeParser._();

  static final RegExp _stage1BRe = RegExp(
    r'^\s*Label\s+#?(\d{1,6})(?:\s*\|\s*Printed\s+([^|]+))?(?:\s*\|\s*by\s+(.+))?$',
    caseSensitive: false,
  );
  static final RegExp _scanCodeRe = RegExp(r'^[A-HJ-NP-Z2-9]{12}$');
  static final RegExp _bareNumRe = RegExp(r'^#?(\d{1,6})$');
  static final RegExp _prefixedBoxRe = RegExp(
    r'^(?:BOX|LABEL|CASE|JAR|ROLL|ALB|SAFE|TOTE|CNT)[-\s#]*0*(\d{1,6})$',
    caseSensitive: false,
  );
  static final RegExp _ajBoxRe = RegExp(
    r'^AJBOX:\s*(.+)$',
    caseSensitive: false,
  );

  /// Parses ANY BOX-QR-LABELS input:
  /// - Today's Stage 1 B plain text: `"Label 1 | Printed 2026-12-16 | by Eric Seaman"`
  /// - Stage 1 A URL: `"https://numista.ai/scan?n=1&date=2026-12-16&by=Eric%20Seaman"`
  /// - Stage 2 random code URL: `"https://numista.ai/scan?code=K7M2QX9T4B2P"`
  /// - Container deep links (`?route=Inventory&container=...`, `AJBOX:BOX-001`)
  /// - Bare numbers (`"75"`, `"#75"`), box codes (`"BOX-075"`), or raw 12-char `scan_code`.
  static BoxQrParsedScan parse(String rawInput) {
    final raw = rawInput.trim();
    if (raw.isEmpty) {
      return const BoxQrParsedScan(raw: '', kind: BoxQrScanKind.unknown);
    }

    // 1. Stage 1 B plain-text label (printed today: "Label 1 | Printed 2026-12-16 | by Eric Seaman")
    final mB = _stage1BRe.firstMatch(raw);
    if (mB != null) {
      final numVal = int.tryParse(mB.group(1)!);
      if (numVal != null && numVal > 0) {
        return BoxQrParsedScan(
          raw: raw,
          kind: BoxQrScanKind.plainTextLabel,
          boxNumber: numVal,
          printedDate: (mB.group(2) ?? '').trim(),
          printedBy: (mB.group(3) ?? '').trim(),
        );
      }
    }

    // 2. AJBOX:<code>
    final mAj = _ajBoxRe.firstMatch(raw);
    if (mAj != null) {
      final code = mAj.group(1)!.trim();
      final mPref = _prefixedBoxRe.firstMatch(code);
      return BoxQrParsedScan(
        raw: raw,
        kind: BoxQrScanKind.boxCodeOrNumber,
        containerCode: code.toUpperCase(),
        boxNumber: mPref != null ? int.tryParse(mPref.group(1)!) : null,
      );
    }

    // 3. URL / relative path (`/scan?...`, `?route=Scan&...`, `?route=Inventory&container=...`)
    if (raw.contains('://') ||
        raw.startsWith('/') ||
        raw.startsWith('?') ||
        raw.startsWith('#')) {
      final normalizedUrl = raw.startsWith('#/')
          ? raw.substring(1)
          : (raw.startsWith('#') ? '/${raw.substring(1)}' : raw);
      final uri = Uri.tryParse(normalizedUrl);
      if (uri != null) {
        final effectiveUri = _unwrapFragmentUri(uri);
        final pathLower = effectiveUri.path.toLowerCase();
        final routeLower =
            (effectiveUri.queryParameters['route'] ?? '').trim().toLowerCase();

        final containerParam =
            (effectiveUri.queryParameters['container'] ?? '').trim();
        if (containerParam.isNotEmpty) {
          return BoxQrParsedScan(
            raw: raw,
            kind: BoxQrScanKind.containerDeepLink,
            containerId: containerParam,
          );
        }

        if (pathLower == '/scan' ||
            pathLower.startsWith('/scan/') ||
            routeLower == 'scan') {
          final nParam = (effectiveUri.queryParameters['n'] ?? '').trim();
          final nVal = int.tryParse(nParam);
          if (nVal != null && nVal > 0) {
            return BoxQrParsedScan(
              raw: raw,
              kind: BoxQrScanKind.scanUrl,
              boxNumber: nVal,
              printedDate:
                  (effectiveUri.queryParameters['date'] ?? '').trim(),
              printedBy: (effectiveUri.queryParameters['by'] ?? '').trim(),
            );
          }

          final codeParam =
              (effectiveUri.queryParameters['code'] ?? '').trim();
          if (codeParam.isNotEmpty) {
            // Avoid infinite recursion: parse inner token only if it isn't another URL.
            if (!codeParam.contains('://') && !codeParam.startsWith('/scan')) {
              final inner = parse(codeParam);
              if (inner.kind == BoxQrScanKind.plainTextLabel ||
                  inner.kind == BoxQrScanKind.boxCodeOrNumber) {
                return BoxQrParsedScan(
                  raw: raw,
                  kind: BoxQrScanKind.scanUrl,
                  boxNumber: inner.boxNumber,
                  containerCode: inner.containerCode,
                  printedDate: inner.printedDate,
                  printedBy: inner.printedBy,
                );
              }
            }
            return BoxQrParsedScan(
              raw: raw,
              kind: BoxQrScanKind.scanUrl,
              scanCode: codeParam.toUpperCase(),
            );
          }
        }
      }
    }

    // 4. Direct 12-char opaque scan_code
    final upper = raw.toUpperCase();
    if (_scanCodeRe.hasMatch(upper)) {
      return BoxQrParsedScan(
        raw: raw,
        kind: BoxQrScanKind.scanCode,
        scanCode: upper,
      );
    }

    // 5. Bare number or `#N`
    final mNum = _bareNumRe.firstMatch(raw);
    if (mNum != null) {
      final n = int.tryParse(mNum.group(1)!);
      if (n != null && n > 0) {
        return BoxQrParsedScan(
          raw: raw,
          kind: BoxQrScanKind.boxCodeOrNumber,
          boxNumber: n,
        );
      }
    }

    // 6. BOX-001 / LABEL-75
    final mPref = _prefixedBoxRe.firstMatch(raw);
    if (mPref != null) {
      final n = int.tryParse(mPref.group(1)!);
      return BoxQrParsedScan(
        raw: raw,
        kind: BoxQrScanKind.boxCodeOrNumber,
        boxNumber: (n != null && n > 0) ? n : null,
        containerCode: upper,
      );
    }

    return BoxQrParsedScan(raw: raw, kind: BoxQrScanKind.unknown);
  }

  static Uri _unwrapFragmentUri(Uri uri) {
    final frag = uri.fragment.trim();
    if (frag.isEmpty) return uri;
    final parsedFrag = Uri.tryParse(frag.startsWith('/') ? frag : '/$frag');
    if (parsedFrag != null &&
        (parsedFrag.queryParameters.isNotEmpty ||
            parsedFrag.path.toLowerCase().contains('scan'))) {
      return parsedFrag;
    }
    return uri;
  }
}

class BoxQrLabelService {
  BoxQrLabelService._();

  static const String _prefShowRomanKey = 'box_qr_show_roman_v1';

  /// Look-alike free alphabet (no 0/O, 1/I) for 12-char opaque scan codes.
  static const String scanCodeAlphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  static const int scanCodeLength = 12;

  /// Converts 1..3999 to standard Roman numerals; returns '' for < 1 or >= 4000.
  static String toRoman(int number) {
    if (number < 1 || number > 3999) return '';
    const values = <int>[1000, 900, 500, 400, 100, 90, 50, 40, 10, 9, 5, 4, 1];
    const numerals = <String>[
      'M', 'CM', 'D', 'CD', 'C', 'XC', 'L', 'XL', 'X', 'IX', 'V', 'IV', 'I',
    ];
    var rem = number;
    final sb = StringBuffer();
    for (var i = 0; i < values.length; i++) {
      while (rem >= values[i]) {
        sb.write(numerals[i]);
        rem -= values[i];
      }
    }
    return sb.toString();
  }

  /// Generates a 12-char cryptographic random scan code unique against [existing].
  static String generateScanCode({
    Random? random,
    Set<String> existing = const <String>{},
  }) {
    final rng = random ?? Random.secure();
    final upperExisting = existing.map((e) => e.trim().toUpperCase()).toSet();
    for (var attempt = 0; attempt < 256; attempt++) {
      final sb = StringBuffer();
      for (var i = 0; i < scanCodeLength; i++) {
        sb.write(scanCodeAlphabet[rng.nextInt(scanCodeAlphabet.length)]);
      }
      final candidate = sb.toString();
      if (!upperExisting.contains(candidate)) {
        return candidate;
      }
    }
    throw StateError('Unable to allocate unique 12-char BOX-QR scan code.');
  }

  static String buildScanUrl(String scanCode) {
    final clean = scanCode.trim().toUpperCase();
    return 'https://numista.ai/scan?code=${Uri.encodeComponent(clean)}';
  }

  static String defaultCodeForNumber(int n) {
    final padded = n < 1000 ? n.toString().padLeft(3, '0') : '$n';
    return 'BOX-$padded';
  }

  /// Resolves a scanned payload within the signed-in owner's container list.
  /// Priority: exact `scanCode` -> `boxNumber` -> container `id` -> container `code`.
  /// Prefers active (non-archived) containers before archived containers.
  static InventoryContainer? resolveContainer(
    String rawInput,
    List<InventoryContainer> containers,
  ) {
    final parsed = BoxQrCodeParser.parse(rawInput);
    if (parsed.kind == BoxQrScanKind.unknown && parsed.raw.isEmpty) {
      return null;
    }

    final ordered = <InventoryContainer>[
      ...containers.where((c) => !c.isArchived),
      ...containers.where((c) => c.isArchived),
    ];

    // 1. Exact scan_code match (Stage 2 QRs)
    if (parsed.scanCode.isNotEmpty) {
      for (final c in ordered) {
        if (c.scanCode.trim().toUpperCase() == parsed.scanCode) {
          return c;
        }
      }
      // Also allow scanCode param to match raw container.code / container.id
      for (final c in ordered) {
        if (c.code.trim().toUpperCase() == parsed.scanCode ||
            c.id.trim().toUpperCase() == parsed.scanCode) {
          return c;
        }
      }
    }

    // 2. Exact container ID match
    if (parsed.containerId.isNotEmpty) {
      for (final c in ordered) {
        if (c.id == parsed.containerId) return c;
      }
    }

    // 3. Explicit box_number match (Stage 1 plain text "Label N | ..." or ?n=N or #N)
    if (parsed.boxNumber != null) {
      final n = parsed.boxNumber!;
      for (final c in ordered) {
        if (c.boxNumber == n) return c;
      }
      final canonicalBox = defaultCodeForNumber(n).toUpperCase();
      final shortBox = 'BOX-$n';
      final labelCode = 'LABEL-$n';
      for (final c in ordered) {
        final cUpper = c.code.trim().toUpperCase();
        if (cUpper == canonicalBox || cUpper == shortBox || cUpper == labelCode) {
          return c;
        }
      }
    }

    // 4. Container code match (e.g. AJBOX:BOX-034)
    if (parsed.containerCode.isNotEmpty) {
      for (final c in ordered) {
        if (c.code.trim().toUpperCase() == parsed.containerCode) {
          return c;
        }
      }
    }

    return null;
  }

  /// Reads owner-entered value ONLY (never Greysheet bid/ask).
  static double readOwnerUnitValue(Map<String, dynamic> data) {
    for (final key in const [
      'Purchase Price',
      'purchase_price',
      'purchasePrice',
      'Estimated Value',
      'estimated_value',
      'User Value',
      'user_value',
      'Est. Value',
    ]) {
      final raw = data[key];
      if (raw == null) continue;
      final str = raw.toString().trim();
      if (str.isEmpty) continue;
      final parsed = double.tryParse(str.replaceAll(RegExp(r'[^0-9.]'), ''));
      if (parsed != null && parsed > 0) return parsed;
    }
    return 0.0;
  }

  /// Summarizes contents of [container] for the scan inspection card.
  /// Values remain zeroed unless [includeValues] is explicitly true (OFF default).
  static ContainerContentsSummary summarizeContainerContents(
    InventoryContainer container,
    List<InventoryItemRecord> allItems, {
    List<InventoryContainer> allContainers = const <InventoryContainer>[],
    bool includeValues = false,
  }) {
    final matching = allItems
        .where((i) => !i.isVoided && i.containerId == container.id)
        .toList();

    var totalPieces = 0;
    var coinsCount = 0;
    var notesCount = 0;
    var worldOtherCount = 0;
    var ownerTotalValue = 0.0;
    var valuedItemCount = 0;

    for (final item in matching) {
      final qty = item.inventoriedQty > 0 ? item.inventoriedQty : item.quantity;
      totalPieces += qty;
      if (item.collection == 'currency') {
        notesCount += qty;
      } else if (item.collection == 'coins') {
        coinsCount += qty;
      } else {
        worldOtherCount += qty;
      }
      if (includeValues) {
        final unitVal = readOwnerUnitValue(item.data);
        if (unitVal > 0) {
          ownerTotalValue += unitVal * qty;
          valuedItemCount++;
        }
      }
    }

    InventoryContainer? parent;
    if (container.parentContainerId.isNotEmpty) {
      for (final c in allContainers) {
        if (c.id == container.parentContainerId) {
          parent = c;
          break;
        }
      }
    }

    return ContainerContentsSummary(
      container: container,
      parentContainer: parent,
      items: matching,
      totalPieces: totalPieces,
      coinsCount: coinsCount,
      notesCount: notesCount,
      worldOtherCount: worldOtherCount,
      ownerTotalValue: ownerTotalValue,
      valuedItemCount: valuedItemCount,
    );
  }

  /// Roman numeral second-line setting (OFF by default per spec).
  static Future<bool> getShowRomanNumerals() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_prefShowRomanKey) ?? false;
  }

  static Future<void> setShowRomanNumerals(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefShowRomanKey, value);
  }
}
