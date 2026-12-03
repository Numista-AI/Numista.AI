import 'dart:convert';
import 'dart:typed_data';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:numista_ai/screens/add_coins_hub.dart';
import 'package:numista_ai/services/http_auth_client.dart';

final Uint8List _png = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89,
  0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41, 0x54,
  0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00, 0x05, 0x00, 0x01,
  0x0D, 0x0A, 0x2D, 0xB4,
  0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44,
  0xAE, 0x42, 0x60, 0x82,
]);

class _JpegPicker extends ImagePickerPlatform {
  final List<ImageSource> sources = [];

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async {
    sources.add(source);
    return XFile.fromData(_png, name: 'coin.png', mimeType: 'image/png');
  }
}

bool _multipartHasField(String body, String name) =>
    body.contains('name="$name"');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupFirebaseCoreMocks();

  setUpAll(() async {
    await Firebase.initializeApp();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({'add_coins_hub_tour_dismissed': true});
    HttpAuthClient.tokenProviderOverride = () async => 'mock-test-token';
  });

  tearDown(() {
    HttpAuthClient.httpClientOverride = null;
    HttpAuthClient.tokenProviderOverride = null;
  });

  Future<void> pumpHub(
    WidgetTester tester, {
    bool camera = false,
    Map<String, dynamic>? camResult,
  }) async {
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      home: AddCoinsHub(
        showCameraFullScreen: camera,
        initialCamResult: camResult,
      ),
    ));
    await tester.pumpAndSettle();
  }

  void stubIdentifyAndSave({
    required List<String> hits,
    required List<String> saveBodies,
    int identifyStatus = 200,
  }) {
    HttpAuthClient.httpClientOverride = MockClient.streaming((request, bodyStream) async {
      final bodyBytes = await bodyStream.toBytes();
      hits.add(request.url.path);
      if (request.url.path == '/api/photo_id/save') {
        saveBodies.add(utf8.decode(bodyBytes, allowMalformed: true));
      }
      if (request.url.path == '/api/identify_coin_photo') {
        if (identifyStatus != 200) {
          return http.StreamedResponse(Stream.value(utf8.encode('nope')), identifyStatus);
        }
        return http.StreamedResponse(
          Stream.value(utf8.encode(jsonEncode({
            'confidence': 0.95,
            'coin': {
              'Year': '1921',
              'Denomination': 'Morgan Dollar',
              'Condition': 'MS-65',
            },
          }))),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path == '/api/photo_id/save') {
        return http.StreamedResponse(
          Stream.value(utf8.encode(jsonEncode({
            'doc_id': 'saved-1',
            'coin': {'Year': '1921', 'Denomination': 'Morgan Dollar'},
          }))),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.StreamedResponse(Stream.value(utf8.encode('{}')), 404);
    });
  }

  group('direct save dialog', () {
    testWidgets('Confirm & Save after photo_id/save shows the collection dialog', (tester) async {
      final previousPicker = ImagePickerPlatform.instance;
      ImagePickerPlatform.instance = _JpegPicker();
      addTearDown(() => ImagePickerPlatform.instance = previousPicker);

      final hits = <String>[];
      HttpAuthClient.httpClientOverride = MockClient.streaming((request, bodyStream) async {
        hits.add(request.url.path);
        if (request.url.path == '/api/identify_coin_photo') {
          return http.StreamedResponse(
            Stream.value(utf8.encode(jsonEncode({
              'confidence': 0.95,
              'coin': {
                'Year': '1921',
                'Denomination': 'Morgan Dollar',
                'Condition': 'MS-65',
              },
            }))),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/api/photo_id/save') {
          return http.StreamedResponse(
            Stream.value(utf8.encode(jsonEncode({
              'doc_id': 'saved-1',
              'coin': {'Year': '1921', 'Denomination': 'Morgan Dollar'},
            }))),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.StreamedResponse(Stream.value(utf8.encode('{}')), 404);
      });

      await pumpHub(tester, camera: true);

      await tester.tap(find.byKey(const Key('cam_upload_front')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('cam_upload_back')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('cam_front_image')), findsOneWidget);
      expect(find.byKey(const Key('cam_back_image')), findsOneWidget);

      await tester.ensureVisible(find.text('Scan Coin Now'));
      await tester.tap(find.text('Scan Coin Now'));
      await tester.pumpAndSettle();

      final save = find.text('Confirm & Save to Collection');
      expect(save, findsOneWidget);
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();

      expect(hits, contains('/api/photo_id/save'));
      expect(find.text('Saved to your collection'), findsOneWidget);
      expect(find.textContaining('shows up in My Collection right away'), findsOneWidget);
      expect(find.text('Coins Sent to Review!'), findsNothing);
      expect(find.textContaining('Review Hub'), findsNothing);
    });

    testWidgets('Upload under the back slot fills the back image only', (tester) async {
      final previousPicker = ImagePickerPlatform.instance;
      ImagePickerPlatform.instance = _JpegPicker();
      addTearDown(() => ImagePickerPlatform.instance = previousPicker);

      await pumpHub(tester, camera: true);
      await tester.tap(find.byKey(const Key('cam_upload_back')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('cam_back_image')), findsOneWidget);
      expect(find.byKey(const Key('cam_front_image')), findsNothing);
    });

    testWidgets('front only Confirm & Save sends image_a and not Images missing', (tester) async {
      final picker = _JpegPicker();
      final previousPicker = ImagePickerPlatform.instance;
      ImagePickerPlatform.instance = picker;
      addTearDown(() => ImagePickerPlatform.instance = previousPicker);

      final hits = <String>[];
      final saveBodies = <String>[];
      stubIdentifyAndSave(hits: hits, saveBodies: saveBodies);

      await pumpHub(tester, camera: true);
      await tester.tap(find.byKey(const Key('cam_upload_front')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Scan Coin Now'));
      await tester.tap(find.text('Scan Coin Now'));
      await tester.pumpAndSettle();

      final save = find.text('Confirm & Save to Collection');
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();

      expect(hits, contains('/api/photo_id/save'));
      expect(saveBodies, isNotEmpty);
      expect(_multipartHasField(saveBodies.single, 'image_a'), isTrue);
      expect(_multipartHasField(saveBodies.single, 'image_b'), isFalse);
      expect(find.text('Saved to your collection'), findsOneWidget);
      expect(find.text('Images missing.'), findsNothing);
    });

    testWidgets('back only Confirm & Save sends image_b and succeeds', (tester) async {
      final picker = _JpegPicker();
      final previousPicker = ImagePickerPlatform.instance;
      ImagePickerPlatform.instance = picker;
      addTearDown(() => ImagePickerPlatform.instance = previousPicker);

      final hits = <String>[];
      final saveBodies = <String>[];
      stubIdentifyAndSave(hits: hits, saveBodies: saveBodies);

      await pumpHub(tester, camera: true);
      await tester.tap(find.byKey(const Key('cam_upload_back')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Scan Coin Now'));
      await tester.tap(find.text('Scan Coin Now'));
      await tester.pumpAndSettle();

      final save = find.text('Confirm & Save to Collection');
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();

      expect(hits, contains('/api/photo_id/save'));
      expect(saveBodies, isNotEmpty);
      expect(_multipartHasField(saveBodies.single, 'image_b'), isTrue);
      expect(_multipartHasField(saveBodies.single, 'image_a'), isFalse);
      expect(find.text('Saved to your collection'), findsOneWidget);
      expect(find.text('Images missing.'), findsNothing);
    });

    testWidgets('Confirm & Save with no images does not call the API', (tester) async {
      final hits = <String>[];
      final saveBodies = <String>[];
      stubIdentifyAndSave(hits: hits, saveBodies: saveBodies);

      await pumpHub(tester, camera: true, camResult: {
        'coin': {'Year': '1921', 'Denomination': 'Morgan Dollar'},
      });

      final save = find.text('Confirm & Save to Collection');
      expect(save, findsOneWidget);
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();

      expect(hits, isNot(contains('/api/photo_id/save')));
      expect(find.text('Add a front or back photo before saving.'), findsWidgets);
      expect(find.text('Images missing.'), findsNothing);
      expect(find.text('Saved to your collection'), findsNothing);
    });

    testWidgets('tapping the reverse slot opens the gallery without the source sheet', (tester) async {
      final picker = _JpegPicker();
      final previousPicker = ImagePickerPlatform.instance;
      ImagePickerPlatform.instance = picker;
      addTearDown(() => ImagePickerPlatform.instance = previousPicker);

      await pumpHub(tester, camera: true);
      await tester.tap(find.byKey(const Key('cam_slot_back')));
      await tester.pumpAndSettle();

      expect(picker.sources, [ImageSource.gallery]);
      expect(find.byKey(const Key('cam_back_image')), findsOneWidget);
      expect(find.byKey(const Key('cam_front_image')), findsNothing);
      expect(find.text('Choose from Gallery / Files'), findsNothing);
      expect(find.text('Take Photo (Webcam / Phone)'), findsNothing);
    });

    testWidgets('front-only error choose-photo targets the back slot', (tester) async {
      final picker = _JpegPicker();
      final previousPicker = ImagePickerPlatform.instance;
      ImagePickerPlatform.instance = picker;
      addTearDown(() => ImagePickerPlatform.instance = previousPicker);

      final hits = <String>[];
      final saveBodies = <String>[];
      stubIdentifyAndSave(hits: hits, saveBodies: saveBodies, identifyStatus: 500);

      await pumpHub(tester, camera: true);
      await tester.tap(find.byKey(const Key('cam_upload_front')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('cam_front_image')), findsOneWidget);

      await tester.ensureVisible(find.text('Scan Coin Now'));
      await tester.tap(find.text('Scan Coin Now'));
      await tester.pumpAndSettle();
      expect(find.textContaining('AI scan failed'), findsWidgets);

      final choose = find.text('Choose a photo instead');
      await tester.ensureVisible(choose);
      await tester.tap(choose);
      await tester.pumpAndSettle();

      expect(picker.sources.last, ImageSource.gallery);
      expect(find.byKey(const Key('cam_front_image')), findsOneWidget);
      expect(find.byKey(const Key('cam_back_image')), findsOneWidget);
      expect(find.text('Choose from Gallery / Files'), findsNothing);
    });
  });

  group('one add menu at a time', () {
    testWidgets('More ways replaces the short list and Back restores it', (tester) async {
      await pumpHub(tester);

      const shortList = [
        'Add by Cert # (PCGS / NGC / CAC)',
        'Take a photo',
        'Type it in',
        'Upload an invoice',
        'USB Microscope Scanner',
      ];
      for (final label in shortList) {
        expect(find.text(label, skipOffstage: false), findsOneWidget);
      }
      expect(find.text('Upload Files', skipOffstage: false), findsNothing);

      await tester.tap(find.text('More ways to add'));
      await tester.pumpAndSettle();

      for (final label in shortList) {
        expect(find.text(label, skipOffstage: false), findsNothing);
      }
      for (final tab in [
        'Upload Files',
        'AI Photo ID',
        'Manual Entry',
        'Add by SKU',
        'Roll/Jar/Batch',
        'World & Specialty',
        'Mint Set',
      ]) {
        expect(find.text(tab, skipOffstage: false), findsOneWidget);
      }

      await tester.tap(find.byKey(const Key('back_to_short_add_list')));
      await tester.pumpAndSettle();
      for (final label in shortList) {
        expect(find.text(label, skipOffstage: false), findsOneWidget);
      }
      expect(find.text('Upload Files', skipOffstage: false), findsNothing);
    });
  });
}
