import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/models/coin_model.dart';
import 'package:numista_ai/screens/coin_detail_screen.dart';

void main() {
  group('Fix 2: CoinDetailScreen valuation floor & disclaimer wording', () {
    test('Clamps below-face CPG (\$0.60 on Dollar) up to \$1.00 legal-tender floor', () {
      final coin = CoinModel(
        id: 'c1',
        denomination: 'Dollar',
        country: 'USA',
        cpgRetail: 0.60,
        valuationSource: 'greysheet_cdn_cpg',
      );
      final res = resolveCoinDetailValuation(coin);
      expect(res.numericValue, 1.00);
      expect(res.displayValue, '\$1.00');
      expect(res.disclaimerText, isEmpty);
    });

    test('Distinguishes face_value_floor (no AI Estimate text) vs ai_estimate_unconfirmed', () {
      final floorCoin = CoinModel(
        id: 'c2',
        denomination: 'Half Dollar',
        country: 'USA',
        cpgRetail: 0.0,
        aiEstimatedValue: '\$0.00',
        valuationSource: 'face_value_floor',
        aiValueBasis: 'Legal-tender face value floor (\$0.50); unable to confirm market value from official databases',
      );
      final floorRes = resolveCoinDetailValuation(floorCoin);
      expect(floorRes.numericValue, 0.50);
      expect(floorRes.displayValue, '\$0.50');
      expect(floorRes.disclaimerText, isNot(contains('AI Estimate')));
      expect(floorRes.disclaimerText, contains('Legal-tender face value floor'));

      final aiCoin = CoinModel(
        id: 'c3',
        denomination: 'Quarter Dollar',
        country: 'USA',
        cpgRetail: 0.0,
        aiEstimatedValue: '\$18.00',
        valuationSource: 'ai_estimate_unconfirmed',
        aiValueBasis: 'Unique Item, AI Estimate is \$18.00 dollars, but we are unable to confirm from official databases',
      );
      final aiRes = resolveCoinDetailValuation(aiCoin);
      expect(aiRes.numericValue, 18.00);
      expect(aiRes.disclaimerText, contains('Unique Item, AI Estimate is \$18.00 dollars'));
    });

    test('Obsolete \$0 face item displays Pending and appraisal disclaimer', () {
      final obs = CoinModel(
        id: 'c4',
        denomination: 'Token',
        country: 'USA',
        cpgRetail: 0.0,
        aiEstimatedValue: 'Pending',
        faceValue: 0.0,
        valuationSource: 'unconfirmed_appraisal_required',
      );
      final res = resolveCoinDetailValuation(obs);
      expect(res.displayValue, 'Pending');
      expect(res.numericValue, 0.0);
      expect(res.disclaimerText, contains('appraisal required'));
    });
  });
}
