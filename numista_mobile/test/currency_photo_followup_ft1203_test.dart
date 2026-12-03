import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/models/coin_model.dart';
import 'package:numista_ai/screens/coin_detail_screen.dart';
import 'package:numista_ai/screens/currency_collection_screen.dart';
import 'package:numista_ai/screens/my_collection_screen.dart';
import 'package:numista_ai/services/canonical_mint_asset_service.dart';
import 'package:numista_ai/services/coin_image_service.dart';
import 'package:numista_ai/services/coin_picture_picker.dart';
import 'package:numista_ai/services/collection_stats_service.dart';
import 'package:numista_ai/services/guest_seed_service.dart';
import 'package:numista_ai/services/morgan_chat_context.dart';
import 'package:numista_ai/services/world_item_service.dart';
import 'package:numista_ai/utils/collection_item_labels.dart';
import 'package:numista_ai/utils/collection_valuation_label.dart';
import 'package:numista_ai/widgets/collection_card_image.dart';
import 'package:numista_ai/widgets/signed_storage_image.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _added = '3 Dec 2026';
final _addedOn = DateTime.utc(2026, 12, 3);

const _userObv = 'gs://numista-uploads-studio-9101802118-8c9a8/users/collector/photo_id/front.jpg';
const _userRev = 'gs://numista-uploads-studio-9101802118-8c9a8/users/collector/photo_id/back.jpg';
const _catalogObv =
    'https://storage.googleapis.com/numista-reference-library/reference_library/wikimedia_uscoin/flowing_hair_obv.jpg';
const _catalogRev =
    'https://storage.googleapis.com/numista-reference-library/reference_library/wikimedia_uscoin/flowing_hair_rev.jpg';

const _catalog = CoinImageResult(obverseUrl: _catalogObv, reverseUrl: _catalogRev);

Map<String, dynamic> _ownerPhoto({
  required String id,
  required String url,
  required String caption,
}) {
  return {
    'id': id,
    'url': url,
    'original_url': url,
    'caption': caption,
    'uploaded_at': '2026-12-03T12:00:00.000Z',
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('dashboard and non-legal tender taps', () {
    testWidgets('each dashboard card opens its tab body', (tester) async {
      tester.view.physicalSize = const Size(1440, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final prev = FlutterError.onError;
      FlutterError.onError = (details) {
        final text = details.exceptionAsString();
        if (text.contains('A RenderFlex overflowed') || text.contains('Firebase')) return;
        prev?.call(details);
      };
      addTearDown(() => FlutterError.onError = prev);
      SharedPreferences.setMockInitialValues({});

      await tester.pumpWidget(MaterialApp(
        home: SizedBox(
          width: 1440,
          height: 1600,
          child: MyCollectionScreen(
            initialTab: kCollectionTabAll,
            initialWorldItemsForTest: const [],
            initialDocsForTest: [
              DemoDocumentSnapshot('owned', {
                'Year': '1921',
                'Denomination': 'Dollar',
                'cpgRetail': 10,
                'item_type': 'coin',
              }),
            ],
          ),
        ),
      ));
      await tester.pump();

      Future<void> backToAll() async {
        await tester.tap(find.descendant(
          of: find.byType(MyCollectionSegmentedControl),
          matching: find.text(kCollectionTabAll),
        ));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
      }

      await tester.tap(find.byKey(const Key('dashboard_card_coins')));
      await tester.pump();
      expect(find.text('Show:'), findsWidgets);

      await backToAll();
      await tester.tap(find.byKey(const Key('dashboard_card_currency')));
      await tester.pump();
      expect(find.byType(CurrencyCollectionScreen), findsOneWidget);

      await backToAll();
      await tester.tap(find.byKey(const Key('dashboard_card_other')));
      await tester.pump();
      expect(find.text('No World & Specialty items yet'), findsOneWidget);
    });

    testWidgets('each non-legal tender card opens detail', (tester) async {
      tester.view.physicalSize = const Size(1440, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final prev = FlutterError.onError;
      FlutterError.onError = (details) {
        final text = details.exceptionAsString();
        if (text.contains('A RenderFlex overflowed') || text.contains('Firebase')) return;
        prev?.call(details);
      };
      addTearDown(() => FlutterError.onError = prev);
      SharedPreferences.setMockInitialValues({});

      const first = WorldItem(
        id: 'medal-a',
        itemCategory: WorldItemType.specialtyCollectible,
        name: 'First Medal',
        notes: 'note-a',
      );
      const second = WorldItem(
        id: 'medal-b',
        itemCategory: WorldItemType.specialtyCollectible,
        name: 'Second Medal',
        notes: 'note-b',
      );

      await tester.pumpWidget(const MaterialApp(
        home: SizedBox(
          width: 1440,
          height: 1600,
          child: MyCollectionScreen(
            initialTab: kCollectionTabOther,
            initialDocsForTest: [],
            initialWorldItemsForTest: [first, second],
          ),
        ),
      ));
      await tester.pump();

      await tester.tap(find.byKey(const Key('world_item_card_medal-a')));
      await tester.pumpAndSettle();
      expect(find.text('note-a'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('world_item_card_medal-b')));
      await tester.pumpAndSettle();
      expect(find.text('note-b'), findsOneWidget);
    });

    testWidgets('a legacy other card opens detail', (tester) async {
      tester.view.physicalSize = const Size(1440, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final prev = FlutterError.onError;
      FlutterError.onError = (details) {
        final text = details.exceptionAsString();
        if (text.contains('A RenderFlex overflowed') || text.contains('Firebase')) return;
        prev?.call(details);
      };
      addTearDown(() => FlutterError.onError = prev);
      SharedPreferences.setMockInitialValues({});

      await tester.pumpWidget(MaterialApp(
        home: SizedBox(
          width: 1440,
          height: 1600,
          child: MyCollectionScreen(
            initialTab: kCollectionTabOther,
            initialWorldItemsForTest: const [],
            initialDocsForTest: [
              DemoDocumentSnapshot('medal-legacy', {
                'id': 'medal-legacy',
                'item_type': 'medal',
                'Notes': 'FT-TEST legacy medal',
                'Year': 1999,
                'Theme/Subject': 'Legacy Medal',
              }),
            ],
          ),
        ),
      ));
      await tester.pump();
      await tester.tap(find.byKey(const Key('legacy_other_card_medal-legacy')));
      await tester.pumpAndSettle();
      expect(find.text('FT-TEST legacy medal'), findsOneWidget);
    });
  });

  group('imported medal fields and provenance', () {
    test('title-case import keys including a numeric year do not throw', () {
      final item = WorldItem.fromMap({
        'item_type': 'medal',
        'Notes': 'FT-TEST medal note H-C2',
        'Year': 2009,
        'Country': 'United States',
        'Condition': 'UNC',
        'Denomination': 'Medal',
        'Metal Content': 'Bronze',
        'Storage Location': 'Box A',
      }, id: 'medal-import');
      expect(item.notes, 'FT-TEST medal note H-C2');
      expect(item.era, '2009');
      expect(item.country, 'United States');
      expect(item.condition, 'UNC');
      expect(item.denomination, 'Medal');
      expect(item.material, 'Bronze');
      expect(item.storageLocation, 'Box A');
      expect(item.itemCategory, WorldItemType.specialtyCollectible);
    });

    test('numeric strings become doubles and junk stays null', () {
      final item = WorldItem.fromMap({
        'item_type': 'medal',
        'purchase_price': '12.50',
        'estimated_value': '40',
        'bullion_weight_oz': '1.25',
        'bullion_purity': '0.999',
        'spot_value_at_entry': 'not-a-number',
        'ai_confidence': '0.85',
      }, id: 'medal-numbers');
      expect(item.purchasePrice, 12.50);
      expect(item.estimatedValue, 40);
      expect(item.bullionWeightOz, 1.25);
      expect(item.bullionPurity, 0.999);
      expect(item.spotValueAtEntry, isNull);
      expect(item.aiConfidence, 0.85);
    });

    testWidgets('medal detail shows the note, chips, and invoice sentence', (tester) async {
      final item = WorldItem.fromMap({
        'item_type': 'medal',
        'name': 'Columbian Exposition Medal',
        'Notes': 'FT-TEST medal note H-C2',
        'Year': 2009,
        'Country': 'United States',
        'Condition': 'UNC',
        'source_file': 'FT_TEST_medal.csv',
        'Added': _addedOn,
      }, id: 'medal-import');

      await tester.pumpWidget(MaterialApp(
        home: WorldItemDetailDialog(item: item, onDelete: (_) {}),
      ));
      expect(find.text('FT-TEST medal note H-C2'), findsOneWidget);
      expect(find.text('2009'), findsWidgets);
      expect(find.text('UNC'), findsOneWidget);
      expect(find.text('Specialty Collectible'), findsOneWidget);
      expect(find.text('Unknown — Let AI Try'), findsNothing);
      expect(find.text('Added on $_added via invoice import'), findsOneWidget);
    });

    testWidgets('banknote record source uses the added-on sentence', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: NoteDetailDialog(
          note: {
            'id': 'note-1',
            'Description': 'FT-TEST note',
            'source_file': 'FT_TEST_R2_row1.csv',
            'Added': _addedOn,
          },
          typeLabel: 'Federal Reserve Note',
          typeColor: Colors.green,
          denomination: r'$1',
          kBg: Colors.white,
          kSurface: Colors.white,
          kBorder: Colors.grey,
          kText: Colors.black,
          kSubtext: Colors.black54,
          kAccent: Colors.indigo,
          kGreen: Colors.green,
        ),
      ));
      expect(find.text('Added on $_added via invoice import'), findsOneWidget);
      expect(find.text('FT_TEST_R2_row1.csv'), findsOneWidget);
    });

    testWidgets('photo id provenance says via photo', (tester) async {
      final coin = CoinModel.fromMap({
        'source': 'AI Photo Identifier',
        'Added': _addedOn,
        'Year': '1793',
        'Denomination': 'Cent',
      }, 'photo-1');
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: ProvenanceTab(coin: coin, skipFirestoreRefresh: true)),
      ));
      expect(find.text('Added on $_added via photo'), findsOneWidget);

      final fastSave = CoinModel.fromMap({
        'save_path': 'photo_id_fast_save',
        'Added': _addedOn,
        'Year': '1793',
        'Denomination': 'Cent',
      }, 'photo-fast');
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: ProvenanceTab(coin: fastSave, skipFirestoreRefresh: true)),
      ));
      expect(find.text('Added on $_added via photo'), findsOneWidget);
    });
  });

  group('user photo precedence', () {
    test('a data uri plus gcs shows the user photo, and a thumbnail alone does too', () {
      const dataUri = 'data:image/jpeg;base64,/9j/thumb';
      final both = {
        'Year': '1793',
        'Denomination': 'Cent',
        'image_url_obverse': dataUri,
        'image_url_obverse_gcs': _userObv,
      };
      final selected = CoinPicturePicker.select(both, referenceResult: _catalog);
      expect(selected.hasUserObverse, isTrue);
      expect(selected.primaryObverseUrl, _userObv);
      expect(selected.isUnownedUserUpload, isFalse);

      final thumbOnly = {
        'Year': '1793',
        'Denomination': 'Cent',
        'image_url_obverse': '/9j/rawthumb',
      };
      final thumb = CoinPicturePicker.select(thumbOnly, referenceResult: _catalog);
      expect(thumb.hasUserObverse, isTrue);
      expect(thumb.primaryObverseUrl, startsWith('data:image/jpeg;base64,'));
      expect(thumb.isUnownedUserUpload, isFalse);
    });

    test('a reverse-side data image thumbnail is the user photo', () {
      const reverseThumb = 'data:image/jpeg;base64,/9j/revthumb';
      final sel = CoinPicturePicker.select({
        'Year': '1964',
        'Denomination': 'Half Dollar',
        'image_url_reverse': reverseThumb,
      });
      expect(sel.hasUserReverse, isTrue);
      expect(sel.primaryReverseUrl, reverseThumb);
      expect(sel.isUnownedUserUpload, isFalse);
    });

    test('an unowned https url with no gcs still fails closed', () {
      final sel = CoinPicturePicker.select({
        'Year': '1964',
        'Denomination': 'Half Dollar',
        'image_url_reverse': 'https://evil.example/users/rev.jpg',
      });
      expect(sel.isUnownedUserUpload, isTrue);
      expect(sel.primaryObverseUrl, anyOf(isNull, isEmpty));
      expect(sel.primaryReverseUrl, anyOf(isNull, isEmpty));
    });

    test('photo id gcs beats a catalog pair, including front-only', () {
      final photo = {
        'Year': '1793',
        'Denomination': 'Cent',
        'Program/Series': 'Flowing Hair',
        'source': 'AI Photo Identifier',
        'image_url_obverse_gcs': _userObv,
        'image_url_reverse_gcs': _userRev,
        'image_url_obverse': '/9j/rawthumb',
      };
      expect(CanonicalMintAssetService.hasUserUploadedPhotos(photo), isTrue);
      final both = CoinPicturePicker.select(photo, referenceResult: _catalog);
      expect(both.hasUserObverse, isTrue);
      expect(both.hasUserReverse, isTrue);
      expect(both.primaryObverseUrl, _userObv);
      expect(both.primaryReverseUrl, _userRev);

      final frontOnly = {
        ...photo,
        'image_url_reverse_gcs': '',
      };
      final front = CoinPicturePicker.select(frontOnly, referenceResult: _catalog);
      expect(front.hasUserObverse, isTrue);
      expect(front.primaryObverseUrl, _userObv);
      expect(front.primaryReverseUrl, anyOf(isNull, isEmpty));
      expect(
        pairShowsReferenceCaption(
          hasUserObverse: front.hasUserObverse,
          hasUserReverse: front.hasUserReverse,
          userObverseFailed: false,
          userReverseFailed: false,
          obverseUrl: front.primaryObverseUrl ?? '',
          reverseUrl: front.primaryReverseUrl ?? '',
          referenceObverseUrl: _catalogObv,
          referenceReverseUrl: _catalogRev,
        ),
        isFalse,
      );
    });

    test('manual add with only owner_photos and gcs selects the user photo', () {
      final manual = {
        'Year': '1921',
        'Denomination': 'Dollar',
        'image_url_obverse_gcs': _userObv,
        'owner_photos': [
          _ownerPhoto(id: 'p1', url: _userObv, caption: 'Front'),
          _ownerPhoto(id: 'p2', url: _userRev, caption: 'Back'),
        ],
      };
      expect(CanonicalMintAssetService.hasUserUploadedPhotos(manual), isTrue);
      final sel = CoinPicturePicker.select(manual, referenceResult: _catalog);
      expect(sel.hasUserObverse, isTrue);
      expect(sel.primaryObverseUrl, _userObv);
      expect(sel.primaryReverseUrl, _userRev);
    });

    test('toFirestore keeps a stored gcs uri and omits an empty one', () {
      final coin = CoinModel.fromMap({
        'image_url_obverse_gcs': _userObv,
        'image_url_reverse_gcs': '',
        'source': 'AI Photo Identifier',
        'save_path': 'photo_id_fast_save',
        'owner_photos': [
          _ownerPhoto(id: 'p1', url: _userObv, caption: 'Front'),
        ],
      }, 'photo-1');
      final stored = coin.toFirestore();
      expect(stored['image_url_obverse_gcs'], _userObv);
      expect(stored.containsKey('image_url_reverse_gcs'), isFalse);
      expect(stored['save_path'], 'photo_id_fast_save');
      final sel = CoinPicturePicker.select(
        coinDetailPictureMap(coin),
        referenceResult: _catalog,
      );
      expect(sel.hasUserObverse, isTrue);
      expect(sel.primaryObverseUrl, _userObv);
    });

    testWidgets('card image uses the user uri and hides the reference label', (tester) async {
      final data = {
        'Year': '1793',
        'Denomination': 'Cent',
        'Program/Series': 'Flowing Hair',
        'image_url_obverse_gcs': _userObv,
      };
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 180,
            height: 180,
            child: CollectionCardImage(
              data: data,
              imageFetcher: ({required year, mint, denomination, series, subject}) async => _catalog,
            ),
          ),
        ),
      ));
      await tester.pump();
      final image = tester.widget<SignedStorageImage>(find.byType(SignedStorageImage));
      expect(image.url, _userObv);
      expect(find.text(referenceImageLabel), findsNothing);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump();
    });

    testWidgets('a catalog-only card still shows the reference label', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 180,
            height: 180,
            child: CollectionCardImage(
              data: const {
                'Year': '1793',
                'Denomination': 'Cent',
                'Program/Series': 'Flowing Hair',
              },
              imageFetcher: ({required year, mint, denomination, series, subject}) async => _catalog,
            ),
          ),
        ),
      ));
      await tester.pump();
      await tester.pump();
      expect(find.text(referenceImageLabel), findsOneWidget);
    });
  });

  group('header and item amounts agree', () {
    CollectionPortfolioTotals totalsOf(List<Map<String, dynamic>> coins) {
      return CollectionStatsService.computeTotals(
        coinsDocs: coins,
        currencyDocs: const [],
        worldItems: const [],
      );
    }

    test('a clean photo id estimate is a dash and adds nothing', () async {
      final bySource = {
        'item_type': 'coin',
        'source': 'AI Photo Identifier',
        'AI Estimated Value': r'$15,000',
        'greysheetBid': 900,
        'Cost': 40,
      };
      final byPath = {
        'item_type': 'coin',
        'save_path': 'photo_id_fast_save',
        'AI Estimated Value': r'$15,000',
      };
      for (final coin in [bySource, byPath]) {
        final label = CollectionValuationLabel.fromMap(coin);
        expect(label.amountText, '—');
        expect(label.isAiEstimate, isFalse);
        expect(CollectionValuationLabel.countableAmount(coin), 0);
        expect(CollectionStatsService.ownedItemPrice(coin).amount, 0);
        expect(
          CollectionValuationLabel.estateCountableFmv(
            source: (coin['source'] ?? '').toString(),
            savePath: (coin['save_path'] ?? '').toString(),
            cpgRetail: 0,
            aiEstimatedValue: r'$15,000',
          ),
          0,
        );
      }
      expect(
        totalsOf([
          bySource,
          {'item_type': 'coin', 'cpgRetail': 10},
        ]).portfolioValue,
        10,
      );

      MorganChatContextService.invalidate();
      final morgan = await MorganChatContextService.load(
        forceRefresh: true,
        overrideUserName: 'Collector',
        collectionFetcher: (path) async {
          if (!path.endsWith('/coins')) return [];
          return [
            bySource,
            {'item_type': 'coin', 'cpgRetail': 10, 'Program/Series': 'Morgan Dollar'},
          ];
        },
      );
      expect(morgan.portfolioValue, 10);
      expect(morgan.topCoinsByValue.join(' '), isNot(contains('15000')));
    });

    test('photo id cpg retail is the amount that counts', () {
      final coin = {
        'item_type': 'coin',
        'source': 'AI Photo Identifier',
        'save_path': 'photo_id_fast_save',
        'AI Estimated Value': r'$15,000',
        'cpgRetail': 250,
      };
      final label = CollectionValuationLabel.fromMap(coin);
      expect(label.amountText, r'$250.00');
      expect(label.isAiEstimate, isFalse);
      expect(CollectionValuationLabel.countableAmount(coin), 250);
      expect(CollectionStatsService.ownedItemPrice(coin).amount, 250);
      expect(totalsOf([coin]).portfolioValue, 250);
      expect(
        CollectionValuationLabel.estateCountableFmv(
          source: 'AI Photo Identifier',
          savePath: 'photo_id_fast_save',
          cpgRetail: 250,
          aiEstimatedValue: r'$15,000',
        ),
        250,
      );
    });

    test('photo id ranges and phrases stay a dash', () {
      for (final raw in [r'$12,000 - $18,000', 'Approximately \$15,000']) {
        final coin = {
          'source': 'AI Photo Identifier',
          'AI Estimated Value': raw,
        };
        expect(CollectionValuationLabel.fromMap(coin).amountText, '—');
        expect(CollectionValuationLabel.countableAmount(coin), 0);
      }
    });

    test('a non-photo range shows both ends and counts the low end', () {
      final coin = {
        'item_type': 'coin',
        'AI Estimated Value': r'$12,000 - $18,000',
        'greysheetBid': 50,
      };
      final label = CollectionValuationLabel.fromMap(coin);
      expect(label.amountText, r'$12,000.00–$18,000.00');
      expect(label.isAiEstimate, isTrue);
      expect(CollectionValuationLabel.countableAmount(coin), 12000);
      expect(totalsOf([coin]).portfolioValue, 12000);
      expect(totalsOf([coin]).portfolioValue, isNot(1200018000));
      final estate = CollectionValuationLabel.estateCountableFmv(
        source: '',
        savePath: '',
        cpgRetail: 0,
        aiEstimatedValue: r'$12,000 - $18,000',
      );
      expect(estate, 12000);
      expect(estate, isNot(1200018000));
    });

    test('cpgRetail 250 counts when cpg_retail is zero', () {
      final coin = {
        'item_type': 'coin',
        'cpg_retail': 0,
        'cpgRetail': 250,
        'AI Estimated Value': r'$15,000',
      };
      expect(CollectionValuationLabel.positiveCpg(coin), 250);
      expect(CollectionValuationLabel.fromMap(coin).amountText, r'$250.00');
      expect(CollectionValuationLabel.countableAmount(coin), 250);
      expect(CoinModel.fromMap(coin, 'cpg-sibling').cpgRetail, 250);
    });

    test('one resolver: range, photo id, sibling key, junk, and the cap', () {
      final range = {
        'AI Estimated Value': r'$15 - $25',
      };
      final rangeLabel = CollectionValuationLabel.fromMap(range);
      expect(rangeLabel.amountText, r'$15.00–$25.00');
      expect(rangeLabel.isAiEstimate, isTrue);
      expect(CollectionValuationLabel.countableAmount(range), 15);

      final photoRange = {
        'source': 'AI Photo Identifier',
        'AI Estimated Value': r'$15 - $25',
      };
      expect(CollectionValuationLabel.fromMap(photoRange).amountText, '—');
      expect(CollectionValuationLabel.countableAmount(photoRange), 0);

      final siblings = {
        'AI Estimated Value': 'Pending',
        'ai_value': r'$20',
        'estimated_value': r'$99',
      };
      final siblingLabel = CollectionValuationLabel.fromMap(siblings);
      expect(siblingLabel.amountText, r'$20.00');
      expect(siblingLabel.isAiEstimate, isTrue);
      expect(CollectionValuationLabel.countableAmount(siblings), 20);
      expect(CollectionValuationLabel.firstValidAiRaw(siblings), siblingLabel.amountText);

      final about = {'AI Estimated Value': r'about $50'};
      expect(CollectionValuationLabel.fromMap(about).amountText, r'~$50.00');
      expect(CollectionValuationLabel.countableAmount(about), 50);
      final tilde = {'AI Estimated Value': r'~$50'};
      expect(CollectionValuationLabel.fromMap(tilde).amountText, r'~$50.00');
      expect(CollectionValuationLabel.countableAmount(tilde), 50);

      final junk = {'AI Estimated Value': r'Approximately $15,000'};
      expect(CollectionValuationLabel.fromMap(junk).amountText, '—');
      expect(CollectionValuationLabel.countableAmount(junk), 0);

      final capped = {'AI Estimated Value': r'$150,000'};
      expect(CollectionValuationLabel.fromMap(capped).amountText, '—');
      expect(CollectionValuationLabel.countableAmount(capped), 0);
    });

    test('a trailing USD suffix still shows and counts', () {
      final fifty = {'AI Estimated Value': r'$50 USD'};
      expect(CollectionValuationLabel.fromMap(fifty).amountText, r'$50.00');
      expect(CollectionValuationLabel.fromMap(fifty).isAiEstimate, isTrue);
      expect(CollectionValuationLabel.countableAmount(fifty), 50);

      final decimal = {'AI Estimated Value': r'$1,250.50 usd'};
      expect(CollectionValuationLabel.fromMap(decimal).amountText, r'$1,250.50');
      expect(CollectionValuationLabel.countableAmount(decimal), 1250.50);

      final tilde = {'AI Estimated Value': r'~$50 USD'};
      expect(CollectionValuationLabel.fromMap(tilde).amountText, r'~$50.00');
      expect(CollectionValuationLabel.countableAmount(tilde), 50);

      final range = {'AI Estimated Value': r'$15 - $25 USD'};
      expect(CollectionValuationLabel.fromMap(range).amountText, r'$15.00–$25.00');
      expect(CollectionValuationLabel.countableAmount(range), 15);

      final capped = {'AI Estimated Value': r'$150,000 USD'};
      expect(CollectionValuationLabel.fromMap(capped).amountText, '—');
      expect(CollectionValuationLabel.countableAmount(capped), 0);

      final photo = {
        'source': 'AI Photo Identifier',
        'AI Estimated Value': r'$50 USD',
      };
      expect(CollectionValuationLabel.fromMap(photo).amountText, '—');
      expect(CollectionValuationLabel.countableAmount(photo), 0);
    });

    test('a clean non-photo estimate still displays and adds', () {
      final coin = {
        'item_type': 'coin',
        'AI Estimated Value': r'$12.00',
      };
      final label = CollectionValuationLabel.fromMap(coin);
      expect(label.amountText, r'$12.00');
      expect(label.isAiEstimate, isTrue);
      expect(CollectionValuationLabel.countableAmount(coin), 12);
      expect(totalsOf([coin]).aiEstimateValue, 12);
    });

    test('an estate fmv override stays in place', () {
      expect(
        CollectionValuationLabel.estateCountableFmv(
          source: 'AI Photo Identifier',
          savePath: 'photo_id_fast_save',
          cpgRetail: 0,
          aiEstimatedValue: r'$15,000',
          fmvOverride: 99,
        ),
        99,
      );
    });
  });
}
