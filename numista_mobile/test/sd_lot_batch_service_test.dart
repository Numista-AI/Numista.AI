import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:numista_ai/services/http_auth_client.dart';
import 'package:numista_ai/services/sd_lot_batch_service.dart';
import 'package:numista_ai/utils/sd_folder_picker.dart';

void main() {
  late List<http.BaseRequest> captured;
  late SdLotBatchService service;

  setUp(() {
    captured = <http.BaseRequest>[];
    HttpAuthClient.tokenProviderOverride = () async => 'test-firebase-jwt';
    SdLotBatchService.retryDelayOverride = (_) async {};
    SdLotBatchService.downloadOverride = null;
    service = SdLotBatchService(baseUrl: 'https://api.example.test');
  });

  tearDown(() {
    HttpAuthClient.httpClientOverride = null;
    HttpAuthClient.tokenProviderOverride = null;
    SdLotBatchService.retryDelayOverride = null;
    SdLotBatchService.downloadOverride = null;
  });

  test('P5 contract: exercises all 12 endpoints with exact URL, method, Bearer header, and payloads', () async {
    const batchId = 'sdb_20261211_a1b2c3d4';
    String? downloadedContent;
    String? downloadedFilename;
    SdLotBatchService.downloadOverride = (c, f, _) {
      downloadedContent = c;
      downloadedFilename = f;
    };

    HttpAuthClient.httpClientOverride = MockClient.streaming((request, bodyStream) async {
      captured.add(request);
      expect(request.headers['Authorization'], 'Bearer test-firebase-jwt');

      final path = request.url.path;
      final method = request.method;
      final rawBytes = await bodyStream.toBytes();
      final bodyText = utf8.decode(rawBytes, allowMalformed: true);

      http.StreamedResponse respond(int status, Object body, {String contentType = 'application/json'}) {
        final bytes = body is String ? utf8.encode(body) : utf8.encode(jsonEncode(body));
        return http.StreamedResponse(
          Stream.value(bytes),
          status,
          headers: {'content-type': contentType},
        );
      }

      if (method == 'POST' && path == '/api/v1/sd_batches') {
        final json = jsonDecode(bodyText) as Map<String, dynamic>;
        expect(json['session_label'], 'Estate Card 1');
        expect(json['expected_photo_count'], 2);
        return respond(201, {
          'batch_id': batchId,
          'status': 'uploading',
          'max_photos': 300,
          'max_photo_bytes': 15728640,
          'daily_quota': {
            'upload_limit': 600,
            'upload_remaining': 600,
            'detect_limit': 600,
            'detect_remaining': 600,
            'extract_limit': 600,
            'extract_remaining': 600,
          },
        });
      }

      if (method == 'GET' && path == '/api/v1/sd_batches') {
        expect(request.url.queryParameters['limit'], '10');
        return respond(200, {
          'batches': [
            {
              'batch_id': batchId,
              'session_label': 'Estate Card 1',
              'status': 'uploading',
              'expected_photo_count': 2,
              'uploaded_photo_count': 1,
              'lot_count': 0,
              'extracted_item_count': 0,
              'committed_item_count': 0,
            }
          ],
        });
      }

      if (method == 'GET' && path == '/api/v1/sd_batches/$batchId') {
        expect(request.url.queryParameters['include'], 'photos,lots');
        return respond(200, {
          'batch': {'batch_id': batchId, 'session_label': 'Estate Card 1', 'status': 'uploading'},
          'uploaded_seqs': {
            '0': {'source_filename': 'IMG_0001.JPG', 'sha256': 'abc'}
          },
        });
      }

      if (method == 'POST' && path == '/api/v1/sd_batches/$batchId/photos') {
        expect(bodyText, contains('IMG_0002.JPG'));
        expect(bodyText, contains('client_sha256'));
        return respond(200, {
          'seq_index': 1,
          'source_filename': 'IMG_0002.JPG',
          'sha256': 'def',
          'already_uploaded': false,
        });
      }

      if (method == 'POST' && path == '/api/v1/sd_batches/$batchId/sign_thumbs') {
        final json = jsonDecode(bodyText) as Map<String, dynamic>;
        expect(json['seqs'], [0, 1]);
        return respond(200, {
          'expires_in_seconds': 2700,
          'signed_urls': {'0': 'https://signed/0', '1': 'https://signed/1'},
        });
      }

      if (method == 'POST' && path == '/api/v1/sd_batches/$batchId/detect_lots') {
        final json = jsonDecode(bodyText) as Map<String, dynamic>;
        expect(json['limit'], 8);
        return respond(200, {
          'processed_in_chunk': 2,
          'total_photos': 2,
          'next_seq': null,
          'done': true,
          'lots': [
            {
              'lot_doc_id': 'lot_11111111',
              'sort_order': 0,
              'first_seq_index': 0,
              'lot_number': '1',
              'photo_seqs': [0, 1],
              'source_filenames': ['IMG_0001.JPG', 'IMG_0002.JPG'],
              'anchor_seq': 0,
              'needs_boundary_review': false,
              'sequence_warnings': [],
            }
          ],
          'warnings_count': 0,
          'exif_order_warnings': [],
        });
      }

      if (method == 'PATCH' && path == '/api/v1/sd_batches/$batchId/lots') {
        final json = jsonDecode(bodyText) as Map<String, dynamic>;
        expect(json['action'], 'rename_lot');
        return respond(200, {
          'lots': [
            {
              'lot_doc_id': 'lot_11111111',
              'sort_order': 0,
              'first_seq_index': 0,
              'lot_number': '4',
              'photo_seqs': [0, 1],
              'source_filenames': ['IMG_0001.JPG', 'IMG_0002.JPG'],
              'anchor_seq': 0,
              'needs_boundary_review': false,
              'sequence_warnings': [],
            }
          ],
          'dropped_photos': [],
          'can_undo': true,
          'invalidated_lot_ids': ['lot_11111111'],
        });
      }

      if (method == 'POST' && path == '/api/v1/sd_batches/$batchId/extract_lots') {
        final json = jsonDecode(bodyText) as Map<String, dynamic>;
        expect(json['max_lots'], 1);
        return respond(200, {
          'extracted_lot_ids': ['lot_11111111'],
          'active_lot_next_window': null,
          'remaining_lot_ids': [],
          'done': true,
          'chunk_items': [
            {
              'id': 'item_01',
              'sd_batch_id': batchId,
              'lot_doc_id': 'lot_11111111',
              'lot_number': '4',
              'lot_sub_item': 'a',
              'lot_item_id': '4a',
              'source_filenames': ['IMG_0001.JPG'],
              'category': 'coin',
              'item_type': 'coin',
              'title': '1881 Morgan Dollar',
            }
          ],
          'total_items_count': 1,
        });
      }

      if (method == 'PATCH' && path == '/api/v1/sd_batches/$batchId/items/item_01') {
        final json = jsonDecode(bodyText) as Map<String, dynamic>;
        expect(json['title'], '1881 Morgan Silver Dollar');
        return respond(200, {
          'item': {
            'id': 'item_01',
            'sd_batch_id': batchId,
            'lot_doc_id': 'lot_11111111',
            'lot_number': '4',
            'lot_sub_item': 'a',
            'lot_item_id': '4a',
            'source_filenames': ['IMG_0001.JPG'],
            'category': 'coin',
            'item_type': 'coin',
            'title': '1881 Morgan Silver Dollar',
          }
        });
      }

      if (method == 'GET' && path == '/api/v1/sd_batches/$batchId/export') {
        expect(request.url.queryParameters['format'], 'csv');
        return respond(200, 'Session Label,Lot Number\nEstate Card 1,4\n', contentType: 'text/csv');
      }

      if (method == 'POST' && path == '/api/v1/sd_batches/$batchId/commit') {
        final json = jsonDecode(bodyText) as Map<String, dynamic>;
        expect(json['apply_session_location_if_blank'], false);
        return respond(200, {
          'committed_count': 1,
          'already_committed_count': 0,
          'committed_doc_ids': ['item_01'],
          'collections_written': {'coins': 1, 'currency': 0, 'world_items': 0},
          'duplicate_flagged_count': 0,
          'locked_overflow_count': 0,
        });
      }

      if (method == 'DELETE' && path == '/api/v1/sd_batches/$batchId') {
        return respond(200, {'batch_id': batchId, 'action': 'archived', 'blobs_deleted': 0});
      }

      return respond(404, {'detail': 'Unexpected route $method $path'});
    });

    // 1. createBatch
    final created = await service.createBatch(
      sessionLabel: 'Estate Card 1',
      expectedPhotoCount: 2,
    );
    expect(created.batchId, batchId);
    expect(created.dailyQuota.uploadLimit, 600);

    // 2. listBatches
    final list = await service.listBatches();
    expect(list.single.batchId, batchId);

    // 3. getBatch
    final detail = await service.getBatch(batchId, include: const ['photos', 'lots']);
    expect((detail['uploaded_seqs'] as Map).containsKey('0'), isTrue);

    // 4. uploadBatchPhotos skips seq 0 (alreadyUploaded) & uploads seq 1
    final photos = [
      SdPickedPhoto(
        relativePath: 'DCIM/IMG_0001.JPG',
        basename: 'IMG_0001.JPG',
        sizeBytes: 4,
        readBytes: () async => Uint8List.fromList([1, 2, 3, 4]),
      ),
      SdPickedPhoto(
        relativePath: 'DCIM/IMG_0002.JPG',
        basename: 'IMG_0002.JPG',
        sizeBytes: 4,
        readBytes: () async => Uint8List.fromList([5, 6, 7, 8]),
      ),
    ];
    final upRes = await service.uploadBatchPhotos(
      batchId: batchId,
      photos: photos,
      alreadyUploadedSeqs: Map<String, dynamic>.from(detail['uploaded_seqs'] as Map),
    );
    expect(upRes.skipped, 1);
    expect(upRes.uploaded, 1);
    expect(upRes.failedSeqs, isEmpty);

    // 5. signThumbs
    final signed = await service.signThumbs(batchId, [0, 1]);
    expect(signed[0], 'https://signed/0');

    // 6. detectLots
    final det = await service.detectLots(batchId);
    expect(det.done, isTrue);
    expect(det.lots.single.lotNumber, '1');

    // 7. patchLots
    final patchedLots = await service.patchLots(batchId, {
      'action': 'rename_lot',
      'lot_doc_id': 'lot_11111111',
      'new_lot_number': '4',
    });
    expect(patchedLots.canUndo, isTrue);

    // 8. extractLots
    final ex = await service.extractLots(batchId);
    expect(ex.chunkItems.single.lotItemId, '4a');

    // 9. patchItem
    final updatedItem = await service.patchItem(batchId, 'item_01', {
      'title': '1881 Morgan Silver Dollar',
    });
    expect(updatedItem.title, '1881 Morgan Silver Dollar');

    // 10. downloadExport
    final fname = await service.downloadExport(batchId, format: 'csv');
    expect(fname, 'sd_batch_$batchId.csv');
    expect(downloadedFilename, 'sd_batch_$batchId.csv');
    expect(downloadedContent, contains('Estate Card 1,4'));

    // 11. commitBatch
    final commitRes = await service.commitBatch(batchId);
    expect(commitRes.committedCount, 1);
    expect(commitRes.coinsWritten, 1);

    // 12. deleteBatch
    final delRes = await service.deleteBatch(batchId);
    expect(delRes.action, 'archived');

    expect(captured.length, 12);
  });

  test('P5 negative: propagates 422 / 429 error detail cleanly via SdBatchApiException', () async {
    HttpAuthClient.httpClientOverride = MockClient((req) async {
      return http.Response(
        jsonEncode({'detail': 'Daily SD Lot Card scan limit reached (25/day).'}),
        429,
      );
    });

    expect(
      () => service.detectLots('sdb_20261211_a1b2c3d4'),
      throwsA(
        isA<SdBatchApiException>()
            .having((e) => e.statusCode, 'statusCode', 429)
            .having((e) => e.message, 'message', contains('25/day')),
      ),
    );
  });
}
