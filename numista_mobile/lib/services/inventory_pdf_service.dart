import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../models/inventory_models.dart';
import 'estate_report_service.dart';
import 'guest_seed_service.dart';
import 'signed_photo_url_service.dart';

typedef ThumbnailBytesFetcher = Future<Uint8List?> Function(String imageUrl);

/// Plan B Cyclic Inventory v1.2 — Large-Print Count Sheet PDF Generator (B-A3).
///
/// Key Standing Rules:
/// - N2: NEVER puts the collector's email address in the printed count-sheet header
///       that gets scanned! Any string containing '@' is sanitized to a non-email label.
/// - Plan v1.2 N4: Fetches thumbnail image bytes client-side and embeds them directly
///       via `pw.MemoryImage` — NEVER embeds a live signed URL in the PDF.
/// - Demo Block (§5.2): Strictly refuses to generate, print, or download PDFs when
///       `GuestSeedService.isBrowseDemoMode` is true.
class InventoryPdfService {
  static final RegExp _emailPattern =
      RegExp(r'[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}');

  /// Sanitizes collector header label so an email address can NEVER be printed (N2).
  static String sanitizeCollectorHeaderLabel(String? rawLabel) {
    final trimmed = (rawLabel ?? '').trim();
    if (trimmed.isEmpty || _emailPattern.hasMatch(trimmed) || trimmed.contains('@')) {
      return 'My Collection';
    }
    return trimmed;
  }

  /// Default client-side thumbnail fetcher: resolves private GCS paths via
  /// `SignedPhotoUrlService` (15-min owner-only V4 signed GET) and downloads raw bytes
  /// so ONLY `pw.MemoryImage` bytes ever enter the PDF (never a signed URL string).
  static Future<Uint8List?> _defaultFetchThumbnailBytes(String rawUrl) async {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return null;
    try {
      String? fetchUrl = trimmed;
      if (SignedPhotoUrlService.needsSigning(trimmed)) {
        fetchUrl = await SignedPhotoUrlService.resolve(trimmed);
      }
      if (fetchUrl == null || fetchUrl.isEmpty) return null;
      final resp = await http
          .get(Uri.parse(fetchUrl))
          .timeout(const Duration(seconds: 8));
      if (resp.statusCode == 200 && resp.bodyBytes.isNotEmpty) {
        return resp.bodyBytes;
      }
    } catch (_) {}
    return null;
  }

  static String _asciiSafePdfText(String text) {
    return text
        .replaceAll('—', '-')
        .replaceAll('–', '-')
        .replaceAll('•', '|')
        .replaceAll('≥', '>=');
  }

  /// Generates a large-print (60+ friendly) PDF Count Sheet with per-page QR code,
  /// embedded thumbnail bytes (`pw.MemoryImage`), checkboxes, handwritten NOTES boxes,
  /// free-notes footer, and sign-off block.
  ///
  /// Throws [DemoModeBlockedException] if `GuestSeedService.isBrowseDemoMode` is true.
  static Future<Uint8List> buildCountSheetPdf({
    required InventoryCycle cycle,
    required String collectorLabel,
    DateTime? printDate,
    ThumbnailBytesFetcher? thumbnailFetcher,
    bool compressPdf = true,
  }) async {
    if (GuestSeedService.isBrowseDemoMode) {
      throw const DemoModeBlockedException();
    }

    final safeCollector = sanitizeCollectorHeaderLabel(collectorLabel);
    final dateStr = DateFormat('MMMM d, yyyy').format(printDate ?? DateTime.now());
    final fetcher = thumbnailFetcher ?? _defaultFetchThumbnailBytes;

    // Pre-fetch thumbnail bytes client-side so we embed ONLY pw.MemoryImage bytes
    final thumbCache = <String, pw.MemoryImage?>{};
    for (final item in cycle.items) {
      final url = item.imageUrlObverse.trim();
      if (url.isNotEmpty && !thumbCache.containsKey(url)) {
        final bytes = await fetcher(url);
        if (bytes != null && bytes.isNotEmpty) {
          try {
            thumbCache[url] = pw.MemoryImage(bytes);
          } catch (_) {
            thumbCache[url] = null;
          }
        } else {
          thumbCache[url] = null;
        }
      }
    }

    final itemsById = {for (final it in cycle.items) it.coinId: it};
    final groupsByKey = {for (final g in cycle.groups) g.groupKey: g};

    // Build effective pages (fallback to chunking items by 6 if cycle.pages is empty)
    final effectivePages = cycle.pages.isNotEmpty
        ? cycle.pages
        : _fallbackPages(cycle);

    final doc = pw.Document(
      compress: compressPdf,
      title: 'Collection Checkup - ${cycle.displayLabel}',
      author: 'Numista.AI',
    );

    for (final page in effectivePages) {
      final pageItems = page.coinIds
          .map((id) => itemsById[id])
          .whereType<InventoryCycleItem>()
          .toList();

      // Primary group pick reason for this page header
      String pageGroupSummary = cycle.displayLabel;
      if (pageItems.isNotEmpty) {
        final g = groupsByKey[pageItems.first.groupKey];
        if (g != null && g.pickReason.isNotEmpty) {
          pageGroupSummary = g.pickReason;
        } else if (pageItems.first.storageLocation.isNotEmpty) {
          pageGroupSummary = pageItems.first.storageLocation;
        }
      }

      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.letter,
          margin: const pw.EdgeInsets.all(28),
          build: (pw.Context ctx) {
            return pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
              children: [
                // ── Page Header (N2: NO email address!) + Per-Page High-ECC QR ──
                pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Expanded(
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Text(
                            'Collection Checkup - Count Sheet',
                            style: pw.TextStyle(
                              fontSize: 18,
                              fontWeight: pw.FontWeight.bold,
                              color: PdfColors.black,
                            ),
                          ),
                          pw.SizedBox(height: 4),
                          pw.Text(
                            'Collector: ${_asciiSafePdfText(safeCollector)}  |  ${_asciiSafePdfText(cycle.displayLabel)}',
                            style: const pw.TextStyle(fontSize: 12, color: PdfColors.black),
                          ),
                          pw.Text(
                            'Date: $dateStr  |  Page ${page.pageNumber} of ${page.totalPages}',
                            style: const pw.TextStyle(fontSize: 12, color: PdfColors.black),
                          ),
                          pw.SizedBox(height: 2),
                          pw.Text(
                            'Group: ${_asciiSafePdfText(pageGroupSummary)}',
                            style: pw.TextStyle(
                              fontSize: 12,
                              fontWeight: pw.FontWeight.bold,
                              color: PdfColors.black,
                            ),
                          ),
                        ],
                      ),
                    ),
                    pw.SizedBox(width: 12),
                    pw.Column(
                      children: [
                        pw.BarcodeWidget(
                          barcode: pw.Barcode.qrCode(
                            errorCorrectLevel: pw.BarcodeQRCorrectionLevel.high,
                          ),
                          data: page.qrToken.isNotEmpty
                              ? page.qrToken
                              : 'numista:inv:v1:${cycle.cycleId}:p${page.pageNumber}',
                          width: 65, // ~0.9 in
                          height: 65,
                          drawText: false,
                        ),
                        pw.SizedBox(height: 2),
                        pw.Text(
                          'Page ${page.pageNumber}/${page.totalPages}',
                          style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700),
                        ),
                      ],
                    ),
                  ],
                ),
                pw.SizedBox(height: 8),
                pw.Divider(thickness: 1.5, color: PdfColors.black),
                pw.SizedBox(height: 6),

                // ── Item Rows (Large Print, Checkboxes, Embedded Thumbnails, NOTES Box) ──
                ...pageItems.asMap().entries.map((entry) {
                  final rowNum = entry.key + 1;
                  final item = entry.value;
                  final thumb = thumbCache[item.imageUrlObverse.trim()];
                  return _buildItemRow(rowNum, item, thumb);
                }),

                pw.Spacer(),

                // ── Page Footer: Free Notes Area + Sign-Off Line ──
                pw.Container(
                  padding: const pw.EdgeInsets.all(8),
                  decoration: pw.BoxDecoration(
                    border: pw.Border.all(color: PdfColors.black, width: 1),
                  ),
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        'Free Notes (general box or session observations):',
                        style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
                      ),
                      pw.SizedBox(height: 16),
                      pw.Divider(color: PdfColors.grey600, thickness: 0.6),
                      pw.SizedBox(height: 16),
                      pw.Divider(color: PdfColors.grey600, thickness: 0.6),
                    ],
                  ),
                ),
                pw.SizedBox(height: 10),
                pw.Text(
                  'Counted by: _______________________   Date: ______________   Initials: ________',
                  style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
                ),
              ],
            );
          },
        ),
      );
    }

    return doc.save();
  }

  static pw.Widget _buildCheckbox(String label) {
    return pw.Row(
      mainAxisSize: pw.MainAxisSize.min,
      children: [
        pw.Container(
          width: 14,
          height: 14,
          decoration: pw.BoxDecoration(
            border: pw.Border.all(color: PdfColors.black, width: 1.4),
          ),
        ),
        pw.SizedBox(width: 4),
        pw.Text(label, style: const pw.TextStyle(fontSize: 12, color: PdfColors.black)),
      ],
    );
  }

  static pw.Widget _buildItemRow(
    int rowNum,
    InventoryCycleItem item,
    pw.MemoryImage? thumb,
  ) {
    final descParts = <String>[
      if (item.year.isNotEmpty) item.year,
      if (item.mintMark.isNotEmpty) item.mintMark,
      if (item.denomination.isNotEmpty) item.denomination,
      if (item.variety.isNotEmpty) item.variety,
      if (item.condition.isNotEmpty) item.condition,
      if (item.certNumber.isNotEmpty) 'Cert #${item.certNumber}',
    ];
    final detailLine = descParts.isNotEmpty ? descParts.join(' | ') : item.titleSnapshot;
    final locLabel = item.storageLocation.isNotEmpty ? item.storageLocation : 'Not listed';

    return pw.Container(
      margin: const pw.EdgeInsets.only(bottom: 8),
      padding: const pw.EdgeInsets.all(6),
      decoration: pw.BoxDecoration(
        border: pw.Border.all(color: PdfColors.black, width: 1),
      ),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          // Row # + Embedded Thumbnail Bytes (never a signed URL!)
          pw.Column(
            children: [
              pw.Text(
                '#$rowNum',
                style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold),
              ),
              pw.SizedBox(height: 3),
              pw.Container(
                width: 46,
                height: 46,
                alignment: pw.Alignment.center,
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(color: PdfColors.grey700, width: 0.8),
                ),
                child: thumb != null
                    ? pw.Image(thumb, width: 44, height: 44, fit: pw.BoxFit.cover)
                    : pw.Text('COIN', style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
              ),
            ],
          ),
          pw.SizedBox(width: 8),
          // Details + Checkboxes + Handwritten NOTES Box
          pw.Expanded(
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  item.titleSnapshot.isNotEmpty ? item.titleSnapshot : detailLine,
                  style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
                ),
                pw.Text(
                  '$detailLine  |  Location: $locLabel',
                  style: const pw.TextStyle(fontSize: 12),
                ),
                pw.SizedBox(height: 5),
                pw.Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  children: [
                    _buildCheckbox('Found'),
                    _buildCheckbox('Not found'),
                    _buildCheckbox('Moved'),
                    _buildCheckbox('Condition changed'),
                  ],
                ),
                pw.SizedBox(height: 5),
                // Dedicated handwritten NOTES box (>= 0.6 in / ~44pt)
                pw.Container(
                  height: 44,
                  width: double.infinity,
                  padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 3),
                  decoration: pw.BoxDecoration(
                    border: pw.Border.all(color: PdfColors.grey800, width: 0.9),
                  ),
                  child: pw.Text(
                    'NOTES:',
                    style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold, color: PdfColors.grey800),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static List<InventoryCyclePage> _fallbackPages(InventoryCycle cycle) {
    final ids = cycle.items.map((e) => e.coinId).toList();
    if (ids.isEmpty) return [];
    const perPage = 6;
    final total = (ids.length / perPage).ceil();
    final out = <InventoryCyclePage>[];
    for (var i = 0; i < total; i++) {
      final end = (i + 1) * perPage;
      out.add(InventoryCyclePage(
        pageNumber: i + 1,
        totalPages: total,
        qrToken: 'numista:inv:v1:${cycle.cycleId}:p${i + 1}',
        coinIds: ids.sublist(i * perPage, end > ids.length ? ids.length : end),
      ));
    }
    return out;
  }

  /// Opens the print dialog for the Count Sheet (blocked in Demo mode).
  static Future<void> printCountSheet({
    required InventoryCycle cycle,
    required String collectorLabel,
  }) async {
    if (GuestSeedService.isBrowseDemoMode) {
      throw const DemoModeBlockedException();
    }
    final bytes = await buildCountSheetPdf(
      cycle: cycle,
      collectorLabel: collectorLabel,
    );
    await Printing.layoutPdf(onLayout: (_) async => bytes);
  }

  /// Downloads/opens the Count Sheet PDF using EstateReportService.openPdf (blocked in Demo mode).
  static Future<void> downloadCountSheet({
    required InventoryCycle cycle,
    required String collectorLabel,
  }) async {
    if (GuestSeedService.isBrowseDemoMode) {
      throw const DemoModeBlockedException();
    }
    final bytes = await buildCountSheetPdf(
      cycle: cycle,
      collectorLabel: collectorLabel,
    );
    final filename = 'Collection_Checkup_${cycle.cycleId}.pdf';
    await EstateReportService.openPdf(bytes, filename);
  }
}
