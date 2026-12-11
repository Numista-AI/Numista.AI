import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter/foundation.dart';

import 'sba_vetcert_copy.dart';

/// Remote Config keys for the unified fail-closed SBA VetCert feature gate.
class SbaVetCertKeys {
  SbaVetCertKeys._();

  static const String displayEnabled = 'sba_vetcert_display_enabled';
  static const String lapsed = 'sba_vetcert_lapsed';
  static const String sunsetUtc = 'sba_vetcert_sunset_utc';
  static const String listingUrl = 'sba_vetcert_listing_url';
  static const String listedName = 'sba_vetcert_listed_name';
  static const String schemaEnabled = 'sba_vetcert_schema_enabled';
}

/// Immutable evaluated state of the SBA VetCert trust gate.
@immutable
class SbaVetCertState {
  final bool isActive;
  final String listingUrl;
  final bool showVerifyLink;
  final bool showPhase2JsonLd;
  final String listedName;
  final DateTime? sunsetUtc;

  const SbaVetCertState({
    required this.isActive,
    required this.listingUrl,
    required this.showVerifyLink,
    required this.showPhase2JsonLd,
    required this.listedName,
    required this.sunsetUtc,
  });

  static const SbaVetCertState off = SbaVetCertState(
    isActive: false,
    listingUrl: '',
    showVerifyLink: false,
    showPhase2JsonLd: false,
    listedName: '',
    sunsetUtc: null,
  );
}

/// Fail-closed feature gate for SBA VetCert web-only badges and claims.
///
/// Per Eric's typed YES (t4138u, 8 Dec 2026) and AUTH card ec5be02b, the build
/// defaults the badge flag to ON on web while preserving the full Remote Config
/// OFF / lapsed / sunset kill-switch so the badge can be disabled within <=60s
/// without a rebuild. Non-web surfaces (Android, iOS, Windows) ALWAYS evaluate
/// to [SbaVetCertState.off].
class SbaVetCertConfig {
  SbaVetCertConfig._();

  static final SbaVetCertConfig instance = SbaVetCertConfig._();

  /// Build defaults (flag ON per AUTH t4138u; Remote Config can flip OFF anytime).
  static const Map<String, Object> defaultValues = <String, Object>{
    SbaVetCertKeys.displayEnabled: true,
    SbaVetCertKeys.lapsed: false,
    SbaVetCertKeys.sunsetUtc: SbaVetCertCopy.defaultSunsetUtc,
    SbaVetCertKeys.listingUrl: SbaVetCertCopy.w3DirectUrl,
    SbaVetCertKeys.listedName: SbaVetCertCopy.w9ListedName,
    SbaVetCertKeys.schemaEnabled: false,
  };

  /// Strict fail-closed defaults (used to verify OFF behavior and fallback).
  static const Map<String, Object> failClosedOffValues = <String, Object>{
    SbaVetCertKeys.displayEnabled: false,
    SbaVetCertKeys.lapsed: false,
    SbaVetCertKeys.sunsetUtc: '',
    SbaVetCertKeys.listingUrl: '',
    SbaVetCertKeys.listedName: '',
    SbaVetCertKeys.schemaEnabled: false,
  };

  final ValueNotifier<SbaVetCertState> notifier =
      ValueNotifier<SbaVetCertState>(
    evaluateFromDefaults(nowUtc: DateTime.now().toUtc()),
  );

  bool? _isWebOverride;
  bool get effectiveIsWeb => _isWebOverride ?? kIsWeb;

  SbaVetCertState get currentState => notifier.value;

  static SbaVetCertState evaluateFromDefaults({
    DateTime? nowUtc,
    bool? isWebOverride,
  }) {
    return evaluate(
      displayEnabled: defaultValues[SbaVetCertKeys.displayEnabled] as bool,
      lapsed: defaultValues[SbaVetCertKeys.lapsed] as bool,
      sunsetUtcRaw: defaultValues[SbaVetCertKeys.sunsetUtc] as String,
      listingUrlRaw: defaultValues[SbaVetCertKeys.listingUrl] as String,
      listedNameRaw: defaultValues[SbaVetCertKeys.listedName] as String,
      schemaEnabled: defaultValues[SbaVetCertKeys.schemaEnabled] as bool,
      nowUtc: nowUtc ?? DateTime.now().toUtc(),
      isWebSurface: isWebOverride ?? kIsWeb,
    );
  }

  /// Validates that [rawUrl] is the exact canonical direct SBA profile URL for
  /// SGroup LLC (never `veterans.certify.sba.gov`, never bare root, never a
  /// search-results URL, never another entity's profile path).
  static String? validateSbaDirectListingUrl(String? rawUrl) {
    final trimmed = (rawUrl ?? '').trim();
    if (trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return null;
    if (uri.scheme != 'https') return null;
    final host = uri.host.toLowerCase();
    if (host == 'veterans.certify.sba.gov') return null;
    if (host != 'search.certifications.sba.gov') return null;
    if (!uri.path.startsWith('/profile/') || uri.path.length <= '/profile/'.length) {
      return null;
    }
    if (uri.hasQuery || uri.hasFragment || uri.path.contains('/search')) return null;
    if (uri.toString() != SbaVetCertCopy.w3DirectUrl) return null;
    return uri.toString();
  }

  /// Parses an explicit UTC ISO-8601 timestamp; blank or non-UTC fails closed.
  static DateTime? parseStrictIso8601Utc(String? raw) {
    final trimmed = (raw ?? '').trim();
    if (trimmed.isEmpty) return null;
    if (!trimmed.endsWith('Z') && !trimmed.endsWith('+00:00')) return null;
    try {
      return DateTime.parse(trimmed).toUtc();
    } catch (_) {
      return null;
    }
  }

  /// Exact fail-closed gate predicate (shared across Dart, JS, and Python).
  static SbaVetCertState evaluate({
    required bool? displayEnabled,
    required bool? lapsed,
    required String? sunsetUtcRaw,
    required String? listingUrlRaw,
    required String? listedNameRaw,
    required bool? schemaEnabled,
    required DateTime nowUtc,
    required bool isWebSurface,
  }) {
    if (!isWebSurface) return SbaVetCertState.off;
    if (displayEnabled != true) return SbaVetCertState.off;
    if (lapsed == true) return SbaVetCertState.off;

    final sunset = parseStrictIso8601Utc(sunsetUtcRaw);
    if (sunset == null) return SbaVetCertState.off;
    if (!nowUtc.toUtc().isBefore(sunset)) return SbaVetCertState.off;

    final validatedUrl = validateSbaDirectListingUrl(listingUrlRaw);
    final showVerify = validatedUrl != null;
    final showJsonLd = (schemaEnabled == true) && showVerify;

    return SbaVetCertState(
      isActive: true,
      listingUrl: validatedUrl ?? '',
      showVerifyLink: showVerify,
      showPhase2JsonLd: showJsonLd,
      listedName: (listedNameRaw ?? '').trim(),
      sunsetUtc: sunset,
    );
  }

  /// Updates [notifier] from an initialized [FirebaseRemoteConfig] instance.
  /// Any exception fails closed to [SbaVetCertState.off].
  void refreshFromRemoteConfig(
    FirebaseRemoteConfig rc, {
    DateTime? nowUtc,
    bool? isWebOverride,
  }) {
    try {
      final state = evaluate(
        displayEnabled: rc.getBool(SbaVetCertKeys.displayEnabled),
        lapsed: rc.getBool(SbaVetCertKeys.lapsed),
        sunsetUtcRaw: rc.getString(SbaVetCertKeys.sunsetUtc),
        listingUrlRaw: rc.getString(SbaVetCertKeys.listingUrl),
        listedNameRaw: rc.getString(SbaVetCertKeys.listedName),
        schemaEnabled: rc.getBool(SbaVetCertKeys.schemaEnabled),
        nowUtc: nowUtc ?? DateTime.now().toUtc(),
        isWebSurface: isWebOverride ?? effectiveIsWeb,
      );
      notifier.value = state;
    } catch (_) {
      notifier.value = SbaVetCertState.off;
    }
  }

  @visibleForTesting
  void setStateForTest(SbaVetCertState state, {bool? isWebOverride}) {
    _isWebOverride = isWebOverride;
    notifier.value = state;
  }

  @visibleForTesting
  void resetForTest({DateTime? nowUtc, bool? isWebOverride}) {
    _isWebOverride = isWebOverride;
    notifier.value = evaluateFromDefaults(
      nowUtc: nowUtc,
      isWebOverride: isWebOverride ?? kIsWeb,
    );
  }
}
