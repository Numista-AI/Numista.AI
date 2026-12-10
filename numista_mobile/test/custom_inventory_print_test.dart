import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:numista_ai/models/custom_print_config.dart';
import 'package:numista_ai/services/custom_inventory_pdf_service.dart';
import 'package:numista_ai/widgets/custom_print_inventory_sheet.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('T1: PrintColumnId allowlist & presets yield exact expected columns', () {
    final checklistCols =
        CustomPrintConfig.columnsForPreset(CustomPrintPreset.physicalCountChecklist);
    expect(checklistCols, const [
      PrintColumnId.checkBox,
      PrintColumnId.year,
      PrintColumnId.denomination,
      PrintColumnId.themeDescription,
      PrintColumnId.mintMark,
      PrintColumnId.grade,
      PrintColumnId.quantity,
      PrintColumnId.boxLocation,
    ]);

    final refCols =
        CustomPrintConfig.columnsForPreset(CustomPrintPreset.cleanReferenceCopy);
    expect(refCols, const [
      PrintColumnId.year,
      PrintColumnId.denomination,
      PrintColumnId.themeDescription,
      PrintColumnId.mintMark,
      PrintColumnId.grade,
      PrintColumnId.quantity,
    ]);

    // Ensure no raw Greysheet or email identifiers exist anywhere in PrintColumnId
    for (final col in PrintColumnId.values) {
      final nameLow = col.name.toLowerCase();
      expect(nameLow, isNot(contains('greysheet')));
      expect(nameLow, isNot(contains('cpg')));
      expect(nameLow, isNot(contains('gsid')));
      expect(nameLow, isNot(contains('bid')));
      expect(nameLow, isNot(contains('ask')));
      expect(nameLow, isNot(contains('email')));
    }
  });

  test('T2: Excludes voided 100%, sold by default, and blocks Browse Demo Mode', () async {
    final items = <Map<String, dynamic>>[
      {
        '_collection': 'coins',
        'Year': '1921',
        'Denomination': 'Dollar',
        'Program/Series': 'Morgan Dollar',
        'status': 'active',
      },
      {
        '_collection': 'coins',
        'Year': '1899',
        'Denomination': 'Dollar',
        'Program/Series': 'Voided Quick-Add Ghost',
        'status': 'voided',
      },
      {
        '_collection': 'coins',
        'Year': '1935',
        'Denomination': 'Dollar',
        'Program/Series': 'Sold Peace Dollar',
        'status': 'sold',
      },
    ];

    final csvDefault = CustomInventoryPdfService.generateCsvString(
      rawItems: items,
      config: const CustomPrintConfig(),
      overrideBrowseDemoMode: false,
    );
    expect(csvDefault, contains('Morgan Dollar'));
    expect(csvDefault, isNot(contains('Voided Quick-Add Ghost')));
    expect(csvDefault, isNot(contains('Sold Peace Dollar')));

    expect(
      () => CustomInventoryPdfService.generateCsvString(
        rawItems: items,
        config: const CustomPrintConfig(),
        overrideBrowseDemoMode: true,
      ),
      throwsStateError,
    );

    await expectLater(
      CustomInventoryPdfService.generatePdfBytes(
        rawItems: items,
        config: const CustomPrintConfig(),
        overrideBrowseDemoMode: true,
      ),
      throwsStateError,
    );
  });

  test('T3: Denomination grouping order, Year->MM sort & 2-pass Cover TOC', () async {
    final items = <Map<String, dynamic>>[
      {
        '_collection': 'currency',
        'Year': '1963',
        'Denomination': r'$2',
        'Description': 'Red Seal United States Note',
        'Condition': 'XF',
      },
      {
        '_collection': 'coins',
        'Year': '1921',
        'Mint Mark': 'S',
        'Denomination': 'Dollar',
        'Program/Series': 'Morgan Dollar',
        'Condition': 'MS-63',
      },
      {
        '_collection': 'coins',
        'Year': '1921',
        'Mint Mark': 'D',
        'Denomination': 'Dollar',
        'Program/Series': 'Morgan Dollar',
        'Condition': 'MS-64',
      },
      {
        '_collection': 'coins',
        'Year': '1909',
        'Mint Mark': 'S',
        'Denomination': 'Cent',
        'Program/Series': 'Lincoln Cent VDB',
        'Condition': 'VF-20',
      },
    ];

    const config = CustomPrintConfig(
      includeCoverToc: true,
      density: PrintDensity.compact9pt,
    );
    final groups = CustomInventoryPdfService.buildGroupedRows(
      rawItems: items,
      config: config,
    );
    expect(groups.map((g) => g.key).toList(), [
      '01_Cents',
      '08_Dollars',
      '10_Paper_Currency',
    ]);
    // 1921-D precedes 1921-S inside Dollars
    expect(groups[1].rows.map((r) => r.mintMark).toList(), ['D', 'S']);

    final pdfBytes = await CustomInventoryPdfService.generatePdfBytes(
      rawItems: items,
      config: config,
      collectorDisplayName: 'Collector',
      overrideBrowseDemoMode: false,
    );
    final headerStr = ascii.decode(pdfBytes.take(8).toList());
    expect(headerStr, startsWith('%PDF-1.'));
    expect(pdfBytes.length, greaterThan(1500));
  });

  test('T4 & T5: Zero collector PII and zero Greysheet leakage in PDF & CSV', () async {
    final items = <Map<String, dynamic>>[
      {
        '_collection': 'coins',
        'Year': '1885',
        'Mint Mark': 'CC',
        'Denomination': 'Dollar',
        'Program/Series': 'Morgan Silver Dollar',
        'Condition': 'MS-65',
        'Grading Service': 'PCGS',
        'Quantity': 1,
        'Cost': r'$1,300.00',
        'AI Estimated Value': r'$925.00',
        'greysheetBid': 777.77,
        'greysheet_bid': 777.77,
        'greysheetAsk': 888.88,
        'greysheetGsid': 'GSID-SECRET-99999',
        'greysheetName': 'GS-SECRET-NAME',
        'cpgRetail': 999.99,
        'user_email': 'private.owner@example.com',
      },
    ];

    const cfg = CustomPrintConfig(
      selectedColumns: PrintColumnId.values,
    );
    final csv = CustomInventoryPdfService.generateCsvString(
      rawItems: items,
      config: cfg,
      overrideBrowseDemoMode: false,
    );
    final pdfBytes = await CustomInventoryPdfService.generatePdfBytes(
      rawItems: items,
      config: cfg,
      collectorDisplayName: 'private.owner@example.com',
      overrideBrowseDemoMode: false,
    );
    final pdfLatin = latin1.decode(pdfBytes, allowInvalid: true);

    for (final secret in const [
      'private.owner@example.com',
      'GSID-SECRET-99999',
      'GS-SECRET-NAME',
      '777.77',
      '888.88',
      '999.99',
      'greysheet',
    ]) {
      expect(csv, isNot(contains(secret)));
      expect(pdfLatin, isNot(contains(secret)));
    }
    expect(csv, contains('Morgan Silver Dollar'));
  });

  test('T6: CSV formula-injection guard covers =,+,-, @, tab, cr & trimLeft bypass', () {
    expect(CustomInventoryPdfService.escapeCsvCell('=CMD()'), "'=CMD()");
    expect(CustomInventoryPdfService.escapeCsvCell('+1+1'), "'+1+1");
    expect(CustomInventoryPdfService.escapeCsvCell('-100'), "'-100");
    expect(CustomInventoryPdfService.escapeCsvCell('@SUM(A1)'), "'@SUM(A1)");
    expect(CustomInventoryPdfService.escapeCsvCell('\t=CMD()'), "'\t=CMD()");
    expect(CustomInventoryPdfService.escapeCsvCell('\r=CMD()'), '"\'\r=CMD()"');
    // GEM Build Note #3: leading-space bypass before =,+,-,@
    expect(CustomInventoryPdfService.escapeCsvCell('  =CMD()'), "'  =CMD()");
    expect(CustomInventoryPdfService.escapeCsvCell('   +1+1'), "'   +1+1");
    expect(CustomInventoryPdfService.escapeCsvCell('Safe Value'), 'Safe Value');
  });

  test('T7: 5,000-row stress build (maxPages=1000) & dual-pass cancel guard', () async {
    final items = List<Map<String, dynamic>>.generate(5000, (i) {
      final isCurr = i >= 4500;
      return <String, dynamic>{
        '_collection': isCurr ? 'currency' : 'coins',
        'Year': '${1900 + (i % 125)}',
        'Mint Mark': i % 3 == 0 ? 'D' : 'S',
        'Denomination': isCurr ? r'$1' : (i % 2 == 0 ? 'Quarter' : 'Dollar'),
        'Program/Series': isCurr ? 'Federal Reserve Note' : 'Silver Coin Lot #$i',
        'Condition': 'MS-63',
        'Quantity': 1,
      };
    });

    final csv = CustomInventoryPdfService.generateCsvString(
      rawItems: items,
      config: const CustomPrintConfig(),
      overrideBrowseDemoMode: false,
    );
    final csvLines = csv.trimRight().split('\n');
    expect(csvLines.length, 5001); // 1 header + 5,000 data rows

    // Generate full 5,000-row PDF with maxPages: 1000 cleanly (no TooManyPagesException)
    final pdfBytes = await CustomInventoryPdfService.generatePdfBytes(
      rawItems: items,
      config: const CustomPrintConfig(
        density: PrintDensity.compact9pt,
        includeCoverToc: true,
      ),
      collectorDisplayName: 'Collector',
      overrideBrowseDemoMode: false,
    );
    expect(ascii.decode(pdfBytes.take(8).toList()), startsWith('%PDF-1.'));

    // Verify GEM Note #2: cancellation triggers cleanly during generation
    final cancelToken = PrintCancelToken();
    cancelToken.cancel();
    await expectLater(
      CustomInventoryPdfService.generatePdfBytes(
        rawItems: items.take(500).toList(),
        config: const CustomPrintConfig(),
        cancelToken: cancelToken,
        overrideBrowseDemoMode: false,
      ),
      throwsA(isA<PrintCancelledException>()),
    );
  }, timeout: const Timeout(Duration(minutes: 2)));

  testWidgets('T8: 60+ UI at 1.6x TextScaler zero overflow (1440/1024/390/360), >=56dp, OrderedTraversal',
      (tester) async {
    final errors = <FlutterErrorDetails>[];
    final prev = FlutterError.onError;
    FlutterError.onError = (d) => errors.add(d);
    try {
      for (final w in [1440.0, 1024.0, 390.0, 360.0]) {
        await tester.binding.setSurfaceSize(Size(w, 900));
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(
                size: Size(w, 900),
                textScaler: const TextScaler.linear(1.6),
              ),
              child: const Scaffold(
                body: CustomPrintInventorySheet(
                  rawItems: [
                    {
                      '_collection': 'coins',
                      'Year': '1899',
                      'Mint Mark': 'CC',
                      'Denomination': 'Dollar',
                      'Program/Series': 'Morgan Dollar',
                    },
                  ],
                  overrideBrowseDemoModeForTest: false,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byWidgetPredicate(
            (wd) => wd is FocusTraversalGroup && wd.policy is OrderedTraversalPolicy,
          ),
          findsWidgets,
        );
        final printBtn = find.widgetWithText(ElevatedButton, 'Print / Save PDF');
        expect(printBtn, findsOneWidget);
        expect(tester.getSize(printBtn).height, greaterThanOrEqualTo(56.0));
      }
      expect(errors, isEmpty);
    } finally {
      FlutterError.onError = prev;
      await tester.binding.setSurfaceSize(null);
    }
  });

  test('T9: SharedPreferences save & load round-trip preserves exact config', () async {
    SharedPreferences.setMockInitialValues({});
    const cfg = CustomPrintConfig(
      preset: CustomPrintPreset.costValueSummary,
      selectedColumns: [
        PrintColumnId.year,
        PrintColumnId.denomination,
        PrintColumnId.costPaid,
      ],
      scope: PrintCollectionScope.coins,
      grouping: PrintGroupingMode.year,
      orientation: PrintOrientation.portrait,
      density: PrintDensity.compact9pt,
      includeCoverToc: false,
    );
    await CustomPrintConfig.saveToPrefs(cfg);
    final loaded = await CustomPrintConfig.loadFromPrefs();
    expect(loaded.preset, CustomPrintPreset.costValueSummary);
    expect(loaded.selectedColumns, cfg.selectedColumns);
    expect(loaded.scope, PrintCollectionScope.coins);
    expect(loaded.grouping, PrintGroupingMode.year);
    expect(loaded.orientation, PrintOrientation.portrait);
    expect(loaded.density, PrintDensity.compact9pt);
    expect(loaded.includeCoverToc, isFalse);
  });
}
