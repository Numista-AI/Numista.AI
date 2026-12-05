import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/widgets/collection_card_valuation_row.dart';

void main() {
  group('Fix 2: CollectionCardValuationRow face-value floor & disclaimer badge', () {
    testWidgets('Rejects \$0.00 AI estimate and falls back to legal-tender face value', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CollectionCardValuationRow(
              data: {
                'cpgRetail': 0.0,
                'AI Estimated Value': '\$0.00',
                'Denomination': 'Quarter Dollar',
                'Country': 'USA',
                'valuation_source': 'face_value_floor',
              },
            ),
          ),
        ),
      );

      expect(find.text('\$0.00'), findsNothing);
      expect(find.text('\$0.25'), findsOneWidget);
      expect(find.text('Face value'), findsOneWidget);
      expect(find.textContaining('AI Estimate'), findsNothing);
    });

    testWidgets('Clamps below-face CPG (\$0.60) and below-face AI (\$0.40) on \$1.00 Dollar to \$1.00', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CollectionCardValuationRow(
              data: {
                'cpgRetail': 0.60,
                'Denomination': 'Dollar',
                'Country': 'USA',
              },
            ),
          ),
        ),
      );
      expect(find.text('\$1.00'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CollectionCardValuationRow(
              data: {
                'cpgRetail': 0.0,
                'AI Estimated Value': '\$0.40',
                'Denomination': 'Dollar',
                'Country': 'USA',
                'valuation_source': 'face_value_floor',
              },
            ),
          ),
        ),
      );
      expect(find.text('\$1.00'), findsOneWidget);
      expect(find.byKey(const Key('valuation_face_value_chip')), findsOneWidget);
    });

    testWidgets('ai_estimate_unconfirmed does not show Face value chip', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CollectionCardValuationRow(
              data: {
                'cpgRetail': 0.0,
                'AI Estimated Value': '\$24.00',
                'Denomination': 'Quarter Dollar',
                'Country': 'USA',
                'valuation_source': 'ai_estimate_unconfirmed',
              },
            ),
          ),
        ),
      );
      expect(find.text('\$24.00'), findsOneWidget);
      expect(find.byKey(const Key('valuation_face_value_chip')), findsNothing);
    });
  });
}
