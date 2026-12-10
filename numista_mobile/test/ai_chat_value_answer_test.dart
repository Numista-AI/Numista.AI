// T11: Value-first slab photo upload widget contract test (phone 390x844 & laptop 1280x800).
// Uses strictly synthetic fixture figures (V7 compliant — zero Greysheet prices/GSIDs/URLs/PII).
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:numista_ai/screens/ai_chat_screen.dart';
import 'package:numista_ai/services/http_auth_client.dart';
import 'package:numista_ai/services/morgan_proactive_rescue_observer.dart';
import 'package:numista_ai/services/morgan_screen_state_registry.dart';
import 'package:numista_ai/services/stt_voice_service.dart';

Future<void> _settle(WidgetTester tester, {int ticks = 6}) async {
  for (int i = 0; i < ticks; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  setUp(() {
    SttVoiceService.instance.micAllowed = true;
    HttpAuthClient.tokenProviderOverride = () async => 'unit-test-bearer-token';
  });

  tearDown(() {
    HttpAuthClient.tokenProviderOverride = null;
    HttpAuthClient.httpClientOverride = null;
    MorganProactiveRescueObserver.instance.resetForTesting();
    MorganScreenStateRegistry.instance.resetForTesting();
  });

  testWidgets(
      'T11: Slab photo + "what\'s this worth?" renders ValueAnswerCard above Add button & strips photo_bytes on follow-up (390x844 & 1280x800)',
      (tester) async {
    final overflows = <String>[];
    final prevOnError = FlutterError.onError;
    FlutterError.onError = (details) {
      final msg = details.exceptionAsString();
      if (msg.contains('overflowed') || msg.contains('RenderFlex')) {
        overflows.add(msg);
        return;
      }
      prevOnError?.call(details);
    };
    addTearDown(() => FlutterError.onError = prevOnError);

    final capturedBodies = <String>[];
    String? capturedPhotoMessage;

    HttpAuthClient.httpClientOverride = MockClient((req) async {
      if (req.url.path.endsWith('/api/identify_group_photo')) {
        final rawBody = latin1.decode(req.bodyBytes);
        final msgMatch = RegExp(r'name="message"[\s\S]*?\r\n\r\n([^\r\n]+)').firstMatch(rawBody);
        capturedPhotoMessage = msgMatch?.group(1);
        return http.Response(
          jsonEncode({
            'coin_count': 1,
            'appears_grouped': false,
            'coins': [
              {
                'index': 1,
                'year': '2025',
                'denomination': 'Dollar',
                'program_series': 'American Silver Eagle',
                'grading_service': 'CAC',
                'grade': 'MS70',
                'designation': 'First Day of Delivery',
                'has_cac': true,
                'is_silver': true,
              }
            ],
            'valuations': [
              {
                'status': 'valued',
                'coin_label': '2025 American Silver Eagle (CAC MS70 • First Day of Delivery)',
                'slab_details': {
                  'grading_service': 'CAC',
                  'grade': 'MS70',
                  'designation': 'First Day of Delivery',
                  'has_cac': true,
                },
                'collector_value': {
                  'low_usd': 180.0,
                  'high_usd': 220.0,
                  'assumed_grade': 'CAC MS70',
                  'grade_match_type': 'exact_slab',
                  'range_basis': 'estimated_band_from_single_point',
                  'range_disclosure': 'Estimated ±10% band around guide retail',
                  'source_label': 'Numista Market Price Guide (Retail)',
                  'as_of_utc': '2026-12-10T12:00:00Z',
                },
                'melt_value': {
                  'amount_usd': 30.0,
                  'metal': 'Silver',
                  'troy_oz': 1.0,
                  'spot_price_usd': 30.0,
                  'spot_as_of_utc': '2026-12-10T12:00:00Z',
                  'source_label': 'Live Silver Melt Value',
                },
                'unconfirmed': false,
                'can_add_to_collection': true,
              }
            ],
            'coin_context_summary': {
              'year': '2025',
              'denomination': 'Dollar',
              'program_series': 'American Silver Eagle',
              'grading_service': 'CAC',
              'grade': 'MS70',
              'has_cac': true,
              'is_slabbed': true,
            },
            'morgan_reply':
                '2025 American Silver Eagle — read from your slab label: CAC MS70, First Day of Delivery.\nEstimated Collector Value: \$180.00 – \$220.00 (Estimated ±10% band around guide retail).\nSilver Melt Value: \$30.00.\nWould you like to add this coin to your collection?',
          }),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      }
      if (req.url.path.endsWith('/api/morgan/copilot')) {
        capturedBodies.add(req.body);
        return http.Response(
          jsonEncode({
            'response': 'In MS69, estimated collector value is \$99.00 – \$121.00.',
            'valuations': [
              {
                'status': 'valued',
                'coin_label': '2025 American Silver Eagle (MS69)',
                'collector_value': {
                  'low_usd': 99.0,
                  'high_usd': 121.0,
                  'assumed_grade': 'MS69',
                  'grade_match_type': 'exact_grade',
                  'range_basis': 'estimated_band_from_single_point',
                  'range_disclosure': 'Estimated ±10% band around guide retail',
                  'source_label': 'Numista Market Price Guide (Retail)',
                  'as_of_utc': '2026-12-10T12:00:00Z',
                },
                'melt_value': {
                  'amount_usd': 30.0,
                  'metal': 'Silver',
                  'troy_oz': 1.0,
                  'spot_price_usd': 30.0,
                  'spot_as_of_utc': '2026-12-10T12:00:00Z',
                  'source_label': 'Live Silver Melt Value',
                },
                'unconfirmed': false,
              }
            ],
          }),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      }
      return http.Response('{}', 200);
    });

    final validPng = Uint8List.fromList([
      0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
      0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
      0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
      0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
      0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
      0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
      0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
      0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
      0x42, 0x60, 0x82,
    ]);

    for (final surface in const [Size(390, 844), Size(1280, 800)]) {
      capturedPhotoMessage = null;
      capturedBodies.clear();
      await tester.binding.setSurfaceSize(surface);
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(size: surface),
            child: Scaffold(
              body: AiChatScreen(
                key: ValueKey('t11_${surface.width.toInt()}'),
                initialQuery: "what's this worth?",
                initialQueryNonce: 1,
                testSkipFirebase: true,
                testInitialPhotoBytes: validPng,
                testInitialPhotoName: 'ase_cac.png',
              ),
            ),
          ),
        ),
      );
      await _settle(tester, ticks: 10);

      expect(capturedPhotoMessage, "what's this worth?");
      expect(find.byKey(const Key('morgan_value_answer_card')), findsOneWidget);
      expect(find.textContaining('\$180.00'), findsWidgets);
      expect(find.textContaining('CAC MS70'), findsWidgets);
      expect(find.textContaining('First Day of Delivery'), findsWidgets);
      expect(find.textContaining('Estimated ±10% band around guide retail'), findsWidgets);
      expect(find.textContaining('Numista Market Price Guide (Retail)'), findsWidgets);
      expect(find.textContaining('2026-12-10'), findsWidgets);
      expect(find.textContaining('\$30.00'), findsWidgets);

      final valueCardRect = tester.getRect(find.byKey(const Key('morgan_value_answer_card')));
      final addBtnFinder = find.byKey(const Key('group_proposal_save_btn'));
      expect(addBtnFinder, findsOneWidget);
      final addBtnRect = tester.getRect(addBtnFinder);
      expect(addBtnRect.height >= 56.0, isTrue, reason: 'Add button >= 56dp on $surface');
      expect(valueCardRect.top < addBtnRect.top, isTrue,
          reason: 'ValueAnswerCard must render ABOVE Add to My Collection on $surface');

      if (surface == const Size(390, 844)) {
        // Send follow-up in same session -> verify photo_bytes stripped & coin_context sent
        final chatField = find.byWidgetPredicate(
          (w) => w is TextField && (w.decoration?.hintText?.contains('Ask Morgan') ?? false),
        );
        await tester.enterText(chatField, 'What if it were MS69?');
        await tester.testTextInput.receiveAction(TextInputAction.send);
        await _settle(tester, ticks: 8);

        expect(capturedBodies.isNotEmpty, isTrue);
        final sentJson = jsonDecode(capturedBodies.last) as Map<String, dynamic>;
        expect(sentJson.toString().contains('photo_bytes'), isFalse);
        final hist = sentJson['chat_history'] as List;
        expect(hist.any((m) => m is Map && m['coin_context'] != null), isTrue);
      }
    }

    await tester.binding.setSurfaceSize(null);
    MorganProactiveRescueObserver.instance.resetForTesting();
    await tester.pump();
    expect(overflows, isEmpty);
  });
}
