import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/screens/ai_chat_screen.dart';

void main() {
  group('Fix 5: AiChatScreen soft-delete scan & legacy opener detection', () {
    test('Finds first non-deleted session index or -1 when all window docs are deleted', () {
      expect(
        AiChatScreenStateHelperProxy.findFirstActive([
          {'is_deleted': true},
          {'is_deleted': false},
        ]),
        1,
      );
      expect(
        AiChatScreenStateHelperProxy.findFirstActive([
          {'is_deleted': true},
          {'is_deleted': true},
        ]),
        -1,
      );
      expect(
        AiChatScreenStateHelperProxy.findFirstActive([
          {'messages': []},
        ]),
        0,
      );
    });

    test('Catches flagged openers plus legacy "looking at your collection" and "down \$" openers', () {
      expect(AiChatScreenStateHelperProxy.isOpener({'is_opener': true, 'content': 'Hi'}), isTrue);
      expect(AiChatScreenStateHelperProxy.isOpener({'content': 'You have 10 coins in your collection'}), isTrue);
      expect(AiChatScreenStateHelperProxy.isOpener({'content': 'I was looking at your collection today'}), isTrue);
      expect(AiChatScreenStateHelperProxy.isOpener({'content': 'Your portfolio is down \$4,500'}), isTrue);
      expect(AiChatScreenStateHelperProxy.isOpener({'content': 'What is a Morgan Dollar worth?'}), isFalse);
    });
  });
}

/// Thin test wrapper calling @visibleForTesting helpers on AiChatScreen.
abstract class AiChatScreenStateHelperProxy {
  static int findFirstActive(List<Map<String, dynamic>> docs) =>
      AiChatScreen.findFirstActiveSessionIndex(docs);

  static bool isOpener(Map<String, dynamic> msg) =>
      AiChatScreen.isMorganOpenerMessage(msg);
}
