// batch_valuation_service.dart
//
// Estimates AI value for unvalued coins and currency in the user's collection
// using text-only Gemini calls (no photos required).
//
// DEC-013 safety guarantees:
// - Skips Sold items (R3), supplies, demos, already-valued legacy/CPG docs,
//   unvaluable sets, and recently valued items (60-day window).
// - Zero Firestore writes on HTTP 429 (no pre-HTTP 'in_progress' write, never
//   stamps 'ai_value_status': 'failed' on daily cap stops; items 21+/251+ stay
//   untouched and ready to resume tomorrow).
// - v2 meta/valuation_state checkpoint for clean next-day resume + auto-cleanup
//   of orphaned/overflow/stale v1 checkpoints.
// - Read-only previewBatch() backed by GET /api/valuation/allowance for the
//   plain-English confirmation dialog before starting.

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'http_auth_client.dart';
import '../constants.dart';
import '../utils/mint_helpers.dart';
import '../utils/sold_item.dart';
import 'auth_service.dart';
import 'coin_data_normalizer.dart';

// ── Typed exceptions ──────────────────────────────────────────────────────────

class ValuationRateLimitException implements Exception {
  final int statusCode;
  final int? dailyLimit;
  final int? usedToday;
  final String? resetsAtUtc;
  final String message;

  const ValuationRateLimitException({
    this.statusCode = 429,
    this.dailyLimit,
    this.usedToday,
    this.resetsAtUtc,
    this.message = 'Daily valuation allowance reached.',
  });

  @override
  String toString() => 'ValuationRateLimitException($statusCode): $message';
}

class ValuationAuthException implements Exception {
  final int statusCode;
  final String message;

  const ValuationAuthException({
    required this.statusCode,
    this.message = 'Authentication required for valuation.',
  });

  @override
  String toString() => 'ValuationAuthException($statusCode): $message';
}

// ── Allowance & pre-batch preview models ──────────────────────────────────────

class ValuationAllowance {
  final String tier;
  final int? dailyLimit;
  final int usedToday;
  final int? remainingToday;
  final bool isUnlimited;
  final String? resetsAtUtc;

  const ValuationAllowance({
    required this.tier,
    required this.dailyLimit,
    required this.usedToday,
    required this.remainingToday,
    required this.isUnlimited,
    this.resetsAtUtc,
  });

  factory ValuationAllowance.fromJson(Map<String, dynamic> json) {
    final isUnlimited = json['is_unlimited'] == true || json['daily_limit'] == null;
    final dailyLimit = (json['daily_limit'] as num?)?.toInt();
    final usedToday = (json['used_today'] as num?)?.toInt() ?? 0;
    final remaining = isUnlimited
        ? null
        : ((json['remaining_today'] as num?)?.toInt() ??
            math.max(0, (dailyLimit ?? 0) - usedToday));
    return ValuationAllowance(
      tier: json['tier']?.toString() ?? 'free',
      dailyLimit: dailyLimit,
      usedToday: usedToday,
      remainingToday: remaining,
      isUnlimited: isUnlimited,
      resetsAtUtc: json['resets_at_utc']?.toString(),
    );
  }
}

class BatchValuationPreview {
  final int totalEligible;
  final int fitsToday;
  final int remainingForLater;
  final int estimatedMinutesToday;
  final int? dailyLimit;
  final int usedToday;
  final int? remainingToday;
  final bool isUnlimited;
  final String? resetsAtUtc;
  final String tier;
  final double? usdLow;
  final double? usdHigh;
  final bool spendBlocked;
  final String? spendBlockMessage;

  const BatchValuationPreview({
    required this.totalEligible,
    required this.fitsToday,
    required this.remainingForLater,
    required this.estimatedMinutesToday,
    required this.dailyLimit,
    required this.usedToday,
    required this.remainingToday,
    required this.isUnlimited,
    this.resetsAtUtc,
    this.tier = 'free',
    this.usdLow,
    this.usdHigh,
    this.spendBlocked = false,
    this.spendBlockMessage,
  });

  factory BatchValuationPreview.compute({
    required int totalEligible,
    required ValuationAllowance allowance,
  }) {
    final safeTotal = math.max(0, totalEligible);
    final fits = allowance.isUnlimited
        ? safeTotal
        : math.min(safeTotal, math.max(0, allowance.remainingToday ?? 0));
    final later = math.max(0, safeTotal - fits);
    final mins = fits <= 0 ? 0 : math.max(1, (fits * 2 / 60).ceil());
    return BatchValuationPreview(
      totalEligible: safeTotal,
      fitsToday: fits,
      remainingForLater: later,
      estimatedMinutesToday: mins,
      dailyLimit: allowance.dailyLimit,
      usedToday: allowance.usedToday,
      remainingToday: allowance.remainingToday,
      isUnlimited: allowance.isUnlimited,
      resetsAtUtc: allowance.resetsAtUtc,
      tier: allowance.tier,
    );
  }
}

// ── Progress model ────────────────────────────────────────────────────────────

class BatchValuationProgress {
  final int total;
  final int completed;
  final int failed;
  final bool isRunning;
  final bool isPaused;
  final bool stoppedByCap;
  final bool canResumeToday;
  final String? pauseReason;
  final int? dailyLimit;
  final String? resetsAtUtc;
  final String? currentCoinName;

  const BatchValuationProgress({
    this.total          = 0,
    this.completed      = 0,
    this.failed         = 0,
    this.isRunning      = false,
    this.isPaused       = false,
    this.stoppedByCap   = false,
    this.canResumeToday = false,
    this.pauseReason,
    this.dailyLimit,
    this.resetsAtUtc,
    this.currentCoinName,
  });

  bool get isDone      => !isRunning && !isPaused && completed + failed >= total && total > 0;
  bool get notStarted  => total == 0 && !isRunning && !isPaused;
  int  get remaining   => (total - completed - failed).clamp(0, total);
  double get pct       => total == 0 ? 0.0 : (completed + failed) / total;

  /// "847 of 4,366 estimated"
  String get label {
    if (total == 0) return 'Not started';
    if (isDone)     return 'All $total estimated';
    return '$completed of $total estimated';
  }

  /// Rough time remaining string, e.g. "~2 hrs 14 min remaining"
  String get etaLabel {
    if (!isRunning || remaining == 0) return '';
    final seconds = remaining * 2; // 2 sec per coin
    if (seconds < 120)  return '~${seconds}s remaining';
    if (seconds < 3600) return '~${(seconds / 60).round()} min remaining';
    final hrs = seconds ~/ 3600;
    final mins = (seconds % 3600) ~/ 60;
    return '~$hrs hr${hrs > 1 ? 's' : ''} $mins min remaining';
  }

  BatchValuationProgress copyWith({
    int? total,
    int? completed,
    int? failed,
    bool? isRunning,
    bool? isPaused,
    bool? stoppedByCap,
    bool? canResumeToday,
    String? pauseReason,
    int? dailyLimit,
    String? resetsAtUtc,
    String? currentCoinName,
  }) => BatchValuationProgress(
    total:           total           ?? this.total,
    completed:       completed       ?? this.completed,
    failed:          failed          ?? this.failed,
    isRunning:       isRunning       ?? this.isRunning,
    isPaused:        isPaused        ?? this.isPaused,
    stoppedByCap:    stoppedByCap    ?? this.stoppedByCap,
    canResumeToday:  canResumeToday  ?? this.canResumeToday,
    pauseReason:     pauseReason     ?? this.pauseReason,
    dailyLimit:      dailyLimit      ?? this.dailyLimit,
    resetsAtUtc:     resetsAtUtc     ?? this.resetsAtUtc,
    currentCoinName: currentCoinName ?? this.currentCoinName,
  );
}

// ── Service ───────────────────────────────────────────────────────────────────

class BatchValuationService {
  BatchValuationService._();
  static final instance = BatchValuationService._();

  // Broadcast stream so multiple widgets can listen simultaneously
  final _controller = StreamController<BatchValuationProgress>.broadcast();
  Stream<BatchValuationProgress> get progressStream => _controller.stream;

  BatchValuationProgress _progress = const BatchValuationProgress();
  BatchValuationProgress get current => _progress;

  static const int maxCleanupAutoEnqueue = 10;
  static const int maxConsecutiveErrors = 5;
  static const int stateSchemaVersion = 2;
  static const Duration recentValuationWindow = Duration(days: 60);
  static const Duration orphanStaleAfter = Duration(days: 30);

  bool _pauseRequested = false;
  bool _running        = false;

  // ── Single-coin auto-valuation queue ────────────────────────────────────────
  final Set<String> _enqueuedOrValuedSingleIds = {};
  final Set<String> _queuedSingleDocIds = {};
  final List<_SingleValuationRequest> _singleQueue = [];
  int _cleanupEnqueuedCount = 0;
  bool _singleWorkerRunning = false;
  Completer<void>? _singleQueueIdleCompleter;

  @visibleForTesting
  Duration singleCoinDelay = const Duration(seconds: 2);

  @visibleForTesting
  Duration batchDelay = const Duration(seconds: 2);

  @visibleForTesting
  DateTime Function()? testNow;

  @visibleForTesting
  Future<Map<String, dynamic>> Function({
    required String year,
    required String denomination,
    required String mintMark,
    required String condition,
    required String programSeries,
    required String metalContent,
    required String country,
  })? testEstimateCaller;

  @visibleForTesting
  Future<void> Function(
    String uid,
    String docId,
    Map<String, dynamic> payload,
  )? testFirestoreWriter;

  @visibleForTesting
  Future<BatchTaskLoadResult> Function()? testBatchTaskLoader;

  @visibleForTesting
  Future<Map<String, dynamic>> Function(ValuationTask task)? testBatchTaskCaller;

  @visibleForTesting
  Future<void> Function(
    String collection,
    String docId,
    Map<String, dynamic> payload,
  )? testBatchDocWriter;

  @visibleForTesting
  Future<Map<String, dynamic>?> Function()? testStateReader;

  @visibleForTesting
  Future<void> Function(Map<String, dynamic> payload)? testStateWriter;

  @visibleForTesting
  Future<void> Function()? testStateDeleter;

  @visibleForTesting
  Future<ValuationAllowance> Function()? testAllowanceFetcher;

  @visibleForTesting
  void resetForTest() {
    _enqueuedOrValuedSingleIds.clear();
    _queuedSingleDocIds.clear();
    _singleQueue.clear();
    _cleanupEnqueuedCount = 0;
    _singleWorkerRunning = false;
    _singleQueueIdleCompleter = null;
    _pauseRequested = false;
    _running = false;
    _progress = const BatchValuationProgress();
    singleCoinDelay = const Duration(seconds: 2);
    batchDelay = const Duration(seconds: 2);
    testNow = null;
    testEstimateCaller = null;
    testFirestoreWriter = null;
    testBatchTaskLoader = null;
    testBatchTaskCaller = null;
    testBatchDocWriter = null;
    testStateReader = null;
    testStateWriter = null;
    testStateDeleter = null;
    testAllowanceFetcher = null;
  }

  /// Waits until any active single-coin queue drains (for tests).
  @visibleForTesting
  Future<void> waitForSingleQueueForTest() async {
    if (!_singleWorkerRunning && _singleQueue.isEmpty) return;
    _singleQueueIdleCompleter ??= Completer<void>();
    await _singleQueueIdleCompleter!.future;
  }

  DateTime _nowUtc() => (testNow?.call() ?? DateTime.now()).toUtc();

  static String _utcDateStr(DateTime dt) {
    final u = dt.toUtc();
    final m = u.month.toString().padLeft(2, '0');
    final d = u.day.toString().padLeft(2, '0');
    return '${u.year}-$m-$d';
  }

  static DateTime? _parseTimestamp(dynamic raw) {
    if (raw == null) return null;
    if (raw is DateTime) return raw.toUtc();
    if (raw is Timestamp) return raw.toDate().toUtc();
    if (raw is String) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) return null;
      return DateTime.tryParse(trimmed)?.toUtc();
    }
    return null;
  }

  /// Enqueues a single unvalued coin for background AI valuation with:
  /// - per-session deduplication by [docId]
  /// - 2-second inter-call pacing
  /// - strict [maxCleanupAutoEnqueue] (`<= 10`) storm cap when [fromCleanup] is true
  /// Returns `true` if queued, `false` if skipped.
  bool enqueueSingleCoin(
    String uid,
    String docId,
    Map<String, dynamic> coinData, {
    bool fromCleanup = false,
    bool forceRetry = false,
  }) {
    if (uid.trim().isEmpty || docId.trim().isEmpty) return false;
    final normalized = CoinDataNormalizer.normalizeCoinMap(coinData);
    if (!CoinDataNormalizer.needsValuation(normalized)) return false;
    if (!forceRetry &&
        (_enqueuedOrValuedSingleIds.contains(docId) ||
            _queuedSingleDocIds.contains(docId))) {
      return false;
    }
    if (fromCleanup && _cleanupEnqueuedCount >= maxCleanupAutoEnqueue) {
      return false;
    }

    if (fromCleanup) {
      _cleanupEnqueuedCount++;
    }
    _enqueuedOrValuedSingleIds.add(docId);
    _queuedSingleDocIds.add(docId);
    _singleQueue.add(_SingleValuationRequest(
      uid: uid,
      docId: docId,
      coinData: normalized,
    ));
    _pumpSingleQueue();
    return true;
  }

  Future<void> _pumpSingleQueue() async {
    if (_singleWorkerRunning) return;
    _singleWorkerRunning = true;
    try {
      while (_singleQueue.isNotEmpty) {
        final req = _singleQueue.removeAt(0);
        _queuedSingleDocIds.remove(req.docId);
        try {
          final data = req.coinData;
          final year = (data['Year'] ?? data['year'] ?? '').toString();
          final denom =
              (data['Denomination'] ?? data['denomination'] ?? '').toString();
          final mint = MintHelpers.readMintMark(data);
          final cond =
              (data['Condition'] ?? data['condition'] ?? '').toString();
          final series =
              (data['Program/Series'] ?? data['program_series'] ?? '')
                  .toString();
          final metal =
              (data['Metal Content'] ?? data['metal_content'] ?? '').toString();
          final country =
              (data['Country'] ?? data['country'] ?? 'United States').toString();

          final caller = testEstimateCaller ?? _callApi;
          final result = await caller(
            year: year,
            denomination: denom,
            mintMark: mint,
            condition: cond,
            programSeries: series,
            metalContent: metal,
            country: country,
          );

          final payload = buildValuationPayload(result, now: _nowUtc());
          if (payload['ai_value_status'] == 'valued' &&
              !CoinDataNormalizer.isZeroOrInvalidAiEstimate(
                  payload['AI Estimated Value'])) {
            final writer = testFirestoreWriter ??
                (String uid, String docId, Map<String, dynamic> writeData) async {
                  final path = AuthService.coinsPath.isNotEmpty
                      ? AuthService.coinsPath
                      : 'users/$uid/coins';
                  await FirebaseFirestore.instance
                      .collection(path)
                      .doc(docId)
                      .set(writeData, SetOptions(merge: true));
                };
            await writer(req.uid, req.docId, payload);
          }
        } on ValuationRateLimitException catch (e) {
          // DEC-013 Item 2: Stop single-coin background queue immediately on 429
          debugPrint('[BatchValuation] Single-coin queue paused on daily cap: $e');
          _singleQueue.clear();
          _queuedSingleDocIds.clear();
          break;
        } on ValuationAuthException catch (e) {
          debugPrint('[BatchValuation] Single-coin queue stopped on auth error: $e');
          _singleQueue.clear();
          _queuedSingleDocIds.clear();
          break;
        } catch (e) {
          // Never write $0.00 or '0' on API errors (401/500/timeout).
          debugPrint('[BatchValuation] Single-coin auto-valuation skipped (${req.docId}): $e');
        }

        if (_singleQueue.isNotEmpty && singleCoinDelay > Duration.zero) {
          await Future.delayed(singleCoinDelay);
        }
      }
    } finally {
      _singleWorkerRunning = false;
      _singleQueueIdleCompleter?.complete();
      _singleQueueIdleCompleter = null;
    }
  }

  /// Resolves the Firestore collection path for a valuation task.
  /// Banknotes ('currency') route to [AuthService.currencyPath]; coins/sets
  /// route to [AuthService.coinsPath].
  @visibleForTesting
  static String collectionPathForTask(
    String collection, {
    String? coinsPathOverride,
    String? currencyPathOverride,
  }) =>
      collection == 'currency'
          ? (currencyPathOverride ?? AuthService.currencyPath)
          : (coinsPathOverride ?? AuthService.coinsPath);

  /// DEC-013 Items 1 & 4: Unified skip predicate shared by coins and currency.
  /// Skips:
  /// - Sold items (R3), supplies, and demo items
  /// - Uncataloged sets already marked 'unvaluable'
  /// - Items that already have a valid CPG Retail or AI Estimated Value (legacy or canonical)
  /// - Items marked ai_value_status == 'valued' without an explicit bogus '$0.00'/'Pending' value
  /// - Items valued recently (within [recentWindow], default 60 days)
  @visibleForTesting
  static bool shouldSkipValuation(
    Map<String, dynamic> data, {
    DateTime? now,
    Duration recentWindow = recentValuationWindow,
  }) {
    if (isSoldItem(data)) return true; // R3: never re-value Sold items
    if (data['is_demo'] == true) return true;
    if (data['is_supply'] == true ||
        data['item_type']?.toString().trim().toLowerCase() == 'supply') {
      return true;
    }

    final status = data['ai_value_status']?.toString().trim().toLowerCase() ?? '';
    if (status == 'unvaluable') return true;

    // Any valid positive CPG Retail or AI Estimated Value (including legacy docs without ai_value_status)
    if (!CoinDataNormalizer.needsValuation(data)) return true;

    // Preserve unit-test & minimal-fixture contract: ai_value_status == 'valued' with no explicit bogus estimate
    final hasAnyEstField = data.containsKey('AI Estimated Value') ||
        data.containsKey('ai_estimated_value') ||
        data.containsKey('estimated_value');
    if (status == 'valued' && !hasAnyEstField) return true;

    // Recent valuation freshness guard (60-day window on ai_value_as_of / priceLastUpdated)
    if (status != 'failed' && status != 'pending') {
      final nowUtc = (now ?? DateTime.now()).toUtc();
      final ts = _parseTimestamp(data['ai_value_as_of']) ??
          _parseTimestamp(data['priceLastUpdated']);
      if (ts != null && nowUtc.difference(ts) < recentWindow && status == 'valued') {
        return true;
      }
    }

    return false;
  }

  /// DEC-013 Item 5: Detects orphaned/corrupt/stale meta/valuation_state docs
  /// (such as legacy v1 overflow docs where completed + failed >= total, or
  /// legacy v1 docs older than [staleAfter]).
  @visibleForTesting
  static bool isOrphanedValuationState(
    Map<String, dynamic> data, {
    DateTime? now,
    Duration staleAfter = orphanStaleAfter,
  }) {
    final completed = (data['completed'] as num?)?.toInt() ?? 0;
    final failed    = (data['failed']    as num?)?.toInt() ?? 0;
    final total     = (data['total']     as num?)?.toInt() ?? 0;

    if (total <= 0 || completed < 0 || failed < 0) return true;
    if ((completed + failed) >= total) return true;

    final schemaVersion = (data['schemaVersion'] as num?)?.toInt();
    if (schemaVersion == null) {
      final updatedAt = _parseTimestamp(data['updatedAt']);
      if (updatedAt == null) return true;
      final nowUtc = (now ?? DateTime.now()).toUtc();
      if (nowUtc.difference(updatedAt) > staleAfter) return true;
    }

    return false;
  }

  /// Extracts a [ValuationTask] from a coin/set document map, or returns `null`
  /// if the document should be skipped (Sold, supply, demo, already valued, or recent).
  @visibleForTesting
  static ValuationTask? buildCoinTask(
    String docId,
    Map<String, dynamic> data, {
    DateTime? now,
  }) {
    if (shouldSkipValuation(data, now: now)) return null;

    final year    = data['Year']?.toString()           ?? '';
    final denom   = data['Denomination']?.toString()   ?? '';
    final mint    = MintHelpers.readMintMark(data);
    final cond    = data['Condition']?.toString()      ?? '';
    final series  = data['Program/Series']?.toString() ?? '';
    final metal   = data['Metal Content']?.toString()  ?? '';
    final country = data['Country']?.toString()        ?? 'USA';
    final isSet   = data['is_set'] == true || denom.toLowerCase() == 'set' || data['item_type'] == 'set';

    final mintStr = mint.isNotEmpty && mint != 'None' ? '-$mint' : '';
    final coinName = [
      if (year.isNotEmpty) '$year$mintStr',
      if (series.isNotEmpty && isSet) series else if (denom.isNotEmpty) denom,
    ].join(' ').trim();

    return ValuationTask(
      collection: 'coins',
      docId: docId,
      itemType: isSet ? 'set' : 'coin',
      name: coinName.isEmpty ? 'Unknown item' : coinName,
      year: year,
      denomination: denom,
      condition: cond,
      country: country,
      details: 'Program: $series, Metal: $metal',
      extraData: {
        'mint_mark': mint,
        'program_series': series,
        'metal_content': metal,
        'is_set': isSet,
      },
    );
  }

  /// Extracts a [ValuationTask] from a currency/banknote document map, or returns `null`
  /// if the document should be skipped (Sold, supply, demo, already valued, or recent).
  @visibleForTesting
  static ValuationTask? buildCurrencyTask(
    String docId,
    Map<String, dynamic> data, {
    DateTime? now,
  }) {
    if (shouldSkipValuation(data, now: now)) return null;

    final year    = data['Year']?.toString()          ?? '';
    final denom   = data['Denomination']?.toString()  ?? '';
    final cond    = data['Condition']?.toString()     ?? '';
    final country = data['Country']?.toString()       ?? 'USA';
    final desc    = data['Description']?.toString()   ?? '';
    final issuer  = data['Series/Issuer']?.toString() ?? '';
    final notes   = data['Personal Notes']?.toString() ?? '';

    final name = desc.isNotEmpty ? desc : '$denom Banknote';

    return ValuationTask(
      collection: 'currency',
      docId: docId,
      itemType: 'banknote',
      name: name,
      year: year,
      denomination: denom,
      condition: cond,
      country: country,
      details: 'Issuer/Series: $issuer. Notes: $notes',
    );
  }

  /// Builds the Firestore merge payload for a completed valuation response,
  /// populating both legacy snake_case keys and Golden Schema `'AI Estimated Value'`.
  @visibleForTesting
  static Map<String, dynamic> buildValuationPayload(
    Map<String, dynamic> result, {
    DateTime? now,
  }) {
    final estimatedText = result['estimated_value'] ?? 'Pending';
    final numericMedian = result['numeric_median'];
    final numericVal = numericMedian is num ? numericMedian.toDouble() : null;
    final hasInvalidText =
        CoinDataNormalizer.isZeroOrInvalidAiEstimate(estimatedText);
    final hasInvalidNumeric = numericVal == null || numericVal <= 0.0;

    // Never persist "$0.00" or 0 as a 'valued' estimate.
    if (hasInvalidText && hasInvalidNumeric) {
      return <String, dynamic>{
        'ai_value_status': 'pending',
        'ai_estimated_value': 'Pending',
        'AI Estimated Value': 'Pending',
        'ai_value_source': result['source'] ?? 'text_estimator',
        'ai_value_basis': result['basis'] ?? '',
        'ai_value_confidence': result['confidence'] ?? 'LOW',
        'ai_needs_photo': result['needs_photo'] ?? true,
        'ai_value_as_of': (now ?? DateTime.now()).toUtc().toIso8601String(),
      };
    }

    final status = result['ai_value_status']?.toString() ?? 'valued';
    final safeText = hasInvalidText && numericVal != null && numericVal > 0
        ? '\$${numericVal.toStringAsFixed(2)}'
        : estimatedText.toString();
    final payload = <String, dynamic>{
      'ai_value_status':     status,
      'ai_estimated_value':  safeText,
      'AI Estimated Value':  safeText,
      'ai_value_source':     result['source'] ?? 'text_estimator',
      'ai_value_basis':      result['basis'] ?? '',
      'ai_value_confidence': result['confidence'] ?? 'LOW',
      'ai_needs_photo':      result['needs_photo'] ?? true,
      'ai_value_as_of':      (now ?? DateTime.now()).toUtc().toIso8601String(),
    };

    if (numericVal != null && numericVal > 0) {
      payload['estimated_value'] = numericVal;
    }
    if (result['low'] != null && (result['low'] as num) > 0) {
      payload['ai_value_low'] = (result['low'] as num).toDouble();
    }
    if (result['high'] != null && (result['high'] as num) > 0) {
      payload['ai_value_high'] = (result['high'] as num).toDouble();
    }
    return payload;
  }

  /// Computes initial run progress when starting or resuming a batch.
  /// When resuming a paused batch (`previous.isPaused && previous.completed > 0`),
  /// already-valued items have been filtered out of `pendingTaskCount`, so `total`
  /// is reconstructed as `previous.completed + pendingTaskCount` (preventing
  /// `completed > total` overflow). Previously failed items are still included in
  /// `pendingTaskCount` for retry, so `failed` resets to `0` at the start of the pass.
  @visibleForTesting
  static BatchValuationProgress computeInitialRunProgress({
    required BatchValuationProgress previous,
    required int pendingTaskCount,
    required int totalCollectionCount,
  }) {
    if (pendingTaskCount == 0) {
      return BatchValuationProgress(
        total: totalCollectionCount,
        completed: totalCollectionCount,
        failed: 0,
        isRunning: false,
        isPaused: false,
      );
    }
    final resuming = previous.isPaused && previous.completed > 0;
    final completed = resuming ? previous.completed : 0;
    final total = completed + pendingTaskCount;
    return BatchValuationProgress(
      total: total,
      completed: completed,
      failed: 0,
      isRunning: true,
      isPaused: false,
    );
  }

  // ── Public API ─────────────────────────────────────────────────────────────

  /// DEC-013 Item 3: Read-only pre-start check fetching eligible unvalued items
  /// and the user's current daily allowance via GET /api/valuation/allowance.
  Future<Map<String, dynamic>> Function(int count)? testSpendPreviewFetcher;

  Future<BatchValuationPreview> previewBatch() async {
    final loaded = await _loadPendingTasks();
    final allowance = await fetchAllowance();
    final base = BatchValuationPreview.compute(
      totalEligible: loaded.tasks.length,
      allowance: allowance,
    );
    final runCount = base.fitsToday > 0 ? base.fitsToday : base.totalEligible;
    try {
      final spend = await _fetchSpendPreview(runCount);
      final allowed = spend['allowed'] == true;
      final low = (spend['usd_low'] as num?)?.toDouble();
      final high = (spend['usd_high'] as num?)?.toDouble();
      return BatchValuationPreview(
        totalEligible: base.totalEligible,
        fitsToday: base.fitsToday,
        remainingForLater: base.remainingForLater,
        estimatedMinutesToday: base.estimatedMinutesToday,
        dailyLimit: base.dailyLimit,
        usedToday: base.usedToday,
        remainingToday: base.remainingToday,
        isUnlimited: base.isUnlimited,
        resetsAtUtc: base.resetsAtUtc,
        tier: base.tier,
        usdLow: low,
        usdHigh: high,
        spendBlocked: !allowed,
        spendBlockMessage: spend['message']?.toString(),
      );
    } catch (_) {
      return BatchValuationPreview(
        totalEligible: base.totalEligible,
        fitsToday: base.fitsToday,
        remainingForLater: base.remainingForLater,
        estimatedMinutesToday: base.estimatedMinutesToday,
        dailyLimit: base.dailyLimit,
        usedToday: base.usedToday,
        remainingToday: base.remainingToday,
        isUnlimited: base.isUnlimited,
        resetsAtUtc: base.resetsAtUtc,
        tier: base.tier,
        spendBlocked: true,
        spendBlockMessage:
            'This estimate would pass the daily AI spend cap. A founder override is required before this run can start.',
      );
    }
  }

  Future<Map<String, dynamic>> _fetchSpendPreview(int count) async {
    if (testSpendPreviewFetcher != null) {
      return testSpendPreviewFetcher!(count);
    }
    final response = await HttpAuthClient.get(
      Uri.parse('$kApiBaseUrl/api/valuation/spend_preview?count=$count'),
    ).timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      throw Exception('Spend preview failed');
    }
    final decoded = jsonDecode(response.body);
    if (decoded is Map<String, dynamic>) return decoded;
    throw Exception('Spend preview failed');
  }

  /// Fetches read-only daily valuation allowance from GET /api/valuation/allowance.
  Future<ValuationAllowance> fetchAllowance() async {
    if (testAllowanceFetcher != null) {
      return testAllowanceFetcher!();
    }
    final response = await HttpAuthClient.get(
      Uri.parse('$kApiBaseUrl/api/valuation/allowance'),
    ).timeout(const Duration(seconds: 15));

    if (response.statusCode == 401 || response.statusCode == 403) {
      throw ValuationAuthException(
        statusCode: response.statusCode,
        message: 'Sign in with a registered account to estimate values.',
      );
    }
    if (response.statusCode != 200) {
      throw Exception('Allowance check failed (HTTP ${response.statusCode})');
    }
    return ValuationAllowance.fromJson(
      jsonDecode(response.body) as Map<String, dynamic>,
    );
  }

  /// Start (or resume) the batch valuation for the current user's collection.
  /// Safe to call multiple times — ignored if already running.
  Future<void> start() async {
    if (_running) return;
    _running        = true;
    _pauseRequested = false;
    await _run();
  }

  void pause() {
    _pauseRequested = true;
    _emit(_progress.copyWith(
      isPaused: true,
      isRunning: false,
      stoppedByCap: false,
      canResumeToday: true,
      pauseReason: 'user',
    ));
    _persistProgress(status: 'paused_user');  // save immediately on pause
  }

  void resume() {
    if (_running) return;
    _pauseRequested = false;
    start();
  }

  /// Restore previously saved progress from Firestore.
  /// Automatically deletes orphaned/overflow/stale v1 docs (DEC-013 Item 5)
  /// and detects next-day readiness after a daily-cap pause (DEC-013 Item 4).
  Future<void> restoreFromFirestore({DateTime? now}) async {
    final nowUtc = (now ?? _nowUtc()).toUtc();
    Map<String, dynamic>? data;
    try {
      if (testStateReader != null) {
        data = await testStateReader!();
      } else {
        final userEmail = AuthService.userEmail;
        if (userEmail.isEmpty) return;
        final doc = await FirebaseFirestore.instance
            .collection('users').doc(userEmail)
            .collection('meta').doc('valuation_state')
            .get();
        if (!doc.exists) return;
        data = doc.data();
      }
      if (data == null) return;

      // DEC-013 Item 5: Auto-clean orphaned/invalid/stale v1 checkpoints
      if (isOrphanedValuationState(data, now: nowUtc)) {
        debugPrint('[BatchValuation] Cleared orphaned meta/valuation_state checkpoint');
        await clearPersisted();
        _emit(const BatchValuationProgress());
        return;
      }

      final completed   = (data['completed']  as num?)?.toInt() ?? 0;
      final failed      = (data['failed']     as num?)?.toInt() ?? 0;
      final total       = (data['total']      as num?)?.toInt() ?? 0;
      final status      = data['status']?.toString().trim().toLowerCase() ?? 'paused_user';
      final dailyLimit  = (data['dailyLimit'] as num?)?.toInt();
      final resetsAtUtc = data['resetsAtUtc']?.toString();
      final lastRunDate = data['lastRunDateUtc']?.toString();

      final isCapPaused = status == 'paused_cap';
      final resetsDt = _parseTimestamp(resetsAtUtc);
      final pastReset = (resetsDt != null && !nowUtc.isBefore(resetsDt)) ||
          (lastRunDate != null && lastRunDate.isNotEmpty && lastRunDate != _utcDateStr(nowUtc));

      final stoppedByCap = isCapPaused && !pastReset;
      final canResumeToday = !stoppedByCap;

      _emit(BatchValuationProgress(
        total:          total,
        completed:      completed,
        failed:         failed,
        isRunning:      false,
        isPaused:       true,
        stoppedByCap:   stoppedByCap,
        canResumeToday: canResumeToday,
        pauseReason:    isCapPaused ? 'daily_cap' : 'user',
        dailyLimit:     dailyLimit,
        resetsAtUtc:    resetsAtUtc,
      ));
    } catch (e) {
      debugPrint('[BatchValuation] Failed to restore progress: $e');
    }
  }

  Future<BatchTaskLoadResult> _loadPendingTasks() async {
    if (testBatchTaskLoader != null) {
      return testBatchTaskLoader!();
    }
    final nowUtc = _nowUtc();
    final coinsRef = FirebaseFirestore.instance.collection(AuthService.coinsPath);
    final currencyRef = FirebaseFirestore.instance.collection(AuthService.currencyPath);

    final coinsSnap = await coinsRef.get();
    final unsoldCoins = coinsSnap.docs.where((d) => !isSoldItem(d.data())).toList();
    final List<ValuationTask> tasks = [];

    for (final doc in unsoldCoins) {
      final task = buildCoinTask(doc.id, doc.data(), now: nowUtc);
      if (task != null) tasks.add(task);
    }

    final currencySnap = await currencyRef.get();
    final unsoldCurrency = currencySnap.docs.where((d) => !isSoldItem(d.data())).toList();
    for (final doc in unsoldCurrency) {
      final task = buildCurrencyTask(doc.id, doc.data(), now: nowUtc);
      if (task != null) tasks.add(task);
    }

    return BatchTaskLoadResult(
      tasks: tasks,
      totalCollectionCount: unsoldCoins.length + unsoldCurrency.length,
    );
  }

  Future<void> _writeTaskDoc(
    ValuationTask task,
    Map<String, dynamic> payload,
  ) async {
    if (testBatchDocWriter != null) {
      await testBatchDocWriter!(task.collection, task.docId, payload);
      return;
    }
    final docRef = FirebaseFirestore.instance
        .collection(collectionPathForTask(task.collection))
        .doc(task.docId);
    await docRef.set(payload, SetOptions(merge: true));
  }

  Future<Map<String, dynamic>> _callTaskApi(ValuationTask task) async {
    if (testBatchTaskCaller != null) {
      return testBatchTaskCaller!(task);
    }
    if (task.collection == 'coins') {
      final ed = task.extraData ?? {};
      return _callApi(
        year: task.year,
        denomination: task.denomination,
        mintMark: ed['mint_mark'] ?? '',
        condition: task.condition,
        programSeries: ed['program_series'] ?? '',
        metalContent: ed['metal_content'] ?? '',
        country: task.country,
      );
    }
    return _callGeneralApi(
      itemType: task.itemType,
      name: task.name,
      year: task.year,
      denomination: task.denomination,
      condition: task.condition,
      country: task.country,
      details: task.details,
    );
  }

  Future<void> _run() async {
    final loaded = await _loadPendingTasks();
    final tasks = loaded.tasks;

    final initialProgress = computeInitialRunProgress(
      previous: _progress,
      pendingTaskCount: tasks.length,
      totalCollectionCount: loaded.totalCollectionCount,
    );
    final total   = initialProgress.total;
    int completed = initialProgress.completed;
    int failed    = initialProgress.failed;
    int consecutiveErrors = 0;

    _emit(initialProgress);

    if (tasks.isEmpty) {
      _running = false;
      await clearPersisted();
      return;
    }

    for (int idx = 0; idx < tasks.length; idx++) {
      final task = tasks[idx];
      if (_pauseRequested) {
        _running = false;
        _emit(_progress.copyWith(
          isRunning: false,
          isPaused: true,
          stoppedByCap: false,
          canResumeToday: true,
          pauseReason: 'user',
        ));
        await _persistProgress(
          status: 'paused_user',
          remaining: tasks.length - idx,
        );
        return;
      }

      _emit(_progress.copyWith(
        total: total,
        completed: completed,
        failed: failed,
        isRunning: true,
        isPaused: false,
        stoppedByCap: false,
        currentCoinName: task.name,
      ));

      try {
        // DEC-013 Item 2: Call backend FIRST with ZERO pre-HTTP Firestore writes.
        // If HTTP 429 occurs, this item and all remaining items remain untouched.
        final result = await _callTaskApi(task);

        // Persist canonical status and values only after a successful 200 response
        final payload = buildValuationPayload(result, now: _nowUtc());
        await _writeTaskDoc(task, payload);
        completed++;
        consecutiveErrors = 0;
      } on ValuationRateLimitException catch (e) {
        // DEC-013 Item 2: Never stamp 'failed' on HTTP 429; leave items idx..N untouched.
        debugPrint('[BatchValuation] Daily cap reached at task ${idx + 1}/${tasks.length}: $e');
        _running = false;
        final remaining = tasks.length - idx;
        _emit(BatchValuationProgress(
          total:          total,
          completed:      completed,
          failed:         failed,
          isRunning:      false,
          isPaused:       true,
          stoppedByCap:   true,
          canResumeToday: false,
          pauseReason:    'daily_cap',
          dailyLimit:     e.dailyLimit,
          resetsAtUtc:    e.resetsAtUtc,
        ));
        await _persistProgress(
          status:      'paused_cap',
          remaining:   remaining,
          dailyLimit:  e.dailyLimit,
          resetsAtUtc: e.resetsAtUtc,
        );
        return;
      } on ValuationAuthException catch (e) {
        // Never stamp 'failed' across collection on auth/session expiry
        debugPrint('[BatchValuation] Auth error stopping batch cleanly: $e');
        _running = false;
        _emit(BatchValuationProgress(
          total:          total,
          completed:      completed,
          failed:         failed,
          isRunning:      false,
          isPaused:       true,
          stoppedByCap:   false,
          canResumeToday: true,
          pauseReason:    'auth_error',
        ));
        await _persistProgress(
          status:    'paused_user',
          remaining: tasks.length - idx,
        );
        return;
      } catch (e) {
        debugPrint('[BatchValuation] Error on task (${task.collection}/${task.docId}): $e');
        try {
          await _writeTaskDoc(task, {
            'ai_value_status': 'failed',
            'ai_value_error':  e.toString(),
          });
        } catch (_) {}
        failed++;
        consecutiveErrors++;

        if (consecutiveErrors >= maxConsecutiveErrors) {
          debugPrint('[BatchValuation] Circuit breaker tripped after $consecutiveErrors consecutive errors');
          _running = false;
          _emit(BatchValuationProgress(
            total:          total,
            completed:      completed,
            failed:         failed,
            isRunning:      false,
            isPaused:       true,
            stoppedByCap:   false,
            canResumeToday: true,
            pauseReason:    'network_error',
          ));
          await _persistProgress(
            status:    'paused_user',
            remaining: tasks.length - idx - 1,
          );
          return;
        }
      }

      _emit(BatchValuationProgress(
        total: total,
        completed: completed,
        failed: failed,
        isRunning: true,
        isPaused: false,
      ));
      // Persist progress so the Resume banner survives a page refresh
      await _persistProgress(
        status: 'running',
        remaining: tasks.length - idx - 1,
      );

      // 2-second throttle between API calls
      if (batchDelay > Duration.zero && idx < tasks.length - 1) {
        await Future.delayed(batchDelay);
      }
    }

    _running = false;
    _emit(BatchValuationProgress(
      total: total,
      completed: completed,
      failed: failed,
      isRunning: false,
      isPaused: false,
      stoppedByCap: false,
      canResumeToday: false,
    ));
    // All done — clear persisted state so Resume banner doesn't reappear
    await clearPersisted();
  }

  static ValuationRateLimitException _parseRateLimitException(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) {
        final detail = decoded['detail'];
        if (detail is Map<String, dynamic>) {
          return ValuationRateLimitException(
            statusCode:  429,
            dailyLimit:  (detail['daily_limit'] as num?)?.toInt(),
            usedToday:   (detail['used_today'] as num?)?.toInt(),
            resetsAtUtc: detail['resets_at_utc']?.toString(),
            message:     detail['message']?.toString() ?? 'Daily valuation allowance reached.',
          );
        }
        if (detail is String && detail.isNotEmpty) {
          return ValuationRateLimitException(statusCode: 429, message: detail);
        }
      }
    } catch (_) {}
    return const ValuationRateLimitException(statusCode: 429);
  }

  Future<Map<String, dynamic>> _callApi({
    required String year,
    required String denomination,
    required String mintMark,
    required String condition,
    required String programSeries,
    required String metalContent,
    required String country,
  }) async {
    final response = await HttpAuthClient.post(
      Uri.parse('$kApiBaseUrl/api/estimate_value_text'),
      body: jsonEncode({
        'year':           year,
        'denomination':   denomination,
        'mint_mark':      mintMark,
        'condition':      condition,
        'program_series': programSeries,
        'metal_content':  metalContent,
        'country':        country,
      }),
    ).timeout(const Duration(seconds: 30));

    if (response.statusCode == 429) {
      throw _parseRateLimitException(response.body);
    }
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw ValuationAuthException(
        statusCode: response.statusCode,
        message: 'API ${response.statusCode}: ${response.body}',
      );
    }
    if (response.statusCode != 200) {
      throw Exception('API ${response.statusCode}: ${response.body}');
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> _callGeneralApi({
    required String itemType,
    required String name,
    required String year,
    required String denomination,
    required String condition,
    required String country,
    required String details,
  }) async {
    final response = await HttpAuthClient.post(
      Uri.parse('$kApiBaseUrl/api/estimate_value_general'),
      body: jsonEncode({
        'item_type':    itemType,
        'name':         name,
        'year':         year,
        'denomination': denomination,
        'condition':    condition,
        'country':      country,
        'details':      details,
      }),
    ).timeout(const Duration(seconds: 30));

    if (response.statusCode == 429) {
      throw _parseRateLimitException(response.body);
    }
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw ValuationAuthException(
        statusCode: response.statusCode,
        message: 'API ${response.statusCode}: ${response.body}',
      );
    }
    if (response.statusCode != 200) {
      throw Exception('API ${response.statusCode}: ${response.body}');
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  void _emit(BatchValuationProgress p) {
    _progress = p;
    if (!_controller.isClosed) _controller.add(p);
  }

  // ── Firestore persistence ─────────────────────────────────────────────────

  /// Saves current progress to Firestore (full non-merge overwrite, v2 schema)
  /// so next-day resume survives page refresh and safely replaces any orphan doc.
  Future<void> _persistProgress({
    String status = 'running',
    int? remaining,
    int? dailyLimit,
    String? resetsAtUtc,
  }) async {
    final nowUtc = _nowUtc();
    final rem = remaining ?? _progress.remaining;
    final payload = <String, dynamic>{
      'schemaVersion':  stateSchemaVersion,
      'status':         status,
      'completed':      _progress.completed,
      'failed':         _progress.failed,
      'total':          _progress.total,
      'remaining':      rem,
      'lastRunDateUtc': _utcDateStr(nowUtc),
      'updatedAt': testStateWriter != null
          ? nowUtc.toIso8601String()
          : FieldValue.serverTimestamp(),
    };
    if (dailyLimit != null) payload['dailyLimit'] = dailyLimit;
    if (resetsAtUtc != null) payload['resetsAtUtc'] = resetsAtUtc;

    try {
      if (testStateWriter != null) {
        await testStateWriter!(payload);
        return;
      }
      final userEmail = AuthService.userEmail;
      if (userEmail.isEmpty) return;
      await FirebaseFirestore.instance
          .collection('users').doc(userEmail)
          .collection('meta').doc('valuation_state')
          .set(payload);
    } catch (e) {
      debugPrint('[BatchValuation] Failed to persist progress: $e');
    }
  }

  /// Removes the persisted state document — called when valuation finishes or
  /// when an orphaned checkpoint is auto-cleaned.
  Future<void> clearPersisted() async {
    try {
      if (testStateDeleter != null) {
        await testStateDeleter!();
        return;
      }
      final userEmail = AuthService.userEmail;
      if (userEmail.isEmpty) return;
      await FirebaseFirestore.instance
          .collection('users').doc(userEmail)
          .collection('meta').doc('valuation_state')
          .delete();
    } catch (e) {
      debugPrint('[BatchValuation] Failed to clear persisted state: $e');
    }
  }

  void dispose() => _controller.close();
}

@visibleForTesting
class BatchTaskLoadResult {
  final List<ValuationTask> tasks;
  final int totalCollectionCount;

  const BatchTaskLoadResult({
    required this.tasks,
    required this.totalCollectionCount,
  });
}

@visibleForTesting
class ValuationTask {
  final String collection; // 'coins' or 'currency'
  final String docId;
  final String itemType;
  final String name;
  final String year;
  final String denomination;
  final String condition;
  final String country;
  final String details;
  final Map<String, dynamic>? extraData;

  ValuationTask({
    required this.collection,
    required this.docId,
    required this.itemType,
    required this.name,
    required this.year,
    required this.denomination,
    required this.condition,
    required this.country,
    required this.details,
    this.extraData,
  });
}

class _SingleValuationRequest {
  final String uid;
  final String docId;
  final Map<String, dynamic> coinData;

  const _SingleValuationRequest({
    required this.uid,
    required this.docId,
    required this.coinData,
  });
}
