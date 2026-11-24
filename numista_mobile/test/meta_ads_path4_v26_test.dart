import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:numista_ai/screens/login_screen.dart';
import 'package:numista_ai/screens/privacy_screen.dart';
import 'package:numista_ai/screens/public_info_screens.dart';
import 'package:numista_ai/services/auth_service.dart';
import 'package:numista_ai/services/meta_measurement_service.dart';

void main() {
  tearDown(() {
    MetaMeasurementService.debugGpcOverride = null;
    MetaMeasurementService.clearAdClickParams();
  });

  group('Meta Ads v2.6 Path 4 — MetaMeasurementService & P5 Requests', () {
    test('captures fbclid and utm in sessionStorage, honors 5-min TTL, clears on signOut', () {
      MetaMeasurementService.clearAdClickParams();
      MetaMeasurementService.captureAdClickParams(
        Uri.parse('https://numista.ai/?fbclid=TEST_FBCLID_123&utm_campaign=numista_tg26&utm_source=meta'),
      );
      expect(MetaMeasurementService.getStoredFbclid(), 'TEST_FBCLID_123');
      expect(MetaMeasurementService.getStoredUtms(), <String, String>{
        'utm_campaign': 'numista_tg26',
        'utm_source': 'meta',
      });
      expect(MetaMeasurementService.hasAdLandingMarker(), isTrue);

      // Build completion URL with and without fbclid (Case 1 & Case 7)
      final nonce = List.filled(64, 'a').join();
      expect(
        MetaMeasurementService.buildCompletionUrl(nonce: nonce, fbclid: 'TEST FB'),
        'https://go.numista.ai/signup-complete.html?fbclid=TEST+FB#t=$nonce',
      );
      expect(
        MetaMeasurementService.buildCompletionUrl(nonce: nonce, fbclid: null),
        'https://go.numista.ai/signup-complete.html#t=$nonce',
      );

      // Redirect TTL guard fails closed after 5 minutes
      final start = DateTime.utc(2026, 12, 15, 5, 0, 0);
      MetaMeasurementService.savePendingSignupConsent(
        tab: 'create_account',
        consent: true,
        nowUtc: start,
      );
      expect(
        MetaMeasurementService.consumePendingSignupConsent(
          nowUtc: start.add(const Duration(minutes: 4)),
        ),
        isTrue,
      );
      // Consumed once -> second read is false
      expect(
        MetaMeasurementService.consumePendingSignupConsent(
          nowUtc: start.add(const Duration(minutes: 4)),
        ),
        isFalse,
      );
      // Expired (> 5 minutes) -> false
      MetaMeasurementService.savePendingSignupConsent(
        tab: 'create_account',
        consent: true,
        nowUtc: start,
      );
      expect(
        MetaMeasurementService.consumePendingSignupConsent(
          nowUtc: start.add(const Duration(minutes: 6)),
        ),
        isFalse,
      );

      MetaMeasurementService.clearAdClickParams();
      expect(MetaMeasurementService.getStoredFbclid(), isNull);
      expect(MetaMeasurementService.getStoredUtms(), isEmpty);
      expect(MetaMeasurementService.hasAdLandingMarker(), isFalse);
    });

    test('P5 exact-request test: POST /api/auth/complete-registration asserts URL, method, headers, body & redirect', () async {
      MetaMeasurementService.captureAdClickParams(
        Uri.parse('https://numista.ai/?fbclid=TEST_FBCLID_999&utm_campaign=meta_dec'),
      );
      final nonce = List.filled(64, 'b').join();
      final capturedRequests = <http.Request>[];
      final redirectedUrls = <String>[];

      final mockClient = MockClient((http.Request request) async {
        capturedRequests.add(request);
        return http.Response(
          jsonEncode(<String, dynamic>{
            'is_new_registration': true,
            'should_measure': true,
            'measurement_nonce': nonce,
          }),
          200,
          headers: <String, String>{'content-type': 'application/json'},
        );
      });

      final target = await MetaMeasurementService.completeRegistrationAndMaybeRedirect(
        idToken: 'test-id-token-xyz',
        consentGiven: true,
        gpcActiveOverride: false,
        apiBaseUrl: 'https://numista.ai',
        httpClient: mockClient,
        redirectHandler: redirectedUrls.add,
      );

      expect(capturedRequests.length, 1);
      final req = capturedRequests.single;
      expect(req.method, 'POST');
      expect(req.url.toString(), 'https://numista.ai/api/auth/complete-registration');
      expect(req.headers['Authorization'], 'Bearer test-id-token-xyz');
      expect(req.headers['Content-Type'], startsWith('application/json'));
      expect(req.headers.containsKey('Sec-GPC'), isFalse);
      final payload = jsonDecode(req.body) as Map<String, dynamic>;
      expect(payload, <String, dynamic>{
        'consent_given': true,
        'gpc_active': false,
        'meta_ad_landing_marker': true,
      });

      expect(target, 'https://go.numista.ai/signup-complete.html?fbclid=TEST_FBCLID_999#t=$nonce');
      expect(redirectedUrls, <String>[target!]);
      // Cleared from sessionStorage after signup completion
      expect(MetaMeasurementService.getStoredFbclid(), isNull);
    });

    test('P5 exact-request test with Sec-GPC: 1 forces consent_given=false and blocks redirect', () async {
      MetaMeasurementService.captureAdClickParams(
        Uri.parse('https://numista.ai/?fbclid=TEST_GPC_1'),
      );
      final capturedRequests = <http.Request>[];
      final redirectedUrls = <String>[];

      final mockClient = MockClient((http.Request request) async {
        capturedRequests.add(request);
        return http.Response(
          jsonEncode(<String, dynamic>{
            'is_new_registration': true,
            'should_measure': false,
            'measurement_nonce': null,
          }),
          200,
        );
      });

      final target = await MetaMeasurementService.completeRegistrationAndMaybeRedirect(
        idToken: 'test-id-token-gpc',
        consentGiven: true,
        gpcActiveOverride: true,
        apiBaseUrl: 'https://numista.ai',
        httpClient: mockClient,
        redirectHandler: redirectedUrls.add,
      );

      expect(capturedRequests.length, 1);
      final req = capturedRequests.single;
      expect(req.method, 'POST');
      expect(req.url.toString(), 'https://numista.ai/api/auth/complete-registration');
      expect(req.headers['Authorization'], 'Bearer test-id-token-gpc');
      expect(req.headers['Sec-GPC'], '1');
      final payload = jsonDecode(req.body) as Map<String, dynamic>;
      expect(payload['consent_given'], isFalse);
      expect(payload['gpc_active'], isTrue);
      expect(target, isNull);
      expect(redirectedUrls, isEmpty);
      expect(MetaMeasurementService.getStoredFbclid(), isNull);
    });

    test('AuthResult carries isNewUser defaulting false on signIn/failure and optional on success', () {
      final failRes = AuthResult.failure('err');
      expect(failRes.ok, isFalse);
      expect(failRes.isNewUser, isFalse);

      final defaultOk = AuthResult.success();
      expect(defaultOk.ok, isTrue);
      expect(defaultOk.isNewUser, isFalse);

      final newUserOk = AuthResult.success(isNewUser: true);
      expect(newUserOk.ok, isTrue);
      expect(newUserOk.isNewUser, isTrue);
    });

    test('handlePendingGoogleRedirect handles new/returning users & consumes 5-min TTL consent', () async {
      final calls = <bool>[];
      Future<String?> capturePostSignup({required bool consentGiven}) async {
        calls.add(consentGiven);
        return null;
      }

      // 1. Valid create_account consent + new non-anonymous user -> calls postSignup(true) & deletes flag
      MetaMeasurementService.savePendingSignupConsent(
        tab: 'create_account',
        consent: true,
        nowUtc: DateTime.now().toUtc(),
      );
      await AuthService.handlePendingGoogleRedirect(
        getRedirectResultOverride: () async => _FakeUserCredential(
          user: _FakeUser(isAnonymous: false),
          additionalUserInfo: _FakeAdditionalUserInfo(isNewUser: true),
        ),
        postSignupOverride: capturePostSignup,
      );
      expect(calls, <bool>[true]);
      expect(MetaMeasurementService.consumePendingSignupConsent(), isFalse);

      // 2. Returning Google user -> skips postSignup even with stored consent, and deletes flag
      MetaMeasurementService.savePendingSignupConsent(
        tab: 'create_account',
        consent: true,
        nowUtc: DateTime.now().toUtc(),
      );
      await AuthService.handlePendingGoogleRedirect(
        getRedirectResultOverride: () async => _FakeUserCredential(
          user: _FakeUser(isAnonymous: false),
          additionalUserInfo: _FakeAdditionalUserInfo(isNewUser: false),
        ),
        postSignupOverride: capturePostSignup,
      );
      expect(calls, <bool>[true]);
      expect(MetaMeasurementService.consumePendingSignupConsent(), isFalse);

      // 3. Expired consent on new user -> calls postSignup(false) (fail-closed)
      MetaMeasurementService.savePendingSignupConsent(
        tab: 'create_account',
        consent: true,
        nowUtc: DateTime.now().toUtc().subtract(const Duration(minutes: 6)),
      );
      await AuthService.handlePendingGoogleRedirect(
        getRedirectResultOverride: () async => _FakeUserCredential(
          user: _FakeUser(isAnonymous: false),
          additionalUserInfo: _FakeAdditionalUserInfo(isNewUser: true),
        ),
        postSignupOverride: capturePostSignup,
      );
      expect(calls, <bool>[true, false]);
    });

    test('runWithSignupGate blocks waitForPendingPostSignup until async work finishes or throws', () async {
      final gate = Completer<void>();
      var waiterDone = false;

      final actionFuture = MetaMeasurementService.runWithSignupGate(() async {
        await gate.future;
        return 'ok';
      });
      final waiterFuture = MetaMeasurementService.waitForPendingPostSignup().then((_) {
        waiterDone = true;
      });

      await Future<void>.delayed(Duration.zero);
      expect(waiterDone, isFalse);

      gate.complete();
      expect(await actionFuture, 'ok');
      await waiterFuture;
      expect(waiterDone, isTrue);

      // Verify gate clears even on thrown exception
      await expectLater(
        MetaMeasurementService.runWithSignupGate(() async => throw StateError('boom')),
        throwsStateError,
      );
      await MetaMeasurementService.waitForPendingPostSignup();
    });
  });

  group('Meta Ads v2.6 UI Tests — Login Consent, Privacy Screen & Pricing', () {
    testWidgets('Create Account tab renders unchecked Decision 1 consent box; Sign In tab hides it', (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      MetaMeasurementService.debugGpcOverride = false;

      // Sign In tab (initialTab: 0) -> no measurement checkbox or GPC notice
      await tester.pumpWidget(const MaterialApp(home: LoginScreen(initialTab: 0)));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('ad_measurement_consent_checkbox')), findsNothing);
      expect(find.text('Optional: Help us measure our ads.'), findsNothing);

      // Switch to Create Account tab -> optional box visible and UNCHECKED by default
      await tester.tap(find.text('Create Account'));
      await tester.pumpAndSettle();

      final checkboxFinder = find.byKey(const Key('ad_measurement_consent_checkbox'));
      expect(checkboxFinder, findsOneWidget);
      final checkboxWidget = tester.widget<Checkbox>(checkboxFinder);
      expect(checkboxWidget.value, isFalse);
      expect(find.text('Optional: Help us measure our ads.'), findsOneWidget);
      expect(
        find.textContaining('Meta (Facebook and Instagram) a one-time notice that you created an account'),
        findsOneWidget,
      );
    });

    testWidgets('GPC active on Create Account tab replaces consent checkbox with exact GPC notice', (WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      MetaMeasurementService.debugGpcOverride = true;

      await tester.pumpWidget(const MaterialApp(home: LoginScreen(initialTab: 1)));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('ad_measurement_consent_checkbox')), findsNothing);
      expect(find.byKey(const Key('create_account_gpc_notice')), findsOneWidget);
      expect(
        find.text(
          "Your browser's privacy setting (Global Privacy Control) is on. We will honor it and will not send a signup notice to Meta.",
        ),
        findsOneWidget,
      );
    });

    testWidgets('PrivacyScreen renders Decision 2 Sections 4, 7 (Meta), 8 (U.S. state rights) and support@numista.ai', (WidgetTester tester) async {
      await tester.pumpWidget(const MaterialApp(home: PrivacyScreen()));
      await tester.pumpAndSettle();

      expect(find.textContaining('Last updated: November 24, 2026'), findsOneWidget);
      expect(find.textContaining('We do not place a Meta advertising tracker on our regular website pages.'), findsOneWidget);
      expect(find.textContaining('7. Advertising measurement (Meta)'), findsOneWidget);
      expect(find.textContaining('8. Your privacy choices and U.S. state rights'), findsOneWidget);
      expect(find.textContaining('support@numista.ai'), findsWidgets);
      expect(find.textContaining('No data is shared with third-party advertisers'), findsNothing);
    });

    testWidgets('/pricing renders all 7 locked tiers, yearly + 12-month monthly CHRISTMAS2026 prices, end date, and renewal', (WidgetTester tester) async {
      await tester.pumpWidget(const MaterialApp(home: PublicInfoShell(targetRoute: '/pricing')));
      await tester.pumpAndSettle();

      for (final token in <String>[
        'Guests',
        'Free',
        'Copper',
        'Silver',
        'Platinum',
        'Gold',
        'Lifetime Family Estate',
        r'$19.99/yr',
        r'$39.99/yr',
        r'$49.50/yr',
        r'$75.00/yr',
        r'$1.99/mo',
        r'$3.99/mo',
        r'$4.99/mo',
        r'$7.99/mo',
        r'$500.00',
        'CHRISTMAS2026',
        'available through Jan 15, 2027',
        'renews at full regular price',
        'Why is Gold our top tier?',
      ]) {
        expect(find.textContaining(token), findsWidgets, reason: 'Missing /pricing token: $token');
      }
      expect(find.textContaining('Early Access Included'), findsNothing);
    });
  });
}

class _FakeUser extends Fake implements User {
  @override
  final bool isAnonymous;
  _FakeUser({required this.isAnonymous});
}

class _FakeAdditionalUserInfo extends Fake implements AdditionalUserInfo {
  @override
  final bool isNewUser;
  _FakeAdditionalUserInfo({required this.isNewUser});
}

class _FakeUserCredential extends Fake implements UserCredential {
  @override
  final User? user;
  @override
  final AdditionalUserInfo? additionalUserInfo;
  _FakeUserCredential({required this.user, required this.additionalUserInfo});
}
