import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/screens/review_hub_screen.dart';

void main() {
  group('DEC-008 Wave 3 (AI-5, AI-6, AI-7, AI-G)', () {
    test('AI-5: ReviewHubScreen.isHighConfidenceItem rejects possible_duplicate == true', () {
      final cleanItem = <String, dynamic>{
        'status': 'staged',
        'review_needed': false,
        'possible_duplicate': false,
        'confidence_score': 1.0,
        'quantity': 1,
        'cost': 50.0,
      };
      final dupItem = <String, dynamic>{
        ...cleanItem,
        'possible_duplicate': true,
      };
      expect(ReviewHubScreen.isHighConfidenceItem(cleanItem), isTrue);
      expect(ReviewHubScreen.isHighConfidenceItem(dupItem), isFalse);
    });

    test('AI-6: 26RG fallback uses official Semiquincentennial (250th Anniversary) 10-Coin Proof Set & 26rg_b.webp', () {
      final src = File('lib/screens/add_coins_hub.dart').readAsStringSync();
      expect(src, contains('2026 Semiquincentennial (250th Anniversary) 10-Coin Proof Set'));
      expect(src, contains('26rg_b.webp'));
      expect(src, contains('Decrease quantity'));
      expect(src, contains('Increase quantity'));
    });

    test('AI-G: Group photo proposal card displays design, strike_type, and privy_mark', () {
      final src = File('lib/screens/ai_chat_screen.dart').readAsStringSync();
      expect(src, contains("c['program_series']"));
      expect(src, contains("c['theme_subject']"));
      expect(src, contains("c['strike_type']"));
      expect(src, contains("c['privy_mark']"));
    });
  });
}
