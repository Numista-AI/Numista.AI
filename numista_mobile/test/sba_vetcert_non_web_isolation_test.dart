import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/config/sba_vetcert_config.dart';
import 'package:numista_ai/config/sba_vetcert_copy.dart';
import 'package:numista_ai/screens/login_screen.dart';
import 'package:numista_ai/screens/public_info_screens.dart';

void main() {
  group('T-SBA-05 Non-Web Isolation & Icon SHA-256 Pinning', () {
    tearDown(() => SbaVetCertConfig.instance.resetForTest());

    test('pubspec.yaml has zero SBA icons; web/sba-icons match pinned SHA-256; native trees clean', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec.toLowerCase(), isNot(contains('sba-icons')));
      expect(pubspec.toLowerCase(), isNot(contains('sba_vosb')));
      expect(pubspec.toLowerCase(), isNot(contains('sba_sdvosb')));

      final vosbBytes = File('web/sba-icons/sba_vosb_certified.png').readAsBytesSync();
      final sdvosbBytes = File('web/sba-icons/sba_sdvosb_certified.png').readAsBytesSync();
      expect(sha256.convert(vosbBytes).toString(), equals(SbaVetCertCopy.vosbSha256));
      expect(sha256.convert(sdvosbBytes).toString(), equals(SbaVetCertCopy.sdvosbSha256));

      final banned = <String>{SbaVetCertCopy.vosbSha256, SbaVetCertCopy.sdvosbSha256};
      for (final dirPath in ['assets', 'android', 'ios', 'windows', 'web/icons']) {
        final dir = Directory(dirPath);
        if (!dir.existsSync()) continue;
        for (final entity in dir.listSync(recursive: true)) {
          if (entity is! File) continue;
          final lower = entity.path.toLowerCase();
          expect(lower.contains('sba_') || lower.contains('vetcert') || lower.contains('vosb'), isFalse,
              reason: 'Unexpected SBA file outside web/sba-icons: ${entity.path}');
          final digest = sha256.convert(entity.readAsBytesSync()).toString();
          expect(banned.contains(digest), isFalse,
              reason: 'Pinned SBA icon bytes leaked into ${entity.path}');
        }
      }

      final indexHtml = File('web/index.html').readAsStringSync();
      expect(indexHtml, isNot(contains('/sba-icons/')));
    });

    testWidgets('non-web surface (isWebOverride: false) renders ZERO SBA icons even when flag ON', (tester) async {
      SbaVetCertConfig.instance.resetForTest(
        nowUtc: DateTime.utc(2026, 12, 8, 12),
        isWebOverride: false,
      );

      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(const MaterialApp(home: LoginScreen()));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sba_vetcert_trust_block')), findsNothing);
      expect(find.byKey(const Key('sba_vetcert_footer_block')), findsNothing);
      expect(find.textContaining('SBA-certified'), findsNothing);

      await tester.pumpWidget(
        const MaterialApp(home: PublicInfoShell(targetRoute: '/about', isSignedInOverride: false)),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sba_vetcert_about_section')), findsNothing);
      expect(find.textContaining('SBA-certified'), findsNothing);
    });
  });
}
