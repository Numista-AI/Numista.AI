import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:numista_ai/constants.dart';
import 'package:numista_ai/services/auth_service.dart';
import 'package:numista_ai/services/entitlement_service.dart';
import 'package:numista_ai/services/http_auth_client.dart';

void main() {
  tearDown(() {
    HttpAuthClient.tokenProviderOverride = null;
    HttpAuthClient.httpClientOverride = null;
    EntitlementService.reset();
  });

  group('EntitlementService exact-request P5 tests (T12 + V1 skew)', () {
    test('sends exact GET /api/stripe/subscription-status?uid=<uid> with Bearer token and parses Founding Beta', () async {
      http.Request? captured;
      HttpAuthClient.tokenProviderOverride = () async => 'test-firebase-id-token-123';
      HttpAuthClient.httpClientOverride = MockClient((request) async {
        captured = request;
        return http.Response(
          jsonEncode({
            'uid': 'uid_beta_1',
            'stripe_tier': 'founding_beta',
            'subscription_status': 'active',
            'coin_count': 42,
            'coin_limit': null,
            'unlimited': true,
            'is_beta_tester': true,
            'estate_access': true,
            'never_prompt_payment': true,
            'beta_cutoff_utc': '2026-12-15T05:00:00Z',
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final status = await EntitlementService.fetchStatus(uidOverride: 'uid_beta_1');

      expect(captured, isNotNull);
      expect(captured!.method, equals('GET'));
      expect(
        captured!.url.toString(),
        equals('$kApiBaseUrl/api/stripe/subscription-status?uid=uid_beta_1'),
      );
      expect(
        captured!.headers['Authorization'],
        equals('Bearer test-firebase-id-token-123'),
      );

      expect(status.uid, equals('uid_beta_1'));
      expect(status.stripeTier, equals('founding_beta'));
      expect(status.unlimited, isTrue);
      expect(status.coinLimit, isNull);
      expect(status.isBetaTester, isTrue);
      expect(status.estateAccess, isTrue);
      expect(status.neverPromptPayment, isTrue);
      expect(status.betaCutoffUtc, equals('2026-12-15T05:00:00Z'));
      expect(EntitlementService.cachedIsBetaTesterFor('uid_beta_1'), isTrue);
    });

    test('parses post-cutoff free user with estate_access=false and never_prompt_payment=false', () async {
      HttpAuthClient.tokenProviderOverride = () async => 'test-free-token';
      HttpAuthClient.httpClientOverride = MockClient((request) async {
        expect(request.method, equals('GET'));
        expect(
          request.url.toString(),
          equals('$kApiBaseUrl/api/stripe/subscription-status?uid=uid_free_1'),
        );
        expect(request.headers['Authorization'], equals('Bearer test-free-token'));
        return http.Response(
          jsonEncode({
            'uid': 'uid_free_1',
            'stripe_tier': 'free',
            'subscription_status': 'active',
            'coin_count': 3,
            'coin_limit': 10,
            'unlimited': false,
            'is_beta_tester': false,
            'estate_access': false,
            'never_prompt_payment': false,
            'beta_cutoff_utc': '2026-12-15T05:00:00Z',
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final status = await EntitlementService.fetchStatus(uidOverride: 'uid_free_1');
      expect(status.stripeTier, equals('free'));
      expect(status.coinLimit, equals(10));
      expect(status.unlimited, isFalse);
      expect(status.isBetaTester, isFalse);
      expect(status.estateAccess, isFalse);
      expect(status.neverPromptPayment, isFalse);
      expect(EntitlementService.cachedIsBetaTesterFor('uid_free_1'), isFalse);
    });

    test('V1 old-shape 200 (missing new keys) throws EntitlementException(isSchemaSkew: true), does not cache, and preserves AuthService date fallback', () async {
      HttpAuthClient.tokenProviderOverride = () async => 'test-token';
      HttpAuthClient.httpClientOverride = MockClient((request) async {
        // Legacy Cloud Run rev 00494 payload: no estate_access, never_prompt_payment, or is_beta_tester
        return http.Response(
          jsonEncode({
            'uid': 'uid_old_backend',
            'stripe_tier': 'free',
            'subscription_status': 'active',
            'coin_count': 5,
            'coin_limit': 10,
            'unlimited': false,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      await expectLater(
        EntitlementService.fetchStatus(uidOverride: 'uid_old_backend'),
        throwsA(
          isA<EntitlementException>()
              .having((e) => e.statusCode, 'statusCode', 200)
              .having((e) => e.isSchemaSkew, 'isSchemaSkew', isTrue),
        ),
      );
      expect(EntitlementService.cached, isNull);
      expect(EntitlementService.cachedIsBetaTesterFor('uid_old_backend'), isNull);

      // Date fallback still works for pre-15-Dec Founding Beta tester tools
      expect(
        AuthService.resolveIsBetaTester(
          uid: 'uid_old_backend',
          creationUtc: DateTime.utc(2026, 12, 15, 4, 59, 59),
          isAnonymous: false,
        ),
        isTrue,
      );
      expect(
        AuthService.resolveIsBetaTester(
          uid: 'uid_old_backend',
          creationUtc: DateTime.utc(2026, 12, 15, 5, 0, 0),
          isAnonymous: false,
        ),
        isFalse,
      );
    });

    test('V1 partial or non-boolean entitlement fields throw EntitlementException and do not cache', () async {
      HttpAuthClient.tokenProviderOverride = () async => 'test-token';
      HttpAuthClient.httpClientOverride = MockClient((_) async => http.Response(
            jsonEncode({
              'uid': 'uid_partial',
              'estate_access': true,
              'never_prompt_payment': null,
              'is_beta_tester': true,
            }),
            200,
          ));

      await expectLater(
        EntitlementService.fetchStatus(uidOverride: 'uid_partial'),
        throwsA(isA<EntitlementException>().having((e) => e.isSchemaSkew, 'isSchemaSkew', isTrue)),
      );
      expect(EntitlementService.cached, isNull);
    });

    test('fails closed with EntitlementException on HTTP 503', () async {
      HttpAuthClient.tokenProviderOverride = () async => 'test-token';
      HttpAuthClient.httpClientOverride = MockClient((request) async {
        return http.Response('{"detail": "Account check unavailable, try again"}', 503);
      });

      await expectLater(
        EntitlementService.fetchStatus(uidOverride: 'uid_down'),
        throwsA(
          isA<EntitlementException>()
              .having((e) => e.statusCode, 'statusCode', 503)
              .having((e) => e.isSchemaSkew, 'isSchemaSkew', isFalse),
        ),
      );
      expect(EntitlementService.cached, isNull);
    });

    test('fails closed with EntitlementException on HTTP 401', () async {
      HttpAuthClient.tokenProviderOverride = () async => 'bad-token';
      HttpAuthClient.httpClientOverride = MockClient((request) async {
        return http.Response('{"detail": "Authentication token missing or invalid"}', 401);
      });

      await expectLater(
        EntitlementService.fetchStatus(uidOverride: 'uid_unauth'),
        throwsA(
          isA<EntitlementException>()
              .having((e) => e.statusCode, 'statusCode', 401)
              .having((e) => e.isSchemaSkew, 'isSchemaSkew', isFalse),
        ),
      );
      expect(EntitlementService.cached, isNull);
    });

    test('reset() clears cached status', () async {
      HttpAuthClient.tokenProviderOverride = () async => 'tok';
      HttpAuthClient.httpClientOverride = MockClient((_) async => http.Response(
            jsonEncode({
              'uid': 'uid_reset',
              'stripe_tier': 'founding_beta',
              'is_beta_tester': true,
              'estate_access': true,
              'never_prompt_payment': true,
            }),
            200,
          ));

      await EntitlementService.fetchStatus(uidOverride: 'uid_reset');
      expect(EntitlementService.cachedIsBetaTesterFor('uid_reset'), isTrue);
      EntitlementService.reset();
      expect(EntitlementService.cached, isNull);
      expect(EntitlementService.cachedIsBetaTesterFor('uid_reset'), isNull);
    });
  });
}
