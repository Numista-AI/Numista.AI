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
}

class InventoryLabelPdfService {
  static const String canonicalOrigin = 'https://numista.ai';
  static const String neutralLabelHeader = 'Physical Inventory Label';

  // Exact point geometries (72 pt = 1 inch)
  static const double smallLabelWidthPt = 162.0;
  static const double smallLabelHeightPt = 90.0;
  static const double smallMarginPt = 4.0;

  static const double largeLabelWidthPt = 288.0;
  static const double largeLabelHeightPt = 432.0;
  static const double largeMarginPt = 10.0;

  // Minimum font sizes & row truncation caps (MF-5 / T7)
  static const double smallCodeFontPt = 13.0;
  static const double smallNameFontPt = 8.0;
  static const double smallLocationFontPt = 7.5;
  static const double smallMetaFontPt = 7.5;

  static const double largeCodeFontPt = 22.0;
  static const double largeTypeFontPt = 11.0;
  static const double largeStripFontPt = 11.0;
  static const double largeMetaFontPt = 10.0;
  static const double largeRowFontPt = 9.0;
  static const int largeMaxManifestRows = 16;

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

  /// Generates a 2.25" x 1.25" (162 x 90 pt) Jadens thermal barcode/QR label.
  static Future<Uint8List> buildSmallLabelPdf({
    required InventoryContainer container,
    required List<InventoryItemRecord> items,
    bool usePreviewOriginForQa = false,
    Uri? currentBaseUri,
    bool? overrideBrowseDemoMode,
    bool compressPdf = true,
  }) async {
    _guardDemoMode(overrideBrowseDemoMode);

    final activeItems = items.where((i) => !i.isVoided).toList();
    final qrUrl = buildContainerQrUrl(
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

    final safeCode = truncateWithEllipsis(container.code, 14);
    final safeName = truncateWithEllipsis(
      container.name.isEmpty ? container.type : container.name,
      22,
    );
    final safeLoc = truncateWithEllipsis(
      container.storageLocation.isEmpty ? 'Unassigned' : container.storageLocation,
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

  /// Generates a 4" x 6" (288 x 432 pt) Jadens shipping/box manifest label
  /// with tamper seal strip, canonical QR, privacy-first no-$ default, and
  /// strict 16-row itemized manifest cap + QR overflow footer.
  static Future<Uint8List> buildLargeLabelPdf({
    required InventoryContainer container,
    required List<InventoryItemRecord> items,
    String? collectorHeaderRaw,
    bool includeValues = false,
    bool usePreviewOriginForQa = false,
    Uri? currentBaseUri,
    bool? overrideBrowseDemoMode,
    bool compressPdf = true,
  }) async {
    _guardDemoMode(overrideBrowseDemoMode);

    final activeItems = items.where((i) => !i.isVoided).toList();
    final qrUrl = buildContainerQrUrl(
      container.id,
      usePreviewOriginForQa: usePreviewOriginForQa,
      currentBaseUri: currentBaseUri,
    );

    var coinCount = 0;
    var currencyCount = 0;
    var totalUnits = 0;
    for (final item in activeItems) {
      if (item.collection == 'currency') {
        currencyCount++;
      } else {
        coinCount++;
      }
      totalUnits += item.inventoriedQty > 0 ? item.inventoriedQty : item.quantity;
    }

    final manifestLines = buildLargeManifestLines(
      activeItems,
      includeValues: includeValues,
    );
    final hasOverflowFooter = activeItems.length > largeMaxManifestRows;

    final doc = pw.Document(compress: compressPdf);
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
            pw.SizedBox(height: 2),
            pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        truncateWithEllipsis(container.code, 16),
                        maxLines: 1,
                        style: pw.TextStyle(
                          fontSize: largeCodeFontPt,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      pw.SizedBox(height: 2),
                      pw.Text(
                        truncateWithEllipsis(container.type.toUpperCase(), 24),
                        maxLines: 1,
                        style: pw.TextStyle(
                          fontSize: largeTypeFontPt,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      pw.SizedBox(height: 4),
                      pw.Text(
                        truncateWithEllipsis(
                          container.name.isEmpty
                              ? container.type
                              : container.name,
                          28,
                        ),
                        maxLines: 1,
                        style: pw.TextStyle(
                          fontSize: largeStripFontPt,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      pw.SizedBox(height: 6),
                      pw.Text(
                        truncateWithEllipsis(
                          'LOC: ${container.storageLocation.isEmpty ? "Unassigned" : container.storageLocation}',
                          28,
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
                pw.SizedBox(width: 8),
                pw.BarcodeWidget(
                  barcode: pw.Barcode.qrCode(),
                  data: qrUrl,
                  width: 100,
                  height: 100,
                ),
              ],
            ),
            pw.SizedBox(height: 3),
            pw.Container(
              width: double.infinity,
              padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              decoration: pw.BoxDecoration(
                border: pw.Border.all(width: 1),
              ),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    truncateWithEllipsis(
                      container.sealSerial != null &&
                              container.sealSerial!.trim().isNotEmpty
                          ? 'TAMPER SEAL: ${container.sealSerial}'
                          : 'TAMPER SEAL: UNSEALED',
                      42,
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
                      container.sealedAt != null &&
                              container.sealedAt!.trim().isNotEmpty
                          ? 'Sealed: ${_shortDate(container.sealedAt)}'
                          : 'Status: ${container.isSealed ? "SEALED" : "OPEN"}',
                      44,
                    ),
                    maxLines: 1,
                    style: const pw.TextStyle(fontSize: largeMetaFontPt),
                  ),
                  pw.SizedBox(height: 2),
                  pw.Text(
                    'Coins: $coinCount | Currency: $currencyCount | Units: $totalUnits',
                    maxLines: 1,
                    style: pw.TextStyle(
                      fontSize: largeMetaFontPt,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
            pw.SizedBox(height: 3),
            pw.Text(
              'ITEMIZED CONTENTS',
              style: pw.TextStyle(
                fontSize: largeMetaFontPt,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
            pw.Divider(height: 3, thickness: 0.8),
            pw.Expanded(
              child: manifestLines.isEmpty
                  ? pw.Text(
                      'No items recorded in this container yet.',
                      style: const pw.TextStyle(fontSize: largeRowFontPt),
                    )
                  : pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        for (var idx = 0; idx < manifestLines.length; idx++)
                          pw.Padding(
                            padding: pw.EdgeInsets.only(
                              bottom: (hasOverflowFooter &&
                                      idx == manifestLines.length - 1)
                                  ? 0
                                  : 1.0,
                            ),
                            child: pw.Text(
                              manifestLines[idx],
                              maxLines: 1,
                              style: pw.TextStyle(
                                fontSize: largeRowFontPt,
                                fontWeight: (hasOverflowFooter &&
                                        idx == manifestLines.length - 1)
                                    ? pw.FontWeight.bold
                                    : pw.FontWeight.normal,
                              ),
                            ),
                          ),
                      ],
                    ),
            ),
            pw.Divider(height: 3, thickness: 0.5),
            pw.Text(
              'Scan QR -> Sign in -> Single-container view',
              maxLines: 1,
              style: const pw.TextStyle(fontSize: largeRowFontPt),
            ),
          ],
        ),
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
