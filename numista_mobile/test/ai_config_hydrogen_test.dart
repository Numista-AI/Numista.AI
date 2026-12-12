import 'package:firebase_ai/firebase_ai.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/config/ai_config.dart';

void main() {
  group('AiConfig Hydrogen P5 Contract', () {
    test('defaultFlashModel is gemini-4-hydrogen', () {
      expect(AiConfig.defaultFlashModel, equals('gemini-4-hydrogen'));
    });

    test('pro and accuracy defaults are gemini-4-neon', () {
      expect(AiConfig.defaultProModel, equals('gemini-4-neon'));
      expect(AiConfig.defaultAccuracyModel, equals('gemini-4-neon'));
    });

    test('thinking helper still applies to any gemini-4 model including neon', () {
      final neonCfg = AiConfig.buildFlashGenerationConfig(
        'gemini-4-neon',
        level: ThinkingLevel.low,
      );
      final neonJson = neonCfg.toJson();
      expect(neonJson['thinkingConfig'], isNotNull);
      expect(neonJson['temperature'], isNull);
    });

    test('buildFlashGenerationConfig sets thinkingLevel on gemini-4-hydrogen with no temperature/topP/topK', () {
      final lowCfg = AiConfig.buildFlashGenerationConfig(
        'gemini-4-hydrogen',
        level: ThinkingLevel.low,
        responseMimeType: 'application/json',
      );
      final lowJson = lowCfg.toJson();
      expect(lowJson['responseMimeType'], equals('application/json'));
      expect(lowJson['temperature'], isNull);
      expect(lowJson['topP'], isNull);
      expect(lowJson['topK'], isNull);
      expect(lowJson['thinkingConfig'], isNotNull);
      expect((lowJson['thinkingConfig'] as Map<String, dynamic>)['thinkingLevel'], isNotNull);

      final medCfg = AiConfig.buildFlashGenerationConfig(
        'gemini-4-hydrogen',
        level: ThinkingLevel.medium,
      );
      final medJson = medCfg.toJson();
      expect(medJson['temperature'], isNull);
      expect(medJson['topP'], isNull);
      expect(medJson['topK'], isNull);
      expect(medJson['thinkingConfig'], isNotNull);
      expect((medJson['thinkingConfig'] as Map<String, dynamic>)['thinkingLevel'], isNotNull);
    });

    test('buildFlashGenerationConfig omits thinkingConfig on rollback gemini-3.8-flash', () {
      final rollbackCfg = AiConfig.buildFlashGenerationConfig(
        'gemini-3.8-flash',
        level: ThinkingLevel.low,
        responseMimeType: 'application/json',
      );
      final rollbackJson = rollbackCfg.toJson();
      expect(rollbackJson['thinkingConfig'], isNull);
      expect(rollbackJson['temperature'], isNull);
      expect(rollbackJson['topP'], isNull);
      expect(rollbackJson['topK'], isNull);
    });

    test('D11 modelFallbackUserNotice is plain English with zero technical model names', () {
      const notice = AiConfig.modelFallbackUserNotice;
      expect(notice, contains('backup helper'));
      final lower = notice.toLowerCase();
      for (final forbidden in ['neon', 'hydrogen', 'carbon', 'argon', 'gemini', 'lite']) {
        expect(lower.contains(forbidden), isFalse, reason: 'Unexpected jargon: $forbidden');
      }
    });
  });
}
