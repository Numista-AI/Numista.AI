import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/config/sba_vetcert_copy.dart';

void main() {
  group('T-SBA-09 Exact W1-W11 Wording & Do-Not-Say Guards', () {
    test('W1-W11 verbatim strings and SGROUP LLC vs SGroup LLC rules', () {
      expect(SbaVetCertCopy.w1, equals('Built by a U.S. Army veteran with 26+ years of active duty.'));
      expect(SbaVetCertCopy.w2Vo, equals('SGroup LLC, the company behind Numista.Ai, is an SBA-certified Veteran-Owned Small Business.'));
      expect(SbaVetCertCopy.w3Label, equals("Verify on SBA's website (new tab)"));
      expect(SbaVetCertCopy.w3DirectUrl, equals('https://search.certifications.sba.gov/profile/XTPVBN1JKY68/283S7'));
      expect(SbaVetCertCopy.w4, equals('SGroup LLC is certified by the SBA as both a Service-Disabled Veteran-Owned Small Business and a Veteran-Owned Small Business.'));
      expect(SbaVetCertCopy.w5, equals('This certification is for our company, SGroup LLC. It is not an endorsement of Numista.Ai by the SBA or the U.S. government.'));
      expect(SbaVetCertCopy.w6SdvosbAlt, equals('U.S. Small Business Administration icon: Service-Disabled Veteran-Owned Certified'));
      expect(SbaVetCertCopy.w7VosbAlt, equals('U.S. Small Business Administration icon: Veteran-Owned Certified'));
      expect(SbaVetCertCopy.w9ListedName, equals('SGROUP LLC'));
      expect(SbaVetCertCopy.w11AboutHeading, equals('Who runs Numista.Ai'));

      final shippedCopy = [
        SbaVetCertCopy.w1,
        SbaVetCertCopy.w2Vo,
        SbaVetCertCopy.w3Label,
        SbaVetCertCopy.w3DirectUrl,
        SbaVetCertCopy.w4,
        SbaVetCertCopy.w5,
        SbaVetCertCopy.w6SdvosbAlt,
        SbaVetCertCopy.w7VosbAlt,
        SbaVetCertCopy.w8,
        SbaVetCertCopy.w10SchemaOrg,
        SbaVetCertCopy.w11AboutHeading,
      ].join('\n').toLowerCase();

      for (final banned in SbaVetCertCopy.doNotSayTerms) {
        expect(shippedCopy, isNot(contains(banned)), reason: 'Found banned phrase: $banned');
      }
    });

    test('Morgan greetings and About copy contain zero banned legacy strings', () {
      final greeter = File('lib/widgets/morgan_greeter.dart').readAsStringSync().toLowerCase();
      final chatCtx = File('lib/services/morgan_chat_context.dart').readAsStringSync().toLowerCase();
      expect(greeter, isNot(contains('sba-certified')));
      expect(greeter, isNot(contains('sgroup')));
      expect(chatCtx, isNot(contains('sba-certified')));
      expect(chatCtx, isNot(contains('sgroup')));

      final pubScreens = File('lib/screens/public_info_screens.dart').readAsStringSync().toLowerCase();
      expect(pubScreens, isNot(contains('over 20 years')));
      expect(pubScreens, isNot(contains('in uniform')));
    });
  });
}
