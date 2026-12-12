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
    FlutterError.onError = prevOnError;
    expect(overflows, isEmpty, reason: 'T11 overflows: $overflows');
  });

  testWidgets(
      'T20: FT-5 raw Franklin photo renders 4 E2 condition chips and save title keeps year without "-D" fragment',
      (tester) async {
    expect(
      formatCoinDisplayTitle(year: '1949', mintMark: 'D', denomination: 'Half Dollar'),
      '1949-D Half Dollar',
    );
    expect(
      formatCoinDisplayTitle(year: '', mintMark: 'D', denomination: 'Half Dollar'),
      'Half Dollar (D mint)',
    );
    expect(
      formatCoinDisplayTitle(year: '1949', mintMark: '', denomination: 'Half Dollar'),
      '1949 Half Dollar',
    );

    HttpAuthClient.httpClientOverride = MockClient((req) async {
      if (req.url.path.endsWith('/api/identify_group_photo')) {
        return http.Response(
          jsonEncode({
            'coin_count': 1,
            'appears_grouped': false,
            'coins': [
              {
                'index': 1,
                'year': '',
                'mint_mark': 'D',
                'denomination': 'Half Dollar',
                'program_series': 'Franklin Half Dollars',
                'is_slabbed': false,
                'side_visible': 'reverse',
                'is_silver': true,
              }
            ],
            'valuations': [
              {
                'status': 'needs_condition',
                'coin_label': 'Franklin Half Dollars (D mint, Reverse Only)',
                'condition_options': [
                  'Worn / Circulated',
                  'Light Wear (AU)',
                  'Shiny / Uncirculated',
                  'Not sure — give rough range',
                ],
                'follow_up_question':
                    'What condition is your Franklin Half Dollar in so I can give you an accurate collector value range?',
                'melt_value': {
                  'amount_usd': 15.87,
                  'metal': 'Silver',
                  'troy_oz': 0.36169,
                  'spot_price_usd': 43.88,
                  'spot_as_of_utc': '2026-12-11T12:00:00Z',
                  'source_label': 'Live Silver Melt Value',
                },
                'unconfirmed': false,
                'can_add_to_collection': true,
              }
            ],
            'morgan_reply':
                'Franklin Half Dollars (D mint):\nWhat condition is this coin in?\nSilver Melt Value: \$15.87.',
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

    await tester.binding.setSurfaceSize(const Size(1280, 800));
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(1280, 800)),
          child: Scaffold(
            body: AiChatScreen(
              initialQuery: 'What is this coin worth?',
              initialQueryNonce: 1,
              testSkipFirebase: true,
              testInitialPhotoBytes: validPng,
              testInitialPhotoName: 'franklin_rev.png',
            ),
          ),
        ),
      ),
    );
    await _settle(tester, ticks: 10);

    expect(find.text('WHAT CONDITION IS THIS COIN IN?'), findsOneWidget);
    expect(find.text('Worn / Circulated'), findsOneWidget);
    expect(find.text('Light Wear (AU)'), findsOneWidget);
    expect(find.text('Shiny / Uncirculated'), findsOneWidget);
    expect(find.text('Not sure — give rough range'), findsOneWidget);
    expect(find.textContaining('Half Dollar (D mint)'), findsWidgets);
    expect(find.textContaining('-D Half Dollar'), findsNothing);

    await tester.binding.setSurfaceSize(null);
    MorganProactiveRescueObserver.instance.resetForTesting();
    await tester.pump();
  });

  testWidgets(
      'T21: FT-6 / FT-8 signed-out history capped <= 4, always includes query, and 429 renders friendly message without raw Error 422',
      (tester) async {
    expect(formatChatErrorResponse(422, '{"detail":[]}').contains('Error 422'), isFalse);

    final sentPayloads = <Map<String, dynamic>>[];
    int reqCount = 0;
    HttpAuthClient.tokenProviderOverride = () async => null;
    HttpAuthClient.httpClientOverride = MockClient((req) async {
      if (req.url.path.endsWith('/api/public/morgan/value_preview')) {
        sentPayloads.add(jsonDecode(req.body) as Map<String, dynamic>);
        reqCount += 1;
        if (reqCount >= 4) {
          return http.Response(
            jsonEncode({
              'detail': {
                'error': 'anonymous_preview_cap_reached',
                'message':
                    "You've used today's 3 free value previews. Free previews reset each day at midnight UTC — sign in free now to keep checking coins and save them to your collection.",
              },
            }),
            429,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response(
          jsonEncode({
            'response': 'Silver Melt Value: \$30.00. Sign in free.',
            'is_signed_out_preview': true,
            'remaining_anonymous_previews': 3 - reqCount,
            'valuations': [
              {
                'status': 'melt_only',
                'coin_label': '2025 American Silver Eagle',
                'melt_value': {
                  'amount_usd': 30.0,
                  'metal': 'Silver',
                  'troy_oz': 1.0,
                  'spot_price_usd': 30.0,
                  'spot_as_of_utc': '2026-12-11T12:00:00Z',
                  'source_label': 'Live Silver Melt Value',
                },
                'is_signed_out_preview': true,
                'remaining_anonymous_previews': 3 - reqCount,
              }
            ],
          }),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      }
      return http.Response('{}', 200);
    });

    await tester.binding.setSurfaceSize(const Size(1280, 800));
    await tester.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(size: Size(1280, 800)),
          child: Scaffold(
            body: AiChatScreen(
              testSignedOutPreview: true,
              testSkipFirebase: true,
            ),
          ),
        ),
      ),
    );
    await _settle(tester, ticks: 6);

    final chatField = find.byWidgetPredicate(
      (w) => w is TextField && (w.decoration?.hintText?.contains('Ask Morgan') ?? false),
    );
    for (int i = 0; i < 4; i++) {
      await tester.enterText(chatField, 'What is a 2025 Silver Eagle worth? #$i');
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await _settle(tester, ticks: 6);
    }

    expect(sentPayloads.length, 4);
    for (final p in sentPayloads) {
      expect(p['query'].toString().isNotEmpty, isTrue);
      expect((p['chat_history'] as List).length <= 4, isTrue);
    }
    expect(find.textContaining("You've used today's 3 free value previews"), findsOneWidget);
    expect(find.byKey(const Key('signed_out_sign_in_btn')), findsWidgets);
    expect(find.textContaining('Error 422'), findsNothing);

    await tester.binding.setSurfaceSize(null);
    MorganProactiveRescueObserver.instance.resetForTesting();
    await tester.pump();
  });
}
