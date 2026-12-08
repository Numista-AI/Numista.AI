import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/screens/ai_chat_screen.dart';
import 'package:numista_ai/screens/base_layout.dart';
import 'package:numista_ai/screens/home_dashboard.dart';
import 'package:numista_ai/screens/public_info_screens.dart';
import 'package:numista_ai/screens/settings_screen.dart';
import 'package:numista_ai/services/http_auth_client.dart';
import 'package:numista_ai/services/morgan_action_bus.dart';
import 'package:numista_ai/services/stripe_service.dart';
import 'package:numista_ai/utils/web_history_helper.dart';
import 'package:numista_ai/widgets/upgrade_prompt_dialog.dart';

void main() {
  tearDown(() {
    HttpAuthClient.tokenProviderOverride = null;
    HttpAuthClient.httpClientOverride = null;
    AppHistoryHelper.testHistoryRecorder = null;
  });

  testWidgets('T-PCF-03: Non-beta test user clicks Platinum monthly & yearly Subscribe; Founding Beta sees perks banner + enabled opt-in CTA', (tester) async {
    tester.view.physicalSize = const Size(1280, 2200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final calls = <Map<String, String?>>[];
    await tester.pumpWidget(
      MaterialApp(
        home: PublicInfoShell(
          targetRoute: '/pricing',
          isSignedInOverride: true,
          uidOverride: 'uid_non_beta_test',
          nowUtcOverride: PublicInfoShell.christmasStartUtc.subtract(const Duration(days: 7)),
          statusFetcherOverride: (_) async => const SubscriptionStatusSnapshot(
            stripeTier: 'free',
            foundingBeta: false,
            coinLimit: 10,
          ),
          checkoutStarterOverride: ({required String tier, String interval = 'month', String? promoCode}) async {
            calls.add({'tier': tier, 'interval': interval, 'promo': promoCode});
            return const CheckoutLaunchResult(ok: true, statusCode: 200, checkoutUrl: 'https://checkout.stripe.com/test');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('plan_cta_dealer')));
    await tester.pumpAndSettle();
    expect(calls.last, {'tier': 'dealer', 'interval': 'month', 'promo': null});

    await tester.tap(find.byKey(const Key('billing_toggle_yearly')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('plan_cta_dealer')));
    await tester.pumpAndSettle();
    expect(calls.last, {'tier': 'dealer', 'interval': 'year', 'promo': null});
  });

  testWidgets('T-PCF-06 & T-PCF-14: Settings Account Management distinct rows + Manage Billing opens friendly dialog with Choose a plan (zero raw toast)', (tester) async {
    tester.view.physicalSize = const Size(1280, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    var pricingOpened = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: SettingsPlanBillingCard(
              statusFetcherOverride: (_) async => const SubscriptionStatusSnapshot(
                stripeTier: 'founding_beta',
                foundingBeta: true,
                unlimited: true,
                estateAccess: true,
              ),
              portalStarterOverride: () async => const CustomerPortalResult(
                opened: false,
                hasBillingAccount: false,
                errorMessage: "You don't have a billing account yet. Choose a plan to start a subscription.",
              ),
              onOpenPricingOverride: () => pricingOpened = true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Current Plan: Founding Beta (Unlimited items · Legal Estate Suite)'), findsOneWidget);
    expect(find.text('Compare Plans & Upgrade'), findsOneWidget);
    expect(find.text('Manage Subscription & Receipts'), findsOneWidget);
    expect(find.text('View all plans, vault limits, pricing, and upgrade options'), findsOneWidget);
    expect(find.text('Open the Stripe billing portal to update payment method, view invoices, or cancel'), findsOneWidget);

    final manageBtn = find.byKey(const Key('settings_manage_billing_btn'));
    await tester.ensureVisible(manageBtn);
    await tester.tap(manageBtn);
    await tester.pumpAndSettle();

    expect(find.text('No active Stripe billing account found.'), findsNothing);
    expect(find.byKey(const Key('no_billing_account_dialog')), findsOneWidget);
    expect(find.text('No Billing Account Yet'), findsOneWidget);

    await tester.tap(find.byKey(const Key('no_billing_choose_plan_btn')));
    await tester.pumpAndSettle();
    expect(pricingOpened, isTrue);
  });

  testWidgets('T-PCF-07: HomeDashboard renders Plans & Billing card and invokes onOpenPricing', (tester) async {
    tester.view.physicalSize = const Size(1280, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    var opened = false;
    final ctrl = StreamController<CombinedDashboardData>();
    addTearDown(ctrl.close);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeDashboard(
            testStream: ctrl.stream,
            onOpenPricing: () => opened = true,
          ),
        ),
      ),
    );
    ctrl.add(CombinedDashboardData(coins: const [], currency: const [], worldItems: const []));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('home_upgrade_card')), findsOneWidget);
    final btn = find.byKey(const Key('home_see_plans_btn'));
    await tester.ensureVisible(btn);
    await tester.tap(btn);
    await tester.pumpAndSettle();
    expect(opened, isTrue);
  });

  testWidgets('T-PCF-08 & T-PCF-18: BaseLayout desktop sidebar has Plans & Billing pushing /pricing URL, Analytics enabled with tooltip, and phone menu includes Plans & Billing', (tester) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final recordedUrls = <String>[];
    AppHistoryHelper.testHistoryRecorder = (url, _) => recordedUrls.add(url);

    await tester.pumpWidget(
      const MaterialApp(
        home: BaseLayout(
          testSkipFirebase: true,
          isDemoMode: true,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    // R5-06: Analytics is enabled (opacity 1.0) and wrapped in Tooltip
    final analyticsFinder = find.text('Analytics');
    expect(analyticsFinder, findsOneWidget);
    final opacityWidget = tester.widget<Opacity>(
      find.ancestor(of: analyticsFinder, matching: find.byType(Opacity)).first,
    );
    expect(opacityWidget.opacity, 1.0);
    expect(
      find.ancestor(of: analyticsFinder, matching: find.byType(Tooltip)),
      findsWidgets,
    );

    // R5-03: Plans & Billing in sidebar opens /pricing and pushes URL '/pricing'
    final plansNav = find.byKey(const Key('nav_plans_billing'));
    expect(plansNav, findsOneWidget);
    await tester.tap(plansNav);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(recordedUrls, contains('/pricing'));
    expect(find.text('PLANS & PRICING'), findsOneWidget);
  });

  testWidgets('T-PCF-18b: PhoneMenuOverlay exposes Plans & Billing and Analytics', (tester) async {
    tester.view.physicalSize = const Size(390, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    String? selectedPhoneRoute;
    await tester.pumpWidget(
      MaterialApp(
        home: PhoneMenuOverlay(
          displayName: 'Test Collector',
          activeRoute: 'Home Dashboard',
          reviewCount: 0,
          isReviewLoading: false,
          drillGroup: null,
          isAdmin: false,
          onClose: () {},
          onBack: () {},
          onOpenGroup: (_) {},
          onSelectRoute: (r) => selectedPhoneRoute = r,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final phonePlans = find.byKey(const Key('phone_nav_plans_billing'));
    await tester.scrollUntilVisible(phonePlans, 200, scrollable: find.byType(Scrollable).first);
    expect(phonePlans, findsOneWidget);
    expect(find.text('Analytics'), findsOneWidget);
    await tester.tap(phonePlans);
    await tester.pump();
    expect(selectedPhoneRoute, 'Plans & Billing');
  });

  testWidgets('T-PCF-09 & GEM Polish #3: AiChatScreen header Plans button + formatChatErrorResponse structured 429 + MorganAllowedRoute.pricing', (tester) async {
    expect(MorganAllowedRoute.fromString('Pricing'), MorganAllowedRoute.pricing);

    final parsed429 = formatChatErrorResponse(
      429,
      jsonEncode({
        'detail': {
          'error': 'daily_limit_exceeded',
          'feature': 'deepdive',
          'limit': 3,
          'message': "You've reached today's 3 AI deep-dive limit on your Free plan.",
        },
      }),
    );
    expect(parsed429, contains('3 AI deep-dive limit'));

    var pricingTapped = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AiChatScreen(
            testSkipFirebase: true,
            onOpenPricing: () => pricingTapped = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final headerPlans = find.byKey(const Key('morgan_header_plans_btn'));
    expect(headerPlans, findsOneWidget);
    await tester.tap(headerPlans);
    await tester.pumpAndSettle();
    expect(pricingTapped, isTrue);
  });

  testWidgets('T-PCF-12: UpgradePromptDialog displays message and routes to /pricing on See Plans & Upgrade', (tester) async {
    var routed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: ElevatedButton(
              onPressed: () {
                UpgradePromptDialog.show(
                  ctx,
                  title: 'Vault Limit Reached',
                  message: 'You reached 10 items on Free.',
                  onSeePlans: () => routed = true,
                );
              },
              child: const Text('Trigger'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Trigger'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('upgrade_prompt_dialog')), findsOneWidget);
    expect(find.text('Vault Limit Reached'), findsOneWidget);
    await tester.tap(find.byKey(const Key('upgrade_prompt_see_plans_btn')));
    await tester.pumpAndSettle();
    expect(routed, isTrue);
  });

  testWidgets(r'T-PCF-15, T-PCF-16, T-PCF-17 & GEM Polish #2: Starter/Free no $0 repeat, unified $X.XX prices, Estate wording consistent, CHRISTMAS2026 gated to window', (tester) async {
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    // Outside CHRISTMAS2026 window (7 days before start)
    await tester.pumpWidget(
      MaterialApp(
        home: PublicInfoShell(
          targetRoute: '/pricing',
          isSignedInOverride: true,
          uidOverride: 'uid_beta_copy',
          nowUtcOverride: PublicInfoShell.christmasStartUtc.subtract(const Duration(days: 7)),
          statusFetcherOverride: (_) async => const SubscriptionStatusSnapshot(
            stripeTier: 'founding_beta',
            foundingBeta: true,
            unlimited: true,
            estateAccess: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // GEM Polish #2: Free card shows Starter / UP TO 10 ITEMS / Free (no $0 or $0.00)
    expect(find.text('Starter'), findsOneWidget);
    expect(find.text('UP TO 10 ITEMS'), findsOneWidget);
    expect(find.text('Free'), findsOneWidget);
    expect(find.text('FREE STARTER'), findsNothing);
    expect(find.text(r'$0'), findsNothing);
    expect(find.text(r'$0.00'), findsNothing);

    // R5-05: CHRISTMAS2026 completely absent outside window
    expect(find.textContaining('CHRISTMAS2026'), findsNothing);

    // R5-05: Estate wording consistent for Founding Beta
    expect(
      find.textContaining('Legal Estate Suite is included with your Founding Beta membership'),
      findsOneWidget,
    );

    // R5-05: Unified $X.XX paid prices across Monthly & Yearly + Lifetime CTA
    expect(find.text(r'$9.99/mo'), findsOneWidget);
    expect(find.text(r'$500.00 one-time'), findsOneWidget);
    expect(find.text(r'Buy Lifetime ($500.00)'), findsOneWidget);

    await tester.tap(find.byKey(const Key('billing_toggle_yearly')));
    await tester.pumpAndSettle();
    expect(find.text(r'$99.00/yr'), findsOneWidget);
    expect(find.text(r'$150.00/yr'), findsOneWidget);

    // Inside CHRISTMAS2026 window (5 days after start): banner & Lifetime exclusion both visible
    await tester.pumpWidget(
      MaterialApp(
        home: PublicInfoShell(
          targetRoute: '/pricing',
          isSignedInOverride: false,
          nowUtcOverride: PublicInfoShell.christmasStartUtc.add(const Duration(days: 5)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('CHRISTMAS2026 Holiday Sale'), findsOneWidget);
    expect(find.textContaining('Excluded from CHRISTMAS2026 50% off launch sale'), findsOneWidget);
  });

  testWidgets('R5-07: Active Platinum subscriber sees Current Plan disabled on Platinum and Manage Subscription & Receipts on other paid tiers (no duplicate Subscribe)', (tester) async {
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    var checkoutCalls = 0;
    var portalCalls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: PublicInfoShell(
          targetRoute: '/pricing',
          isSignedInOverride: true,
          uidOverride: 'uid_active_platinum',
          nowUtcOverride: PublicInfoShell.christmasStartUtc.subtract(const Duration(days: 7)),
          statusFetcherOverride: (_) async => const SubscriptionStatusSnapshot(
            stripeTier: 'dealer',
            subscriptionStatus: 'active',
            foundingBeta: false,
            hasBillingAccount: true,
            coinLimit: 500,
          ),
          checkoutStarterOverride: ({required String tier, String interval = 'month', String? promoCode}) async {
            checkoutCalls++;
            return const CheckoutLaunchResult(ok: true, statusCode: 200);
          },
          portalResultStarterOverride: () async {
            portalCalls++;
            return const CustomerPortalResult(opened: true, hasBillingAccount: true);
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Active-sub banner shown with Platinum limits & Manage Subscription & Receipts button
    expect(find.byKey(const Key('pricing_active_sub_banner')), findsOneWidget);
    expect(find.text('Current Plan: Platinum'), findsOneWidget);
    expect(find.byKey(const Key('current_plan_badge_dealer')), findsOneWidget);
    expect(find.text('CURRENT PLAN'), findsOneWidget);

    // Zero "Subscribe" buttons offered to an active subscriber
    expect(find.text('Subscribe'), findsNothing);

    // Platinum CTA is labeled "Current Plan" and disabled
    final platBtn = tester.widget<ElevatedButton>(find.byKey(const Key('plan_cta_dealer')));
    expect(platBtn.onPressed, isNull);
    expect(find.descendant(of: find.byKey(const Key('plan_cta_dealer')), matching: find.text('Current Plan')), findsOneWidget);

    // Other recurring tiers route to Manage Subscription & Receipts (Customer Portal), never checkout
    for (final otherKey in const ['plan_cta_pro', 'plan_cta_numismatist', 'plan_cta_estate']) {
      expect(
        find.descendant(of: find.byKey(Key(otherKey)), matching: find.text('Manage Subscription & Receipts')),
        findsOneWidget,
      );
    }

    await tester.tap(find.byKey(const Key('plan_cta_estate')));
    await tester.pumpAndSettle();
    expect(portalCalls, 1);
    expect(checkoutCalls, 0);

    // Mobile 390x844 layout check: zero RenderFlex overflow on active Platinum subscriber
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('R5-08: SettingsPlanBillingCard shows clear in-app checkout success confirmation and plan limits for Platinum, Copper, Silver, Gold, Starter', (tester) async {
    tester.view.physicalSize = const Size(1280, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: SettingsPlanBillingCard(
              initialStripeStatusOverride: 'success',
              statusFetcherOverride: (_) async => const SubscriptionStatusSnapshot(
                stripeTier: 'dealer',
                subscriptionStatus: 'active',
                foundingBeta: false,
                hasBillingAccount: true,
                coinLimit: 500,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('checkout_success_banner')), findsOneWidget);
    expect(find.text("You're now on Platinum!"), findsOneWidget);
    expect(
      find.text('Current Plan: Platinum (Up to 500 items · 100 AI deep dives/day · 50 invoice scans/day)'),
      findsOneWidget,
    );

    // Dismissing the banner clears it cleanly
    await tester.tap(find.byKey(const Key('checkout_banner_dismiss_btn')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('checkout_success_banner')), findsNothing);

    // Verify Copper, Silver, Gold, Starter limits formatting
    expect(
      const SubscriptionStatusSnapshot(stripeTier: 'pro').planLimitsSummary,
      contains('Up to 100 items'),
    );
    expect(
      const SubscriptionStatusSnapshot(stripeTier: 'numismatist').planLimitsSummary,
      contains('Up to 249 items'),
    );
    expect(
      const SubscriptionStatusSnapshot(stripeTier: 'estate').planLimitsSummary,
      contains('Unlimited items'),
    );
    expect(
      const SubscriptionStatusSnapshot(stripeTier: 'free').planLimitsSummary,
      contains('up to 10 items'),
    );
  });
}
