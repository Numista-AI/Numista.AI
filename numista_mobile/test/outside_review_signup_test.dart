import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/screens/base_layout.dart';
import 'package:numista_ai/screens/login_screen.dart';
import 'package:numista_ai/widgets/morgan_feedback_drawer.dart';

void main() {
  group('DEC-008 Wave 2 (SU-1..SU-9)', () {
    testWidgets('SU-3..SU-9: LoginScreen Create Account fits 1280x800 with Password default and clean copy',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(const MaterialApp(home: LoginScreen(initialTab: 1)));
      await tester.pumpAndSettle();

      // SU-8: Visible non-affiliation disclaimer near logo
      expect(find.textContaining('not affiliated with Numista.com'), findsOneWidget);

      // SU-5: Founder name placeholder removed, replaced with 'e.g. Alex'
      expect(find.textContaining('Eric  (or leave blank)'), findsNothing);
      final nameField = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == 'e.g. Alex',
      );
      expect(nameField, findsOneWidget);

      // SU-4: Password is default and segmented toggle shows Password + 6-Digit PIN
      expect(find.text('Choose a Password'), findsOneWidget);
      expect(find.text('Password'), findsOneWidget);
      expect(find.text('6-Digit PIN'), findsOneWidget);
      expect(find.textContaining('Older account?'), findsNothing);

      // SU-6: Vault explanation helper line present
      expect(find.textContaining('Your Vault is your private workspace'), findsOneWidget);

      // SU-9: Terms checkbox has >= 44x44 hit target
      final checkboxFinder = find.byType(Checkbox);
      expect(checkboxFinder, findsOneWidget);
      final checkboxSize = tester.getSize(checkboxFinder);
      expect(checkboxSize.width, greaterThanOrEqualTo(44));
      expect(checkboxSize.height, greaterThanOrEqualTo(44));
    });

    test('SU-2: web/index.html contains branded first-paint #numista-splash removed on flutter-first-frame', () {
      final html = File('web/index.html').readAsStringSync();
      expect(html, contains('id="numista-splash"'));
      expect(html, contains('flutter-first-frame'));
      expect(html, contains('not affiliated with Numista.com'));
    });

    test('SU-1: AuthService.createAccount sends email verification', () {
      final authSrc = File('lib/services/auth_service.dart').readAsStringSync();
      expect(authSrc, contains('sendEmailVerification()'));
    });

    testWidgets('SU-1: VerifyEmailBanner height is <= 40px and dismissible', (WidgetTester tester) async {
      bool dismissed = false;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: VerifyEmailBanner(
            resending: false,
            onResend: () {},
            onDismiss: () => dismissed = true,
          ),
        ),
      ));
      final size = tester.getSize(find.byType(VerifyEmailBanner));
      expect(size.height, lessThanOrEqualTo(40));
      await tester.tap(find.byIcon(Icons.close));
      expect(dismissed, isTrue);
    });

    testWidgets('FeedbackDrawerOverlay KeyboardListener uses skipTraversal over LoginScreen on desktop and mobile',
        (WidgetTester tester) async {
      for (final size in const [Size(1280, 800), Size(390, 844)]) {
        for (final tab in const [0, 1]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          await tester.pumpWidget(MaterialApp(
            home: FeedbackDrawerOverlay(child: LoginScreen(initialTab: tab)),
          ));
          await tester.pumpAndSettle();
          final klFinder = find.descendant(
            of: find.byType(FeedbackDrawerOverlay),
            matching: find.byType(KeyboardListener),
          );
          expect(klFinder, findsOneWidget);
          final kl = tester.widget<KeyboardListener>(klFinder);
          expect(kl.focusNode.skipTraversal, isTrue);
          expect(tester.takeException(), isNull);
        }
      }
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  });
}
