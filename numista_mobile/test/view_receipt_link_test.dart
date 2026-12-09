import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:numista_ai/screens/review_hub_screen.dart';
import 'package:numista_ai/services/http_auth_client.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    HttpAuthClient.tokenProviderOverride = null;
    HttpAuthClient.httpClientOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/url_launcher'), null);
  });

  testWidgets('T-VR-05: PaperTrail View Scan launches opaque signed_url with zero token= and zero email',
      (tester) async {
    const signedUrl =
        'https://receipttest---numista-backend-qntvrqvxma-uc.a.run.app/api/receipts/signed/abcdefghijklmnopqrstuvwxyz0123456789ABCDEF.1899999999.0123456789abcdef0123456789abcdef';
    final List<MethodCall> launchCalls = [];
    final List<Uri> requestedUrls = [];

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/url_launcher'), (call) async {
      launchCalls.add(call);
      if (call.method == 'canLaunch') return true;
      if (call.method == 'launch' || call.method == 'launchUrl') return true;
      return true;
    });

    HttpAuthClient.tokenProviderOverride = () async => 'fake-firebase-id-token-should-not-appear';
    HttpAuthClient.httpClientOverride = MockClient((req) async {
      requestedUrls.add(req.url);
      if (req.url.path == '/api/receipts/buyer%40example.com') {
        return http.Response(
          jsonEncode({
            'receipts': [
              {
                'receipt_id': 'rec_101',
                'original_filename': 'invoice_101.pdf',
                'uploaded_at': '2026-12-08T12:00:00Z',
              }
            ],
          }),
          200,
        );
      }
      if (req.url.path == '/api/receipts/buyer%40example.com/rec_101/view_url') {
        return http.Response(
          jsonEncode({
            'receipt_id': 'rec_101',
            'signed_url': signedUrl,
            'filename': 'invoice_101.pdf',
            'file_type': 'pdf',
            'expires_seconds': 300,
          }),
          200,
        );
      }
      return http.Response('Not found', 404);
    });

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: PaperTrailReceiptsDialogContent(
            userEmail: 'buyer@example.com',
            apiUrl: 'https://receipttest---numista-backend-qntvrqvxma-uc.a.run.app',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('invoice_101.pdf'), findsOneWidget);
    await tester.tap(find.text('View Scan'));
    await tester.pumpAndSettle();

    expect(
      requestedUrls.any((u) => u.path.endsWith('/view_url')),
      isTrue,
    );
    final launchedUrls = launchCalls
        .where((c) => c.method == 'launch' || c.method == 'launchUrl')
        .map((c) => (c.arguments as Map)['url']?.toString() ?? '')
        .toList();
    expect(launchedUrls, contains(signedUrl));
    for (final url in launchedUrls) {
      expect(url.contains('token='), isFalse);
      expect(url.contains('fake-firebase-id-token'), isFalse);
      expect(url.contains('buyer@example.com'), isFalse);
      expect(url.contains('%40'), isFalse);
    }
  });

  test('T-VR-06: add_coins.html hardening, dead public/add_coins.html retired, dual firestore.rules deny tickets', () {
    final mobileRoot = Directory.current.path.endsWith('numista_mobile')
        ? Directory.current.parent
        : Directory.current;
    final repoRoot = mobileRoot.path;

    // 1. Dead unmounted copy deleted
    final deadCopy = File('$repoRoot/numista_backend/public/add_coins.html');
    expect(deadCopy.existsSync(), isFalse);

    // 2. Active Hosting add_coins.html hardened with getAuthHeader(), !r.ok guard, and noopener,noreferrer
    final activeAddCoins = File('$repoRoot/numista_mobile/web/add_coins.html').readAsStringSync();
    expect(activeAddCoins.contains('getAuthHeader()'), isTrue);
    expect(activeAddCoins.contains('if (!r.ok)'), isTrue);
    expect(activeAddCoins.contains("window.open(data.signed_url, '_blank', 'noopener,noreferrer')"), isTrue);

    // 3. GEM Note 1: both firestore.rules files lock down receipt_view_tickets
    for (final rel in ['numista_mobile/firestore.rules', 'numista_backend/firestore.rules']) {
      final rules = File('$repoRoot/$rel').readAsStringSync();
      expect(rules.contains('match /receipt_view_tickets/{ticketId}'), isTrue, reason: rel);
      expect(rules.contains('allow read, write: if false;'), isTrue, reason: rel);
    }
  });
}
