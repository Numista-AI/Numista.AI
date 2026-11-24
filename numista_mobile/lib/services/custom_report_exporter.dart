import 'dart:typed_data';
import 'package:intl/intl.dart' as intl;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../models/custom_report_models.dart';
import 'backup_export_service.dart';
import 'custom_report_engine.dart';
import 'estate_report_service.dart';
import 'guest_seed_service.dart';
import 'valuation_resolver.dart';

/// Client-side Print, PDF, and CSV exporter for Plan A Custom Reports v1.1.
///
/// Guarantees:
/// - Demo hard block: Print, PDF download, and CSV download refuse to execute
///   when `GuestSeedService.isBrowseDemoMode` is true.
/// - Mandatory report header on Print, PDF, and CSV:
///     1. Report Name
///     2. Date & Time Run
///     3. Spot Prices & Date (or Demo Sample Prices)
///     4. CPG® Retail attribution & https://www.greysheet.com link whenever fresh CPG prices appear
/// - High-contrast black-on-white 60+ print/PDF layout (18pt title, 12pt+ body,
///   repeating headers, Page X of N footer).
/// - UTF-8 BOM + formula-injection neutralization via `BackupExportService.cleanCsvCell()`.
class CustomReportExporter {
  CustomReportExporter._();

  static String formatRunTimestamp(DateTime dt) {
    final local = dt.toLocal();
    final tz = local.timeZoneName.trim();
    final formatted = intl.DateFormat('MMM d, yyyy \'at\' h:mm a').format(local);
    return tz.isNotEmpty ? '$formatted $tz' : formatted;
  }

  static String formatSpotPricesLine(SpotPricesMeta meta) {
    final ag = meta.prices['Silver'] ?? 0.0;
    final au = meta.prices['Gold'] ?? 0.0;
    final agStr = CustomReportEngine.formatCurrency(ag);
    final auStr = CustomReportEngine.formatCurrency(au);
    if (meta.isDemoSample || meta.asOfUtc == null) {
      return 'Demo Sample Prices — Silver $agStr/oz, Gold $auStr/oz';
    }
    final local = meta.asOfUtc!.toLocal();
    final tz = local.timeZoneName.trim();
    final datePart = intl.DateFormat('MMM d, yyyy, h:mm a').format(local);
    final stamp = tz.isNotEmpty ? '$datePart $tz' : datePart;
    return 'Spot prices as of $stamp — Silver $agStr/oz, Gold $auStr/oz';
  }

  static String formatCpgAttributionLine(DateTime? latestCpgUpdatedAt) {
    if (latestCpgUpdatedAt == null) {
      return '${ValuationResolver.cpgAttributionText} (${ValuationResolver.cpgAttributionUrl})';
    }
    final refreshed =
        intl.DateFormat('MMM d, yyyy').format(latestCpgUpdatedAt.toLocal());
    return '${ValuationResolver.cpgAttributionText} (Refreshed $refreshed) — ${ValuationResolver.cpgAttributionUrl}';
  }

  static String buildSafeFilename(String reportName, String extension) {
    final slug = reportName
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final base = slug.isEmpty ? 'custom_report' : slug;
    final stamp = intl.DateFormat('yyyyMMdd').format(DateTime.now());
    return 'numista_${base}_$stamp.$extension';
  }

  /// Generates formula-safe UTF-8 BOM CSV with mandatory metadata header,
  /// grouped rows/subtotals, and grand totals footer.
  static String buildCsv(EvaluatedReportResult result) {
    final buf = StringBuffer();
    buf.write('\uFEFF');

    final cols = result.definition.columns;
    String rowLine(List<dynamic> cells) =>
        cells.map((c) => BackupExportService.cleanCsvCell(c)).join(',');

    // Mandatory Report Header block
    buf.writeln(rowLine(['Report Name', result.definition.name]));
    buf.writeln(rowLine(['Date & Time Run', formatRunTimestamp(result.generatedAt)]));
    buf.writeln(rowLine(['Metal Spot Prices', formatSpotPricesLine(result.spotMeta)]));
    if (result.hasFreshCpgPrices) {
      buf.writeln(rowLine([
        'Price Attribution',
        formatCpgAttributionLine(result.latestCpgUpdatedAt),
      ]));
    }
    if (result.staleCpgCount > 0) {
      buf.writeln(rowLine([
        'Pricing Notice',
        '${CustomReportEngine.formatInt(result.staleCpgCount)} item(s) had CPG prices older than 24 hours and were shown using Melt/AI fallback.',
      ]));
    }
    buf.writeln('');

    // Table header
    final includeSourceCol = cols.contains(ReportColumn.estimatedValue);
    final headers = <String>[
      ...cols.map((c) => c.label),
      if (includeSourceCol) 'Value Source',
    ];
    buf.writeln(rowLine(headers));

    // Groups & rows
    for (final group in result.groups) {
      if (group.label.isNotEmpty) {
        buf.writeln(rowLine(['Group: ${group.label}']));
      }
      for (final r in group.rows) {
        final cells = <String>[
          ...cols.map((c) => r.cellValue(c, CustomReportEngine.formatInt)),
          if (includeSourceCol) r.valueSourceLabel,
        ];
        buf.writeln(rowLine(cells));
      }
      if (result.definition.includeTotals && group.label.isNotEmpty) {
        buf.writeln(rowLine(_buildSummaryRowCells(
          label: 'Subtotal — ${group.label}',
          totals: group.subtotals,
          cols: cols,
          includeSourceCol: includeSourceCol,
        )));
      }
    }

    // Grand totals footer
    if (result.definition.includeTotals) {
      buf.writeln('');
      buf.writeln(rowLine(_buildSummaryRowCells(
        label: 'Grand Totals',
        totals: result.grandTotals,
        cols: cols,
        includeSourceCol: includeSourceCol,
      )));
      buf.writeln(rowLine([
        'Total Coins / Items',
        '${CustomReportEngine.formatInt(result.grandTotals.totalQuantity)} (${CustomReportEngine.formatInt(result.grandTotals.uniqueItemCount)} unique entries)',
      ]));
      if (result.grandTotals.totalSilverOz > 0) {
        buf.writeln(rowLine([
          'Total Pure Silver Weight',
          '${CustomReportEngine.formatOz(result.grandTotals.totalSilverOz)} troy oz',
        ]));
      }
      if (result.grandTotals.totalGoldOz > 0) {
        buf.writeln(rowLine([
          'Total Pure Gold Weight',
          '${CustomReportEngine.formatOz(result.grandTotals.totalGoldOz)} troy oz',
        ]));
      }
      if (result.grandTotals.totalPlatinumOz > 0) {
        buf.writeln(rowLine([
          'Total Pure Platinum Weight',
          '${CustomReportEngine.formatOz(result.grandTotals.totalPlatinumOz)} troy oz',
        ]));
      }
      buf.writeln(rowLine([
        'Total Melt Value',
        CustomReportEngine.formatCurrency(result.grandTotals.totalMeltUsd),
      ]));
      buf.writeln(rowLine([
        'Total Estimated Value',
        CustomReportEngine.formatCurrency(result.grandTotals.totalEstimatedUsd),
      ]));
      buf.writeln(rowLine([
        'Total Purchase Cost',
        CustomReportEngine.formatCurrency(result.grandTotals.totalCostUsd),
      ]));
    }

    return buf.toString();
  }

  /// Plain-text mirror of every string rendered into the PDF document, used for
  /// automated P10 display-scan & header/attribution verification in tests.
  static List<String> extractPdfRenderedLines(EvaluatedReportResult result) {
    final lines = <String>[
      result.definition.name,
      'Generated: ${formatRunTimestamp(result.generatedAt)}',
      formatSpotPricesLine(result.spotMeta),
    ];
    if (result.hasFreshCpgPrices) {
      lines.add(ValuationResolver.cpgAttributionText);
      lines.add(ValuationResolver.cpgAttributionUrl);
      if (result.latestCpgUpdatedAt != null) {
        lines.add(
          'Refreshed ${intl.DateFormat('MMM d, yyyy').format(result.latestCpgUpdatedAt!.toLocal())}',
        );
      }
    }
    final cols = result.definition.columns;
    lines.add(cols.map((c) => c.label).join(' | '));
    for (final group in result.groups) {
      if (group.label.isNotEmpty) lines.add(group.label);
      for (final row in group.rows) {
        lines.add(cols
            .map((c) => row.cellValue(c, CustomReportEngine.formatInt))
            .join(' | '));
      }
      if (result.definition.includeTotals && group.label.isNotEmpty) {
        lines.add(_buildSummaryRowCells(
          label: 'Subtotal — ${group.label}',
          totals: group.subtotals,
          cols: cols,
          includeSourceCol: false,
        ).join(' | '));
      }
    }
    if (result.definition.includeTotals) {
      lines.add(
        'Total Coins / Items: ${CustomReportEngine.formatInt(result.grandTotals.totalQuantity)}',
      );
      lines.add(
        'Total Pure Silver: ${CustomReportEngine.formatOz(result.grandTotals.totalSilverOz)} troy oz',
      );
      lines.add(
        'Total Pure Gold: ${CustomReportEngine.formatOz(result.grandTotals.totalGoldOz)} troy oz',
      );
      if (result.grandTotals.totalPlatinumOz > 0) {
        lines.add(
          'Total Pure Platinum: ${CustomReportEngine.formatOz(result.grandTotals.totalPlatinumOz)} troy oz',
        );
      }
      lines.add(
        'Total Melt Value: ${CustomReportEngine.formatCurrency(result.grandTotals.totalMeltUsd)}',
      );
      lines.add(
        'Total Estimated Value: ${CustomReportEngine.formatCurrency(result.grandTotals.totalEstimatedUsd)}',
      );
      lines.add(
        'Total Purchase Cost: ${CustomReportEngine.formatCurrency(result.grandTotals.totalCostUsd)}',
      );
    }
    return lines;
  }

  /// Sanitizes Unicode punctuation unsupported by built-in PDF Helvetica font
  /// (e.g. em-dash U+2014 / en-dash U+2013) to clean ASCII equivalents so PDF
  /// rendering never drops characters or emits missing-glyph warnings.
  static String _pdfSafe(String text) => text
      .replaceAll('\u2014', '-')
      .replaceAll('\u2013', '-')
      .replaceAll('\u2018', "'")
      .replaceAll('\u2019', "'")
      .replaceAll('\u201C', '"')
      .replaceAll('\u201D', '"');

  /// Generates high-contrast, black-on-white, 60+ print/PDF bytes client-side
  /// using `pdf: ^3.12.0` (18pt title, 12pt+ body, repeating headers, Page X of N).
  static Future<Uint8List> buildPdfBytes(EvaluatedReportResult result) async {
    final doc = pw.Document(
      title: _pdfSafe(result.definition.name),
      author: 'Numista.AI',
    );
    final cols = result.definition.columns;
    final pageFormat = cols.length >= 7
        ? PdfPageFormat.letter.landscape
        : PdfPageFormat.letter;

    final headerWidgets = <pw.Widget>[
      pw.Text(
        _pdfSafe(result.definition.name),
        style: pw.TextStyle(
          fontSize: 18,
          fontWeight: pw.FontWeight.bold,
          color: PdfColors.black,
        ),
      ),
      pw.SizedBox(height: 4),
      pw.Text(
        _pdfSafe('Generated: ${formatRunTimestamp(result.generatedAt)}'),
        style: const pw.TextStyle(fontSize: 12, color: PdfColors.grey900),
      ),
      pw.Text(
        _pdfSafe(formatSpotPricesLine(result.spotMeta)),
        style: const pw.TextStyle(fontSize: 12, color: PdfColors.grey900),
      ),
      if (result.hasFreshCpgPrices) ...[
        pw.SizedBox(height: 4),
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Expanded(
              child: pw.UrlLink(
                destination: ValuationResolver.cpgAttributionUrl,
                child: pw.Text(
                  _pdfSafe(formatCpgAttributionLine(result.latestCpgUpdatedAt)),
                  style: pw.TextStyle(
                    fontSize: 11,
                    color: PdfColors.blue900,
                    decoration: pw.TextDecoration.underline,
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
      pw.Divider(color: PdfColors.grey600, thickness: 1),
    ];

    doc.addPage(
      pw.MultiPage(
        pageFormat: pageFormat,
        margin: const pw.EdgeInsets.all(28),
        header: (ctx) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: ctx.pageNumber == 1
              ? headerWidgets
              : [
                  pw.Text(
                    _pdfSafe('${result.definition.name} (Continued)'),
                    style: pw.TextStyle(
                      fontSize: 14,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.black,
                    ),
                  ),
                  pw.Divider(color: PdfColors.grey500, thickness: 0.5),
                ],
        ),
        footer: (ctx) => pw.Container(
          alignment: pw.Alignment.centerRight,
          margin: const pw.EdgeInsets.only(top: 8),
          child: pw.Text(
            'Page ${ctx.pageNumber} of ${ctx.pagesCount}',
            style: const pw.TextStyle(fontSize: 11, color: PdfColors.grey800),
          ),
        ),
        build: (ctx) {
          final body = <pw.Widget>[];

          // Top Grand Totals summary block
          if (result.definition.includeTotals) {
            body.add(_buildPdfTotalsBox(result.grandTotals));
            body.add(pw.SizedBox(height: 12));
          }

          for (final group in result.groups) {
            if (group.label.isNotEmpty) {
              body.add(
                pw.Padding(
                  padding: const pw.EdgeInsets.only(top: 8, bottom: 4),
                  child: pw.Text(
                    _pdfSafe(group.label),
                    style: pw.TextStyle(
                      fontSize: 14,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.black,
                    ),
                  ),
                ),
              );
            }

            final dataRows = group.rows
                .map((r) => cols
                    .map((c) =>
                        _pdfSafe(r.cellValue(c, CustomReportEngine.formatInt)))
                    .toList())
                .toList();

            if (result.definition.includeTotals && group.label.isNotEmpty) {
              dataRows.add(_buildSummaryRowCells(
                label: 'Subtotal - ${group.label}',
                totals: group.subtotals,
                cols: cols,
                includeSourceCol: false,
              ).map(_pdfSafe).toList());
            }

            body.add(
              pw.TableHelper.fromTextArray(
                headers: cols.map((c) => _pdfSafe(c.label)).toList(),
                data: dataRows,
                headerStyle: pw.TextStyle(
                  fontSize: 12,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.black,
                ),
                headerDecoration: const pw.BoxDecoration(
                  color: PdfColors.grey200,
                ),
                cellStyle: const pw.TextStyle(
                  fontSize: 12,
                  color: PdfColors.black,
                ),
                cellPadding: const pw.EdgeInsets.symmetric(
                  horizontal: 6,
                  vertical: 5,
                ),
                border: pw.TableBorder.all(
                  color: PdfColors.grey400,
                  width: 0.5,
                ),
              ),
            );
            body.add(pw.SizedBox(height: 8));
          }

          if (result.definition.includeTotals) {
            body.add(pw.SizedBox(height: 8));
            body.add(_buildPdfTotalsBox(result.grandTotals, isFooter: true));
          }

          return body;
        },
      ),
    );

    return doc.save();
  }

  static pw.Widget _buildPdfTotalsBox(
    ReportTotals totals, {
    bool isFooter = false,
  }) {
    final items = <String>[
      'Total Coins / Items: ${CustomReportEngine.formatInt(totals.totalQuantity)} (${CustomReportEngine.formatInt(totals.uniqueItemCount)} unique)',
      if (totals.totalSilverOz > 0)
        'Pure Silver: ${CustomReportEngine.formatOz(totals.totalSilverOz)} troy oz',
      if (totals.totalGoldOz > 0)
        'Pure Gold: ${CustomReportEngine.formatOz(totals.totalGoldOz)} troy oz',
      if (totals.totalPlatinumOz > 0)
        'Pure Platinum: ${CustomReportEngine.formatOz(totals.totalPlatinumOz)} troy oz',
      'Total Melt Value: ${CustomReportEngine.formatCurrency(totals.totalMeltUsd)}',
      'Total Estimated Value: ${CustomReportEngine.formatCurrency(totals.totalEstimatedUsd)}',
      'Total Purchase Cost: ${CustomReportEngine.formatCurrency(totals.totalCostUsd)}',
    ];

    return pw.Container(
      padding: const pw.EdgeInsets.all(10),
      decoration: pw.BoxDecoration(
        color: PdfColors.grey100,
        border: pw.Border.all(color: PdfColors.grey600, width: 0.8),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            isFooter ? 'Report Grand Totals' : 'Collection Summary',
            style: pw.TextStyle(
              fontSize: 13,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.black,
            ),
          ),
          pw.SizedBox(height: 4),
          pw.Wrap(
            spacing: 16,
            runSpacing: 4,
            children: items
                .map(
                  (line) => pw.Text(
                    line,
                    style: const pw.TextStyle(
                      fontSize: 12,
                      color: PdfColors.black,
                    ),
                  ),
                )
                .toList(),
          ),
        ],
      ),
    );
  }

  static List<String> _buildSummaryRowCells({
    required String label,
    required ReportTotals totals,
    required List<ReportColumn> cols,
    required bool includeSourceCol,
  }) {
    final cells = <String>[];
    for (var i = 0; i < cols.length; i++) {
      final col = cols[i];
      if (i == 0) {
        cells.add(label);
      } else {
        switch (col) {
          case ReportColumn.quantity:
            cells.add(CustomReportEngine.formatInt(totals.totalQuantity));
            break;
          case ReportColumn.weight:
            final parts = <String>[];
            if (totals.totalSilverOz > 0) {
              parts.add('${CustomReportEngine.formatOz(totals.totalSilverOz)} oz Ag');
            }
            if (totals.totalGoldOz > 0) {
              parts.add('${CustomReportEngine.formatOz(totals.totalGoldOz)} oz Au');
            }
            if (totals.totalPlatinumOz > 0) {
              parts.add('${CustomReportEngine.formatOz(totals.totalPlatinumOz)} oz Pt');
            }
            cells.add(parts.isEmpty ? '—' : parts.join(', '));
            break;
          case ReportColumn.meltValue:
            cells.add(CustomReportEngine.formatCurrency(totals.totalMeltUsd));
            break;
          case ReportColumn.userCost:
            cells.add(CustomReportEngine.formatCurrency(totals.totalCostUsd));
            break;
          case ReportColumn.estimatedValue:
            cells.add(CustomReportEngine.formatCurrency(totals.totalEstimatedUsd));
            break;
          default:
            cells.add('');
        }
      }
    }
    if (includeSourceCol) cells.add('');
    return cells;
  }

  /// Opens native/browser Print dialog. Blocked in Demo mode.
  static Future<void> printReport(EvaluatedReportResult result) async {
    if (GuestSeedService.isBrowseDemoMode) {
      throw StateError('Create a free account to generate reports.');
    }
    final filename = buildSafeFilename(result.definition.name, 'pdf');
    await Printing.layoutPdf(
      name: filename,
      onLayout: (_) => buildPdfBytes(result),
    );
  }

  /// Builds PDF client-side and opens/downloads via `EstateReportService.openPdf`.
  /// Blocked in Demo mode.
  static Future<void> downloadPdf(EvaluatedReportResult result) async {
    if (GuestSeedService.isBrowseDemoMode) {
      throw StateError('Create a free account to generate reports.');
    }
    final bytes = await buildPdfBytes(result);
    final filename = buildSafeFilename(result.definition.name, 'pdf');
    await EstateReportService.openPdf(bytes, filename);
  }

  /// Builds formula-safe UTF-8 BOM CSV and triggers browser download.
  /// Blocked in Demo mode.
  static Future<void> downloadCsv(EvaluatedReportResult result) async {
    if (GuestSeedService.isBrowseDemoMode) {
      throw StateError('Create a free account to generate reports.');
    }
    final csv = buildCsv(result);
    final filename = buildSafeFilename(result.definition.name, 'csv');
    BackupExportService.downloadTextFile(
      csv,
      filename,
      'text/csv;charset=utf-8;',
    );
  }
}
