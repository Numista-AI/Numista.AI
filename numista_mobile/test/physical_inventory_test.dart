import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/models/inventory_container_model.dart';
import 'package:numista_ai/screens/my_collection_screen.dart';
import 'package:numista_ai/screens/physical_inventory_screen.dart';
import 'package:numista_ai/services/collection_stats_service.dart';
import 'package:numista_ai/services/inventory_label_pdf_service.dart';
import 'package:numista_ai/services/physical_inventory_service.dart';
import 'package:numista_ai/utils/inventory_label_sanitizer.dart';
import 'package:numista_ai/utils/inventory_search_parser.dart';
import 'package:numista_ai/widgets/add_to_box_dialog.dart';

String extractPdfTextTokens(Uint8List bytes) {
  final raw = latin1.decode(bytes);
  return RegExp(r'\(((?:\\.|[^\\()])*)\)')
      .allMatches(raw)
      .map(
        (m) => m
            .group(1)!
            .replaceAll(r'\(', '(')
            .replaceAll(r'\)', ')')
            .replaceAll(r'\\', r'\'),
      )
      .join(' ');
}

class _LoggedOp {
  final String kind; // 'add' | 'update' | 'set' | 'delete' | 'batch_update'
  final String path;
  final Map<String, dynamic> data;

  const _LoggedOp(this.kind, this.path, this.data);
}

class _FakeInventoryDocStore implements InventoryDocStore {
  final List<_LoggedOp> ops = [];
  final List<int> batchSizes = [];
  int _seq = 1;
  SingleContainerLookupResult singleLookupResult =
      const SingleContainerLookupResult.notFoundOrNotAllowed();

  @override
  Object serverTimestampSentinel() => 'SERVER_TIMESTAMP';

  @override
  Future<String> addDoc(String collectionPath, Map<String, dynamic> data) async {
    final id = 'doc_${_seq++}';
    ops.add(_LoggedOp('add', '$collectionPath/$id', Map<String, dynamic>.from(data)));
    return id;
  }

  @override
  Future<void> updateDoc(
    String collectionPath,
    String docId,
    Map<String, dynamic> data,
  ) async {
    ops.add(_LoggedOp('update', '$collectionPath/$docId', Map<String, dynamic>.from(data)));
  }

  @override
  Future<void> commitUpdateBatches(
    List<BatchUpdateOp> opsList, {
    int maxOpsPerBatch = 400,
  }) async {
    final limit = maxOpsPerBatch > 400 ? 400 : maxOpsPerBatch;
    for (var i = 0; i < opsList.length; i += limit) {
      final slice = opsList.sublist(
        i,
        (i + limit) > opsList.length ? opsList.length : i + limit,
      );
      batchSizes.add(slice.length);
      for (final item in slice) {
        ops.add(
          _LoggedOp(
            'batch_update',
            '${item.collectionPath}/${item.docId}',
            Map<String, dynamic>.from(item.data),
          ),
        );
      }
    }
  }

  @override
  Future<SingleContainerLookupResult> fetchSingleContainerSnapshot({
    required String userDocPath,
    required String containerId,
  }) async {
    return singleLookupResult;
  }
}

InventoryContainer _sampleContainer({
  String id = 'BOX-001',
  String code = 'BOX-001',
  String name = 'Morgan Dollars Box #1',
  String type = 'Box',
  String storageLocation = 'Safe Box 1',
  String status = 'open',
  String? sealSerial,
  String? sealedAt,
  String? sealedBy,
  List<SealHistoryEntry> sealHistory = const [],
}) {
  return InventoryContainer(
    id: id,
    code: code,
    name: name,
    type: type,
    storageLocation: storageLocation,
    status: status,
    sealSerial: sealSerial,
    sealedAt: sealedAt,
    sealedBy: sealedBy,
    sealHistory: sealHistory,
  );
}

void main() {
  test('T2: 5,000-item search <100ms, un-inventoried first, voided excluded + stats filter (GEM Build Note #1)', () {
    final items = <InventoryItemRecord>[];
    for (var i = 0; i < 4998; i++) {
      final isInv = i % 3 == 0;
      items.add(
        InventoryItemRecord.fromMap(
          collection: i % 5 == 0 ? 'currency' : 'coins',
          id: 'item_$i',
          data: {
            'Year': '${1878 + (i % 140)}',
            'Mint Mark': i % 2 == 0 ? 'S' : 'D',
            'Denomination': 'Quarter',
            'Program/Series': 'Washington Quarter',
            'Condition': 'VF-20',
            'Quantity': 1,
            'inventoried': isInv,
            'container_id': isInv ? 'BOX-001' : null,
            'container_code': isInv ? 'BOX-001' : null,
          },
        ),
      );
    }
    items.add(
      InventoryItemRecord.fromMap(
        collection: 'coins',
        id: 'target_inv',
        data: {
          'Year': '1899',
          'Mint Mark': 'CC',
          'Denomination': 'Dollar',
          'Program/Series': 'Morgan Dollar',
          'Condition': 'MS-63',
          'Quantity': 1,
          'inventoried': true,
          'container_id': 'BOX-001',
          'container_code': 'BOX-001',
        },
      ),
    );
    items.add(
      InventoryItemRecord.fromMap(
        collection: 'coins',
        id: 'target_uninv',
        data: {
          'Year': '1899',
          'Mint Mark': 'CC',
          'Denomination': 'Dollar',
          'Program/Series': 'Morgan Dollar',
          'Condition': 'AU-55',
          'Quantity': 1,
          'inventoried': false,
        },
      ),
    );
    items.add(
      InventoryItemRecord.fromMap(
        collection: 'coins',
        id: 'voided_coin',
        data: {
          'Year': '1899',
          'Mint Mark': 'CC',
          'Denomination': 'Dollar',
          'Program/Series': 'Morgan Dollar',
          'status': 'voided',
          'inventoried': false,
        },
      ),
    );

    final sw = Stopwatch()..start();
    final found = InventorySearchParser.filterAndSort(
      items,
      query: '1899 morgan cc',
    );
    sw.stop();

    expect(sw.elapsedMilliseconds, lessThan(100));
    expect(found.map((e) => e.id).toList(), ['target_uninv', 'target_inv']);
    expect(found.any((e) => e.id == 'voided_coin'), isFalse);

    // GEM Build Note #1: CollectionStatsService excludes status == 'voided'
    final voidedCoin = {
      'status': 'voided',
      'cpgRetail': 999.0,
      'cpg_retail': 999.0,
      'AI Estimated Value': '999',
      'Cost': '500',
    };
    final activeCoin = {
      'status': 'active',
      'cpg_retail': 125.0,
      'Cost': '50',
    };
    final voidedNote = {
      'status': 'voided',
      'cpg_retail': 300.0,
      'Cost': '100',
    };
    final activeNote = {
      'status': 'active',
      'cpg_retail': 75.0,
      'Cost': '25',
    };

    expect(CollectionStatsService.isOwnedCoinOrSetDoc(voidedCoin), isFalse);
    expect(CollectionStatsService.isExcludedFromOwnedTotals(voidedCoin), isTrue);

    final counts = CollectionStatsService.computeUnifiedCounts(
      coinsDocs: [activeCoin, voidedCoin],
      currencyDocs: [activeNote, voidedNote],
      worldDocsCount: 0,
    );
    expect(counts.ownedCoinLots, 1);
    expect(counts.currencyCount, 1);
    expect(counts.totalOwnedItems, 2);

    final totals = CollectionStatsService.computeTotals(
      coinsDocs: [activeCoin, voidedCoin],
      currencyDocs: [activeNote, voidedNote],
      worldItems: const [],
    );
    expect(totals.itemCount, 2);
    expect(totals.portfolioValue, closeTo(200.0, 0.001));
    expect(totals.costBasis, closeTo(75.0, 0.001));
  });

  test('T3: Quick-Add parser, .update() mandate, snake_case & Quick-Add payload', () async {
    final p1 = InventorySearchParser.parse('1899 Morgan Dollar CC');
    expect(p1.itemKind, 'coin');
    expect(p1.year, '1899');
    expect(p1.mintMark, 'CC');
    expect(p1.denomination, 'Dollar');
    expect(p1.seriesOrDescription, 'Morgan Dollar');

    final p2 = InventorySearchParser.parse('1921 Peace Dollar S');
    expect(p2.itemKind, 'coin');
    expect(p2.year, '1921');
    expect(p2.mintMark, 'S');
    expect(p2.seriesOrDescription, 'Peace Dollar');

    final p3 = InventorySearchParser.parse('1957 \$1 Silver Certificate');
    expect(p3.itemKind, 'currency');
    expect(p3.year, '1957');
    expect(p3.denomination, '\$1');
    expect(p3.mintMark, '');

    final p4 = InventorySearchParser.parse('1878-S Quarter');
    expect(p4.itemKind, 'coin');
    expect(p4.year, '1878');
    expect(p4.mintMark, 'S');
    expect(p4.denomination, 'Quarter');

    final store = _FakeInventoryDocStore();
    final svc = PhysicalInventoryService(
      store: store,
      userDocPathProvider: () => 'users/owner@example.com',
      displayNameProvider: () => 'Safe Manager',
    );
    final box = _sampleContainer();
    final coin = InventoryItemRecord.fromMap(
      collection: 'coins',
      id: 'coin_1',
      data: {'Year': '1899', 'Mint Mark': 'CC', 'Quantity': 1},
    );

    await svc.markItemInventoried(item: coin, container: box);
    expect(store.ops.length, 1);
    expect(store.ops.first.kind, 'update');
    expect(store.ops.any((o) => o.kind == 'set' || o.kind == 'delete'), isFalse);
    final updateData = store.ops.first.data;
    expect(updateData['Storage Location'], 'Safe Box 1');
    expect(updateData['inventoried'], isTrue);
    expect(updateData['container_id'], 'BOX-001');
    expect(updateData['container_code'], 'BOX-001');
    expect(updateData.containsKey('greysheetBid'), isFalse);
    expect(updateData.containsKey('greysheetAsk'), isFalse);
    expect(updateData.containsKey('greysheet_bid'), isFalse);
    expect(updateData.containsKey('greysheet_ask'), isFalse);

    await svc.quickAddCoin(
      container: box,
      year: '1899',
      mintMark: 'CC',
      denomination: 'Dollar',
      programSeries: 'Morgan Dollar',
    );
    final addOp = store.ops.last;
    expect(addOp.kind, 'add');
    expect(addOp.data['is_demo'], isFalse);
    expect(addOp.data['is_demo_cleared'], isFalse);
    expect(addOp.data['cpg_retail'], 0.0);
    expect(addOp.data.containsKey('cpgRetail'), isFalse);
    expect(addOp.data['AI Estimated Value'], 'Pending');
    expect(addOp.data['added_via_inventory'], isTrue);
    expect(addOp.data['needs_valuation'], isTrue);
    expect(addOp.data['needs_photo'], isTrue);
  });

  test('T4: Qty=1 Undo, Qty>1 partial allocation, sold/pending block & soft-void Undo', () async {
    final store = _FakeInventoryDocStore();
    final svc = PhysicalInventoryService(
      store: store,
      userDocPathProvider: () => 'users/owner@example.com',
      displayNameProvider: () => 'Safe Manager',
    );
    final box = _sampleContainer();

    final qty1 = InventoryItemRecord.fromMap(
      collection: 'coins',
      id: 'c1',
      data: {'Year': '1921', 'Quantity': 1, 'Storage Location': 'Old Shelf'},
    );
    final undoSnap = await svc.markItemInventoried(item: qty1, container: box);
    await svc.undoItemCheckOff(undoSnap);
    expect(store.ops.last.kind, 'update');
    expect(store.ops.last.data['Storage Location'], 'Old Shelf');
    expect(store.ops.last.data['inventoried'], isFalse);

    final qty5 = InventoryItemRecord.fromMap(
      collection: 'coins',
      id: 'c5',
      data: {'Year': '1964', 'Quantity': 5},
    );
    await svc.markItemInventoried(item: qty5, container: box, foundQty: 3);
    expect(store.ops.last.data['inventoried_qty'], 3);
    final allocs = store.ops.last.data['container_allocations'] as List;
    expect(allocs.length, 1);
    expect((allocs.first as Map)['qty'], 3);

    final soldCoin = InventoryItemRecord.fromMap(
      collection: 'coins',
      id: 'c_sold',
      data: {'status': 'sold', 'Quantity': 1},
    );
    final pendingCurrency = InventoryItemRecord.fromMap(
      collection: 'currency',
      id: 'n_pend',
      data: {'transferStatus': 'pending', 'Quantity': 1},
    );
    await expectLater(
      () => svc.markItemInventoried(item: soldCoin, container: box),
      throwsStateError,
    );
    await expectLater(
      () => svc.markItemInventoried(item: pendingCurrency, container: box),
      throwsStateError,
    );

    final quickId = await svc.quickAddCurrency(
      container: box,
      year: '1957',
      denomination: '\$1',
      description: 'Silver Certificate',
    );
    await svc.voidQuickAddedItem(collection: 'currency', docId: quickId);
    expect(store.ops.last.kind, 'update');
    expect(store.ops.last.data['status'], 'voided');
    expect(store.ops.last.data['inventoried'], isFalse);
    expect(store.ops.last.data['container_id'], isNull);
    expect(store.ops.any((o) => o.kind == 'delete'), isFalse);
  });

  test('T5: Chunked <=400 moveContainer skipping sold/pending + sequential tamper-seal history', () async {
    final store = _FakeInventoryDocStore();
    final svc = PhysicalInventoryService(
      store: store,
      userDocPathProvider: () => 'users/owner@example.com',
      displayNameProvider: () => 'Safe Box Keeper',
    );
    final box = _sampleContainer(
      sealSerial: 'SEAL-000104',
      status: 'sealed',
    );

    final items = <InventoryItemRecord>[
      InventoryItemRecord.fromMap(
        collection: 'coins',
        id: 'sold_skip',
        data: {'status': 'sold', 'container_id': box.id},
      ),
      InventoryItemRecord.fromMap(
        collection: 'currency',
        id: 'pending_skip',
        data: {'transferStatus': 'pending', 'container_id': box.id},
      ),
    ];
    for (var i = 0; i < 850; i++) {
      items.add(
        InventoryItemRecord.fromMap(
          collection: 'coins',
          id: 'm_$i',
          data: {'status': 'active', 'container_id': box.id},
        ),
      );
    }

    final res = await svc.moveContainer(
      container: box,
      newStorageLocation: 'Safe Box 2',
      containerItems: items,
    );
    expect(res.updatedCount, 850);
    expect(res.skippedReadOnlyCount, 2);
    expect(res.batchCount, 3);
    expect(store.batchSizes, [400, 400, 50]);
    expect(store.batchSizes.every((s) => s <= 400), isTrue);

    expect(PhysicalInventoryService.suggestNextSealSerial([box]), 'SEAL-000105');

    final reopened = await svc.reopenContainer(container: box);
    expect(reopened.status, 'open');
    expect(reopened.sealSerial, isNull);
    expect(reopened.sealHistory.last.action, 'seal_broken_reopened');
    expect(reopened.sealHistory.last.priorSealSerial, 'SEAL-000104');

    final resealed = await svc.sealContainer(
      container: reopened,
      sealSerial: 'SEAL-000105',
      sealedByRaw: 'owner@example.com',
    );
    expect(resealed.status, 'sealed');
    expect(resealed.sealedBy, 'My Collection');
    expect(resealed.sealHistory.length, 2);
    expect(resealed.sealHistory.last.action, 'sealed');
    expect(resealed.sealHistory.last.sealSerial, 'SEAL-000105');
  });

  test('T6: Cyclic Inventory shared sanitizeCollectorHeaderLabel & demo-mode PDF block', () async {
    expect(sanitizeCollectorHeaderLabel('user@example.com'), 'My Collection');
    expect(sanitizeCollectorHeaderLabel('  '), 'My Collection');
    expect(sanitizeCollectorHeaderLabel(null), 'My Collection');
    expect(sanitizeCollectorHeaderLabel('Safe Box 1'), 'Safe Box 1');

    final box = _sampleContainer();
    await expectLater(
      () => InventoryLabelPdfService.buildSmallLabelPdf(
        container: box,
        items: const [],
        overrideBrowseDemoMode: true,
      ),
      throwsStateError,
    );
    await expectLater(
      () => InventoryLabelPdfService.buildLargeLabelPdf(
        container: box,
        items: const [],
        overrideBrowseDemoMode: true,
      ),
      throwsStateError,
    );
  });

  test('T7: 2.25x1.25 and 4x6 PDF geometry, min fonts, truncation & zero-dollar privacy default', () async {
    expect(InventoryLabelPdfService.smallLabelWidthPt, 162.0);
    expect(InventoryLabelPdfService.smallLabelHeightPt, 90.0);
    expect(InventoryLabelPdfService.largeLabelWidthPt, 288.0);
    expect(InventoryLabelPdfService.largeLabelHeightPt, 432.0);
    expect(InventoryLabelPdfService.smallCodeFontPt, greaterThanOrEqualTo(13.0));
    expect(InventoryLabelPdfService.smallLocationFontPt, greaterThanOrEqualTo(7.5));
    expect(InventoryLabelPdfService.largeCodeFontPt, greaterThanOrEqualTo(22.0));
    expect(InventoryLabelPdfService.largeRowFontPt, greaterThanOrEqualTo(9.0));

    final longBox = _sampleContainer(
      name: 'Extremely Long Vault Storage Container Description Exceeding Eighty Characters Easily For Testing Truncation Safety',
      storageLocation: 'Safe Box 1 - Very Long Shelf Location Name That Must Truncate Cleanly With Ellipsis',
      status: 'sealed',
      sealSerial: 'SEAL-000105',
      sealedAt: '2026-12-08T16:00:00Z',
    );
    final twoHundredItems = List.generate(
      200,
      (i) => InventoryItemRecord.fromMap(
        collection: 'coins',
        id: 'row_$i',
        data: {
          'Year': '1899',
          'Mint Mark': 'CC',
          'Denomination': 'Dollar',
          'Program/Series': 'Morgan Dollar',
          'cpg_retail': 950.0,
          'Quantity': 1,
          'inventoried': true,
          'inventoried_qty': 1,
          'container_id': longBox.id,
        },
      ),
    );

    final smallBytes = await InventoryLabelPdfService.buildSmallLabelPdf(
      container: longBox,
      items: twoHundredItems,
      overrideBrowseDemoMode: false,
      compressPdf: false,
    );
    final smallText = latin1.decode(smallBytes);
    expect(smallText.startsWith('%PDF'), isTrue);
    expect(
      RegExp(r'/MediaBox\s*\[\s*0(?:\.0+)?\s+0(?:\.0+)?\s+162(?:\.0+)?\s+90(?:\.0+)?\s*\]')
          .hasMatch(smallText),
      isTrue,
      reason: 'Expected 162x90 MediaBox in small PDF',
    );
    expect(smallText.contains('owner@example.com'), isFalse);

    final largeBytes = await InventoryLabelPdfService.buildLargeLabelPdf(
      container: longBox,
      items: twoHundredItems,
      collectorHeaderRaw: 'owner@example.com',
      includeValues: false,
      overrideBrowseDemoMode: false,
      compressPdf: false,
    );
    final largeText = latin1.decode(largeBytes);
    expect(largeText.startsWith('%PDF'), isTrue);
    expect(
      RegExp(r'/MediaBox\s*\[\s*0(?:\.0+)?\s+0(?:\.0+)?\s+288(?:\.0+)?\s+432(?:\.0+)?\s*\]')
          .hasMatch(largeText),
      isTrue,
      reason: 'Expected 288x432 MediaBox in large PDF',
    );
    final manifestLines = InventoryLabelPdfService.buildLargeManifestLines(
      twoHundredItems,
      includeValues: false,
    );
    expect(manifestLines.length, 17);
    expect(
      manifestLines.last,
      '+ 184 more items -- scan QR for full live list',
    );
    expect(manifestLines.any((l) => l.startsWith('17.')), isFalse);
    expect(manifestLines.any((l) => l.contains(r'$')), isFalse);

    final pdfTokens = extractPdfTextTokens(largeBytes);
    expect(pdfTokens.contains('Physical'), isTrue);
    expect(pdfTokens.contains('Inventory'), isTrue);
    expect(pdfTokens.contains('Label'), isTrue);
    expect(pdfTokens.contains('184'), isTrue);
    expect(pdfTokens.contains('more'), isTrue);
    expect(pdfTokens.contains('items'), isTrue);
    expect(pdfTokens.contains('17.'), isFalse);
    expect(largeText.contains('owner@example.com'), isFalse);
    expect(largeText.contains(r'$950'), isFalse);
    expect(pdfTokens.contains(r'$'), isFalse);
  });

  test('T8: Canonical https://numista.ai QR default vs QA preview toggle', () {
    final previewBase = Uri.parse('https://numista-vault--phys-inv-preview.web.app/?route=Inventory');
    expect(
      InventoryLabelPdfService.buildContainerQrUrl(
        'BOX-001',
        currentBaseUri: previewBase,
      ),
      'https://numista.ai/?route=Inventory&container=BOX-001',
    );
    expect(
      InventoryLabelPdfService.buildContainerQrUrl(
        'BOX-001',
        usePreviewOriginForQa: true,
        currentBaseUri: previewBase,
      ),
      'https://numista-vault--phys-inv-preview.web.app/?route=Inventory&container=BOX-001',
    );
  });

  testWidgets('T9: Single-container QR deep-link isolation & Not Found state', (tester) async {
    final store = _FakeInventoryDocStore();
    final box1 = _sampleContainer(
      id: 'BOX-001',
      code: 'BOX-001',
      name: 'Morgan Dollars Box #1',
      storageLocation: 'Safe Box 1',
      status: 'sealed',
      sealSerial: 'SEAL-000105',
    );
    final box1Item = InventoryItemRecord.fromMap(
      collection: 'coins',
      id: 'c_box1',
      data: {
        'Year': '1899',
        'Mint Mark': 'CC',
        'Program/Series': 'Morgan Dollar',
        'Quantity': 1,
        'inventoried': true,
        'inventoried_qty': 1,
        'container_id': 'BOX-001',
      },
    );
    final svc = PhysicalInventoryService(
      store: store,
      userDocPathProvider: () => 'users/owner@example.com',
      displayNameProvider: () => 'Safe Manager',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: PhysicalInventoryScreen(
          initialContainerId: 'BOX-001',
          service: svc,
          initialSingleContainerLookupForTest: SingleContainerLookupResult(
            found: true,
            container: box1,
            items: [box1Item],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('BOX-001'), findsWidgets);
    expect(find.textContaining('Morgan Dollar'), findsWidgets);
    expect(find.textContaining('Other Container Leak'), findsNothing);

    await tester.pumpWidget(
      MaterialApp(
        home: PhysicalInventoryScreen(
          initialContainerId: 'BOX-999',
          service: svc,
          initialSingleContainerLookupForTest:
              const SingleContainerLookupResult.notFoundOrNotAllowed(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Container Not Found or Not Allowed'), findsOneWidget);
    expect(find.text('Return to All Inventory'), findsOneWidget);
  });

  testWidgets('T10: 60+ typography (>=18px body, >=56px buttons), OrderedTraversalPolicy & 1.6x TextScaler zero overflow', (tester) async {
    final store = _FakeInventoryDocStore();
    final svc = PhysicalInventoryService(
      store: store,
      userDocPathProvider: () => 'users/owner@example.com',
      displayNameProvider: () => 'Safe Manager',
    );
    final box = _sampleContainer();
    final items = [
      InventoryItemRecord.fromMap(
        collection: 'coins',
        id: 't10_item',
        data: {
          'Year': '1899',
          'Mint Mark': 'CC',
          'Denomination': 'Dollar',
          'Program/Series': 'Morgan Dollar',
          'Condition': 'MS-63',
          'Quantity': 1,
          'inventoried': false,
        },
      ),
      InventoryItemRecord.fromMap(
        collection: 'coins',
        id: 't10_qty',
        data: {
          'Year': '1964',
          'Mint Mark': 'D',
          'Denomination': 'Half Dollar',
          'Program/Series': 'Kennedy Half Dollar',
          'Quantity': 5,
          'inventoried': false,
        },
      ),
    ];

    final errors = <FlutterErrorDetails>[];
    final prevOnError = FlutterError.onError;
    FlutterError.onError = (details) => errors.add(details);
    try {
      for (final width in [1440.0, 1024.0, 390.0, 360.0]) {
        await tester.binding.setSurfaceSize(Size(width, 900));
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(
                size: Size(width, 900),
                textScaler: const TextScaler.linear(1.6),
              ),
              child: PhysicalInventoryScreen(
                service: svc,
                initialContainersForTest: [box],
                initialItemsForTest: items,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byWidgetPredicate(
            (w) =>
                w is FocusTraversalGroup && w.policy is OrderedTraversalPolicy,
          ),
          findsWidgets,
        );

        final buttonFinder = find.widgetWithText(
          ElevatedButton,
          'Mark Inventoried (BOX-001)',
        );
        await tester.scrollUntilVisible(
          buttonFinder,
          250,
          scrollable: find.byType(Scrollable).first,
        );
        expect(buttonFinder, findsOneWidget);
        expect(tester.getSize(buttonFinder).height, greaterThanOrEqualTo(56.0));

        final textWidget = tester.widget<Text>(
          find.textContaining('Morgan Dollar').first,
        );
        expect(textWidget.style?.fontSize ?? 0, greaterThanOrEqualTo(18.0));
        await tester.drag(find.byType(CustomScrollView).first, const Offset(0, 1200));
        await tester.pumpAndSettle();
      }
      expect(errors, isEmpty);
    } finally {
      FlutterError.onError = prevOnError;
      await tester.binding.setSurfaceSize(null);
    }
  });

  test('T13: unmarkItem clears Storage Location alongside inventoried flags', () async {
    final fakeStore = _FakeInventoryDocStore();
    final svc = PhysicalInventoryService(
      store: fakeStore,
      userDocPathProvider: () => 'users/test_user',
    );
    final item = InventoryItemRecord.fromMap(
      collection: 'coins',
      id: 'c_unmark_1',
      data: {
        'Year': '1936',
        'Mint Mark': 'S',
        'Denomination': 'Nickel',
        'Program/Series': 'Buffalo Nickel',
        'Storage Location': 'Vault Shelf A',
        'inventoried': true,
        'container_id': 'box_1',
        'container_code': 'BOX-001',
      },
    );

    await svc.unmarkItem(item: item);
    expect(fakeStore.ops.length, 1);
    final patch = fakeStore.ops.first.data;
    expect(patch['Storage Location'], '');
    expect(patch['inventoried'], isFalse);
    expect(patch['container_id'], isNull);
    expect(patch['container_code'], isNull);
  });

  test('T14: archiveContainer & restoreContainer enforce empty+open guards via update()', () async {
    final fakeStore = _FakeInventoryDocStore();
    final svc = PhysicalInventoryService(
      store: fakeStore,
      userDocPathProvider: () => 'users/test_user',
    );
    const openBox = InventoryContainer(
      id: 'box_arch_1',
      code: 'BOX-001',
      name: 'Safe Box 1',
      type: 'Box',
      storageLocation: 'Shelf A',
      status: 'open',
    );
    const sealedBox = InventoryContainer(
      id: 'box_arch_2',
      code: 'BOX-002',
      name: 'Safe Box 2',
      type: 'Box',
      storageLocation: 'Shelf B',
      status: 'sealed',
    );

    expect(
      () => svc.archiveContainer(container: sealedBox, itemCount: 0),
      throwsStateError,
    );
    expect(
      () => svc.archiveContainer(container: openBox, itemCount: 2),
      throwsStateError,
    );

    final archived = await svc.archiveContainer(container: openBox, itemCount: 0);
    expect(archived.isArchived, isTrue);
    expect(fakeStore.ops.last.kind, 'update');
    expect(fakeStore.ops.last.data['status'], 'archived');

    final restored = await svc.restoreContainer(container: archived);
    expect(restored.isOpen, isTrue);
    expect(fakeStore.ops.last.kind, 'update');
    expect(fakeStore.ops.last.data['status'], 'open');
  });

  test('T15: Inventory sidebar entry & Home voided/sold guard exist in source', () {
    final baseLayout = File('lib/screens/base_layout.dart').readAsStringSync();
    expect(baseLayout, contains("_buildNavItem('Inventory'"));
    expect(baseLayout, contains("_NavEntry(route: 'Inventory', label: 'Inventory'"));

    final homeDash = File('lib/screens/home_dashboard.dart').readAsStringSync();
    expect(homeDash, contains('!isVoidedItem(c) && !isSoldItem(c)'));

    final physSvc = File('lib/services/physical_inventory_service.dart').readAsStringSync();
    expect(physSvc, contains(".where('code', isEqualTo: cleanId.toUpperCase())"));
  });

  testWidgets('T16: empty OPEN container renders Archive Container button (56dp+)', (tester) async {
    final fakeStore = _FakeInventoryDocStore();
    final svc = PhysicalInventoryService(store: fakeStore);
    const box = InventoryContainer(
      id: 'box_empty',
      code: 'BOX-009',
      name: 'Empty Safe Box',
      type: 'Box',
      storageLocation: 'Shelf Z',
      status: 'open',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PhysicalInventoryScreen(
          service: svc,
          initialContainersForTest: const [box],
          initialItemsForTest: const [],
        ),
      ),
    );
    await tester.pumpAndSettle();

    final archiveBtn = find.widgetWithText(OutlinedButton, 'Archive Container');
    expect(archiveBtn, findsOneWidget);
    expect(tester.getSize(archiveBtn).height, greaterThanOrEqualTo(56.0));
  });

  test('T17a (C4): InventoryContainer.fromMap preserves archived status across reload', () {
    final reloaded = InventoryContainer.fromMap('box_arch_reload', {
      'code': 'BOX-010',
      'name': 'Archive Persistence Box',
      'type': 'Box',
      'storage_location': 'Shelf A',
      'status': 'archived',
    });
    expect(reloaded.status, 'archived');
    expect(reloaded.isArchived, isTrue);
    expect(reloaded.isOpen, isFalse);
    expect(reloaded.isSealed, isFalse);
  });

  testWidgets('T17b (C4): Archiving shows Show Archived (N) and Restore Container restores OPEN',
      (tester) async {
    final fakeStore = _FakeInventoryDocStore();
    final svc = PhysicalInventoryService(
      store: fakeStore,
      userDocPathProvider: () => 'users/test_user',
    );
    const box = InventoryContainer(
      id: 'box_c4_ui',
      code: 'BOX-001',
      name: 'Safe Box 1',
      type: 'Box',
      storageLocation: 'Shelf A',
      status: 'open',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PhysicalInventoryScreen(
          service: svc,
          initialContainersForTest: const [box],
          initialItemsForTest: const [],
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Archive empty container BOX-001
    final archFinder = find.widgetWithText(OutlinedButton, 'Archive Container');
    await tester.ensureVisible(archFinder);
    await tester.tap(archFinder);
    await tester.pumpAndSettle();
    expect(fakeStore.ops.last.kind, 'update');
    expect(fakeStore.ops.last.data['status'], 'archived');

    // Visible "Show Archived (1)" button appears directly in the container bar
    final showArchivedBtn =
        find.widgetWithText(OutlinedButton, 'Show Archived (1)');
    expect(showArchivedBtn, findsOneWidget);

    await tester.ensureVisible(showArchivedBtn);
    await tester.tap(showArchivedBtn);
    await tester.pumpAndSettle();

    // Archived container lists with explicit "Restore Container" button
    final restoreBtn = find.widgetWithText(OutlinedButton, 'Restore Container');
    expect(restoreBtn, findsOneWidget);

    await tester.tap(restoreBtn);
    await tester.pumpAndSettle();
    expect(fakeStore.ops.last.kind, 'update');
    expect(fakeStore.ops.last.data['status'], 'open');
  });

  test('T18 (C6): 4x6 label strips collector displayName and sealedBy PII', () async {
    final container = _sampleContainer(
      id: 'doc_c6_001',
      code: 'BOX-SEAL-1',
      name: 'Safe Box 1',
      status: 'sealed',
      sealSerial: 'SEAL-777',
      sealedAt: '2026-12-10T15:00:00Z',
      sealedBy: 'Grok Bot (Testing)',
    );
    final bytes = await InventoryLabelPdfService.buildLargeLabelPdf(
      container: container,
      items: const [],
      collectorHeaderRaw: 'Grok Bot (Testing)',
      overrideBrowseDemoMode: false,
      compressPdf: false,
    );
    final rawPdf = latin1.decode(bytes);
    expect(rawPdf.contains('Grok'), isFalse);
    expect(rawPdf.contains('Testing'), isFalse);
    expect(rawPdf.contains('By:'), isFalse);
    expect(rawPdf.contains('@'), isFalse);
    final pdfTokens = RegExp(r'\(([^()\\]*)\)')
        .allMatches(rawPdf)
        .map((m) => m.group(1)!)
        .join(' ');
    expect(pdfTokens, contains('Physical'));
    expect(pdfTokens, contains('Inventory'));
    expect(pdfTokens, contains('Label'));
    expect(
      InventoryLabelPdfService.buildContainerQrUrl(container.id),
      'https://numista.ai/?route=Inventory&container=doc_c6_001',
    );
  });

  List<InventoryItemRecord> buildLittleton12CoinTestFixture() {
    InventoryItemRecord coin(
      String id,
      String itemNo,
      String year,
      String mint,
      String grade,
    ) {
      return InventoryItemRecord.fromMap(
        collection: 'coins',
        id: id,
        data: {
          'Retailer Item No.': itemNo,
          'Year': year,
          'Mint Mark': mint,
          'Denomination': 'Dollar',
          'Program/Series': 'Morgan Dollar',
          'Condition': grade,
          'Quantity': 1,
          'inventoried': true,
          'inventoried_qty': 1,
          'container_id': 'BOX-012',
          'container_code': 'BOX-012',
        },
      );
    }

    // Intentionally unordered to prove natural sorting (ST78, ST609, ST639, ST646A)
    return [
      coin('c10', 'ST646A', '1884', 'CC', 'BU'),
      coin('c4', 'ST609', '1880', 'S', 'BU'),
      coin('c12', 'ST639', '1887', 'none', 'MS60'),
      coin('c2', 'ST78', '1884', 'O', 'BU'),
      coin('c7', 'ST646A', '1882', 'CC', 'BU'),
      coin('c11', 'ST639', '1885', '', 'MS60'),
      coin('c1', 'ST78', '1883', 'O', 'BU'),
      coin('c5', 'ST609', '1881', 'S', 'BU'),
      coin('c9', 'ST639', '1886', 'NMM', 'MS60'),
      coin('c3', 'ST78', '1885', 'O', 'BU'),
      coin('c6', 'ST609', '1882', 'S', 'BU'),
      coin('c8', 'ST646A', '1883', 'CC', 'BU'),
    ];
  }

  test('T19: 12-coin Littleton grouping, natural sort & strictly blank MM on ST639', () {
    final items = buildLittleton12CoinTestFixture();
    final groups = InventoryLabelPdfService.groupItemsByRetailerSet(items);

    expect(groups.map((g) => g.code).toList(), [
      'ST78',
      'ST609',
      'ST639',
      'ST646A',
    ]);
    expect(groups.map((g) => g.heading).toList(), [
      'ST78: 1883-1885 O Morgan Dollar Set (3 coins)',
      'ST609: 1880-1882 S Morgan Dollar Set (3 coins)',
      'ST639: 1885-1887 Morgan Dollar Set (3 coins)',
      'ST646A: 1882-1884 CC Morgan Dollar Set (3 coins)',
    ]);

    final st639 = groups.firstWhere((g) => g.code == 'ST639');
    expect(st639.rows.map((r) => r.year).toList(), ['1885', '1886', '1887']);
    for (final r in st639.rows) {
      expect(r.mintMark, '');
      expect(r.grade, 'MS60');
      expect(r.denomination, 'Morgan Dollar');
      expect(r.qty, 1);
    }
  });

  test('T20: 12-coin 4x6 header metadata, Year range, Denoms & zero PII', () async {
    final items = buildLittleton12CoinTestFixture();
    final box = _sampleContainer(
      id: 'BOX-012',
      code: 'BOX-012',
      name: 'Morgan Sets Box 1',
      storageLocation: 'Vault Shelf C',
      status: 'sealed',
      sealSerial: 'SEAL-000120',
      sealedAt: '2026-12-10T15:30:00Z',
    );
    expect(InventoryLabelPdfService.needsContentsSheet(items), isFalse);

    final bytes = await InventoryLabelPdfService.buildLargeLabelPdf(
      container: box,
      items: items,
      collectorHeaderRaw: 'Test Collector PII',
      includeValues: false,
      overrideBrowseDemoMode: false,
      compressPdf: false,
    );
    final rawPdf = latin1.decode(bytes);
    final tokens = extractPdfTextTokens(bytes);
    expect(
      RegExp(r'/MediaBox\s*\[\s*0(?:\.0+)?\s+0(?:\.0+)?\s+288(?:\.0+)?\s+432(?:\.0+)?\s*\]')
          .hasMatch(rawPdf),
      isTrue,
    );
    expect(tokens, contains('BOX-012'));
    expect(tokens, contains('Morgan Sets Box 1'));
    expect(tokens, contains('Vault Shelf C'));
    expect(tokens, contains('SEAL-000120'));
    expect(tokens, contains('Sealed: 2026-12-10'));
    expect(tokens, contains('Total: 12 coins | Years 1880-1887'));
    expect(tokens, contains('Denoms: Morgan Dollar'));
    expect(tokens, contains('ST78: 1883-1885 O Morgan Dollar Set (3 coins)'));
    expect(tokens, contains('ST639: 1885-1887 Morgan Dollar Set (3 coins)'));
    expect(tokens, contains('ST646A: 1882-1884 CC Morgan Dollar Set (3 coins)'));
    expect(rawPdf.contains('Collector'), isFalse);
    expect(tokens.contains('By:'), isFalse);
    expect(tokens.contains('Full list on contents sheet'), isFalse);
  });

  test('T21: 4x6 overflow triggers "Full list on contents sheet" banner on 1 page', () async {
    final manyItems = List.generate(
      22,
      (i) => InventoryItemRecord.fromMap(
        collection: 'coins',
        id: 'over_$i',
        data: {
          'Retailer Item No.': 'ST${100 + (i ~/ 5)}',
          'Year': '${1880 + (i % 8)}',
          'Mint Mark': 'S',
          'Denomination': 'Dollar',
          'Program/Series': 'Morgan Dollar',
          'Condition': 'MS62',
          'Quantity': 1,
        },
      ),
    );
    expect(InventoryLabelPdfService.needsContentsSheet(manyItems), isTrue);

    final box = _sampleContainer(
      id: 'BOX-OVER',
      code: 'BOX-OVER',
      name: 'Overflow Box',
      status: 'sealed',
      sealSerial: 'SEAL-000999',
      sealedAt: '2026-12-10T16:00:00Z',
    );
    final bytes = await InventoryLabelPdfService.buildLargeLabelPdf(
      container: box,
      items: manyItems,
      overrideBrowseDemoMode: false,
      compressPdf: false,
    );
    final rawPdf = latin1.decode(bytes);
    final tokens = extractPdfTextTokens(bytes);
    expect(
      RegExp(r'/Type\s*/Pages\b[^]*?/Count\s+1\b').hasMatch(rawPdf),
      isTrue,
    );
    expect(tokens, contains('Full list on contents sheet'));
  });

  test('T22: 8.5x11 Letter Contents Sheet (11.5pt body, signature line, zero PII, multi-page)', () async {
    final items12 = buildLittleton12CoinTestFixture();
    final box12 = _sampleContainer(
      id: 'BOX-012',
      code: 'BOX-012',
      name: 'Morgan Sets Box 1',
      storageLocation: 'Vault Shelf C',
      status: 'sealed',
      sealSerial: 'SEAL-000120',
      sealedAt: '2026-12-10T15:30:00Z',
    );
    final bytes12 = await InventoryLabelPdfService.buildContentsSheetPdf(
      container: box12,
      items: items12,
      overrideBrowseDemoMode: false,
      compressPdf: false,
    );
    final raw12 = latin1.decode(bytes12);
    final tokens12 = extractPdfTextTokens(bytes12);
    expect(
      RegExp(r'/MediaBox\s*\[\s*0(?:\.0+)?\s+0(?:\.0+)?\s+612(?:\.0+)?\s+792(?:\.0+)?\s*\]')
          .hasMatch(raw12),
      isTrue,
    );
    expect(tokens12, contains('Physical Inventory Contents Sheet'));
    expect(raw12, contains('11.5 Tf'));
    expect(raw12, contains('12.5 Tf'));
    expect(tokens12, contains('Verified By (Signature):'));
    expect(tokens12, contains('Date:'));
    expect(tokens12, contains('Total: 12 coins | Years 1880-1887'));
    expect(
      tokens12,
      contains('Physical Inventory Contents Sheet | BOX-012 | Scan QR for live container'),
    );
    expect(
      InventoryLabelPdfService.buildContainerQrUrl(box12.id),
      'https://numista.ai/?route=Inventory&container=BOX-012',
    );

    // Multi-page overflow test (45 items)
    final items45 = List.generate(
      45,
      (i) => InventoryItemRecord.fromMap(
        collection: 'coins',
        id: 'sheet_$i',
        data: {
          'Retailer Item No.': 'ST${200 + (i ~/ 5)}',
          'Year': '${1880 + (i % 10)}',
          'Mint Mark': 'O',
          'Denomination': 'Dollar',
          'Program/Series': 'Morgan Dollar',
          'Condition': 'MS63',
          'Quantity': 1,
        },
      ),
    );
    final bytes45 = await InventoryLabelPdfService.buildContentsSheetPdf(
      container: box12,
      items: items45,
      overrideBrowseDemoMode: false,
      compressPdf: false,
    );
    final raw45 = latin1.decode(bytes45);
    final countMatch = RegExp(r'/Type\s*/Pages\b[^]*?/Count\s+(\d+)').firstMatch(raw45)!;
    expect(int.parse(countMatch.group(1)!), greaterThanOrEqualTo(2));
  });

  test('T23: Retailer Item No. & #ST-78 normalized search in Inventory & MyCollection', () {
    final items = buildLittleton12CoinTestFixture();
    final st78Hits = InventorySearchParser.filterAndSort(items, query: 'ST78');
    expect(st78Hits.length, 3);
    expect(st78Hits.every((i) => i.retailerItemNo == 'ST78'), isTrue);

    final hashHyphenHits =
        InventorySearchParser.filterAndSort(items, query: '#st-78');
    expect(hashHyphenHits.length, 3);

    final sampleMap = items.firstWhere((i) => i.retailerItemNo == 'ST646A').data;
    expect(MyCollectionScreen.matchesCollectionSearchQuery(sampleMap, 'st646a'), isTrue);
    expect(MyCollectionScreen.matchesCollectionSearchQuery(sampleMap, '#ST-646A'), isTrue);
    expect(MyCollectionScreen.matchesCollectionSearchQuery(sampleMap, 'ST999'), isFalse);
  });

  test('T24: bulkAddItemsToContainer chunks <=400 .update() ops, enforces open guard & Undo', () async {
    final store = _FakeInventoryDocStore();
    final svc = PhysicalInventoryService(
      store: store,
      userDocPathProvider: () => 'users/test_user',
    );
    final sealedBox = _sampleContainer(id: 'box_s', status: 'sealed');
    final openBox = _sampleContainer(
      id: 'box_o',
      code: 'BOX-OPEN',
      name: 'Open Set Box',
      storageLocation: 'Vault Shelf C',
      status: 'open',
    );

    final batchItems = <InventoryItemRecord>[
      InventoryItemRecord.fromMap(
        collection: 'coins',
        id: 'sold_skip',
        data: {'status': 'sold', 'Year': '1880', 'Quantity': 1},
      ),
      InventoryItemRecord.fromMap(
        collection: 'coins',
        id: 'void_skip',
        data: {'status': 'voided', 'Year': '1881', 'Quantity': 1},
      ),
      for (var i = 0; i < 448; i++)
        InventoryItemRecord.fromMap(
          collection: 'coins',
          id: 'coin_$i',
          data: {
            'Retailer Item No.': 'ST78',
            'Year': '1883',
            'Mint Mark': 'O',
            'Quantity': 1,
          },
        ),
    ];

    await expectLater(
      () => svc.bulkAddItemsToContainer(items: batchItems, container: sealedBox),
      throwsStateError,
    );

    final res = await svc.bulkAddItemsToContainer(
      items: batchItems,
      container: openBox,
    );
    expect(res.updatedCount, 448);
    expect(res.skippedReadOnlyCount, 1);
    expect(res.skippedVoidedCount, 1);
    expect(res.batchCount, 2);
    expect(store.batchSizes, [400, 48]);
    expect(store.ops.every((o) => o.kind == 'batch_update'), isTrue);

    await svc.undoBulkAddToContainer(res.undoSnapshots);
    expect(store.batchSizes, [400, 48, 400, 48]);
  });

  testWidgets('T25: Inventory & PickBoxToAddDialog multi-select at 360px / 1.6x TextScaler', (tester) async {
    final store = _FakeInventoryDocStore();
    final svc = PhysicalInventoryService(
      store: store,
      userDocPathProvider: () => 'users/test_user',
    );
    final openBox = _sampleContainer(
      id: 'BOX-012',
      code: 'BOX-012',
      name: 'Morgan Sets Box 1',
      storageLocation: 'Vault Shelf C',
      status: 'open',
    );
    final stItems = buildLittleton12CoinTestFixture()
        .map(
          (i) => InventoryItemRecord.fromMap(
            collection: i.collection,
            id: i.id,
            data: Map<String, dynamic>.from(i.data)
              ..['inventoried'] = false
              ..['inventoried_qty'] = 0
              ..['container_id'] = null
              ..['container_code'] = null,
          ),
        )
        .toList();

    for (final width in [1440.0, 1024.0, 390.0, 360.0]) {
      await tester.binding.setSurfaceSize(Size(width, 900));
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              size: Size(width, 900),
              textScaler: const TextScaler.linear(1.6),
            ),
            child: PhysicalInventoryScreen(
              service: svc,
              initialContainersForTest: [openBox],
              initialItemsForTest: stItems,
              overrideBrowseDemoModeForTest: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'Overflow at width $width');
    }

    await tester.binding.setSurfaceSize(const Size(1280, 900));
    await tester.pumpWidget(
      MaterialApp(
        home: PhysicalInventoryScreen(
          service: svc,
          initialContainersForTest: [openBox],
          initialItemsForTest: stItems,
          overrideBrowseDemoModeForTest: false,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Filter to ST78 -> Select All Matching (3) -> Add to Box (3)
    await tester.enterText(find.byType(TextField).first, 'ST78');
    await tester.pumpAndSettle();

    final selAllBtn = find.widgetWithText(OutlinedButton, 'Select All Matching (3)');
    expect(selAllBtn, findsOneWidget);
    expect(tester.getSize(selAllBtn).height, greaterThanOrEqualTo(56.0));
    await tester.ensureVisible(selAllBtn);
    await tester.tap(selAllBtn);
    await tester.pumpAndSettle();

    final addToBoxBtn = find.widgetWithText(ElevatedButton, 'Add to Box (3)');
    expect(addToBoxBtn, findsOneWidget);
    await tester.ensureVisible(addToBoxBtn);
    await tester.tap(addToBoxBtn);
    await tester.pumpAndSettle();

    expect(store.ops.where((o) => o.kind == 'batch_update').length, 3);

    // Verify reusable PickBoxToAddDialog renders open box cleanly at 360px / 1.6x
    await tester.binding.setSurfaceSize(const Size(360, 800));
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(360, 800),
            textScaler: TextScaler.linear(1.6),
          ),
          child: Scaffold(
            body: PickBoxToAddDialog(
              itemCount: 3,
              initialOpenContainersForTest: [openBox],
              service: svc,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('BOX-012 · Morgan Sets Box 1 (Vault Shelf C)'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.binding.setSurfaceSize(null);
  });

  test('T27 (Fix A): Reopened unsealed container omits Sealed date on 4x6 and Contents Sheet', () async {
    final items = buildLittleton12CoinTestFixture();
    final reopenedBox = _sampleContainer(
      id: 'box_reopened',
      code: 'BOX-REOPEN',
      name: 'Reopened Box',
      storageLocation: 'Shelf A',
      status: 'open',
      sealSerial: null,
      sealedAt: '2026-12-10T12:00:00Z', // stale historical date retained by reopenContainer
    );
    final sealedBox = reopenedBox.copyWith(
      status: 'sealed',
      sealSerial: 'SEAL-000555',
    );

    final openLabelBytes = await InventoryLabelPdfService.buildLargeLabelPdf(
      container: reopenedBox,
      items: items,
      overrideBrowseDemoMode: false,
      compressPdf: false,
    );
    final openLabelTokens = extractPdfTextTokens(openLabelBytes);
    expect(openLabelTokens, contains('TAMPER SEAL: UNSEALED'));
    expect(openLabelTokens, contains('Status: OPEN'));
    expect(openLabelTokens.contains('Sealed:'), isFalse);
    expect(openLabelTokens.contains('2026-12-10'), isFalse);

    final openSheetBytes = await InventoryLabelPdfService.buildContentsSheetPdf(
      container: reopenedBox,
      items: items,
      overrideBrowseDemoMode: false,
      compressPdf: false,
    );
    final openSheetTokens = extractPdfTextTokens(openSheetBytes);
    expect(openSheetTokens, contains('TAMPER SEAL: UNSEALED | Status: OPEN'));
    expect(openSheetTokens.contains('Sealed:'), isFalse);

    final sealedLabelTokens = extractPdfTextTokens(
      await InventoryLabelPdfService.buildLargeLabelPdf(
        container: sealedBox,
        items: items,
        overrideBrowseDemoMode: false,
        compressPdf: false,
      ),
    );
    expect(sealedLabelTokens, contains('TAMPER SEAL: SEAL-000555'));
    expect(sealedLabelTokens, contains('Sealed: 2026-12-10'));
  });

  test('T28 (Fix B): Long container codes render without mid-code cutoff and >=12pt bold', () async {
    final long16 = _sampleContainer(
      id: 'box_ft',
      code: 'FT-TEST-BOX-SEAL',
      name: 'FT-TEST seal box',
      storageLocation: 'Shelf B',
      status: 'open',
    );
    final long26 = _sampleContainer(
      id: 'box_long26',
      code: 'VAULT-BOX-MORGAN-SETS-2026',
      name: 'Vault Morgan Box',
      storageLocation: 'Shelf C',
      status: 'open',
    );

    expect(InventoryLabelPdfService.largeCodeFontSizeForLength(16), 15.5);
    expect(InventoryLabelPdfService.largeCodeFontSizeForLength(26), 13.0);
    expect(InventoryLabelPdfService.largeCodeFontSizeForLength(36), 12.0);

    final bytes16 = await InventoryLabelPdfService.buildLargeLabelPdf(
      container: long16,
      items: const [],
      overrideBrowseDemoMode: false,
      compressPdf: false,
    );
    final pdf16 = latin1.decode(bytes16);
    final tokens16 = extractPdfTextTokens(bytes16);
    expect(tokens16, contains('FT-TEST-BOX-SEAL'));
    expect(pdf16, contains('15.5 Tf'));
    expect(tokens16.contains('FT-TEST-BOX-...'), isFalse);

    final bytes26 = await InventoryLabelPdfService.buildLargeLabelPdf(
      container: long26,
      items: const [],
      overrideBrowseDemoMode: false,
      compressPdf: false,
    );
    final pdf26 = latin1.decode(bytes26);
    final tokens26 = extractPdfTextTokens(bytes26);
    expect(pdf26, contains('13 Tf'));
    expect(
      tokens26.replaceAll(RegExp(r'\s+'), ''),
      contains('VAULT-BOX-MORGAN-SETS-2026'),
    );
  });

  test('T30 (P28 Fix 1): bulkAdd & markItemInventoried preserve prior location and restore it on unmark', () async {
    final store = _FakeInventoryDocStore();
    final svc = PhysicalInventoryService(
      store: store,
      userDocPathProvider: () => 'users/test_user',
    );
    final boxA = _sampleContainer(
      id: 'box_a',
      code: 'BOX-A',
      name: 'Box A',
      storageLocation: 'Temp Inventory Desk',
      status: 'open',
    );
    final boxB = _sampleContainer(
      id: 'box_b',
      code: 'BOX-B',
      name: 'Box B',
      storageLocation: 'Safe Shelf B',
      status: 'open',
    );

    final coinVault = InventoryItemRecord.fromMap(
      collection: 'coins',
      id: 'coin_loc_1',
      data: {
        'Year': '1921',
        'Mint Mark': 'D',
        'Denomination': 'Morgan Dollar',
        'Storage Location': 'Vault Shelf A',
        'Quantity': 1,
      },
    );
    final coinRack = InventoryItemRecord.fromMap(
      collection: 'coins',
      id: 'coin_loc_2',
      data: {
        'Year': '1922',
        'Mint Mark': 'S',
        'Denomination': 'Peace Dollar',
        'Storage Location': 'B1/P/1/1',
        'Quantity': 1,
      },
    );

    // 1. Bulk add saves prior_storage_location on first container assignment
    final bulkRes = await svc.bulkAddItemsToContainer(
      items: [coinVault, coinRack],
      container: boxA,
    );
    expect(bulkRes.updatedCount, 2);
    expect(store.ops[0].data['Storage Location'], 'Temp Inventory Desk');
    expect(store.ops[0].data['prior_storage_location'], 'Vault Shelf A');
    expect(store.ops[1].data['prior_storage_location'], 'B1/P/1/1');

    // Simulate updated Firestore state in BOX-A, then move/mark into BOX-B:
    // original prior_storage_location must NOT be overwritten by BOX-A location.
    final coinInBoxA = InventoryItemRecord.fromMap(
      collection: 'coins',
      id: 'coin_loc_1',
      data: {
        ...coinVault.data,
        'Storage Location': 'Temp Inventory Desk',
        'prior_storage_location': 'Vault Shelf A',
        'container_id': 'box_a',
        'container_code': 'BOX-A',
        'inventoried': true,
        'inventoried_qty': 1,
      },
    );
    final markSnap = await svc.markItemInventoried(
      item: coinInBoxA,
      container: boxB,
    );
    expect(store.ops.last.data['Storage Location'], 'Safe Shelf B');
    expect(store.ops.last.data.containsKey('prior_storage_location'), isFalse);

    // 2. Unmark restores pre-box Storage Location and clears prior_storage_location
    final coinInBoxB = InventoryItemRecord.fromMap(
      collection: 'coins',
      id: 'coin_loc_1',
      data: {
        ...coinInBoxA.data,
        'Storage Location': 'Safe Shelf B',
        'container_id': 'box_b',
        'container_code': 'BOX-B',
      },
    );
    await svc.unmarkItem(item: coinInBoxB);
    expect(store.ops.last.data['Storage Location'], 'Vault Shelf A');
    expect(store.ops.last.data['prior_storage_location'], isNull);
    expect(store.ops.last.data['container_id'], isNull);

    // 3. Single mark + undo preserves & restores exact snapshot
    await svc.undoItemCheckOff(markSnap);
    expect(store.ops.last.data['Storage Location'], 'Temp Inventory Desk');
    expect(store.ops.last.data['prior_storage_location'], 'Vault Shelf A');

    // 4. Bulk undo restores original Storage Location and null prior_storage_location
    await svc.undoBulkAddToContainer(bulkRes.undoSnapshots);
    expect(store.ops.last.data['Storage Location'], 'B1/P/1/1');
    expect(store.ops.last.data['prior_storage_location'], isNull);
  });

  test('T31 (P28 Fix 1): 4x6 formatLabelYear prevents 19... truncation & Contents Sheet keeps Date single-line', () async {
    expect(InventoryLabelPdfService.formatLabelYear(1914.0), '1914');
    expect(InventoryLabelPdfService.formatLabelYear('1914.0'), '1914');
    expect(
      InventoryLabelPdfService.formatLabelYear('1909-1958', compactFor4x6: true),
      '1909-58',
    );

    final box = _sampleContainer(
      id: 'box_yrs',
      code: 'FT-TEST-BOX-SEAL',
      name: 'Year Check Box',
      storageLocation: 'Shelf D',
      status: 'sealed',
      sealSerial: 'SEAL-000900',
      sealedAt: '2026-12-10T15:00:00Z',
    );
    final yrItems = [
      InventoryItemRecord.fromMap(
        collection: 'coins',
        id: 'yr_float',
        data: {
          'Year': 1914.0,
          'Mint Mark': 'D',
          'Denomination': 'Indian Head Gold Five Dollar',
          'Condition': 'AU-58',
          'Quantity': 1,
        },
      ),
      InventoryItemRecord.fromMap(
        collection: 'coins',
        id: 'yr_range',
        data: {
          'Year': '1909-1958',
          'Mint Mark': '',
          'Denomination': 'Lincoln Cent (Wheat Reverse)',
          'Condition': 'Circulated',
          'Quantity': 1,
        },
      ),
    ];

    final bytes4x6 = await InventoryLabelPdfService.buildLargeLabelPdf(
      container: box,
      items: yrItems,
      overrideBrowseDemoMode: false,
      compressPdf: false,
    );
    final tokens4x6 = extractPdfTextTokens(bytes4x6);
    expect(tokens4x6, contains('1914'));
    expect(tokens4x6, contains('1909-58'));
    expect(tokens4x6, isNot(contains('19...')));

    final sheetBytes = await InventoryLabelPdfService.buildContentsSheetPdf(
      container: box,
      items: yrItems,
      overrideBrowseDemoMode: false,
      compressPdf: false,
    );
    final sheetTokens = extractPdfTextTokens(sheetBytes);
    expect(sheetTokens, contains('Verified By (Signature):'));
    expect(sheetTokens, contains('Date:'));
  });

  test('T32 (CSP Print Fix): firebase.json CSP frame-src allows blob: without altering other directives', () {
    final raw = File('firebase.json').readAsStringSync();
    final parsed = jsonDecode(raw) as Map<String, dynamic>;
    final headersList =
        (parsed['hosting'] as Map<String, dynamic>)['headers'] as List<dynamic>;
    final catchAll = headersList
        .cast<Map<String, dynamic>>()
        .firstWhere((entry) => entry['source'] == '**');
    final cspHeader = (catchAll['headers'] as List<dynamic>)
        .cast<Map<String, dynamic>>()
        .firstWhere((h) => h['key'] == 'Content-Security-Policy')['value']
        as String;

    final directives = <String, String>{};
    for (final part in cspHeader.split(';')) {
      final trimmed = part.trim();
      if (trimmed.isEmpty) continue;
      final spaceIdx = trimmed.indexOf(' ');
      expect(spaceIdx, greaterThan(0));
      directives[trimmed.substring(0, spaceIdx)] =
          trimmed.substring(spaceIdx + 1).trim();
    }

    expect(
      directives['frame-src'],
      "'self' blob: https://apis.google.com https://accounts.google.com "
      'https://*.google.com https://*.firebaseapp.com https://*.run.app',
    );
    final frameTokens = directives['frame-src']!
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .toList();
    expect(frameTokens, isNot(contains('*')));
    expect(frameTokens, containsAll(["'self'", 'blob:']));
    expect(directives.keys, [
      'default-src',
      'script-src',
      'worker-src',
      'style-src',
      'font-src',
      'img-src',
      'connect-src',
      'frame-src',
    ]);
  });
}
