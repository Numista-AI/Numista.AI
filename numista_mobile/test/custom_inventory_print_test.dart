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

  test('T10 (P4): PDF title, heading and footers use neutral Physical Inventory Checklist (zero displayName)',
      () async {
    final items = List<Map<String, dynamic>>.generate(3, (i) {
      return <String, dynamic>{
        '_collection': 'coins',
        'Year': '${1880 + i}',
        'Mint Mark': 'O',
        'Denomination': 'Dollar',
        'Program/Series': 'Morgan Dollar',
        'Condition': 'MS-63',
        'Quantity': 1,
      };
    });

    final bytes = await CustomInventoryPdfService.generatePdfBytes(
      rawItems: items,
      config: const CustomPrintConfig(),
      collectorDisplayName: 'Grok Bot (Testing)',
      overrideBrowseDemoMode: false,
      compressPdf: false,
    );
    final rawPdf = latin1.decode(bytes, allowInvalid: true);
    expect(rawPdf.contains('Grok'), isFalse);
    expect(rawPdf.contains('Testing'), isFalse);
    expect(rawPdf.contains('@'), isFalse);
    final tokens = RegExp(r'\(([^()\\]*)\)')
        .allMatches(rawPdf)
        .map((m) => m.group(1)!)
        .join(' ');
    expect(tokens, contains('Physical'));
    expect(tokens, contains('Inventory'));
    expect(tokens, contains('Checklist'));
  });

  test('T11 (P5): 60+ Large Print produces >=11pt body font (11.5pt) vs Compact (9pt) in Landscape',
      () async {
    final items = List<Map<String, dynamic>>.generate(100, (i) {
      return <String, dynamic>{
        '_collection': 'coins',
        'Year': '${1900 + i}',
        'Mint Mark': 'P',
        'Denomination': 'Quarter Dollar',
        'Program/Series': 'Washington Quarter Type Item #$i',
        'Condition': 'Uncirculated',
        'Quantity': 1,
      };
    });

    final largeBytes = await CustomInventoryPdfService.generatePdfBytes(
      rawItems: items,
      config: const CustomPrintConfig(
        orientation: PrintOrientation.landscape,
        density: PrintDensity.largePrint60Plus11pt,
        includeCoverToc: true,
      ),
      overrideBrowseDemoMode: false,
      compressPdf: false,
    );
    final compactBytes = await CustomInventoryPdfService.generatePdfBytes(
      rawItems: items,
      config: const CustomPrintConfig(
        orientation: PrintOrientation.landscape,
        density: PrintDensity.compact9pt,
        includeCoverToc: true,
      ),
      overrideBrowseDemoMode: false,
      compressPdf: false,
    );

    final largeRaw = latin1.decode(largeBytes, allowInvalid: true);
    final compactRaw = latin1.decode(compactBytes, allowInvalid: true);

    expect(CustomInventoryPdfService.largePrintBodyFontPt, greaterThanOrEqualTo(11.0));
    expect(RegExp(r'/MediaBox\s*\[\s*0\s+0\s+792\s+612\s*\]').hasMatch(largeRaw), isTrue);
    expect(RegExp(r'/MediaBox\s*\[\s*0\s+0\s+792\s+612\s*\]').hasMatch(compactRaw), isTrue);
    expect(largeRaw, contains('11.5 Tf'));
    expect(largeRaw, contains('13.5 Tf'));
    expect(largeRaw, isNot(contains('9 Tf')));
    expect(compactRaw, contains('9 Tf'));
    expect(compactRaw, isNot(contains('13.5 Tf')));

    // Larger font produces more pages (/Count N) than compact
    final largePageCount = int.parse(
      RegExp(r'/Type\s*/Pages\b[^]*?/Count\s+(\d+)').firstMatch(largeRaw)!.group(1)!,
    );
    final compactPageCount = int.parse(
      RegExp(r'/Type\s*/Pages\b[^]*?/Count\s+(\d+)').firstMatch(compactRaw)!.group(1)!,
    );
    expect(largePageCount, greaterThan(compactPageCount));
  });

  testWidgets('T12 (P5 UI): Page Orientation and Text Size work together without conflict',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    try {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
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
      );
      await tester.pumpAndSettle();

      expect(find.text('Page Orientation'), findsOneWidget);
      expect(find.text('Text Size'), findsOneWidget);
      expect(find.text('Include Sold Items'), findsOneWidget);

      final compactBtn = find.widgetWithText(ElevatedButton, 'Compact (9pt)');
      final largeBtn =
          find.widgetWithText(ElevatedButton, '60+ Large Print (11pt)');
      final landBtn = find.widgetWithText(ElevatedButton, 'Landscape');

      await tester.ensureVisible(compactBtn);
      await tester.tap(compactBtn);
      await tester.pumpAndSettle();
      await tester.ensureVisible(largeBtn);
      await tester.tap(largeBtn);
      await tester.pumpAndSettle();
      await tester.ensureVisible(landBtn);
      await tester.tap(landBtn);
      await tester.pumpAndSettle();

      // Verify BOTH Landscape and 60+ Large Print (11pt) are active together
      final landBg = tester
          .widget<ElevatedButton>(landBtn)
          .style
          ?.backgroundColor
          ?.resolve({});
      final largeBg = tester
          .widget<ElevatedButton>(largeBtn)
          .style
          ?.backgroundColor
          ?.resolve({});
      expect(landBg, const Color(0xFF1B365D));
      expect(largeBg, const Color(0xFF1B365D));
    } finally {
      await tester.binding.setSurfaceSize(null);
    }
  });

  test('T29a (Fix C): estimatePageCountForGroups matches real PDF pages within +-1', () async {
    const denoms = [
      'One Cent',
      'Nickel',
      'Dime',
      'Quarter Dollar',
      'Half Dollar',
      'Morgan Dollar',
      'Peace Dollar',
      'Eisenhower Dollar',
      'Silver Eagle',
      'Trade Dollar',
      'Half Dime',
      'Twenty Cent',
      'Three Cent',
      'Gold Dollar',
    ];
    final items331 = List<Map<String, dynamic>>.generate(331, (i) {
      final denom = denoms[i % denoms.length];
      return <String, dynamic>{
        '_collection': 'coins',
        'Year': '${1880 + (i % 65)}',
        'Mint Mark': i.isEven ? 'S' : 'O',
        'Denomination': denom,
        'Program/Series': '$denom Collectible Proof & Type Issue Number ${i + 1}',
        'Condition': 'MS-63',
        'Quantity': 1,
      };
    });

    for (final cfg in const [
      CustomPrintConfig(
        orientation: PrintOrientation.landscape,
        density: PrintDensity.largePrint60Plus11pt,
        includeCoverToc: true,
      ),
      CustomPrintConfig(
        orientation: PrintOrientation.landscape,
        density: PrintDensity.compact9pt,
        includeCoverToc: true,
      ),
      CustomPrintConfig(
        orientation: PrintOrientation.portrait,
        density: PrintDensity.largePrint60Plus11pt,
        includeCoverToc: true,
      ),
      CustomPrintConfig(
        orientation: PrintOrientation.portrait,
        density: PrintDensity.compact9pt,
        includeCoverToc: true,
      ),
    ]) {
      final groups = CustomInventoryPdfService.buildGroupedRows(
        rawItems: items331,
        config: cfg,
      );
      final est =
          CustomInventoryPdfService.estimatePageCountForGroups(groups, cfg);
      final pdfBytes = await CustomInventoryPdfService.generatePdfBytes(
        rawItems: items331,
        config: cfg,
        overrideBrowseDemoMode: false,
        compressPdf: false,
      );
      final rawPdf = latin1.decode(pdfBytes, allowInvalid: true);
      final actual = int.parse(
        RegExp(r'/Type\s*/Pages\b[^]*?/Count\s+(\d+)')
            .firstMatch(rawPdf)!
            .group(1)!,
      );
      expect(
        (est - actual).abs(),
        lessThanOrEqualTo(1),
        reason:
            'Estimate $est differed from actual $actual by >1 for ${cfg.orientation}/${cfg.density}',
      );
    }
  });

  testWidgets('T29b (Fix C): Phone 390x844 and 360x800 zero clipping around Section 3', (tester) async {
    SharedPreferences.setMockInitialValues({});
    for (final sz in const [Size(390, 844), Size(360, 800)]) {
      for (final scale in const [1.0, 1.6]) {
        await tester.binding.setSurfaceSize(sz);
        try {
          await tester.pumpWidget(
            MaterialApp(
              home: MediaQuery(
                data: MediaQueryData(
                  size: sz,
                  textScaler: TextScaler.linear(scale),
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

          final sec3 = find.text('3. Data Categories (Columns)');
          await tester.ensureVisible(sec3);
          await tester.pumpAndSettle();
          expect(sec3, findsOneWidget);

          final checkBoxRow = find.text('[ ] Check-Off Box (Write-In)');
          await tester.ensureVisible(checkBoxRow);
          await tester.pumpAndSettle();
          expect(checkBoxRow, findsOneWidget);

          final scrollRect = tester.getRect(find.byType(SingleChildScrollView));
          final secRect = tester.getRect(sec3);
          final cbRect = tester.getRect(checkBoxRow);
          expect(secRect.right, lessThanOrEqualTo(scrollRect.right - 16.0));
          expect(cbRect.right, lessThanOrEqualTo(scrollRect.right - 16.0));

          final selectedHeader = find.textContaining('Selected: 1 items (~');
          await tester.ensureVisible(selectedHeader);
          await tester.pumpAndSettle();
          expect(
            tester.getRect(selectedHeader).right,
            lessThanOrEqualTo(scrollRect.right - 16.0),
          );

          final costBtn = find.widgetWithText(ElevatedButton, 'Cost & Value');
          await tester.ensureVisible(costBtn);
          await tester.pumpAndSettle();
          expect(
            tester.getRect(costBtn).right,
            lessThanOrEqualTo(scrollRect.right - 16.0),
          );

          final coinsOnlyBtn = find.widgetWithText(ElevatedButton, 'Coins Only');
          await tester.ensureVisible(coinsOnlyBtn);
          await tester.pumpAndSettle();
          expect(
            tester.getRect(coinsOnlyBtn).right,
            lessThanOrEqualTo(scrollRect.right - 16.0),
          );

          expect(tester.takeException(), isNull);
        } finally {
          await tester.binding.setSurfaceSize(null);
        }
      }
    }
  });
}
