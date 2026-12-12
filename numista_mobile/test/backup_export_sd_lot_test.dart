import 'dart:convert';
import 'dart:io' show zlib;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/config/ai_config.dart';
import 'package:numista_ai/models/coin_model.dart';
import 'package:numista_ai/services/backup_export_service.dart';
import 'package:numista_ai/services/lot_card_pdf_generator.dart';
import 'package:numista_ai/services/sd_lot_batch_service.dart';

void main() {
  tearDown(() {
    AiConfig.sdLotBatchEnabledOverride = null;
  });

  test('BackupExportService preserves 17 prior columns and appends Lot Number, Lot Item ID, Source Filenames with formula sanitization', () {
    final csv = BackupExportService.generateCsvStringFromPayload({
      'coins': [
        {
          'Year': '1921',
          'mint': 'San Francisco',
          'mint_mark': 'S',
          'Denomination': 'Dollar',
          'Program/Series': 'Morgan Dollar',
          'Condition': 'Circulated',
          'Quantity': '1',
          'lot_number': '=4',
          'lot_item_id': '+4a',
          'source_filenames': ['IMG_0007.JPG', 'IMG_0008.JPG'],
        },
      ],
    });

    final lines = csv.trim().split('\n');
    expect(lines.length, 2);
    final headers = lines[0].split(',');
    expect(headers.length, 20);
    expect(headers[0], 'Year');
    expect(headers[16], 'Added');
    expect(headers[17], 'Lot Number');
    expect(headers[18], 'Lot Item ID');
    expect(headers[19], 'Source Filenames');

    // Index-0 formula neutralization from BackupExportService.cleanCsvCell
    expect(lines[1], contains('"\'=4"'));
    expect(lines[1], contains('"\'+4a"'));
    expect(lines[1], contains('"IMG_0007.JPG | IMG_0008.JPG"'));
  });

  test('CoinModel round-trips SD Lot fields and omits them from toFirestore when empty', () {
    final linked = CoinModel.fromMap({
      'Year': '1881',
      'Denomination': 'Dollar',
      'lot_number': '4',
      'lot_sub_item': 'c',
      'lot_item_id': '4c',
      'sd_batch_id': 'sdb_20261211_12345678',
      'lot_storage_tag': 'Physical Lot #4',
      'source_filenames': ['IMG_0007.JPG', 'IMG_0008.JPG'],
      'needs_physical_verification': ['verify_mint_mark'],
    }, 'coin_1');

    expect(linked.lotNumber, '4');
    expect(linked.lotSubItem, 'c');
    expect(linked.lotItemId, '4c');
    expect(linked.sdBatchId, 'sdb_20261211_12345678');
    expect(linked.lotStorageTag, 'Physical Lot #4');
    expect(linked.sourceFilenames, ['IMG_0007.JPG', 'IMG_0008.JPG']);
    expect(linked.needsPhysicalVerification, ['verify_mint_mark']);

    final fsMap = linked.toFirestore();
    expect(fsMap['lot_number'], '4');
    expect(fsMap['lot_item_id'], '4c');
    expect(fsMap['source_filenames'], ['IMG_0007.JPG', 'IMG_0008.JPG']);

    final plain = CoinModel.fromMap({'Year': '1964', 'Denomination': 'Quarter'}, 'coin_2');
    final plainMap = plain.toFirestore();
    expect(plainMap.containsKey('lot_number'), isFalse);
    expect(plainMap.containsKey('source_filenames'), isFalse);
  });

  test('AiConfig.sdLotBatchEnabled safely defaults false without Firebase and respects override', () {
    expect(AiConfig.sdLotBatchEnabled, isFalse);
    AiConfig.sdLotBatchEnabledOverride = true;
    expect(AiConfig.sdLotBatchEnabled, isTrue);
  });

  test('LotCardPdfGenerator builds brand-neutral offline PDF with cheat sheet and LOT cards', () async {
    final bytes = await LotCardPdfGenerator.buildPdfBytes(
      startNumber: 1,
      endNumber: 6,
      includeCheatSheet: true,
    );
    expect(bytes.length, greaterThan(500));
    expect(utf8.decode(bytes.sublist(0, 5), allowMalformed: true), '%PDF-');
    // Verify brand neutrality (zero "Numista" text inside raw PDF content)
    final ascii = latin1.decode(bytes, allowInvalid: true).toLowerCase();
    expect(ascii.contains('numista'), isFalse);
  });

  String extractPdfStreamsOnly(Uint8List bytes) {
    final buf = StringBuffer();
    final streamToken = ascii.encode('stream');
    final endToken = ascii.encode('endstream');
    final tjRegex = RegExp(r'\[\(([^)]*)\)\]TJ');
    var idx = 0;
    while (idx < bytes.length - streamToken.length) {
      var found = -1;
      for (var i = idx; i <= bytes.length - streamToken.length; i++) {
        var match = true;
        for (var j = 0; j < streamToken.length; j++) {
          if (bytes[i + j] != streamToken[j]) {
            match = false;
            break;
          }
        }
        if (match) {
          found = i + streamToken.length;
          break;
        }
      }
      if (found == -1) break;
      if (found < bytes.length && bytes[found] == 13) found++;
      if (found < bytes.length && bytes[found] == 10) found++;
      var end = -1;
      for (var i = found; i <= bytes.length - endToken.length; i++) {
        var match = true;
        for (var j = 0; j < endToken.length; j++) {
          if (bytes[i + j] != endToken[j]) {
            match = false;
            break;
          }
        }
        if (match) {
          end = i;
          break;
        }
      }
      if (end == -1) break;
      try {
        final rawSlice = bytes.sublist(found, end);
        final decoded = latin1.decode(zlib.decode(rawSlice), allowInvalid: true);
        final words = <String>[
          for (final m in tjRegex.allMatches(decoded)) m.group(1) ?? '',
        ];
        if (words.isNotEmpty) {
          buf.write('\n');
          buf.write(words.join(' '));
        } else {
          buf.write('\n');
          buf.write(decoded);
        }
      } catch (_) {
        // Non-zlib stream
      }
      idx = end + endToken.length;
    }
    return buf.toString();
  }

  String extractAllPdfText(Uint8List bytes) =>
      '${latin1.decode(bytes, allowInvalid: true)}\n${extractPdfStreamsOnly(bytes)}';

  test('Thermal 1.25x2.25 roll PDFs use exact 162x90 / 90x162 MediaBox, AJsCollections.Ai, and zero Numista',
      () async {
    final landscapeBytes = await LotCardPdfGenerator.buildThermalRoll125x225Pdf(
      LotLabelOptions(
        format: LotLabelFormat.thermal125x225,
        prefix: 'AJ',
        startNumber: 6,
        endNumber: 9,
        mmYy: '12/26',
      ),
    );
    final landscapeAll = extractAllPdfText(landscapeBytes);
    expect(landscapeAll, contains('/MediaBox[0 0 162 90]'));
    expect(landscapeAll, contains('/Count 4'));
    expect(landscapeAll, contains('AJsCollections.Ai'));
    expect(landscapeAll, contains('AJ6'));
    expect(landscapeAll, contains('12/26'));
    expect(landscapeAll.toLowerCase(), isNot(contains('numista')));

    final portraitBytes = await LotCardPdfGenerator.buildThermalRoll125x225Pdf(
      LotLabelOptions(
        format: LotLabelFormat.thermal125x225,
        prefix: 'EST',
        startNumber: 42,
        endNumber: 42,
        rotate90ForNarrowRoll: true,
        mmYy: '12/26',
      ),
    );
    final portraitAll = extractAllPdfText(portraitBytes);
    expect(portraitAll, contains('/MediaBox[0 0 90 162]'));
    expect(portraitAll, contains('/Count 1'));
    expect(portraitAll, contains('AJsCollections.Ai'));
    expect(portraitAll.toLowerCase(), isNot(contains('numista')));
  });

  test('Thermal AJ1-AJ1000 full range builds 1000 roll pages and 250 4x6 pages with exact MediaBox',
      () async {
    final roll1000 = await LotCardPdfGenerator.buildThermalRoll125x225Pdf(
      const LotLabelOptions(
        format: LotLabelFormat.thermal125x225,
        prefix: 'AJ',
        startNumber: 1,
        endNumber: 1000,
        mmYy: '12/26',
      ),
    );
    final rollRaw = latin1.decode(roll1000, allowInvalid: true);
    expect(rollRaw, contains('/Count 1000'));
    expect(rollRaw, contains('/MediaBox[0 0 162 90]'));
    expect(rollRaw.toLowerCase(), isNot(contains('numista')));

    final sheet4x6 = await LotCardPdfGenerator.buildThermalSheet4x6Pdf(
      const LotLabelOptions(
        format: LotLabelFormat.thermal4x6,
        prefix: 'AJ',
        startNumber: 1,
        endNumber: 1000,
        mmYy: '12/26',
      ),
    );
    final sheetRaw = latin1.decode(sheet4x6, allowInvalid: true);
    expect(sheetRaw, contains('/Count 250'));
    expect(sheetRaw, contains('/MediaBox[0 0 288 432]'));
    expect(sheetRaw.toLowerCase(), isNot(contains('numista')));

    // Spot check 4x6 decoded text streams on a small batch
    final smallSheet = await LotCardPdfGenerator.buildThermalSheet4x6Pdf(
      const LotLabelOptions(
        format: LotLabelFormat.thermal4x6,
        prefix: 'AJ',
        startNumber: 1,
        endNumber: 4,
        mmYy: '12/26',
      ),
    );
    final smallSheetText = extractAllPdfText(smallSheet);
    expect(smallSheetText, contains('AJsCollections.Ai'));
    expect(smallSheetText, contains('LOT AJ1'));
    expect(smallSheetText, contains('AJLOT:AJ1'));
    expect(smallSheetText, contains('KEEP IN BAG'));
    expect(smallSheetText.toLowerCase(), isNot(contains('numista')));
  });

  test('Step 4 4x6 Box Summary Label enforces AJBATCH:<id> privacy (no URLs, no PII, no dollars) and 16-row overflow',
      () async {
    final lots = [
      const SdLotGroup(
        lotDocId: 'lot_aj1',
        sortOrder: 0,
        firstSeqIndex: 0,
        lotNumber: 'AJ1',
        photoSeqs: [0, 1],
        sourceFilenames: ['IMG_0001.JPG', 'IMG_0002.JPG'],
        anchorSeq: 0,
        needsBoundaryReview: false,
        sequenceWarnings: [],
      ),
      const SdLotGroup(
        lotDocId: 'lot_aj2',
        sortOrder: 1,
        firstSeqIndex: 2,
        lotNumber: 'AJ2',
        photoSeqs: [2],
        sourceFilenames: ['IMG_0003.JPG'],
        anchorSeq: 2,
        needsBoundaryReview: false,
        sequenceWarnings: [],
      ),
    ];
    final items = List<SdBatchItem>.generate(
      18,
      (idx) => SdBatchItem(
        id: 'itm_$idx',
        sdBatchId: 'sdb_priv_01',
        lotDocId: idx == 0 ? 'lot_aj1' : 'lot_aj2',
        lotNumber: idx == 0 ? 'AJ1' : 'AJ2',
        lotSubItem: 'a',
        lotItemId: idx == 0 ? 'AJ1a' : 'AJ2_$idx',
        sourceFilenames: const ['IMG_0001.JPG'],
        category: idx.isEven ? 'coin' : 'currency',
        itemType: idx.isEven ? 'coin' : 'paper_currency',
        title: '1921-S Morgan Silver Dollar #$idx',
      ),
    );

    final summaryBytes = await LotCardPdfGenerator.buildBatchSummary4x6Pdf(
      batchId: 'sdb_priv_01',
      sessionLabel: 'owner@example.com Safe Box',
      locationLabel: 'Estate Vault Shelf B',
      lots: lots,
      items: items,
      printedAt: DateTime(2026, 12, 12),
    );
    final summaryRaw = latin1.decode(summaryBytes, allowInvalid: true);
    final summaryStreams = extractPdfStreamsOnly(summaryBytes);
    expect(summaryRaw, contains('/MediaBox[0 0 288 432]'));
    expect(summaryRaw.toLowerCase(), isNot(contains('numista')));
    expect(summaryRaw, isNot(contains('owner@example.com')));
    expect(summaryStreams, contains('AJsCollections.Ai | SD Card Lot Summary'));
    expect(summaryStreams, contains('LOTS AJ1-AJ2'));
    expect(summaryStreams, contains('LOC: Estate Vault Shelf B'));
    expect(summaryStreams, contains('+ 3 more items -- see CSV/JSON backup'));
    expect(summaryStreams, contains('AJBATCH:sdb_priv_01'));
    // Strict zero-leak privacy invariants inside rendered PDF content streams
    expect(summaryStreams.toLowerCase(), isNot(contains('numista')));
    expect(summaryStreams.toLowerCase(), isNot(contains('https://')));
    expect(summaryStreams.toLowerCase(), isNot(contains('http://')));
    expect(summaryStreams, isNot(contains('owner@example.com')));
    expect(summaryStreams, isNot(contains(r'$')));
  });

  test('Thermal 4x6 sheet and 1.25x2.25 roll keep full 4-digit and max-prefix titles (AJ1000, WWWW9999) without truncation',
      () async {
    final aj1000Sheet = await LotCardPdfGenerator.buildThermalSheet4x6Pdf(
      const LotLabelOptions(
        format: LotLabelFormat.thermal4x6,
        prefix: 'AJ',
        startNumber: 997,
        endNumber: 1000,
        mmYy: '12/26',
      ),
    );
    final aj1000Text = extractAllPdfText(aj1000Sheet);
    expect(aj1000Text, contains('/Count 1'));
    expect(aj1000Text, contains('/MediaBox[0 0 288 432]'));
    expect(aj1000Text, contains('LOT AJ997'));
    expect(aj1000Text, contains('LOT AJ998'));
    expect(aj1000Text, contains('LOT AJ999'));
    expect(aj1000Text, contains('LOT AJ1000'));
    expect(aj1000Text, contains('AJLOT:AJ1000'));
    expect(aj1000Text.toLowerCase(), isNot(contains('numista')));

    final worstSheet = await LotCardPdfGenerator.buildThermalSheet4x6Pdf(
      const LotLabelOptions(
        format: LotLabelFormat.thermal4x6,
        prefix: 'WWWW',
        startNumber: 9997,
        endNumber: 9999,
        mmYy: '12/26',
      ),
    );
    final worstSheetText = extractAllPdfText(worstSheet);
    expect(worstSheetText, contains('LOT WWWW9997'));
    expect(worstSheetText, contains('LOT WWWW9998'));
    expect(worstSheetText, contains('LOT WWWW9999'));

    final rollLandscape = await LotCardPdfGenerator.buildThermalRoll125x225Pdf(
      const LotLabelOptions(
        format: LotLabelFormat.thermal125x225,
        prefix: 'WWWW',
        startNumber: 9999,
        endNumber: 9999,
        rotate90ForNarrowRoll: false,
        mmYy: '12/26',
      ),
    );
    expect(extractAllPdfText(rollLandscape), contains('WWWW9999'));

    final rollPortrait = await LotCardPdfGenerator.buildThermalRoll125x225Pdf(
      const LotLabelOptions(
        format: LotLabelFormat.thermal125x225,
        prefix: 'WWWW',
        startNumber: 9999,
        endNumber: 9999,
        rotate90ForNarrowRoll: true,
        mmYy: '12/26',
      ),
    );
    expect(extractAllPdfText(rollPortrait), contains('WWWW9999'));
  });

  test('All 3 paper sizes (4x6, 1.25x2.25 thermal, 8.5x11 Letter) render 4- and 5-digit codes (999, 1000, 9999, 10000, 99999) on a single line',
      () async {
    // 4x6 Sheet 5-digit AJ9999-AJ10000 & AJ99999
    final sheet5 = await LotCardPdfGenerator.buildThermalSheet4x6Pdf(
      const LotLabelOptions(
        format: LotLabelFormat.thermal4x6,
        prefix: 'AJ',
        startNumber: 9999,
        endNumber: 10000,
        mmYy: '12/26',
      ),
    );
    final sheet5Text = extractAllPdfText(sheet5);
    expect(sheet5Text, contains('LOT AJ9999'));
    expect(sheet5Text, contains('LOT AJ10000'));
    expect(sheet5Text, contains('AJLOT:AJ10000'));
    expect(sheet5Text.toLowerCase(), isNot(contains('numista')));

    final sheetMax = await LotCardPdfGenerator.buildThermalSheet4x6Pdf(
      const LotLabelOptions(
        format: LotLabelFormat.thermal4x6,
        prefix: 'AJ',
        startNumber: 99999,
        endNumber: 99999,
        mmYy: '12/26',
      ),
    );
    expect(extractAllPdfText(sheetMax), contains('LOT AJ99999'));

    // 1.25x2.25 Thermal landscape & portrait for AJ999, AJ1000, AJ9999, AJ10000, AJ99999
    for (final numVal in const [999, 1000, 9999, 10000, 99999]) {
      final land = await LotCardPdfGenerator.buildThermalRoll125x225Pdf(
        LotLabelOptions(
          format: LotLabelFormat.thermal125x225,
          prefix: 'AJ',
          startNumber: numVal,
          endNumber: numVal,
          rotate90ForNarrowRoll: false,
          mmYy: '12/26',
        ),
      );
      expect(extractAllPdfText(land), contains('AJ$numVal'));

      final port = await LotCardPdfGenerator.buildThermalRoll125x225Pdf(
        LotLabelOptions(
          format: LotLabelFormat.thermal125x225,
          prefix: 'AJ',
          startNumber: numVal,
          endNumber: numVal,
          rotate90ForNarrowRoll: true,
          mmYy: '12/26',
        ),
      );
      expect(extractAllPdfText(port), contains('AJ$numVal'));
    }

    // 8.5x11 Letter (both plain numeric and prefixed) single-line completeness
    for (final numVal in const [999, 1000, 9999, 10000, 99999]) {
      final letterPlain = await LotCardPdfGenerator.buildPdfBytes(
        startNumber: numVal,
        endNumber: numVal,
        includeCheatSheet: false,
      );
      final plainText = extractAllPdfText(letterPlain);
      expect(plainText, contains('LOT $numVal'));
      expect(plainText.toLowerCase(), isNot(contains('numista')));

      final letterPref = await LotCardPdfGenerator.buildPdfBytes(
        startNumber: numVal,
        endNumber: numVal,
        includeCheatSheet: false,
        prefix: 'AJ',
      );
      expect(extractAllPdfText(letterPref), contains('LOT AJ$numVal'));
    }
  });

  test('Box Summary Label header lists real lots when non-contiguous or mixed prefixes (4, AJ1, AJ5)',
      () async {
    expect(
      LotCardPdfGenerator.formatBoxLotHeader(['4', 'AJ1', 'AJ5']),
      'LOTS 4, AJ1, AJ5',
    );
    expect(
      LotCardPdfGenerator.formatBoxLotHeader(['AJ1', 'AJ5', '4']),
      'LOTS AJ1, AJ5, 4',
    );
    expect(
      LotCardPdfGenerator.formatBoxLotHeader(['AJ1', 'AJ3']),
      'LOTS AJ1, AJ3',
    );
    expect(
      LotCardPdfGenerator.formatBoxLotHeader(['AJ1', 'AJ2', 'AJ3', 'AJ4']),
      'LOTS AJ1-AJ4',
    );
    expect(
      LotCardPdfGenerator.formatBoxLotHeader(['AJ7']),
      'LOT AJ7',
    );
    expect(
      LotCardPdfGenerator.formatBoxLotHeader([]),
      'LOTS Unassigned',
    );

    final mixedLots = [
      const SdLotGroup(
        lotDocId: 'l1',
        sortOrder: 0,
        firstSeqIndex: 0,
        lotNumber: '4',
        photoSeqs: [0],
        sourceFilenames: ['IMG_1.JPG'],
        anchorSeq: 0,
        needsBoundaryReview: false,
        sequenceWarnings: [],
      ),
      const SdLotGroup(
        lotDocId: 'l2',
        sortOrder: 1,
        firstSeqIndex: 1,
        lotNumber: 'AJ1',
        photoSeqs: [1],
        sourceFilenames: ['IMG_2.JPG'],
        anchorSeq: 1,
        needsBoundaryReview: false,
        sequenceWarnings: [],
      ),
      const SdLotGroup(
        lotDocId: 'l3',
        sortOrder: 2,
        firstSeqIndex: 2,
        lotNumber: 'AJ5',
        photoSeqs: [2],
        sourceFilenames: ['IMG_3.JPG'],
        anchorSeq: 2,
        needsBoundaryReview: false,
        sequenceWarnings: [],
      ),
    ];
    final boxPdf = await LotCardPdfGenerator.buildBatchSummary4x6Pdf(
      batchId: 'sdb_box_real_lots',
      sessionLabel: 'Mixed Lot Header Test',
      lots: mixedLots,
      items: const [],
      printedAt: DateTime(2026, 12, 12),
    );
    final boxStreams = extractPdfStreamsOnly(boxPdf);
    expect(boxStreams, contains('LOTS 4, AJ1, AJ5'));
    expect(boxStreams, isNot(contains('LOTS AJ1-4')));
    expect(boxStreams, isNot(contains('LOTS 4-AJ5')));
  });
}
