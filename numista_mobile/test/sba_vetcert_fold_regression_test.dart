// T-SBA-13: Above-the-Fold, Button Height, Font Size, Reading Order & 200% Zoom Guard
// T-SBA-12: Zero Layout Shift on Desktop Flag Flip & Steady-State RC Refresh

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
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
            // ignore: avoid_print
            print(
              'MEASURE_LOGIN_${size.width.toInt()}x${size.height.toInt()}_FLAG_${flagOn ? "ON" : "OFF"}: '
              'signin=${rect.top.toStringAsFixed(1)}-${rect.bottom.toStringAsFixed(1)} '
              'google=${googleRect.top.toStringAsFixed(1)}-${googleRect.bottom.toStringAsFixed(1)} '
              'demo=${demoRect.top.toStringAsFixed(1)}-${demoRect.bottom.toStringAsFixed(1)}',
            );
            expect(googleRect.height, greaterThanOrEqualTo(48.0));
            expect(demoRect.height, greaterThanOrEqualTo(48.0));
            expect((googleRect.top - demoRect.top).abs(), lessThan(1.0));
            expect(googleRect.right, lessThanOrEqualTo(demoRect.left));
            expect(googleRect.bottom, lessThanOrEqualTo(size.height));
            expect(demoRect.bottom, lessThanOrEqualTo(size.height));
            if (size.width <= 1280) {
              expect(googleRect.bottom, lessThanOrEqualTo(700.0));
              expect(demoRect.bottom, lessThanOrEqualTo(700.0));
            }
          },
        );
      }

      for (final size in desktopCases) {
        testWidgets(
          'Desktop ${size.width.toInt()}x${size.height.toInt()} Create Account (root /) Flag=${flagOn ? "ON" : "OFF"}: '
          'Create My Account and Vault, Continue with Google, AND Explore Demo Vault all <= 700px & <= ${size.height.toInt()}px',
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

            // Default LoginScreen() simulates root `/` (initialTab = 1)
            await tester.pumpWidget(_wrapApp(const LoginScreen()));
            await tester.pumpAndSettle();

            final createBtn = find.byKey(const Key('login_create_account_submit_button'));
            expect(createBtn, findsOneWidget, reason: 'Root / must default to Create Account tab');
            final rect = tester.getRect(createBtn);
            final googleRect = tester.getRect(find.widgetWithText(OutlinedButton, 'Continue with Google'));
            final demoRect = tester.getRect(find.widgetWithText(OutlinedButton, 'Explore Demo Vault'));

            // ignore: avoid_print
            print(
              'MEASURE_ROOT_${size.width.toInt()}x${size.height.toInt()}_FLAG_${flagOn ? "ON" : "OFF"}: '
              'create=${rect.top.toStringAsFixed(1)}-${rect.bottom.toStringAsFixed(1)} '
              'google=${googleRect.top.toStringAsFixed(1)}-${googleRect.bottom.toStringAsFixed(1)} '
              'demo=${demoRect.top.toStringAsFixed(1)}-${demoRect.bottom.toStringAsFixed(1)}',
            );

            expect(rect.height, greaterThanOrEqualTo(56.0));
            expect(googleRect.height, greaterThanOrEqualTo(48.0));
            expect(demoRect.height, greaterThanOrEqualTo(48.0));
            // Side-by-side check on >= 1024px
            expect((googleRect.top - demoRect.top).abs(), lessThan(1.0));
            expect(googleRect.right, lessThanOrEqualTo(demoRect.left));

            // CoS Option 2 requirement: all 3 buttons sit 100% above y=700 at 1024x700 and 1280x720 (and <= viewport height on all desktop sizes)
            expect(rect.bottom, lessThanOrEqualTo(size.height));
            expect(googleRect.bottom, lessThanOrEqualTo(size.height));
            expect(demoRect.bottom, lessThanOrEqualTo(size.height));
            if (size.width <= 1280) {
              expect(rect.bottom, lessThanOrEqualTo(700.0));
              expect(googleRect.bottom, lessThanOrEqualTo(700.0));
              expect(demoRect.bottom, lessThanOrEqualTo(700.0));
            }
          },
        );
      }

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
      for (final tab in [0, 1]) {
        for (final size in [...desktopCases, const Size(390, 844)]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          await tester.pumpWidget(
            MediaQuery(
              data: MediaQueryData(size: size, textScaler: const TextScaler.linear(2.0)),
              child: _wrapApp(LoginScreen(initialTab: tab)),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'Overflow/exception at 200% scale on $size tab=$tab');
        }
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

    testWidgets(
      'v1.3 Labels Guard: Continue with Google and Explore Demo Vault labels never truncate/clip at 390, 1024, 1280, 1366, 1440',
      (tester) async {
        SbaVetCertConfig.instance.resetForTest(
          nowUtc: DateTime.utc(2026, 12, 10, 12),
          isWebOverride: true,
        );

        const viewports = <Size>[
          Size(390, 844),
          Size(1024, 700),
          Size(1280, 720),
          Size(1366, 768),
          Size(1440, 800),
        ];

        for (final tab in [1, 0]) {
          for (final size in viewports) {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1.0;

            await tester.pumpWidget(_wrapApp(LoginScreen(initialTab: tab)));
            await tester.pumpAndSettle();

            final googleBtnFinder = find.widgetWithText(OutlinedButton, 'Continue with Google');
            final demoBtnFinder = find.widgetWithText(OutlinedButton, 'Explore Demo Vault');
            expect(googleBtnFinder, findsOneWidget);
            expect(demoBtnFinder, findsOneWidget);

            final googleRect = tester.getRect(googleBtnFinder);
            final demoRect = tester.getRect(demoBtnFinder);
            expect(googleRect.height, greaterThanOrEqualTo(48.0));
            expect(demoRect.height, greaterThanOrEqualTo(48.0));

            if (size.width == 390) {
              expect(
                demoRect.top,
                greaterThanOrEqualTo(googleRect.bottom),
                reason: '390px must stack secondary buttons on tab=$tab',
              );
            } else {
              expect((googleRect.top - demoRect.top).abs(), lessThan(1.0));
              expect(googleRect.right, lessThanOrEqualTo(demoRect.left));
              if (size.width <= 1280) {
                expect(googleRect.bottom, lessThanOrEqualTo(700.0));
                expect(demoRect.bottom, lessThanOrEqualTo(700.0));
              }
            }

            for (final entry in [
              ('Continue with Google', googleBtnFinder, googleRect),
              ('Explore Demo Vault', demoBtnFinder, demoRect),
            ]) {
              final label = entry.$1;
              final btnFinder = entry.$2;
              final btnRect = entry.$3;
              final textFinder = find.descendant(of: btnFinder, matching: find.text(label));
              expect(textFinder, findsOneWidget);
              final textRender = tester.renderObject<RenderParagraph>(textFinder);
              final style = textRender.text.style!;
              expect(style.fontSize, greaterThanOrEqualTo(18.0));
              expect(
                textRender.didExceedMaxLines,
                isFalse,
                reason: '"$label" exceeded maxLines at $size tab=$tab',
              );

              final painter = TextPainter(
                text: TextSpan(
                  text: label,
                  style: style.copyWith(fontFamily: 'Roboto'),
                ),
                textDirection: TextDirection.ltr,
                maxLines: 1,
                textScaler: textRender.textScaler,
              )..layout();

              final textRect = tester.getRect(textFinder);
              // ignore: avoid_print
              print(
                'LABEL_${tab == 1 ? "ROOT" : "LOGIN"}_${size.width.toInt()}x${size.height.toInt()}_'
                '${label.split(" ").last}: font=${style.fontFamily} size=${style.fontSize} '
                'btnW=${btnRect.width.toStringAsFixed(1)} '
                'renderW=${textRender.size.width.toStringAsFixed(1)} neededW=${painter.width.toStringAsFixed(1)} '
                'exceeded=${textRender.didExceedMaxLines}',
              );
              expect(
                textRender.size.width,
                greaterThanOrEqualTo(painter.width - 0.5),
                reason: '"$label" clipped horizontally (${textRender.size.width} < ${painter.width}) at $size tab=$tab',
              );
              expect(textRect.left, greaterThanOrEqualTo(btnRect.left - 0.5));
              expect(textRect.right, lessThanOrEqualTo(btnRect.right + 0.5));
            }
          }
        }
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      },
    );
  });
}
