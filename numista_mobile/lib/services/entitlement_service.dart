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

  /// Parses `/api/stripe/subscription-status` JSON.
  ///
  /// Requires `estate_access`, `never_prompt_payment`, and `is_beta_tester` to be
  /// present non-null booleans (V1 backend-skew guard). If any key is missing or
  /// non-boolean (e.g. an older Cloud Run revision returning legacy JSON), throws
  /// [EntitlementException] with [EntitlementException.isSchemaSkew] == true and
  /// NEVER defaults to false.
  factory EntitlementStatus.fromJson(Map<String, dynamic> json) {
    final estateAccess = json['estate_access'];
    final neverPromptPayment = json['never_prompt_payment'];
    final isBetaTester = json['is_beta_tester'];
    if (estateAccess is! bool ||
        neverPromptPayment is! bool ||
        isBetaTester is! bool) {
      throw const EntitlementException(
        'Server response missing required entitlement fields.',
        statusCode: 200,
        isSchemaSkew: true,
      );
    }

    final rawLimit = json['coin_limit'];
    return EntitlementStatus(
      uid: (json['uid'] ?? '').toString(),
      stripeTier: (json['stripe_tier'] ?? 'free').toString(),
      subscriptionStatus: (json['subscription_status'] ?? 'active').toString(),
      coinCount:
          (json['coin_count'] is num) ? (json['coin_count'] as num).toInt() : 0,
      coinLimit: (rawLimit is num) ? rawLimit.toInt() : null,
      unlimited: json['unlimited'] == true,
      isBetaTester: isBetaTester,
      estateAccess: estateAccess,
      neverPromptPayment: neverPromptPayment,
      betaCutoffUtc: json['beta_cutoff_utc']?.toString(),
    );
  }
}

class EntitlementException implements Exception {
  final int? statusCode;
  final String message;
  final bool isSchemaSkew;

  const EntitlementException(
    this.message, {
    this.statusCode,
    this.isSchemaSkew = false,
  });

  @override
  String toString() =>
      'EntitlementException($statusCode, isSchemaSkew=$isSchemaSkew): $message';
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
  /// Fails closed by throwing [EntitlementException] on non-200, network errors,
  /// or old-backend schema skew (missing required boolean keys), without caching.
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
      final decoded = jsonDecode(resp.body);
      if (decoded is! Map<String, dynamic>) {
        throw const EntitlementException('Invalid entitlement response.');
      }
      final status = EntitlementStatus.fromJson(decoded);
      _cached = status;
      return status;
    } on EntitlementException {
      rethrow;
    } catch (_) {
      throw const EntitlementException('Invalid entitlement response.');
    }
  }
}
