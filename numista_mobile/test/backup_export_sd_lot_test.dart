import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/config/ai_config.dart';
import 'package:numista_ai/models/coin_model.dart';
import 'package:numista_ai/services/backup_export_service.dart';
import 'package:numista_ai/services/lot_card_pdf_generator.dart';

void main() {
  tearDown(() {
    AiConfig.sdLotBatchEnabledOverride = null;
  });

  test('BackupExportService preserves 17 prior columns, appends Lot Number, Lot Item ID, Source Filenames, and Mint Mark Display with formula sanitization', () {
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
    expect(headers.length, 21);
    expect(headers[0], 'Year');
    expect(headers[16], 'Added');
    expect(headers[17], 'Lot Number');
    expect(headers[18], 'Lot Item ID');
    expect(headers[19], 'Source Filenames');
    expect(headers[20], 'Mint Mark Display');

    // Index-0 formula neutralization from BackupExportService.cleanCsvCell
    expect(lines[1], contains('"\'=4"'));
    expect(lines[1], contains('"\'+4a"'));
    expect(lines[1], contains('"IMG_0007.JPG | IMG_0008.JPG"'));
    expect(lines[1].trim(), endsWith(',"S"'));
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
}
