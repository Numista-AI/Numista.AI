// T-SBA-13: Above-the-Fold, Button Height, Font Size, Reading Order & 200% Zoom Guard
// T-SBA-12: Zero Layout Shift on Desktop Flag Flip & Steady-State RC Refresh

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/config/sba_vetcert_config.dart';
import 'package:numista_ai/screens/login_screen.dart';
import 'package:numista_ai/widgets/sba_vetcert_widgets.dart';

Future<void> _loadBundledRobotoFont() async {
  final loader = FontLoader('Roboto');
  for (final path in const [
    'assets/fonts/Roboto-Regular.ttf',
    'assets/fonts/Roboto-Bold.ttf',
  ]) {
    final bytes = File(path).readAsBytesSync();
    loader.addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
  }
  await loader.load();
}

Widget _wrapApp(Widget home) => MaterialApp(
      theme: ThemeData(fontFamily: 'Roboto'),
      home: home,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await _loadBundledRobotoFont();
  });

  const desktopCases = <Size>[
    Size(1024, 700), // MUST PASS: Sign In bottom <= 700.0
    Size(1280, 720), // Sign In bottom <= 720.0
    Size(1366, 768), // Sign In bottom <= 768.0
    Size(1440, 800), // Sign In bottom <= 800.0
  ];

  group('T-SBA-13 Sign In Above-the-Fold & 10 Dec Hard-Limit Regression Guard', () {
    tearDown(() => SbaVetCertConfig.instance.resetForTest());

    for (final flagOn in [true, false]) {
      for (final size in desktopCases) {
        testWidgets(
          'Desktop ${size.width.toInt()}x${size.height.toInt()} Flag=${flagOn ? "ON" : "OFF"}: '
          'Sign In whole button <= ${size.height.toInt()}px, height >= 56px, secondary >= 48px',
          (tester) async {
            if (flagOn) {
              SbaVetCertConfig.instance.resetForTest(
                nowUtc: DateTime.utc(2026, 12, 10, 12),
                isWebOverride: true,
              );
            } else {
              SbaVetCertConfig.instance.setStateForTest(
                SbaVetCertState.off,
                isWebOverride: true,
              );
            }

            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1.0;
            addTearDown(tester.view.resetPhysicalSize);
            addTearDown(tester.view.resetDevicePixelRatio);

            await tester.pumpWidget(_wrapApp(const LoginScreen(initialTab: 0)));
            await tester.pumpAndSettle();

            final signInBtn = find.byKey(const Key('login_sign_in_submit_button'));
            expect(signInBtn, findsOneWidget);
            final rect = tester.getRect(signInBtn);

            // HARD FAIL: whole Sign In button (bottom edge included) MUST be above viewport height
            expect(
              rect.bottom,
              lessThanOrEqualTo(size.height),
              reason: 'Sign In button bottom (${rect.bottom}) dropped below ${size.height}px!',
            );
            if (size.width == 1024 && size.height == 700) {
              expect(rect.bottom, lessThanOrEqualTo(700.0));
            }
            // HARD FAIL: main button >= 56px tall
            expect(rect.height, greaterThanOrEqualTo(56.0));

            // Secondary buttons >= 48px tall and cleanly visible above fold
            final googleRect = tester.getRect(find.widgetWithText(OutlinedButton, 'Continue with Google'));
            final demoRect = tester.getRect(find.widgetWithText(OutlinedButton, 'Explore Demo Vault'));
            expect(googleRect.height, greaterThanOrEqualTo(48.0));
            expect(demoRect.height, greaterThanOrEqualTo(48.0));
            expect(googleRect.bottom, lessThanOrEqualTo(size.height));
            expect(demoRect.bottom, lessThanOrEqualTo(size.height));
          },
        );
      }

      testWidgets(
        'Desktop 1024x700 Create Account Flag=${flagOn ? "ON" : "OFF"}: '
        'Create My Account and Vault whole button <= 700px and height >= 56px',
        (tester) async {
          if (flagOn) {
            SbaVetCertConfig.instance.resetForTest(
              nowUtc: DateTime.utc(2026, 12, 10, 12),
              isWebOverride: true,
            );
          } else {
            SbaVetCertConfig.instance.setStateForTest(
              SbaVetCertState.off,
              isWebOverride: true,
            );
          }

          tester.view.physicalSize = const Size(1024, 700);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          await tester.pumpWidget(_wrapApp(const LoginScreen(initialTab: 1)));
          await tester.pumpAndSettle();

          final createBtn = find.byKey(const Key('login_create_account_submit_button'));
          expect(createBtn, findsOneWidget);
          final rect = tester.getRect(createBtn);
          expect(
            rect.bottom,
            lessThanOrEqualTo(700.0),
            reason: 'Create Account button bottom (${rect.bottom}) dropped below 700px!',
          );
          expect(rect.height, greaterThanOrEqualTo(56.0));
        },
      );

      testWidgets(
        'Phone 390x844 Flag=${flagOn ? "ON" : "OFF"}: SBA 2nd in reading order, '
        'Sign In tab visible above 844px, Sign In button within ceiling',
        (tester) async {
          if (flagOn) {
            SbaVetCertConfig.instance.resetForTest(
              nowUtc: DateTime.utc(2026, 12, 10, 12),
              isWebOverride: true,
            );
          } else {
            SbaVetCertConfig.instance.setStateForTest(
              SbaVetCertState.off,
              isWebOverride: true,
            );
          }

          tester.view.physicalSize = const Size(390, 844);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          await tester.pumpWidget(_wrapApp(const LoginScreen(initialTab: 0)));
          await tester.pumpAndSettle();

          final signInBtn = find.byKey(const Key('login_sign_in_submit_button'));
          final btnRect = tester.getRect(signInBtn);
          final tabTop = tester.getTopLeft(find.byType(TabBar)).dy;

          expect(btnRect.height, greaterThanOrEqualTo(56.0));
          expect(tabTop, lessThan(844.0), reason: 'Sign In tab must be visible above 844px on 390x844');

          if (flagOn) {
            // SBA block stays strictly ABOVE the auth form (2nd in reading order — NO Option C)
            final trustBottom = tester.getBottomLeft(find.byKey(const Key('sba_vetcert_trust_block'))).dy;
            expect(trustBottom, lessThan(tabTop));
            // Explicit plan commitment: within one short scroll at most (<= 100px scroll -> bottom <= 944px)
            expect(
              btnRect.bottom,
              lessThanOrEqualTo(944.0),
              reason: '390x844 Flag ON Sign In button bottom (${btnRect.bottom}) exceeded 944px cap!',
            );
          } else {
            // S3-A check: compact W1 box present, Sign In sits fully above 844px AND no lower than pre-build 58b75e86 (<= 640px)
            expect(find.byKey(const Key('sba_vetcert_flag_off_w1_box')), findsOneWidget);
            expect(
              btnRect.bottom,
              lessThanOrEqualTo(640.0),
              reason: '390x844 Flag OFF Sign In button bottom (${btnRect.bottom}) exceeded 640px cap!',
            );
          }
        },
      );
    }

    testWidgets('200% text scale (TextScaler.linear(2.0)): zero RenderFlex overflow on all 5 viewports', (tester) async {
      SbaVetCertConfig.instance.resetForTest(
        nowUtc: DateTime.utc(2026, 12, 10, 12),
        isWebOverride: true,
      );
      for (final size in [...desktopCases, const Size(390, 844)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        await tester.pumpWidget(
          MediaQuery(
            data: MediaQueryData(size: size, textScaler: const TextScaler.linear(2.0)),
            child: _wrapApp(const LoginScreen(initialTab: 0)),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'Overflow/exception at 200% scale on $size');
      }
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    testWidgets('T-SBA-12: Desktop Sign In Y shifts 0.0px when Remote Config flips ON -> OFF', (tester) async {
      SbaVetCertConfig.instance.resetForTest(
        nowUtc: DateTime.utc(2026, 12, 10, 12),
        isWebOverride: true,
      );
      tester.view.physicalSize = const Size(1024, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(_wrapApp(const LoginScreen(initialTab: 0)));
      await tester.pumpAndSettle();
      final beforeRect = tester.getRect(find.byKey(const Key('login_sign_in_submit_button')));

      // Simulate late Remote Config kill-switch arrival
      SbaVetCertConfig.instance.setStateForTest(SbaVetCertState.off, isWebOverride: true);
      await tester.pumpAndSettle();
      final afterRect = tester.getRect(find.byKey(const Key('login_sign_in_submit_button')));

      expect((afterRect.top - beforeRect.top).abs(), equals(0.0));
      expect((afterRect.bottom - beforeRect.bottom).abs(), equals(0.0));
    });

    testWidgets('S2 AAA Contrast: Verify and About links use #1D4F91 (8.14:1 on white)', (tester) async {
      SbaVetCertConfig.instance.resetForTest(
        nowUtc: DateTime.utc(2026, 12, 10, 12),
        isWebOverride: true,
      );
      await tester.pumpWidget(
        _wrapApp(Scaffold(body: SbaVetCertTrustBlock(onAboutTap: () {}))),
      );
      await tester.pumpAndSettle();
      final verifyText = tester.widget<Text>(find.text("Verify on SBA's website (new tab)"));
      final aboutText = tester.widget<Text>(find.text('About'));
      expect(verifyText.style?.color, equals(const Color(0xFF1D4F91)));
      expect(aboutText.style?.color, equals(const Color(0xFF1D4F91)));
    });
  });
}
