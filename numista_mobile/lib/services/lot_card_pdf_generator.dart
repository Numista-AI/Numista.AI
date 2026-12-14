import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../utils/inventory_label_sanitizer.dart';
import 'inventory_label_pdf_service.dart';
import 'sd_lot_batch_service.dart';

enum LotLabelFormat {
  thermal125x225,
  thermal4x6,
  letter85x11,
}

class LotLabelOptions {
  static const Set<String> reservedPrefixes = {'LOT', 'NO'};
  static final RegExp prefixPattern = RegExp(r'^[A-Z]{0,4}$');
  static const int minLotNumber = 1;
  static const int maxLotNumber = 99999;
  static const int maxLabelsPerBatch = 1000;

  final LotLabelFormat format;
  final String prefix;
  final int startNumber;
  final int endNumber;
  final bool includeQr;
  final bool showBrandMark;
  final bool showDate;
  final bool rotateAmbiguousNumbers;
  final bool includeCheatSheet;
  final bool rotate90ForNarrowRoll;
  final String? mmYy;
  final DateTime? labelDate;

  const LotLabelOptions({
    this.format = LotLabelFormat.thermal125x225,
    this.prefix = 'AJ',
    this.startNumber = 1,
    this.endNumber = 50,
    this.includeQr = true,
    this.showBrandMark = true,
    this.showDate = true,
    this.rotateAmbiguousNumbers = true,
    this.includeCheatSheet = true,
    this.rotate90ForNarrowRoll = false,
    this.mmYy,
    this.labelDate,
  });

  static String? validatePrefix(String rawPrefix) {
    final cleaned = rawPrefix.trim().toUpperCase();
    if (!prefixPattern.hasMatch(cleaned)) {
      return 'Prefix must be 0 to 4 letters (A-Z only).';
    }
    if (reservedPrefixes.contains(cleaned)) {
      return 'Prefix "$cleaned" is reserved. Use AJ, EST, or leave blank.';
    }
    return null;
  }

  String get normalizedPrefix {
    final cleaned = prefix.trim().toUpperCase();
    if (validatePrefix(cleaned) != null) return 'AJ';
    return cleaned;
  }

  String formatLotCode(int number) => '$normalizedPrefix$number';

  String formatMmYy() {
    final custom = (mmYy ?? '').trim();
    if (custom.isNotEmpty) return custom;
    final dt = labelDate ?? DateTime.now();
    final mm = dt.month.toString().padLeft(2, '0');
    final yy = (dt.year % 100).toString().padLeft(2, '0');
    return '$mm/$yy';
  }
}

/// Brand-neutral printable Numbered Lot Cards (LOT 1 - LOT 50) plus a
/// large-print 1-page Field Photo Cheat Sheet on Page 1.
///
/// 100% offline — zero network requests, zero brand names on Letter cards.
class LotCardPdfGenerator {
  LotCardPdfGenerator._();

  static const Set<int> _rotatableNumbers = <int>{6, 9, 16, 18, 66, 68, 81, 89, 91, 99};

  /// Build PDF bytes for Page 1 Field Photo Cheat Sheet + cut-out Lot Cards [startNumber..endNumber].
  static Future<Uint8List> buildPdfBytes({
    int startNumber = 1,
    int endNumber = 50,
    bool includeCheatSheet = true,
    String prefix = '',
  }) async {
    final cleanPrefix = prefix.trim().toUpperCase();
    final doc = pw.Document(
      title: 'Numbered Lot Cards ($cleanPrefix$startNumber-$cleanPrefix$endNumber)',
      author: 'Collectibles Inventory Workflow',
    );

    if (includeCheatSheet) {
      doc.addPage(_buildCheatSheetPage());
    }

    final numbers = <int>[
      for (var n = startNumber; n <= endNumber; n++) n,
    ];

    // 6 bold cut-out cards per Letter page (2 columns x 3 rows)
    const perPage = 6;
    for (var i = 0; i < numbers.length; i += perPage) {
      final slice = numbers.sublist(
        i,
        i + perPage > numbers.length ? numbers.length : i + perPage,
      );
      doc.addPage(_buildCardsPage(slice, prefix: cleanPrefix));
    }

    return doc.save();
  }

  /// Open print / PDF save dialog via `printing`.
  static Future<void> printOrSaveLotCards({
    int startNumber = 1,
    int endNumber = 50,
  }) async {
    final bytes = await buildPdfBytes(
      startNumber: startNumber,
      endNumber: endNumber,
      includeCheatSheet: true,
    );
    await Printing.layoutPdf(
      name: 'numbered_lot_cards_${startNumber}_to_$endNumber.pdf',
      onLayout: (_) async => bytes,
    );
  }

  static pw.Page _buildCheatSheetPage() {
    return pw.Page(
      pageFormat: PdfPageFormat.letter,
      margin: const pw.EdgeInsets.all(36),
      build: (ctx) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.all(16),
            decoration: pw.BoxDecoration(
              color: PdfColors.grey900,
              borderRadius: pw.BorderRadius.circular(8),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  'SD CARD & LOT CARD PHOTO GUIDE',
                  style: pw.TextStyle(
                    color: PdfColors.white,
                    fontSize: 22,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.SizedBox(height: 4),
                pw.Text(
                  'Keep this 1-page sheet next to your camera (Works 100% Offline - No Wi-Fi Needed)',
                  style: const pw.TextStyle(color: PdfColors.grey200, fontSize: 12),
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 18),
          _guideStep(
            '1. Camera Check Before Photo #1 (2 Minutes)',
            [
              'Start with an EMPTY SD card so personal photos never mix with your collection.',
              'Set Image Quality = JPEG (Fine or Large) - do not use RAW-only mode.',
              'Set File Numbering = Continuous / Sequential (IMG_0001.JPG, IMG_0002.JPG...).',
              'Turn FLASH OFF and use a desk lamp from the side (or soft window light). Turn Macro (flower icon) ON for dates and mint marks.',
            ],
          ),
          pw.SizedBox(height: 14),
          _guideStep(
            '2. Keep Only ONE Lot Card Visible in the Frame',
            [
              'Cut out the numbered LOT cards on the next pages (or write bold "LOT 1", "LOT 2" with a thick black marker on colored sticky notes).',
              'Keep unused cards and finished cards OFF the table edge so only one Lot Card shows at a time.',
              'Start directly on LOT 1 as Photo #1. Place the card in a corner - never covering dates, mint marks, or serial numbers.',
            ],
          ),
          pw.SizedBox(height: 14),
          _guideStep(
            '3. Single Items vs. Multi-Piece Sets (Up to 30 Photos per Lot)',
            [
              'Single item (1 coin, bill, postcard, or bowl): Photo 1 = Front with LOT card. Photos 2-3 = Back + close-ups (mint mark, maker mark, signature).',
              'Multi-piece set (example: Lot 4 with 3 coins -> becomes 4a, 4b, 4c): Photo 1 = Group overview showing ALL pieces in a row with LOT 4. Then shoot Piece 1 (front/back), Piece 2, Piece 3 from LEFT TO RIGHT.',
              'Split big binder pages (20+ items) into two Lots so every Lot stays under 30 photos.',
            ],
          ),
          pw.SizedBox(height: 14),
          _guideStep(
            '4. Drop the Physical Card Straight Into the Bag or Box',
            [
              'When you finish shooting Lot N, drop physical card LOT N directly into the Ziploc bag, envelope, or box with those exact items.',
              'Blurry shot? Just take a clearer photo right after it - do NOT delete photos on the camera (you can hide blurry shots when uploading).',
              'Multiple SD cards? Keep numbering upward without repeating (Card 1: Lots 1-45, Card 2: Lots 46-90).',
            ],
          ),
        ],
      ),
    );
  }

  static pw.Widget _guideStep(String heading, List<String> bullets) {
    return pw.Container(
      width: double.infinity,
      padding: const pw.EdgeInsets.all(12),
      decoration: pw.BoxDecoration(
        border: pw.Border.all(color: PdfColors.grey500, width: 1),
        borderRadius: pw.BorderRadius.circular(6),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            heading,
            style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 6),
          for (final b in bullets)
            pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 4),
              child: pw.Row(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text('*  ', style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
                  pw.Expanded(
                    child: pw.Text(b, style: const pw.TextStyle(fontSize: 11.5, lineSpacing: 2)),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  static pw.Page _buildCardsPage(List<int> numbers, {String prefix = ''}) {
    final rows = <pw.Widget>[];
    for (var r = 0; r < 3; r++) {
      final leftIdx = r * 2;
      final rightIdx = leftIdx + 1;
      rows.add(
        pw.Expanded(
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: [
              pw.Expanded(
                child: leftIdx < numbers.length
                    ? _buildSingleCard(numbers[leftIdx], prefix: prefix)
                    : pw.SizedBox(),
              ),
              pw.SizedBox(width: 14),
              pw.Expanded(
                child: rightIdx < numbers.length
                    ? _buildSingleCard(numbers[rightIdx], prefix: prefix)
                    : pw.SizedBox(),
              ),
            ],
          ),
        ),
      );
      if (r < 2) rows.add(pw.SizedBox(height: 14));
    }

    return pw.Page(
      pageFormat: PdfPageFormat.letter,
      margin: const pw.EdgeInsets.all(28),
      build: (ctx) => pw.Column(
        children: [
          pw.Text(
            'Cut along borders - place ONE card in frame, then drop card into the physical bag/box',
            style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700),
          ),
          pw.SizedBox(height: 10),
          ...rows,
        ],
      ),
    );
  }

  static pw.Widget _buildSingleCard(int lotNumber, {String prefix = ''}) {
    final isRotatable = _rotatableNumbers.contains(lotNumber);
    final heroText = prefix.isEmpty ? 'LOT $lotNumber' : 'LOT $prefix$lotNumber';
    return pw.Container(
      padding: const pw.EdgeInsets.all(14),
      decoration: pw.BoxDecoration(
        border: pw.Border.all(
          color: PdfColors.black,
          width: 2,
          style: pw.BorderStyle.dashed,
        ),
        borderRadius: pw.BorderRadius.circular(8),
      ),
      child: pw.Column(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text(
                'TOP ^',
                style: pw.TextStyle(
                  fontSize: 10,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.grey700,
                ),
              ),
              pw.Text(
                'KEEP IN BAG / BOX',
                style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
              ),
            ],
          ),
          pw.Column(
            children: [
              pw.Container(
                width: double.infinity,
                alignment: pw.Alignment.center,
                child: pw.FittedBox(
                  fit: pw.BoxFit.scaleDown,
                  child: pw.Text(
                    heroText,
                    maxLines: 1,
                    softWrap: false,
                    style: pw.TextStyle(
                      fontSize: 54,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.black,
                    ),
                  ),
                ),
              ),
              if (isRotatable)
                pw.Container(
                  width: 90,
                  height: 4,
                  color: PdfColors.black,
                ),
            ],
          ),
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.only(top: 6),
            decoration: const pw.BoxDecoration(
              border: pw.Border(
                top: pw.BorderSide(color: PdfColors.grey400, width: 1),
              ),
            ),
            child: pw.Text(
              'Bag / Box Notes: ________________________________',
              style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
            ),
          ),
        ],
      ),
    );
  }

  static const String thermalBrandMark = 'AJsCollections.Ai';
  static const String reservedPrefixNotice =
      'Prefix LOT and NO are reserved to prevent misreads.';

  @visibleForTesting
  static Future<bool> Function(
    Uint8List bytes,
    PdfPageFormat format,
    String jobName,
  )? layoutPdfOverride;

  @visibleForTesting
  static Future<void> Function(
    Uint8List bytes,
    String filename,
  )? sharePdfOverride;

  /// Returns true when [number] looks different/ambiguous if rotated 180 degrees.
  static bool isRotatableLotNumber(int number) {
    if (_rotatableNumbers.contains(number)) return true;
    final raw = number.toString();
    const flipMap = <String, String>{
      '0': '0',
      '1': '1',
      '6': '9',
      '8': '8',
      '9': '6',
    };
    final flippedChars = <String>[];
    for (var i = raw.length - 1; i >= 0; i--) {
      final mapped = flipMap[raw[i]];
      if (mapped == null) return false;
      flippedChars.add(mapped);
    }
    final flipped = flippedChars.join();
    if (flipped.startsWith('0')) return false;
    return flipped != raw;
  }

  static PdfPageFormat pageFormatFor(
    LotLabelFormat format, {
    bool rotate90ForNarrowRoll = false,
  }) {
    switch (format) {
      case LotLabelFormat.thermal125x225:
        if (rotate90ForNarrowRoll) {
          return const PdfPageFormat(
            InventoryLabelPdfService.smallLabelHeightPt,
            InventoryLabelPdfService.smallLabelWidthPt,
            marginAll: InventoryLabelPdfService.smallMarginPt,
          );
        }
        return const PdfPageFormat(
          InventoryLabelPdfService.smallLabelWidthPt,
          InventoryLabelPdfService.smallLabelHeightPt,
          marginAll: InventoryLabelPdfService.smallMarginPt,
        );
      case LotLabelFormat.thermal4x6:
        return const PdfPageFormat(
          InventoryLabelPdfService.largeLabelWidthPt,
          InventoryLabelPdfService.largeLabelHeightPt,
          marginAll: InventoryLabelPdfService.largeMarginPt,
        );
      case LotLabelFormat.letter85x11:
        return PdfPageFormat.letter.copyWith(
          marginTop: 28,
          marginBottom: 28,
          marginLeft: 28,
          marginRight: 28,
        );
    }
  }

  static int _clampedStart(LotLabelOptions options) =>
      options.startNumber.clamp(
        LotLabelOptions.minLotNumber,
        LotLabelOptions.maxLotNumber,
      );

  static int _clampedEnd(LotLabelOptions options, int start) =>
      options.endNumber.clamp(
        start,
        math.min(
          LotLabelOptions.maxLotNumber,
          start + LotLabelOptions.maxLabelsPerBatch - 1,
        ),
      );

  static double _fontSizeForThermalCode(String code, {required double base}) {
    if (code.length <= 3) return base;
    if (code.length <= 5) return base - 4;
    if (code.length <= 6) return base - 7;
    if (code.length <= 7) return base - 9;
    return base - 11;
  }

  static double _fontSizeForSheet4x6Hero(String heroText) {
    if (heroText.length <= 6) return 28.0; // e.g. LOT 1, LOT AJ1
    if (heroText.length <= 8) return 24.0; // e.g. LOT AJ99, LOT 1000
    if (heroText.length <= 9) return 21.0; // e.g. LOT AJ999
    if (heroText.length <= 10) return 18.5; // e.g. LOT AJ1000
    if (heroText.length <= 11) return 17.0; // e.g. LOT AJ10000
    return 15.0; // e.g. LOT EST10000, LOT WWWW99999
  }

  /// Format Box Summary Label lot header accurately:
  /// - Single lot: 'LOT AJ1'
  /// - Strictly contiguous same-prefix integers: 'LOTS AJ1-AJ4'
  /// - Mixed prefixes or gaps (e.g. ['4', 'AJ1', 'AJ5']): 'LOTS 4, AJ1, AJ5'
  static String formatBoxLotHeader(List<String> lotNumbers) {
    final unique = <String>[];
    final seen = <String>{};
    for (final raw in lotNumbers) {
      final t = raw.trim();
      if (t.isEmpty || t.toUpperCase() == 'UNASSIGNED') continue;
      if (seen.add(t)) unique.add(t);
    }
    if (unique.isEmpty) return 'LOTS Unassigned';
    if (unique.length == 1) return 'LOT ${unique.first}';

    final seqPattern = RegExp(r'^([A-Z]{0,4})([1-9]\d{0,4})$');
    String? commonPrefix;
    final nums = <int>[];
    var allContiguous = true;
    for (final code in unique) {
      final m = seqPattern.firstMatch(code.toUpperCase());
      if (m == null) {
        allContiguous = false;
        break;
      }
      final prefix = m.group(1) ?? '';
      final numVal = int.tryParse(m.group(2) ?? '');
      if (numVal == null) {
        allContiguous = false;
        break;
      }
      commonPrefix ??= prefix;
      if (prefix != commonPrefix) {
        allContiguous = false;
        break;
      }
      if (nums.isNotEmpty && numVal != nums.last + 1) {
        allContiguous = false;
        break;
      }
      nums.add(numVal);
    }

    if (allContiguous && nums.length == unique.length) {
      return 'LOTS ${unique.first}-${unique.last}';
    }
    if (unique.length <= 6) {
      return 'LOTS ${unique.join(', ')}';
    }
    return 'LOTS ${unique.take(5).join(', ')} (+${unique.length - 5} more)';
  }

  static pw.Widget _buildQrBox({
    required String payload,
    required double qrSizePt,
    double paddingPt = 5.0,
  }) {
    final outer = qrSizePt + (paddingPt * 2);
    return pw.Container(
      width: outer,
      height: outer,
      color: PdfColors.white,
      padding: pw.EdgeInsets.all(paddingPt),
      child: pw.BarcodeWidget(
        barcode: pw.Barcode.qrCode(
          errorCorrectLevel: pw.BarcodeQRCorrectionLevel.high,
        ),
        data: payload,
        width: qrSizePt,
        height: qrSizePt,
        color: PdfColors.black,
        drawText: false,
      ),
    );
  }

  /// Build thermal roll PDF (`1.25" x 2.25"` / `162pt x 90pt` or `90pt x 162pt`),
  /// 1 label per page with optional `AJLOT:<CODE>` high-EC QR, large bold code,
  /// `MM/YY`, and `AJsCollections.Ai` brand mark (zero `Numista` strings).
  static Future<Uint8List> buildThermalRoll125x225Pdf(
    LotLabelOptions options,
  ) async {
    final start = _clampedStart(options);
    final end = _clampedEnd(options, start);
    final dateText = options.showDate ? options.formatMmYy() : '';
    final format = pageFormatFor(
      LotLabelFormat.thermal125x225,
      rotate90ForNarrowRoll: options.rotate90ForNarrowRoll,
    );

    final doc = pw.Document(
      title:
          'Thermal Lot Labels ${options.formatLotCode(start)}-${options.formatLotCode(end)}',
      author: thermalBrandMark,
    );

    for (var n = start; n <= end; n++) {
      final code = options.formatLotCode(n);
      final qrPayload = 'AJLOT:$code';
      final showUnderline =
          options.rotateAmbiguousNumbers && isRotatableLotNumber(n);

      doc.addPage(
        pw.Page(
          pageFormat: format,
          build: (_) {
            if (options.rotate90ForNarrowRoll) {
              final codeSize = _fontSizeForThermalCode(code, base: 24);
              return pw.Container(
                color: PdfColors.white,
                child: pw.Column(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: pw.CrossAxisAlignment.center,
                  children: [
                    pw.Column(
                      children: [
                        pw.Container(
                          width: double.infinity,
                          alignment: pw.Alignment.center,
                          child: pw.FittedBox(
                            fit: pw.BoxFit.scaleDown,
                            child: pw.Text(
                              code,
                              maxLines: 1,
                              softWrap: false,
                              style: pw.TextStyle(
                                fontSize: codeSize,
                                fontWeight: pw.FontWeight.bold,
                                color: PdfColors.black,
                              ),
                            ),
                          ),
                        ),
                        if (showUnderline)
                          pw.Container(
                            margin: const pw.EdgeInsets.only(top: 2),
                            width: 34,
                            height: 2,
                            color: PdfColors.black,
                          ),
                      ],
                    ),
                    if (options.includeQr)
                      _buildQrBox(payload: qrPayload, qrSizePt: 50, paddingPt: 5),
                    pw.Column(
                      children: [
                        if (dateText.isNotEmpty)
                          pw.Text(
                            dateText,
                            style: pw.TextStyle(
                              fontSize: 7.5,
                              fontWeight: pw.FontWeight.bold,
                              color: PdfColors.black,
                            ),
                          ),
                        if (options.showBrandMark)
                          pw.Text(
                            thermalBrandMark,
                            style: pw.TextStyle(
                              fontSize: 7.5,
                              fontWeight: pw.FontWeight.bold,
                              color: PdfColors.black,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              );
            }

            final codeSize = _fontSizeForThermalCode(code, base: 28);
            return pw.Container(
              color: PdfColors.white,
              child: pw.Column(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Row(
                    crossAxisAlignment: pw.CrossAxisAlignment.center,
                    children: [
                      if (options.includeQr) ...[
                        _buildQrBox(
                          payload: qrPayload,
                          qrSizePt: 50,
                          paddingPt: 5,
                        ),
                        pw.SizedBox(width: 4),
                      ],
                      pw.Expanded(
                        child: pw.Column(
                          mainAxisAlignment: pw.MainAxisAlignment.center,
                          crossAxisAlignment: pw.CrossAxisAlignment.center,
                          children: [
                            pw.Container(
                              width: double.infinity,
                              alignment: pw.Alignment.center,
                              child: pw.FittedBox(
                                fit: pw.BoxFit.scaleDown,
                                child: pw.Text(
                                  code,
                                  maxLines: 1,
                                  softWrap: false,
                                  style: pw.TextStyle(
                                    fontSize: codeSize,
                                    fontWeight: pw.FontWeight.bold,
                                    color: PdfColors.black,
                                  ),
                                ),
                              ),
                            ),
                            if (showUnderline)
                              pw.Container(
                                margin: const pw.EdgeInsets.only(top: 2),
                                width: 34,
                                height: 2,
                                color: PdfColors.black,
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  pw.Row(
                    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                    children: [
                      pw.Text(
                        dateText,
                        style: pw.TextStyle(
                          fontSize: 7.5,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColors.black,
                        ),
                      ),
                      if (options.showBrandMark)
                        pw.Text(
                          thermalBrandMark,
                          style: pw.TextStyle(
                            fontSize: 7.5,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.black,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            );
          },
        ),
      );
    }

    return doc.save();
  }

  /// Build `4" x 6"` (`288pt x 432pt`) 4-up cut-out Lot Card sheets (2 columns x 2 rows)
  /// with `^ TOP`, `MM/YY`, `KEEP IN BAG`, `LOT <CODE>`, `54pt` `AJLOT:<CODE>` QR,
  /// `Notes: _________________`, and `AJsCollections.Ai`.
  static Future<Uint8List> buildThermalSheet4x6Pdf(
    LotLabelOptions options,
  ) async {
    final start = _clampedStart(options);
    final end = _clampedEnd(options, start);
    final dateText = options.showDate ? options.formatMmYy() : '';
    final format = pageFormatFor(LotLabelFormat.thermal4x6);

    final numbers = <int>[for (var n = start; n <= end; n++) n];
    final doc = pw.Document(
      title:
          'Thermal 4x6 Lot Cards ${options.formatLotCode(start)}-${options.formatLotCode(end)}',
      author: thermalBrandMark,
    );

    const perPage = 4;
    for (var i = 0; i < numbers.length; i += perPage) {
      final chunk = numbers.sublist(
        i,
        (i + perPage) > numbers.length ? numbers.length : (i + perPage),
      );
      doc.addPage(
        pw.Page(
          pageFormat: format,
          build: (_) {
            pw.Widget buildCard(int? n) {
              if (n == null) return pw.Container();
              final code = options.formatLotCode(n);
              final heroText = 'LOT $code';
              final showUnderline = options.rotateAmbiguousNumbers &&
                  options.normalizedPrefix.isEmpty &&
                  isRotatableLotNumber(n);
              final codeSize = _fontSizeForSheet4x6Hero(heroText);
              return pw.Container(
                padding: const pw.EdgeInsets.all(6),
                decoration: pw.BoxDecoration(
                  color: PdfColors.white,
                  border: pw.Border.all(
                    color: PdfColors.black,
                    width: 1.2,
                    style: pw.BorderStyle.dashed,
                  ),
                ),
                child: pw.Column(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Row(
                      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                      children: [
                        pw.Text(
                          '^ TOP',
                          style: pw.TextStyle(
                            fontSize: 8.0,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.black,
                          ),
                        ),
                        if (dateText.isNotEmpty)
                          pw.Text(
                            dateText,
                            style: pw.TextStyle(
                              fontSize: 8.0,
                              font: pw.Font.courierBold(),
                              color: PdfColors.black,
                            ),
                          ),
                        pw.Text(
                          'KEEP IN BAG',
                          style: pw.TextStyle(
                            fontSize: 7.0,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.black,
                          ),
                        ),
                      ],
                    ),
                    pw.Column(
                      children: [
                        pw.Container(
                          width: double.infinity,
                          alignment: pw.Alignment.center,
                          child: pw.FittedBox(
                            fit: pw.BoxFit.scaleDown,
                            child: pw.Text(
                              heroText,
                              maxLines: 1,
                              softWrap: false,
                              style: pw.TextStyle(
                                fontSize: codeSize,
                                fontWeight: pw.FontWeight.bold,
                                color: PdfColors.black,
                              ),
                            ),
                          ),
                        ),
                        if (showUnderline)
                          pw.Container(
                            margin: const pw.EdgeInsets.only(top: 2),
                            width: 40,
                            height: 2,
                            color: PdfColors.black,
                          ),
                      ],
                    ),
                    if (options.includeQr)
                      pw.Column(
                        children: [
                          _buildQrBox(
                            payload: 'AJLOT:$code',
                            qrSizePt: 54,
                            paddingPt: 5,
                          ),
                          pw.SizedBox(height: 2),
                          pw.Text(
                            'AJLOT:$code',
                            style: pw.TextStyle(
                              fontSize: 6.5,
                              font: pw.Font.courierBold(),
                              color: PdfColors.black,
                            ),
                          ),
                        ],
                      )
                    else
                      pw.SizedBox(height: 20),
                    pw.Column(
                      children: [
                        pw.Text(
                          'Notes: _________________',
                          style: const pw.TextStyle(
                            fontSize: 8.0,
                            color: PdfColors.black,
                          ),
                        ),
                        if (options.showBrandMark) ...[
                          pw.SizedBox(height: 3),
                          pw.Container(height: 0.7, color: PdfColors.black),
                          pw.SizedBox(height: 2),
                          pw.Text(
                            thermalBrandMark,
                            style: pw.TextStyle(
                              fontSize: 7.5,
                              fontWeight: pw.FontWeight.bold,
                              color: PdfColors.black,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              );
            }

            final c0 = chunk.isNotEmpty ? chunk[0] : null;
            final c1 = chunk.length > 1 ? chunk[1] : null;
            final c2 = chunk.length > 2 ? chunk[2] : null;
            final c3 = chunk.length > 3 ? chunk[3] : null;
            return pw.Column(
              children: [
                pw.Expanded(
                  child: pw.Row(
                    children: [
                      pw.Expanded(child: buildCard(c0)),
                      pw.SizedBox(width: 6),
                      pw.Expanded(child: buildCard(c1)),
                    ],
                  ),
                ),
                pw.SizedBox(height: 6),
                pw.Expanded(
                  child: pw.Row(
                    children: [
                      pw.Expanded(child: buildCard(c2)),
                      pw.SizedBox(width: 6),
                      pw.Expanded(child: buildCard(c3)),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      );
    }

    return doc.save();
  }

  /// Build privacy-safe `4" x 6"` Box/Batch Summary Thermal Label for Step 4.
  /// Privacy rules: QR carries strictly `AJBATCH:<batchId>` with ZERO public URLs,
  /// ZERO `numista.ai` domains, ZERO owner email/PII, and ZERO dollar values.
  static Future<Uint8List> buildBatchSummary4x6Pdf({
    required String batchId,
    required String sessionLabel,
    String locationLabel = '',
    required List<SdLotGroup> lots,
    required List<SdBatchItem> items,
    DateTime? printedAt,
    bool showBrandMark = true,
    String tamperSealSerial = '',
  }) async {
    final dt = printedAt ?? DateTime.now();
    final mmYy =
        '${dt.month.toString().padLeft(2, '0')}/${(dt.year % 100).toString().padLeft(2, '0')}';
    final isoDate =
        '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
    final cleanBatchId = batchId.trim().isEmpty ? 'pending' : batchId.trim();
    final cleanSession = truncateWithEllipsis(
      sessionLabel.contains('@')
          ? sanitizeCollectorHeaderLabel(sessionLabel)
          : (sessionLabel.trim().isEmpty ? 'SD Card Batch' : sessionLabel),
      32,
    );
    final rawLoc = locationLabel.contains('@') ? '' : locationLabel.trim();
    final cleanLocation =
        rawLoc.isEmpty ? 'Unassigned' : truncateWithEllipsis(rawLoc, 28);
    final cleanSeal = sanitizePdfAscii(tamperSealSerial.trim());

    final assignedLotNums = lots
        .where((l) => !l.isUnassigned && l.lotNumber.trim().isNotEmpty)
        .map((l) => l.lotNumber.trim())
        .toList();
    final lotSpanText = formatBoxLotHeader(assignedLotNums);

    var coinsCount = 0;
    var currencyCount = 0;
    var otherCount = 0;
    for (final it in items) {
      final cat = it.category.trim().toLowerCase();
      if (cat.contains('currency') || cat.contains('banknote')) {
        currencyCount++;
      } else if (cat.contains('coin') || cat.contains('us_') || cat.isEmpty) {
        coinsCount++;
      } else {
        otherCount++;
      }
    }

    final photoCountByLot = <String, int>{
      for (final lot in lots) lot.lotNumber: lot.photoSeqs.length,
    };

    final maxRows = InventoryLabelPdfService.largeMaxManifestRows;
    final usingItemRows = items.isNotEmpty;
    final totalRows = usingItemRows ? items.length : lots.length;
    final hasOverflow = totalRows > maxRows;
    final takeCount = hasOverflow ? maxRows - 1 : totalRows;
    final visibleItems = usingItemRows
        ? items.take(takeCount).toList()
        : const <SdBatchItem>[];
    final visibleLots =
        !usingItemRows ? lots.take(takeCount).toList() : const <SdLotGroup>[];
    final overflowCount = totalRows - takeCount;
    final totalPhotos = lots.fold<int>(0, (s, l) => s + l.photoSeqs.length);

    final format = pageFormatFor(LotLabelFormat.thermal4x6);
    final doc = pw.Document(
      title: 'Box Summary $cleanBatchId',
      author: thermalBrandMark,
    );

    doc.addPage(
      pw.Page(
        pageFormat: format,
        build: (_) {
          return pw.Container(
            color: PdfColors.white,
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  showBrandMark
                      ? '$thermalBrandMark | SD Card Lot Summary'
                      : 'SD Card Lot Summary',
                  style: pw.TextStyle(
                    fontSize: 9.5,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColors.black,
                  ),
                ),
                pw.SizedBox(height: 4),
                pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Expanded(
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Text(
                            cleanSession,
                            maxLines: 2,
                            style: pw.TextStyle(
                              fontSize: 15.0,
                              fontWeight: pw.FontWeight.bold,
                              color: PdfColors.black,
                            ),
                          ),
                          pw.SizedBox(height: 2),
                          pw.Text(
                            sanitizePdfAscii(lotSpanText),
                            maxLines: 2,
                            style: pw.TextStyle(
                              fontSize: 11.5,
                              fontWeight: pw.FontWeight.bold,
                              color: PdfColors.black,
                            ),
                          ),
                          pw.Text(
                            'LOC: $cleanLocation',
                            maxLines: 1,
                            style: pw.TextStyle(
                              fontSize: 9.5,
                              fontWeight: pw.FontWeight.bold,
                              color: PdfColors.black,
                            ),
                          ),
                          if (cleanSeal.isNotEmpty)
                            pw.Text(
                              'SEAL #: ${truncateWithEllipsis(cleanSeal, 22)}',
                              maxLines: 1,
                              style: pw.TextStyle(
                                fontSize: 9.0,
                                fontWeight: pw.FontWeight.bold,
                                color: PdfColors.black,
                              ),
                            ),
                          pw.Text(
                            'ID: ${truncateWithEllipsis(cleanBatchId, 20)} | $mmYy',
                            maxLines: 1,
                            style: const pw.TextStyle(
                              fontSize: 8.0,
                              color: PdfColors.black,
                            ),
                          ),
                        ],
                      ),
                    ),
                    pw.SizedBox(width: 6),
                    _buildQrBox(
                      payload: 'AJBATCH:$cleanBatchId',
                      qrSizePt: 76,
                      paddingPt: 2,
                    ),
                  ],
                ),
                pw.SizedBox(height: 5),
                pw.Container(
                  width: double.infinity,
                  padding: const pw.EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 4,
                  ),
                  decoration: pw.BoxDecoration(
                    border: pw.Border.all(color: PdfColors.black, width: 0.9),
                  ),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        '${lots.length} Lots | ${items.length} Items | $totalPhotos Photos | Date: $isoDate',
                        style: pw.TextStyle(
                          fontSize: 8.5,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColors.black,
                        ),
                      ),
                      pw.Text(
                        'Coins: $coinsCount | Currency: $currencyCount | Other: $otherCount',
                        style: const pw.TextStyle(
                          fontSize: 8.5,
                          color: PdfColors.black,
                        ),
                      ),
                    ],
                  ),
                ),
                pw.SizedBox(height: 5),
                // Exact 272pt table columns: 44 / 156 / 42 / 30
                pw.Row(
                  children: [
                    pw.SizedBox(
                      width: 44,
                      child: pw.Text(
                        'Lot #',
                        style: pw.TextStyle(
                          fontSize: 8.5,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                    ),
                    pw.SizedBox(
                      width: 156,
                      child: pw.Text(
                        'Item / Title',
                        style: pw.TextStyle(
                          fontSize: 8.5,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                    ),
                    pw.SizedBox(
                      width: 42,
                      child: pw.Text(
                        'Category',
                        style: pw.TextStyle(
                          fontSize: 8.5,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                    ),
                    pw.SizedBox(
                      width: 30,
                      child: pw.Text(
                        'Photos',
                        textAlign: pw.TextAlign.right,
                        style: pw.TextStyle(
                          fontSize: 8.5,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
                pw.Container(
                  margin: const pw.EdgeInsets.symmetric(vertical: 2),
                  height: 0.8,
                  color: PdfColors.black,
                ),
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      if (usingItemRows)
                        for (final item in visibleItems)
                          () {
                            final photoCount = item.sourceFilenames.isNotEmpty
                                ? item.sourceFilenames.length
                                : (item.ownerPhotos.isNotEmpty
                                    ? item.ownerPhotos.length
                                    : (photoCountByLot[item.lotNumber] ?? 0));
                            final catLabel = item.category
                                .replaceAll('_', ' ')
                                .trim();
                            final titleText = item.title.trim().isNotEmpty
                                ? item.title.trim()
                                : '${item.yearOrEra} ${item.denomination}'.trim();
                            return pw.Padding(
                              padding:
                                  const pw.EdgeInsets.symmetric(vertical: 1.5),
                              child: pw.Row(
                                children: [
                                  pw.SizedBox(
                                    width: 44,
                                    child: pw.Text(
                                      truncateWithEllipsis(item.lotItemId, 8),
                                      style: pw.TextStyle(
                                        fontSize: 8.5,
                                        fontWeight: pw.FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                  pw.SizedBox(
                                    width: 156,
                                    child: pw.Text(
                                      truncateWithEllipsis(titleText, 30),
                                      style: const pw.TextStyle(fontSize: 8.5),
                                    ),
                                  ),
                                  pw.SizedBox(
                                    width: 42,
                                    child: pw.Text(
                                      truncateWithEllipsis(
                                        catLabel.isEmpty ? 'coin' : catLabel,
                                        8,
                                      ),
                                      style: const pw.TextStyle(fontSize: 8.0),
                                    ),
                                  ),
                                  pw.SizedBox(
                                    width: 30,
                                    child: pw.Text(
                                      '$photoCount',
                                      textAlign: pw.TextAlign.right,
                                      style: const pw.TextStyle(fontSize: 8.5),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }()
                      else
                        for (final lot in visibleLots)
                          pw.Padding(
                            padding:
                                const pw.EdgeInsets.symmetric(vertical: 1.5),
                            child: pw.Row(
                              children: [
                                pw.SizedBox(
                                  width: 44,
                                  child: pw.Text(
                                    truncateWithEllipsis(lot.lotNumber, 8),
                                    style: pw.TextStyle(
                                      fontSize: 8.5,
                                      fontWeight: pw.FontWeight.bold,
                                    ),
                                  ),
                                ),
                                pw.SizedBox(
                                  width: 156,
                                  child: pw.Text(
                                    lot.isUnassigned
                                        ? 'Needs lot number'
                                        : '${lot.photoSeqs.length} photos in lot',
                                    style: const pw.TextStyle(fontSize: 8.5),
                                  ),
                                ),
                                pw.SizedBox(
                                  width: 42,
                                  child: pw.Text(
                                    'lot',
                                    style: const pw.TextStyle(fontSize: 8.0),
                                  ),
                                ),
                                pw.SizedBox(
                                  width: 30,
                                  child: pw.Text(
                                    '${lot.photoSeqs.length}',
                                    textAlign: pw.TextAlign.right,
                                    style: const pw.TextStyle(fontSize: 8.5),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      if (hasOverflow)
                        pw.Container(
                          width: double.infinity,
                          margin: const pw.EdgeInsets.only(top: 3),
                          padding: const pw.EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 2,
                          ),
                          decoration: pw.BoxDecoration(
                            border: pw.Border.all(
                              color: PdfColors.black,
                              width: 0.8,
                            ),
                          ),
                          child: pw.Text(
                            '+ $overflowCount more items -- see CSV/JSON backup',
                            style: pw.TextStyle(
                              fontSize: 8.5,
                              fontWeight: pw.FontWeight.bold,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                pw.Container(height: 0.9, color: PdfColors.black),
                pw.SizedBox(height: 3),
                pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Text(
                      truncateWithEllipsis('AJBATCH:$cleanBatchId', 34),
                      style: pw.TextStyle(
                        fontSize: 7.5,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                    pw.Text(
                      'App sign-in required',
                      style: const pw.TextStyle(fontSize: 7.5),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );

    return doc.save();
  }

  /// Build PDF bytes for whichever [LotLabelOptions.format] is selected.
  static Future<Uint8List> buildForOptions(LotLabelOptions options) {
    final start = _clampedStart(options);
    final end = _clampedEnd(options, start);
    switch (options.format) {
      case LotLabelFormat.thermal125x225:
        return buildThermalRoll125x225Pdf(options);
      case LotLabelFormat.thermal4x6:
        return buildThermalSheet4x6Pdf(options);
      case LotLabelFormat.letter85x11:
        final cleanPrefix = options.prefix.trim().toUpperCase();
        return buildPdfBytes(
          startNumber: start,
          endNumber: end,
          includeCheatSheet: options.includeCheatSheet,
          prefix: LotLabelOptions.validatePrefix(cleanPrefix) == null
              ? cleanPrefix
              : '',
        );
    }
  }

  /// Print with explicit non-scaled [format] (`dynamicLayout: false`).
  static Future<bool> printWithExactFormat({
    required Uint8List bytes,
    required PdfPageFormat format,
    required String jobName,
  }) async {
    final override = layoutPdfOverride;
    if (override != null) {
      return override(bytes, format, jobName);
    }
    return Printing.layoutPdf(
      name: jobName,
      format: format,
      dynamicLayout: false,
      onLayout: (_) async => bytes,
    );
  }

  /// Save / share PDF directly (works cleanly on mobile/web even if OS print dialog scales).
  static Future<void> downloadPdf({
    required Uint8List bytes,
    required String filename,
  }) async {
    final override = sharePdfOverride;
    if (override != null) {
      await override(bytes, filename);
      return;
    }
    await Printing.sharePdf(bytes: bytes, filename: filename);
  }
}
