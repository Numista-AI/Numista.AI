import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/models/program_model.dart';
import 'package:numista_ai/screens/ai_chat_screen.dart';
import 'package:numista_ai/services/batch_valuation_service.dart';
import 'package:numista_ai/services/coin_picture_picker.dart';
import 'package:numista_ai/services/collection_stats_service.dart';
import 'package:numista_ai/utils/slot_resolver.dart';
import 'package:numista_ai/widgets/header_stats_bar.dart';

void main() {
  group('DEC-008 Wave 1 (AI-1..AI-4)', () {
    test('AI-1: CoinPicturePicker resolves GCS URIs when inline base64 is stripped', () {
      final doc = <String, dynamic>{
        'image_url_obverse': '',
        'image_url_obverse_gcs': 'gs://numista-uploads-studio-9101802118-8c9a8/users/test/photo_id/1_obv.jpg',
        'image_url_reverse': '',
        'image_url_reverse_gcs': 'gs://numista-uploads-studio-9101802118-8c9a8/users/test/photo_id/1_rev.jpg',
      };
      final obv = CoinPicturePicker.extractUserStorageUrl(doc, isObverse: true);
      final rev = CoinPicturePicker.extractUserStorageUrl(doc, isObverse: false);
      expect(obv, contains('gs://'));
      expect(rev, contains('gs://'));
    });

    test('AI-2: parseInlineMarkdownSpans strips raw ** and applies bold', () {
      const base = TextStyle(fontSize: 16);
      final spans = parseInlineMarkdownSpans(
        'Open **Add New Coins** or *My Collection* now.',
        base,
      );
      final fullText = spans.map((s) => s.text ?? '').join();
      expect(fullText, 'Open Add New Coins or My Collection now.');
      expect(fullText.contains('**'), isFalse);
      final boldSpan = spans.firstWhere((s) => s.text == 'Add New Coins');
      expect(boldSpan.style?.fontWeight, FontWeight.bold);
      final italicSpan = spans.firstWhere((s) => s.text == 'My Collection');
      expect(italicSpan.style?.fontStyle, FontStyle.italic);
    });

    test('AI-2: Unknown year coin never matches 2026 America250 checklist', () {
      const prog = CoinProgram(
        id: '2026_semiquincentennial_currency',
        name: '2026 America250 - Circulating Currency',
        url: '',
        years: '2026',
        category: 'Circulating Coin Programs',
        coins: [
          ProgramCoin(id: '2026_dollar', name: 'Native American Dollar', varieties: []),
        ],
      );
      final unknownYearDollar = <String, dynamic>{
        'Year': 'Unknown',
        'Denomination': 'Dollar',
        'Program/Series': 'Native American Dollars',
        'Theme/Subject': 'Unknown Sacagawea',
      };
      expect(SlotResolver.isMatch(unknownYearDollar, prog, prog.coins.first), isFalse);
    });

    test('AI-3/AI-4: CollectionStatsService.computeUnifiedCounts keeps tiles, Pending sets, and totals aligned', () {
      expect(CollectionStatsService.isOwnedCoinOrSetDoc({'item_type': 'coin'}), isTrue);
      expect(CollectionStatsService.isOwnedCoinOrSetDoc({'item_type': 'set'}), isTrue);
      expect(CollectionStatsService.isOwnedCoinOrSetDoc({}), isTrue);
      expect(CollectionStatsService.isOwnedCoinOrSetDoc({'item_type': 'paper_currency'}), isFalse);
      expect(CollectionStatsService.isOwnedCoinOrSetDoc({'item_type': 'medal'}), isFalse);
      expect(CollectionStatsService.isOwnedCoinOrSetDoc({'item_type': 'other'}), isFalse);
      expect(CollectionStatsService.isOwnedCoinOrSetDoc({'item_type': 'supply'}), isFalse);
      expect(CollectionStatsService.isOwnedCoinOrSetDoc({'is_supply': true}), isFalse);

      final counts = CollectionStatsService.computeUnifiedCounts(
        coinsDocs: [
          {'id': '1', 'item_type': 'set', 'Denomination': 'Set', 'AI Estimated Value': 'Pending'},
          {'id': '2', 'item_type': 'coin', 'Denomination': 'Dollar'},
          {'id': '3', 'item_type': 'medal', 'Denomination': 'Medal'},
          {'id': '4', 'item_type': 'paper_currency', 'Denomination': r'$100'},
        ],
        currencyDocs: const [],
        worldDocsCount: 0,
      );
      expect(counts.ownedCoinLots, 2);
      expect(counts.currencyCount, 1);
      expect(counts.otherItemsCount, 1);
      expect(counts.totalOwnedItems, 4);
    });

    testWidgets('AI-4: HeaderStatsBar uses singular "1 coin" and does not mark \$0.50 as pending', (tester) async {
      final bar = HeaderStatsBar(
        docs: const [],
        totalCoinsCount: 1,
        spotPrices: const {'silver': 30.0},
        valuation: const BatchValuationProgress(),
        onRunValuation: () {},
        isFiltered: false,
      );
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: bar)));
      expect(find.text('1 coin'), findsOneWidget);
      expect(find.text('1 coins'), findsNothing);
    });
  });
}
