import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:numista_ai/screens/estate_planning_screen.dart';
import 'package:numista_ai/services/auth_service.dart';
import 'package:numista_ai/services/entitlement_service.dart';
import 'package:numista_ai/services/http_auth_client.dart';

void main() {
  tearDown(() {
    HttpAuthClient.tokenProviderOverride = null;
    HttpAuthClient.httpClientOverride = null;
    EntitlementService.reset();
  });

  Widget wrap({
    required String uid,
    DateTime? creationUtc,
    bool isAnonymous = false,
  }) {
    return MaterialApp(
      home: EstatePlanningScreen(
        authUidOverride: uid,
        userEmailOverride: '$uid@example.com',
        creationUtcOverride: creationUtc,
        isAnonymousOverride: isAnonymous,
        entitlementFetcherOverride: () =>
            EntitlementService.fetchStatus(uidOverride: uid),
        entitledBodyOverride: const Center(
          child: Text('ESTATE_UNLOCKED_BODY'),
        ),
      ),
    );
  }

  group('EstatePlanningScreen entitlement gating (V1 + V5)', () {
    testWidgets('fails closed to retry view on HTTP 503 — never fails open and never shows paywall', (tester) async {
      HttpAuthClient.tokenProviderOverride = () async => 'tok-503';
      HttpAuthClient.httpClientOverride = MockClient(
        (_) async => http.Response('{"detail": "Account check unavailable"}', 503),
      );

      await tester.pumpWidget(wrap(
        uid: 'uid_503',
        creationUtc: DateTime.utc(2026, 12, 14, 12, 0, 0),
      ));
      await tester.pumpAndSettle();

      expect(find.text('Verification Unavailable'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('ESTATE_UNLOCKED_BODY'), findsNothing);
      expect(find.text('Upgrade to Estate Tier'), findsNothing);
      expect(EntitlementService.cached, isNull);
    });

    testWidgets('never shows _PremiumGate when never_prompt_payment is true', (tester) async {
      HttpAuthClient.tokenProviderOverride = () async => 'tok-ff';
      HttpAuthClient.httpClientOverride = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'uid': 'uid_ff',
            'stripe_tier': 'founding_beta',
            'subscription_status': 'active',
            'coin_count': 12,
            'coin_limit': null,
            'unlimited': true,
            'is_beta_tester': true,
            'estate_access': true,
            'never_prompt_payment': true,
            'beta_cutoff_utc': '2026-12-15T05:00:00Z',
          }),
          200,
        ),
      );

      await tester.pumpWidget(wrap(
        uid: 'uid_ff',
        creationUtc: DateTime.utc(2026, 12, 10, 0, 0, 0),
      ));
      await tester.pumpAndSettle();

      expect(find.text('ESTATE_UNLOCKED_BODY'), findsOneWidget);
      expect(find.text('Upgrade to Estate Tier'), findsNothing);
      expect(find.text('Verification Unavailable'), findsNothing);
    });

    testWidgets('shows _PremiumGate for post-cutoff free user with estate_access=false and never_prompt_payment=false', (tester) async {
      HttpAuthClient.tokenProviderOverride = () async => 'tok-free';
      HttpAuthClient.httpClientOverride = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'uid': 'uid_free',
            'stripe_tier': 'free',
            'subscription_status': 'active',
            'coin_count': 2,
            'coin_limit': 10,
            'unlimited': false,
            'is_beta_tester': false,
            'estate_access': false,
            'never_prompt_payment': false,
            'beta_cutoff_utc': '2026-12-15T05:00:00Z',
          }),
          200,
        ),
      );

      await tester.pumpWidget(wrap(
        uid: 'uid_free',
        creationUtc: DateTime.utc(2026, 12, 15, 5, 0, 0),
      ));
      await tester.pumpAndSettle();

      expect(find.text('Upgrade to Estate Tier'), findsOneWidget);
      expect(find.text('ESTATE_UNLOCKED_BODY'), findsNothing);
    });

    testWidgets('V1 old-shape 200 skew: pre-15-Dec Founding Beta keeps Estate access and tester tools, nothing cached', (tester) async {
      HttpAuthClient.tokenProviderOverride = () async => 'tok-skew-beta';
      HttpAuthClient.httpClientOverride = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'uid': 'uid_skew_beta',
            'stripe_tier': 'free',
            'subscription_status': 'active',
            'coin_count': 8,
            'coin_limit': 10,
          }),
          200,
        ),
      );

      final preCutoff = DateTime.utc(2026, 12, 15, 4, 59, 59);
      await tester.pumpWidget(wrap(
        uid: 'uid_skew_beta',
        creationUtc: preCutoff,
        isAnonymous: false,
      ));
      await tester.pumpAndSettle();

      // Keeps Estate access & never shows paywall
      expect(find.text('ESTATE_UNLOCKED_BODY'), findsOneWidget);
      expect(find.text('Upgrade to Estate Tier'), findsNothing);
      // Nothing cached from old-shape response
      expect(EntitlementService.cached, isNull);
      // Tester tools date fallback remains true
      expect(
        AuthService.resolveIsBetaTester(
          uid: 'uid_skew_beta',
          creationUtc: preCutoff,
          isAnonymous: false,
        ),
        isTrue,
      );
    });

    testWidgets('V1 old-shape 200 skew: post-cutoff user fails closed to retry view, nothing cached', (tester) async {
      HttpAuthClient.tokenProviderOverride = () async => 'tok-skew-post';
      HttpAuthClient.httpClientOverride = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'uid': 'uid_skew_post',
            'stripe_tier': 'free',
            'subscription_status': 'active',
            'coin_count': 1,
            'coin_limit': 10,
          }),
          200,
        ),
      );

      await tester.pumpWidget(wrap(
        uid: 'uid_skew_post',
        creationUtc: DateTime.utc(2026, 12, 15, 5, 0, 0),
        isAnonymous: false,
      ));
      await tester.pumpAndSettle();

      expect(find.text('Verification Unavailable'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('ESTATE_UNLOCKED_BODY'), findsNothing);
      expect(find.text('Upgrade to Estate Tier'), findsNothing);
      expect(EntitlementService.cached, isNull);
    });
  });
}
