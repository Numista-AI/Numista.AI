import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:numista_ai/screens/add_coins_hub.dart';
import 'package:numista_ai/screens/ai_chat_screen.dart';
import 'package:numista_ai/screens/base_layout.dart';
import 'package:numista_ai/screens/review_hub_screen.dart';
import 'package:numista_ai/screens/welcome_screen.dart';
import 'package:numista_ai/services/morgan_proactive_rescue_observer.dart';
import 'package:numista_ai/services/morgan_screen_state_registry.dart';
import 'package:numista_ai/services/morgan_test_harness.dart';
import 'package:numista_ai/utils/web_history_helper.dart';
import 'package:numista_ai/widgets/morgan_greeter.dart';
import 'package:numista_ai/widgets/morgan_settings_panel.dart';

Future<void> _settle(WidgetTester tester, {int ticks = 8}) async {
  for (var i = 0; i < ticks; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({
      'morgan_setup_done_global': true,
      'morgan_guest_preferred_name': 'Collector',
    });
    WelcomeScreen.pendingRoute = null;
    WelcomeScreen.pendingTabName = null;
    WelcomeScreen.pendingShowChooser = false;
    MorganGreeter.lastActionFromChooser = false;
    AppHistoryHelper.testHistoryRecorder = null;
    MorganSettingsService.instance.resetForTesting();
    MorganScreenStateRegistry.instance.resetForTesting();
    MorganProactiveRescueObserver.instance.resetForTesting();
    MorganTestHarness.debugEnabledOverride = null;
  });

  tearDown(() {
    AppHistoryHelper.testHistoryRecorder = null;
    MorganProactiveRescueObserver.instance.resetForTesting();
    MorganScreenStateRegistry.instance.resetForTesting();
    MorganSettingsService.instance.resetForTesting();
  });

  group('(a) Back Navigation & Home Toast Guard (D1)', () {
    test('AppHistoryHelper builds deterministic stacks and guards Home toast strictly', () {
      expect(
        AppHistoryHelper.buildInitialRouteHistory('Add New Coins', fromChooser: true),
        ['Home Dashboard', 'Add to Collection', 'Add New Coins'],
      );
      expect(
        AppHistoryHelper.buildInitialRouteHistory('Add New Coins', fromChooser: false),
        ['Home Dashboard', 'Add New Coins'],
      );
      expect(
        AppHistoryHelper.shouldShowHomeExitToast(
          activeRoute: 'Add New Coins',
          historyLength: 1,
        ),
        isFalse,
      );
      expect(
        AppHistoryHelper.shouldShowHomeExitToast(
          activeRoute: 'Home Dashboard',
          historyLength: 1,
          inChooser: true,
        ),
        isFalse,
      );
      expect(
        AppHistoryHelper.shouldShowHomeExitToast(
          activeRoute: 'Home Dashboard',
          historyLength: 1,
        ),
        isTrue,
      );
    });

    testWidgets('BaseLayout Back walks Add New Coins -> Add to Collection -> Home without false Home toast', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final recordedUrls = <String>[];
      AppHistoryHelper.testHistoryRecorder = (url, replace) => recordedUrls.add(url);

      WelcomeScreen.pendingRoute = 'Add New Coins';
      MorganGreeter.lastActionFromChooser = true;

      await tester.pumpWidget(
        MaterialApp(
          home: BaseLayout(
            isDemoMode: true,
            testSkipFirebase: true,
            testRouteBuilder: (route, _, _) => Center(child: Text('SCREEN:$route')),
          ),
        ),
      );
      await _settle(tester);

      expect(find.text('SCREEN:Add New Coins'), findsOneWidget);
      expect(find.textContaining("You're on the Home screen"), findsNothing);

      // 1st Back: Add New Coins -> Add to Collection (chooser)
      await tester.binding.handlePopRoute();
      await _settle(tester);
      expect(find.text('SCREEN:Add to Collection'), findsOneWidget);
      expect(find.textContaining("You're on the Home screen"), findsNothing);

      // 2nd Back: Add to Collection -> Home Dashboard
      await tester.binding.handlePopRoute();
      await _settle(tester);
      expect(find.text('SCREEN:Home Dashboard'), findsOneWidget);
      expect(find.textContaining("You're on the Home screen"), findsNothing);

      // 3rd Back on Home Dashboard -> shows Home exit hint
      await tester.binding.handlePopRoute();
      await _settle(tester);
      expect(find.textContaining("You're on the Home screen"), findsOneWidget);
      expect(recordedUrls, contains('/?view=add_chooser'));

      MorganProactiveRescueObserver.instance.resetForTesting();
      await tester.pump(const Duration(milliseconds: 350));
    });

    testWidgets('MorganGreeter chooser Back returns to main menu', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          home: MorganGreeter(
            isFirstVisit: false,
            initialShowSubMenu: true,
            onAction: (_, _) {},
          ),
        ),
      );
      await _settle(tester, ticks: 14);

      expect(find.text('Add to Collection'), findsOneWidget);
      await tester.tap(find.byTooltip('Back to main menu'));
      await _settle(tester, ticks: 14);
      expect(find.text('Add coins, notes, or medals'), findsOneWidget);
    });
  });

  group('(b) Chooser Direct Routing & Single Upload Card (D2, D3)', () {
    test('buildAddCoinsHtmlPath encodes mode and from query parameters cleanly', () {
      final invPath = buildAddCoinsHtmlPath(
        '',
        apiBase: 'https://numista-backend-568985927038.us-central1.run.app',
        mode: 'invoice',
        from: 'chooser',
      );
      expect(invPath, '/add_coins.html?mode=invoice&from=chooser');

      final csvPath = buildAddCoinsHtmlPath(
        '',
        apiBase: 'https://numista-backend-568985927038.us-central1.run.app',
        mode: 'spreadsheet',
        from: 'chooser',
      );
      expect(csvPath, '/add_coins.html?mode=spreadsheet&from=chooser');
    });

    testWidgets('Receipt or Invoice Scan and Upload Spreadsheet or CSV launch focused URLs in 1 click', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final launched = <Uri>[];
      await tester.pumpWidget(
        MaterialApp(
          home: MorganGreeter(
            isFirstVisit: false,
            initialShowSubMenu: true,
            onAction: (_, _) {},
            testLaunchUrl: (uri) async => launched.add(uri),
          ),
        ),
      );
      await _settle(tester, ticks: 14);

      await tester.tap(find.text('Receipt or Invoice Scan'));
      await _settle(tester);
      expect(launched.length, 1);
      expect(launched.last.path, '/add_coins.html');
      expect(launched.last.queryParameters['mode'], 'invoice');
      expect(launched.last.queryParameters['from'], 'chooser');

      await tester.tap(find.text('Upload Spreadsheet or CSV'));
      await _settle(tester);
      expect(launched.length, 2);
      expect(launched.last.queryParameters['mode'], 'spreadsheet');
      expect(launched.last.queryParameters['from'], 'chooser');
    });
  });

  group('(f) Non-Blocking Morgan Co-Pilot UX (D7)', () {
    test('Undecided users default silently to Text-Only Mode on load()', () async {
      SharedPreferences.setMockInitialValues({});
      final svc = MorganSettingsService.instance;
      svc.resetForTesting();
      await svc.load();
      expect(svc.consentDecided, isFalse);
      expect(svc.allowVisionRescue, isFalse);
      expect(svc.allowVoiceMic, isFalse);
      expect(MorganScreenStateRegistry.instance.visionConsentAccepted, isFalse);
    });

    testWidgets('Ask Morgan and Review Hub never pop blocking How Morgan Helps You AlertDialog', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      WelcomeScreen.pendingRoute = 'Review Hub';
      await tester.pumpWidget(
        MaterialApp(
          home: BaseLayout(
            isDemoMode: true,
            testSkipFirebase: true,
            testPopoutBuilder: (q, onClose) => const SizedBox(width: 380, child: Text('Morgan Panel')),
            testRouteBuilder: (route, _, _) => Center(child: Text('ROUTE:$route')),
          ),
        ),
      );
      await _settle(tester);

      expect(find.text('ROUTE:Review Hub'), findsOneWidget);
      await tester.tap(find.text('Ask Morgan').first);
      await _settle(tester);
      expect(find.text('🦉 How Morgan Helps You'), findsNothing);
      expect(find.text('Morgan Panel'), findsOneWidget);

      // Dismissible inline banner inside AiChatScreen
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AiChatScreen(testSkipFirebase: true),
          ),
        ),
      );
      await _settle(tester);
      expect(find.byKey(const Key('morgan_copilot_optin_banner')), findsOneWidget);
      await tester.tap(find.byTooltip('Keep Text-Only Mode'));
      await _settle(tester);
      expect(find.byKey(const Key('morgan_copilot_optin_banner')), findsNothing);

      MorganProactiveRescueObserver.instance.resetForTesting();
      await tester.pump(const Duration(milliseconds: 350));
    });
  });

  group('(g), (h), (i), (k), D12 ReviewHubScreen R2 Card & Gates', () {
    final redacted26RgOrder2 = <String, dynamic>{
      'id': 'doc_usm25258130',
      'status': 'pending',
      'Year': '2026',
      'Mint Mark': 'S',
      'Denomination': 'Set',
      'Program/Series': 'US Mint Annual Proof Sets',
      'Theme/Subject': '2026 Semiquincentennial (250th Anniversary) 10-Coin Proof Set',
      'Condition': 'Ungraded (OGP)',
      'Strike Type': 'Proof',
      'Metal Content': 'Mixed Clad (Cupronickel / Copper-Plated Zinc / Manganese-Brass)',
      'Cost': 107.00,
      'Purchase Cost': 107.00,
      'unit_cost_cents': 10700,
      'line_total_cents': 21400,
      'Quantity': 2,
      'allocated_fees': 9.95,
      'allocated_fee_scope': 'order_line',
      'retailer_website': 'United States Mint',
      'retailer_invoice_num': 'USM25258130',
      'retailer_item_num': '26RG',
      'purchase_date': '2026-11-18',
      'Original Description from source': '26RG 2026 Semiquincentennial Clad Proof Set',
      'source_label': 'US Mint Invoice',
      'confidence_score': 1.0,
      'math_check_passed': true,
      'review_needed': false,
    };

    final missingSourceAndCustomStorage = <String, dynamic>{
      'id': 'doc_no_source',
      'status': 'pending',
      'Year': '1964',
      'Mint Mark': '',
      'mint_mark_verified_none': true,
      'Denomination': 'Half Dollar',
      'Program/Series': 'Kennedy Half Dollars',
      'Theme/Subject': 'Kennedy Half Dollar (Silver)',
      'Condition': 'AU-58',
      'Strike Type': 'Business',
      'Cost': 12.00,
      'unit_cost_cents': 1200,
      'line_total_cents': 1200,
      'Quantity': 1,
      'Storage Location': 'Safe Box 1',
      'confidence_score': 1.0,
      'math_check_passed': true,
      'review_needed': false,
    };

    testWidgets('renders single storage control, US Mint source (zero N/A), labeled Edit, and Order Fee/ea', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          home: ReviewHubScreen(
            testReviewDocs: [redacted26RgOrder2, missingSourceAndCustomStorage],
          ),
        ),
      );
      await _settle(tester);

      // (g) Single storage control under Date, zero duplicate title-row Storage pill
      expect(find.byKey(const Key('review_card_storage_control')), findsNWidgets(2));
      expect(find.text('Click here to enter storage location'), findsOneWidget);
      expect(find.text('Safe Box 1 (click to edit)'), findsOneWidget);
      expect(find.text('📍 Safe Box 1'), findsNothing);

      // (h) Source Label shown cleanly; never "N/A"
      expect(find.textContaining('US Mint Invoice'), findsOneWidget);
      expect(find.textContaining('Source Desc: "N/A"'), findsNothing);

      // D12 Order Fee ($/ea) on QTY > 1
      expect(find.text('Order Fee'), findsOneWidget);
      expect(find.text('\$9.95 (\$4.98/ea)'), findsOneWidget);

      // (i) Visibly labeled Edit button opens Edit Coin dialog with Order Fee breakdown
      final editBtns = find.byKey(const Key('review_card_edit_btn'));
      expect(editBtns, findsNWidgets(2));
      expect(find.text('Edit'), findsNWidgets(2));
      await tester.tap(editBtns.first);
      await _settle(tester);
      expect(find.text('Edit Coin'), findsOneWidget);
      expect(find.textContaining('Order Fee: \$9.95 (\$4.98/ea)'), findsOneWidget);

      MorganProactiveRescueObserver.instance.resetForTesting();
      await tester.pump(const Duration(milliseconds: 350));
    });

    testWidgets('(k) Confidence & Data-Quality Gate blocks 100% badge and Add All button on defects', (tester) async {
      final missingMintMark = Map<String, dynamic>.from(redacted26RgOrder2)
        ..['id'] = 'bad_mm'
        ..['Mint Mark'] = ''
        ..remove('mint_mark_verified_none');
      final dupSeriesTheme = Map<String, dynamic>.from(redacted26RgOrder2)
        ..['id'] = 'bad_dup'
        ..['Program/Series'] = 'Semiquincentennial Proof Set 2'
        ..['Theme/Subject'] = 'Semiquincentennial Proof Set';
      final copiedCondStrike = Map<String, dynamic>.from(redacted26RgOrder2)
        ..['id'] = 'bad_cond'
        ..['Condition'] = 'Proof'
        ..['Strike Type'] = 'Proof';
      final nullConfidence = Map<String, dynamic>.from(redacted26RgOrder2)
        ..['id'] = 'bad_null_conf'
        ..remove('confidence_score');

      expect(ReviewHubScreen.isHighConfidenceItem(redacted26RgOrder2), isTrue);
      expect(ReviewHubScreen.isHighConfidenceItem(missingSourceAndCustomStorage), isTrue);
      expect(ReviewHubScreen.isHighConfidenceItem(missingMintMark), isFalse);
      expect(ReviewHubScreen.isHighConfidenceItem(dupSeriesTheme), isFalse);
      expect(ReviewHubScreen.isHighConfidenceItem(copiedCondStrike), isFalse);
      expect(ReviewHubScreen.isHighConfidenceItem(nullConfidence), isFalse);

      await tester.binding.setSurfaceSize(const Size(1280, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          home: ReviewHubScreen(
            testReviewDocs: [missingMintMark, dupSeriesTheme, copiedCondStrike, nullConfidence],
          ),
        ),
      );
      await _settle(tester);

      expect(find.textContaining('Add All with 100% AI Confidence'), findsNothing);
      expect(find.text('Conf: 100%'), findsNothing);
      expect(find.text('Needs review'), findsNWidgets(4));

      MorganProactiveRescueObserver.instance.resetForTesting();
      await tester.pump(const Duration(milliseconds: 350));
    });
  });
}
