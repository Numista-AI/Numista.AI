import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

/// Brand-neutral printable Numbered Lot Cards (LOT 1 - LOT 50) plus a
/// large-print 1-page Field Photo Cheat Sheet on Page 1.
///
/// 100% offline — zero network requests, zero brand names.
class LotCardPdfGenerator {
  LotCardPdfGenerator._();

  static const Set<int> _rotatableNumbers = <int>{6, 9, 16, 18, 66, 68, 81, 89, 91, 99};

  /// Build PDF bytes for Page 1 Field Photo Cheat Sheet + cut-out Lot Cards [startNumber..endNumber].
  static Future<Uint8List> buildPdfBytes({
    int startNumber = 1,
    int endNumber = 50,
    bool includeCheatSheet = true,
  }) async {
    final doc = pw.Document(
      title: 'Numbered Lot Cards ($startNumber-$endNumber)',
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
      doc.addPage(_buildCardsPage(slice));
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

  static pw.Page _buildCardsPage(List<int> numbers) {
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
                    ? _buildSingleCard(numbers[leftIdx])
                    : pw.SizedBox(),
              ),
              pw.SizedBox(width: 14),
              pw.Expanded(
                child: rightIdx < numbers.length
                    ? _buildSingleCard(numbers[rightIdx])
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

  static pw.Widget _buildSingleCard(int lotNumber) {
    final isRotatable = _rotatableNumbers.contains(lotNumber);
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
              pw.Text(
                'LOT $lotNumber',
                style: pw.TextStyle(
                  fontSize: 54,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.black,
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
}
