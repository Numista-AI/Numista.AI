import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('DEC-008 Wave 4 (AI-9 UI/copy polish)', () {
    test('AI-9: add_coins_hub hides internal Gemini 3.8 Flash name and enriches no-camera fallback', () {
      final src = File('lib/screens/add_coins_hub.dart').readAsStringSync();
      expect(src, isNot(contains('Gemini 3.8 Flash')));
      expect(src, contains('via Numista AI.'));
      expect(src, contains('No camera found on this device — upload a photo file instead.'));
    });

    test('AI-9: my_collection_screen delete dialog falls back safely to this item', () {
      final src = File('lib/screens/my_collection_screen.dart').readAsStringSync();
      expect(src, contains("final safeLabel = itemLabel.isNotEmpty ? itemLabel : 'this item';"));
      expect(src, contains("content: Text('Remove \$safeLabel from your collection?'),"));
    });
  });
}
