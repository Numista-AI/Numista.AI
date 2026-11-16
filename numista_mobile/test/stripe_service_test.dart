import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:numista_ai/services/http_auth_client.dart';
import 'package:numista_ai/services/stripe_service.dart';

void main() {
  tearDown(() {
    HttpAuthClient.tokenProviderOverride = null;
    HttpAuthClient.httpClientOverride = null;
  });

  test('T-DART-1: launchCheckoutSession sends tier + interval and no user_email', () async {
    Map<String, dynamic>? capturedBody;
    HttpAuthClient.tokenProviderOverride = () async => 'fake-token';
    final mockClient = MockClient((request) async {
      capturedBody = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response(jsonEncode({'checkout_url': ''}), 200);
    });

    await StripeService.launchCheckoutSession(
      userEmail: 'ignored@example.com',
      tier: 'estate',
      interval: 'year',
      client: mockClient,
    );

    expect(capturedBody, {'tier': 'estate', 'interval': 'year'});
    expect(capturedBody!.containsKey('user_email'), isFalse);
  });

  test('T-DART-2: launchCheckoutSession returns false on 403 sign_in_required', () async {
    HttpAuthClient.tokenProviderOverride = () async => 'fake-token';
    final mockClient = MockClient((request) async {
      return http.Response(
        jsonEncode({'detail': {'error': 'sign_in_required'}}),
        403,
      );
    });

    final ok = await StripeService.launchCheckoutSession(
      userEmail: 'guest@example.com',
      tier: 'pro',
      client: mockClient,
    );

    expect(ok, isFalse);
  });
}
