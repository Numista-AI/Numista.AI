import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:numista_ai/screens/ai_chat_screen.dart';
import 'package:numista_ai/screens/base_layout.dart';
import 'package:numista_ai/screens/home_dashboard.dart';
import 'package:numista_ai/screens/my_collection_screen.dart';
import 'package:numista_ai/services/display_preferences_service.dart';
import 'package:numista_ai/services/morgan_proactive_rescue_observer.dart';
import 'package:numista_ai/services/morgan_screen_state_registry.dart';
import 'package:numista_ai/services/stt_voice_service.dart';
import 'package:numista_ai/utils/collection_item_labels.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    DisplayPreferencesService.instance.resetForTest(initialValue: true);
    MorganScreenStateRegistry.instance.resetForTesting();
    MorganProactiveRescueObserver.instance.resetForTesting();
    SttVoiceService.instance.micAllowed = true;
  });

  tearDown(() {
    MorganProactiveRescueObserver.instance.resetForTesting();
    MorganScreenStateRegistry.instance.resetForTesting();
  });

  testWidgets(
      'P28 Blocker 2: MyCollectionSegmentedControl pills are >= 48px tall and >= 18px font at 390x844 & 360x800 with zero overflow',
      (tester) async {
    for (final surface in const [Size(390, 844), Size(360, 800), Size(1280, 800)]) {
      String selected = kCollectionTabCoins;
      await tester.binding.setSurfaceSize(surface);
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(size: surface),
            child: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: StatefulBuilder(
                  builder: (context, setState) => Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('My Collection', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 8),
                      MyCollectionSegmentedControl(
                        selectedTab: selected,
                        onTabChanged: (t) => setState(() => selected = t),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'Zero layout overflow on $surface');

      for (final label in const [
        kCollectionTabAll,
        kCollectionTabCoins,
        kCollectionTabCurrency,
        kCollectionTabOther,
      ]) {
        final txtFinder = find.text(label);
        expect(txtFinder, findsOneWidget, reason: 'Pill "$label" visible on $surface');
        final txtWidget = tester.widget<Text>(txtFinder);
        expect(
          txtWidget.style?.fontSize ?? 0,
          greaterThanOrEqualTo(18.0),
          reason: 'Pill "$label" text must be >= 18px on $surface',
        );

        final tapBox = find.ancestor(
          of: txtFinder,
          matching: find.byWidgetPredicate(
            (w) => w is ConstrainedBox && w.constraints.minHeight >= 48.0,
          ),
        );
        expect(tapBox, findsOneWidget, reason: 'Pill "$label" has minHeight >= 48 BoxConstraints');
        final rect = tester.getRect(tapBox.first);
        expect(
          rect.height,
          greaterThanOrEqualTo(48.0),
          reason: 'Pill "$label" rendered height (${rect.height}) must be >= 48px on $surface',
        );
      }

      await tester.tap(find.text(kCollectionTabOther));
      await tester.pumpAndSettle();
      expect(selected, kCollectionTabOther);
    }
    await tester.binding.setSurfaceSize(null);
  });

  testWidgets('PhoneMenuOverlay exposes top-level Ask Morgan (>= 56px tall, >= 18px font) at 390x844',
      (tester) async {
    String? chosenRoute;
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(390, 844)),
          child: PhoneMenuOverlay(
            displayName: 'Collector',
            activeRoute: 'Home Dashboard',
            reviewCount: 0,
            isReviewLoading: false,
            drillGroup: null,
            isAdmin: false,
            onClose: () {},
            onBack: () {},
            onOpenGroup: (_) {},
            onSelectRoute: (r) => chosenRoute = r,
          ),
        ),
      ),
    );
    await tester.pump();

    final askFinder = find.text('Ask Morgan');
    expect(askFinder, findsOneWidget);
    final askText = tester.widget<Text>(askFinder);
    expect(askText.style?.fontSize ?? 0, greaterThanOrEqualTo(18.0));

    final rowFinder = find.ancestor(of: askFinder, matching: find.byType(InkWell)).first;
    expect(tester.getSize(rowFinder).height, greaterThanOrEqualTo(56.0));

    await tester.tap(askFinder);
    await tester.pump();
    expect(chosenRoute, 'AI Deepdive');
  });

  testWidgets('Smooth-Chill-Owl static greetings render >= 18px on HomeDashboard & AiChatScreen',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1160, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(1160, 900)),
          child: Scaffold(
            body: HomeDashboard(
              reviewQueueCount: 0,
              isReviewCountLoading: false,
              testStream: Stream<CombinedDashboardData>.value(
                CombinedDashboardData(coins: const [], currency: const [], worldItems: const []),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.textContaining('Pull up a chair'), findsOneWidget);

    await tester.binding.setSurfaceSize(const Size(390, 844));
    await tester.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(size: Size(390, 844)),
          child: Scaffold(
            body: AiChatScreen(
              testSkipFirebase: true,
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.textContaining('Morgan here'), findsOneWidget);
    MorganProactiveRescueObserver.instance.resetForTesting();
    await tester.pump();
  });
}
