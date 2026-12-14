import 'dart:typed_data';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../models/inventory_container_model.dart';
import '../utils/inventory_label_sanitizer.dart';
import 'guest_seed_service.dart';

enum ThermalLabelSize {
  small225x125, // 2.25" x 1.25" (162pt x 90pt)
  large4x6,     // 4" x 6" (288pt x 432pt)
  contentsSheetLetter85x11, // 8.5" x 11" (612pt x 792pt)
}

class LabelItemRow {
  final String itemId;
  final String retailerItemNo;
  final String year;
  final int? yearNum;
  final String mintMark;
  final String denomination;
  final String grade;
  final int qty;
  final String collection;
  final String estValueText;

  const LabelItemRow({
    required this.itemId,
    required this.retailerItemNo,
    required this.year,
    required this.yearNum,
    required this.mintMark,
    required this.denomination,
    required this.grade,
    required this.qty,
    required this.collection,
    required this.estValueText,
  });
}

class LabelItemGroup {
  final String code; // '' for unassigned items
  final String heading;
  final List<LabelItemRow> rows;
  final int totalUnits;

  const LabelItemGroup({
    required this.code,
    required this.heading,
    required this.rows,
    required this.totalUnits,
  });
}

class BoxLabelSummary {
  final int totalUnits;
  final int totalLines;
  final int coinUnits;
  final int currencyUnits;
  final int worldUnits;
  final String totalLabel;
  final String denominationsText;
  final String yearRangeText;
  final List<LabelItemGroup> groups;
  final int visualLineCount;

  const BoxLabelSummary({
    required this.totalUnits,
    required this.totalLines,
    required this.coinUnits,
    required this.currencyUnits,
    required this.worldUnits,
    required this.totalLabel,
    required this.denominationsText,
    required this.yearRangeText,
    required this.groups,
    required this.visualLineCount,
  });
}

class InventoryLabelPdfService {
  static const String canonicalOrigin = 'https://numista.ai';
  static const String neutralLabelHeader = 'Physical Inventory Label';
  static const String neutralContentsSheetTitle =
      'Physical Inventory Contents Sheet';

  // Exact point geometries (72 pt = 1 inch)
  static const double smallLabelWidthPt = 162.0;
  static const double smallLabelHeightPt = 90.0;
  static const double smallMarginPt = 4.0;

  static const double largeLabelWidthPt = 288.0;
  static const double largeLabelHeightPt = 432.0;
  static const double largeMarginPt = 8.0;

  static const double contentsSheetWidthPt = 612.0;
  static const double contentsSheetHeightPt = 792.0;
  static const double contentsSheetMarginPt = 36.0;
  static const int contentsSheetMaxPages = 1000;

  // Minimum font sizes & row truncation caps
  static const double smallCodeFontPt = 13.0;
  static const double smallNameFontPt = 8.0;
  static const double smallLocationFontPt = 7.5;
  static const double smallMetaFontPt = 7.5;

  static const double largeCodeFontPt = 22.0;
  static const double largeTypeFontPt = 10.0;
  static const double largeStripFontPt = 9.5;
  static const double largeMetaFontPt = 9.5;
  static const double largeGroupHeaderFontPt = 9.0;
  static const double largeRowFontPt = 9.0;
  static const int largeMaxManifestRows = 16;
  static const int largeMaxVisualLines = 18;

  static const double contentsSheetBodyFontPt = 11.5;
  static const double contentsSheetGroupFontPt = 12.5;

  static const Set<String> _blankMintTokens = {
    '',
    'NONE',
    'N/A',
    'NA',
    '-',
    '--',
    '—',
    'NO MINT MARK',
    'NO MM',
    'NMM',
    'BLANK',
    'NULL',
  };

  /// Responsive 60+ readable header font size for long container codes on 4x6.
  static double largeCodeFontSizeForLength(int codeLength) {
    if (codeLength <= 10) return largeCodeFontPt;
    if (codeLength <= 16) return 15.5;
    if (codeLength <= 28) return 13.0;
    return 12.0;
  }

  static String extractRetailerItemNo(Map<String, dynamic> data) =>
      InventoryItemRecord.extractRetailerItemNo(data);

  /// Normalizes Mint Mark strictly to '' when missing or explicit blank token.
  static String normalizeMintMark(Map<String, dynamic> data) {
    final raw =
        (data['Mint Mark'] ?? data['mint_mark'] ?? data['mintMark'] ?? '')
            .toString()
            .trim()
            .toUpperCase();
    if (_blankMintTokens.contains(raw)) return '';
    return raw;
  }

  /// Normalizes year values (strips numeric `.0` suffixes and compacts ranges for 4x6).
  static String formatLabelYear(dynamic raw, {bool compactFor4x6 = false}) {
    if (raw == null) return '';
    if (raw is num) {
      if (raw % 1 == 0) return raw.toInt().toString();
      final s = raw.toString().trim();
      return s.endsWith('.0') ? s.substring(0, s.length - 2) : s;
    }
    var cleaned = raw.toString().trim();
    if (RegExp(r'^\d{4}\.0+$').hasMatch(cleaned)) {
      cleaned = cleaned.substring(0, 4);
    }
    if (compactFor4x6) {
      final m = RegExp(r'^(\d{4})\s*-\s*(?:19|20)(\d{2})$').firstMatch(cleaned);
      if (m != null) {
        return '${m.group(1)}-${m.group(2)}';
      }
    }
    return cleaned;
  }

  static String formatLabelDenomination(InventoryItemRecord item) {
    final d = item.data;
    final series =
        (d['Program/Series'] ?? d['program_series'] ?? '').toString().trim();
    final denom =
        (d['Denomination'] ?? d['denomination'] ?? '').toString().trim();
    final desc =
        (d['Description'] ?? d['description'] ?? d['Title'] ?? '')
            .toString()
            .trim();

    if (item.collection == 'currency') {
      if (denom.isNotEmpty && desc.isNotEmpty) {
        if (desc.toLowerCase().contains(denom.toLowerCase())) return desc;
        return '$denom $desc';
      }
      return desc.isNotEmpty
          ? desc
          : (denom.isNotEmpty ? denom : 'Banknote');
    }

    if (series.isNotEmpty && denom.isNotEmpty) {
      if (series.toLowerCase().contains(denom.toLowerCase())) return series;
      return '$series $denom';
    }
    if (series.isNotEmpty) return series;
    if (denom.isNotEmpty) return denom;
    if (desc.isNotEmpty) return desc;
    return item.collection == 'world_items' ? 'World Coin' : 'Coin';
  }

  static String _extractGrade(Map<String, dynamic> data) =>
      (data['Condition'] ?? data['condition'] ?? data['Grade'] ?? data['grade'] ?? '')
          .toString()
          .trim();

  static int? _parseYear4Digit(String raw) {
    final m = RegExp(r'\b(1[789]\d{2}|20\d{2})\b').firstMatch(raw.trim());
    if (m == null) return null;
    return int.tryParse(m.group(1)!);
  }

  /// Privacy-locked box QR payload (`AJBOX:<code >`). Carries zero URLs,
  /// zero dollar values, zero PII — scanning requires signing in as owner.
  static String buildPrivacyBoxQrPayload(InventoryContainer container) {
    final code = container.code.trim();
    final key = code.isNotEmpty ? code : container.id.trim();
    return 'AJBOX:$key';
  }

  static String buildContainerQrUrl(
    String containerId, {
    bool usePreviewOriginForQa = false,
    Uri? currentBaseUri,
  }) {
    final encodedId = Uri.encodeComponent(containerId.trim());
    if (usePreviewOriginForQa &&
        currentBaseUri != null &&
        currentBaseUri.hasScheme &&
        currentBaseUri.host.isNotEmpty) {
      return '${currentBaseUri.origin}/?route=Inventory&container=$encodedId';
    }
    return '$canonicalOrigin/?route=Inventory&container=$encodedId';
  }

  static void _guardDemoMode(bool? overrideBrowseDemoMode) {
    final inDemo = overrideBrowseDemoMode ?? GuestSeedService.isBrowseDemoMode;
    if (inDemo) {
      throw StateError('Label printing is disabled in Browse Demo Mode.');
    }
  }

  static String _shortDate(String? iso) {
    final raw = (iso ?? '').trim();
    if (raw.length >= 10) return raw.substring(0, 10);
    return raw.isEmpty ? 'Open' : raw;
  }

  /// Fix A: Only display "Sealed: YYYY-MM-DD" while the container is actively sealed.
  static String _formatSealStatusLine(InventoryContainer container) {
    if (container.isSealed &&
        container.sealedAt != null &&
        container.sealedAt!.trim().isNotEmpty) {
      return 'Sealed: ${_shortDate(container.sealedAt)}';
    }
    final status = container.status.trim().toUpperCase();
    return 'Status: ${status.isEmpty ? "OPEN" : status}';
  }

  static String _formatTamperSealBanner(InventoryContainer container) {
    if (container.isSealed &&
        container.sealSerial != null &&
        container.sealSerial!.trim().isNotEmpty) {
      return 'TAMPER SEAL: ${container.sealSerial!.trim()}';
    }
    return 'TAMPER SEAL: UNSEALED';
  }

  static String _itemEstimatedDollar(InventoryItemRecord item) {
    final d = item.data;
    final raw = d['cpgRetail'] ??
        d['cpg_retail'] ??
        d['AI Estimated Value'] ??
        d['ai_estimated_value'] ??
        d['estimated_value'] ??
        '';
    final s = raw.toString().replaceAll(r'$', '').trim();
    final val = double.tryParse(s.replaceAll(RegExp(r'[^\d.]'), ''));
    if (val != null && val > 0) {
      return '\$${val.toStringAsFixed(0)}';
    }
    return 'Pending';
  }

  static int _compareNaturalCode(String a, String b) {
    final re = RegExp(r'^([A-Za-z]*)(\d+)(.*)$');
    final ma = re.firstMatch(a.trim().toUpperCase());
    final mb = re.firstMatch(b.trim().toUpperCase());
    if (ma != null && mb != null) {
      final pCmp = ma.group(1)!.compareTo(mb.group(1)!);
      if (pCmp != 0) return pCmp;
      final na = int.tryParse(ma.group(2)!) ?? 0;
      final nb = int.tryParse(mb.group(2)!) ?? 0;
      if (na != nb) return na.compareTo(nb);
      return ma.group(3)!.compareTo(mb.group(3)!);
    }
    return a.compareTo(b);
  }

  static String formatGroupHeading({
    required String code,
    required List<LabelItemRow> rows,
    required int totalUnits,
  }) {
    final onlyCoins = rows.every((r) => r.collection == 'coins');
    final unitNoun = onlyCoins
        ? (totalUnits == 1 ? 'coin' : 'coins')
        : (totalUnits == 1 ? 'item' : 'items');
    if (code.isEmpty) {
      return 'Individual / Unassigned Items ($totalUnits $unitNoun)';
    }

    final years =
        rows.map((r) => r.yearNum).whereType<int>().toList()..sort();
    final yearSpan = years.isEmpty
        ? ''
        : (years.first == years.last
            ? '${years.first}'
            : '${years.first}-${years.last}');

    final mintSet = rows.map((r) => r.mintMark).toSet();
    final sharedMint =
        (mintSet.length == 1 && mintSet.first.isNotEmpty) ? mintSet.first : '';

    final denomSet = rows.map((r) => r.denomination).toSet();
    final denomText = denomSet.length == 1 ? denomSet.first : 'Coins';

    final descriptorParts = <String>[
      if (yearSpan.isNotEmpty) yearSpan,
      if (sharedMint.isNotEmpty) sharedMint,
      denomText,
      'Set',
    ];
    return '$code: ${descriptorParts.join(' ')} ($totalUnits $unitNoun)';
  }

  /// Groups active items by normalized Retailer Item No., natural-sorted.
  static List<LabelItemGroup> groupItemsByRetailerSet(
    List<InventoryItemRecord> items,
  ) {
    final buckets = <String, List<LabelItemRow>>{};
    for (final item in items) {
      if (item.isVoided) continue;
      final d = item.data;
      final itemNo = extractRetailerItemNo(d).toUpperCase();
      final yrRaw = formatLabelYear(d['Year'] ?? d['year']);
      final row = LabelItemRow(
        itemId: item.id,
        retailerItemNo: itemNo,
        year: yrRaw,
        yearNum: _parseYear4Digit(yrRaw),
        mintMark: normalizeMintMark(d),
        denomination: formatLabelDenomination(item),
        grade: _extractGrade(d),
        qty: item.inventoriedQty > 0 ? item.inventoriedQty : item.quantity,
        collection: item.collection,
        estValueText: _itemEstimatedDollar(item),
      );
      buckets.putIfAbsent(itemNo, () => <LabelItemRow>[]).add(row);
    }

    final sortedKeys = buckets.keys.toList()
      ..sort((a, b) {
        if (a.isEmpty && b.isEmpty) return 0;
        if (a.isEmpty) return 1;
        if (b.isEmpty) return -1;
        return _compareNaturalCode(a, b);
      });

    final groups = <LabelItemGroup>[];
    for (final key in sortedKeys) {
      final rows = List<LabelItemRow>.from(buckets[key]!)
        ..sort((a, b) {
          final ya = a.yearNum ?? 9999;
          final yb = b.yearNum ?? 9999;
          final yc = ya.compareTo(yb);
          if (yc != 0) return yc;
          final yRawC = a.year.compareTo(b.year);
          if (yRawC != 0) return yRawC;
          final mc = a.mintMark.compareTo(b.mintMark);
          if (mc != 0) return mc;
          final dc = a.denomination.compareTo(b.denomination);
          if (dc != 0) return dc;
          return a.grade.compareTo(b.grade);
        });
      final units = rows.fold<int>(0, (sum, r) => sum + r.qty);
      groups.add(
        LabelItemGroup(
          code: key,
          heading: formatGroupHeading(
            code: key,
            rows: rows,
            totalUnits: units,
          ),
          rows: rows,
          totalUnits: units,
        ),
      );
    }
    return groups;
  }

  static BoxLabelSummary summarizeContainerForLabel(
    InventoryContainer container,
    List<InventoryItemRecord> items,
  ) {
    final groups = groupItemsByRetailerSet(items);
    var totalUnits = 0;
    var totalLines = 0;
    var coinUnits = 0;
    var currencyUnits = 0;
    var worldUnits = 0;
    final denoms = <String>[];
    final years = <int>[];

    for (final g in groups) {
      for (final r in g.rows) {
        totalLines++;
        totalUnits += r.qty;
        if (r.collection == 'currency') {
          currencyUnits += r.qty;
        } else if (r.collection == 'world_items') {
          worldUnits += r.qty;
        } else {
          coinUnits += r.qty;
        }
        if (!denoms.contains(r.denomination)) {
          denoms.add(r.denomination);
        }
        if (r.yearNum != null) {
          years.add(r.yearNum!);
        }
      }
    }

    years.sort();
    final yearRangeText = years.isEmpty
        ? 'Years: Undated'
        : (years.first == years.last
            ? 'Year ${years.first}'
            : 'Years ${years.first}-${years.last}');

    final allCoins = currencyUnits == 0 && worldUnits == 0;
    final unitWord = allCoins
        ? (totalUnits == 1 ? 'coin' : 'coins')
        : (totalUnits == 1 ? 'item' : 'items');
    final totalLabel = 'Total: $totalUnits $unitWord';
    final denominationsText =
        denoms.isEmpty ? 'None recorded' : denoms.join(', ');
    final visualLines = groups.length + totalLines;

    return BoxLabelSummary(
      totalUnits: totalUnits,
      totalLines: totalLines,
      coinUnits: coinUnits,
      currencyUnits: currencyUnits,
      worldUnits: worldUnits,
      totalLabel: totalLabel,
      denominationsText: denominationsText,
      yearRangeText: yearRangeText,
      groups: groups,
      visualLineCount: visualLines,
    );
  }

  static bool needsContentsSheet(List<InventoryItemRecord> items) {
    const dummy = InventoryContainer(
      id: '',
      code: '',
      name: '',
      type: '',
      storageLocation: '',
      status: 'open',
    );
    return summarizeContainerForLabel(dummy, items).visualLineCount >
        largeMaxVisualLines;
  }

  /// Generates a 2.25" x 1.25" (162 x 90 pt) Jadens thermal barcode/QR label.
  static Future<Uint8List> buildSmallLabelPdf({
    required InventoryContainer container,
    required List<InventoryItemRecord> items,
    bool usePreviewOriginForQa = false,
    Uri? currentBaseUri,
    bool? overrideBrowseDemoMode,
    bool compressPdf = true,
    bool privacyLockQr = false,
  }) async {
    _guardDemoMode(overrideBrowseDemoMode);

    final activeItems = items.where((i) => !i.isVoided).toList();
    final qrUrl = privacyLockQr
        ? buildPrivacyBoxQrPayload(container)
        : buildContainerQrUrl(
            container.id,
            usePreviewOriginForQa: usePreviewOriginForQa,
            currentBaseUri: currentBaseUri,
          );

    final doc = pw.Document(compress: compressPdf);
    const format = PdfPageFormat(
      smallLabelWidthPt,
      smallLabelHeightPt,
      marginAll: smallMarginPt,
    );

    final safeCode = truncateWithEllipsis(container.code, 18);
    final safeName = truncateWithEllipsis(
      container.name.isEmpty ? container.type : container.name,
      22,
    );
    final safeLoc = truncateWithEllipsis(
      container.storageLocation.isEmpty
          ? 'Unassigned'
          : container.storageLocation,
      24,
    );
    final dateTag = container.isSealed
        ? 'Sealed ${_shortDate(container.sealedAt)}'
        : 'Open';
    final metaLine = truncateWithEllipsis(
      '${activeItems.length} items | $dateTag',
      24,
    );

    doc.addPage(
      pw.Page(
        pageFormat: format,
        build: (context) => pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.center,
          children: [
            pw.SizedBox(
              width: 94,
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                mainAxisAlignment: pw.MainAxisAlignment.center,
                children: [
                  pw.Text(
                    safeCode,
                    maxLines: 1,
                    style: pw.TextStyle(
                      fontSize: smallCodeFontPt,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  pw.SizedBox(height: 3),
                  pw.Text(
                    safeName,
                    maxLines: 1,
                    style: const pw.TextStyle(fontSize: smallNameFontPt),
                  ),
                  pw.SizedBox(height: 2),
                  pw.Text(
                    safeLoc,
                    maxLines: 1,
                    style: const pw.TextStyle(fontSize: smallLocationFontPt),
                  ),
                  pw.SizedBox(height: 2),
                  pw.Text(
                    metaLine,
                    maxLines: 1,
                    style: const pw.TextStyle(fontSize: smallMetaFontPt),
                  ),
                ],
              ),
            ),
            pw.Spacer(),
            pw.BarcodeWidget(
              barcode: pw.Barcode.qrCode(),
              data: qrUrl,
              width: 56,
              height: 56,
            ),
          ],
        ),
      ),
    );

    return doc.save();
  }

  static List<String> buildLargeManifestLines(
    List<InventoryItemRecord> items, {
    bool includeValues = false,
  }) {
    final activeItems = items.where((i) => !i.isVoided).toList();
    final displayRows = activeItems.take(largeMaxManifestRows).toList();
    final remainingCount = activeItems.length - displayRows.length;
    final lines = <String>[
      for (var idx = 0; idx < displayRows.length; idx++)
        truncateWithEllipsis(
          includeValues
              ? '${idx + 1}. ${displayRows[idx].title} (x${displayRows[idx].inventoriedQty > 0 ? displayRows[idx].inventoriedQty : displayRows[idx].quantity}) ${_itemEstimatedDollar(displayRows[idx])}'
              : '${idx + 1}. ${displayRows[idx].title} (x${displayRows[idx].inventoriedQty > 0 ? displayRows[idx].inventoriedQty : displayRows[idx].quantity})',
          50,
        ),
    ];
    if (remainingCount > 0) {
      lines.add('+ $remainingCount more items -- scan QR for full live list');
    }
    return lines;
  }

  /// Selects leading groups/rows for 4x6 without ever leaving an orphan group
  /// heading at the bottom when [overflowed] is true.
  static ({List<LabelItemGroup> groups, int remainingLines})
      _sliceGroupsFor4x6(BoxLabelSummary summary) {
    final isOverflow = summary.visualLineCount > largeMaxVisualLines;
    if (!isOverflow) {
      return (groups: summary.groups, remainingLines: 0);
    }

    // Keep up to 17 lines (leaving bottom area cleanly for overflow banner).
    const maxLinesWithOverflow = 17;
    var usedLines = 0;
    var renderedRowCount = 0;
    final sliced = <LabelItemGroup>[];

    for (final g in summary.groups) {
      // Need at least 2 visual lines (1 heading + 1 row) to show a group cleanly.
      if (usedLines + 2 > maxLinesWithOverflow) break;
      usedLines += 1; // heading line
      final takeCount = (maxLinesWithOverflow - usedLines).clamp(0, g.rows.length);
      if (takeCount == 0) break;
      final subset = g.rows.take(takeCount).toList();
      usedLines += subset.length;
      renderedRowCount += subset.length;
      sliced.add(
        LabelItemGroup(
          code: g.code,
          heading: g.heading,
          rows: subset,
          totalUnits: subset.fold<int>(0, (s, r) => s + r.qty),
        ),
      );
      if (usedLines >= maxLinesWithOverflow) break;
    }

    return (
      groups: sliced,
      remainingLines: summary.totalLines - renderedRowCount,
    );
  }

  static pw.Widget _buildLargeTableRow({
    required List<String> cells,
    required bool includeValues,
    required bool isHeader,
  }) {
    final widths = includeValues
        ? const [36.0, 34.0, 18.0, 96.0, 34.0, 20.0, 34.0]
        : const [40.0, 36.0, 20.0, 114.0, 38.0, 24.0];
    final style = pw.TextStyle(
      fontSize: isHeader ? 8.5 : largeRowFontPt,
      fontWeight: isHeader ? pw.FontWeight.bold : pw.FontWeight.normal,
    );
    return pw.Container(
      padding: const pw.EdgeInsets.symmetric(vertical: 1.0),
      decoration: isHeader
          ? const pw.BoxDecoration(
              border: pw.Border(
                bottom: pw.BorderSide(width: 0.7),
              ),
            )
          : null,
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.center,
        children: [
          for (var i = 0; i < cells.length; i++)
            pw.SizedBox(
              width: widths[i],
              child: pw.Padding(
                padding: const pw.EdgeInsets.only(right: 2.0),
                child: pw.Text(
                  cells[i],
                  maxLines: 1,
                  textAlign: (i == 5 || (includeValues && i == 6))
                      ? pw.TextAlign.right
                      : pw.TextAlign.left,
                  style: style,
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Generates a 4" x 6" (288 x 432 pt) Jadens shipping/box manifest label
  /// with grouped Retailer Item No. columns, blank MM when none, full container
  /// summary header, Fix A unsealed date guard, Fix B responsive code sizing,
  /// canonical QR, privacy-first zero-PII default, and Contents Sheet overflow.
  static Future<Uint8List> buildLargeLabelPdf({
    required InventoryContainer container,
    required List<InventoryItemRecord> items,
    String? collectorHeaderRaw, // ignored intentionally for zero-PII C6 compliance
    bool includeValues = false,
    bool usePreviewOriginForQa = false,
    Uri? currentBaseUri,
    bool? overrideBrowseDemoMode,
    bool compressPdf = true,
    bool privacyLockQr = false,
  }) async {
    _guardDemoMode(overrideBrowseDemoMode);

    final summary = summarizeContainerForLabel(container, items);
    final sliced = _sliceGroupsFor4x6(summary);
    final hasOverflow = sliced.remainingLines > 0;

    final qrUrl = privacyLockQr
        ? buildPrivacyBoxQrPayload(container)
        : buildContainerQrUrl(
            container.id,
            usePreviewOriginForQa: usePreviewOriginForQa,
            currentBaseUri: currentBaseUri,
          );

    final codeClean = container.code.trim();
    final codeDisplay = truncateWithEllipsis(codeClean, 48);
    final codeFontPt = largeCodeFontSizeForLength(codeClean.length);
    final codeMaxLines = codeClean.length <= 16 ? 1 : 2;

    final doc = pw.Document(compress: compressPdf, title: neutralLabelHeader);
    const format = PdfPageFormat(
      largeLabelWidthPt,
      largeLabelHeightPt,
      marginAll: largeMarginPt,
    );

    doc.addPage(
      pw.Page(
        pageFormat: format,
        build: (context) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(
              neutralLabelHeader,
              maxLines: 1,
              style: pw.TextStyle(
                fontSize: largeMetaFontPt,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
            pw.SizedBox(height: 1.5),
            pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        codeDisplay,
                        maxLines: codeMaxLines,
                        style: pw.TextStyle(
                          fontSize: codeFontPt,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      pw.SizedBox(height: 1.5),
                      pw.Text(
                        truncateWithEllipsis(container.type.toUpperCase(), 24),
                        maxLines: 1,
                        style: pw.TextStyle(
                          fontSize: largeTypeFontPt,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      pw.SizedBox(height: 2),
                      pw.Text(
                        truncateWithEllipsis(
                          container.name.isEmpty
                              ? container.type
                              : container.name,
                          30,
                        ),
                        maxLines: 1,
                        style: pw.TextStyle(
                          fontSize: largeStripFontPt,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      pw.SizedBox(height: 2),
                      pw.Text(
                        truncateWithEllipsis(
                          'LOC: ${container.storageLocation.isEmpty ? "Unassigned" : container.storageLocation}',
                          30,
                        ),
                        maxLines: 1,
                        style: pw.TextStyle(
                          fontSize: largeStripFontPt,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
                pw.SizedBox(width: 6),
                pw.BarcodeWidget(
                  barcode: pw.Barcode.qrCode(),
                  data: qrUrl,
                  width: 82,
                  height: 82,
                ),
              ],
            ),
            pw.SizedBox(height: 2.5),
            pw.Container(
              width: double.infinity,
              padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 3),
              decoration: pw.BoxDecoration(
                border: pw.Border.all(width: 0.9),
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Expanded(
                        child: pw.Text(
                          truncateWithEllipsis(
                            _formatTamperSealBanner(container),
                            30,
                          ),
                          maxLines: 1,
                          style: pw.TextStyle(
                            fontSize: 9.0,
                            fontWeight: pw.FontWeight.bold,
                          ),
                        ),
                      ),
                      pw.SizedBox(width: 4),
                      pw.Text(
                        _formatSealStatusLine(container),
                        maxLines: 1,
                        style: pw.TextStyle(
                          fontSize: 9.0,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  pw.SizedBox(height: 1.5),
                  pw.Text(
                    truncateWithEllipsis(
                      '${summary.totalLabel} | ${summary.yearRangeText}',
                      46,
                    ),
                    maxLines: 1,
                    style: pw.TextStyle(
                      fontSize: 9.0,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  pw.SizedBox(height: 1),
                  pw.Text(
                    truncateWithEllipsis(
                      'Denoms: ${summary.denominationsText}',
                      46,
                    ),
                    maxLines: 1,
                    style: pw.TextStyle(
                      fontSize: 9.0,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
            pw.SizedBox(height: 2.5),
            _buildLargeTableRow(
              cells: includeValues
                  ? const ['Item #', 'Year', 'MM', 'Denomination', 'Grade', 'Qty', 'Est.']
                  : const ['Item #', 'Year', 'MM', 'Denomination', 'Grade', 'Qty'],
              includeValues: includeValues,
              isHeader: true,
            ),
            pw.Expanded(
              child: summary.totalLines == 0
                  ? pw.Padding(
                      padding: const pw.EdgeInsets.only(top: 4),
                      child: pw.Text(
                        'No items recorded in this container yet.',
                        style: const pw.TextStyle(fontSize: largeRowFontPt),
                      ),
                    )
                  : pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        for (final g in sliced.groups) ...[
                          pw.Container(
                            width: double.infinity,
                            color: PdfColors.grey200,
                            padding: const pw.EdgeInsets.symmetric(
                              horizontal: 2,
                              vertical: 1.2,
                            ),
                            child: pw.Text(
                              truncateWithEllipsis(g.heading, 56),
                              maxLines: 1,
                              style: pw.TextStyle(
                                fontSize: largeGroupHeaderFontPt,
                                fontWeight: pw.FontWeight.bold,
                              ),
                            ),
                          ),
                          for (final r in g.rows)
                            _buildLargeTableRow(
                              cells: [
                                truncateWithEllipsis(r.retailerItemNo, 8),
                                truncateWithEllipsis(
                                  formatLabelYear(r.year, compactFor4x6: true),
                                  8,
                                ),
                                truncateWithEllipsis(r.mintMark, 4),
                                truncateWithEllipsis(
                                  r.denomination,
                                  includeValues ? 20 : 24,
                                ),
                                truncateWithEllipsis(r.grade, 7),
                                '${r.qty}',
                                if (includeValues) r.estValueText,
                              ],
                              includeValues: includeValues,
                              isHeader: false,
                            ),
                        ],
                        if (hasOverflow) ...[
                          pw.Spacer(),
                          pw.Container(
                            width: double.infinity,
                            padding: const pw.EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 3,
                            ),
                            decoration: pw.BoxDecoration(
                              color: PdfColors.grey100,
                              border: pw.Border.all(width: 1.0),
                            ),
                            child: pw.Text(
                              'Full list on contents sheet (+${sliced.remainingLines} more items)',
                              maxLines: 1,
                              style: pw.TextStyle(
                                fontSize: 9.5,
                                fontWeight: pw.FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
            ),
            pw.Divider(height: 3, thickness: 0.5),
            pw.Text(
              'Scan QR -> Sign in -> Single-container view',
              maxLines: 1,
              style: const pw.TextStyle(fontSize: 8.5),
            ),
          ],
        ),
      ),
    );

    return doc.save();
  }

  /// Generates an 8.5" x 11" Letter Contents Sheet to place inside a sealed
  /// box (especially when 4x6 overflows), with 60+ Large Print typography
  /// (>= 11.5pt body text), grouped Retailer sets, canonical QR, zero collector
  /// PII, and manual signature/date verification lines.
  static Future<Uint8List> buildContentsSheetPdf({
    required InventoryContainer container,
    required List<InventoryItemRecord> items,
    bool includeValues = false,
    bool usePreviewOriginForQa = false,
    Uri? currentBaseUri,
    bool? overrideBrowseDemoMode,
    bool compressPdf = true,
    bool privacyLockQr = false,
  }) async {
    _guardDemoMode(overrideBrowseDemoMode);

    final summary = summarizeContainerForLabel(container, items);
    final qrUrl = privacyLockQr
        ? buildPrivacyBoxQrPayload(container)
        : buildContainerQrUrl(
            container.id,
            usePreviewOriginForQa: usePreviewOriginForQa,
            currentBaseUri: currentBaseUri,
          );
    final codeDisplay = truncateWithEllipsis(container.code.trim(), 48);

    final doc = pw.Document(
      compress: compressPdf,
      title: neutralContentsSheetTitle,
    );

    final colWidths = includeValues
        ? <int, pw.TableColumnWidth>{
            0: const pw.FixedColumnWidth(72),
            1: const pw.FixedColumnWidth(46),
            2: const pw.FixedColumnWidth(36),
            3: const pw.FlexColumnWidth(2.6),
            4: const pw.FixedColumnWidth(68),
            5: const pw.FixedColumnWidth(36),
            6: const pw.FixedColumnWidth(54),
          }
        : <int, pw.TableColumnWidth>{
            0: const pw.FixedColumnWidth(80),
            1: const pw.FixedColumnWidth(50),
            2: const pw.FixedColumnWidth(42),
            3: const pw.FlexColumnWidth(3.0),
            4: const pw.FixedColumnWidth(74),
            5: const pw.FixedColumnWidth(40),
          };

    pw.Widget cellText(
      String text, {
      bool bold = false,
      pw.TextAlign align = pw.TextAlign.left,
    }) =>
        pw.Padding(
          padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
          child: pw.Text(
            text,
            textAlign: align,
            style: pw.TextStyle(
              fontSize: contentsSheetBodyFontPt,
              fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
            ),
          ),
        );

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.letter,
        margin: const pw.EdgeInsets.all(contentsSheetMarginPt),
        maxPages: contentsSheetMaxPages,
        footer: (ctx) => pw.Container(
          padding: const pw.EdgeInsets.only(top: 6),
          decoration: const pw.BoxDecoration(
            border: pw.Border(
              top: pw.BorderSide(color: PdfColors.grey400, width: 0.6),
            ),
          ),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(
                '$neutralContentsSheetTitle | $codeDisplay | Scan QR for live container',
                style: const pw.TextStyle(fontSize: 10.5),
              ),
              pw.Text(
                'Page ${ctx.pageNumber} of ${ctx.pagesCount}',
                style: pw.TextStyle(
                  fontSize: 10.5,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
        build: (ctx) => [
          // Header card with box details + canonical QR
          pw.Container(
            padding: const pw.EdgeInsets.all(10),
            decoration: pw.BoxDecoration(
              border: pw.Border.all(width: 1.0),
            ),
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        neutralContentsSheetTitle,
                        style: pw.TextStyle(
                          fontSize: 18.0,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      pw.SizedBox(height: 4),
                      pw.Text(
                        '$codeDisplay - ${container.name.isEmpty ? container.type : container.name}',
                        maxLines: 2,
                        style: pw.TextStyle(
                          fontSize: 16.0,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      pw.SizedBox(height: 3),
                      pw.Text(
                        'Location: ${container.storageLocation.isEmpty ? "Unassigned" : container.storageLocation} | Type: ${container.type}',
                        style: const pw.TextStyle(fontSize: 11.5),
                      ),
                      pw.SizedBox(height: 2),
                      pw.Text(
                        '${_formatTamperSealBanner(container)} | ${_formatSealStatusLine(container)}',
                        style: pw.TextStyle(
                          fontSize: 11.5,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      pw.SizedBox(height: 2),
                      pw.Text(
                        '${summary.totalLabel} | ${summary.yearRangeText} | Denoms: ${summary.denominationsText}',
                        style: pw.TextStyle(
                          fontSize: 11.5,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
                pw.SizedBox(width: 12),
                pw.BarcodeWidget(
                  barcode: pw.Barcode.qrCode(),
                  data: qrUrl,
                  width: 90,
                  height: 90,
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 12),
          if (summary.groups.isEmpty)
            pw.Text(
              'No items recorded in this container yet.',
              style: const pw.TextStyle(fontSize: contentsSheetBodyFontPt),
            )
          else
            for (final g in summary.groups) ...[
              pw.Container(
                width: double.infinity,
                color: PdfColors.blueGrey50,
                padding: const pw.EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 5,
                ),
                child: pw.Text(
                  g.heading,
                  style: pw.TextStyle(
                    fontSize: contentsSheetGroupFontPt,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
              ),
              pw.Table(
                border: pw.TableBorder.all(
                  color: PdfColors.grey400,
                  width: 0.6,
                ),
                columnWidths: colWidths,
                children: [
                  pw.TableRow(
                    decoration:
                        const pw.BoxDecoration(color: PdfColors.grey200),
                    children: [
                      cellText('Item #', bold: true),
                      cellText('Year', bold: true),
                      cellText('MM', bold: true),
                      cellText('Denomination', bold: true),
                      cellText('Grade', bold: true),
                      cellText('Qty', bold: true, align: pw.TextAlign.right),
                      if (includeValues)
                        cellText('Est.', bold: true, align: pw.TextAlign.right),
                    ],
                  ),
                  for (final r in g.rows)
                    pw.TableRow(
                      children: [
                        cellText(r.retailerItemNo),
                        cellText(r.year),
                        cellText(r.mintMark),
                        cellText(r.denomination),
                        cellText(r.grade),
                        cellText('${r.qty}', align: pw.TextAlign.right),
                        if (includeValues)
                          cellText(r.estValueText, align: pw.TextAlign.right),
                      ],
                    ),
                ],
              ),
              pw.SizedBox(height: 10),
            ],
          pw.SizedBox(height: 14),
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.all(12),
            decoration: pw.BoxDecoration(
              border: pw.Border.all(width: 0.9),
            ),
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [
                pw.Text(
                  'Verified By (Signature): ',
                  style: pw.TextStyle(
                    fontSize: 12.0,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.Expanded(
                  flex: 3,
                  child: pw.Container(
                    height: 14,
                    decoration: const pw.BoxDecoration(
                      border: pw.Border(
                        bottom: pw.BorderSide(width: 0.9),
                      ),
                    ),
                  ),
                ),
                pw.SizedBox(width: 16),
                pw.Text(
                  'Date: ',
                  style: pw.TextStyle(
                    fontSize: 12.0,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.Expanded(
                  flex: 1,
                  child: pw.Container(
                    height: 14,
                    decoration: const pw.BoxDecoration(
                      border: pw.Border(
                        bottom: pw.BorderSide(width: 0.9),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );

    return doc.save();
  }

  static Future<void> printLabelPdf(Uint8List bytes, String jobName) async {
    await Printing.layoutPdf(
      name: jobName,
      onLayout: (_) async => bytes,
    );
  }
}
