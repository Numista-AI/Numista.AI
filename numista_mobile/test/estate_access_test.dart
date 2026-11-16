import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/screens/estate_planning_screen.dart';

void main() {
  group('Estate access gate (NET-827 C5)', () {
    test('T-ESTATE-1: family_estate tier grants access', () {
      expect(
        hasEstateAccess(subscriptionTier: 'family_estate', isLifetime: false),
        isTrue,
      );
    });

    test('T-ESTATE-2: isLifetime flag grants access', () {
      expect(
        hasEstateAccess(subscriptionTier: 'free', isLifetime: true),
        isTrue,
      );
    });

    test('T-ESTATE-3: estate (Gold) subscription does NOT grant access', () {
      expect(
        hasEstateAccess(subscriptionTier: 'estate', isLifetime: false),
        isFalse,
      );
    });

    test('T-ESTATE-4: pro (Copper) subscription does NOT grant access', () {
      expect(
        hasEstateAccess(subscriptionTier: 'pro', isLifetime: false),
        isFalse,
      );
    });

    test('T-ESTATE-5: numismatist and dealer do NOT grant access', () {
      expect(
        hasEstateAccess(subscriptionTier: 'numismatist', isLifetime: false),
        isFalse,
      );
      expect(
        hasEstateAccess(subscriptionTier: 'dealer', isLifetime: false),
        isFalse,
      );
    });

    test('T-ESTATE-6: free and empty tier do NOT grant access', () {
      expect(
        hasEstateAccess(subscriptionTier: 'free', isLifetime: false),
        isFalse,
      );
      expect(
        hasEstateAccess(subscriptionTier: '', isLifetime: false),
        isFalse,
      );
    });

    test('T-ESTATE-7: non-allowlisted @numista.ai email does NOT grant access', () {
      expect(
        hasEstateAccess(
          subscriptionTier: 'free',
          isLifetime: false,
          email: 'beta@numista.ai',
        ),
        isFalse,
      );
    });

    test('T-ESTATE-8: kEstateStaffUidAllowlist is empty', () {
      expect(kEstateStaffUidAllowlist, isEmpty);
      expect(
        isEstateStaff(uid: 'some-random-uid', email: 'user@example.com'),
        isFalse,
      );
    });

    test('T-ESTATE-9 (Q5): exact staff allowlist match after trim + lowercase', () {
      expect(kEstateStaffAllowlist.length, 2);
      expect(isEstateStaff(email: ' Eric@Numista.AI '), isTrue);
      expect(isEstateStaff(email: 'grokbot@numista.ai'), isTrue);

      for (final bad in [
        'someone@numista.ai',
        'xeric@numista.ai',
        'eric@numista.ai.evil.com',
        'eric@numista.ai x',
        '',
      ]) {
        expect(isEstateStaff(email: bad), isFalse, reason: 'Expected false for "$bad"');
      }
    });

    testWidgets('onError fails closed (renders locked gate, not unlocked)', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              // Simulate the onError state: _subscriptionTier='free', _isLifetime=false
              final allowed = hasEstateAccess(
                subscriptionTier: 'free',
                isLifetime: false,
                email: 'user@example.com',
              );
              return Scaffold(
                body: Text(allowed ? 'UNLOCKED' : 'LOCKED'),
              );
            },
          ),
        ),
      );
      expect(find.text('LOCKED'), findsOneWidget);
      expect(find.text('UNLOCKED'), findsNothing);
      expect(estateListenOnErrorFailsClosed(), isFalse);
    });
  });
}
