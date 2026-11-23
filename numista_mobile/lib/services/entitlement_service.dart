import 'dart:convert';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../constants.dart';
import 'http_auth_client.dart';

class EntitlementStatus {
  final String uid;
  final String stripeTier;
  final String subscriptionStatus;
  final int coinCount;
  final int? coinLimit;
  final bool unlimited;
  final bool isBetaTester;
  final bool estateAccess;
  final bool neverPromptPayment;
  final String? betaCutoffUtc;

  const EntitlementStatus({
    required this.uid,
    required this.stripeTier,
    required this.subscriptionStatus,
    required this.coinCount,
    required this.coinLimit,
    required this.unlimited,
    required this.isBetaTester,
    required this.estateAccess,
    required this.neverPromptPayment,
    this.betaCutoffUtc,
  });

  factory EntitlementStatus.fromJson(Map<String, dynamic> json) {
    final rawLimit = json['coin_limit'];
    return EntitlementStatus(
      uid: (json['uid'] ?? '').toString(),
      stripeTier: (json['stripe_tier'] ?? 'free').toString(),
      subscriptionStatus: (json['subscription_status'] ?? 'active').toString(),
      coinCount:
          (json['coin_count'] is num) ? (json['coin_count'] as num).toInt() : 0,
      coinLimit: (rawLimit is num) ? rawLimit.toInt() : null,
      unlimited: json['unlimited'] == true,
      isBetaTester: json['is_beta_tester'] == true,
      estateAccess: json['estate_access'] == true,
      neverPromptPayment: json['never_prompt_payment'] == true,
      betaCutoffUtc: json['beta_cutoff_utc']?.toString(),
    );
  }
}

class EntitlementException implements Exception {
  final int? statusCode;
  final String message;

  const EntitlementException(this.message, {this.statusCode});

  @override
  String toString() => 'EntitlementException($statusCode): $message';
}

class EntitlementService {
  EntitlementService._();

  static EntitlementStatus? _cached;

  /// Cached entitlement status from the latest successful [fetchStatus] call.
  static EntitlementStatus? get cached => _cached;

  /// Returns the server-verified `is_beta_tester` flag if cached for [uid].
  static bool? cachedIsBetaTesterFor(String uid) {
    if (_cached != null && _cached!.uid == uid) {
      return _cached!.isBetaTester;
    }
    return null;
  }

  /// Clears cached entitlement state (called on sign-out / account switch).
  static void reset() {
    _cached = null;
  }

  /// Fetches server-authoritative entitlements from
  /// `GET $kApiBaseUrl/api/stripe/subscription-status?uid=<uid>`.
  ///
  /// Fails closed by throwing [EntitlementException] on non-200 or network errors.
  static Future<EntitlementStatus> fetchStatus({
    String? uidOverride,
    String? apiBaseOverride,
    http.Client? client,
  }) async {
    final uid =
        (uidOverride ?? FirebaseAuth.instance.currentUser?.uid ?? '').trim();
    if (uid.isEmpty) {
      throw const EntitlementException('No signed-in user.');
    }

    final base = (apiBaseOverride ?? kApiBaseUrl).replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.parse('$base/api/stripe/subscription-status')
        .replace(queryParameters: {'uid': uid});

    http.Response resp;
    try {
      resp = await HttpAuthClient.get(uri, client: client);
    } catch (e) {
      debugPrint('[EntitlementService] Request failed: $e');
      throw const EntitlementException(
          'Unable to verify account entitlements. Please retry.');
    }

    if (resp.statusCode != 200) {
      throw EntitlementException(
        'Server returned HTTP ${resp.statusCode}.',
        statusCode: resp.statusCode,
      );
    }

    try {
      final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
      final status = EntitlementStatus.fromJson(decoded);
      _cached = status;
      return status;
    } catch (_) {
      throw const EntitlementException('Invalid entitlement response.');
    }
  }
}
