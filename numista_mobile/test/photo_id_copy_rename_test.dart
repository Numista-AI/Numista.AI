import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/screens/add_coins_hub.dart';
import 'package:numista_ai/screens/public_info_screens.dart';

void main() {
  group('Photo ID Copy Rename Regression', () {
    testWidgets('AddCoinsHub shows Coin Photo Scan tab and hides AI Photo ID', (tester) async {
      final prevOnError = FlutterError.onError;
      FlutterError.onError = (details) {
        if (details.exceptionAsString().contains('A RenderFlex overflowed')) {
          return;
        }
        prevOnError?.call(details);
      };
      addTearDown(() => FlutterError.onError = prevOnError);

      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(const MaterialApp(home: AddCoinsHub()));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('More ways to add'));
      await tester.tap(find.text('More ways to add'));
      await tester.pumpAndSettle();

      expect(find.text('Coin Photo Scan'), findsOneWidget);
      expect(find.text('AI Photo ID'), findsNothing);
    });

    testWidgets('AddCoinsHub camera scanner AppBar shows Identify Coin by Photo', (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(home: AddCoinsHub(showCameraFullScreen: true)),
      );
      await tester.pumpAndSettle();

      expect(find.widgetWithText(AppBar, 'Identify Coin by Photo'), findsOneWidget);
      expect(find.text('AI Photo Identification'), findsNothing);
    });

    testWidgets('PublicInfoShell /about, /features, and /faq use Coin Photo Scan / Identify Coin by Photo', (tester) async {
      tester.view.physicalSize = const Size(1280, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(
          home: PublicInfoShell(targetRoute: '/about', isSignedInOverride: false),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Coin Photo Scan'), findsOneWidget);
      expect(find.textContaining('photo identification'), findsNothing);
      expect(find.textContaining('Photo ID'), findsNothing);

      await tester.pumpWidget(
        const MaterialApp(
          home: PublicInfoShell(targetRoute: '/features', isSignedInOverride: false),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Identify Coin by Photo'), findsOneWidget);
      expect(find.text('AI Photo Identification'), findsNothing);
      expect(find.textContaining('Photo ID'), findsNothing);

      final prevOnError = FlutterError.onError;
      FlutterError.onError = (details) {
        if (details.exceptionAsString().contains('ListTile background color or ink splashes may be invisible')) {
          return;
        }
        prevOnError?.call(details);
      };
      addTearDown(() => FlutterError.onError = prevOnError);

      await tester.pumpWidget(
        const MaterialApp(
          home: PublicInfoShell(targetRoute: '/faq', isSignedInOverride: false),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('2. How accurate is Coin Photo Scan?'), findsOneWidget);
      await tester.tap(find.text('2. How accurate is Coin Photo Scan?'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Numista provides Coin Photo Scan'), findsOneWidget);
      expect(find.textContaining('photo identification'), findsNothing);
      expect(find.textContaining('Photo ID'), findsNothing);
    });

    test('Internal /api/photo_id/save endpoint string remains untouched in AddCoinsHub', () {
      final src = File('lib/screens/add_coins_hub.dart').readAsStringSync();
      expect(src.contains('/api/photo_id/save'), isTrue);
    });
  });
}
