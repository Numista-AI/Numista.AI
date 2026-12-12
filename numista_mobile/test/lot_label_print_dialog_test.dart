import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/services/lot_card_pdf_generator.dart';
import 'package:numista_ai/widgets/lot_label_print_dialog.dart';
import 'package:pdf/pdf.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    LotCardPdfGenerator.layoutPdfOverride = null;
    LotCardPdfGenerator.sharePdfOverride = null;
  });

  tearDown(() {
    LotCardPdfGenerator.layoutPdfOverride = null;
    LotCardPdfGenerator.sharePdfOverride = null;
  });

  Widget wrapDialog({LotLabelFormat? initialFormat, double textScale = 1.0}) {
    return MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
        child: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                key: const Key('open_dialog_btn'),
                onPressed: () => LotLabelPrintDialog.show(
                  context,
                  initialFormat: initialFormat,
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets(
      'Jadens C10 mandatory 1. Print 1 Test Label gate unlocks 2. Print All and persists SharedPreferences',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final printCalls = <({int bytesLen, PdfPageFormat format, String jobName})>[];
    LotCardPdfGenerator.layoutPdfOverride = (bytes, format, jobName) async {
      printCalls.add((
        bytesLen: bytes.length,
        format: format,
        jobName: jobName,
      ));
      return true;
    };

    await tester.pumpWidget(wrapDialog());
    await tester.tap(find.byKey(const Key('open_dialog_btn')));
    await tester.pumpAndSettle();

    // Default format is Jadens C10 1.25x2.25 thermal roll with AJ prefix
    final prefixField = tester.widget<TextField>(
      find.byKey(const Key('lot_label_prefix_field')),
    );
    expect(prefixField.controller?.text, 'AJ');

    // Before printing a test label, 2. Print All MUST be disabled
    final printAllBtnBefore = tester.widget<FilledButton>(
      find.byKey(const Key('lot_label_print_all_btn')),
    );
    expect(printAllBtnBefore.onPressed, isNull);

    // Click 1. Print 1 Test Label
    await tester.ensureVisible(find.byKey(const Key('lot_label_print_test_btn')));
    await tester.tap(find.byKey(const Key('lot_label_print_test_btn')));
    await tester.pumpAndSettle();

    expect(printCalls.length, 1);
    expect(printCalls.first.jobName, 'Test_Lot_Label_AJ1');
    expect(printCalls.first.format.width, 162.0);
    expect(printCalls.first.format.height, 90.0);

    // 2. Print All is now unlocked
    final printAllBtnAfter = tester.widget<FilledButton>(
      find.byKey(const Key('lot_label_print_all_btn')),
    );
    expect(printAllBtnAfter.onPressed, isNotNull);

    await tester.ensureVisible(find.byKey(const Key('lot_label_print_all_btn')));
    await tester.tap(find.byKey(const Key('lot_label_print_all_btn')));
    await tester.pumpAndSettle();

    expect(printCalls.length, 2);
    expect(printCalls.last.jobName, 'Lot_Labels_AJ1_to_AJ50');

    // Verify SharedPreferences stored test verification and last end number
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('sd_lot_tested_thermal125x225'), isTrue);
    expect(prefs.getInt('sd_lot_last_printed_end'), 50);
    expect(prefs.getString('sd_lot_last_prefix'), 'AJ');
    expect(prefs.getString('sd_lot_last_format'), 'thermal125x225');

    // Next Batch chip advances to 51..150
    await tester.ensureVisible(find.byKey(const Key('lot_label_preset_next_batch')));
    await tester.tap(find.byKey(const Key('lot_label_preset_next_batch')));
    await tester.pumpAndSettle();
    final startField = tester.widget<TextField>(
      find.byKey(const Key('lot_label_start_field')),
    );
    final endField = tester.widget<TextField>(
      find.byKey(const Key('lot_label_end_field')),
    );
    expect(startField.controller?.text, '51');
    expect(endField.controller?.text, '150');

    // Close and reopen dialog in the same tree with persisted prefs: already unlocked!
    await tester.ensureVisible(find.byKey(const Key('lot_label_close_btn')));
    await tester.tap(find.byKey(const Key('lot_label_close_btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('open_dialog_btn')));
    await tester.pumpAndSettle();
    final reopenedPrintAll = tester.widget<FilledButton>(
      find.byKey(const Key('lot_label_print_all_btn')),
    );
    expect(reopenedPrintAll.onPressed, isNotNull);
  });

  testWidgets(
      'Validates reserved prefixes (LOT/NO), >1000 batch cap, downloadPdf, and 390x844 @ 1.6x text scale',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    String? downloadedFilename;
    Uint8List? downloadedBytes;
    LotCardPdfGenerator.sharePdfOverride = (bytes, filename) async {
      downloadedBytes = bytes;
      downloadedFilename = filename;
    };

    await tester.pumpWidget(wrapDialog(textScale: 1.6));
    await tester.tap(find.byKey(const Key('open_dialog_btn')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // Reserved prefix LOT triggers explicit validation error and disables test/download
    await tester.enterText(
      find.byKey(const Key('lot_label_prefix_field')),
      'LOT',
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('lot_label_validation_error')), findsOneWidget);
    expect(find.textContaining('reserved'), findsWidgets);

    // Fix prefix back to AJ
    await tester.enterText(
      find.byKey(const Key('lot_label_prefix_field')),
      'AJ',
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('lot_label_validation_error')), findsNothing);

    // >1000 labels in single batch triggers cap validation error
    await tester.enterText(
      find.byKey(const Key('lot_label_start_field')),
      '1',
    );
    await tester.enterText(
      find.byKey(const Key('lot_label_end_field')),
      '1001',
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('lot_label_validation_error')), findsOneWidget);
    expect(find.textContaining('Maximum 1000'), findsOneWidget);

    // Tap 1-200 preset and switch to 4x6 + click verified checkbox + Download PDF
    await tester.ensureVisible(find.byKey(const Key('lot_label_preset_1-200')));
    await tester.tap(find.byKey(const Key('lot_label_preset_1-200')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('lot_label_validation_error')), findsNothing);

    await tester.ensureVisible(find.byKey(const Key('lot_label_format_thermal4x6')));
    await tester.tap(find.byKey(const Key('lot_label_format_thermal4x6')));
    await tester.pumpAndSettle();

    // Still locked on 4x6 until verified checkbox or 1 test label
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('lot_label_print_all_btn')))
          .onPressed,
      isNull,
    );

    await tester.ensureVisible(find.byKey(const Key('lot_label_verified_test_cb')));
    await tester.tap(find.byKey(const Key('lot_label_verified_test_cb')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('lot_label_print_all_btn')))
          .onPressed,
      isNotNull,
    );

    await tester.ensureVisible(find.byKey(const Key('lot_label_download_pdf_btn')));
    await tester.tap(find.byKey(const Key('lot_label_download_pdf_btn')));
    await tester.pumpAndSettle();
    expect(downloadedFilename, 'lot_labels_thermal4x6_AJ1_AJ200.pdf');
    expect(downloadedBytes, isNotNull);
    expect(downloadedBytes!.isNotEmpty, isTrue);

    // Switch to 8.5x11 Letter: primary print button is immediately enabled
    await tester.ensureVisible(find.byKey(const Key('lot_label_format_letter85x11')));
    await tester.tap(find.byKey(const Key('lot_label_format_letter85x11')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('lot_label_print_all_btn')))
          .onPressed,
      isNotNull,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Range preset ChoiceChips expose selected semantics to screen readers and allow 5-digit range up to 99999',
      (tester) async {
    final semHandle = tester.ensureSemantics();

    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(wrapDialog());
    await tester.tap(find.byKey(const Key('open_dialog_btn')));
    await tester.pumpAndSettle();

    // Initially 1-50 is selected and exposes selected semantics
    final chip150 = tester.widget<ChoiceChip>(find.byKey(const Key('lot_label_preset_1-50')));
    final chip1200 = tester.widget<ChoiceChip>(find.byKey(const Key('lot_label_preset_1-200')));
    expect(chip150.selected, isTrue);
    expect(chip1200.selected, isFalse);
    expect(
      tester.getSemantics(find.byKey(const Key('lot_label_preset_1-50'))),
      matchesSemantics(
        isSelected: true,
        hasSelectedState: true,
        isButton: true,
        isFocusable: true,
        isEnabled: true,
        hasEnabledState: true,
        hasTapAction: true,
        hasFocusAction: true,
        label: '1-50',
      ),
    );

    // Tap 1-200 -> selection moves to 1-200
    await tester.ensureVisible(find.byKey(const Key('lot_label_preset_1-200')));
    await tester.tap(find.byKey(const Key('lot_label_preset_1-200')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<ChoiceChip>(find.byKey(const Key('lot_label_preset_1-50'))).selected,
      isFalse,
    );
    expect(
      tester.widget<ChoiceChip>(find.byKey(const Key('lot_label_preset_1-200'))).selected,
      isTrue,
    );
    expect(
      tester.getSemantics(find.byKey(const Key('lot_label_preset_1-200'))),
      matchesSemantics(
        isSelected: true,
        hasSelectedState: true,
        isButton: true,
        isFocusable: true,
        isEnabled: true,
        hasEnabledState: true,
        hasTapAction: true,
        hasFocusAction: true,
        label: '1-200',
      ),
    );

    // Enter 5-digit range 99900-99999 -> valid (0 validation errors), presets unselected
    await tester.enterText(find.byKey(const Key('lot_label_start_field')), '99900');
    await tester.enterText(find.byKey(const Key('lot_label_end_field')), '99999');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('lot_label_validation_error')), findsNothing);
    expect(
      tester.widget<ChoiceChip>(find.byKey(const Key('lot_label_preset_1-200'))).selected,
      isFalse,
    );
    semHandle.dispose();
  });
}
