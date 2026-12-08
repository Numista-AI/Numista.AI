import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:http/http.dart' as http;
import '../constants.dart';
import 'http_auth_client.dart';

class CheckoutLaunchResult {
  final bool ok;
  final int statusCode;
  final String? checkoutUrl;
  final String? errorCode;
  final String? message;

  const CheckoutLaunchResult({
    required this.ok,
    required this.statusCode,
    this.checkoutUrl,
    this.errorCode,
    this.message,
  });
}

class CustomerPortalResult {
  final bool opened;
  final bool hasBillingAccount;
  final String? portalUrl;
  final String? errorMessage;

  const CustomerPortalResult({
    required this.opened,
    required this.hasBillingAccount,
    this.portalUrl,
    this.errorMessage,
  });
}

class SubscriptionStatusSnapshot {
  final String stripeTier;
  final String subscriptionStatus;
  final bool foundingBeta;
  final bool unlimited;
  final bool estateAccess;
  final bool lifetimeFamilyEstate;
  final bool hasBillingAccount;
  final int? coinLimit;

  const SubscriptionStatusSnapshot({
    required this.stripeTier,
    this.subscriptionStatus = 'active',
    this.foundingBeta = false,
    this.unlimited = false,
    this.estateAccess = false,
    this.lifetimeFamilyEstate = false,
    this.hasBillingAccount = false,
    this.coinLimit,
  });

  static const Set<String> recurringPaidTiers = {'pro', 'numismatist', 'dealer', 'estate'};

  String get normalizedTier => stripeTier.trim().toLowerCase();

  bool get isFoundingBeta => foundingBeta || normalizedTier == 'founding_beta';

  bool get hasPaidSubscription =>
      normalizedTier != 'free' &&
      normalizedTier != 'founding_beta' &&
      (subscriptionStatus == 'active' ||
          subscriptionStatus == 'trialing' ||
          subscriptionStatus == 'past_due');

  /// True only when the user holds an active recurring Stripe plan
  /// (Copper, Silver, Platinum, or Gold). Excludes legacy non-Stripe tiers
  /// such as 'sovereign' and one-time Lifetime.
  bool get hasActiveRecurringSubscription =>
      recurringPaidTiers.contains(normalizedTier) &&
      (subscriptionStatus == 'active' ||
          subscriptionStatus == 'trialing' ||
          subscriptionStatus == 'past_due');

  String get planDisplayName {
    if (lifetimeFamilyEstate) return 'Lifetime Family Estate';
    switch (normalizedTier) {
      case 'pro':
        return 'Copper';
      case 'numismatist':
        return 'Silver';
      case 'dealer':
        return 'Platinum';
      case 'estate':
        return 'Gold';
      default:
        return isFoundingBeta ? 'Founding Beta' : 'Starter';
    }
  }

  String get planLimitsSummary {
    if (lifetimeFamilyEstate || isFoundingBeta) {
      return 'Unlimited items · Legal Estate Suite';
    }
    switch (normalizedTier) {
      case 'pro':
        return 'Up to 100 items · 25 AI deep dives/day · 15 invoice scans/day';
      case 'numismatist':
        return 'Up to 249 items · 50 AI deep dives/day · 30 invoice scans/day';
      case 'dealer':
        return 'Up to 500 items · 100 AI deep dives/day · 50 invoice scans/day';
      case 'estate':
        return 'Unlimited items · 500 AI deep dives/day · 250 invoice scans/day';
      default:
        return 'Free — up to 10 items · 3 AI deep dives/day · 1 invoice scan/day';
    }
  }
}

class StripeService {
  static const String _baseUrl = kApiBaseUrl;

  /// Launches Stripe Checkout for Copper ($3.99/mo, $39.99/yr), Silver ($7.99/mo, $79.99/yr),
  /// Platinum ($9.99/mo, $99/yr), Gold ($15.99/mo, $150/yr), or Lifetime Family Estate ($500 one-time).
  /// Sends the Firebase Bearer token — the server reads user identity from the token.
  static Future<CheckoutLaunchResult> startCheckout({
    required String tier,
    String interval = 'month',
    String? promoCode,
    http.Client? client,
  }) async {
    try {
      final cleanPromo = (promoCode ?? '').trim();
      final payload = <String, dynamic>{
        'tier': tier,
        'interval': interval,
        if (cleanPromo.isNotEmpty) 'promo_code': cleanPromo,
      };
      final response = await HttpAuthClient.post(
        Uri.parse('$_baseUrl/api/stripe/create-checkout-session'),
        client: client,
        body: jsonEncode(payload),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final urlString = data is Map ? data['checkout_url'] as String? : null;
        if (urlString != null && urlString.isNotEmpty) {
          final uri = Uri.parse(urlString);
          if (await canLaunchUrl(uri)) {
            await launchUrl(uri, mode: LaunchMode.externalApplication);
            return CheckoutLaunchResult(
              ok: true,
              statusCode: 200,
              checkoutUrl: urlString,
            );
          }
        }
        return CheckoutLaunchResult(
          ok: false,
          statusCode: 200,
          checkoutUrl: urlString,
          message: 'Unable to open Stripe Checkout.',
        );
      }

      String? errorCode;
      String? msg;
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map) {
          final detail = decoded['detail'];
          if (detail is Map) {
            errorCode = detail['error']?.toString();
            msg = detail['message']?.toString();
          } else if (detail != null) {
            msg = detail.toString();
          }
        }
      } catch (_) {}

      if (response.statusCode == 502) {
        msg = 'Checkout is not active yet.';
      } else if (msg == null || msg.isEmpty) {
        switch (errorCode) {
          case 'already_subscribed':
            msg = 'You already have a plan. To change it, cancel in Manage Billing; you can choose a new plan when the current period ends.';
            break;
          case 'already_lifetime':
            msg = 'You already own Lifetime Family Estate.';
            break;
          case 'promo_not_active':
            msg = 'This promo code is not active right now.';
            break;
          case 'promo_not_applicable_to_lifetime':
            msg = 'This promo code does not apply to Lifetime Family Estate.';
            break;
          case 'promo_invalid':
            msg = 'Invalid promo code.';
            break;
          case 'sign_in_required':
            msg = 'Please sign in to subscribe.';
            break;
          default:
            msg = 'Unable to start checkout (status ${response.statusCode}).';
        }
      }

      return CheckoutLaunchResult(
        ok: false,
        statusCode: response.statusCode,
        errorCode: errorCode,
        message: msg,
      );
    } catch (e) {
      debugPrint('[StripeService] Checkout session failed: $e');
      return const CheckoutLaunchResult(
        ok: false,
        statusCode: 0,
        message: 'Network error starting checkout. Please try again.',
      );
    }
  }

  static Future<bool> launchCheckoutSession({
    String? userEmail,
    required String tier,
    String interval = 'month',
    String? promoCode,
    http.Client? client,
  }) async {
    final res = await startCheckout(
      tier: tier,
      interval: interval,
      promoCode: promoCode,
      client: client,
    );
    return res.ok;
  }

  /// Queries current tier & entitlements via authenticated backend endpoint.
  static Future<SubscriptionStatusSnapshot?> fetchSubscriptionStatus({
    required String uid,
    http.Client? client,
  }) async {
    final id = uid.trim();
    if (id.isEmpty) return null;
    try {
      final response = await HttpAuthClient.get(
        Uri.parse('$_baseUrl/api/stripe/subscription-status')
            .replace(queryParameters: {'uid': id}),
        client: client,
      );
      if (response.statusCode != 200) return null;
      final data = jsonDecode(response.body);
      if (data is! Map) return null;
      final rawLimit = data['coin_limit'];
      final stripeTier = (data['stripe_tier'] ?? 'free').toString();
      return SubscriptionStatusSnapshot(
        stripeTier: stripeTier,
        subscriptionStatus: (data['subscription_status'] ?? 'active').toString(),
        foundingBeta: data['founding_beta'] == true || stripeTier == 'founding_beta',
        unlimited: data['unlimited'] == true,
        estateAccess: data['estate_access'] == true,
        lifetimeFamilyEstate: data['lifetime_family_estate'] == true,
        hasBillingAccount: data['has_billing_account'] == true,
        coinLimit: rawLimit is num ? rawLimit.toInt() : null,
      );
    } catch (e) {
      debugPrint('[StripeService] Subscription status check failed: $e');
      return null;
    }
  }

  /// Opens the Stripe Customer Portal and returns structured status distinguishing
  /// expected `no_billing_account` (HTTP 200 has_billing_account=false or legacy 404)
  /// from real server/network errors (403/502/exception).
  static Future<CustomerPortalResult> openCustomerPortal({http.Client? client}) async {
    try {
      final response = await HttpAuthClient.post(
        Uri.parse('$_baseUrl/api/stripe/create-customer-portal'),
        client: client,
      );

      Map<String, dynamic>? decoded;
      try {
        final raw = jsonDecode(response.body);
        if (raw is Map) {
          decoded = Map<String, dynamic>.from(raw);
        }
      } catch (_) {}

      if (response.statusCode == 200 && decoded != null) {
        if (decoded['has_billing_account'] == false ||
            decoded['status'] == 'no_billing_account') {
          return CustomerPortalResult(
            opened: false,
            hasBillingAccount: false,
            errorMessage: decoded['message']?.toString() ??
                "You don't have a billing account yet. Choose a plan to start a subscription.",
          );
        }
        final urlString = decoded['portal_url'] as String?;
        if (urlString != null && urlString.isNotEmpty) {
          final uri = Uri.parse(urlString);
          if (await canLaunchUrl(uri)) {
            await launchUrl(uri, mode: LaunchMode.externalApplication);
            return CustomerPortalResult(
              opened: true,
              hasBillingAccount: true,
              portalUrl: urlString,
            );
          }
          return CustomerPortalResult(
            opened: false,
            hasBillingAccount: true,
            portalUrl: urlString,
            errorMessage: 'Unable to open Stripe billing portal in this browser.',
          );
        }
      }

      if (response.statusCode == 404) {
        final detail = decoded?['detail'];
        final errCode = detail is Map ? detail['error']?.toString() : null;
        if (errCode == null || errCode == 'no_billing_account') {
          return const CustomerPortalResult(
            opened: false,
            hasBillingAccount: false,
            errorMessage:
                "You don't have a billing account yet. Choose a plan to start a subscription.",
          );
        }
      }

      return const CustomerPortalResult(
        opened: false,
        hasBillingAccount: true,
        errorMessage: 'Unable to open Stripe billing portal right now. Please try again.',
      );
    } catch (e) {
      debugPrint('[StripeService] Customer Portal launch failed: $e');
      return const CustomerPortalResult(
        opened: false,
        hasBillingAccount: true,
        errorMessage: 'Unable to reach Stripe billing portal right now. Please try again.',
      );
    }
  }

  /// Launches Stripe Customer Portal for self-serve payment method and subscription management.
  /// Thin compatibility wrapper around [openCustomerPortal].
  static Future<bool> launchCustomerPortal({http.Client? client}) async {
    final res = await openCustomerPortal(client: client);
    return res.opened;
  }

  /// NET-827 v2.0.6: asks the server whether this signed-in account may open Estate.
  /// The server decides (Lifetime, AI-QC, Founding Beta from the Firebase Auth sign-up date
  /// or the server-set beta flag, staff allowlist). Fails closed: an empty uid sends nothing,
  /// and any error, non-200 reply, or missing / non-boolean `estate_access` returns false.
  static Future<bool> fetchEstateAccess({
    required String uid,
    http.Client? client,
  }) async {
    final id = uid.trim();
    if (id.isEmpty) return false;
    try {
      final response = await HttpAuthClient.get(
        Uri.parse('$_baseUrl/api/stripe/subscription-status')
            .replace(queryParameters: {'uid': id}),
        client: client,
      );
      if (response.statusCode != 200) return false;
      final data = jsonDecode(response.body);
      return data is Map && data['estate_access'] == true;
    } catch (e) {
      debugPrint('[StripeService] Estate access check failed: $e');
      return false;
    }
  }
}
