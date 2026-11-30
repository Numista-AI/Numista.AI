import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/services/batch_valuation_service.dart';
import 'package:numista_ai/widgets/batch_valuation_confirm_dialog.dart';
import 'package:numista_ai/widgets/header_stats_bar.dart';

// ignore: subtype_of_sealed_class
class _FakeQueryDoc extends Fake implements QueryDocumentSnapshot {
  @override
  final String id;
  final Map<String, dynamic> _data;

  _FakeQueryDoc(this.id, this._data);

  @override
  Object data() => _data;
}

void main() {
  setUp(() {
    BatchValuationService.instance.resetForTest();
  });

  tearDown(() {
    BatchValuationService.instance.resetForTest();
  });

  group('T1 — Skip legacy, CPG, Sold, supply, demo, unvaluable, and recent items', () {
    test('legacy Greysheet/AI-valued coins without ai_value_status are skipped (AJ shape)', () {
      // Exact AJ legacy coin shape (AI Estimated Value + cpgRetail, ai_value_status == null)
      final ajLegacyCoin = {
        'Year': '1954',
        'Denomination': 'Half Dollar',
        'AI Estimated Value': r'$47.00',
        'ai_value_status': null,
        'cpgRetail': 47.0,
        'priceLastUpdated': '2026-10-29T18:07:28.169001+00:00',
      };
      expect(BatchValuationService.buildCoinTask('aj-1', ajLegacyCoin), isNull);

      // AI-only legacy coin without ai_value_status
      final aiOnlyLegacy = {
        'Year': '1921',
        'Denomination': 'Dollar',
        'AI Estimated Value': r'$25 - $35',
      };
      expect(BatchValuationService.buildCoinTask('aj-2', aiOnlyLegacy), isNull);

      // CPG-only legacy coin without AI Estimated Value
      final cpgOnlyLegacy = {
        'Year': '1964',
        'Denomination': 'Quarter',
        'cpgRetail': 8.5,
      };
      expect(BatchValuationService.buildCoinTask('aj-3', cpgOnlyLegacy), isNull);
    });

    test('Sold, supply, demo, unvaluable, and recently valued items are skipped', () {
      final now = DateTime.utc(2026, 11, 29, 12, 0);
      expect(
        BatchValuationService.buildCoinTask('sold-1', {'Year': '1921', 'status': 'sold'}, now: now),
        isNull,
      );
      expect(
        BatchValuationService.buildCoinTask('sup-1', {'Denomination': 'Album', 'item_type': 'supply'}, now: now),
        isNull,
      );
      expect(
        BatchValuationService.buildCoinTask('demo-1', {'Year': '1921', 'is_demo': true}, now: now),
        isNull,
      );
      expect(
        BatchValuationService.buildCoinTask('unval-1', {'Year': '2026', 'ai_value_status': 'unvaluable'}, now: now),
        isNull,
      );
      expect(
        BatchValuationService.buildCoinTask(
          'recent-1',
          {
            'Year': '1921',
            'Denomination': 'Dollar',
            'AI Estimated Value': r'$30 - $40',
            'ai_value_status': 'valued',
            'ai_value_as_of': '2026-11-19T12:00:00Z',
          },
          now: now,
        ),
        isNull,
      );
    });

    test('unvalued DEC-011 coin and unvalued banknote are queued; valued banknote is skipped', () {
      final dec011Coin = {
        'Year': '1981',
        'Denomination': 'Susan B. Anthony Dollar',
        'Mint Mark': 'S',
        'Condition': 'ch proof',
        'AI Estimated Value': null,
        'cpgRetail': null,
        'ai_value_status': null,
        'manifest_sha8': '0b9bd5ee',
      };
      final coinTask = BatchValuationService.buildCoinTask('dec011-1', dec011Coin);
      expect(coinTask, isNotNull);
      expect(coinTask!.docId, equals('dec011-1'));

      final valuedNote = {
        'Year': '1935A',
        'Denomination': r'$1',
        'AI Estimated Value': r'$50 - $75',
        'ai_value_status': null,
      };
      expect(BatchValuationService.buildCurrencyTask('note-valued', valuedNote), isNull);

      final unvaluedNote = {
        'Year': '1935A',
        'Denomination': r'$1',
        'Description': '1935A Silver Certificate',
        'AI Estimated Value': null,
        'ai_value_status': null,
      };
      final noteTask = BatchValuationService.buildCurrencyTask('note-unvalued', unvaluedNote);
      expect(noteTask, isNotNull);
      expect(noteTask!.collection, equals('currency'));
    });
  });

  group('T2 — HTTP 429 at item 21 leaves items 21+ untouched and zero failed stamps', () {
    test('429 at item 21 stops immediately, zero writes to items 21..25, failed == 0, v2 paused_cap saved', () async {
      final svc = BatchValuationService.instance;
      svc.batchDelay = Duration.zero;
      svc.testNow = () => DateTime.utc(2026, 11, 29, 15, 0);

      final tasks = List.generate(
        25,
        (i) => ValuationTask(
          collection: 'coins',
          docId: 'coin-${i + 1}',
          itemType: 'coin',
          name: 'Coin #${i + 1}',
          year: '1921',
          denomination: 'Dollar',
          condition: 'XF',
          country: 'USA',
          details: '',
        ),
      );

      final calledIds = <String>[];
      final writtenDocs = <String, List<Map<String, dynamic>>>{};
      Map<String, dynamic>? persistedState;
      bool deletedState = false;

      svc.testBatchTaskLoader = () async => BatchTaskLoadResult(
            tasks: tasks,
            totalCollectionCount: 25,
          );
      svc.testBatchTaskCaller = (task) async {
        calledIds.add(task.docId);
        if (calledIds.length >= 21) {
          throw const ValuationRateLimitException(
            statusCode: 429,
            dailyLimit: 20,
            usedToday: 20,
            resetsAtUtc: '2026-11-30T00:00:00Z',
            message: 'Daily valuation allowance reached.',
          );
        }
        return {
          'estimated_value': r'$25 - $35',
          'confidence': 'HIGH',
          'basis': 'Test comp',
          'source': 'text_estimator',
          'ai_value_status': 'valued',
        };
      };
      svc.testBatchDocWriter = (col, docId, payload) async {
        writtenDocs.putIfAbsent(docId, () => []).add(Map<String, dynamic>.from(payload));
      };
      svc.testStateWriter = (payload) async {
        persistedState = Map<String, dynamic>.from(payload);
      };
      svc.testStateDeleter = () async {
        deletedState = true;
      };

      await svc.start();

      // Exactly 21 API attempts (items 1..20 succeeded, item 21 returned 429; items 22..25 never called)
      expect(calledIds.length, equals(21));
      expect(calledIds.last, equals('coin-21'));

      // Items 1..20 written cleanly with ai_value_status == 'valued'
      for (int i = 1; i <= 20; i++) {
        final writes = writtenDocs['coin-$i'];
        expect(writes, isNotNull);
        expect(writes!.length, equals(1)); // no pre-HTTP 'in_progress' write!
        expect(writes.single['ai_value_status'], equals('valued'));
      }

      // CRITICAL: Item 21 AND items 22..25 received ZERO Firestore writes (never stamped 'failed' or 'in_progress')
      for (int i = 21; i <= 25; i++) {
        expect(writtenDocs.containsKey('coin-$i'), isFalse,
            reason: 'coin-$i must stay untouched on 429');
      }

      // Progress state: paused_cap, zero failed
      expect(svc.current.completed, equals(20));
      expect(svc.current.failed, equals(0));
      expect(svc.current.total, equals(25));
      expect(svc.current.isRunning, isFalse);
      expect(svc.current.isPaused, isTrue);
      expect(svc.current.stoppedByCap, isTrue);
      expect(svc.current.canResumeToday, isFalse);

      // Persisted meta/valuation_state v2 checkpoint saved & NOT deleted
      expect(deletedState, isFalse);
      expect(persistedState, isNotNull);
      expect(persistedState!['schemaVersion'], equals(2));
      expect(persistedState!['status'], equals('paused_cap'));
      expect(persistedState!['completed'], equals(20));
      expect(persistedState!['failed'], equals(0));
      expect(persistedState!['total'], equals(25));
      expect(persistedState!['remaining'], equals(5));
      expect(persistedState!['resetsAtUtc'], equals('2026-11-30T00:00:00Z'));
    });

    test('single-coin auto-valuation queue stops immediately on 429', () async {
      final svc = BatchValuationService.instance;
      svc.singleCoinDelay = Duration.zero;
      int calls = 0;
      svc.testEstimateCaller = ({
        required String year,
        required String denomination,
        required String mintMark,
        required String condition,
        required String programSeries,
        required String metalContent,
        required String country,
      }) async {
        calls++;
        throw const ValuationRateLimitException(statusCode: 429, dailyLimit: 250);
      };

      svc.enqueueSingleCoin('u1', 'c1', {'Year': '1921', 'Denomination': 'Dollar'});
      svc.enqueueSingleCoin('u1', 'c2', {'Year': '1922', 'Denomination': 'Dollar'});
      svc.enqueueSingleCoin('u1', 'c3', {'Year': '1923', 'Denomination': 'Dollar'});
      await svc.waitForSingleQueueForTest();

      expect(calls, equals(1)); // halted on first 429, never spammed c2/c3
    });
  });

  group('T3 — Next-day resume continues cleanly at item 21 and clears state on completion', () {
    test('restoreFromFirestore past resetsAtUtc sets canResumeToday=true and finishes items 21..25', () async {
      final svc = BatchValuationService.instance;
      svc.batchDelay = Duration.zero;
      // Day 2: past resetsAtUtc
      svc.testNow = () => DateTime.utc(2026, 11, 30, 14, 0);

      svc.testStateReader = () async => {
            'schemaVersion': 2,
            'status': 'paused_cap',
            'completed': 20,
            'failed': 0,
            'total': 25,
            'remaining': 5,
            'dailyLimit': 250,
            'lastRunDateUtc': '2026-11-29',
            'resetsAtUtc': '2026-11-30T00:00:00Z',
            'updatedAt': '2026-11-29T15:00:00Z',
          };

      bool cleared = false;
      svc.testStateDeleter = () async {
        cleared = true;
      };
      svc.testStateWriter = (_) async {};

      await svc.restoreFromFirestore();
      expect(svc.current.isPaused, isTrue);
      expect(svc.current.stoppedByCap, isFalse);
      expect(svc.current.canResumeToday, isTrue);
      expect(svc.current.completed, equals(20));
      expect(svc.current.total, equals(25));
      expect(cleared, isFalse);

      // Day 2 collection: items 1..20 already valued (skipped by buildCoinTask), items 21..25 unvalued
      final day2Tasks = <ValuationTask>[];
      for (int i = 1; i <= 25; i++) {
        final data = i <= 20
            ? {
                'Year': '1921',
                'Denomination': 'Dollar',
                'AI Estimated Value': r'$25 - $35',
                'ai_value_status': 'valued',
                'ai_value_as_of': '2026-11-29T15:00:00Z',
              }
            : {
                'Year': '1921',
                'Denomination': 'Dollar',
              };
        final task = BatchValuationService.buildCoinTask('coin-$i', data, now: svc.testNow!());
        if (task != null) day2Tasks.add(task);
      }
      expect(day2Tasks.map((t) => t.docId).toList(),
          equals(['coin-21', 'coin-22', 'coin-23', 'coin-24', 'coin-25']));

      final calledIds = <String>[];
      svc.testBatchTaskLoader = () async => BatchTaskLoadResult(
            tasks: day2Tasks,
            totalCollectionCount: 25,
          );
      svc.testBatchTaskCaller = (task) async {
        calledIds.add(task.docId);
        return {
          'estimated_value': r'$30 - $40',
          'confidence': 'HIGH',
          'basis': 'Day 2 resume comp',
          'source': 'text_estimator',
          'ai_value_status': 'valued',
        };
      };
      svc.testBatchDocWriter = (col, docId, payload) async {};

      await svc.start();

      expect(calledIds, equals(['coin-21', 'coin-22', 'coin-23', 'coin-24', 'coin-25']));
      expect(svc.current.completed, equals(25));
      expect(svc.current.failed, equals(0));
      expect(svc.current.isRunning, isFalse);
      expect(svc.current.isPaused, isFalse);
      expect(cleared, isTrue); // meta/valuation_state deleted cleanly on completion
    });
  });

  group('T4 — Orphaned meta/valuation_state auto-cleanup', () {
    test('AJ 2026-06-26 overflow orphan doc is auto-deleted on restore', () async {
      final svc = BatchValuationService.instance;
      svc.testNow = () => DateTime.utc(2026, 11, 29, 15, 0);
      svc.testStateReader = () async => {
            'completed': 2163,
            'failed': 1593,
            'total': 2429,
            'updatedAt': '2026-06-26T22:11:43.835Z',
          };
      bool deleted = false;
      svc.testStateDeleter = () async {
        deleted = true;
      };

      await svc.restoreFromFirestore();
      expect(deleted, isTrue);
      expect(svc.current.notStarted, isTrue);
      expect(svc.current.isPaused, isFalse);
    });

    test('stale >30-day legacy v1 doc (eric.seaman@yahoo.com 2026-08-24 shape) is auto-deleted', () async {
      final svc = BatchValuationService.instance;
      svc.testNow = () => DateTime.utc(2026, 11, 29, 15, 0);
      svc.testStateReader = () async => {
            'completed': 57,
            'failed': 10,
            'total': 135,
            'updatedAt': '2026-08-24T14:11:06.329Z',
          };
      bool deleted = false;
      svc.testStateDeleter = () async {
        deleted = true;
      };

      await svc.restoreFromFirestore();
      expect(deleted, isTrue);
      expect(svc.current.notStarted, isTrue);
    });
  });

  group('T5 — Plain-English Warning Dialog (amended cap ladder & AAA buttons)', () {
    testWidgets('capped tier (250/day, free/pro) large batch shows 761 / 250 / 511, zero jargon, >=52px buttons',
        (tester) async {
      const allowance = ValuationAllowance(
        tier: 'pro', // capped 250/day tier per Eric amended cap ladder
        dailyLimit: 250,
        usedToday: 0,
        remainingToday: 250,
        isUnlimited: false,
        resetsAtUtc: '2026-11-30T00:00:00Z',
      );
      final preview = BatchValuationPreview.compute(totalEligible: 761, allowance: allowance);

      bool? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () async {
                  result = await showDialog<bool>(
                    context: ctx,
                    builder: (_) => BatchValuationConfirmDialog(preview: preview),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      final bodyText = tester.widget<Text>(find.byKey(const Key('batch_valuation_confirm_body'))).data!;
      expect(bodyText, contains('761'));
      expect(bodyText, contains('250'));
      expect(bodyText, contains('511'));
      expect(bodyText.toLowerCase(), isNot(contains('429')));
      expect(bodyText.toLowerCase(), isNot(contains('firestore')));
      expect(bodyText.toLowerCase(), isNot(contains('api')));
      expect(bodyText.toLowerCase(), isNot(contains('gemini')));

      final primaryBtn = find.byKey(const Key('batch_valuation_confirm_primary_btn'));
      final cancelBtn = find.byKey(const Key('batch_valuation_confirm_cancel_btn'));
      expect(find.text('Estimate 250 Today'), findsOneWidget);
      expect(tester.getSize(primaryBtn).height, greaterThanOrEqualTo(52.0));
      expect(tester.getSize(cancelBtn).height, greaterThanOrEqualTo(52.0));

      // Cancel returns false
      await tester.tap(cancelBtn);
      await tester.pumpAndSettle();
      expect(result, isFalse);

      // Reopen & confirm returns true
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(primaryBtn);
      await tester.pumpAndSettle();
      expect(result, isTrue);
    });

    testWidgets('unlimited tier (family_estate / Gold) takes all-fit-today path', (tester) async {
      const allowance = ValuationAllowance(
        tier: 'family_estate',
        dailyLimit: null,
        usedToday: 0,
        remainingToday: null,
        isUnlimited: true,
      );
      final preview = BatchValuationPreview.compute(totalEligible: 761, allowance: allowance);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BatchValuationConfirmDialog(preview: preview),
          ),
        ),
      );

      expect(find.text('Estimate 761 items?'), findsOneWidget);
      expect(find.text('Start Estimating'), findsOneWidget);
      expect(find.textContaining('unlimited daily estimates'), findsOneWidget);
    });

    testWidgets('zero allowance left shows Got It only (no Start button)', (tester) async {
      const allowance = ValuationAllowance(
        tier: 'free',
        dailyLimit: 250,
        usedToday: 250,
        remainingToday: 0,
        isUnlimited: false,
      );
      final preview = BatchValuationPreview.compute(totalEligible: 120, allowance: allowance);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BatchValuationConfirmDialog(preview: preview),
          ),
        ),
      );

      expect(find.text("Today's Estimates Are Used Up"), findsOneWidget);
      expect(find.text('Got It'), findsOneWidget);
      expect(find.byKey(const Key('batch_valuation_confirm_cancel_btn')), findsNothing);
    });

    testWidgets('all items already valued shows OK only (no Start button)', (tester) async {
      const allowance = ValuationAllowance(
        tier: 'free',
        dailyLimit: 250,
        usedToday: 0,
        remainingToday: 250,
        isUnlimited: false,
      );
      final preview = BatchValuationPreview.compute(totalEligible: 0, allowance: allowance);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: BatchValuationConfirmDialog(preview: preview),
          ),
        ),
      );

      expect(find.text('All Items Already Estimated'), findsOneWidget);
      expect(find.text('OK'), findsOneWidget);
      expect(find.byKey(const Key('batch_valuation_confirm_cancel_btn')), findsNothing);
    });
  });

  group('Riding Fix 1 (Gemini -1) — HeaderStatsBar Resume button zero overflow on narrow desktop', () {
    for (final width in [375.0, 600.0, 768.0, 1024.0, 1200.0]) {
      testWidgets('HeaderStatsBar with Resume renders cleanly at width=${width.toInt()}px', (tester) async {
        final docs = [
          _FakeQueryDoc('c1', {
            'Year': '1954',
            'Denomination': 'Half Dollar',
            'Metal Content': '90% Silver',
            'AI Estimated Value': r'$47.00',
            'cpgRetail': 47.0,
            'Quantity': 1,
          }),
        ];
        bool tapped = false;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: width,
                child: HeaderStatsBar(
                  docs: docs,
                  totalCoinsCount: 4565,
                  spotPrices: const {'Silver': 30.0, 'Gold': 2500.0},
                  valuation: const BatchValuationProgress(
                    total: 761,
                    completed: 250,
                    isPaused: true,
                    canResumeToday: true,
                  ),
                  onRunValuation: () => tapped = true,
                  isFiltered: false,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('Resume'), findsOneWidget);
        final resumeBtn = find.byKey(const Key('header_stats_valuation_btn'));
        await tester.ensureVisible(resumeBtn);
        await tester.pumpAndSettle();
        await tester.tap(resumeBtn);
        expect(tapped, isTrue);
      });
    }
  });
}
