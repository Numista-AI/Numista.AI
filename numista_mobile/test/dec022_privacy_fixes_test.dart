import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/services/photo_sharing_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('DEC-022 v1.1 Privacy & Security Fixes', () {
    test('Item 1: PhotoSharingService.isOptedIn defaults to false (OFF by default)', () async {
      SharedPreferences.setMockInitialValues({});
      expect(await PhotoSharingService.isOptedIn(), isFalse);
      expect(await PhotoSharingService.shouldShowConsent(), isTrue);

      SharedPreferences.setMockInitialValues({
        'photo_sharing_consent_shown': true,
        'photo_sharing_opted_in': true,
      });
      expect(await PhotoSharingService.isOptedIn(), isTrue);
      expect(await PhotoSharingService.shouldShowConsent(), isFalse);
    });

    test('Item 4: login_screen and auth_service never fall back to email prefix for displayName', () {
      final loginSrc = File('lib/screens/login_screen.dart').readAsStringSync();
      expect(loginSrc.contains("name.isEmpty ? 'Collector' : name"), isTrue);
      expect(loginSrc.contains("name.isEmpty ? email.split('@').first"), isFalse);

      final authSrc = File('lib/services/auth_service.dart').readAsStringSync();
      expect(authSrc.contains(": 'Collector';"), isTrue);
      expect(authSrc.contains("userEmail.split('@').first"), isFalse);

      final wishlistSrc = File('lib/screens/wishlist_screen.dart').readAsStringSync();
      expect(wishlistSrc.contains(": 'Numista Collector';"), isTrue);
      expect(wishlistSrc.contains("userEmail.split('@').first"), isFalse);
      expect(wishlistSrc.contains(".where('owner_uid', isEqualTo: ownerUid)"), isTrue);
      expect(wishlistSrc.contains("where('owner_email'"), isFalse);
    });

    test('Item 2: PublicWishlistViewScreen uses pseudonymous token customId without owner_email', () {
      final publicWlSrc = File('lib/screens/public_wishlist_view_screen.dart').readAsStringSync();
      expect(publicWlSrc.contains("owner_email"), isFalse);
      expect(publicWlSrc.contains("wl_\${widget.token}"), isTrue);
    });

    test('Item 3: AttorneyPortalScreen fetches via /api/v1/estate/attorney-report token API', () {
      final attorneySrc = File('lib/screens/attorney_portal_screen.dart').readAsStringSync();
      expect(attorneySrc.contains("/api/v1/estate/attorney-report/"), isTrue);
      expect(attorneySrc.contains("collection('estate_reports')"), isFalse);
    });
  });
}
