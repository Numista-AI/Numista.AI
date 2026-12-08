import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('T-SBA-07 Static HTML Fail-Closed Gate & Web Firebase Parity', () {
    test('index.html, terms.html, privacy.html contain zero static SBA content and load gate JS', () {
      for (final path in ['web/index.html', 'web/terms.html', 'web/privacy.html']) {
        final src = File(path).readAsStringSync();
        final low = src.toLowerCase();
        expect(src, contains('/js/sba_vetcert_gate.js'), reason: '$path must load sba_vetcert_gate.js');
        expect(low, isNot(contains('/sba-icons/')));
        expect(low, isNot(contains('sba-certified')));
        expect(low, isNot(contains('veteran-owned')));
        expect(low, isNot(contains('service-disabled')));
        expect(low, isNot(contains('sgroup, llc')));
        expect(low, isNot(contains('search for sgroup llc')));
        expect(low, isNot(contains('veterans.certify.sba.gov')));
      }
      expect(File('web/terms.html').readAsStringSync(), contains('id="sba-vetcert-footer-slot" hidden'));
      expect(File('web/privacy.html').readAsStringSync(), contains('id="sba-vetcert-footer-slot" hidden'));
    });

    test('sba_vetcert_gate.js uses exact web firebaseConfig from firebase_options.dart', () {
      final options = File('lib/firebase_options.dart').readAsStringSync();
      final webApiKey = RegExp(
        r"static const FirebaseOptions web = FirebaseOptions\([^)]*?apiKey: '([^']+)'",
        dotAll: true,
      ).firstMatch(options)!.group(1)!;
      final webAppId = RegExp(
        r"static const FirebaseOptions web = FirebaseOptions\([^)]*?appId: '([^']+)'",
        dotAll: true,
      ).firstMatch(options)!.group(1)!;

      final gateJs = File('web/js/sba_vetcert_gate.js').readAsStringSync();
      expect(gateJs, contains(webApiKey));
      expect(gateJs, contains(webAppId));
      expect(gateJs, isNot(contains('AIzaSyDSM3pQl0oWdZgOw2vXCvhyRH899l-ZvcM')));
      expect(gateJs, isNot(contains('innerHTML')));
    });
  });
}
