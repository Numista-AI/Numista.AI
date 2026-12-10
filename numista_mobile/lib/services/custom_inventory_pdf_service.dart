import 'dart:typed_data';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../models/custom_print_config.dart';
import '../utils/inventory_label_sanitizer.dart';
import '../utils/sold_item.dart';
import 'backup_export_stub.dart'
    if (dart.library.js_interop) 'backup_export_web.dart' as dl_impl;
import 'guest_seed_service.dart';

class PrintCancelToken {
  bool _cancelled = false;
  bool get isCancelled => _cancelled;
  void cancel() => _cancelled = true;
}

class PrintCancelledException implements Exception {
  final String message;
  const PrintCancelledException([this.message = 'Print generation cancelled.']);
  @override
  String toString() => message;
}

class CustomPrintRow {
  final String groupKey;
  final String groupTitle;
  final int groupOrder;
  final String year;
  final int yearSortNum;
  final String denomination;
  final String themeDescription;
  final String mintMark;
  final String grade;
  final String quantity;
  final String boxLocation;
  final String costPaid;
  final String estimatedValue;
  final String purchaseDate;
  final String personalRef;
  final String metalContent;
  final String personalNotes;

  const CustomPrintRow({
    required this.groupKey,
    required this.groupTitle,
    required this.groupOrder,
    required this.year,
    required this.yearSortNum,
    required this.denomination,
    required this.themeDescription,
    required this.mintMark,
    required this.grade,
    required this.quantity,
    required this.boxLocation,
    required this.costPaid,
    required this.estimatedValue,
    required this.purchaseDate,
    required this.personalRef,
    required this.metalContent,
    required this.personalNotes,
  });

  String valueFor(PrintColumnId col) {
    switch (col) {
      case PrintColumnId.checkBox:
        return '[ ]';
      case PrintColumnId.year:
        return year;
      case PrintColumnId.denomination:
        return denomination;
      case PrintColumnId.themeDescription:
        return themeDescription;
      case PrintColumnId.mintMark:
        return mintMark;
      case PrintColumnId.grade:
        return grade;
      case PrintColumnId.quantity:
        return quantity;
      case PrintColumnId.boxLocation:
        return boxLocation;
      case PrintColumnId.costPaid:
        return costPaid;
      case PrintColumnId.estimatedValue:
        return estimatedValue;
      case PrintColumnId.purchaseDate:
        return purchaseDate;
      case PrintColumnId.personalRef:
        return personalRef;
      case PrintColumnId.metalContent:
        return metalContent;
      case PrintColumnId.personalNotes:
        return personalNotes;
    }
  }
}

class CustomPrintGroup {
  final String key;
  final String title;
  final int order;
  final List<CustomPrintRow> rows;

  const CustomPrintGroup({
    required this.key,
    required this.title,
    required this.order,
    required this.rows,
  });
}

class CustomInventoryPdfService {
  CustomInventoryPdfService._();

  static const String neutralDocumentTitle = 'Physical Inventory Checklist';
  static const double largePrintBodyFontPt = 11.5;
  static const double compactBodyFontPt = 9.0;
  static const int pdfMaxPagesCap = 1000;
  static const int yieldBatchSize = 250;
  static const int _tableChunkSize = 80;
  static const Set<String> _placeholders = {
    '',
    'unmapped',
    'none',
    'n/a',
    'null',
    'unknown',
    'na',
  };

  static void _guardDemoMode(bool? overrideBrowseDemoMode) {
    final inDemo = overrideBrowseDemoMode ?? GuestSeedService.isBrowseDemoMode;
    if (inDemo) {
      throw StateError('Custom inventory printing is disabled in Browse Demo Mode.');
    }
  }

  static void _throwIfCancelled(PrintCancelToken? token) {
    if (token != null && token.isCancelled) {
      throw const PrintCancelledException();
    }
  }

  static String _clean(dynamic raw) {
    if (raw == null) return '';
    final collapsed = raw.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    if (_placeholders.contains(collapsed.toLowerCase())) return '';
    return collapsed;
  }

  static String _stripInvoiceNoise(String s) {
    var out = s
        .replaceAll(RegExp(r'\s*\|\s*Taxable Item', caseSensitive: false), '')
        .replaceAll(RegExp(r'\s*\|\s*Tax Free Item', caseSensitive: false), '')
        .replaceAll(RegExp(r'\bTaxable Item\b', caseSensitive: false), '')
        .replaceAll(RegExp(r'\bTax Free Item\b', caseSensitive: false), '');
    out = out.replaceAll(RegExp(r'\s*\|\s*$'), '');
    return out.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
  }

  static int _parseYearNum(String year) {
    final m = RegExp(r'(\d{4})').firstMatch(year);
    if (m != null) {
      return int.tryParse(m.group(1)!) ?? 9999;
    }
    return 9999;
  }

  static String _cleanThemeDescription(Map<String, dynamic> data) {
    final desc = _stripInvoiceNoise(_clean(data['Description'] ?? data['description']));
    final series = _stripInvoiceNoise(_clean(data['Program/Series'] ?? data['Series/Issuer']));
    final theme = _stripInvoiceNoise(_clean(data['Theme/Subject'] ?? data['Title']));
    final parts = <String>[];
    for (final cand in [desc, series, theme]) {
      if (cand.isEmpty) continue;
      final cl = cand.toLowerCase();
      final alreadyCovered = parts.any(
        (p) => p.toLowerCase() == cl || (cl.length > 4 && p.toLowerCase().contains(cl)),
      );
      if (alreadyCovered) continue;
      parts.removeWhere((p) => p.length > 4 && cl.contains(p.toLowerCase()));
      parts.add(cand);
    }
    final joined = parts.isEmpty ? 'Unspecified Item' : parts.join(' - ');
    return truncateWithEllipsis(joined, 160);
  }

  static String _cleanGrade(Map<String, dynamic> data) {
    final cond = _clean(data['Condition'] ?? data['condition']);
    final svc = _clean(data['Grading Service'] ?? data['grading_service']);
    if (svc.isNotEmpty && !cond.toLowerCase().contains(svc.toLowerCase())) {
      return cond.isNotEmpty ? '$cond ($svc)' : svc;
    }
    return cond.isEmpty ? '-' : cond;
  }

  static String _cleanQty(Map<String, dynamic> data) {
    final raw = data['Quantity'] ?? data['quantity'];
    if (raw == null || raw.toString().trim().isEmpty) return '1';
    final d = double.tryParse(raw.toString().trim());
    if (d == null) return _clean(raw).isEmpty ? '1' : _clean(raw);
    if (d == d.roundToDouble()) return d.toInt().toString();
    return d.toString();
  }

  static String _cleanBoxLocation(Map<String, dynamic> data) {
    final code = _clean(data['container_code']);
    final loc = _clean(data['Storage Location'] ?? data['storage_location']);
    if (code.isNotEmpty && loc.isNotEmpty) return '$code · $loc';
    if (code.isNotEmpty) return code;
    return loc;
  }

  /// Client-safe estimated value ONLY (never reads greysheetBid/Ask/Gsid/cpgRetail).
  static String _cleanEstimatedValue(Map<String, dynamic> data) {
    final aiStr = _clean(data['ai_estimated_value'] ?? data['AI Estimated Value']);
    if (aiStr.isNotEmpty && aiStr.toLowerCase() != 'pending') {
      return aiStr;
    }
    final est = data['estimated_value'];
    if (est is num && est > 0) {
      return '\$${est.toStringAsFixed(2)}';
    }
    return aiStr.isNotEmpty ? aiStr : '';
  }

  static ({String key, String title, int order}) _classifyDenominationGroup(
    String collection,
    Map<String, dynamic> data,
  ) {
    final cat = _clean(data['category']).toLowerCase();
    final denom = _clean(data['Denomination'] ?? data['denomination']).toLowerCase();
    final full =
        '$denom ${_clean(data['Program/Series']).toLowerCase()} ${_clean(data['Description']).toLowerCase()}';
    final isCurrency = collection == 'currency' ||
        cat == 'currency' ||
        cat == 'paper_currency' ||
        (full.contains('note') &&
            !full.contains('cent') &&
            !full.contains('quarter') &&
            !full.contains('dime')) ||
        full.contains('silver cert') ||
        full.contains('legal tender') ||
        full.contains('red seal') ||
        full.contains('blue seal') ||
        full.contains('banknote');

    if (isCurrency) {
      return (key: '10_Paper_Currency', title: 'Paper Currency', order: 10);
    }
    if ((full.contains('proof set') ||
            full.contains('mint set') ||
            full.contains('year set') ||
            full.contains('decade set')) &&
        !{'cent', 'nickel', 'dime', 'quarter', 'half dollar', 'dollar'}
            .contains(denom)) {
      return (
        key: '09_Other_Sets_Bullion',
        title: 'Gold, Bullion, Sets & Other Coins',
        order: 9,
      );
    }
    if (full.contains('half dime') ||
        denom == '5c' ||
        denom.contains('five cents') ||
        denom.contains('5 cents') ||
        full.contains('nickel')) {
      return (key: '03_Nickels', title: 'Nickels & Half Dimes (5c)', order: 3);
    }
    if (full.contains('two cent') ||
        denom.contains('2c') ||
        full.contains('three cent') ||
        denom.contains('3c')) {
      return (key: '02_Two_Three_Cents', title: 'Two & Three Cents (2c / 3c)', order: 2);
    }
    if (full.contains('twenty cent') || denom.contains('20c')) {
      return (key: '05_Twenty_Cents', title: 'Twenty Cents (20c)', order: 5);
    }
    if (full.contains('half dollar') ||
        denom.contains('50c') ||
        full.contains('50 cent') ||
        full.contains('half-dollar')) {
      return (key: '07_Half_Dollars', title: 'Half Dollars (50c)', order: 7);
    }
    if (full.contains('quarter') || denom.contains('25c') || full.contains('qtr')) {
      return (key: '06_Quarters', title: 'Quarters (25c)', order: 6);
    }
    if (full.contains('dime') || denom.contains('10c')) {
      return (key: '04_Dimes', title: 'Dimes (10c)', order: 4);
    }
    if (denom.contains('cent') ||
        full.contains('penny') ||
        full.contains('pennies') ||
        denom.contains('1c')) {
      return (key: '01_Cents', title: 'Cents (1c)', order: 1);
    }
    if (full.contains('dollar') ||
        denom.contains(r'$1') ||
        full.contains('morgan') ||
        full.contains('peace') ||
        full.contains('eagle')) {
      return (key: '08_Dollars', title: r'Dollars ($1)', order: 8);
    }
    return (
      key: '09_Other_Sets_Bullion',
      title: 'Gold, Bullion, Sets & Other Coins',
      order: 9,
    );
  }

  /// Normalizes, filters (`isVoidedItem`, `isSoldItem`), groups, and sorts raw Firestore item maps.
  static List<CustomPrintGroup> buildGroupedRows({
    required List<Map<String, dynamic>> rawItems,
    required CustomPrintConfig config,
  }) {
    final groupedMap = <String, List<CustomPrintRow>>{};
    final groupTitles = <String, String>{};
    final groupOrders = <String, int>{};

    for (final raw in rawItems) {
      if (isVoidedItem(raw)) continue;
      if (!config.includeSoldItems && isSoldItem(raw)) continue;
      final itemType =
          _clean(raw['item_type'] ?? raw['Item Type']).toLowerCase();
      if (raw['is_supply'] == true || itemType == 'supply') continue;

      final col = _clean(raw['_collection']).toLowerCase();
      final effectiveCol = col.isNotEmpty
          ? col
          : (_clean(raw['currency_type']).isNotEmpty ||
                  _clean(raw['category']).toLowerCase() == 'currency'
              ? 'currency'
              : 'coins');

      if (config.scope == PrintCollectionScope.coins && effectiveCol == 'currency') {
        continue;
      }
      if (config.scope == PrintCollectionScope.currency && effectiveCol != 'currency') {
        continue;
      }

      final yearStr = _clean(raw['Year'] ?? raw['year']).replaceAll(RegExp(r'\.0+$'), '');
      final denomRaw = _clean(raw['Denomination'] ?? raw['denomination']);
      final denomDisplay = denomRaw.isNotEmpty
          ? denomRaw
          : (effectiveCol == 'currency' ? 'Currency Note' : 'Unspecified');
      final descDisplay = _cleanThemeDescription(raw);
      final mm = _clean(raw['Mint Mark'] ?? raw['mint_mark']).toUpperCase();
      final grade = _cleanGrade(raw);
      final qty = _cleanQty(raw);
      final boxLoc = _cleanBoxLocation(raw);
      final cost = _clean(raw['Cost'] ?? raw['cost']);
      final estVal = _cleanEstimatedValue(raw);
      final pDate = _clean(raw['Purchase Date'] ?? raw['purchase_date']);
      final pRef = _clean(raw['Personal Ref #'] ?? raw['personal_ref']);
      final metal = _clean(raw['Metal Content'] ?? raw['metal_content']);
      final pNotes = _clean(raw['Personal Notes'] ?? raw['personal_notes']);

      late final String gKey;
      late final String gTitle;
      late final int gOrder;

      switch (config.grouping) {
        case PrintGroupingMode.denomination:
          final cls = _classifyDenominationGroup(effectiveCol, raw);
          gKey = cls.key;
          gTitle = cls.title;
          gOrder = cls.order;
          break;
        case PrintGroupingMode.year:
          final yNum = _parseYearNum(yearStr);
          gKey = yNum == 9999 ? '9999_Undated' : yNum.toString();
          gTitle = yNum == 9999 ? 'Undated' : 'Year $yNum';
          gOrder = yNum;
          break;
        case PrintGroupingMode.programSeries:
          final series = _clean(raw['Program/Series'] ?? raw['Series/Issuer']);
          gTitle = series.isNotEmpty ? series : 'Other / Uncategorized';
          gKey = gTitle.toLowerCase();
          gOrder = series.isEmpty ? 1 : 0;
          break;
        case PrintGroupingMode.boxLocation:
          gTitle = boxLoc.isNotEmpty ? boxLoc : 'Unassigned Container / Box';
          gKey = gTitle.toLowerCase();
          gOrder = boxLoc.isEmpty ? 1 : 0;
          break;
        case PrintGroupingMode.alphabetical:
          gKey = 'all_alpha';
          gTitle = 'All Selected Items (Alphabetical)';
          gOrder = 0;
          break;
      }

      groupTitles[gKey] = gTitle;
      groupOrders[gKey] = gOrder;
      groupedMap.putIfAbsent(gKey, () => <CustomPrintRow>[]).add(
            CustomPrintRow(
              groupKey: gKey,
              groupTitle: gTitle,
              groupOrder: gOrder,
              year: yearStr.isEmpty ? '-' : yearStr,
              yearSortNum: _parseYearNum(yearStr),
              denomination: denomDisplay,
              themeDescription: descDisplay,
              mintMark: mm,
              grade: grade,
              quantity: qty,
              boxLocation: boxLoc,
              costPaid: cost,
              estimatedValue: estVal,
              purchaseDate: pDate,
              personalRef: pRef,
              metalContent: metal,
              personalNotes: pNotes,
            ),
          );
    }

    final groups = <CustomPrintGroup>[];
    for (final entry in groupedMap.entries) {
      final rows = entry.value;
      rows.sort((a, b) {
        if (config.grouping == PrintGroupingMode.alphabetical) {
          final dc = a.themeDescription
              .toLowerCase()
              .compareTo(b.themeDescription.toLowerCase());
          if (dc != 0) return dc;
        }
        final yc = a.yearSortNum.compareTo(b.yearSortNum);
        if (yc != 0) return yc;
        final mc = a.mintMark.compareTo(b.mintMark);
        if (mc != 0) return mc;
        return a.themeDescription
            .toLowerCase()
            .compareTo(b.themeDescription.toLowerCase());
      });
      groups.add(
        CustomPrintGroup(
          key: entry.key,
          title: groupTitles[entry.key] ?? entry.key,
          order: groupOrders[entry.key] ?? 99,
          rows: rows,
        ),
      );
    }

    groups.sort((a, b) {
      final oc = a.order.compareTo(b.order);
      if (oc != 0) return oc;
      return a.title.toLowerCase().compareTo(b.title.toLowerCase());
    });
    return groups;
  }

  static int estimatePageCount(int rowCount, CustomPrintConfig config) {
    if (rowCount <= 0) return 1;
    final rowsPerPage =
        config.density == PrintDensity.largePrint60Plus11pt ? 14 : 26;
    final bodyPages = (rowCount / rowsPerPage).ceil();
    return bodyPages + (config.includeCoverToc ? 1 : 0);
  }

  static double _measureHelveticaWidthPt(String text, double fontPt) {
    var units = 0.0;
    for (final cu in text.codeUnits) {
      if (cu == 32 ||
          cu == 105 ||
          cu == 108 ||
          cu == 73 ||
          cu == 46 ||
          cu == 44 ||
          cu == 45 ||
          cu == 47 ||
          cu == 124) {
        units += 0.28;
      } else if (cu == 102 || cu == 106 || cu == 114 || cu == 116) {
        units += 0.34;
      } else if (cu == 109 || cu == 119 || cu == 77 || cu == 87) {
        units += 0.80;
      } else if (cu >= 65 && cu <= 90) {
        units += 0.67;
      } else if (cu >= 48 && cu <= 57) {
        units += 0.56;
      } else {
        units += 0.52;
      }
    }
    return units * fontPt;
  }

  static int _estimateWrappedLines(
    String text,
    double contentWidthPt,
    double fontPt,
  ) {
    final clean = text.trim();
    if (clean.isEmpty || contentWidthPt <= 4.0) return 1;
    final spaceW = 0.28 * fontPt;
    var lines = 1;
    var lineW = 0.0;
    for (final word in clean.split(RegExp(r'\s+'))) {
      if (word.isEmpty) continue;
      final wordW = _measureHelveticaWidthPt(word, fontPt);
      if (wordW > contentWidthPt) {
        if (lineW > 0) {
          lines++;
          lineW = 0.0;
        }
        final chunks = (wordW / contentWidthPt).ceil();
        lines += chunks - 1;
        lineW = wordW - ((chunks - 1) * contentWidthPt);
      } else if (lineW == 0.0) {
        lineW = wordW;
      } else if (lineW + spaceW + wordW <= contentWidthPt) {
        lineW += spaceW + wordW;
      } else {
        lines++;
        lineW = wordW;
      }
    }
    return lines < 1 ? 1 : lines;
  }

  /// Accurately estimates rendered PDF page count across per-group `MultiPage`
  /// sections, orientation height, wrapped cell heights, and multi-page TOC.
  static int estimatePageCountForGroups(
    List<CustomPrintGroup> groups,
    CustomPrintConfig config,
  ) {
    if (groups.isEmpty) return 1;

    final isLarge = config.density == PrintDensity.largePrint60Plus11pt;
    final isLandscape = config.orientation == PrintOrientation.landscape;
    final rowFontPt = isLarge ? largePrintBodyFontPt : compactBodyFontPt;
    final rowPadV = isLarge ? 5.0 : 2.8;
    final lineHeightPt = rowFontPt * 1.16;

    final pageHeightPt = isLandscape ? 612.0 : 792.0;
    final groupHeaderH = isLarge ? 33.0 : 29.0;
    final footerH = isLarge ? 20.0 : 18.0;
    final tableHeaderH = (rowFontPt * 1.18) + 10.0;
    // Margin top 30 + bottom 36 = 66pt.
    final usableDataHeightPt =
        pageHeightPt - 66.0 - groupHeaderH - footerH - tableHeaderH;

    final cols = config.selectedColumns;
    final rawSum = cols.fold<double>(
      0.0,
      (s, c) => s + (kPrintColumnSpecs[c]?.minWidthPt ?? 60.0),
    );
    final usableWidthPt = config.usablePageWidthPt;
    final scale = rawSum > 0 ? usableWidthPt / rawSum : 1.0;
    final colInnerWidths = <double>[
      for (final c in cols)
        (((kPrintColumnSpecs[c]?.minWidthPt ?? 60.0) * scale)
                    .clamp(22.0, usableWidthPt) -
                8.0)
            .clamp(12.0, usableWidthPt),
    ];

    var tocPages = 0;
    if (config.includeCoverToc) {
      final tocUsablePt = pageHeightPt - 72.0 - footerH - 58.0 - 26.0;
      final tocRowH = isLarge ? 22.0 : 19.5;
      final tocRowsPerPage = (tocUsablePt / tocRowH).floor().clamp(6, 60);
      tocPages = (groups.length / tocRowsPerPage).ceil();
    }

    var bodyPages = 0;
    for (final group in groups) {
      if (group.rows.isEmpty) {
        bodyPages += 1;
        continue;
      }
      var groupPages = 1;
      var usedY = 0.0;
      for (var idx = 0; idx < group.rows.length; idx++) {
        final row = group.rows[idx];
        // Every 80-row sub-table starts with a repeated header row.
        if (idx > 0 && idx % _tableChunkSize == 0) {
          if (usedY + tableHeaderH + (lineHeightPt + 2 * rowPadV) >
              usableDataHeightPt) {
            groupPages++;
            usedY = 0.0;
          } else {
            usedY += tableHeaderH;
          }
        }

        var maxLines = 1;
        for (var cIdx = 0; cIdx < cols.length; cIdx++) {
          final col = cols[cIdx];
          if (col == PrintColumnId.checkBox) continue;
          final spec = kPrintColumnSpecs[col]!;
          final text = truncateWithEllipsis(row.valueFor(col), spec.maxChars);
          final lines = _estimateWrappedLines(
            text,
            colInnerWidths[cIdx],
            rowFontPt,
          );
          if (lines > maxLines) maxLines = lines;
        }
        final rowH = (maxLines * lineHeightPt) + (2 * rowPadV) + 0.5;
        if (usedY > 0 && usedY + rowH > usableDataHeightPt) {
          groupPages++;
          usedY = rowH;
        } else {
          usedY += rowH;
        }
      }
      bodyPages += groupPages;
    }

    return tocPages + bodyPages;
  }

  static int estimatePageCountForItems(
    List<Map<String, dynamic>> rawItems,
    CustomPrintConfig config,
  ) {
    final groups = buildGroupedRows(rawItems: rawItems, config: config);
    return estimatePageCountForGroups(groups, config);
  }

  static Map<int, pw.TableColumnWidth> _buildColumnWidths(
    CustomPrintConfig config,
  ) {
    final cols = config.selectedColumns;
    final rawSum = cols.fold<double>(
      0.0,
      (s, c) => s + (kPrintColumnSpecs[c]?.minWidthPt ?? 60.0),
    );
    final usable = config.usablePageWidthPt;
    final scale = rawSum > 0 ? usable / rawSum : 1.0;
    return {
      for (var i = 0; i < cols.length; i++)
        i: pw.FixedColumnWidth(
          ((kPrintColumnSpecs[cols[i]]?.minWidthPt ?? 60.0) * scale)
              .clamp(22.0, usable),
        ),
    };
  }

  /// Strict CSV formula-injection neutralization (GEM Build Note #3: inspects trimLeft()
  /// and covers =, +, -, @, \t, \r including leading-whitespace bypasses).
  static String escapeCsvCell(String raw) {
    var safe = raw;
    final trimmed = safe.trimLeft();
    const dangerLeads = ['=', '+', '-', '@', '\t', '\r'];
    final startsRaw =
        safe.isNotEmpty && dangerLeads.any((p) => safe.startsWith(p));
    final startsTrimmed =
        trimmed.isNotEmpty && dangerLeads.any((p) => trimmed.startsWith(p));
    if (startsRaw || startsTrimmed) {
      safe = "'$safe";
    }
    final escaped = safe.replaceAll('"', '""');
    if (escaped.contains(',') ||
        escaped.contains('"') ||
        escaped.contains('\n') ||
        escaped.contains('\r')) {
      return '"$escaped"';
    }
    return escaped;
  }

  static String generateCsvString({
    required List<Map<String, dynamic>> rawItems,
    required CustomPrintConfig config,
    bool? overrideBrowseDemoMode,
  }) {
    _guardDemoMode(overrideBrowseDemoMode);
    final groups = buildGroupedRows(rawItems: rawItems, config: config);
    final sb = StringBuffer();
    final header = <String>[
      'Group',
      for (final col in config.selectedColumns)
        kPrintColumnSpecs[col]?.shortHeader ?? col.name,
    ];
    sb.write(header.map(escapeCsvCell).join(','));
    sb.write('\n');

    for (final g in groups) {
      for (final row in g.rows) {
        final cells = <String>[
          g.title,
          for (final col in config.selectedColumns)
            row.valueFor(col),
        ];
        sb.write(cells.map(escapeCsvCell).join(','));
        sb.write('\n');
      }
    }
    return sb.toString();
  }

  static pw.Widget _buildCellWidget(
    CustomPrintRow row,
    PrintColumnId col,
    pw.TextStyle cellStyle, {
    bool isLarge = true,
  }) {
    final spec = kPrintColumnSpecs[col]!;
    if (col == PrintColumnId.checkBox) {
      final boxSize = isLarge ? 12.0 : 10.0;
      return pw.Center(
        child: pw.Container(
          width: boxSize,
          height: boxSize,
          decoration: pw.BoxDecoration(
            color: PdfColors.white,
            border: pw.Border.all(color: PdfColor.fromInt(0xFF1E293B), width: 1.0),
          ),
        ),
      );
    }
    final text = truncateWithEllipsis(row.valueFor(col), spec.maxChars);
    return pw.Align(
      alignment:
          spec.alignCenter ? pw.Alignment.center : pw.Alignment.centerLeft,
      child: pw.Text(
        text,
        style: cellStyle,
        textAlign: spec.alignCenter ? pw.TextAlign.center : pw.TextAlign.left,
      ),
    );
  }

  static pw.TableRow _buildHeaderRow(
    CustomPrintConfig config,
    pw.TextStyle thStyle,
  ) {
    return pw.TableRow(
      repeat: true,
      decoration: pw.BoxDecoration(
        color: PdfColor.fromInt(0xFFE2E8F0),
        border: const pw.Border(
          bottom: pw.BorderSide(color: PdfColor.fromInt(0xFF475569), width: 1.0),
        ),
      ),
      children: [
        for (final col in config.selectedColumns)
          pw.Padding(
            padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 5),
            child: pw.Align(
              alignment: (kPrintColumnSpecs[col]?.alignCenter ?? false)
                  ? pw.Alignment.center
                  : pw.Alignment.centerLeft,
              child: pw.Text(
                kPrintColumnSpecs[col]?.shortHeader ?? col.name,
                style: thStyle,
              ),
            ),
          ),
      ],
    );
  }

  static Future<pw.Document> _composePdfPass({
    required List<CustomPrintGroup> groups,
    required CustomPrintConfig config,
    required Map<String, int>? knownStartPages,
    Map<String, int>? discoveredStartPages,
    PrintCancelToken? cancelToken,
    void Function(double progress, String status)? onProgress,
    double baseProgress = 0.0,
    double spanProgress = 0.5,
    bool compressPdf = true,
  }) async {
    _throwIfCancelled(cancelToken);

    final pageFormat = config.orientation == PrintOrientation.landscape
        ? PdfPageFormat.letter.landscape
        : PdfPageFormat.letter;
    final isLarge = config.density == PrintDensity.largePrint60Plus11pt;
    final rowFontPt = isLarge ? largePrintBodyFontPt : compactBodyFontPt;
    final rowPadV = isLarge ? 5.0 : 2.8;
    final tocHeaderFontPt = isLarge ? 12.0 : 10.0;
    final tocRowFontPt = isLarge ? 11.5 : 9.5;
    final subtitleFontPt = isLarge ? 11.5 : 9.5;
    final sectionHeaderFontPt = isLarge ? 13.5 : 11.5;
    final footerFontPt = isLarge ? 10.0 : 8.5;

    final thStyle = pw.TextStyle(
      fontSize: rowFontPt,
      fontWeight: pw.FontWeight.bold,
      color: const PdfColor.fromInt(0xFF0F172A),
    );
    final cellStyle = pw.TextStyle(
      fontSize: rowFontPt,
      color: const PdfColor.fromInt(0xFF0F172A),
    );
    final colWidths = _buildColumnWidths(config);

    final doc = pw.Document(
      compress: compressPdf,
      title: neutralDocumentTitle,
    );

    final totalRows = groups.fold<int>(0, (s, g) => s + g.rows.length);

    if (config.includeCoverToc) {
      doc.addPage(
        pw.MultiPage(
          maxPages: pdfMaxPagesCap, // GEM Note #1: explicit 1000-page ceiling
          pageFormat: pageFormat,
          margin: const pw.EdgeInsets.fromLTRB(32, 34, 32, 38),
          footer: (ctx) => pw.Container(
            padding: const pw.EdgeInsets.only(top: 6),
            decoration: const pw.BoxDecoration(
              border: pw.Border(
                top: pw.BorderSide(color: PdfColor.fromInt(0xFFCBD5E1), width: 0.6),
              ),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  neutralDocumentTitle,
                  style: pw.TextStyle(
                    fontSize: footerFontPt,
                    color: const PdfColor.fromInt(0xFF475569),
                  ),
                ),
                pw.Text(
                  'Page ${ctx.pageNumber} of ${ctx.pagesCount}',
                  style: pw.TextStyle(
                    fontSize: footerFontPt,
                    fontWeight: pw.FontWeight.bold,
                    color: const PdfColor.fromInt(0xFF334155),
                  ),
                ),
              ],
            ),
          ),
          build: (_) => [
            pw.Text(
              neutralDocumentTitle,
              style: pw.TextStyle(
                fontSize: 20,
                fontWeight: pw.FontWeight.bold,
                color: const PdfColor.fromInt(0xFF0F172A),
              ),
            ),
            pw.SizedBox(height: 4),
            pw.Text(
              'Total Selected Items: $totalRows | Columns: ${config.selectedColumns.map((c) => kPrintColumnSpecs[c]!.shortHeader).join(', ')}',
              style: pw.TextStyle(
                fontSize: subtitleFontPt,
                color: const PdfColor.fromInt(0xFF334155),
              ),
            ),
            pw.SizedBox(height: 12),
            pw.Table(
              border: pw.TableBorder.all(
                color: const PdfColor.fromInt(0xFFCBD5E1),
                width: 0.6,
              ),
              columnWidths: const {
                0: pw.FlexColumnWidth(3.2),
                1: pw.FlexColumnWidth(1.0),
                2: pw.FlexColumnWidth(1.2),
              },
              children: [
                pw.TableRow(
                  repeat: true,
                  decoration: const pw.BoxDecoration(
                    color: PdfColor.fromInt(0xFF1B365D),
                  ),
                  children: [
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(6),
                      child: pw.Text(
                        'Section / Group',
                        style: pw.TextStyle(
                          fontSize: tocHeaderFontPt,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColors.white,
                        ),
                      ),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(6),
                      child: pw.Center(
                        child: pw.Text(
                          'Items',
                          style: pw.TextStyle(
                            fontSize: tocHeaderFontPt,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.white,
                          ),
                        ),
                      ),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(6),
                      child: pw.Center(
                        child: pw.Text(
                          'Starts Page',
                          style: pw.TextStyle(
                            fontSize: tocHeaderFontPt,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.white,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                for (var idx = 0; idx < groups.length; idx++)
                  pw.TableRow(
                    decoration: pw.BoxDecoration(
                      color: idx.isEven
                          ? PdfColors.white
                          : const PdfColor.fromInt(0xFFF8FAFC),
                    ),
                    children: [
                      pw.Padding(
                        padding: const pw.EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 4,
                        ),
                        child: pw.Text(
                          groups[idx].title,
                          style: pw.TextStyle(fontSize: tocRowFontPt),
                        ),
                      ),
                      pw.Padding(
                        padding: const pw.EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 4,
                        ),
                        child: pw.Center(
                          child: pw.Text(
                            '${groups[idx].rows.length}',
                            style: pw.TextStyle(fontSize: tocRowFontPt),
                          ),
                        ),
                      ),
                      pw.Padding(
                        padding: const pw.EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 4,
                        ),
                        child: pw.Center(
                          child: pw.Text(
                            knownStartPages != null &&
                                    knownStartPages.containsKey(groups[idx].key)
                                ? 'Page ${knownStartPages[groups[idx].key]}'
                                : '-',
                            style: pw.TextStyle(fontSize: tocRowFontPt),
                          ),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ],
        ),
      );
    }

    var processed = 0;
    for (final group in groups) {
      _throwIfCancelled(cancelToken);
      final tableChunks = <pw.Widget>[];

      for (var start = 0; start < group.rows.length; start += _tableChunkSize) {
        _throwIfCancelled(cancelToken);
        final end = (start + _tableChunkSize) > group.rows.length
            ? group.rows.length
            : start + _tableChunkSize;
        final slice = group.rows.sublist(start, end);

        final tRows = <pw.TableRow>[_buildHeaderRow(config, thStyle)];
        for (var rIdx = 0; rIdx < slice.length; rIdx++) {
          final row = slice[rIdx];
          tRows.add(
            pw.TableRow(
              decoration: pw.BoxDecoration(
                color: rIdx.isEven
                    ? PdfColors.white
                    : const PdfColor.fromInt(0xFFF8FAFC),
              ),
              children: [
                for (final col in config.selectedColumns)
                  pw.Padding(
                    padding: pw.EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: rowPadV,
                    ),
                    child: _buildCellWidget(
                      row,
                      col,
                      cellStyle,
                      isLarge: isLarge,
                    ),
                  ),
              ],
            ),
          );
          processed++;
          if (processed % yieldBatchSize == 0) {
            _throwIfCancelled(cancelToken);
            onProgress?.call(
              baseProgress +
                  (totalRows == 0 ? 1.0 : (processed / totalRows)) * spanProgress,
              'Preparing ${group.title} ($processed/$totalRows)...',
            );
            await Future<void>.delayed(Duration.zero);
          }
        }

        tableChunks.add(
          pw.Table(
            border: pw.TableBorder.all(
              color: const PdfColor.fromInt(0xFFCBD5E1),
              width: 0.5,
            ),
            columnWidths: colWidths,
            defaultVerticalAlignment: pw.TableCellVerticalAlignment.middle,
            children: tRows,
          ),
        );
      }

      doc.addPage(
        pw.MultiPage(
          maxPages: pdfMaxPagesCap, // GEM Note #1: prevents 20-page crash on 5,000+ rows
          pageFormat: pageFormat,
          margin: const pw.EdgeInsets.fromLTRB(32, 30, 32, 36),
          header: (ctx) {
            discoveredStartPages?.putIfAbsent(group.key, () => ctx.pageNumber);
            return pw.Container(
              width: double.infinity,
              margin: const pw.EdgeInsets.only(bottom: 6),
              padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: const pw.BoxDecoration(
                color: PdfColor.fromInt(0xFF1B365D),
              ),
              child: pw.Text(
                '${group.title} - ${group.rows.length} items',
                style: pw.TextStyle(
                  fontSize: sectionHeaderFontPt,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.white,
                ),
              ),
            );
          },
          footer: (ctx) => pw.Container(
            padding: const pw.EdgeInsets.only(top: 6),
            decoration: const pw.BoxDecoration(
              border: pw.Border(
                top: pw.BorderSide(color: PdfColor.fromInt(0xFFCBD5E1), width: 0.6),
              ),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  '$neutralDocumentTitle | ${group.title}',
                  style: pw.TextStyle(
                    fontSize: footerFontPt,
                    color: const PdfColor.fromInt(0xFF475569),
                  ),
                ),
                pw.Text(
                  'Page ${ctx.pageNumber} of ${ctx.pagesCount}',
                  style: pw.TextStyle(
                    fontSize: footerFontPt,
                    fontWeight: pw.FontWeight.bold,
                    color: const PdfColor.fromInt(0xFF334155),
                  ),
                ),
              ],
            ),
          ),
          build: (_) => tableChunks,
        ),
      );
    }

    if (groups.isEmpty && !config.includeCoverToc) {
      doc.addPage(
        pw.MultiPage(
          maxPages: pdfMaxPagesCap,
          pageFormat: pageFormat,
          build: (_) => [
            pw.Center(
              child: pw.Text(
                'No matching collection items for the selected print filters.',
                style: cellStyle,
              ),
            ),
          ],
        ),
      );
    }

    return doc;
  }

  /// Generates print-ready PDF bytes with 2-pass exact TOC, chunked async yielding
  /// and cancellation checks across BOTH passes (GEM Note #2), and maxPages: 1000 (GEM Note #1).
  static Future<Uint8List> generatePdfBytes({
    required List<Map<String, dynamic>> rawItems,
    required CustomPrintConfig config,
    String? collectorDisplayName,
    PrintCancelToken? cancelToken,
    void Function(double progress, String status)? onProgress,
    bool? overrideBrowseDemoMode,
    bool compressPdf = true,
  }) async {
    _guardDemoMode(overrideBrowseDemoMode);
    _throwIfCancelled(cancelToken);

    final groups = buildGroupedRows(rawItems: rawItems, config: config);

    // If Cover TOC is enabled and there are groups, run Pass 1 to capture exact start pages.
    Map<String, int>? exactStartPages;
    if (config.includeCoverToc && groups.isNotEmpty) {
      final discovered = <String, int>{};
      final pass1Doc = await _composePdfPass(
        groups: groups,
        config: config,
        knownStartPages: null,
        discoveredStartPages: discovered,
        cancelToken: cancelToken,
        onProgress: onProgress,
        baseProgress: 0.0,
        spanProgress: 0.45,
        compressPdf: compressPdf,
      );
      _throwIfCancelled(cancelToken);
      await pass1Doc.save();
      _throwIfCancelled(cancelToken);
      exactStartPages = discovered;
    }

    onProgress?.call(0.50, 'Building final formatted pages...');
    final finalDoc = await _composePdfPass(
      groups: groups,
      config: config,
      knownStartPages: exactStartPages,
      discoveredStartPages: null,
      cancelToken: cancelToken,
      onProgress: onProgress,
      baseProgress: config.includeCoverToc ? 0.50 : 0.0,
      spanProgress: config.includeCoverToc ? 0.45 : 0.95,
      compressPdf: compressPdf,
    );
    _throwIfCancelled(cancelToken);
    onProgress?.call(0.98, 'Finalizing PDF...');
    final bytes = await finalDoc.save();
    _throwIfCancelled(cancelToken);
    onProgress?.call(1.0, 'Ready');
    return bytes;
  }

  static Future<void> printOrSharePdf(Uint8List bytes, String jobName) async {
    await Printing.layoutPdf(
      name: jobName,
      onLayout: (_) async => bytes,
    );
  }

  static void downloadCsv({
    required String csvContent,
    String filename = 'Numista_Custom_Inventory.csv',
  }) {
    dl_impl.triggerWebDownload(csvContent, filename, 'text/csv;charset=utf-8');
  }
}
