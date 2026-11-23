import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:numista_ai/constants.dart';
import 'package:numista_ai/screens/admin_feedback_screen.dart';
import 'package:numista_ai/services/http_auth_client.dart';

void main() {
  tearDown(() {
    HttpAuthClient.tokenProviderOverride = null;
    HttpAuthClient.httpClientOverride = null;
  });

  group('AdminFeedbackScreen POST /api/admin/beta-tester exact-request P5 tests (V5)', () {
    test('sends exact POST /api/admin/beta-tester with Bearer header, JSON Content-Type, and normalized payload (enabled: true)', () async {
      http.Request? captured;
      HttpAuthClient.tokenProviderOverride = () async => 'admin-firebase-id-token-456';
      HttpAuthClient.httpClientOverride = MockClient((request) async {
        captured = request;
        return http.Response(
          jsonEncode({
            'status': 'ok',
            'uid': 'uid_friend',
            'email': 'friend@example.com',
            'beta_tester': true,
            'updated_email_doc': true,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final resp = await AdminFeedbackScreen.postBetaTesterStatus(
        email: '  Friend@Example.com  ',
        enabled: true,
      );

      expect(resp.statusCode, equals(200));
      expect(captured, isNotNull);
      expect(captured!.method, equals('POST'));
      expect(
        captured!.url.toString(),
        equals('$kApiBaseUrl/api/admin/beta-tester'),
      );
      expect(
        captured!.headers['Authorization'],
        equals('Bearer admin-firebase-id-token-456'),
      );
      expect(
        captured!.headers['Content-Type'],
        contains('application/json'),
      );
      expect(
        jsonDecode(captured!.body),
        equals({'email': 'friend@example.com', 'enabled': true}),
      );
    });

    test('sends exact POST /api/admin/beta-tester payload for revoke (enabled: false) and propagates HTTP 403', () async {
      http.Request? captured;
      HttpAuthClient.tokenProviderOverride = () async => 'non-admin-id-token';
      HttpAuthClient.httpClientOverride = MockClient((request) async {
        captured = request;
        return http.Response(
          jsonEncode({'detail': 'Admin privileges required'}),
          403,
          headers: {'content-type': 'application/json'},
        );
      });

      final resp = await AdminFeedbackScreen.postBetaTesterStatus(
        email: 'friend@example.com',
        enabled: false,
      );

      expect(resp.statusCode, equals(403));
      expect(captured, isNotNull);
      expect(captured!.method, equals('POST'));
      expect(
        captured!.url.toString(),
        equals('$kApiBaseUrl/api/admin/beta-tester'),
      );
      expect(
        captured!.headers['Authorization'],
        equals('Bearer non-admin-id-token'),
      );
      expect(
        jsonDecode(captured!.body),
        equals({'email': 'friend@example.com', 'enabled': false}),
      );
    });
  });
}
