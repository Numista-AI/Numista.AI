import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/widgets/beta_welcome_dialog.dart';

void main() {
  testWidgets('BetaWelcomeDialog preserves welcome text and removes Beta Checklist UI', (WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: BetaWelcomeDialog(),
        ),
      ),
    );

    expect(find.text('Welcome, Beta Tester! 👋🎉'), findsOneWidget);
    expect(find.text('Founding Beta Member — Free Forever ⭐'), findsOneWidget);
    expect(find.text("Got It, Let's Explore! →"), findsOneWidget);
    expect(find.textContaining('Beta Testing Track'), findsNothing);
    expect(find.textContaining('Beta Checklist'), findsNothing);
  });
}
