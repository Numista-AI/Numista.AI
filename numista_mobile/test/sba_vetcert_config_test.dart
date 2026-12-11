import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/config/sba_vetcert_config.dart';
import 'package:numista_ai/config/sba_vetcert_copy.dart';

void main() {
  group('T-SBA-01 SbaVetCertConfig Fail-Closed & Flag-ON Defaults', () {
    test('build defaults match Flag-ON AUTH (t4138u) and valid listing URL', () {
      final state = SbaVetCertConfig.evaluateFromDefaults(
        nowUtc: DateTime.utc(2026, 12, 8, 12),
        isWebOverride: true,
      );
      expect(state.isActive, isTrue);
      expect(state.showVerifyLink, isTrue);
      expect(state.listingUrl, equals(SbaVetCertCopy.w3DirectUrl));
      expect(state.listedName, equals('SGROUP LLC'));
      expect(state.showPhase2JsonLd, isFalse);
    });

    test('failClosedOffValues evaluates to OFF', () {
      final state = SbaVetCertConfig.evaluate(
        displayEnabled:
            SbaVetCertConfig.failClosedOffValues[SbaVetCertKeys.displayEnabled]
                as bool,
        lapsed:
            SbaVetCertConfig.failClosedOffValues[SbaVetCertKeys.lapsed] as bool,
        sunsetUtcRaw:
            SbaVetCertConfig.failClosedOffValues[SbaVetCertKeys.sunsetUtc]
                as String,
        listingUrlRaw:
            SbaVetCertConfig.failClosedOffValues[SbaVetCertKeys.listingUrl]
                as String,
        listedNameRaw:
            SbaVetCertConfig.failClosedOffValues[SbaVetCertKeys.listedName]
                as String,
        schemaEnabled:
            SbaVetCertConfig.failClosedOffValues[SbaVetCertKeys.schemaEnabled]
                as bool,
        nowUtc: DateTime.utc(2026, 12, 8, 12),
        isWebSurface: true,
      );
      expect(state.isActive, isFalse);
      expect(state.showVerifyLink, isFalse);
    });

    test('non-web surface ALWAYS evaluates OFF even if flag ON', () {
      final state = SbaVetCertConfig.evaluateFromDefaults(
        nowUtc: DateTime.utc(2026, 12, 8, 12),
        isWebOverride: false,
      );
      expect(state.isActive, isFalse);
      expect(state.showVerifyLink, isFalse);
      expect(state.showPhase2JsonLd, isFalse);
    });

    test('sba_vetcert_lapsed=true forces OFF even if display_enabled=true', () {
      final state = SbaVetCertConfig.evaluate(
        displayEnabled: true,
        lapsed: true,
        sunsetUtcRaw: SbaVetCertCopy.defaultSunsetUtc,
        listingUrlRaw: SbaVetCertCopy.w3DirectUrl,
        listedNameRaw: SbaVetCertCopy.w9ListedName,
        schemaEnabled: false,
        nowUtc: DateTime.utc(2026, 12, 8, 12),
        isWebSurface: true,
      );
      expect(state.isActive, isFalse);
    });

    test('missing/malformed sunset fails closed OFF', () {
      for (final bad in ['', 'invalid', '2029-12-05T23:59:59']) {
        final state = SbaVetCertConfig.evaluate(
          displayEnabled: true,
          lapsed: false,
          sunsetUtcRaw: bad,
          listingUrlRaw: SbaVetCertCopy.w3DirectUrl,
          listedNameRaw: SbaVetCertCopy.w9ListedName,
          schemaEnabled: false,
          nowUtc: DateTime.utc(2026, 12, 8, 12),
          isWebSurface: true,
        );
        expect(state.isActive, isFalse, reason: 'Bad sunset "$bad" must fail closed');
      }
    });

    test('rejects veterans.certify.sba.gov and search-results URLs; accepts exact S1 profile URL', () {
      expect(
        SbaVetCertConfig.validateSbaDirectListingUrl('https://veterans.certify.sba.gov/'),
        isNull,
      );
      expect(
        SbaVetCertConfig.validateSbaDirectListingUrl('https://search.certifications.sba.gov/search?q=SGROUP'),
        isNull,
      );
      expect(
        SbaVetCertConfig.validateSbaDirectListingUrl('https://search.certifications.sba.gov/'),
        isNull,
      );
      expect(
        SbaVetCertConfig.validateSbaDirectListingUrl(
          'https://search.certifications.sba.gov/profile/WRONG0000000/99999',
        ),
        isNull,
      );
      expect(
        SbaVetCertConfig.validateSbaDirectListingUrl(
          '${SbaVetCertCopy.w3DirectUrl}#frag',
        ),
        isNull,
      );
      expect(
        SbaVetCertConfig.validateSbaDirectListingUrl(SbaVetCertCopy.w3DirectUrl),
        equals(SbaVetCertCopy.w3DirectUrl),
      );
    });
  });
}
