import 'package:firebase_ai/firebase_ai.dart';
import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter/foundation.dart';

/// Centralized AI model configuration for Numista.AI mobile/web clients.
///
/// Reads model IDs from Firebase Remote Config so models can be rolled back
/// or upgraded immediately without an App Store / Play Store binary release.
/// Static constants serve only as offline / uninitialized fallback defaults.
class AiConfig {
  AiConfig._();

  static const String defaultFlashModel = 'gemini-4-hydrogen';
  static const String defaultProModel = 'gemini-4-neon';
  static const String defaultAccuracyModel = 'gemini-4-neon';
  static const String defaultLiteModel = 'gemini-3.5-flash-lite';
  static const String defaultImageModel = 'gemini-3.1-flash-image';
  static const String defaultImageProModel = 'gemini-3-pro-image';
  static const String defaultEmbeddingModel = 'gemini-embedding-2';

  /// Plain-English 60+-friendly outage fallback notice (D11 — zero model names).
  static const String modelFallbackUserNotice =
      'Our primary coin-reading assistant was briefly busy, so I used a backup helper '
      'for this answer. You can tap Refresh anytime for a second look.';

  static const Map<String, Object> _defaults = <String, Object>{
    'gemini_flash_model': defaultFlashModel,
    'gemini_pro_model': defaultProModel,
    'gemini_accuracy_model': defaultAccuracyModel,
    'gemini_lite_model': defaultLiteModel,
    'gemini_image_model': defaultImageModel,
    'gemini_image_pro_model': defaultImageProModel,
    'gemini_embedding_model': defaultEmbeddingModel,
    'sd_lot_batch_enabled': false,
  };

  @visibleForTesting
  static bool? sdLotBatchEnabledOverride;

  static bool _initialized = false;

  /// Non-blocking initialization: sets Remote Config defaults and fetches updates.
  static Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    try {
      final rc = FirebaseRemoteConfig.instance;
      await rc.setConfigSettings(
        RemoteConfigSettings(
          fetchTimeout: const Duration(seconds: 10),
          minimumFetchInterval: const Duration(hours: 1),
        ),
      );
      await rc.setDefaults(_defaults);
      await rc.fetchAndActivate();
    } catch (e) {
      debugPrint('AiConfig Remote Config init fallback active: $e');
    }
  }

  static String _get(String key, String fallback) {
    try {
      final value = FirebaseRemoteConfig.instance.getString(key).trim();
      return value.isNotEmpty ? value : fallback;
    } catch (_) {
      return fallback;
    }
  }

  static String get flashModel => _get('gemini_flash_model', defaultFlashModel);
  static String get proModel => _get('gemini_pro_model', defaultProModel);
  static String get accuracyModel =>
      _get('gemini_accuracy_model', defaultAccuracyModel);
  static String get liteModel => _get('gemini_lite_model', defaultLiteModel);
  static String get imageModel => _get('gemini_image_model', defaultImageModel);
  static String get imageProModel =>
      _get('gemini_image_pro_model', defaultImageProModel);
  static String get embeddingModel =>
      _get('gemini_embedding_model', defaultEmbeddingModel);

  /// Feature kill-switch for the SD Card + Numbered Lot Card workflow.
  /// Defaults false until backend Cloud Run is live and Remote Config is flipped.
  /// Safe to call in widget tests when Firebase is uninitialized (returns false).
  static bool get sdLotBatchEnabled {
    if (sdLotBatchEnabledOverride != null) return sdLotBatchEnabledOverride!;
    try {
      return FirebaseRemoteConfig.instance.getBool('sd_lot_batch_enabled');
    } catch (_) {
      return false;
    }
  }

  static bool isGemini4Model(String modelId) =>
      modelId.trim().toLowerCase().startsWith('gemini-4-');

  static GenerationConfig buildFlashGenerationConfig(
    String modelId, {
    ThinkingLevel level = ThinkingLevel.low,
    String? responseMimeType,
  }) {
    return GenerationConfig(
      responseMimeType: responseMimeType,
      thinkingConfig:
          isGemini4Model(modelId) ? ThinkingConfig.withThinkingLevel(level) : null,
    );
  }
}
