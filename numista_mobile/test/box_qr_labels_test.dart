import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:numista_ai/models/inventory_container_model.dart';
import 'package:numista_ai/screens/login_screen.dart';
import 'package:numista_ai/screens/physical_inventory_screen.dart';
import 'package:numista_ai/services/box_qr_label_pdf_service.dart';
import 'package:numista_ai/services/box_qr_label_service.dart';
import 'package:numista_ai/services/box_qr_scan_link_service.dart';
import 'package:numista_ai/services/physical_inventory_service.dart';
import 'package:numista_ai/utils/inventory_label_sanitizer.dart';
import 'package:numista_ai/widgets/auth_gate.dart';
import 'package:numista_ai/widgets/box_qr_label_print_dialog.dart';
import 'package:numista_ai/widgets/box_qr_scan_bar.dart';

class _InMemoryDocStore implements InventoryDocStore {
  int _nextId = 1;
  final Map<String, Map<String, Map<String, dynamic>>> docs = {};

  @override
  Object serverTimestampSentinel() => 'SERVER_TS';

  @override
  Future<String> addDoc(String collectionPath, Map<String, dynamic> data) async {
    final id = 'doc_${_nextId++}';
    docs.putIfAbsent(collectionPath, () => {})[id] = Map<String, dynamic>.from(data);
    return id;
  }

  @override
  Future<void> updateDoc(
    String collectionPath,
    String docId,
    Map<String, dynamic> data,
  ) async {
    final col = docs.putIfAbsent(collectionPath, () => {});
    final cur = Map<String, dynamic>.from(col[docId] ?? {});
    cur.addAll(data);
    col[docId] = cur;
  }

  @override
  Future<void> commitUpdateBatches(
    List<BatchUpdateOp> ops, {
    int maxOpsPerBatch = 400,
  }) async {
    for (final op in ops) {
      await updateDoc(op.collectionPath, op.docId, op.data);
    }
  }

  @override
  Future<SingleContainerLookupResult> fetchSingleContainerSnapshot({
    required String userDocPath,
    required String containerId,
  }) async {
    return const SingleContainerLookupResult.notFoundOrNotAllowed();
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    BoxQrScanLinkService.clearForTest();
  });

  group('BoxQrLabelService & BoxQrCodeParser', () {
    test('parses today Stage 1 B plain-text QR and resolves Label 1', () {
      const qrText = 'Label 1 | Printed 2026-12-16 | by Eric Seaman';
      final parsed = BoxQrCodeParser.parse(qrText);
      expect(parsed.kind, BoxQrScanKind.plainTextLabel);
      expect(parsed.boxNumber, 1);
      expect(parsed.printedDate, '2026-12-16');
      expect(parsed.printedBy, 'Eric Seaman');

      final containers = [
        const InventoryContainer(
          id: 'c1',
          code: 'BOX-001',
          name: 'Label 1',
          type: 'Box',
          storageLocation: 'Library Vault',
          status: 'open',
          boxNumber: 1,
          scanCode: 'K7M2QX9T4B2P',
        ),
        const InventoryContainer(
          id: 'c2',
          code: 'BOX-002',
          name: 'Label 2',
          type: 'Box',
          storageLocation: 'Safe B',
          status: 'open',
          boxNumber: 2,
          scanCode: 'R9N4PV8W3C5D',
        ),
      ];

      final hit = BoxQrLabelService.resolveContainer(qrText, containers);
      expect(hit?.id, 'c1');

      final hit2 = BoxQrLabelService.resolveContainer(
        'https://numista.ai/scan?code=R9N4PV8W3C5D',
        containers,
      );
      expect(hit2?.id, 'c2');

      final hitStage1A = BoxQrLabelService.resolveContainer(
        'https://numista.ai/scan?n=2&date=2026-12-16&by=Eric%20Seaman',
        containers,
      );
      expect(hitStage1A?.id, 'c2');

      final miss = BoxQrLabelService.resolveContainer('9999', containers);
      expect(miss, isNull);
    });

    test('Roman numerals convert 1..3999 and omit >= 4000', () {
      expect(BoxQrLabelService.toRoman(1), 'I');
      expect(BoxQrLabelService.toRoman(4), 'IV');
      expect(BoxQrLabelService.toRoman(34), 'XXXIV');
      expect(BoxQrLabelService.toRoman(35), 'XXXV');
      expect(BoxQrLabelService.toRoman(60), 'LX');
      expect(BoxQrLabelService.toRoman(75), 'LXXV');
      expect(BoxQrLabelService.toRoman(3999), 'MMMCMXCIX');
      expect(BoxQrLabelService.toRoman(0), '');
      expect(BoxQrLabelService.toRoman(4000), '');
    });

    test('generateScanCode emits 12 look-alike-free unique uppercase chars', () {
      final existing = <String>{};
      final rng = Random(42);
      for (var i = 0; i < 100; i++) {
        final code = BoxQrLabelService.generateScanCode(
          random: rng,
          existing: existing,
        );
        expect(code.length, 12);
        expect(RegExp(r'^[A-HJ-NP-Z2-9]{12}$').hasMatch(code), isTrue);
        expect(existing.contains(code), isFalse);
        existing.add(code);
      }
    });

    test('BoxQrScanLinkService captures /scan?code= and /scan?n= once', () {
      final ok = BoxQrScanLinkService.captureFromUri(
        Uri.parse('https://numista.ai/scan?code=K7M2QX9T4B2P'),
      );
      expect(ok, isTrue);
      expect(BoxQrScanLinkService.hasPendingScan, isTrue);
      expect(BoxQrScanLinkService.takePendingScanRaw(), 'K7M2QX9T4B2P');
      expect(BoxQrScanLinkService.hasPendingScan, isFalse);
      expect(BoxQrScanLinkService.takePendingScanRaw(), isNull);

      final okB = BoxQrScanLinkService.captureFromUri(
        Uri.parse('https://numista.ai/scan?n=75&date=2026-12-16&by=Eric%20Seaman'),
      );
      expect(okB, isTrue);
      expect(
        BoxQrCodeParser.parse(BoxQrScanLinkService.takePendingScanRaw()!).boxNumber,
        75,
      );
    });
  });

  group('BoxQrLabelPdfService & Persistence', () {
    test('pairTwoUp places odd left & even right; 1-100 = 50 pages; 162x90 pt', () async {
      final specs100 = [
        for (var n = 1; n <= 100; n++)
          BoxQrLabelSpec(number: n, scanCode: 'K7M2QX9T${n.toString().padLeft(4, '2')}'),
      ];
      final pairs = BoxQrLabelPdfService.pairTwoUp(specs100);
      expect(pairs.length, 50);
      expect(pairs.first.leftOdd?.number, 1);
      expect(pairs.first.rightEven?.number, 2);
      expect(pairs.last.leftOdd?.number, 99);
      expect(pairs.last.rightEven?.number, 100);

      // Single even label sits on the right half cleanly
      final singleEven = BoxQrLabelPdfService.pairTwoUp(
        const [BoxQrLabelSpec(number: 34, scanCode: 'K7M2QX9T4B2P')],
      );
      expect(singleEven.length, 1);
      expect(singleEven.first.leftOdd, isNull);
      expect(singleEven.first.rightEven?.number, 34);

      final pdfDefault = await BoxQrLabelPdfService.buildTwoUpPdf(
        const [
          BoxQrLabelSpec(number: 1, scanCode: 'K7M2QX9T4B2P'),
          BoxQrLabelSpec(number: 2, scanCode: 'R9N4PV8W3C5D'),
          BoxQrLabelSpec(number: 34, scanCode: 'T8W3KM9P2Q4R'),
        ],
        showRoman: false,
        compressPdf: false,
        overrideBrowseDemoMode: false,
      );
      final rawOff = latin1.decode(pdfDefault);
      final sampleOut = Platform.environment['BOX_QR_SAMPLE_PDF'] ?? '';
      if (sampleOut.isNotEmpty) {
        File(sampleOut).writeAsBytesSync(pdfDefault);
      }
      expect(rawOff, contains('/MediaBox[0 0 162 90]'));
      expect(rawOff, isNot(contains('#1')));
      expect(rawOff, isNot(contains('#34')));
      expect(rawOff, isNot(contains('\u2014')));
      expect(rawOff, isNot(contains('XXXIV')));
      // Exact two pages: (1|2) and (blank|34)
      expect('/MediaBox[0 0 162 90]'.allMatches(rawOff).length, 2);

      final pdfRomanOn = await BoxQrLabelPdfService.buildTwoUpPdf(
        const [
          BoxQrLabelSpec(number: 34, scanCode: 'T8W3KM9P2Q4R'),
          BoxQrLabelSpec(number: 901, scanCode: 'R901AAAAAAA2'),
          BoxQrLabelSpec(number: 902, scanCode: 'R902BBBBBBB3'),
          BoxQrLabelSpec(number: 999, scanCode: 'R999CCCCCCC4'),
          BoxQrLabelSpec(number: 1000, scanCode: 'R1000DDDDDD5'),
          BoxQrLabelSpec(number: 4000, scanCode: 'V5X7YZ2A3B4C'),
        ],
        showRoman: true,
        compressPdf: false,
        overrideBrowseDemoMode: false,
      );
      final rawOn = latin1.decode(pdfRomanOn);
      final romanSampleOut = Platform.environment['BOX_QR_ROMAN_SAMPLE_PDF'] ?? '';
      if (romanSampleOut.isNotEmpty) {
        File(romanSampleOut).writeAsBytesSync(pdfRomanOn);
      }
      expect(rawOn, contains('XXXIV'));
      expect(rawOn, contains('CMI'));
      expect(rawOn, contains('CMII'));
      expect(rawOn, contains('CMXCIX'));
      expect(rawOn, isNot(contains('MMMM')));
      expect(BoxQrLabelPdfService.minFontPt, 10.0);
    });

    test('createOrFetchNumberedLabels creates missing and reuses scan_code on reprint', () async {
      final store = _InMemoryDocStore();
      final service = PhysicalInventoryService(
        store: store,
        userDocPathProvider: () => 'users/grokbot@numista.ai',
        displayNameProvider: () => 'Grokbot',
      );

      final first = await service.createOrFetchNumberedLabels(
        startNumber: 34,
        endNumber: 36,
        existingContainers: const [],
      );
      expect(first.createdNumbers, [34, 35, 36]);
      expect(first.reusedNumbers, isEmpty);
      expect(first.containers.every((c) => c.scanCode.length == 12), isTrue);

      final second = await service.createOrFetchNumberedLabels(
        startNumber: 34,
        endNumber: 37,
        existingContainers: first.containers,
      );
      expect(second.reusedNumbers, [34, 35, 36]);
      expect(second.createdNumbers, [37]);
      expect(second.containers[0].scanCode, first.containers[0].scanCode);
      expect(second.containers[1].scanCode, first.containers[1].scanCode);
      expect(second.containers[2].scanCode, first.containers[2].scanCode);
    });

    test('sanitizePdfAscii replaces em/en dashes cleanly', () {
      expect(sanitizePdfAscii('Box \u2014 34 \u2013 A'), 'Box - 34 - A');
    });

    test('firebase.json includes /scan and /scan/** rewrites to /index.html', () {
      final raw = File('firebase.json').readAsStringSync();
      final parsed = jsonDecode(raw) as Map<String, dynamic>;
      final hosting = parsed['hosting'] as Map<String, dynamic>;
      final rewrites = (hosting['rewrites'] as List).cast<Map<String, dynamic>>();
      expect(
        rewrites.any((r) => r['source'] == '/scan' && r['destination'] == '/index.html'),
        isTrue,
      );
      expect(
        rewrites.any((r) => r['source'] == '/scan/**' && r['destination'] == '/index.html'),
        isTrue,
      );
      expect(
        rewrites.any((r) => r['source'] == '/i' && r['destination'] == '/index.html'),
        isTrue,
      );
      expect(
        rewrites.any((r) => r['source'] == '/i/**' && r['destination'] == '/index.html'),
        isTrue,
      );
      expect(
        rewrites.any((r) => r['source'] == '/box' && r['destination'] == '/index.html'),
        isTrue,
      );
      expect(
        rewrites.any((r) => r['source'] == '/box/**' && r['destination'] == '/index.html'),
        isTrue,
      );
    });

    test('parses all 6 QR-LABEL-LINKS tiers with strict Item-before-Box precedence', () {
      // 1. New URL items (ajscollections.ai + numista.ai + relative + fragment)
      for (final raw in const [
        'https://ajscollections.ai/i/71-01',
        'https://www.ajscollections.ai/i/71-01',
        'https://numista.ai/i/71-01',
        '/i/71-01',
        '#/i/71-01',
      ]) {
        final p = BoxQrCodeParser.parse(raw);
        expect(p.kind, BoxQrScanKind.itemUrl, reason: raw);
        expect(p.isItemTarget, isTrue, reason: raw);
        expect(p.labelId, '71-01', reason: raw);
        expect(p.boxNumber, 71, reason: raw);
        expect(p.itemNumber, 1, reason: raw);
      }

      // 2. New URL boxes
      for (final raw in const [
        'https://ajscollections.ai/box/71',
        'https://www.ajscollections.ai/box/71',
        'https://numista.ai/box/71',
        '/box/71',
        '#/box/71',
      ]) {
        final p = BoxQrCodeParser.parse(raw);
        expect(p.kind, BoxQrScanKind.boxUrl, reason: raw);
        expect(p.isItemTarget, isFalse, reason: raw);
        expect(p.boxNumber, 71, reason: raw);
      }

      // 4. Legacy plain-text ITEM labels MUST NOT collapse to box-only
      final p69 = BoxQrCodeParser.parse('Label 69-01 | Printed 2026-12-16 | by Eric Seaman');
      expect(p69.kind, BoxQrScanKind.plainTextItemLabel);
      expect(p69.isItemTarget, isTrue);
      expect(p69.labelId, '69-01');
      expect(p69.boxNumber, 69);
      expect(p69.itemNumber, 1);
      expect(p69.printedDate, '2026-12-16');
      expect(p69.printedBy, 'Eric Seaman');

      final p70Item = BoxQrCodeParser.parse('Label 70-11 | Printed 2026-12-17');
      expect(p70Item.kind, BoxQrScanKind.plainTextItemLabel);
      expect(p70Item.isItemTarget, isTrue);
      expect(p70Item.labelId, '70-11');
      expect(p70Item.boxNumber, 70);
      expect(p70Item.itemNumber, 11);
      expect(p70Item.printedDate, '2026-12-17');

      // 5. Legacy plain-text BOX labels ("Box 70 | ..." AND "Label 80 | ...")
      final pBox70 = BoxQrCodeParser.parse('Box 70 | Printed 2026-12-17 | by Eric Seaman');
      expect(pBox70.kind, BoxQrScanKind.plainTextLabel);
      expect(pBox70.isItemTarget, isFalse);
      expect(pBox70.boxNumber, 70);
      expect(pBox70.printedDate, '2026-12-17');
      expect(pBox70.printedBy, 'Eric Seaman');

      final pLabel80 = BoxQrCodeParser.parse('Label 80 | Printed 2026-12-17');
      expect(pLabel80.kind, BoxQrScanKind.plainTextLabel);
      expect(pLabel80.isItemTarget, isFalse);
      expect(pLabel80.boxNumber, 80);

      // 6. Malformed / path-traversal rejected safely
      final bad = BoxQrCodeParser.parse('https://ajscollections.ai/i/bad..token');
      expect(bad.kind, BoxQrScanKind.unknown);
    });

    test('BoxQrScanLinkService captures /i/<labelId> & /box/<boxNum> and resolveScan handles padding', () {
      expect(
        BoxQrScanLinkService.captureFromUri(
          Uri.parse('https://ajscollections.ai/i/71-01'),
        ),
        isTrue,
      );
      expect(BoxQrScanLinkService.takePendingScanRaw(), '/i/71-01');

      expect(
        BoxQrScanLinkService.captureFromUri(
          Uri.parse('https://ajscollections.ai/box/71'),
        ),
        isTrue,
      );
      expect(BoxQrScanLinkService.takePendingScanRaw(), '/box/71');

      const box71 = InventoryContainer(
        id: 'c71',
        code: 'BOX-071',
        name: 'Box 71',
        type: 'Box',
        storageLocation: 'Safe A',
        status: 'open',
        boxNumber: 71,
        scanCode: 'BBBB7171BBBB',
      );
      final items = <InventoryItemRecord>[
        InventoryItemRecord.fromMap(
          collection: 'coins',
          id: 'coin_71_1',
          data: {
            'Year': 1885,
            'Denomination': 'Morgan Dollar',
            'Quantity': 1,
            'label_id': '71-1', // unpadded variant
            'box_number': 71,
            'container_id': 'c71',
            'Storage Location': 'Safe A',
            'label_printed_at': '2026-12-17',
          },
        ),
      ];

      final urlRes = BoxQrLabelService.resolveScan(
        'https://ajscollections.ai/i/71-01',
        containers: const [box71],
        items: items,
      );
      expect(urlRes.item?.id, 'coin_71_1');
      expect(urlRes.parentContainer?.id, 'c71');

      final legacyRes = BoxQrLabelService.resolveScan(
        'Label 71-01 | Printed 2026-12-17 | by Eric Seaman',
        containers: const [box71],
        items: items,
      );
      expect(legacyRes.item?.id, 'coin_71_1');
      expect(legacyRes.parentContainer?.id, 'c71');
    });
  });

  group('UI Widget & Responsive Checks (390x844 and 1280x800)', () {
    for (final signedOutUri in const [
      'https://numista.ai/scan?code=K7M2QX9T4B2P',
      'https://ajscollections.ai/i/71-01',
      'https://ajscollections.ai/box/71',
    ]) {
      testWidgets(
        'Signed-out link ($signedOutUri) shows neutral sign-in prompt ONLY (zero PII)',
        (tester) async {
          BoxQrScanLinkService.captureFromUri(Uri.parse(signedOutUri));
          tester.view.physicalSize = const Size(390, 844);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          await tester.pumpWidget(
            MaterialApp(
              home: AuthGate(
                initialAuthTab: 0,
                authStream: Stream.value(null),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.byType(LoginScreen), findsOneWidget);
          expect(find.text('Sign in to see this item or container'), findsOneWidget);
          expect(find.textContaining('71-01'), findsNothing);
          expect(find.textContaining('Morgan'), findsNothing);
          expect(tester.takeException(), isNull);
        },
      );
    }

    for (final size in const [Size(390, 844), Size(1280, 800)]) {
      testWidgets(
        'BoxQrScanBar resolves Label 1 plain text, toggles Values OFF/ON, and shows Not Found at ${size.width.toInt()}x${size.height.toInt()}',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          const parentBox = InventoryContainer(
            id: 'parent_1',
            code: 'BOX-100',
            name: 'Master Box A',
            type: 'Box',
            storageLocation: 'Library Vault',
            status: 'open',
            boxNumber: 4,
            scanCode: 'PPPPPPPPPPPP',
          );
          const childLabel = InventoryContainer(
            id: 'c1',
            code: 'BOX-001',
            name: 'Morgan Tray',
            type: 'Box',
            storageLocation: 'Library Vault',
            status: 'open',
            notes: 'Top shelf coins',
            boxNumber: 1,
            scanCode: 'K7M2QX9T4B2P',
            parentContainerId: 'parent_1',
          );
          final items = <InventoryItemRecord>[
            const InventoryItemRecord(
              collection: 'coins',
              id: 'coin_1',
              data: {
                'Year': 1885,
                'Denomination': 'Morgan Dollar',
                'Quantity': 2,
                'container_id': 'c1',
                'inventoried_qty': 2,
                'Estimated Value': '150.00',
              },
              title: '1885 Morgan Dollar',
              subtitle: 'Coins',
              haystack: '1885 morgan dollar',
              quantity: 2,
              inventoried: true,
              inventoriedQty: 2,
              containerId: 'c1',
              containerCode: 'BOX-001',
              storageLocation: 'Library Vault',
              isReadOnly: false,
              isVoided: false,
              needsValuation: false,
              needsPhoto: false,
              addedViaInventory: false,
              allocations: [],
            ),
            const InventoryItemRecord(
              collection: 'currency',
              id: 'note_1',
              data: {
                'Year': 1935,
                'Denomination': '\$1 Silver Certificate',
                'Quantity': 1,
                'container_id': 'c1',
                'inventoried_qty': 1,
                'Estimated Value': '25.00',
              },
              title: '1935 \$1 Silver Certificate',
              subtitle: 'Currency',
              haystack: '1935 silver certificate',
              quantity: 1,
              inventoried: true,
              inventoriedQty: 1,
              containerId: 'c1',
              containerCode: 'BOX-001',
              storageLocation: 'Library Vault',
              isReadOnly: false,
              isVoided: false,
              needsValuation: false,
              needsPhoto: false,
              addedViaInventory: false,
              allocations: [],
            ),
          ];

          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(
                  child: BoxQrScanBar(
                    containers: const [parentBox, childLabel],
                    allItems: items,
                    showRomanNumerals: true,
                    onEditContainer: (_) {},
                    onLinkItemsToContainer: (_) {},
                    onReprintLabel: (_) {},
                    onCreateNumberedLabel: (_) async => null,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // 1. Enter today's Stage 1 B plain text QR
          await tester.enterText(
            find.byKey(const Key('box_qr_scan_input')),
            'Label 1 | Printed 2026-12-16 | by Eric Seaman',
          );
          await tester.tap(find.byKey(const Key('box_qr_scan_submit')));
          await tester.pumpAndSettle();

          expect(find.byKey(const Key('box_qr_match_c1')), findsOneWidget);
          expect(find.textContaining('3 pieces (2 coins, 1 notes, 0 other)'), findsOneWidget);
          expect(find.textContaining('Library Vault'), findsOneWidget);
          expect(find.textContaining('Master Box A (MB-IV)'), findsOneWidget);
          expect(find.textContaining('Notes: Top shelf coins'), findsOneWidget);
          // Values OFF by default: owner value hidden
          expect(find.textContaining('Owner Estimated Value'), findsNothing);

          // Toggle Values ON
          await tester.tap(find.byKey(const Key('box_qr_values_toggle')));
          await tester.pumpAndSettle();
          expect(find.textContaining('Owner Estimated Value: \$325.00'), findsOneWidget);

          // 2. Unknown code -> "Not found in your collection" card
          await tester.enterText(
            find.byKey(const Key('box_qr_scan_input')),
            'UNKNOWN999',
          );
          await tester.tap(find.byKey(const Key('box_qr_scan_submit')));
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('box_qr_not_found')), findsOneWidget);
          expect(find.text('Not found in your collection'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets(
        'BoxQrLabelPrintDialog renders cleanly with start default 1 and Roman OFF at ${size.width.toInt()}x${size.height.toInt()}',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          final service = PhysicalInventoryService(
            store: _InMemoryDocStore(),
            userDocPathProvider: () => 'users/grokbot@numista.ai',
            displayNameProvider: () => 'Grokbot',
          );

          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: BoxQrLabelPrintDialog(
                  service: service,
                  existingContainers: const [],
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('1'), findsOneWidget);
          final sw = tester.widget<SwitchListTile>(
            find.byKey(const Key('qr_show_roman_switch')),
          );
          expect(sw.value, isFalse);
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets(
        'Scan Label view opens identical Item & Box cards for /i/, /box/, and legacy plain text at ${size.width.toInt()}x${size.height.toInt()}',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          const box71 = InventoryContainer(
            id: 'c71',
            code: 'BOX-071',
            name: 'Box 71 Coins',
            type: 'Box',
            storageLocation: 'Safe A',
            status: 'open',
            boxNumber: 71,
            scanCode: 'BOX71AAAAAAA',
            labelPrintedAt: '2026-12-17',
          );
          final items = <InventoryItemRecord>[
            InventoryItemRecord.fromMap(
              collection: 'coins',
              id: 'coin_71_1',
              data: {
                'Year': 1885,
                'Denomination': 'Morgan Dollar',
                'Quantity': 1,
                'Condition': 'MS63',
                'Cert #': '12345678',
                'Personal Notes': 'Clean blast white',
                'Estimated Value': '95.00',
                'label_id': '71-01',
                'box_number': 71,
                'container_id': 'c71',
                'Storage Location': 'Safe A',
                'label_printed_at': '2026-12-17',
              },
            ),
          ];

          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(
                  child: BoxQrScanBar(
                    containers: const [box71],
                    allItems: items,
                    onOpenContainerFilter: (_) {},
                    onCreateNumberedLabel: (_) async => null,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.text('Scan Label'), findsOneWidget);

          // 1. New URL item (/i/71-01)
          await tester.enterText(
            find.byKey(const Key('box_qr_scan_input')),
            'https://ajscollections.ai/i/71-01',
          );
          await tester.tap(find.byKey(const Key('box_qr_scan_submit')));
          await tester.pumpAndSettle();

          expect(find.byKey(const Key('box_qr_item_match_coin_71_1')), findsOneWidget);
          expect(find.textContaining('NMM (P)'), findsOneWidget);
          expect(find.textContaining('Location: Safe A | Box #71'), findsOneWidget);
          expect(find.text('Open Box #71'), findsOneWidget);
          expect(find.textContaining('Label Printed: 2026-12-17'), findsOneWidget);
          expect(find.textContaining('Owner Estimated Value'), findsNothing);

          // Toggle Values ON
          await tester.tap(find.byKey(const Key('box_qr_values_toggle')));
          await tester.pumpAndSettle();
          expect(find.textContaining('Owner Estimated Value: \$95.00'), findsOneWidget);

          // 2. Legacy plain-text item ("Label 71-01 | Printed 2026-12-17 | by Eric Seaman") -> identical card, Values reset OFF
          await tester.enterText(
            find.byKey(const Key('box_qr_scan_input')),
            'Label 71-01 | Printed 2026-12-17 | by Eric Seaman',
          );
          await tester.tap(find.byKey(const Key('box_qr_scan_submit')));
          await tester.pumpAndSettle();

          expect(find.byKey(const Key('box_qr_item_match_coin_71_1')), findsOneWidget);
          expect(find.textContaining('Owner Estimated Value'), findsNothing);

          // 3. New URL box (/box/71) and legacy "Box 71 | Printed ..." both resolve Box 71
          await tester.enterText(
            find.byKey(const Key('box_qr_scan_input')),
            'https://ajscollections.ai/box/71',
          );
          await tester.tap(find.byKey(const Key('box_qr_scan_submit')));
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('box_qr_match_c71')), findsOneWidget);

          // 4. Unknown item -> "Not found in your collection", zero create-label button for item misses
          await tester.enterText(
            find.byKey(const Key('box_qr_scan_input')),
            'https://ajscollections.ai/i/99-99',
          );
          await tester.tap(find.byKey(const Key('box_qr_scan_submit')));
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('box_qr_not_found')), findsOneWidget);
          expect(find.byKey(const Key('box_qr_create_label_99')), findsNothing);
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets(
      'Same-session double Print in BoxQrLabelPrintDialog reuses existing containers & scan_code with zero duplicates',
      (tester) async {
        final store = _InMemoryDocStore();
        final service = PhysicalInventoryService(
          store: store,
          userDocPathProvider: () => 'users/grokbot@numista.ai',
          displayNameProvider: () => 'Grokbot',
        );
        final printedCalls = <String>[];
        var updatedCount = 0;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BoxQrLabelPrintDialog(
                service: service,
                existingContainers: const [],
                onContainersUpdated: (list) => updatedCount = list.length,
                onPrintPdfForTest: (bytes, filename) async {
                  printedCalls.add('$filename:${bytes.length}');
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Select Range 901..902 and toggle Roman ON to also verify ASCII hyphen preview text
        await tester.tap(find.byKey(const Key('qr_mode_range')));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('qr_start_number_field')), '901');
        await tester.enterText(find.byKey(const Key('qr_end_number_field')), '902');
        await tester.tap(find.byKey(const Key('qr_show_roman_switch')));
        await tester.pumpAndSettle();
        expect(find.text('Preview: 901 (CMI) - outside QR'), findsOneWidget);

        // First Print inside open dialog
        await tester.tap(find.byKey(const Key('qr_print_submit_btn')));
        await tester.pumpAndSettle();
        expect(find.textContaining('2 new, 0 reprinted with same QR'), findsOneWidget);
        expect(updatedCount, 2);
        final colDocs = store.docs['users/grokbot@numista.ai/inventory_containers']!;
        expect(colDocs.length, 2);
        final firstCodes = colDocs.values.map((d) => d['scan_code']).toSet();

        // Second Print inside SAME open dialog without closing
        await tester.tap(find.byKey(const Key('qr_print_submit_btn')));
        await tester.pumpAndSettle();
        expect(find.textContaining('0 new, 2 reprinted with same QR'), findsOneWidget);
        expect(colDocs.length, 2);
        expect(colDocs.values.map((d) => d['scan_code']).toSet(), firstCodes);
        expect(printedCalls.length, 2);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'BoxQrScanBar avoids duplicate "Label 901 - Label 901" and omits "#" in not-found message',
      (tester) async {
        const defaultLabel901 = InventoryContainer(
          id: 'c901',
          code: 'BOX-901',
          name: 'Label 901',
          type: 'Box',
          storageLocation: '',
          status: 'open',
          boxNumber: 901,
          scanCode: 'R901AAAAAAA2',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: BoxQrScanBar(
                  containers: const [defaultLabel901],
                  allItems: const [],
                  onCreateNumberedLabel: (_) async => null,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('box_qr_scan_input')),
          'Label 901 | Printed 2026-12-17 | by Eric Seaman',
        );
        await tester.tap(find.byKey(const Key('box_qr_scan_submit')));
        await tester.pumpAndSettle();

        expect(find.text('Label 901'), findsOneWidget);
        expect(find.textContaining('Label 901 - Label 901'), findsNothing);

        await tester.enterText(
          find.byKey(const Key('box_qr_scan_input')),
          'Label 99999 | Printed 2026-12-17',
        );
        await tester.tap(find.byKey(const Key('box_qr_scan_submit')));
        await tester.pumpAndSettle();

        expect(
          find.text('Label 99999 is not set up in your collection yet.'),
          findsOneWidget,
        );
        expect(find.textContaining('#99999'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'PhysicalInventoryScreen Switch Container omits trailing dot and Undo SnackBar auto-dismisses even under accessibleNavigation',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final store = _InMemoryDocStore();
        final service = PhysicalInventoryService(
          store: store,
          userDocPathProvider: () => 'users/grokbot@numista.ai',
          displayNameProvider: () => 'Grokbot',
        );
        const box901 = InventoryContainer(
          id: 'c901',
          code: 'BOX-901',
          name: 'Label 901',
          type: 'Box',
          storageLocation: '',
          status: 'open',
          boxNumber: 901,
          scanCode: 'R901AAAAAAA2',
        );
        const box902 = InventoryContainer(
          id: 'c902',
          code: 'BOX-902',
          name: 'Label 902',
          type: 'Box',
          storageLocation: '',
          status: 'open',
          boxNumber: 902,
          scanCode: 'R902BBBBBBB3',
        );
        final item1 = InventoryItemRecord.fromMap(
          collection: 'coins',
          id: 'coin_1',
          data: const {
            'Year': 1885,
            'Denomination': 'Morgan Dollar',
            'Quantity': 1,
          },
        );

        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(accessibleNavigation: true),
            child: MaterialApp(
              home: PhysicalInventoryScreen(
                service: service,
                initialContainersForTest: const [box901, box902],
                initialItemsForTest: [item1],
                overrideBrowseDemoModeForTest: false,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Switch Container dialog with empty locations must NOT show trailing "·"
        await tester.tap(find.text('Switch Container'));
        await tester.pumpAndSettle();
        expect(find.text('BOX-902 · Label 902 (OPEN)'), findsOneWidget);
        expect(find.textContaining('(OPEN) · '), findsNothing);
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();

        // 2. Check off item -> triggers Undo SnackBar -> must auto-dismiss after 6s
        final markBtn = find.text('Mark Inventoried (BOX-901)');
        await tester.scrollUntilVisible(
          markBtn,
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(markBtn);
        await tester.pumpAndSettle();
        await tester.tap(markBtn);
        await tester.pumpAndSettle();
        expect(find.textContaining('Inventoried in BOX-901'), findsOneWidget);

        await tester.pump(const Duration(seconds: 7));
        await tester.pumpAndSettle();
        expect(find.textContaining('Inventoried in BOX-901'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
