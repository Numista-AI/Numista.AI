import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/models/coin_model.dart';
import 'package:numista_ai/screens/coin_detail_screen.dart';
import 'package:numista_ai/services/canonical_mint_asset_service.dart';
import 'package:numista_ai/widgets/signed_storage_image.dart';

void main() {
  group('DEC-015 CanonicalMintAssetService.resolve() SKU coverage', () {
    test('resolves all 10 required SKUs cleanly without cross-SKU errors', () {
      final ea = CanonicalMintAssetService.resolve(sku: '26EA');
      expect(ea, isNotNull);
      expect(ea!.obverseUrl, endsWith('/2026_products/26ea_a.webp'));
      expect(ea.reverseUrl, endsWith('/2026_products/26ea_b.webp'));
      expect(ea.detailImageUrl, endsWith('/2026_products/26EA_image_2.jpg'));
      expect(ea.detailImageLabel, equals('OGP'));
      expect(ea.isSet, isFalse);

      final xe = CanonicalMintAssetService.resolve(sku: '26XE');
      expect(xe, isNotNull);
      expect(xe!.obverseUrl, endsWith('/2026_products/26xe_a.webp'));
      expect(xe.reverseUrl, endsWith('/2026_products/26xe_b.webp'));
      expect(xe.detailImageUrl, endsWith('/2026_products/26XE_image_3.jpg'));
      expect(xe.detailImageLabel, equals('PRIVY'));

      final xl = CanonicalMintAssetService.resolve(sku: '26XL');
      expect(xl, isNotNull);
      expect(xl!.obverseUrl, endsWith('/2026_products/26xl___a.webp'));
      expect(xl.reverseUrl, endsWith('/2026_products/26XL_image_3.jpg'));
      expect(xl.detailImageUrl, endsWith('/2026_products/26XL_image_2.jpg'));
      expect(xl.detailImageLabel, equals('PRIVY'));

      final xh = CanonicalMintAssetService.resolve(sku: '26XH');
      expect(xh, isNotNull);
      expect(xh!.obverseUrl, endsWith('/2026_products/26XH_image_3.jpg'));
      // DEC-015 Amend-1 §2B hard requirement: MUST fail if reverseUrl points at any 26XL asset.
      expect(xh.reverseUrl.toUpperCase().contains('26XL'), isFalse,
          reason: '26XH must NEVER use a 26XL asset as its reverseUrl');
      expect(xh.fallbackReverseUrl?.toUpperCase().contains('26XL') ?? false, isFalse,
          reason: '26XH fallbackReverseUrl must NEVER reference 26XL');
      // SAG 98/100 PASS (15a6261b) + CoS GO under DEC-015 Amend-1 §2B: wired to owned-GCS 26xh_b.webp.
      expect(xh.reverseUrl, endsWith('/2026_products/26xh_b.webp'));
      expect(xh.detailImageUrl, endsWith('/2026_products/26XH_image_2.jpg'));
      expect(xh.detailImageLabel, equals('OGP'));

      final rj = CanonicalMintAssetService.resolve(sku: '26RJ');
      expect(rj, isNotNull);
      expect(rj!.obverseUrl, endsWith('/uncirculated-coin-set-2026/26rj_a.jpg'));
      expect(rj.reverseUrl, endsWith('/uncirculated-coin-set-2026/26rj_b.jpg'));
      expect(rj.isSet, isTrue);

      final gc = CanonicalMintAssetService.resolve(sku: '26GC');
      expect(gc, isNotNull);
      expect(gc!.obverseUrl, endsWith('/2026_products/26gc_b.webp'));
      expect(gc.reverseUrl, endsWith('/2026_products/26GC_image_2.jpg'));
      expect(gc.detailImageUrl, isNull); // Gemini -1 cosmetic: no duplicate detailImageUrl
      expect(gc.isSet, isTrue);

      final rg = CanonicalMintAssetService.resolve(sku: '26RG');
      expect(rg, isNotNull);
      expect(rg!.obverseUrl, endsWith('/2026_products/26rg_b.webp'));
      expect(rg.reverseUrl, endsWith('/2026_products/26RG_image_3.jpg'));
      expect(rg.detailImageUrl, endsWith('/2026_products/26RG_image_2.jpg'));
      expect(rg.isSet, isTrue);

      final rh26 = CanonicalMintAssetService.resolve(sku: '26RH');
      expect(rh26, isNotNull);
      expect(rh26!.obverseUrl, endsWith('/2026_products/26RH_image_2.jpg'));
      expect(rh26.reverseUrl, endsWith('/2026_products/26RH_image_3.jpg'));
      expect(rh26.detailImageUrl, isNull); // Gemini -1 cosmetic: no duplicate detailImageUrl
      expect(rh26.isSet, isTrue);

      final rh23 = CanonicalMintAssetService.resolve(sku: '23RH');
      expect(rh23, isNotNull);
      expect(rh23!.obverseUrl, endsWith('/2023_products/23rh_b.webp'));
      expect(rh23.reverseUrl, endsWith('/2023_products/23rh_c.webp'));
      expect(rh23.detailImageUrl, isNull);
      expect(rh23.isSet, isTrue);

      final sqrp = CanonicalMintAssetService.resolve(sku: '26SQRP');
      expect(sqrp, isNotNull);
      expect(sqrp!.obverseUrl, endsWith('/2026_products/26sqrp_b.webp'));
      expect(sqrp.reverseUrl, endsWith('/2026_products/MASTER_SEMIQDJT_image_2.jpg'));
      expect(sqrp.isSet, isFalse);
    });
  });

  group('DEC-015 MF-B hasUserUploadedPhotos() guard', () {
    test('returns true for microscope and Firebase Storage user uploads', () {
      expect(
        CanonicalMintAssetService.hasUserUploadedPhotos({
          'image_url_obverse':
              'https://storage.googleapis.com/studio-9101802118-8c9a8-uploads/microscope/eric@numista.ai/coin_obv.jpg',
        }),
        isTrue,
      );
      expect(
        CanonicalMintAssetService.hasUserUploadedPhotos({
          'image_url_obverse':
              'https://firebasestorage.googleapis.com/v0/b/numista/o/manual_scan.jpg?alt=media',
        }),
        isTrue,
      );
    });

    test('returns false for gcs_reference copies and ai_generated blobs', () {
      expect(
        CanonicalMintAssetService.hasUserUploadedPhotos({
          'image_source_obverse': 'gcs_reference',
          'image_url_obverse':
              'https://storage.googleapis.com/numista-uploads-studio-9101802118-8c9a8/users/test/coins/copied_ref.jpg',
        }),
        isFalse,
      );
      expect(
        CanonicalMintAssetService.hasUserUploadedPhotos({
          'image_url_obverse':
              'https://storage.googleapis.com/numista-uploads-studio-9101802118-8c9a8/users/test/ai_generated/fake_barber.png',
        }),
        isFalse,
      );
    });
  });

  group('DEC-015 Widget Tests: _OwnerPhotoHero & _CoinImagePair', () {
    testWidgets('_OwnerPhotoHero renders canonical/stored hero when ownerPhotos is empty',
        (tester) async {
      final setCoin = CoinModel(
        id: 'test-26rj-set',
        year: '2026',
        programSeries: 'Uncirculated Coin Set',
        retailerItemNo: '26RJ',
        isSet: true,
        setId: 'uncirculated-coin-set-2026',
        ownerPhotos: const [],
        imageUrlObverse:
            'https://storage.googleapis.com/numista-reference-library/reference_library/user_contributed/coin_sets/uncirculated-coin-set-2026/26rj_a.jpg',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: buildOwnerPhotoHeroForTest(coin: setCoin),
          ),
        ),
      );

      // Should render SignedStorageImage with the official set hero (NOT empty folder icon)
      final imgFinder = find.byType(SignedStorageImage);
      expect(imgFinder, findsOneWidget);
      final img = tester.widget<SignedStorageImage>(imgFinder);
      expect(img.url, endsWith('/uncirculated-coin-set-2026/26rj_a.jpg'));
      expect(find.byIcon(Icons.add_a_photo), findsOneWidget);
      expect(find.byIcon(Icons.folder_open), findsNothing);
    });

    testWidgets('_OwnerPhotoHero falls back to folder icon when both ownerPhotos and URLs are empty',
        (tester) async {
      final emptySet = CoinModel(
        id: 'test-empty-set',
        year: '1990',
        programSeries: 'Custom Box',
        isSet: true,
        ownerPhotos: const [],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: buildOwnerPhotoHeroForTest(coin: emptySet),
          ),
        ),
      );

      expect(find.byType(SignedStorageImage), findsNothing);
      expect(find.byIcon(Icons.folder_open), findsOneWidget);
    });

    testWidgets('_CoinImagePair renders 3rd PRIVY/OGP tile when distinct from obv & rev',
        (tester) async {
      final peace26xl = CoinModel(
        id: 'test-26xl',
        year: '2026',
        mintMark: 'P',
        denomination: 'Dollar',
        programSeries: 'Peace Dollar',
        strikeType: 'Reverse Proof',
        retailerItemNo: '26XL',
        imageUrlObverse:
            'https://storage.googleapis.com/numista-reference-library/reference_library/us_mint_official/2026_products/26xl___a.webp',
        imageUrlReverse:
            'https://storage.googleapis.com/numista-reference-library/reference_library/us_mint_official/2026_products/26XL_image_3.jpg',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: buildCoinImagePairForTest(coin: peace26xl),
            ),
          ),
        ),
      );

      final imgs = tester.widgetList<SignedStorageImage>(find.byType(SignedStorageImage)).toList();
      expect(imgs.length, equals(3));
      expect(imgs[0].url, endsWith('/2026_products/26xl___a.webp'));
      expect(imgs[1].url, endsWith('/2026_products/26XL_image_3.jpg'));
      expect(imgs[2].url, endsWith('/2026_products/26XL_image_2.jpg'));
      expect(
        find.byWidgetPredicate((w) => w is Hero && w.tag == 'coin_detail_test-26xl'),
        findsOneWidget,
      );
    });

    testWidgets('_CoinImagePair omits 3rd tile when no distinct detail URL exists',
        (tester) async {
      final sqrp = CoinModel(
        id: 'test-26sqrp',
        year: '2026',
        denomination: 'Dollar',
        programSeries: 'Semiquincentennial President',
        retailerItemNo: '26SQRP',
        imageUrlObverse:
            'https://storage.googleapis.com/numista-reference-library/reference_library/us_mint_official/2026_products/26sqrp_b.webp',
        imageUrlReverse:
            'https://storage.googleapis.com/numista-reference-library/reference_library/us_mint_official/2026_products/MASTER_SEMIQDJT_image_2.jpg',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: buildCoinImagePairForTest(coin: sqrp),
            ),
          ),
        ),
      );

      final imgs = tester.widgetList<SignedStorageImage>(find.byType(SignedStorageImage)).toList();
      expect(imgs.length, equals(2));
      expect(
        find.byWidgetPredicate((w) => w is Hero && w.tag == 'coin_detail_test-26sqrp'),
        findsNothing,
      );
    });
  });
}
