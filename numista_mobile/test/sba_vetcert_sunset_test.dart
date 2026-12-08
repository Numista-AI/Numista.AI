import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/config/sba_vetcert_config.dart';
import 'package:numista_ai/config/sba_vetcert_copy.dart';
import 'package:numista_ai/widgets/sba_vetcert_widgets.dart';

void main() {
  group('T-SBA-03 Sunset & Lapse Parity with Flag OFF', () {
    tearDown(() => SbaVetCertConfig.instance.resetForTest());

    testWidgets('sunset - 1s active; at sunset and +1s identical to Flag OFF', (tester) async {
      final before = SbaVetCertConfig.evaluateFromDefaults(
        nowUtc: DateTime.utc(2029, 12, 5, 23, 59, 58),
        isWebOverride: true,
      );
      expect(before.isActive, isTrue);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  SbaVetCertTrustBlock(onAboutTap: () {}, stateOverride: before, isWebOverride: true),
                  NumistaPublicFooter(stateOverride: before, isWebOverride: true),
                  SbaVetCertAboutSection(stateOverride: before, isWebOverride: true),
                ],
              ),
            ),
          ),
        ),
      );
      expect(find.byKey(const Key('sba_vetcert_trust_block')), findsOneWidget);
      expect(find.byKey(const Key('sba_vetcert_footer_block')), findsOneWidget);
      expect(find.byKey(const Key('sba_vetcert_about_section')), findsOneWidget);

      for (final ts in [
        DateTime.utc(2029, 12, 5, 23, 59, 59),
        DateTime.utc(2029, 12, 6, 0, 0, 0),
      ]) {
        final expiredState = SbaVetCertConfig.evaluateFromDefaults(
          nowUtc: ts,
          isWebOverride: true,
        );
        expect(expiredState.isActive, isFalse);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  children: [
                    SbaVetCertTrustBlock(onAboutTap: () {}, stateOverride: expiredState, isWebOverride: true),
                    NumistaPublicFooter(stateOverride: expiredState, isWebOverride: true),
                    SbaVetCertAboutSection(stateOverride: expiredState, isWebOverride: true),
                  ],
                ),
              ),
            ),
          ),
        );
        expect(find.byKey(const Key('sba_vetcert_trust_block')), findsNothing);
        expect(find.byKey(const Key('sba_vetcert_footer_block')), findsNothing);
        expect(find.byKey(const Key('sba_vetcert_about_section')), findsNothing);
        expect(find.textContaining('SBA-certified'), findsNothing);
        expect(find.textContaining(SbaVetCertCopy.w1), findsOneWidget);
      }
    });
  });
}
