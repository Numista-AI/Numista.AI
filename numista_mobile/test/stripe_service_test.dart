import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:numista_ai/constants.dart';
import 'package:numista_ai/services/http_auth_client.dart';
import 'package:numista_ai/services/stripe_service.dart';

void main() {
  tearDown(() {
    HttpAuthClient.tokenProviderOverride = null;
    HttpAuthClient.httpClientOverride = null;
  });

  test('T-DART-1: launchCheckoutSession sends tier + interval and no user_email', () async {
    Map<String, dynamic>? capturedBody;
    http.Request? capturedRequest;
    HttpAuthClient.tokenProviderOverride = () async => 'fake-token';
    final mockClient = MockClient((request) async {
      capturedRequest = request;
      capturedBody = jsonDecode(request.body) as Map<String, dynamic>;
      return http.Response(jsonEncode({'checkout_url': ''}), 200);
    });

    await StripeService.launchCheckoutSession(
      userEmail: 'ignored@example.com',
      tier: 'estate',
      interval: 'year',
      client: mockClient,
    );

    expect(capturedRequest, isNotNull);
    expect(capturedRequest!.method, 'POST');
    expect(capturedRequest!.url.path, '/api/stripe/create-checkout-session');
    expect(capturedRequest!.headers['Authorization'], 'Bearer fake-token');
    expect(capturedRequest!.headers['Content-Type'], contains('application/json'));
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

  test('T-DART-3: startCheckout sends promo_code and parses 409/502 error details; fetchSubscriptionStatus GETs exact URL', () async {
    http.Request? capturedCheckout;
    HttpAuthClient.tokenProviderOverride = () async => 'fake-token-3';

    final client = MockClient((request) async {
      capturedCheckout = request;
      if (request.url.path == '/api/stripe/subscription-status') {
        return http.Response(
          jsonEncode({
            'stripe_tier': 'free',
            'subscription_status': 'active',
            'coin_limit': 10,
            'unlimited': false,
            'estate_access': false,
            'lifetime_family_estate': false,
          }),
          200,
        );
      }
      return http.Response(
        jsonEncode({
          'detail': {
            'error': 'already_subscribed',
            'message': 'You already have a plan. Cancel in Manage Billing.',
          },
        }),
        409,
      );
    });

    final snap = await StripeService.fetchSubscriptionStatus(uid: ' uid_sub_1 ', client: client);
    expect(snap, isNotNull);
    expect(snap!.stripeTier, 'free');
    expect(snap.coinLimit, 10);
    expect(snap.estateAccess, isFalse);
    expect(capturedCheckout!.method, 'GET');
    expect(capturedCheckout!.url.path, '/api/stripe/subscription-status');
    expect(capturedCheckout!.url.queryParameters, {'uid': 'uid_sub_1'});
    expect(capturedCheckout!.headers['Authorization'], 'Bearer fake-token-3');

    final res409 = await StripeService.startCheckout(
      tier: 'pro',
      interval: 'month',
      promoCode: ' CHRISTMAS2026 ',
      client: client,
    );
    expect(res409.ok, isFalse);
    expect(res409.statusCode, 409);
    expect(res409.errorCode, 'already_subscribed');
    expect(jsonDecode(capturedCheckout!.body), {
      'tier': 'pro',
      'interval': 'month',
      'promo_code': 'CHRISTMAS2026',
    });

    final client502 = MockClient((_) async => http.Response('{"detail":"Stripe is not configured"}', 502));
    final res502 = await StripeService.startCheckout(tier: 'pro', client: client502);
    expect(res502.ok, isFalse);
    expect(res502.statusCode, 502);
    expect(res502.message, 'Checkout is not active yet.');
  });

  test('T-DART-4: launchCustomerPortal POSTs exact endpoint with Bearer token and fails closed on 404', () async {
    http.Request? req;
    HttpAuthClient.tokenProviderOverride = () async => 'portal-tok';
    final mock404 = MockClient((r) async {
      req = r;
      return http.Response('{"detail":{"error":"no_billing_account"}}', 404);
    });

    final ok = await StripeService.launchCustomerPortal(client: mock404);
    expect(ok, isFalse);
    expect(req!.method, 'POST');
    expect(req!.url.path, '/api/stripe/create-customer-portal');
    expect(req!.headers['Authorization'], 'Bearer portal-tok');
  });

  test('T-DART-5 (P5): fetchSubscriptionStatus sends GET with Bearer JWT to kApiBaseUrl and parses founding_beta', () async {
    http.Request? capturedReq;
    HttpAuthClient.tokenProviderOverride = () async => 'test_jwt';
    final mockClient = MockClient((req) async {
      capturedReq = req;
      return http.Response(
        jsonEncode({
          'stripe_tier': 'sovereign',
          'founding_beta': true,
          'unlimited': true,
          'estate_access': true,
          'lifetime_family_estate': false,
        }),
        200,
      );
    });

    final snap = await StripeService.fetchSubscriptionStatus(
      uid: 'eIGZgYb49eeCR4Bsa5ABtHr94L63',
      client: mockClient,
    );

    final expectedBase = Uri.parse(kApiBaseUrl);
    expect(capturedReq, isNotNull);
    expect(capturedReq!.method, 'GET');
    expect(capturedReq!.url.scheme, expectedBase.scheme);
    expect(capturedReq!.url.host, expectedBase.host);
    expect(capturedReq!.url.port, expectedBase.port);
    expect(capturedReq!.url.path, '/api/stripe/subscription-status');
    expect(capturedReq!.url.queryParameters['uid'], 'eIGZgYb49eeCR4Bsa5ABtHr94L63');
    expect(capturedReq!.headers['Authorization'], 'Bearer test_jwt');

    expect(snap, isNotNull);
    expect(snap!.foundingBeta, isTrue);
    expect(snap.isFoundingBeta, isTrue);
    expect(snap.stripeTier, 'sovereign');
    expect(snap.lifetimeFamilyEstate, isFalse);
    expect(snap.estateAccess, isTrue);
  });

  test('T-PCF-05: openCustomerPortal distinguishes 200 no_billing_account, legacy 404, 200 portal_url, and 502 error', () async {
    HttpAuthClient.tokenProviderOverride = () async => 'portal-tok-pcf';

    // 1. HTTP 200 with has_billing_account: false
    final mock200NoAcct = MockClient((_) async => http.Response(
      jsonEncode({
        'has_billing_account': false,
        'status': 'no_billing_account',
        'portal_url': null,
        'message': "You don't have a billing account yet.",
      }),
      200,
    ));
    final resNoAcct = await StripeService.openCustomerPortal(client: mock200NoAcct);
    expect(resNoAcct.opened, isFalse);
    expect(resNoAcct.hasBillingAccount, isFalse);
    expect(resNoAcct.errorMessage, contains("don't have a billing account"));

    // 2. Legacy HTTP 404 no_billing_account fallback
    final mock404 = MockClient((_) async => http.Response(
      jsonEncode({'detail': {'error': 'no_billing_account'}}),
      404,
    ));
    final res404 = await StripeService.openCustomerPortal(client: mock404);
    expect(res404.opened, isFalse);
    expect(res404.hasBillingAccount, isFalse);

    // 3. HTTP 502 real error keeps hasBillingAccount: true (does not falsely say no account)
    final mock502 = MockClient((_) async => http.Response('{"detail":"Stripe error"}', 502));
    final res502 = await StripeService.openCustomerPortal(client: mock502);
    expect(res502.opened, isFalse);
    expect(res502.hasBillingAccount, isTrue);
    expect(res502.errorMessage, contains('Unable to open Stripe billing portal'));
  });
}
