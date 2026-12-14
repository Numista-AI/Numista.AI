import 'dart:convert';
import 'dart:io' show zlib;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/models/hand_receipt_model.dart';
import 'package:numista_ai/models/inventory_container_model.dart';
import 'package:numista_ai/services/box_hand_receipt_pdf_generator.dart';
import 'package:numista_ai/services/hand_receipt_service.dart';
import 'package:numista_ai/services/inventory_label_pdf_service.dart';
import 'package:numista_ai/services/lot_card_pdf_generator.dart';
import 'package:numista_ai/services/sd_lot_batch_service.dart';

// Valid 1x1 black PNG image (67 bytes) for embedded MemoryImage PDF tests
final Uint8List _kTinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);

/// Extracts human-readable text across compressed or uncompressed `dart_pdf`
/// content streams by inflating any FlateDecode streams and joining PDF Tj
/// word runs cleanly with spaces.
String _extractPdfReadableText(Uint8List pdfBytes) {
  final rawLatin = latin1.decode(pdfBytes);
  final buf = StringBuffer(rawLatin)..write('\n');

  final streamRe = RegExp(r'stream\r?\n');
  final endStreamRe = RegExp(r'\r?\nendstream');
  var pos = 0;
  while (true) {
    final mStart = streamRe.firstMatch(rawLatin.substring(pos));
    if (mStart == null) break;
    final dataStart = pos + mStart.end;
    final mEnd = endStreamRe.firstMatch(rawLatin.substring(dataStart));
    if (mEnd == null) break;
    final dataEnd = dataStart + mEnd.start;
    if (dataEnd > dataStart) {
      try {
        final decoded = zlib.decode(pdfBytes.sublist(dataStart, dataEnd));
        buf.write('\n');
        buf.write(latin1.decode(decoded));
      } catch (_) {
        // Non-zlib stream (e.g. raw or Image XObject) — ignored cleanly
      }
    }
    pos = dataEnd + mEnd.group(0)!.length;
  }

  final full = buf.toString();
  final wordRe = RegExp(r'\[\(((?:\\.|[^)\\])*)\)\]TJ');
  final words = wordRe.allMatches(full).map(
        (m) => m
            .group(1)!
            .replaceAll(r'\(', '(')
            .replaceAll(r'\)', ')')
            .replaceAll(r'\\', r'\'),
      );
  return words.join(' ');
}

HandReceiptLineItem _makeLine({
  required String key,
  required String lotId,
  int qty = 1,
  String year = '1921',
  String mint = 'NMM (P)',
  String desc = 'Morgan Dollar',
  String grader = 'PCGS',
  String cert = '25651776',
  String grade = 'MS64',
  String estVal = r'$125.00',
  String notes = 'Clear',
  String category = 'coin',
}) {
  return HandReceiptLineItem(
    itemKey: key,
    lotItemId: lotId,
    qty: qty,
    year: year,
    mintDisplay: mint,
    description: desc,
    grader: grader,
    certNumber: cert,
    gradeDisplay: grade,
    estValueText: estVal,
    lineNotes: notes,
    category: category,
  );
}

void main() {
  test('column width budgets match exact 736.0 pt ON/OFF and M2 10.0 pt floor', () {
    final offSum = BoxHandReceiptPdfGenerator.columnWidthsValuesOff
        .fold<double>(0.0, (a, b) => a + b);
    final onSum = BoxHandReceiptPdfGenerator.columnWidthsValuesOn
        .fold<double>(0.0, (a, b) => a + b);
    expect(offSum, closeTo(736.0, 0.001));
    expect(onSum, closeTo(736.0, 0.001));
    expect(BoxHandReceiptPdfGenerator.columnWidthsValuesOff.length, 10);
    expect(BoxHandReceiptPdfGenerator.columnWidthsValuesOn.length, 11);
    expect(BoxHandReceiptPdfGenerator.minTableFontPt, greaterThanOrEqualTo(10.0));
    expect(BoxHandReceiptPdfGenerator.pageFormat.width, closeTo(792.0, 0.01));
    expect(BoxHandReceiptPdfGenerator.pageFormat.height, closeTo(612.0, 0.01));
  });

  test('Box Hand Receipt PDF enforces zero Numista, Values OFF default, zero PII, NMM (P), Seal #, and MemoryImage', () async {
    final items = [
      _makeLine(
        key: 'coins:c1',
        lotId: 'AJ1',
        year: '1921',
        mint: 'NMM (P)',
        desc: 'Morgan Silver Dollar \u2014 Uncirculated',
        grader: '',
        cert: '',
        grade: 'Raw / Ungraded',
        estVal: r'$45.00',
      ),
      _makeLine(
        key: 'coins:c2',
        lotId: 'AJ2',
        year: '1922',
        mint: 'NMM',
        desc: 'Peace Dollar (Unattributed)',
        grader: 'PCGS',
        cert: '25651776',
        grade: 'MS64',
        estVal: r'$140.00',
      ),
      _makeLine(
        key: 'coins:c3',
        lotId: 'AJ3',
        year: '1923',
        mint: 'CHECK',
        desc: 'Peace Dollar Needs Reverse Check',
        grader: '',
        cert: '',
        grade: 'Circulated',
        notes: 'CHECK REV',
      ),
    ];

    final recordOff = HandReceiptRecord(
      receiptId: 'HR-BOX-001-R1_1',
      receiptNumber: 'HR-BOX-001-R1',
      revision: 1,
      receiptType: 'initial',
      containerId: 'box_001',
      containerCode: 'BOX-001',
      lotHeader: 'LOTS AJ1-AJ3',
      sealSerial: 'SEAL-0001',
      storageLocation: 'grokbot@numista.ai', // must be scrubbed!
      mmYy: '12/26',
      preparedBy: 'grokbot@numista.ai', // must be scrubbed!
      verifiedBy: 'Test Verifier',
      includeValues: false,
      itemsSnapshot: items,
      createdAtIso: '2026-12-14T12:00:00Z',
    );

    final pdfBytesOff = await BoxHandReceiptPdfGenerator.buildPdfBytes(
      record: recordOff,
      compressPdf: false,
      thumbnails: {
        'coins:c1': HandReceiptThumbnailPair(obvBytes: _kTinyPng, revBytes: _kTinyPng),
      },
    );
    final rawOff = _extractPdfReadableText(pdfBytesOff);

    expect(rawOff, contains('AJsCollections.Ai'));
    expect(rawOff.toLowerCase(), isNot(contains('numista')));
    expect(rawOff, isNot(contains('grokbot@')));
    expect(rawOff.toLowerCase(), isNot(contains('greysheet')));
    expect(rawOff, isNot(contains('\$45.00')));
    expect(rawOff, isNot(contains('\$140.00')));
    expect(rawOff, contains('VALUES: HIDDEN'));
    expect(rawOff, isNot(contains('https://')));
    expect(rawOff, contains('SEAL-0001'));
    expect(rawOff, contains('NMM (P)'));
    expect(rawOff, contains('CHECK'));
    expect(rawOff, contains('PAGE 1 OF 1'));
    expect(rawOff, isNot(contains('\u2014'))); // em-dash sanitized to ASCII hyphen
    expect(rawOff, contains('Morgan Silver Dollar - Uncirculated'));
    expect(latin1.decode(pdfBytesOff), contains('/Subtype/Image')); // Embedded MemoryImage

    // Values ON opt-in shows owner value ONLY and never Greysheet
    final recordOn = HandReceiptRecord(
      receiptId: 'HR-BOX-001-R1_2',
      receiptNumber: 'HR-BOX-001-R1',
      revision: 1,
      receiptType: 'initial',
      containerId: 'box_001',
      containerCode: 'BOX-001',
      lotHeader: 'LOTS AJ1-AJ3',
      sealSerial: 'SEAL-0001',
      storageLocation: 'Safe #1',
      mmYy: '12/26',
      preparedBy: 'Test Packer',
      verifiedBy: 'Test Verifier',
      includeValues: true,
      itemsSnapshot: items,
      createdAtIso: '2026-12-14T12:00:00Z',
    );
    final pdfBytesOn = await BoxHandReceiptPdfGenerator.buildPdfBytes(
      record: recordOn,
      compressPdf: false,
    );
    final rawOn = _extractPdfReadableText(pdfBytesOn);
    expect(rawOn, contains('Est. Val'));
    expect(rawOn, contains('45.00'));
    expect(rawOn.toLowerCase(), isNot(contains('greysheet')));
  });

  test('28-item container paginates cleanly with Page X of Y', () async {
    final many = List.generate(
      28,
      (i) => _makeLine(
        key: 'coins:c_$i',
        lotId: 'AJ${i + 1}',
        desc: 'Morgan Silver Dollar Item #${i + 1}',
      ),
    );
    final rec = HandReceiptRecord(
      receiptId: 'HR-BOX-028-R1',
      receiptNumber: 'HR-BOX-028-R1',
      revision: 1,
      receiptType: 'initial',
      containerCode: 'BOX-028',
      itemsSnapshot: many,
      createdAtIso: '2026-12-14T12:00:00Z',
    );
    final bytes = await BoxHandReceiptPdfGenerator.buildPdfBytes(
      record: rec,
      compressPdf: false,
    );
    final raw = _extractPdfReadableText(bytes);
    expect(raw, contains('PAGE 1 OF '));
    expect(raw, contains('PAGE 2 OF '));
  });

  test('Re-Verification Delta Banner covers ADDED/REMOVED/MODIFIED and 0-change INSPECTION ONLY', () async {
    final rev1Items = [
      _makeLine(key: 'k1', lotId: 'AJ1', desc: '1921 Morgan Dollar'),
      _makeLine(key: 'k2', lotId: 'AJ2', desc: '1922 Peace Dollar'),
    ];
    final rev2Items = [
      _makeLine(key: 'k1', lotId: 'AJ1', qty: 2, desc: '1921 Morgan Dollar'), // modified qty
      _makeLine(key: 'k3', lotId: 'AJ3', year: '1923', mint: 'S', desc: '1923-S Peace Dollar'), // added
    ];
    final deltaChanged = HandReceiptService.computeRevisionDelta(rev1Items, rev2Items);
    expect(deltaChanged.added.length, 1);
    expect(deltaChanged.removed.length, 1);
    expect(deltaChanged.modified.length, 1);
    expect(deltaChanged.unchangedCount, 0);
    expect(deltaChanged.isInspectionOnly, isFalse);

    final rev2Record = HandReceiptRecord(
      receiptId: 'HR-BOX-001-R2',
      receiptNumber: 'HR-BOX-001-R2',
      revision: 2,
      receiptType: 'reverification',
      containerCode: 'BOX-001',
      sealSerial: 'SEAL-0002',
      priorSealSerial: 'SEAL-0001',
      priorReceiptId: 'HR-BOX-001-R1',
      itemsSnapshot: rev2Items,
      deltaSummary: deltaChanged,
      createdAtIso: '2026-12-15T12:00:00Z',
    );
    final rawChanged = _extractPdfReadableText(
      await BoxHandReceiptPdfGenerator.buildPdfBytes(
        record: rev2Record,
        compressPdf: false,
      ),
    );
    expect(rawChanged, contains('RE-VERIFICATION AUDIT DELTA'));
    expect(rawChanged, contains('PRIOR SEAL: SEAL-0001 -> NEW SEAL: SEAL-0002'));
    expect(rawChanged, contains('ADDED (+1) | REMOVED (-1) | MODIFIED (~1)'));

    final deltaSame = HandReceiptService.computeRevisionDelta(rev1Items, rev1Items);
    expect(deltaSame.isInspectionOnly, isTrue);
    expect(deltaSame.unchangedCount, 2);

    final inspectOnlyRec = HandReceiptRecord(
      receiptId: 'HR-BOX-001-R3',
      receiptNumber: 'HR-BOX-001-R3',
      revision: 3,
      receiptType: 'reverification',
      containerCode: 'BOX-001',
      sealSerial: 'SEAL-0003',
      priorSealSerial: 'SEAL-0002',
      itemsSnapshot: rev1Items,
      deltaSummary: deltaSame,
      createdAtIso: '2026-12-16T12:00:00Z',
    );
    final rawInspect = _extractPdfReadableText(
      await BoxHandReceiptPdfGenerator.buildPdfBytes(
        record: inspectOnlyRec,
        compressPdf: false,
      ),
    );
    expect(rawInspect, contains('INSPECTION ONLY - ZERO INVENTORY CHANGES'));
  });

  test('HandReceiptService.formatMintForHandReceipt & Privacy Box QR & Letter prefix + dash fix', () async {
    expect(
      HandReceiptService.formatMintForHandReceipt({
        'mint': 'Philadelphia',
        'mint_mark': '',
      }),
      'NMM (P)',
    );
    expect(
      HandReceiptService.formatMintForHandReceipt({
        'mint': '',
        'mint_mark': '',
      }),
      'NMM',
    );
    expect(
      HandReceiptService.formatMintForHandReceipt({
        'mint': '',
        'mint_mark': '',
        'needs_physical_verification': ['verify_mint_mark'],
      }),
      'CHECK',
    );
    expect(
      InventoryLabelPdfService.buildPrivacyBoxQrPayload(
        const InventoryContainer(
          id: 'c1',
          code: 'BOX-001',
          name: 'Silver Dollars',
          type: 'Box',
          storageLocation: 'Safe #1',
          status: 'open',
        ),
      ),
      'AJBOX:BOX-001',
    );

    // Letter card optional prefix support
    final letterBytes = await LotCardPdfGenerator.buildForOptions(
      const LotLabelOptions(
        format: LotLabelFormat.letter85x11,
        prefix: 'AJ',
        startNumber: 1000,
        endNumber: 1000,
        includeCheatSheet: false,
      ),
    );
    final letterRaw = _extractPdfReadableText(letterBytes);
    expect(letterRaw, contains('LOT AJ1000'));

    // Box Summary 4x6 em-dash ASCII sanitization & Tamper Seal
    final summaryBytes = await LotCardPdfGenerator.buildBatchSummary4x6Pdf(
      batchId: 'sdb_20261214_12345678',
      sessionLabel: 'Estate \u2014 Tray 1',
      locationLabel: 'Safe #1',
      lots: const [
        SdLotGroup(
          lotDocId: 'lot_aj1',
          sortOrder: 0,
          firstSeqIndex: 0,
          lotNumber: 'AJ1',
          displayGroupName: '',
          photoSeqs: [0, 1],
          sourceFilenames: ['IMG_0001.JPG', 'IMG_0002.JPG'],
          anchorSeq: 0,
          needsBoundaryReview: false,
          sequenceWarnings: [],
          tentativeLotNumber: 'AJ1',
          suggestedLotNumber: 'AJ1',
          userEdited: false,
          extractionStatus: 'extracted',
        ),
      ],
      items: const [],
      tamperSealSerial: 'SEAL-0001',
    );
    final summaryRaw = _extractPdfReadableText(summaryBytes);
    expect(summaryRaw, isNot(contains('\u2014')));
    expect(summaryRaw, contains('Estate - Tray 1'));
    expect(summaryRaw, contains('SEAL #: SEAL-0001'));
    expect(summaryRaw, contains('AJBATCH:sdb_20261214_12345678'));
  });
}
