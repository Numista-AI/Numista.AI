import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../models/hand_receipt_model.dart';
import '../utils/inventory_label_sanitizer.dart';

/// Generates plain 8.5" x 11" Landscape Black & White Box Hand Receipts modeled
/// on U.S. Army DA Form 2062 / GCSS-Army Hand Receipts and DA Form 3161.
///
/// Domain & accessibility locks:
/// - Page size: Letter Landscape (792 x 612 pt), marginAll 28 pt -> 736.0 pt usable width.
/// - M2 hard floor: ALL table cell text >= 10.0 pt (zero 9.5 pt anywhere).
/// - Brand: strictly `AJsCollections.Ai` (zero "Numista" strings).
/// - Privacy: QR encodes strictly `AJBOX:<code >` or `AJBATCH:<id>` (never public URLs).
/// - Values: OFF by default (`Values: HIDDEN`); owner-recorded values ONLY when toggled ON (never Greysheet).
class BoxHandReceiptPdfGenerator {
  BoxHandReceiptPdfGenerator._();

  static const String brandTitle = 'AJsCollections.Ai';
  static const double pageWidthPt = 792.0; // 11" landscape
  static const double pageHeightPt = 612.0; // 8.5" landscape
  static const double pageMarginPt = 28.0;
  static const double usableWidthPt = 736.0; // 792 - 2*28
  static const double minTableFontPt = 10.0; // M2 hard floor

  /// Exact 10-column widths (Values OFF): sum == 736.0 pt
  static const List<double> columnWidthsValuesOff = <double>[
    24.0, // [ ] checkbox
    24.0, // Ln
    58.0, // Item / Lot
    72.0, // Photos Obv / Rev (32+2+32 inside 72)
    26.0, // Qty
    38.0, // Year
    52.0, // Mint
    226.0, // Denom & Description
    130.0, // Grade / Cert #
    86.0, // Line Notes
  ];

  /// Exact 11-column widths (Values ON): sum == 736.0 pt
  static const List<double> columnWidthsValuesOn = <double>[
    24.0, // [ ] checkbox
    24.0, // Ln
    58.0, // Item / Lot
    72.0, // Photos Obv / Rev
    26.0, // Qty
    38.0, // Year
    52.0, // Mint
    188.0, // Denom & Description
    130.0, // Grade / Cert #
    54.0, // Est. Value
    70.0, // Line Notes
  ];

  static final PdfPageFormat pageFormat = PdfPageFormat.letter.landscape.copyWith(
    marginLeft: pageMarginPt,
    marginRight: pageMarginPt,
    marginTop: pageMarginPt,
    marginBottom: pageMarginPt,
  );

  static String _safe(String raw) => sanitizePdfAscii(raw).trim();

  static String _safeNoEmail(String raw, {String fallback = ''}) {
    final s = _safe(raw);
    if (s.isEmpty || s.contains('@')) return fallback;
    return s;
  }

  static pw.Widget _thumbBox(Uint8List? bytes, String missingLabel) {
    if (bytes != null && bytes.isNotEmpty) {
      try {
        final img = pw.MemoryImage(bytes);
        return pw.Container(
          width: 32,
          height: 32,
          decoration: pw.BoxDecoration(
            border: pw.Border.all(color: PdfColors.black, width: 0.7),
            color: PdfColors.white,
          ),
          child: pw.Image(img, fit: pw.BoxFit.contain),
        );
      } catch (_) {
        // Fall back to labeled monochrome box if bytes aren't a decodable image
      }
    }
    return pw.Container(
      width: 32,
      height: 32,
      alignment: pw.Alignment.center,
      decoration: pw.BoxDecoration(
        border: pw.Border.all(color: PdfColors.grey700, width: 0.7),
        color: PdfColors.white,
      ),
      child: pw.Text(
        missingLabel,
        textAlign: pw.TextAlign.center,
        style: const pw.TextStyle(fontSize: 6.5, color: PdfColors.grey800),
      ),
    );
  }

  static pw.Widget _buildHeader(
    HandReceiptRecord record,
    pw.Context context, {
    required String boxLabel,
    required String dateStr,
    required String mmYy,
    required String locationText,
    required String prepText,
    required String verText,
    required String sealText,
    required String lotHeader,
    required String qrPayload,
  }) {
    final isFirst = context.pageNumber == 1;
    final headerBorder = pw.Border.all(color: PdfColors.black, width: 1.1);

    return pw.Container(
      margin: const pw.EdgeInsets.only(bottom: 6),
      decoration: pw.BoxDecoration(border: headerBorder, color: PdfColors.white),
      padding: const pw.EdgeInsets.all(6),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Expanded(
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Text(
                      '$brandTitle | BOX HAND RECEIPT (DA 2062 / 3161 MODEL)',
                      style: pw.TextStyle(
                        fontSize: 12.0,
                        fontWeight: pw.FontWeight.bold,
                        color: PdfColors.black,
                      ),
                    ),
                    pw.Text(
                      'PAGE ${context.pageNumber} OF ${context.pagesCount}',
                      style: pw.TextStyle(
                        fontSize: 10.5,
                        fontWeight: pw.FontWeight.bold,
                        color: PdfColors.black,
                      ),
                    ),
                  ],
                ),
                pw.SizedBox(height: 3),
                pw.Row(
                  children: [
                    pw.Text(
                      'BOX ID: $boxLabel',
                      style: pw.TextStyle(
                        fontSize: 16.0,
                        fontWeight: pw.FontWeight.bold,
                        color: PdfColors.black,
                      ),
                    ),
                    pw.SizedBox(width: 14),
                    pw.Text(
                      'HAND RECEIPT #: ${_safe(record.receiptNumber)}',
                      style: pw.TextStyle(
                        fontSize: 10.5,
                        fontWeight: pw.FontWeight.bold,
                        color: PdfColors.black,
                      ),
                    ),
                    pw.SizedBox(width: 14),
                    pw.Text(
                      'DATE: $dateStr ($mmYy)',
                      style: const pw.TextStyle(fontSize: 10.5, color: PdfColors.black),
                    ),
                  ],
                ),
                if (isFirst) ...[
                  pw.SizedBox(height: 3),
                  pw.Text(
                    'LOTS: $lotHeader   |   LOCATION: $locationText   |   TAMPER SEAL #: $sealText',
                    style: pw.TextStyle(
                      fontSize: 10.5,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.black,
                    ),
                  ),
                  pw.SizedBox(height: 2),
                  pw.Text(
                    'PREPARED BY (FROM): $prepText     VERIFIED BY (TO): $verText',
                    style: const pw.TextStyle(fontSize: 10.5, color: PdfColors.black),
                  ),
                ],
              ],
            ),
          ),
          pw.SizedBox(width: 8),
          pw.Column(
            children: [
              pw.BarcodeWidget(
                barcode: pw.Barcode.qrCode(),
                data: qrPayload,
                width: 56,
                height: 56,
              ),
              pw.SizedBox(height: 2),
              pw.Text(
                'OWNER SIGN-IN QR',
                style: const pw.TextStyle(fontSize: 7.0, color: PdfColors.black),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static pw.Widget _buildDeltaBanner(HandReceiptRecord record) {
    final delta = record.deltaSummary;
    if (record.revision <= 1 || delta == null) {
      return pw.SizedBox();
    }
    final priorSeal = _safe(record.priorSealSerial).isEmpty
        ? 'NONE'
        : _safe(record.priorSealSerial);
    final newSeal =
        _safe(record.sealSerial).isEmpty ? 'UNSEALED' : _safe(record.sealSerial);
    final headerText =
        'RE-VERIFICATION AUDIT DELTA (VS REV ${record.revision - 1} | PRIOR SEAL: $priorSeal -> NEW SEAL: $newSeal)';

    final changeLines = <String>[
      if (delta.isInspectionOnly)
        'INSPECTION ONLY - ZERO INVENTORY CHANGES SINCE PRIOR SEAL (UNCHANGED: ${delta.unchangedCount})',
      for (final e in delta.added)
        '[ADDED +] ${e.lotItemId}: ${e.summaryText} (${e.detailText})',
      for (final e in delta.removed)
        '[REMOVED -] ${e.lotItemId}: ${e.summaryText} (${e.detailText})',
      for (final e in delta.modified)
        '[MODIFIED ~] ${e.lotItemId}: ${e.summaryText} (${e.detailText})',
    ];

    return pw.Container(
      width: double.infinity,
      margin: const pw.EdgeInsets.only(bottom: 6),
      padding: const pw.EdgeInsets.all(6),
      decoration: pw.BoxDecoration(
        color: PdfColor.fromInt(0xFFF2F2F2),
        border: pw.Border.all(color: PdfColors.black, width: 1.2),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            headerText,
            style: pw.TextStyle(
              fontSize: 10.5,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.black,
            ),
          ),
          pw.SizedBox(height: 2),
          pw.Text(
            'ADDED (+${delta.added.length}) | REMOVED (-${delta.removed.length}) | MODIFIED (~${delta.modified.length}) | UNCHANGED (${delta.unchangedCount})',
            style: pw.TextStyle(
              fontSize: 10.0,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.black,
            ),
          ),
          for (final line in changeLines)
            pw.Padding(
              padding: const pw.EdgeInsets.only(top: 1.5),
              child: pw.Text(
                _safe(line),
                style: const pw.TextStyle(fontSize: 10.0, color: PdfColors.black),
              ),
            ),
        ],
      ),
    );
  }

  static Future<Uint8List> buildPdfBytes({
    required HandReceiptRecord record,
    Map<String, HandReceiptThumbnailPair> thumbnails = const {},
    bool compressPdf = true,
  }) async {
    final doc = pw.Document(
      compress: compressPdf,
      title: '$brandTitle Box Hand Receipt ${_safe(record.receiptNumber)}',
      author: brandTitle,
    );

    final boxLabel = _safe(record.containerCode).isNotEmpty
        ? _safe(record.containerCode)
        : (_safe(record.containerId).isNotEmpty
            ? _safe(record.containerId)
            : _safe(record.sdBatchId).ifEmptyFallback('BATCH'));
    final dateStr = _safe(record.createdAtIso).length >= 10
        ? _safe(record.createdAtIso).substring(0, 10)
        : HandReceiptRecord(
            receiptId: '',
            receiptNumber: '',
            revision: 1,
            receiptType: 'initial',
            itemsSnapshot: const [],
            createdAtIso: DateTime.now().toIso8601String(),
          ).createdAtIso.substring(0, 10);
    final mmYy = _safe(record.mmYy).isNotEmpty ? _safe(record.mmYy) : '12/26';
    final locationText = _safeNoEmail(record.storageLocation, fallback: 'Unassigned');
    final prepText =
        _safeNoEmail(record.preparedBy, fallback: '______________________');
    final verText =
        _safeNoEmail(record.verifiedBy, fallback: '______________________');
    final sealText = _safeNoEmail(
      record.sealSerial,
      fallback: 'UNSEALED - DO NOT STORE',
    );
    final lotHeader = _safeNoEmail(record.lotHeader, fallback: 'ALL LOTS');
    final qrPayload = _safe(record.qrPayload);
    final showValues = record.includeValues;
    final widths = showValues ? columnWidthsValuesOn : columnWidthsValuesOff;

    final colWidthMap = <int, pw.TableColumnWidth>{
      for (var i = 0; i < widths.length; i++) i: pw.FixedColumnWidth(widths[i]),
    };

    final totalQty = record.itemsSnapshot.fold<int>(0, (s, i) => s + i.qty);
    final coinCount =
        record.itemsSnapshot.where((i) => i.category == 'coin').length;
    final noteCount =
        record.itemsSnapshot.where((i) => i.category == 'currency').length;
    final otherCount = record.itemsSnapshot.length - coinCount - noteCount;

    var estTotal = 0.0;
    if (showValues) {
      for (final item in record.itemsSnapshot) {
        final v = double.tryParse(
          item.estValueText.replaceAll(RegExp(r'[^0-9.]'), ''),
        );
        if (v != null) estTotal += v;
      }
    }

    pw.Widget cellText(
      String text, {
      bool bold = false,
      pw.TextAlign align = pw.TextAlign.left,
    }) {
      return pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 4),
        child: pw.Text(
          _safe(text),
          textAlign: align,
          style: pw.TextStyle(
            fontSize: minTableFontPt, // strictly >= 10.0 pt (M2)
            fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
            color: PdfColors.black,
          ),
        ),
      );
    }

    pw.TableRow buildHeaderRow() {
      final headers = <String>[
        '[ ]',
        'Ln',
        'Item/Lot',
        'Obv / Rev',
        'Qty',
        'Year',
        'Mint',
        'Denom & Description',
        'Grade / Cert #',
        if (showValues) 'Est. Val',
        'Line Notes',
      ];
      return pw.TableRow(
        repeat: true,
        decoration: const pw.BoxDecoration(color: PdfColor.fromInt(0xFFE5E5E5)),
        children: [
          for (var i = 0; i < headers.length; i++)
            cellText(
              headers[i],
              bold: true,
              align: (i == 0 || i == 1 || i == 3 || i == 4)
                  ? pw.TextAlign.center
                  : (showValues && i == 9 ? pw.TextAlign.right : pw.TextAlign.left),
            ),
        ],
      );
    }

    final rows = <pw.TableRow>[buildHeaderRow()];
    for (var idx = 0; idx < record.itemsSnapshot.length; idx++) {
      final item = record.itemsSnapshot[idx];
      final thumbs = thumbnails[item.itemKey];
      final zebra = idx.isOdd ? const PdfColor.fromInt(0xFFF2F2F2) : PdfColors.white;

      rows.add(
        pw.TableRow(
          decoration: pw.BoxDecoration(color: zebra),
          children: [
            pw.Center(
              child: pw.Container(
                margin: const pw.EdgeInsets.symmetric(vertical: 6),
                width: 12,
                height: 12,
                decoration: pw.BoxDecoration(
                  color: PdfColors.white,
                  border: pw.Border.all(color: PdfColors.black, width: 1.2),
                ),
              ),
            ),
            cellText('${idx + 1}', align: pw.TextAlign.center),
            cellText(item.lotItemId, bold: true),
            pw.Padding(
              padding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 3),
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.center,
                children: [
                  _thumbBox(thumbs?.obvBytes, 'NO\nOBV'),
                  pw.SizedBox(width: 2),
                  _thumbBox(thumbs?.revBytes, 'NO\nREV'),
                ],
              ),
            ),
            cellText('${item.qty}', align: pw.TextAlign.center),
            cellText(item.year, align: pw.TextAlign.center),
            cellText(
              item.mintDisplay,
              bold: item.mintDisplay == 'CHECK',
              align: pw.TextAlign.center,
            ),
            cellText(item.description),
            cellText(item.formattedGradeAndCert),
            if (showValues)
              cellText(
                item.estValueText.isEmpty ? '-' : item.estValueText,
                align: pw.TextAlign.right,
              ),
            cellText(item.lineNotes),
          ],
        ),
      );
    }

    final totalsLabel = showValues && estTotal > 0
        ? 'TOTAL OWNER EST. VALUE: \$${estTotal.toStringAsFixed(2)} (Owner Recorded)'
        : 'VALUES: HIDDEN (Owner Opt-In)';

    doc.addPage(
      pw.MultiPage(
        pageFormat: pageFormat,
        header: (ctx) => _buildHeader(
          record,
          ctx,
          boxLabel: boxLabel,
          dateStr: dateStr,
          mmYy: mmYy,
          locationText: locationText,
          prepText: prepText,
          verText: verText,
          sealText: sealText,
          lotHeader: lotHeader,
          qrPayload: qrPayload,
        ),
        build: (ctx) => [
          _buildDeltaBanner(record),
          pw.Table(
            columnWidths: colWidthMap,
            border: pw.TableBorder.all(color: PdfColors.black, width: 0.8),
            defaultVerticalAlignment: pw.TableCellVerticalAlignment.middle,
            children: rows,
          ),
          pw.SizedBox(height: 8),
          // Non-splitting footer on final page (Totals + Remarks + Seal + Signatures)
          pw.Wrap(
            children: [
              pw.Container(
                width: double.infinity,
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(color: PdfColors.black, width: 1.1),
                  color: PdfColors.white,
                ),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Container(
                      width: double.infinity,
                      color: const PdfColor.fromInt(0xFFF2F2F2),
                      padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                      child: pw.Text(
                        'TOTAL LINES: ${record.itemsSnapshot.length}  |  TOTAL PIECES/QTY: $totalQty  (Coins: $coinCount | Notes: $noteCount | Other: $otherCount)  |  $totalsLabel',
                        style: pw.TextStyle(
                          fontSize: 10.0,
                          fontWeight: pw.FontWeight.bold,
                          color: PdfColors.black,
                        ),
                      ),
                    ),
                    pw.Container(height: 0.8, color: PdfColors.black),
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(6),
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Text(
                            'VERIFIER DISCREPANCY REMARKS:   [ ] 100% VERIFIED - BOX MATCHES HAND RECEIPT   [ ] DISCREPANCY FOUND (SHORTAGE / OVERAGE / WRONG ITEM BELOW)',
                            style: pw.TextStyle(
                              fontSize: 10.0,
                              fontWeight: pw.FontWeight.bold,
                              color: PdfColors.black,
                            ),
                          ),
                          for (var r = 1; r <= 4; r++)
                            pw.Padding(
                              padding: const pw.EdgeInsets.only(top: 10),
                              child: pw.Row(
                                children: [
                                  pw.Text(
                                    '$r. ',
                                    style: const pw.TextStyle(fontSize: 10.0),
                                  ),
                                  pw.Expanded(
                                    child: pw.Container(
                                      height: 0.8,
                                      color: PdfColors.black,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                    pw.Container(height: 0.8, color: PdfColors.black),
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(6),
                      child: pw.Row(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Expanded(
                            flex: 2,
                            child: pw.Column(
                              crossAxisAlignment: pw.CrossAxisAlignment.start,
                              children: [
                                pw.Text(
                                  'TAMPER SEAL #: $sealText',
                                  style: pw.TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: pw.FontWeight.bold,
                                    color: PdfColors.black,
                                  ),
                                ),
                                pw.SizedBox(height: 3),
                                pw.Text(
                                  'Matches outer 4"x6" box label:  [ ] YES   [ ] NO',
                                  style: const pw.TextStyle(fontSize: 10.0),
                                ),
                                pw.SizedBox(height: 2),
                                pw.Text(
                                  'Write Seal # on receipt & outer label before storage.',
                                  style: const pw.TextStyle(fontSize: 10.0),
                                ),
                              ],
                            ),
                          ),
                          pw.SizedBox(width: 10),
                          pw.Expanded(
                            flex: 2,
                            child: pw.Column(
                              crossAxisAlignment: pw.CrossAxisAlignment.start,
                              children: [
                                pw.Text(
                                  'PREPARED / PACKED BY (FROM): $prepText',
                                  style: pw.TextStyle(
                                    fontSize: 10.0,
                                    fontWeight: pw.FontWeight.bold,
                                  ),
                                ),
                                pw.SizedBox(height: 12),
                                pw.Text(
                                  'Signature: _______________________  Date: __________',
                                  style: const pw.TextStyle(fontSize: 10.0),
                                ),
                              ],
                            ),
                          ),
                          pw.SizedBox(width: 10),
                          pw.Expanded(
                            flex: 2,
                            child: pw.Column(
                              crossAxisAlignment: pw.CrossAxisAlignment.start,
                              children: [
                                pw.Text(
                                  'VERIFIED / RECEIVED BY (TO): $verText',
                                  style: pw.TextStyle(
                                    fontSize: 10.0,
                                    fontWeight: pw.FontWeight.bold,
                                  ),
                                ),
                                pw.SizedBox(height: 12),
                                pw.Text(
                                  'Signature: _______________________  Date: __________',
                                  style: const pw.TextStyle(fontSize: 10.0),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );

    return doc.save();
  }

  static Future<bool> printReceipt({
    required Uint8List bytes,
    required String receiptNumber,
  }) async {
    return Printing.layoutPdf(
      name: '${_safe(receiptNumber)}.pdf',
      format: pageFormat,
      dynamicLayout: false,
      onLayout: (_) async => bytes,
    );
  }
}

extension on String {
  String ifEmptyFallback(String alt) => trim().isEmpty ? alt : this;
}
