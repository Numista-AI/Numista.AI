import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../models/inventory_container_model.dart';
import '../utils/inventory_label_sanitizer.dart';
import 'box_qr_label_service.dart';
import 'guest_seed_service.dart';
import 'inventory_label_pdf_service.dart';

class BoxQrLabelSpec {
  final int number;
  final String scanCode;

  const BoxQrLabelSpec({
    required this.number,
    required this.scanCode,
  });

  String get qrUrl => BoxQrLabelService.buildScanUrl(scanCode);
}

class BoxQrLabelPair {
  final BoxQrLabelSpec? leftOdd;
  final BoxQrLabelSpec? rightEven;

  const BoxQrLabelPair({this.leftOdd, this.rightEven});
}

/// Prints 2.25 x 1.25 in (162 x 90 pt) two-up QR stickers matching the Stage 1
/// physical layout:
/// - Odd numbers on left half, even numbers on right half, separated by a cut line.
/// - Bare number on top (NO "#" character), strictly >= 10.0 pt everywhere.
/// - Optional Roman numeral second line (10.0 pt, OFF by default, outside QR).
/// - Plain high-error-correction QR code encoding https://numista.ai/scan?code=<code >.
class BoxQrLabelPdfService {
  BoxQrLabelPdfService._();

  static const double pageWidthPt = InventoryLabelPdfService.smallLabelWidthPt; // 162.0
  static const double pageHeightPt = InventoryLabelPdfService.smallLabelHeightPt; // 90.0
  static const double minFontPt = 10.0;

  /// Groups arbitrary sorted specs into two-up sticker pages where every odd
  /// number sits on the left half and every even number sits on the right half.
  static List<BoxQrLabelPair> pairTwoUp(List<BoxQrLabelSpec> specs) {
    if (specs.isEmpty) return const [];
    final sorted = List<BoxQrLabelSpec>.from(specs)
      ..sort((a, b) => a.number.compareTo(b.number));

    final pairs = <BoxQrLabelPair>[];
    var i = 0;
    while (i < sorted.length) {
      final cur = sorted[i];
      if (cur.number.isOdd) {
        BoxQrLabelSpec? right;
        if (i + 1 < sorted.length && sorted[i + 1].number == cur.number + 1) {
          right = sorted[i + 1];
          i += 2;
        } else {
          i += 1;
        }
        pairs.add(BoxQrLabelPair(leftOdd: cur, rightEven: right));
      } else {
        // Standalone even start (or isolated even number) sits on the right half.
        pairs.add(BoxQrLabelPair(leftOdd: null, rightEven: cur));
        i += 1;
      }
    }
    return pairs;
  }

  static double _numberFontSize(int number, {required bool showRoman}) {
    final len = number.toString().length;
    if (showRoman) {
      if (len <= 3) return 15.0;
      if (len == 4) return 13.5;
      return 12.0;
    }
    if (len <= 3) return 22.0;
    if (len == 4) return 18.0;
    return 15.0;
  }

  static Future<Uint8List> buildTwoUpPdfFromContainers(
    List<InventoryContainer> containers, {
    bool showRoman = false,
    bool compressPdf = true,
    bool? overrideBrowseDemoMode,
  }) {
    final specs = <BoxQrLabelSpec>[];
    for (final c in containers) {
      final numVal = c.boxNumber;
      if (numVal == null || numVal < 1) continue;
      final scan = c.scanCode.trim().isNotEmpty
          ? c.scanCode.trim().toUpperCase()
          : c.code.trim().toUpperCase();
      specs.add(BoxQrLabelSpec(number: numVal, scanCode: scan));
    }
    return buildTwoUpPdf(
      specs,
      showRoman: showRoman,
      compressPdf: compressPdf,
      overrideBrowseDemoMode: overrideBrowseDemoMode,
    );
  }

  static Future<Uint8List> buildTwoUpPdf(
    List<BoxQrLabelSpec> specs, {
    bool showRoman = false,
    bool compressPdf = true,
    bool? overrideBrowseDemoMode,
  }) async {
    final inDemo = overrideBrowseDemoMode ?? GuestSeedService.isBrowseDemoMode;
    if (inDemo) {
      throw StateError('Label printing is disabled in Browse Demo Mode.');
    }
    if (specs.isEmpty) {
      throw ArgumentError('At least one numbered label is required.');
    }

    final pairs = pairTwoUp(specs);
    final doc = pw.Document(
      compress: compressPdf,
      title: 'Box QR Labels 2.25x1.25',
      author: 'AJsCollections.Ai',
    );
    const pageFormat = PdfPageFormat(pageWidthPt, pageHeightPt, marginAll: 0);

    for (final pair in pairs) {
      doc.addPage(
        pw.Page(
          pageFormat: pageFormat,
          build: (ctx) => pw.SizedBox(
            width: pageWidthPt,
            height: pageHeightPt,
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
              children: [
                pw.SizedBox(
                  width: 80.5,
                  child: _buildHalf(pair.leftOdd, showRoman: showRoman),
                ),
                _buildCutLine(),
                pw.SizedBox(
                  width: 80.5,
                  child: _buildHalf(pair.rightEven, showRoman: showRoman),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return doc.save();
  }

  static pw.Widget _buildCutLine() {
    return pw.SizedBox(
      width: 1.0,
      height: pageHeightPt,
      child: pw.Column(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: List<pw.Widget>.generate(
          11,
          (_) => pw.Container(
            width: 0.8,
            height: 4.5,
            color: PdfColors.grey500,
          ),
        ),
      ),
    );
  }

  static pw.Widget _buildHalf(
    BoxQrLabelSpec? spec, {
    required bool showRoman,
  }) {
    if (spec == null) {
      return pw.SizedBox(width: 80.5, height: pageHeightPt);
    }

    // Bare number only (NEVER prefix "#"); sanitize to ASCII.
    final numText = sanitizePdfAscii('${spec.number}');
    final roman =
        showRoman ? sanitizePdfAscii(BoxQrLabelService.toRoman(spec.number)) : '';
    final hasRoman = roman.isNotEmpty;
    final numPt = _numberFontSize(spec.number, showRoman: hasRoman);
    final qrSize = hasRoman ? 44.0 : 54.0;

    return pw.Padding(
      padding: const pw.EdgeInsets.fromLTRB(4, 2, 4, 2),
      child: pw.Column(
        mainAxisAlignment: pw.MainAxisAlignment.center,
        crossAxisAlignment: pw.CrossAxisAlignment.center,
        children: [
          pw.Text(
            numText,
            maxLines: 1,
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(
              fontSize: numPt >= minFontPt ? numPt : minFontPt,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.black,
            ),
          ),
          if (hasRoman)
            pw.Padding(
              padding: const pw.EdgeInsets.only(top: 0.5, bottom: 1.5),
              child: pw.Text(
                roman,
                maxLines: 1,
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(
                  fontSize: minFontPt, // strictly >= 10.0 pt (never inside QR)
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.black,
                ),
              ),
            )
          else
            pw.SizedBox(height: 3),
          pw.BarcodeWidget(
            barcode: pw.Barcode.qrCode(
              errorCorrectLevel: pw.BarcodeQRCorrectionLevel.high,
            ),
            data: spec.qrUrl,
            width: qrSize,
            height: qrSize,
            color: PdfColors.black,
            backgroundColor: PdfColors.white,
          ),
        ],
      ),
    );
  }

  static Future<void> printPdf({
    required Uint8List bytes,
    required String filename,
  }) {
    return Printing.layoutPdf(
      name: sanitizePdfAscii(filename),
      onLayout: (_) async => bytes,
    );
  }
}
