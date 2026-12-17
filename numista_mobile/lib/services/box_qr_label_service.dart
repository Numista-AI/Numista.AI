import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/inventory_container_model.dart';

enum BoxQrScanKind {
  itemUrl,
  boxUrl,
  plainTextItemLabel,
  plainTextLabel,
  scanUrl,
  scanCode,
  containerDeepLink,
  boxCodeOrNumber,
  itemCode,
  unknown,
}

class BoxQrParsedScan {
  final String raw;
  final BoxQrScanKind kind;
  final String scanCode;
  final String labelId;
  final int? boxNumber;
  final int? itemNumber;
  final String containerId;
  final String containerCode;
  final String printedDate;
  final String printedBy;

  const BoxQrParsedScan({
    required this.raw,
    required this.kind,
    this.scanCode = '',
    this.labelId = '',
    this.boxNumber,
    this.itemNumber,
    this.containerId = '',
    this.containerCode = '',
    this.printedDate = '',
    this.printedBy = '',
  });

  bool get isItemTarget =>
      kind == BoxQrScanKind.itemUrl ||
      kind == BoxQrScanKind.plainTextItemLabel ||
      kind == BoxQrScanKind.itemCode ||
      labelId.isNotEmpty;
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

class BoxQrLookupResult {
  final BoxQrParsedScan parsed;
  final InventoryItemRecord? item;
  final InventoryContainer? container;
  final InventoryContainer? parentContainer;

  const BoxQrLookupResult({
    required this.parsed,
    this.item,
    this.container,
    this.parentContainer,
  });

  bool get isFound => item != null || container != null;
}

class BoxQrCodeParser {
  BoxQrCodeParser._();

  static final RegExp _safeLabelIdRe = RegExp(r'^[A-Za-z0-9\-_]{1,32}$');
  static final RegExp _boxItemPairRe = RegExp(r'^0*(\d{1,4})\s*-\s*0*(\d{1,4})$');

  /// Tier 4: Legacy plain-text item labels (`"Label 69-01 | Printed ..."`, `"Label 70-11 | Printed ..."`).
  /// MUST run BEFORE [_stage1BRe] so hyphenated item IDs never match as a single box number.
  static final RegExp _legacyPlainTextItemRe = RegExp(
    r'^\s*Label\s+#?0*(\d{1,4})\s*-\s*0*(\d{1,4})(?:\s*\|\s*Printed\s+([^|]+))?(?:\s*\|\s*by\s+(.+))?$',
    caseSensitive: false,
  );

  /// Tier 5: Legacy plain-text box labels (`"Box 70 | Printed ..."` OR `"Label 80 | Printed ..."` / `"Label 1 | Printed ..."`).
  static final RegExp _stage1BRe = RegExp(
    r'^\s*(?:Box|Label)\s+#?0*(\d{1,6})(?:\s*\|\s*Printed\s+([^|]+))?(?:\s*\|\s*by\s+(.+))?$',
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

  /// Canonical label ID (`"071-01"` / `"71-1"` -> `"71-01"`, preserving 2+ digits e.g. `"69-64"`).
  static String normalizeLabelId(String raw) {
    final trimmed = raw.trim().toUpperCase();
    final m = _boxItemPairRe.firstMatch(trimmed);
    if (m != null) {
      final box = int.parse(m.group(1)!);
      final item = int.parse(m.group(2)!);
      final rawItem = m.group(2)!;
      final itemStr = item < 10 && rawItem.length <= 2
          ? item.toString().padLeft(2, '0')
          : '$item';
      return '$box-$itemStr';
    }
    return trimmed;
  }

  /// Equivalent keys accepted when matching imported item `label_id`s (`71-01` & `71-1`).
  static Set<String> canonicalLabelKeys(String raw) {
    final upper = raw.trim().toUpperCase();
    if (upper.isEmpty) return const <String>{};
    final keys = <String>{upper};
    final m = _boxItemPairRe.firstMatch(upper);
    if (m != null) {
      final box = int.parse(m.group(1)!);
      final item = int.parse(m.group(2)!);
      keys.add('$box-$item');
      keys.add('$box-${item.toString().padLeft(2, '0')}');
      keys.add('$box-${item.toString().padLeft(3, '0')}');
    }
    return keys;
  }

  static BoxQrParsedScan _parsePathOrUrl(String raw) {
    final normalizedUrl = raw.startsWith('#/')
        ? raw.substring(1)
        : (raw.startsWith('#') ? '/${raw.substring(1)}' : raw);
    final uri = Uri.tryParse(normalizedUrl);
    if (uri == null) {
      return BoxQrParsedScan(raw: raw, kind: BoxQrScanKind.unknown);
    }
    final effectiveUri = _unwrapFragmentUri(uri);
    final segs = effectiveUri.pathSegments
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();

    // Tier 1: /i/<labelId> (https://ajscollections.ai/i/71-01, numista.ai, /i/71-01, #/i/71-01)
    if (segs.isNotEmpty && segs.first.toLowerCase() == 'i') {
      if (segs.length < 2) {
        return BoxQrParsedScan(raw: raw, kind: BoxQrScanKind.unknown);
      }
      final decoded = Uri.decodeComponent(segs[1]).trim();
      if (!_safeLabelIdRe.hasMatch(decoded)) {
        return BoxQrParsedScan(raw: raw, kind: BoxQrScanKind.unknown);
      }
      final normId = normalizeLabelId(decoded);
      final pair = _boxItemPairRe.firstMatch(normId);
      return BoxQrParsedScan(
        raw: raw,
        kind: BoxQrScanKind.itemUrl,
        labelId: normId,
        boxNumber: pair != null ? int.tryParse(pair.group(1)!) : null,
        itemNumber: pair != null ? int.tryParse(pair.group(2)!) : null,
      );
    }

    // Tier 2: /box/<boxNum> (https://ajscollections.ai/box/71, numista.ai, /box/71, #/box/71)
    if (segs.isNotEmpty && segs.first.toLowerCase() == 'box') {
      if (segs.length < 2) {
        return BoxQrParsedScan(raw: raw, kind: BoxQrScanKind.unknown);
      }
      final decoded = Uri.decodeComponent(segs[1]).trim();
      final boxNum = int.tryParse(decoded);
      if (boxNum == null || boxNum <= 0) {
        return BoxQrParsedScan(raw: raw, kind: BoxQrScanKind.unknown);
      }
      return BoxQrParsedScan(
        raw: raw,
        kind: BoxQrScanKind.boxUrl,
        boxNumber: boxNum,
      );
    }

    // Tier 3: Existing 3be61a2f /scan & container deep links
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
          printedDate: (effectiveUri.queryParameters['date'] ?? '').trim(),
          printedBy: (effectiveUri.queryParameters['by'] ?? '').trim(),
        );
      }

      final codeParam = (effectiveUri.queryParameters['code'] ?? '').trim();
      if (codeParam.isNotEmpty) {
        if (!codeParam.contains('://') && !codeParam.startsWith('/scan')) {
          final inner = parse(codeParam);
          if (inner.kind == BoxQrScanKind.itemUrl ||
              inner.kind == BoxQrScanKind.boxUrl ||
              inner.kind == BoxQrScanKind.plainTextItemLabel ||
              inner.kind == BoxQrScanKind.plainTextLabel ||
              inner.kind == BoxQrScanKind.itemCode ||
              inner.kind == BoxQrScanKind.boxCodeOrNumber) {
            return BoxQrParsedScan(
              raw: raw,
              kind: inner.kind == BoxQrScanKind.itemUrl ||
                      inner.kind == BoxQrScanKind.plainTextItemLabel ||
                      inner.kind == BoxQrScanKind.itemCode
                  ? inner.kind
                  : BoxQrScanKind.scanUrl,
              labelId: inner.labelId,
              boxNumber: inner.boxNumber,
              itemNumber: inner.itemNumber,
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

    return BoxQrParsedScan(raw: raw, kind: BoxQrScanKind.unknown);
  }

  /// Parses ANY supported label format using strict 6-tier precedence (Item before Box).
  static BoxQrParsedScan parse(String rawInput) {
    final raw = rawInput.trim();
    if (raw.isEmpty) {
      return const BoxQrParsedScan(raw: '', kind: BoxQrScanKind.unknown);
    }

    // Tier 1-3: URL / relative path / fragment (/i/<id>, /box/<num>, /scan?code=, /scan?n=)
    if (raw.contains('://') ||
        raw.startsWith('/') ||
        raw.startsWith('?') ||
        raw.startsWith('#/') ||
        raw.toLowerCase().startsWith('#i/') ||
        raw.toLowerCase().startsWith('#box/') ||
        raw.toLowerCase().startsWith('#scan')) {
      return _parsePathOrUrl(raw);
    }

    // Tier 4: Legacy plain-text ITEM label ("Label 69-01 | Printed 2026-12-16 | by Eric Seaman")
    final mItem = _legacyPlainTextItemRe.firstMatch(raw);
    if (mItem != null) {
      final boxNum = int.tryParse(mItem.group(1)!);
      final itemNum = int.tryParse(mItem.group(2)!);
      if (boxNum != null && boxNum > 0 && itemNum != null && itemNum > 0) {
        final normId = normalizeLabelId('${mItem.group(1)!}-${mItem.group(2)!}');
        return BoxQrParsedScan(
          raw: raw,
          kind: BoxQrScanKind.plainTextItemLabel,
          labelId: normId,
          boxNumber: boxNum,
          itemNumber: itemNum,
          printedDate: (mItem.group(3) ?? '').trim(),
          printedBy: (mItem.group(4) ?? '').trim(),
        );
      }
    }

    // Tier 5: Legacy plain-text BOX label ("Box 70 | Printed ..." OR "Label 80 | Printed ..." / "Label 1 | Printed ...")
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

    // Tier 6a: AJBOX:<code>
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

    // Tier 6b: Direct item shorthand ("71-01" or "71-1")
    final mPair = _boxItemPairRe.firstMatch(raw);
    if (mPair != null) {
      final boxNum = int.tryParse(mPair.group(1)!);
      final itemNum = int.tryParse(mPair.group(2)!);
      if (boxNum != null && boxNum > 0 && itemNum != null && itemNum > 0) {
        return BoxQrParsedScan(
          raw: raw,
          kind: BoxQrScanKind.itemCode,
          labelId: normalizeLabelId(raw),
          boxNumber: boxNum,
          itemNumber: itemNum,
        );
      }
    }

    // Tier 6c: Direct 12-char opaque scan_code
    final upper = raw.toUpperCase();
    if (_scanCodeRe.hasMatch(upper)) {
      return BoxQrParsedScan(
        raw: raw,
        kind: BoxQrScanKind.scanCode,
        scanCode: upper,
      );
    }

    // Tier 6d: Bare number or `#N`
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

    // Tier 6e: BOX-001 / LABEL-75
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
            parsedFrag.pathSegments.isNotEmpty)) {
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

  /// Resolves either an item (`/i/<labelId>` / `"Label 71-01 | Printed ..."`) or
  /// a box (`/box/<num>` / `"Label 80 | Printed ..."` / `"Box 70 | Printed ..."`)
  /// strictly within the signed-in owner's records. Never guesses on ambiguity.
  static BoxQrLookupResult resolveScan(
    String rawInput, {
    required List<InventoryContainer> containers,
    required List<InventoryItemRecord> items,
  }) {
    final parsed = BoxQrCodeParser.parse(rawInput);
    if (parsed.kind == BoxQrScanKind.unknown) {
      return BoxQrLookupResult(parsed: parsed);
    }

    if (parsed.isItemTarget) {
      final matchedItem = resolveItem(parsed.labelId, items);
      if (matchedItem == null) {
        return BoxQrLookupResult(parsed: parsed);
      }
      InventoryContainer? parentBox;
      if ((matchedItem.containerId ?? '').isNotEmpty) {
        for (final c in containers) {
          if (c.id == matchedItem.containerId) {
            parentBox = c;
            break;
          }
        }
      }
      final targetBoxNum = matchedItem.boxNumber ?? parsed.boxNumber;
      if (parentBox == null && targetBoxNum != null) {
        for (final c in containers) {
          if (!c.isArchived && c.boxNumber == targetBoxNum) {
            parentBox = c;
            break;
          }
        }
      }
      return BoxQrLookupResult(
        parsed: parsed,
        item: matchedItem,
        parentContainer: parentBox,
      );
    }

    final container = resolveContainer(rawInput, containers);
    return BoxQrLookupResult(parsed: parsed, container: container);
  }

  /// Resolves a single item strictly by normalized `label_id` within [items].
  /// Returns null on zero matches or if >1 distinct non-voided items collide.
  static InventoryItemRecord? resolveItem(
    String labelId,
    List<InventoryItemRecord> items,
  ) {
    final targetKeys = BoxQrCodeParser.canonicalLabelKeys(labelId);
    if (targetKeys.isEmpty) return null;

    final matches = <InventoryItemRecord>[];
    for (final item in items) {
      if (item.isVoided) continue;
      final itemLbl = item.labelId ?? InventoryItemRecord.extractLabelId(item.data);
      if (itemLbl.isEmpty) continue;
      final itemKeys = BoxQrCodeParser.canonicalLabelKeys(itemLbl);
      if (itemKeys.any(targetKeys.contains)) {
        matches.add(item);
      }
    }
    if (matches.length == 1) return matches.first;
    return null;
  }

  /// Resolves a scanned container payload within the signed-in owner's containers.
  /// Priority: exact `scanCode` -> `containerId` -> `boxNumber` -> `containerCode`.
  static InventoryContainer? resolveContainer(
    String rawInput,
    List<InventoryContainer> containers,
  ) {
    final parsed = BoxQrCodeParser.parse(rawInput);
    if (parsed.kind == BoxQrScanKind.unknown || parsed.isItemTarget) {
      return null;
    }

    final ordered = <InventoryContainer>[
      ...containers.where((c) => !c.isArchived),
      ...containers.where((c) => c.isArchived),
    ];

    if (parsed.scanCode.isNotEmpty) {
      for (final c in ordered) {
        if (c.scanCode.trim().toUpperCase() == parsed.scanCode) {
          return c;
        }
      }
      for (final c in ordered) {
        if (c.code.trim().toUpperCase() == parsed.scanCode ||
            c.id.trim().toUpperCase() == parsed.scanCode) {
          return c;
        }
      }
    }

    if (parsed.containerId.isNotEmpty) {
      for (final c in ordered) {
        if (c.id == parsed.containerId) return c;
      }
    }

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
