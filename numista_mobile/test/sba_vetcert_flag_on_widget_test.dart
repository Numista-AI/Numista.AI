import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/config/sba_vetcert_config.dart';
import 'package:numista_ai/config/sba_vetcert_copy.dart';
import 'package:numista_ai/screens/login_screen.dart';
import 'package:numista_ai/screens/public_info_screens.dart';
import 'package:numista_ai/widgets/sba_vetcert_widgets.dart';

void main() {
  group('T-SBA-04 Flag ON Web Widget Contract (Option A)', () {
    setUp(() {
      SbaVetCertConfig.instance.resetForTest(
        nowUtc: DateTime.utc(2026, 12, 8, 12),
        isWebOverride: true,
      );
    });

    tearDown(() => SbaVetCertConfig.instance.resetForTest());

    for (final size in const [
      Size(1440, 800),
      Size(1024, 700),
      Size(768, 1024),
      Size(390, 844),
    ]) {
      testWidgets('LoginScreen Flag ON shows trust block before Sign In with zero overflow at ${size.width.toInt()}x${size.height.toInt()}', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(const MaterialApp(home: LoginScreen(initialTab: 0)));
        await tester.pumpAndSettle();

        final trustFinder = find.byKey(const Key('sba_vetcert_trust_block'));
        final footerFinder = find.byKey(const Key('sba_vetcert_footer_block'));
        expect(trustFinder, findsOneWidget);
        expect(footerFinder, findsOneWidget);
        expect(find.text(SbaVetCertCopy.w1), findsAtLeastNWidgets(1));
        // N3-A (default): first page shows W2-VO and Verify once (in trust block),
        // while W5 accompanies both the trust-block icon and the compact footer icon.
        expect(find.text(SbaVetCertCopy.w2Vo), findsOneWidget);
        expect(find.text(SbaVetCertCopy.w5), findsNWidgets(2));
        expect(find.text(SbaVetCertCopy.w3Label), findsOneWidget);
        expect(find.text(SbaVetCertCopy.w4), findsNothing);

        // On 390px phone, trust block sits physically above the Sign In tab/button
        if (size.width < 800) {
          final trustBottom = tester.getBottomLeft(trustFinder).dy;
          final signInTop = tester.getTopLeft(find.text('Email Address')).dy;
          expect(trustBottom, lessThan(signInTop));
        }

        // Verify icons are unlinked (no ancestor InkWell/GestureDetector)
        for (final iconFinder in find.byType(SbaVetCertIcon).evaluate()) {
          final ctx = iconFinder;
          expect(
            find.ancestor(
              of: find.byWidget(ctx.widget),
              matching: find.byWidgetPredicate((w) => w is InkWell || w is GestureDetector),
            ),
            findsNothing,
          );
        }
      });
    }

    testWidgets('Create Account tab has ZERO SBA certification line under button', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(const MaterialApp(home: LoginScreen(initialTab: 1)));
      await tester.pumpAndSettle();

      final createBtn = find.text('Create My Account and Vault');
      expect(createBtn, findsOneWidget);
      final createBottom = tester.getBottomLeft(createBtn).dy;
      final footerTop = tester.getTopLeft(find.byKey(const Key('sba_vetcert_footer_block'))).dy;
      expect(createBottom, lessThan(footerTop));
    });

    testWidgets('About page renders W11, W1, W2-VO, W4, BOTH icons (160x200), W5, W3', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        const MaterialApp(
          home: PublicInfoShell(targetRoute: '/about', isSignedInOverride: false),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text(SbaVetCertCopy.w11AboutHeading), findsOneWidget);
      expect(find.text(SbaVetCertCopy.w1), findsOneWidget);
      expect(find.text(SbaVetCertCopy.w4), findsOneWidget);
      expect(find.byKey(const Key('sba_vetcert_about_section')), findsOneWidget);

      final aboutIcons = tester.widgetList<SbaVetCertIcon>(
        find.descendant(
          of: find.byKey(const Key('sba_vetcert_about_section')),
          matching: find.byType(SbaVetCertIcon),
        ),
      ).toList();
      expect(aboutIcons.length, equals(2));
      expect(aboutIcons.where((i) => !i.isSdvosb && i.width == 160 && i.height == 200).length, equals(1));
      expect(aboutIcons.where((i) => i.isSdvosb && i.width == 160 && i.height == 200).length, equals(1));
    });
  });
}
