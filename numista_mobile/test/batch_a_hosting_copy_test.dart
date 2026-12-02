import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:numista_ai/screens/add_coins_hub.dart';
import 'package:numista_ai/screens/coin_detail_screen.dart';
import 'package:numista_ai/screens/login_screen.dart';
import 'package:numista_ai/services/http_auth_client.dart';
import 'package:numista_ai/utils/wcag_contrast.dart';
import 'package:numista_ai/widgets/extraction_success_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({'add_coins_hub_tour_dismissed': true});
    HttpAuthClient.tokenProviderOverride = () async => 'mock-test-token';
  });

  tearDown(() {
    HttpAuthClient.tokenProviderOverride = null;
  });

  group('A1 hosting rewrites', () {
    test('every rewrite destination exists and /catalog/** loads the app', () {
      final firebase = jsonDecode(File('firebase.json').readAsStringSync()) as Map<String, dynamic>;
      final rewrites = (firebase['hosting'] as Map<String, dynamic>)['rewrites'] as List;
      final builtRoot = Directory('build/web');
      final built = builtRoot.existsSync();

      String? catalogStar;
      for (final raw in rewrites) {
        final rewrite = raw as Map<String, dynamic>;
        if (rewrite['source'] == '/catalog/**') {
          catalogStar = rewrite['destination'] as String?;
        }
        final dest = rewrite['destination'];
        if (dest is! String) continue;
        final rel = dest.startsWith('/') ? dest.substring(1) : dest;
        expect(
          File('web/$rel').existsSync(),
          isTrue,
          reason: 'rewrite destination $dest is missing from web/ (copied into the web build)',
        );
        if (built) {
          expect(
            File('build/web/$rel').existsSync(),
            isTrue,
            reason: 'rewrite destination $dest is missing from the built web output',
          );
        }
      }

      expect(catalogStar, '/index.html');
      expect(
        rewrites.where((r) => (r as Map)['destination'] == '/catalog_unknown.html'),
        isEmpty,
      );

      final redirects = (firebase['hosting'] as Map<String, dynamic>)['redirects'] as List;
      final legacy = redirects.where((r) {
        final source = ((r as Map)['source'] ?? '').toString();
        return source.startsWith('/catalog/NAC1.');
      });
      expect(legacy.length, 10); // five legacy NAC codes, each with and without a trailing slash
    });
  });

  group('A2 sitemap', () {
    test('lastmod values are real dates and not in the future', () {
      final xml = File('web/sitemap.xml').readAsStringSync();
      final locs = RegExp(r'<loc>([^<]+)</loc>').allMatches(xml).map((m) => m.group(1)!).toList();
      final dates = RegExp(r'<lastmod>([^<]+)</lastmod>').allMatches(xml).map((m) => m.group(1)!).toList();
      expect(locs.length, greaterThanOrEqualTo(7));
      expect(dates.length, locs.length);
      expect(locs, contains('https://numista.ai/catalog'));

      final today = DateTime.now().toUtc();
      final todayDate = DateTime.utc(today.year, today.month, today.day);
      for (final raw in dates) {
        expect(RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(raw), isTrue, reason: raw);
        final parts = raw.split('-').map(int.parse).toList();
        final parsed = DateTime.utc(parts[0], parts[1], parts[2]);
        expect(parsed.isAfter(todayDate), isFalse, reason: '$raw is in the future');
      }
    });
  });

  group('A3 delete dialog', () {
    test('empty year and denomination says this item', () {
      expect(
        collectionDeletePrompt(year: '', denomination: ''),
        'Remove "this item" from your collection? This cannot be undone.',
      );
      expect(
        collectionDeletePrompt(year: '   ', denomination: ' '),
        contains('this item'),
      );
      expect(collectionDeletePrompt(year: '', denomination: ''), isNot(contains('Remove ""')));
      expect(collectionDeletePrompt(year: '', denomination: ''), isNot(contains('Remove " "')));
    });

    test('a real year and denomination stay in the prompt', () {
      expect(
        collectionDeletePrompt(year: '1921', denomination: 'Morgan Dollar'),
        'Remove "1921 Morgan Dollar" from your collection? This cannot be undone.',
      );
    });

    testWidgets('empty label is visible in a dialog', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () {
                showDialog<void>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    content: Text(collectionDeletePrompt(year: '', denomination: '')),
                  ),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Remove "this item"'), findsOneWidget);
    });
  });

  group('A3 camera fallback', () {
    test('no-camera messages include an upload hint', () {
      const webMessage = "We couldn't find a camera on this device — upload a photo file instead.";
      const hubMessage = 'No camera found on this device — upload a photo file instead.';
      expect(webMessage.toLowerCase(), contains('upload'));
      expect(hubMessage.toLowerCase(), contains('upload'));
      expect(cameraErrorWithUploadHint(''), hubMessage);
      expect(
        cameraErrorWithUploadHint('Camera access was denied. Please allow camera permissions in your browser settings.'),
        contains('Upload a photo file instead.'),
      );
      expect(
        cameraErrorWithUploadHint(hubMessage),
        hubMessage,
      );

      final webSrc = File('lib/services/camera_capture_service_web.dart').readAsStringSync();
      expect(webSrc, contains(webMessage));
      expect(webSrc, isNot(contains("We couldn't find a camera on this device.\"")));

      final hubSrc = File('lib/screens/add_coins_hub.dart').readAsStringSync();
      expect(hubSrc, contains(hubMessage));
      final pick = hubSrc.substring(hubSrc.indexOf('Future<void> _pickCamImage'), hubSrc.indexOf('void _showImageSourcePicker'));
      expect(pick, contains('cameraErrorWithUploadHint'));
    });
  });

  group('A3 photo save copy', () {
    testWidgets('photo save dialog says the coin is saved now', (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: PhotoIdSavedDialog(),
      ));
      expect(find.text('Saved to your collection'), findsOneWidget);
      expect(find.textContaining('saved now'), findsOneWidget);
      expect(find.textContaining('Review Hub'), findsNothing);
    });

    test('photo confirm path does not open the Review Hub dialog', () {
      final src = File('lib/screens/add_coins_hub.dart').readAsStringSync();
      final body = src.substring(
        src.indexOf('Future<void> _confirmAndSaveCameraCoin'),
        src.indexOf('void _resetCameraScanner'),
      );
      expect(body, contains('_showPhotoSavedDialog'));
      expect(body, isNot(contains('_showSuccessDialog')));
    });
  });

  group('A3 one add menu at a time', () {
    testWidgets('More ways replaces the quick cards instead of stacking on them', (tester) async {
      tester.view.physicalSize = const Size(1280, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(const MaterialApp(home: AddCoinsHub()));
      await tester.pumpAndSettle();

      expect(find.text('Take a photo'), findsOneWidget);
      expect(find.text('Upload Files'), findsNothing);

      await tester.tap(find.text('More ways to add'));
      await tester.pumpAndSettle();

      expect(find.text('Fewer ways to add'), findsOneWidget);
      expect(find.text('Take a photo'), findsNothing);
      expect(find.text('Upload Files'), findsOneWidget);
      expect(find.text('Add New Coins'), findsOneWidget);
    });
  });

  group('A3 login contrast', () {
    test('black on white is the WCAG maximum', () {
      final ratio = wcagContrastRatio(const Color(0xFF000000), const Color(0xFFFFFFFF));
      expect(ratio, closeTo(21, 0.05));
    });

    testWidgets('inactive tab and New here link meet WCAG AA at 1280x800', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(const MaterialApp(home: LoginScreen(initialTab: 0)));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final tabBar = tester.widget<TabBar>(find.byType(TabBar));
      final inactive = tabBar.unselectedLabelColor!;
      final tabRatio = wcagContrastRatio(inactive, const Color(0xFFF0F2F6));
      expect(tabRatio, greaterThanOrEqualTo(4.5));

      final tabBox = tester.getSize(find.byType(TabBar));
      expect(tabBox.height, greaterThanOrEqualTo(44));

      final newHere = tester.widget<Text>(find.text('New here? Create a free account'));
      final linkRatio = wcagContrastRatio(newHere.style!.color!, const Color(0xFFFFFFFF));
      expect(linkRatio, greaterThanOrEqualTo(4.5));
      expect(newHere.style!.fontSize!, greaterThanOrEqualTo(14));

      expect(find.textContaining('Your Vault is your private workspace'), findsNothing);
      expect(find.text('Sign In'), findsWidgets);
      expect(find.text('Create Account'), findsOneWidget);
    });

    testWidgets('phone disclaimer contrast meets WCAG AA', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(const MaterialApp(home: LoginScreen(initialTab: 1)));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final disclaimer = tester.widget<Text>(
        find.text('Independent platform — not affiliated with Numista.com'),
      );
      final ratio = wcagContrastRatio(disclaimer.style!.color!, const Color(0xFFF0F4FA));
      expect(ratio, greaterThanOrEqualTo(4.5));
      expect(find.textContaining('Your Vault is your private workspace'), findsOneWidget);
    });
  });

  group('A3 shipped importer copy', () {
    test('receipt label and timing copy, and placeholder invoices render as a dash', () {
      final html = File('web/add_coins.html').readAsStringSync();
      expect(html, contains("image:'Image / Receipt Scan'"));
      expect(html, isNot(contains("image:'Coin Image'")));
      expect(html, contains('Typically finishes in 15'));
      expect(html, isNot(contains('results in ~15 seconds')));
      expect(html, isNot(contains('s remaining')));
      expect(html, contains('function paperTrailInvoiceText'));
      expect(html, contains('paperTrailInvoiceText(rec.invoice_number)'));

      final result = Process.runSync('node', ['-e', '''
        function escHtml(s) { return String(s||'').replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;'); }
        function maskPII(text) { return text; }
        ${RegExp(r'function isPlaceholderInvoice\(value\) \{[\s\S]*?\n\}').firstMatch(html)!.group(0)}
        ${RegExp(r'function paperTrailInvoiceText\(value\) \{[\s\S]*?\n\}').firstMatch(html)!.group(0)}
        const cases = [
          ['&mdash;', '&mdash;'],
          ['&amp;mdash;', '&mdash;'],
          ['\\u2014', '&mdash;'],
          ['', '&mdash;'],
          ['USM-26-QA-748291', 'USM-26-QA-748291'],
          ['A&B', 'A&amp;B'],
        ];
        for (const [input, expected] of cases) {
          const actual = paperTrailInvoiceText(input);
          if (actual !== expected) {
            console.error(JSON.stringify({input, expected, actual}));
            process.exit(1);
          }
        }
        console.log('ok');
      ''']);
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      expect(result.stdout.toString(), contains('ok'));
    });
  });
}
