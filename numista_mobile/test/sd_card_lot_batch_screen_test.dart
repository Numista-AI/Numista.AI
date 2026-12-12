import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:numista_ai/screens/currency_collection_screen.dart';
import 'package:numista_ai/screens/sd_card_lot_batch_screen.dart';
import 'package:numista_ai/services/http_auth_client.dart';
import 'package:numista_ai/services/sd_lot_batch_service.dart';
import 'package:numista_ai/services/signed_photo_url_service.dart';
import 'package:numista_ai/utils/sd_folder_picker.dart';
import 'package:numista_ai/widgets/signed_storage_image.dart';

// Valid 1x1 transparent PNG base64 for synthetic data:image visual-compare test
const String _kTinyPngDataUri =
    'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=';

void main() {
  setUp(() {
    HttpAuthClient.tokenProviderOverride = () async => 'test-jwt';
    SdLotBatchService.retryDelayOverride = (_) async {};
  });

  tearDown(() {
    HttpAuthClient.httpClientOverride = null;
    HttpAuthClient.tokenProviderOverride = null;
    SdFolderPicker.pickFolderOverride = null;
    SdFolderPicker.pickIndividualOverride = null;
    SdLotBatchService.downloadOverride = null;
  });

  testWidgets('Step 1 renders Resume Unfinished Batches and >300-photo split chooser without overflow at 390x844',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    SdFolderPicker.pickFolderOverride = () async => List.generate(
          305,
          (i) => SdPickedPhoto(
            relativePath: 'DCIM/100CANON/IMG_${(i + 1).toString().padLeft(4, '0')}.JPG',
            basename: 'IMG_${(i + 1).toString().padLeft(4, '0')}.JPG',
            sizeBytes: 100,
            readBytes: () async => Uint8List.fromList([1, 2, 3]),
          ),
        );

    final service = SdLotBatchService(baseUrl: 'https://api.example.test');
    await tester.pumpWidget(
      MaterialApp(
        home: SdCardLotBatchScreen(
          service: service,
          initialStep: 0,
          initialQuota: const SdDailyQuota(
            uploadLimit: 50,
            uploadRemaining: 50,
            detectLimit: 25,
            detectRemaining: 25,
            extractLimit: 25,
            extractRemaining: 25,
          ),
          initialRecentBatches: const [
            SdBatchSummary(
              batchId: 'sdb_20261211_11111111',
              sessionLabel: 'Dining Room Card 1',
              status: 'reviewing_lots',
              expectedPhotoCount: 12,
              uploadedPhotoCount: 12,
              lotCount: 4,
              extractedItemCount: 0,
              committedItemCount: 0,
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Continue Unfinished SD Card Upload'), findsOneWidget);
    expect(find.text('Dining Room Card 1'), findsOneWidget);
    expect(find.textContaining('Numista'), findsNothing);

    final pickBtn = find.byKey(const Key('sd_pick_folder_btn'));
    await tester.ensureVisible(pickBtn);
    await tester.pumpAndSettle();
    await tester.tap(pickBtn);
    await tester.pumpAndSettle();

    expect(find.textContaining('305 photos (300 max per batch)'), findsOneWidget);
    expect(find.textContaining('25 photos remaining today'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Step 2 Check Your Lot Groups supports 6/9 1-tap fix, merge_lots, Hide/Restore, Undo & review filter',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final actionsSent = <String>[];
    HttpAuthClient.httpClientOverride = MockClient((req) async {
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      actionsSent.add(body['action'].toString());
      return http.Response(
        jsonEncode({
          'lots': [
            {
              'lot_doc_id': 'lot_a',
              'sort_order': 0,
              'first_seq_index': 0,
              'lot_number': '6',
              'photo_seqs': [0, 1],
              'source_filenames': ['IMG_0001.JPG', 'IMG_0002.JPG'],
              'anchor_seq': 0,
              'needs_boundary_review': false,
              'sequence_warnings': [],
            },
          ],
          'dropped_photos': [
            {'seq_index': 2, 'source_filename': 'IMG_0003.JPG'},
          ],
          'can_undo': true,
          'invalidated_lot_ids': ['lot_a'],
        }),
        200,
      );
    });

    final initialLots = [
      const SdLotGroup(
        lotDocId: 'lot_4',
        sortOrder: 0,
        firstSeqIndex: 0,
        lotNumber: '4',
        photoSeqs: [0],
        sourceFilenames: ['IMG_0001.JPG'],
        anchorSeq: 0,
        needsBoundaryReview: false,
        sequenceWarnings: [],
      ),
      const SdLotGroup(
        lotDocId: 'lot_9',
        sortOrder: 1,
        firstSeqIndex: 1,
        lotNumber: '9',
        photoSeqs: [1, 2],
        sourceFilenames: ['IMG_0002.JPG', 'IMG_0003.JPG'],
        anchorSeq: 1,
        needsBoundaryReview: true,
        sequenceWarnings: ['possible_upside_down_6_or_9'],
        suggestedLotNumber: '6',
      ),
      const SdLotGroup(
        lotDocId: 'lot_4_dup',
        sortOrder: 2,
        firstSeqIndex: 3,
        lotNumber: '4',
        photoSeqs: [3],
        sourceFilenames: ['IMG_0004.JPG'],
        anchorSeq: 3,
        needsBoundaryReview: true,
        sequenceWarnings: ['non_adjacent_duplicate_lot'],
      ),
    ];

    final service = SdLotBatchService(baseUrl: 'https://api.example.test');
    await tester.pumpWidget(
      MaterialApp(
        home: SdCardLotBatchScreen(
          service: service,
          initialStep: 1,
          initialBatchId: 'sdb_20261211_22222222',
          initialLots: initialLots,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Filter toggle shows only 2 needing review
    expect(find.text('Show only 2 needing review'), findsOneWidget);
    expect(find.text('Change 9 → 6'), findsOneWidget);
    // Scroll to virtualized 3rd Lot card to verify Merge with Lot 4 button
    await tester.scrollUntilVisible(
      find.text('Merge with Lot 4'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Merge with Lot 4'), findsOneWidget);

    // Scroll back up and tap 1-tap Change 9 -> 6
    await tester.scrollUntilVisible(
      find.byKey(const Key('sd_fix_69_lot_9')),
      -250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('sd_fix_69_lot_9')));
    await tester.pumpAndSettle();
    expect(actionsSent, contains('rename_lot'));
    expect(find.text('Hidden Photos (1) — Tap to Restore'), findsOneWidget);

    // Tap Undo Last Change
    await tester.tap(find.byKey(const Key('sd_undo_lots_btn')));
    await tester.pumpAndSettle();
    expect(actionsSent, contains('undo'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Step 3 & Step 4 render 4a/4b/4c, duplicate visual compare (gs:// + data:image), CSV/JSON & Save cleanly',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    String? exportedFile;
    SdLotBatchService.downloadOverride = (_, fname, _) => exportedFile = fname;

    HttpAuthClient.httpClientOverride = MockClient((req) async {
      if (req.url.path.endsWith('/export')) {
        return http.Response('Session Label,Lot Number\nTest,4\n', 200);
      }
      if (req.url.path.endsWith('/commit')) {
        return http.Response(
          jsonEncode({
            'committed_count': 3,
            'already_committed_count': 0,
            'committed_doc_ids': ['i1', 'i2', 'i3'],
            'collections_written': {'coins': 1, 'currency': 1, 'world_items': 1},
            'duplicate_flagged_count': 1,
            'locked_overflow_count': 0,
          }),
          200,
        );
      }
      if (req.method == 'PATCH') {
        return http.Response(
          jsonEncode({
            'item': {
              'id': 'i1',
              'sd_batch_id': 'sdb_20261211_33333333',
              'lot_doc_id': 'lot_4',
              'lot_number': '4',
              'lot_sub_item': 'a',
              'lot_item_id': '4a',
              'source_filenames': ['IMG_0005.JPG'],
              'category': 'depression_glass',
              'item_type': 'collectible',
              'title': 'Updated Depression Glass Bowl',
            }
          }),
          200,
        );
      }
      return http.Response('{}', 200);
    });

    final items = [
      const SdBatchItem(
        id: 'i1',
        sdBatchId: 'sdb_20261211_33333333',
        lotDocId: 'lot_4',
        lotNumber: '4',
        lotSubItem: 'a',
        lotItemId: '4a',
        sourceFilenames: ['IMG_0005.JPG'],
        category: 'depression_glass',
        itemType: 'collectible',
        title: '1930s Green Depression Glass Bowl',
        needsPhysicalVerification: ['check_uv_uranium_glow'],
        imageUrlObverse: _kTinyPngDataUri,
        ownerPhotos: [
          {'url': _kTinyPngDataUri, 'source_filename': 'IMG_0005.JPG'},
        ],
      ),
      const SdBatchItem(
        id: 'i2',
        sdBatchId: 'sdb_20261211_33333333',
        lotDocId: 'lot_4',
        lotNumber: '4',
        lotSubItem: 'b',
        lotItemId: '4b',
        sourceFilenames: ['IMG_0006.JPG'],
        category: 'currency',
        itemType: 'paper_currency',
        title: '1934 \$5 Silver Certificate',
      ),
      const SdBatchItem(
        id: 'i3',
        sdBatchId: 'sdb_20261211_33333333',
        lotDocId: 'lot_4',
        lotNumber: '4',
        lotSubItem: 'c',
        lotItemId: '4c',
        sourceFilenames: ['IMG_0007.JPG', 'IMG_0008.JPG'],
        category: 'coin',
        itemType: 'coin',
        title: '1921-S Morgan Silver Dollar',
        mint: 'San Francisco',
        mintMark: 'S',
        imageUrlObverse: _kTinyPngDataUri,
        duplicateCandidates: [
          SdDuplicateCandidate(
            docId: 'old_coin_1',
            collection: 'coins',
            title: '1921-S Morgan Dollar (Existing)',
            matchReason: 'Same 1921 Dollar (S)',
            existingPhotoUrl: _kTinyPngDataUri,
          ),
        ],
      ),
    ];

    final service = SdLotBatchService(baseUrl: 'https://api.example.test');
    await tester.pumpWidget(
      MaterialApp(
        home: SdCardLotBatchScreen(
          service: service,
          initialStep: 2,
          initialBatchId: 'sdb_20261211_33333333',
          initialItems: items,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Lot #4a'), findsOneWidget);
    expect(find.text('Lot #4b'), findsOneWidget);
    expect(find.text('Lot #4c'), findsOneWidget);
    expect(find.text('Test glass with UV light'), findsOneWidget);
    expect(find.textContaining('Possible Duplicate Already in Your Account'), findsOneWidget);

    // Proceed to Step 4
    await tester.tap(find.byKey(const Key('sd_goto_step4_btn')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('sd_download_csv_btn')));
    await tester.pumpAndSettle();
    expect(exportedFile, 'sd_batch_sdb_20261211_33333333.csv');

    // Clear SnackBar and scroll Save button into clear view before tapping
    ScaffoldMessenger.of(tester.element(find.byType(SdCardLotBatchScreen)))
        .clearSnackBars();
    await tester.pumpAndSettle();
    final commitBtn = find.byKey(const Key('sd_commit_btn'));
    await tester.ensureVisible(commitBtn);
    await tester.pumpAndSettle();
    await tester.tap(commitBtn);
    await tester.pumpAndSettle();
    expect(find.text('Saved 3 new item(s) cleanly!'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'NoteDetailDialog lays out gs:// Obverse SignedStorageImage and Reverse side-by-side with finite width (P28 B5)',
      (tester) async {
    SignedPhotoUrlService.resetForTest();
    addTearDown(SignedPhotoUrlService.resetForTest);

    const gsUrl =
        'gs://numista-uploads-studio-9101802118-8c9a8/users/test@example.com/sd_batches/sdb_1/display/0003_IMG_0004.jpg';

    HttpAuthClient.httpClientOverride = MockClient((req) async {
      if (req.url.path.endsWith('/api/v1/photos/signed_url')) {
        return http.Response(
          jsonEncode({
            'signed_urls': {gsUrl: 'https://example.invalid/signed.jpg'},
          }),
          200,
        );
      }
      return http.Response('{}', 200);
    });

    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: NoteDetailDialog(
            note: <String, dynamic>{
              'Description': '\$1 Federal Reserve Note (San Francisco District S)',
              'currency_type': 'federal_reserve_note',
              'Condition': 'Ungraded / Raw',
              'Country': 'United States',
              'image_url_obverse': gsUrl,
              'image_url_reverse': '',
              'source_file': 'IMG_0003.JPG',
            },
            typeLabel: 'Federal Reserve Note',
            typeColor: Color(0xFF059669),
            denomination: '\$1',
            kBg: Colors.white,
            kSurface: Color(0xFFF8FAFC),
            kBorder: Color(0xFFE2E8F0),
            kText: Color(0xFF0F172A),
            kSubtext: Color(0xFF64748B),
            kAccent: Color(0xFF2563EB),
            kGreen: Color(0xFF059669),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    expect(tester.takeException(), isNull);
    expect(find.text('Obverse'), findsOneWidget);
    expect(find.text('Reverse'), findsOneWidget);
    final imgFinder = find.byType(SignedStorageImage);
    expect(imgFinder, findsOneWidget);
    final imgSize = tester.getSize(imgFinder);
    expect(imgSize.width, greaterThan(100));
    expect(imgSize.height, inInclusiveRange(86, 90));
  });
}
