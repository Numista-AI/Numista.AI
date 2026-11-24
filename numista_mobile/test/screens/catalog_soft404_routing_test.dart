import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/routing/public_catalog_route.dart';
import 'package:numista_ai/screens/catalog/catalog_browse_screen.dart';
import 'package:numista_ai/screens/public_info_screens.dart';

Future<void> _pumpCatalogScreen(WidgetTester tester, Widget widget) async {
  await tester.pumpWidget(widget);
  // Allow real async rootBundle.loadString('assets/catalog/catalog_public_v1.json') + 2MB json.decode to complete
  for (var i = 0; i < 200; i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    });
    await tester.pump();
    if (find.byType(CircularProgressIndicator).evaluate().isEmpty) {
      break;
    }
  }
  expect(find.byType(CircularProgressIndicator), findsNothing);
  await tester.pump(const Duration(milliseconds: 100));
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  setUp(() {
    rootBundle.evict('assets/catalog/catalog_public_v1.json');
  });

  group('main.dart Dispatch Route Extraction (MF-4)', () {
    test('extractInitialNac: returns null for bare /catalog', () {
      final uri = Uri.parse('https://numista.ai/catalog');
      expect(extractInitialNac(uri), isNull);
    });

    test('extractInitialNac: parses NAC from /catalog/<nac>', () {
      final uri = Uri.parse(
        'https://numista.ai/catalog/NAC1.CN.US.1D.MORGANSILV.1921.P.BASE.3',
      );
      expect(
        extractInitialNac(uri),
        equals('NAC1.CN.US.1D.MORGANSILV.1921.P.BASE.3'),
      );
    });

    test('extractInitialNac: parses NAC from query parameter ?item=<nac>', () {
      final uri = Uri.parse(
        'https://numista.ai/catalog?item=NAC1.CN.US.1C.LINCOLNCEN.1909.S.BASE.2',
      );
      expect(
        extractInitialNac(uri),
        equals('NAC1.CN.US.1C.LINCOLNCEN.1909.S.BASE.2'),
      );
    });

    test('extractInitialNac: returns null for non-catalog path', () {
      final uri = Uri.parse('https://numista.ai/pricing');
      expect(extractInitialNac(uri), isNull);
    });
  });

  testWidgets('Routing: Catalog loads successfully with light theme', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await _pumpCatalogScreen(
      tester,
      const MaterialApp(
        home: CatalogBrowseScreen(),
      ),
    );

    expect(find.text('Public Catalog'), findsOneWidget);
    expect(find.text('U.S. Numismatics Catalog'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
  });

  testWidgets(
    'Pricing: Renders locked v2.6 schedule, CHRISTMAS2026 sale table, renewal notice, and Why is Gold top tier note',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        const MaterialApp(
          home: PublicInfoShell(targetRoute: '/pricing'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Plans & Pricing'), findsOneWidget);
      expect(find.textContaining('Copper'), findsWidgets);
      expect(find.textContaining('Silver'), findsWidgets);
      expect(find.textContaining('Platinum'), findsWidgets);
      expect(find.textContaining('Gold'), findsWidgets);
      expect(find.textContaining('Lifetime Family Estate'), findsWidgets);
      expect(find.textContaining(r'$500.00'), findsWidgets);
      expect(find.textContaining('CHRISTMAS2026'), findsWidgets);
      expect(find.textContaining('available through Jan 15, 2027'), findsWidgets);
      expect(find.textContaining('Why is Gold our top tier?'), findsOneWidget);
      expect(find.textContaining('Plans TBA'), findsNothing);
    },
  );

  testWidgets('Routing: Valid NAC code auto-selects and displays detail', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await _pumpCatalogScreen(
      tester,
      const MaterialApp(
        home: CatalogBrowseScreen(
          initialNacCode: 'NAC1.CN.US.1D.MORGANSILV.1921.P.BASE.3',
        ),
      ),
    );

    expect(find.text('1921-P Morgan Silver Dollars'), findsWidgets);
  });

  testWidgets('Routing: Unknown NAC code displays persistent in-screen banner', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await _pumpCatalogScreen(
      tester,
      const MaterialApp(
        home: CatalogBrowseScreen(
          initialNacCode: 'NAC1.CN.US.NONEXISTENT.BASE.9',
        ),
      ),
    );

    expect(
      find.textContaining(
        'Reference code "NAC1.CN.US.NONEXISTENT.BASE.9" was not found in the public catalog.',
      ),
      findsOneWidget,
    );
  });
}
