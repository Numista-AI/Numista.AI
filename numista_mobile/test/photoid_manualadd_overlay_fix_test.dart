import 'dart:typed_data';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:numista_ai/screens/add_coins_hub.dart';
import 'package:numista_ai/screens/welcome_screen.dart';
import 'package:numista_ai/services/auth_service.dart';
import 'package:numista_ai/services/batch_valuation_service.dart';
import 'package:numista_ai/services/manual_coin_store.dart';
import 'package:numista_ai/services/morgan_prefs.dart';
import 'package:numista_ai/services/owner_photo_uploader.dart';
import 'package:numista_ai/widgets/morgan_greeter.dart';

final Uint8List _png = Uint8List.fromList(const [
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x08,
  0x06,
  0x00,
  0x00,
  0x00,
  0x1F,
  0x15,
  0xC4,
  0x89,
  0x00,
  0x00,
  0x00,
  0x0A,
  0x49,
  0x44,
  0x41,
  0x54,
  0x78,
  0x9C,
  0x63,
  0x00,
  0x01,
  0x00,
  0x00,
  0x05,
  0x00,
  0x01,
  0x0D,
  0x0A,
  0x2D,
  0xB4,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4E,
  0x44,
  0xAE,
  0x42,
  0x60,
  0x82,
]);

class _Picker extends ImagePickerPlatform {
  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async {
    return XFile.fromData(_png, name: 'coin.png', mimeType: 'image/png');
  }
}

class _Doc implements ManualCoinDoc {
  _Doc(this.id, this._onUpdate);

  @override
  final String id;
  final Future<void> Function(Map<String, dynamic> data) _onUpdate;

  @override
  Future<void> update(Map<String, dynamic> data) => _onUpdate(data);
}

class _Coins implements ManualCoinStore {
  _Coins(this.timeline);

  final List<String> timeline;
  bool failUpdate = false;
  final List<String> paths = [];
  final List<Map<String, dynamic>> added = [];
  final List<Map<String, dynamic>> updates = [];
  int _n = 0;

  @override
  Future<ManualCoinDoc> add(
    String collectionPath,
    Map<String, dynamic> data,
  ) async {
    timeline.add('add');
    paths.add(collectionPath);
    added.add(Map<String, dynamic>.from(data));
    final id = 'doc$_n';
    _n += 1;
    return _Doc(id, (patch) async {
      timeline.add('update');
      if (failUpdate) throw StateError('update failed');
      updates.add(Map<String, dynamic>.from(patch));
    });
  }
}

class _Photos implements OwnerPhotoObjectStore {
  _Photos(this.timeline);

  final List<String> timeline;
  bool failPut = false;
  final List<String> paths = [];

  @override
  Future<OwnerPhotoStoredObject> putData({
    required String path,
    required Uint8List data,
    required String contentType,
  }) async {
    timeline.add('put');
    paths.add(path);
    if (failPut) throw StateError('put failed');
    return OwnerPhotoStoredObject(bucket: 'test-bucket', fullPath: path);
  }
}

Future<void> _ticks(WidgetTester tester, {int count = 8}) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 40));
  }
}

bool? _explicitStartup(SharedPreferences prefs) {
  bool? value;
  var seen = false;
  for (final key in prefs.getKeys()) {
    if (!key.contains('show_on_startup')) continue;
    seen = true;
    value = prefs.getBool(key);
  }
  return seen ? value : null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupFirebaseCoreMocks();

  setUpAll(() async {
    await Firebase.initializeApp();
  });

  group('manual add photos', () {
    late List<String> timeline;
    late _Coins coins;
    late _Photos photos;

    setUp(() {
      timeline = <String>[];
      coins = _Coins(timeline);
      photos = _Photos(timeline);
      SharedPreferences.setMockInitialValues({});
      AddCoinsHub.debugManualCoinStore = coins;
      OwnerPhotoUploader.debugOverride = OwnerPhotoUploader(store: photos);
      BatchValuationService.instance.resetForTest();
      BatchValuationService.instance.singleCoinDelay = Duration.zero;
      BatchValuationService.instance.testEstimateCaller =
          ({
            required String year,
            required String denomination,
            required String mintMark,
            required String condition,
            required String programSeries,
            required String metalContent,
            required String country,
          }) async {
            return <String, dynamic>{};
          };
    });

    tearDown(() {
      AddCoinsHub.debugManualCoinStore = null;
      OwnerPhotoUploader.debugOverride = null;
      BatchValuationService.instance.resetForTest();
    });

    Future<void> pumpForm(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        const MaterialApp(home: AddCoinsHub(showManualFullScreen: true)),
      );
      await tester.pumpAndSettle();
    }

    Future<void> fillRequired(WidgetTester tester) async {
      await tester.enterText(
        find.byKey(const ValueKey('manual_field_Year')),
        '1921',
      );
      await tester.enterText(
        find.byKey(const ValueKey('manual_field_Denomination')),
        'Morgan Dollar',
      );
      await tester.enterText(
        find.byKey(const ValueKey('manual_field_Program/Series')),
        'Morgan Silver Dollar',
      );
    }

    Future<void> tapSave(WidgetTester tester) async {
      final save = find.text('Save to My Collection');
      await tester.ensureVisible(save);
      await tester.tap(save);
      await _ticks(tester, count: 12);
    }

    testWidgets('form shows front and back slots and saves with no photos', (
      tester,
    ) async {
      await pumpForm(tester);
      expect(find.byKey(const Key('manual_slot_front')), findsOneWidget);
      expect(find.byKey(const Key('manual_slot_back')), findsOneWidget);
      expect(find.text('Front'), findsOneWidget);
      expect(find.text('Back'), findsOneWidget);

      await fillRequired(tester);
      await tapSave(tester);

      expect(coins.added, hasLength(1));
      expect(coins.paths.single, AuthService.coinsPath);
      expect(coins.added.single.containsKey('owner_photos'), isFalse);
      expect(coins.added.single.containsKey('image_url_obverse_gcs'), isFalse);
      expect(coins.added.single.containsKey('image_url_reverse_gcs'), isFalse);
      expect(coins.updates, isEmpty);
      expect(photos.paths, isEmpty);
      expect(timeline, ['add']);
      expect(find.text('Coin added to My Collection!'), findsOneWidget);
    });

    testWidgets('front photo is stored after the coin is created', (
      tester,
    ) async {
      final previous = ImagePickerPlatform.instance;
      ImagePickerPlatform.instance = _Picker();
      addTearDown(() => ImagePickerPlatform.instance = previous);

      await pumpForm(tester);
      await tester.tap(find.byKey(const Key('manual_slot_front')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('manual_front_image')), findsOneWidget);

      await fillRequired(tester);
      await tapSave(tester);

      expect(coins.added, hasLength(1));
      expect(timeline.first, 'add');
      expect(timeline.last, 'update');
      expect(timeline.where((step) => step == 'put').length, 2);
      expect(photos.paths, hasLength(2));
      final docId = 'doc0';
      final email = AuthService.userEmail;
      for (final path in photos.paths) {
        expect(path, contains('users/$email/coins/$docId/owner_photo_'));
      }
      expect(
        photos.paths.where((path) => path.contains('_original')),
        hasLength(1),
      );

      final patch = coins.updates.single;
      expect(patch.containsKey('image_url_reverse_gcs'), isFalse);
      expect(patch['image_url_obverse_gcs'], isA<String>());
      expect(
        (patch['image_url_obverse_gcs'] as String).startsWith('gs://'),
        isTrue,
      );
      final ownerPhotos = patch['owner_photos'] as List;
      expect(ownerPhotos, hasLength(1));
      expect(ownerPhotos.single['caption'], 'Front');
      expect(ownerPhotos.single['url'], patch['image_url_obverse_gcs']);
      expect(ownerPhotos.single['original_url'], isA<String>());
      expect(find.text('Coin added to My Collection!'), findsOneWidget);
    });

    testWidgets('both photos write both gcs fields and two owner photos', (
      tester,
    ) async {
      final previous = ImagePickerPlatform.instance;
      ImagePickerPlatform.instance = _Picker();
      addTearDown(() => ImagePickerPlatform.instance = previous);

      await pumpForm(tester);
      await tester.tap(find.byKey(const Key('manual_slot_front')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('manual_slot_back')));
      await tester.pumpAndSettle();

      await fillRequired(tester);
      await tapSave(tester);

      expect(coins.added, hasLength(1));
      expect(timeline.where((step) => step == 'add').length, 1);
      expect(photos.paths, hasLength(4));
      final patch = coins.updates.single;
      expect(patch.containsKey('image_url_obverse_gcs'), isTrue);
      expect(patch.containsKey('image_url_reverse_gcs'), isTrue);
      final ownerPhotos = patch['owner_photos'] as List;
      expect(ownerPhotos, hasLength(2));
      expect(ownerPhotos.map((photo) => photo['caption']), ['Front', 'Back']);
    });

    testWidgets('a failed upload keeps the typed coin and shows a retry', (
      tester,
    ) async {
      photos.failPut = true;
      final previous = ImagePickerPlatform.instance;
      ImagePickerPlatform.instance = _Picker();
      addTearDown(() => ImagePickerPlatform.instance = previous);

      await pumpForm(tester);
      await tester.tap(find.byKey(const Key('manual_slot_front')));
      await tester.pumpAndSettle();
      await fillRequired(tester);
      await tapSave(tester);

      expect(coins.added, hasLength(1));
      expect(timeline.where((step) => step == 'add').length, 1);
      expect(coins.updates, isEmpty);
      expect(
        find.text(
          'Coin saved, but the photo could not be uploaded. Open the coin and add the photo again.',
        ),
        findsOneWidget,
      );
      expect(find.text('Coin added to My Collection!'), findsNothing);
    });

    testWidgets('a failed update keeps the typed coin and does not add again', (
      tester,
    ) async {
      coins.failUpdate = true;
      final previous = ImagePickerPlatform.instance;
      ImagePickerPlatform.instance = _Picker();
      addTearDown(() => ImagePickerPlatform.instance = previous);

      await pumpForm(tester);
      await tester.tap(find.byKey(const Key('manual_slot_back')));
      await tester.pumpAndSettle();
      await fillRequired(tester);
      await tapSave(tester);

      expect(coins.added, hasLength(1));
      expect(timeline.where((step) => step == 'add').length, 1);
      expect(coins.updates, isEmpty);
      expect(timeline, contains('update'));
      expect(
        find.textContaining('Coin saved, but the photo could not be uploaded'),
        findsOneWidget,
      );
    });
  });

  group('morgan overlay', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      WelcomeScreen.pendingRoute = null;
      WelcomeScreen.pendingTabName = null;
      WelcomeScreen.pendingShowChooser = false;
      MorganGreeter.lastActionFromChooser = false;
    });

    test(
      'first visit shows Morgan; a seen user without an explicit pref does not',
      () async {
        expect(await MorganPrefs.showOnStartup(), isTrue);
        expect(await WelcomeScreen.shouldShow(), isTrue);
        expect(await MorganPrefs.isSeen(), isFalse);

        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool('morgan_greeter_seen', true);
        expect(await MorganPrefs.showOnStartup(), isFalse);
        expect(await WelcomeScreen.shouldShow(), isFalse);
        expect(_explicitStartup(prefs), isNull);

        await MorganPrefs.setShowOnStartup(true);
        expect(await MorganPrefs.isSeen(), isTrue);
        expect(await MorganPrefs.showOnStartup(), isTrue);
        expect(await WelcomeScreen.shouldShow(), isTrue);
      },
    );

    testWidgets(
      'browse writes the startup pref false and WelcomeScreen stays hidden',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          const MaterialApp(home: WelcomeScreen(onDone: _noop)),
        );
        await _ticks(tester);
        expect(find.text("I'll browse on my own, thanks"), findsOneWidget);

        await tester.tap(find.text("I'll browse on my own, thanks"));
        await _ticks(tester);

        final prefs = await SharedPreferences.getInstance();
        expect(await MorganPrefs.isSeen(), isTrue);
        expect(_explicitStartup(prefs), isFalse);
        expect(await MorganPrefs.showOnStartup(), isFalse);

        final showAgain = await WelcomeScreen.shouldShow();
        await tester.pumpWidget(
          MaterialApp(
            home: showAgain
                ? const WelcomeScreen(onDone: _noop)
                : const Scaffold(body: Text('collection-home')),
          ),
        );
        await _ticks(tester);
        expect(showAgain, isFalse);
        expect(find.text('collection-home'), findsOneWidget);
        expect(find.text("I'll browse on my own, thanks"), findsNothing);
      },
    );

    testWidgets('a tile that enters the app writes the startup pref false', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        'morgan_setup_done_global': true,
      });
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      String? route;
      await tester.pumpWidget(
        MaterialApp(home: MorganGreeter(onAction: (next, _) => route = next)),
      );
      await _ticks(tester);

      await tester.tap(find.text('Add coins, notes, or medals'));
      await _ticks(tester);
      final afterSubmenu = await SharedPreferences.getInstance();
      expect(_explicitStartup(afterSubmenu), isNull);
      expect(await MorganPrefs.showOnStartup(), isTrue);

      await tester.tap(find.byTooltip('Back to main menu'));
      await _ticks(tester);
      await tester.ensureVisible(find.text('Go to Homepage / Dashboard'));
      await tester.tap(find.text('Go to Homepage / Dashboard'));
      await _ticks(tester);

      expect(route, 'Home Dashboard');
      final prefs = await SharedPreferences.getInstance();
      expect(_explicitStartup(prefs), isFalse);
      expect(await MorganPrefs.showOnStartup(), isFalse);
      expect(await WelcomeScreen.shouldShow(), isFalse);
    });

    test('markSeen alone does not write the explicit startup pref', () async {
      await MorganGreeter.markSeen();
      final prefs = await SharedPreferences.getInstance();
      expect(await MorganPrefs.isSeen(), isTrue);
      expect(_explicitStartup(prefs), isNull);
      expect(await MorganPrefs.showOnStartup(), isFalse);
    });
  });
}

void _noop() {}
