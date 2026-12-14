import 'dart:async';
import 'dart:convert';
import 'dart:io' show File;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../constants.dart';
import '../utils/sd_filename_sorter.dart';
import '../utils/sd_folder_picker.dart';
import 'backup_export_stub.dart'
    if (dart.library.js_interop) 'backup_export_web.dart' as dl_impl;
import 'http_auth_client.dart';

class SdBatchApiException implements Exception {
  final int statusCode;
  final String message;

  const SdBatchApiException(this.statusCode, this.message);

  @override
  String toString() => 'SdBatchApiException($statusCode): $message';
}

class SdDailyQuota {
  final int uploadLimit;
  final int uploadRemaining;
  final int detectLimit;
  final int detectRemaining;
  final int extractLimit;
  final int extractRemaining;

  const SdDailyQuota({
    required this.uploadLimit,
    required this.uploadRemaining,
    required this.detectLimit,
    required this.detectRemaining,
    required this.extractLimit,
    required this.extractRemaining,
  });

  factory SdDailyQuota.fromJson(Map<String, dynamic> json) {
    int asInt(String k, int fallback) {
      final v = json[k];
      if (v is int) return v;
      if (v is num) return v.toInt();
      return int.tryParse(v?.toString() ?? '') ?? fallback;
    }

    return SdDailyQuota(
      uploadLimit: asInt('upload_limit', 50),
      uploadRemaining: asInt('upload_remaining', 50),
      detectLimit: asInt('detect_limit', 25),
      detectRemaining: asInt('detect_remaining', 25),
      extractLimit: asInt('extract_limit', 25),
      extractRemaining: asInt('extract_remaining', 25),
    );
  }
}

class SdBatchSummary {
  final String batchId;
  final String sessionLabel;
  final String locationLabel;
  final String status;
  final int expectedPhotoCount;
  final int uploadedPhotoCount;
  final int lotCount;
  final int extractedItemCount;
  final int committedItemCount;
  final bool canUndo;
  final String updatedAt;
  final List<Map<String, dynamic>> exifOrderWarnings;

  const SdBatchSummary({
    required this.batchId,
    required this.sessionLabel,
    this.locationLabel = '',
    required this.status,
    required this.expectedPhotoCount,
    required this.uploadedPhotoCount,
    required this.lotCount,
    required this.extractedItemCount,
    required this.committedItemCount,
    this.canUndo = false,
    this.updatedAt = '',
    this.exifOrderWarnings = const <Map<String, dynamic>>[],
  });

  factory SdBatchSummary.fromJson(Map<String, dynamic> json) {
    int asInt(String k) {
      final v = json[k];
      if (v is int) return v;
      if (v is num) return v.toInt();
      return int.tryParse(v?.toString() ?? '') ?? 0;
    }

    final rawWarns = json['exif_order_warnings'];
    final warns = rawWarns is List
        ? rawWarns
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList()
        : const <Map<String, dynamic>>[];

    return SdBatchSummary(
      batchId: (json['batch_id'] ?? '').toString(),
      sessionLabel: (json['session_label'] ?? '').toString(),
      locationLabel: (json['location_label'] ?? '').toString(),
      status: (json['status'] ?? 'uploading').toString(),
      expectedPhotoCount: asInt('expected_photo_count'),
      uploadedPhotoCount: asInt('uploaded_photo_count'),
      lotCount: asInt('lot_count'),
      extractedItemCount: asInt('extracted_item_count'),
      committedItemCount: asInt('committed_item_count'),
      canUndo: json['can_undo'] == true,
      updatedAt: (json['updated_at'] ?? '').toString(),
      exifOrderWarnings: warns,
    );
  }
}

class SdLotGroup {
  final String lotDocId;
  final int sortOrder;
  final int firstSeqIndex;
  final String lotNumber;
  final String displayGroupName;
  final List<int> photoSeqs;
  final List<String> sourceFilenames;
  final int anchorSeq;
  final bool needsBoundaryReview;
  final List<String> sequenceWarnings;
  final String tentativeLotNumber;
  final String suggestedLotNumber;
  final bool userEdited;
  final String extractionStatus;
  final int nextWindowIndex;
  final String extractionError;

  bool get isUnassigned =>
      lotDocId == 'lot_unassigned' ||
      lotDocId.startsWith('lot_unassigned_') ||
      lotNumber.trim().toUpperCase() == 'UNASSIGNED';

  const SdLotGroup({
    required this.lotDocId,
    required this.sortOrder,
    required this.firstSeqIndex,
    required this.lotNumber,
    this.displayGroupName = '',
    required this.photoSeqs,
    required this.sourceFilenames,
    required this.anchorSeq,
    required this.needsBoundaryReview,
    required this.sequenceWarnings,
    this.tentativeLotNumber = '',
    this.suggestedLotNumber = '',
    this.userEdited = false,
    this.extractionStatus = 'pending',
    this.nextWindowIndex = 0,
    this.extractionError = '',
  });

  factory SdLotGroup.fromJson(Map<String, dynamic> json) {
    int asInt(String k, [int fallback = 0]) {
      final v = json[k];
      if (v is int) return v;
      if (v is num) return v.toInt();
      return int.tryParse(v?.toString() ?? '') ?? fallback;
    }

    return SdLotGroup(
      lotDocId: (json['lot_doc_id'] ?? '').toString(),
      sortOrder: asInt('sort_order'),
      firstSeqIndex: asInt('first_seq_index'),
      lotNumber: (json['lot_number'] ?? '').toString(),
      displayGroupName: (json['display_group_name'] ?? '').toString(),
      photoSeqs: (json['photo_seqs'] as List? ?? const [])
          .map((e) => e is num ? e.toInt() : int.tryParse(e.toString()) ?? 0)
          .toList(),
      sourceFilenames: (json['source_filenames'] as List? ?? const [])
          .map((e) => e.toString())
          .toList(),
      anchorSeq: asInt('anchor_seq'),
      needsBoundaryReview: json['needs_boundary_review'] == true,
      sequenceWarnings: (json['sequence_warnings'] as List? ?? const [])
          .map((e) => e.toString())
          .toList(),
      tentativeLotNumber: (json['tentative_lot_number'] ?? '').toString(),
      suggestedLotNumber: (json['suggested_lot_number'] ?? '').toString(),
      userEdited: json['user_edited'] == true,
      extractionStatus: (json['extraction_status'] ?? 'pending').toString(),
      nextWindowIndex: asInt('next_window_index'),
      extractionError: (json['extraction_error'] ?? '').toString(),
    );
  }
}

class SdDuplicateCandidate {
  final String docId;
  final String collection;
  final String title;
  final String matchReason;
  final String existingPhotoUrl;

  const SdDuplicateCandidate({
    required this.docId,
    required this.collection,
    required this.title,
    required this.matchReason,
    required this.existingPhotoUrl,
  });

  factory SdDuplicateCandidate.fromJson(Map<String, dynamic> json) {
    return SdDuplicateCandidate(
      docId: (json['doc_id'] ?? '').toString(),
      collection: (json['collection'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      matchReason: (json['match_reason'] ?? '').toString(),
      existingPhotoUrl: (json['existing_photo_url'] ?? '').toString(),
    );
  }
}

class SdBatchItem {
  final String id;
  final String sdBatchId;
  final String lotDocId;
  final String lotNumber;
  final String lotSubItem;
  final String lotItemId;
  final List<String> sourceFilenames;
  final String category;
  final String itemType;
  final String title;
  final String countryOrigin;
  final String yearOrEra;
  final String denomination;
  final String programSeries;
  final String variety;
  final String mint;
  final String mintMark;
  final bool mintUserConfirmed;
  final String makerOrArtist;
  final String gradingService;
  final String certNumber;
  final String condition;
  final String conditionNotes;
  final String materialOrColor;
  final double aiConfidence;
  final String confidenceLevel;
  final List<String> needsPhysicalVerification;
  final String estimatedCollectorNotes;
  final List<Map<String, dynamic>> ownerPhotos;
  final String imageUrlObverse;
  final String imageUrlReverse;
  final bool excludedFromCommit;
  final List<SdDuplicateCandidate> duplicateCandidates;
  final String? committedDocId;
  final String? committedCollection;
  final String reconciliationStatus;
  final int matchScore;
  final String? matchedDocId;
  final String? matchedCollection;
  final String recommendedAction;
  final String commitAction;
  final String? alreadyStagedInBatchId;
  final String slotPosition;
  final String holderType;
  final String photoReadQuality;
  final String containerAnomalyNote;

  const SdBatchItem({
    required this.id,
    required this.sdBatchId,
    required this.lotDocId,
    required this.lotNumber,
    required this.lotSubItem,
    required this.lotItemId,
    required this.sourceFilenames,
    required this.category,
    required this.itemType,
    required this.title,
    this.countryOrigin = '',
    this.yearOrEra = '',
    this.denomination = '',
    this.programSeries = '',
    this.variety = '',
    this.mint = '',
    this.mintMark = '',
    this.mintUserConfirmed = false,
    this.makerOrArtist = '',
    this.gradingService = '',
    this.certNumber = '',
    this.condition = 'Ungraded / Raw',
    this.conditionNotes = '',
    this.materialOrColor = '',
    this.aiConfidence = 0.75,
    this.confidenceLevel = 'Medium',
    this.needsPhysicalVerification = const <String>[],
    this.estimatedCollectorNotes = '',
    this.ownerPhotos = const <Map<String, dynamic>>[],
    this.imageUrlObverse = '',
    this.imageUrlReverse = '',
    this.excludedFromCommit = false,
    this.duplicateCandidates = const <SdDuplicateCandidate>[],
    this.committedDocId,
    this.committedCollection,
    this.reconciliationStatus = '',
    this.matchScore = 0,
    this.matchedDocId,
    this.matchedCollection,
    this.recommendedAction = '',
    this.commitAction = 'add_new',
    this.alreadyStagedInBatchId,
    this.slotPosition = '',
    this.holderType = '',
    this.photoReadQuality = 'clear',
    this.containerAnomalyNote = '',
  });

  bool get needsReview =>
      needsPhysicalVerification.isNotEmpty ||
      duplicateCandidates.isNotEmpty ||
      confidenceLevel.toLowerCase() == 'low';

  factory SdBatchItem.fromJson(Map<String, dynamic> json) {
    final rawPhotos = json['owner_photos'];
    final photos = rawPhotos is List
        ? rawPhotos
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList()
        : const <Map<String, dynamic>>[];
    final rawDups = json['duplicate_candidates'];
    final dups = rawDups is List
        ? rawDups
            .whereType<Map>()
            .map((e) => SdDuplicateCandidate.fromJson(Map<String, dynamic>.from(e)))
            .toList()
        : const <SdDuplicateCandidate>[];

    return SdBatchItem(
      id: (json['id'] ?? '').toString(),
      sdBatchId: (json['sd_batch_id'] ?? '').toString(),
      lotDocId: (json['lot_doc_id'] ?? '').toString(),
      lotNumber: (json['lot_number'] ?? '').toString(),
      lotSubItem: (json['lot_sub_item'] ?? '').toString(),
      lotItemId: (json['lot_item_id'] ?? json['lot_number'] ?? '').toString(),
      sourceFilenames: (json['source_filenames'] as List? ?? const [])
          .map((e) => e.toString())
          .toList(),
      category: (json['category'] ?? 'other').toString(),
      itemType: (json['item_type'] ?? 'collectible').toString(),
      title: (json['title'] ?? '').toString(),
      countryOrigin: (json['country_origin'] ?? '').toString(),
      yearOrEra: (json['year_or_era'] ?? '').toString(),
      denomination: (json['denomination'] ?? '').toString(),
      programSeries: (json['program_series'] ?? '').toString(),
      variety: (json['variety'] ?? '').toString(),
      mint: (json['mint'] ?? '').toString(),
      mintMark: (json['mint_mark'] ?? json['Mint Mark'] ?? '').toString(),
      mintUserConfirmed: json['mint_user_confirmed'] == true,
      makerOrArtist: (json['maker_or_artist'] ?? '').toString(),
      gradingService: (json['grading_service'] ?? '').toString(),
      certNumber: (json['cert_number'] ?? '').toString(),
      condition: (json['condition'] ?? 'Ungraded / Raw').toString(),
      conditionNotes: (json['condition_notes'] ?? '').toString(),
      materialOrColor: (json['material_or_color'] ?? '').toString(),
      aiConfidence: (json['ai_confidence'] is num)
          ? (json['ai_confidence'] as num).toDouble()
          : double.tryParse(json['ai_confidence']?.toString() ?? '') ?? 0.75,
      confidenceLevel: (json['confidence_level'] ?? 'Medium').toString(),
      needsPhysicalVerification:
          (json['needs_physical_verification'] as List? ?? const [])
              .map((e) => e.toString())
              .toList(),
      estimatedCollectorNotes: (json['estimated_collector_notes'] ?? '').toString(),
      ownerPhotos: photos,
      imageUrlObverse: (json['image_url_obverse'] ?? '').toString(),
      imageUrlReverse: (json['image_url_reverse'] ?? '').toString(),
      excludedFromCommit: json['excluded_from_commit'] == true,
      duplicateCandidates: dups,
      committedDocId: json['committed_doc_id']?.toString(),
      committedCollection: json['committed_collection']?.toString(),
      reconciliationStatus: (json['reconciliation_status'] ?? '').toString(),
      matchScore: (json['match_score'] is num)
          ? (json['match_score'] as num).toInt()
          : int.tryParse(json['match_score']?.toString() ?? '') ?? 0,
      matchedDocId: json['matched_doc_id']?.toString(),
      matchedCollection: json['matched_collection']?.toString(),
      recommendedAction: (json['recommended_action'] ?? '').toString(),
      commitAction: (json['commit_action'] ?? 'add_new').toString(),
      alreadyStagedInBatchId: json['already_staged_in_batch_id']?.toString(),
      slotPosition: (json['slot_position'] ?? '').toString(),
      holderType: (json['holder_type'] ?? '').toString(),
      photoReadQuality: (json['photo_read_quality'] ?? 'clear').toString(),
      containerAnomalyNote: (json['container_anomaly_note'] ?? '').toString(),
    );
  }
}

class SdCommitResult {
  final int committedCount;
  final int linkedExistingCount;
  final int skippedHoldCount;
  final int alreadyCommittedCount;
  final List<String> committedDocIds;
  final int coinsWritten;
  final int currencyWritten;
  final int worldItemsWritten;
  final int duplicateFlaggedCount;
  final int lockedOverflowCount;

  const SdCommitResult({
    required this.committedCount,
    this.linkedExistingCount = 0,
    this.skippedHoldCount = 0,
    required this.alreadyCommittedCount,
    required this.committedDocIds,
    required this.coinsWritten,
    required this.currencyWritten,
    required this.worldItemsWritten,
    required this.duplicateFlaggedCount,
    required this.lockedOverflowCount,
  });

  factory SdCommitResult.fromJson(Map<String, dynamic> json) {
    final cols = json['collections_written'] is Map
        ? Map<String, dynamic>.from(json['collections_written'] as Map)
        : const <String, dynamic>{};
    int asInt(Map<String, dynamic> m, String k) {
      final v = m[k];
      if (v is int) return v;
      if (v is num) return v.toInt();
      return int.tryParse(v?.toString() ?? '') ?? 0;
    }

    return SdCommitResult(
      committedCount: asInt(json, 'committed_count'),
      linkedExistingCount: asInt(json, 'linked_existing_count'),
      skippedHoldCount: asInt(json, 'skipped_hold_count'),
      alreadyCommittedCount: asInt(json, 'already_committed_count'),
      committedDocIds: (json['committed_doc_ids'] as List? ?? const [])
          .map((e) => e.toString())
          .toList(),
      coinsWritten: asInt(cols, 'coins'),
      currencyWritten: asInt(cols, 'currency'),
      worldItemsWritten: asInt(cols, 'world_items'),
      duplicateFlaggedCount: asInt(json, 'duplicate_flagged_count'),
      lockedOverflowCount: asInt(json, 'locked_overflow_count'),
    );
  }
}

class SdUploadProgress {
  final int completed;
  final int total;
  final int skippedAlreadyUploaded;
  final int failed;
  final String currentFilename;

  const SdUploadProgress({
    required this.completed,
    required this.total,
    required this.skippedAlreadyUploaded,
    required this.failed,
    required this.currentFilename,
  });
}

class SdLotBatchService {
  static const Duration kDefaultTimeout = Duration(seconds: 30);
  static const Duration kAiTimeout = Duration(seconds: 120);
  static const Duration kUploadTimeout = Duration(seconds: 60);

  final String baseUrl;

  @visibleForTesting
  static void Function(String content, String filename, String mimeType)?
      downloadOverride;

  @visibleForTesting
  static Future<void> Function(Duration)? retryDelayOverride;

  SdLotBatchService({String? baseUrl}) : baseUrl = baseUrl ?? kApiBaseUrl;

  Uri _uri(String suffix, [Map<String, String>? queryParameters]) {
    final cleanBase = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;
    final parsed = Uri.parse('$cleanBase/api/v1/sd_batches$suffix');
    if (queryParameters == null || queryParameters.isEmpty) return parsed;
    return parsed.replace(queryParameters: queryParameters);
  }

  Map<String, dynamic> _decodeJsonOrThrow(http.Response resp) {
    Map<String, dynamic>? parsed;
    try {
      final decoded = jsonDecode(resp.body);
      if (decoded is Map<String, dynamic>) {
        parsed = decoded;
      } else if (decoded is Map) {
        parsed = Map<String, dynamic>.from(decoded);
      }
    } catch (_) {
      parsed = null;
    }

    if (resp.statusCode >= 200 && resp.statusCode < 300) {
      return parsed ?? <String, dynamic>{};
    }

    final detail = parsed?['detail']?.toString() ??
        parsed?['message']?.toString() ??
        (resp.body.trim().isNotEmpty ? resp.body.trim() : 'Request failed (${resp.statusCode})');
    throw SdBatchApiException(resp.statusCode, detail);
  }

  // ── #1 POST /api/v1/sd_batches ────────────────────────────────────────────
  Future<({String batchId, SdDailyQuota dailyQuota, int maxPhotos, int maxPhotoBytes})>
      createBatch({
    required String sessionLabel,
    String locationLabel = '',
    required int expectedPhotoCount,
  }) async {
    final resp = await HttpAuthClient.post(
      _uri(''),
      body: jsonEncode({
        'session_label': sessionLabel.trim(),
        'location_label': locationLabel.trim(),
        'expected_photo_count': expectedPhotoCount,
      }),
      timeout: kDefaultTimeout,
    );
    final data = _decodeJsonOrThrow(resp);
    final quotaMap = data['daily_quota'] is Map
        ? Map<String, dynamic>.from(data['daily_quota'] as Map)
        : const <String, dynamic>{};
    return (
      batchId: (data['batch_id'] ?? '').toString(),
      dailyQuota: SdDailyQuota.fromJson(quotaMap),
      maxPhotos: (data['max_photos'] as num?)?.toInt() ?? 300,
      maxPhotoBytes: (data['max_photo_bytes'] as num?)?.toInt() ?? 15728640,
    );
  }

  // ── #2 GET /api/v1/sd_batches ─────────────────────────────────────────────
  Future<List<SdBatchSummary>> listBatches({
    int limit = 10,
    bool includeArchived = false,
  }) async {
    final resp = await HttpAuthClient.get(
      _uri('', {
        'limit': limit.toString(),
        'include_archived': includeArchived ? 'true' : 'false',
      }),
      timeout: kDefaultTimeout,
    );
    final data = _decodeJsonOrThrow(resp);
    final rawList = data['batches'] as List? ?? const [];
    return rawList
        .whereType<Map>()
        .map((e) => SdBatchSummary.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  // ── #3 GET /api/v1/sd_batches/{batchId} ───────────────────────────────────
  Future<Map<String, dynamic>> getBatch(
    String batchId, {
    List<String> include = const <String>[],
    int offset = 0,
    int limit = 300,
  }) async {
    final qp = <String, String>{
      'offset': offset.toString(),
      'limit': limit.toString(),
      if (include.isNotEmpty) 'include': include.join(','),
    };
    final resp = await HttpAuthClient.get(
      _uri('/$batchId', qp),
      timeout: kDefaultTimeout,
    );
    return _decodeJsonOrThrow(resp);
  }

  // ── #4 DELETE /api/v1/sd_batches/{batchId} ────────────────────────────────
  Future<({String action, int blobsDeleted})> deleteBatch(String batchId) async {
    final resp = await HttpAuthClient.delete(
      _uri('/$batchId'),
      timeout: kDefaultTimeout,
    );
    final data = _decodeJsonOrThrow(resp);
    return (
      action: (data['action'] ?? 'deleted').toString(),
      blobsDeleted: (data['blobs_deleted'] as num?)?.toInt() ?? 0,
    );
  }

  // ── #5 POST /api/v1/sd_batches/{batchId}/photos ───────────────────────────
  Future<Map<String, dynamic>> uploadPhoto({
    required String batchId,
    required int seqIndex,
    required SdPickedPhoto photo,
    http.Client? pooledClient,
  }) async {
    final bytes = await photo.readBytes();
    final digest = sha256.convert(bytes).toString();
    final token = await HttpAuthClient.getIdToken();
    final url = _uri('/$batchId/photos');
    final cleanRel = normalizeRelativePathForUpload(photo.relativePath, photo.basename);

    final request = http.MultipartRequest('POST', url);
    if (token != null && token.isNotEmpty) {
      request.headers['Authorization'] = 'Bearer $token';
    }
    request.fields['seq_index'] = seqIndex.toString();
    request.fields['source_filename'] = photo.basename;
    request.fields['relative_path'] = cleanRel;
    request.fields['client_sha256'] = digest;

    final ext = photo.basename.contains('.')
        ? photo.basename.split('.').last.toLowerCase()
        : 'jpg';
    final subType = ext == 'png'
        ? 'png'
        : ext == 'webp'
            ? 'webp'
            : (ext == 'heic' || ext == 'heif')
                ? 'heic'
                : 'jpeg';
    request.files.add(
      http.MultipartFile.fromBytes(
        'file',
        bytes,
        filename: photo.basename,
        contentType: MediaType('image', subType),
      ),
    );

    // Respect HttpAuthClient.httpClientOverride in P5 unit tests without editing http_auth_client.dart.
    // ignore: invalid_use_of_visible_for_testing_member
    final overrideClient = HttpAuthClient.httpClientOverride;
    final ownClient = overrideClient == null && pooledClient == null;
    final client = overrideClient ?? pooledClient ?? http.Client();
    try {
      final streamed = await client.send(request).timeout(kUploadTimeout);
      final resp = await http.Response.fromStream(streamed);
      return _decodeJsonOrThrow(resp);
    } finally {
      if (ownClient) client.close();
    }
  }

  /// Upload up to 300 photos with concurrency=3 using a single pooled/closed http.Client
  /// and 3x exponential backoff retry, skipping photos already confirmed on the server.
  Future<({int uploaded, int skipped, List<int> failedSeqs})> uploadBatchPhotos({
    required String batchId,
    required List<SdPickedPhoto> photos,
    Map<String, dynamic> alreadyUploadedSeqs = const <String, dynamic>{},
    int concurrency = 3,
    void Function(SdUploadProgress progress)? onProgress,
  }) async {
    final total = photos.length;
    var completed = 0;
    var skipped = 0;
    var failed = 0;
    final failedSeqs = <int>[];
    var cursor = 0;

    // ignore: invalid_use_of_visible_for_testing_member
    final sharedClient = HttpAuthClient.httpClientOverride == null ? http.Client() : null;

    Future<void> worker() async {
      while (true) {
        final idx = cursor;
        if (idx >= total) break;
        cursor++;

        final photo = photos[idx];
        final existing = alreadyUploadedSeqs[idx.toString()];
        if (existing is Map &&
            existing['source_filename']?.toString().toLowerCase() ==
                photo.basename.toLowerCase()) {
          skipped++;
          completed++;
          onProgress?.call(
            SdUploadProgress(
              completed: completed,
              total: total,
              skippedAlreadyUploaded: skipped,
              failed: failed,
              currentFilename: photo.basename,
            ),
          );
          continue;
        }

        var ok = false;
        for (var attempt = 0; attempt < 3; attempt++) {
          try {
            await uploadPhoto(
              batchId: batchId,
              seqIndex: idx,
              photo: photo,
              pooledClient: sharedClient,
            );
            ok = true;
            break;
          } on SdBatchApiException catch (e) {
            // Do not retry non-transient 4xx validation/quota errors
            if (e.statusCode >= 400 && e.statusCode < 500 && e.statusCode != 408) {
              rethrow;
            }
            if (attempt == 2) break;
          } catch (_) {
            if (attempt == 2) break;
          }
          final wait = Duration(milliseconds: 500 * (1 << attempt));
          if (retryDelayOverride != null) {
            await retryDelayOverride!(wait);
          } else {
            await Future<void>.delayed(wait);
          }
        }

        if (!ok) {
          failed++;
          failedSeqs.add(idx);
        }
        completed++;
        onProgress?.call(
          SdUploadProgress(
            completed: completed,
            total: total,
            skippedAlreadyUploaded: skipped,
            failed: failed,
            currentFilename: photo.basename,
          ),
        );
      }
    }

    try {
      final workers = List.generate(
        concurrency.clamp(1, total == 0 ? 1 : total),
        (_) => worker(),
      );
      await Future.wait(workers);
    } finally {
      sharedClient?.close();
    }

    return (
      uploaded: completed - skipped - failed,
      skipped: skipped,
      failedSeqs: failedSeqs,
    );
  }

  // ── #6 POST /api/v1/sd_batches/{batchId}/sign_thumbs ──────────────────────
  Future<({Map<int, String> signedUrls, Map<int, Uint8List> embeddedThumbs})>
      signThumbsWithEmbed(
    String batchId,
    List<int> seqs, {
    String variant = 'display',
    bool embedJpegB64 = true,
  }) async {
    if (seqs.isEmpty) {
      return (
        signedUrls: const <int, String>{},
        embeddedThumbs: const <int, Uint8List>{},
      );
    }
    final signedOut = <int, String>{};
    final embeddedOut = <int, Uint8List>{};
    // Batch strictly in chunks of <= 50 seqs
    for (var i = 0; i < seqs.length; i += 50) {
      final chunk = seqs.sublist(i, i + 50 > seqs.length ? seqs.length : i + 50);
      final resp = await HttpAuthClient.post(
        _uri('/$batchId/sign_thumbs'),
        body: jsonEncode({
          'seqs': chunk,
          'variant': variant,
          'embed_jpeg_b64': embedJpegB64,
        }),
        timeout: kDefaultTimeout,
      );
      final data = _decodeJsonOrThrow(resp);
      final rawMap = data['signed_urls'];
      if (rawMap is Map) {
        for (final entry in rawMap.entries) {
          final k = int.tryParse(entry.key.toString());
          if (k != null && entry.value != null) {
            signedOut[k] = entry.value.toString();
          }
        }
      }
      final rawEmbed = data['embedded_thumbs'];
      if (rawEmbed is Map) {
        for (final entry in rawEmbed.entries) {
          final k = int.tryParse(entry.key.toString());
          final rawB64 = entry.value?.toString() ?? '';
          if (k != null && rawB64.isNotEmpty) {
            try {
              embeddedOut[k] = base64Decode(rawB64);
            } catch (_) {
              // Ignore malformed base64 defensively
            }
          }
        }
      }
    }
    return (signedUrls: signedOut, embeddedThumbs: embeddedOut);
  }

  Future<Map<int, String>> signThumbs(
    String batchId,
    List<int> seqs, {
    String variant = 'display',
  }) async {
    final res = await signThumbsWithEmbed(
      batchId,
      seqs,
      variant: variant,
      embedJpegB64: false,
    );
    return res.signedUrls;
  }

  // ── #7 POST /api/v1/sd_batches/{batchId}/detect_lots ──────────────────────
  Future<
      ({
        int processedInChunk,
        int totalPhotos,
        int? nextSeq,
        bool done,
        List<SdLotGroup> lots,
        int warningsCount,
        List<Map<String, dynamic>> exifOrderWarnings,
      })> detectLots(
    String batchId, {
    int startSeq = 0,
    int limit = 8,
    bool forceRedetect = false,
    bool allowGaps = false,
  }) async {
    final resp = await HttpAuthClient.post(
      _uri('/$batchId/detect_lots'),
      body: jsonEncode({
        'start_seq': startSeq,
        'limit': limit,
        'force_redetect': forceRedetect,
        'allow_gaps': allowGaps,
      }),
      timeout: kAiTimeout,
    );
    final data = _decodeJsonOrThrow(resp);
    final lots = (data['lots'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => SdLotGroup.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    final exifWarns = (data['exif_order_warnings'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    return (
      processedInChunk: (data['processed_in_chunk'] as num?)?.toInt() ?? 0,
      totalPhotos: (data['total_photos'] as num?)?.toInt() ?? 0,
      nextSeq: (data['next_seq'] as num?)?.toInt(),
      done: data['done'] == true,
      lots: lots,
      warningsCount: (data['warnings_count'] as num?)?.toInt() ?? 0,
      exifOrderWarnings: exifWarns,
    );
  }

  // ── #8 PATCH /api/v1/sd_batches/{batchId}/lots ────────────────────────────
  Future<
      ({
        List<SdLotGroup> lots,
        List<Map<String, dynamic>> droppedPhotos,
        bool canUndo,
        List<String> invalidatedLotIds,
      })> patchLots(String batchId, Map<String, dynamic> body) async {
    final resp = await HttpAuthClient.patch(
      _uri('/$batchId/lots'),
      body: jsonEncode(body),
      timeout: kDefaultTimeout,
    );
    final data = _decodeJsonOrThrow(resp);
    return (
      lots: (data['lots'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => SdLotGroup.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      droppedPhotos: (data['dropped_photos'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList(),
      canUndo: data['can_undo'] == true,
      invalidatedLotIds: (data['invalidated_lot_ids'] as List? ?? const [])
          .map((e) => e.toString())
          .toList(),
    );
  }

  // ── #9 POST /api/v1/sd_batches/{batchId}/extract_lots ─────────────────────
  Future<
      ({
        List<String> extractedLotIds,
        int? activeLotNextWindow,
        List<String> remainingLotIds,
        bool done,
        List<SdBatchItem> chunkItems,
        int totalItemsCount,
      })> extractLots(
    String batchId, {
    List<String>? lotIds,
    int maxLots = 1,
    int windowIndex = 0,
    bool forceReextract = false,
    bool includeUnassigned = false,
  }) async {
    final payload = <String, dynamic>{
      'max_lots': maxLots,
      'window_index': windowIndex,
      'force_reextract': forceReextract,
      'include_unassigned': includeUnassigned,
      'lot_ids': ?lotIds,
    };
    final resp = await HttpAuthClient.post(
      _uri('/$batchId/extract_lots'),
      body: jsonEncode(payload),
      timeout: kAiTimeout,
    );
    final data = _decodeJsonOrThrow(resp);
    return (
      extractedLotIds: (data['extracted_lot_ids'] as List? ?? const [])
          .map((e) => e.toString())
          .toList(),
      activeLotNextWindow: (data['active_lot_next_window'] as num?)?.toInt(),
      remainingLotIds: (data['remaining_lot_ids'] as List? ?? const [])
          .map((e) => e.toString())
          .toList(),
      done: data['done'] == true,
      chunkItems: (data['chunk_items'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => SdBatchItem.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      totalItemsCount: (data['total_items_count'] as num?)?.toInt() ?? 0,
    );
  }

  // ── #10 PATCH /api/v1/sd_batches/{batchId}/items/{itemId} ─────────────────
  Future<SdBatchItem> patchItem(
    String batchId,
    String itemId,
    Map<String, dynamic> fields,
  ) async {
    final resp = await HttpAuthClient.patch(
      _uri('/$batchId/items/$itemId'),
      body: jsonEncode(fields),
      timeout: kDefaultTimeout,
    );
    final data = _decodeJsonOrThrow(resp);
    final raw = data['item'] is Map
        ? Map<String, dynamic>.from(data['item'] as Map)
        : data;
    return SdBatchItem.fromJson(raw);
  }

  // ── #11 GET /api/v1/sd_batches/{batchId}/export ───────────────────────────
  Future<String> fetchExportContent(
    String batchId, {
    required String format,
  }) async {
    final resp = await HttpAuthClient.get(
      _uri('/$batchId/export', {'format': format}),
      timeout: kAiTimeout,
    );
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      _decodeJsonOrThrow(resp);
    }
    return utf8.decode(resp.bodyBytes);
  }

  /// Authenticated export download: Web Blob via `triggerWebDownload`, Native via `Share.shareXFiles`.
  /// NEVER uses `launchUrl` (which drops Authorization headers).
  Future<String> downloadExport(
    String batchId, {
    required String format,
  }) async {
    final content = await fetchExportContent(batchId, format: format);
    final filename = 'sd_batch_$batchId.$format';
    final mime = format == 'csv' ? 'text/csv;charset=utf-8;' : 'application/json';

    if (downloadOverride != null) {
      downloadOverride!(content, filename, mime);
      return filename;
    }

    if (kIsWeb) {
      dl_impl.triggerWebDownload(content, filename, mime);
      return filename;
    }

    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/$filename');
    await file.writeAsString(content, flush: true);
    await Share.shareXFiles([XFile(file.path, mimeType: mime)]);
    return filename;
  }

  // ── #12 POST /api/v1/sd_batches/{batchId}/commit ──────────────────────────
  Future<SdCommitResult> commitBatch(
    String batchId, {
    List<String>? itemIds,
    bool applySessionLocationIfBlank = false,
    Map<String, String>? itemActions,
    bool respectRecommendedActions = false,
  }) async {
    final payload = <String, dynamic>{
      'apply_session_location_if_blank': applySessionLocationIfBlank,
      'respect_recommended_actions': respectRecommendedActions,
      'item_ids': ?itemIds,
      if (itemActions != null && itemActions.isNotEmpty) 'item_actions': itemActions,
    };
    final resp = await HttpAuthClient.post(
      _uri('/$batchId/commit'),
      body: jsonEncode(payload),
      timeout: kAiTimeout,
    );
    final data = _decodeJsonOrThrow(resp);
    return SdCommitResult.fromJson(data);
  }
}
