import 'dart:async';
import 'dart:convert';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../constants.dart';
import 'meta_measurement_stub.dart'
    if (dart.library.js_interop) 'meta_measurement_web.dart' as platform;

/// Path 4 Meta Ads signup measurement helper (Plan v2.6, Decisions 1, 3, 5, 6).
/// Stores `fbclid` and `utm_*` parameters in `sessionStorage` ONLY (never `localStorage`),
/// honors GPC hard override, calls POST /api/auth/complete-registration, and routes to
/// the dedicated completion page only when server returns `is_new_registration == true`,
/// `should_measure == true`, and a non-null 64-hex `measurement_nonce`.
class MetaMeasurementService {
  static const String kSessionFbclidKey = 'numista_fbclid';
  static const String kSessionUtmKey = 'numista_utm';
  static const String kPendingConsentKey = 'numista_pending_signup_consent';
  static const String kCompletionBaseHost = 'https://go.numista.ai';
  static const int kRedirectConsentTtlMs = 300000; // 5 minutes

  @visibleForTesting
  static bool? debugGpcOverride;

  static Future<void>? _postSignupInFlight;

  /// Guards post-signup async measurement so [AuthGate] waits for it before
  /// routing away from [LoginScreen] into [WelcomeScreen] / [BaseLayout].
  static Future<T> runWithSignupGate<T>(Future<T> Function() action) async {
    final completer = Completer<void>();
    final gateFuture = completer.future;
    _postSignupInFlight = gateFuture;
    try {
      return await action();
    } finally {
      if (!completer.isCompleted) {
        completer.complete();
      }
      if (identical(_postSignupInFlight, gateFuture)) {
        _postSignupInFlight = null;
      }
    }
  }

  /// Waits for any in-flight signup measurement call before routing into the app.
  static Future<void> waitForPendingPostSignup() async {
    final pending = _postSignupInFlight;
    if (pending == null) return;
    try {
      await pending;
    } catch (_) {
      // Fail-safe: never block app entry on measurement wait errors.
    }
  }

  static bool isGpcActive() {
    if (debugGpcOverride != null) return debugGpcOverride!;
    return platform.isPlatformGpcActive();
  }

  /// Captures `fbclid` and `utm_*` tags from [uri] into `sessionStorage` only.
  static void captureAdClickParams(Uri uri) {
    final fbclid = (uri.queryParameters['fbclid'] ?? '').trim();
    if (fbclid.isNotEmpty) {
      platform.writeSessionStorageItem(kSessionFbclidKey, fbclid);
    }

    final utms = <String, String>{};
    uri.queryParameters.forEach((key, value) {
      if (key.toLowerCase().startsWith('utm_') && value.trim().isNotEmpty) {
        utms[key] = value.trim();
      }
    });
    if (utms.isNotEmpty) {
      platform.writeSessionStorageItem(kSessionUtmKey, jsonEncode(utms));
    }
  }

  static String? getStoredFbclid() {
    final val = platform.readSessionStorageItem(kSessionFbclidKey)?.trim();
    return (val != null && val.isNotEmpty) ? val : null;
  }

  static Map<String, String> getStoredUtms() {
    final raw = platform.readSessionStorageItem(kSessionUtmKey);
    if (raw == null || raw.isEmpty) return const <String, String>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return decoded.map(
          (k, v) => MapEntry(k.toString(), v?.toString() ?? ''),
        );
      }
    } catch (_) {
      // Malformed sessionStorage value fails closed.
    }
    return const <String, String>{};
  }

  static bool hasAdLandingMarker() {
    if (getStoredFbclid() != null) return true;
    final utms = getStoredUtms();
    return utms.isNotEmpty;
  }

  /// Clears all temporary click/campaign identifiers from `sessionStorage`.
  static void clearAdClickParams() {
    platform.removeSessionStorageItem(kSessionFbclidKey);
    platform.removeSessionStorageItem(kSessionUtmKey);
    platform.removeSessionStorageItem(kPendingConsentKey);
  }

  /// Stores short-lived redirect signup consent in `sessionStorage` (5-min TTL).
  static void savePendingSignupConsent({
    required String tab,
    required bool consent,
    DateTime? nowUtc,
  }) {
    final ts = (nowUtc ?? DateTime.now().toUtc()).millisecondsSinceEpoch;
    platform.writeSessionStorageItem(
      kPendingConsentKey,
      jsonEncode(<String, dynamic>{
        'tab': tab,
        'consent': consent,
        'ts': ts,
      }),
    );
  }

  /// Reads and immediately deletes pending redirect consent. Fails closed (false) if
  /// missing, invalid, not from create_account, or expired (> 5 minutes).
  static bool consumePendingSignupConsent({DateTime? nowUtc}) {
    final raw = platform.readSessionStorageItem(kPendingConsentKey);
    platform.removeSessionStorageItem(kPendingConsentKey);
    if (raw == null || raw.isEmpty) return false;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return false;
      final ts = decoded['ts'];
      if (ts is! int) return false;
      final nowMs = (nowUtc ?? DateTime.now().toUtc()).millisecondsSinceEpoch;
      if (nowMs - ts < 0 || nowMs - ts > kRedirectConsentTtlMs) {
        return false;
      }
      if (decoded['tab'] != 'create_account') return false;
      return decoded['consent'] == true;
    } catch (_) {
      return false;
    }
  }

  static String buildCompletionUrl({
    required String nonce,
    String? fbclid,
    String baseHost = kCompletionBaseHost,
  }) {
    final cleanFbclid = fbclid?.trim();
    if (cleanFbclid != null && cleanFbclid.isNotEmpty) {
      return '$baseHost/signup-complete.html?fbclid=${Uri.encodeQueryComponent(cleanFbclid)}#t=$nonce';
    }
    return '$baseHost/signup-complete.html#t=$nonce';
  }

  /// Calls POST /api/auth/complete-registration for a verified new account, clears click params,
  /// and invokes [redirectHandler] only if server confirms eligibility and GPC is inactive.
  static Future<String?> completeRegistrationAndMaybeRedirect({
    required String idToken,
    required bool consentGiven,
    bool? gpcActiveOverride,
    String apiBaseUrl = kApiBaseUrl,
    String completionBaseHost = kCompletionBaseHost,
    http.Client? httpClient,
    void Function(String url)? redirectHandler,
  }) async {
    final bool gpcActive = gpcActiveOverride ?? isGpcActive();
    final String? fbclid = getStoredFbclid();
    final bool adLandingMarker = hasAdLandingMarker();
    final client = httpClient ?? http.Client();
    final bool ownsClient = httpClient == null;

    try {
      final endpoint = Uri.parse('$apiBaseUrl/api/auth/complete-registration');
      final headers = <String, String>{
        'Authorization': 'Bearer $idToken',
        'Content-Type': 'application/json',
        if (gpcActive) 'Sec-GPC': '1',
      };
      final body = jsonEncode(<String, dynamic>{
        'consent_given': gpcActive ? false : consentGiven,
        'gpc_active': gpcActive,
        'meta_ad_landing_marker': adLandingMarker,
      });

      final response = await client
          .post(endpoint, headers: headers, body: body)
          .timeout(const Duration(seconds: 6));

      clearAdClickParams();

      if (response.statusCode != 200) return null;
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) return null;

      final isNew = decoded['is_new_registration'] == true;
      final shouldMeasure = decoded['should_measure'] == true;
      final nonce = decoded['measurement_nonce']?.toString().trim() ?? '';
      if (!isNew || !shouldMeasure || nonce.isEmpty || gpcActive) {
        return null;
      }

      final targetUrl = buildCompletionUrl(
        nonce: nonce,
        fbclid: fbclid,
        baseHost: completionBaseHost,
      );
      (redirectHandler ?? platform.navigateToExternalUrl)(targetUrl);
      return targetUrl;
    } catch (_) {
      clearAdClickParams();
      return null;
    } finally {
      if (ownsClient) client.close();
    }
  }

  /// Fail-safe post-signup wrapper called from LoginScreen after a newly created account.
  /// Never throws or blocks user sign-in if Firebase isn't initialized or backend is offline.
  static Future<String?> handlePostSignup({
    required bool consentGiven,
    String? apiBaseUrl,
  }) async {
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null || user.isAnonymous) {
        clearAdClickParams();
        return null;
      }
      final token = await user.getIdToken();
      if (token == null || token.isEmpty) {
        clearAdClickParams();
        return null;
      }
      return await completeRegistrationAndMaybeRedirect(
        idToken: token,
        consentGiven: consentGiven,
        apiBaseUrl: apiBaseUrl ?? kApiBaseUrl,
      );
    } catch (_) {
      clearAdClickParams();
      return null;
    }
  }
}
