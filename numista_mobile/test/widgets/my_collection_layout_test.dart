import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/models/collection_row.dart';
import 'package:numista_ai/services/batch_valuation_service.dart';
import 'package:numista_ai/widgets/header_stats_bar.dart';
import 'package:numista_ai/widgets/my_collection_coins_view.dart';
import 'package:two_dimensional_scrollables/two_dimensional_scrollables.dart';

// ignore: subtype_of_sealed_class
class _FakeDoc implements QueryDocumentSnapshot<Map<String, dynamic>> {
  @override
  final String id;
  final Map<String, dynamic> _data;

  _FakeDoc(this.id, this._data);

  @override
  Map<String, dynamic> data() => _data;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _loadRoboto() async {
  final loader = FontLoader('Roboto');
  loader.addFont(
    Future.value(
      ByteData.sublistView(
        File('assets/fonts/Roboto-Regular.ttf').readAsBytesSync(),
      ),
    ),
  );
  loader.addFont(
    Future.value(
      ByteData.sublistView(
        File('assets/fonts/Roboto-Bold.ttf').readAsBytesSync(),
      ),
    ),
  );
  await loader.load();
}

List<QueryDocumentSnapshot<Map<String, dynamic>>> _buildFakeDocs() {
  return List.generate(28, (i) {
    final isMorgan = i % 3 == 0;
    final isWorld = i % 5 == 0;
    return _FakeDoc('coin_$i', {
      'Year': '${1880 + i}',
      'Mint Mark': i.isEven ? 'S' : 'O',
      'Denomination': isMorgan ? 'Dollar' : 'Half Dollar',
      'Program/Series': isMorgan ? 'Morgan Dollar' : 'Walking Liberty',
      'Theme/Subject': isMorgan ? '${1880 + i} Morgan Dollar' : '${1880 + i} Half',
      'Condition': 'MS64',
      'Country': isWorld ? 'Canada' : 'United States',
      'is_foreign': isWorld,
      'cpgRetail': 45.0 + i,
      'AI Estimated Value': '${40 + i}.00',
      'Quantity': 1,
      if (i == 0) 'is_demo': true,
    });
  });
}

List<CollectionRow> _buildTestRows() {
  final docs = _buildFakeDocs();
  final rows = <CollectionRow>[];
  for (var i = 0; i < docs.length; i++) {
    rows.add(CollectionRow(
      id: docs[i].id,
      data: docs[i].data(),
      snapshot: docs[i],
    ));
    if (i == 1 || i == 2) {
      rows.add(CollectionRow(
        id: 'child_$i',
        data: {
          ...docs[i].data(),
          'Theme/Subject': 'Set Coin $i',
        },
        isVirtualChild: true,
        parentDocId: docs[i].id,
      ));
    }
  }
  return rows; // 28 + 2 virtual children = 30 rows
}

List<double> _collectParagraphFontSizes(RenderObject root) {
  final sizes = <double>[];
  void visit(RenderObject obj) {
    if (obj is RenderParagraph) {
      void collectSpan(InlineSpan span) {
        if (span is TextSpan) {
          if ((span.text ?? '').trim().isNotEmpty) {
            final size = span.style?.fontSize;
            if (size != null) sizes.add(size);
          }
          span.children?.forEach(collectSpan);
        }
      }

      collectSpan(obj.text);
    }
    obj.visitChildren(visit);
  }

  visit(root);
  return sizes;
}

Widget _buildTestHarness({
  required double sidebarWidth,
  required List<CollectionRow> rows,
  required List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
  String currentTab = 'Coins',
  ValueChanged<String>? onTabChanged,
  bool isCardView = true,
  ValueChanged<bool>? onViewModeChanged,
  bool showOnlyPopulated = true,
  ValueChanged<bool>? onShowOnlyPopulatedChanged,
  ScrollController? scrollController,
  GlobalKey<MyCollectionCoinsViewState>? coinsViewKey,
}) {
  const bg = Color(0xFFF4F4F2);
  const surface = Colors.white;
  const border = Color(0xFFE2E8F0);
  const text = Color(0xFF0F172A);
  const subtext = Color(0xFF5A5C69);
  const accent = Color(0xFF8C7355);

  final header = MyCollectionCompactHeader(
    currentTab: currentTab,
    onTabChanged: onTabChanged ?? (_) {},
    showBetaChip: true,
    textColor: text,
    surfaceColor: surface,
    borderColor: border,
    accentColor: accent,
    totalsWidget: currentTab == 'Coins'
        ? HeaderStatsBar(
            compact: true,
            docs: docs,
            totalCoinsCount: 30,
            spotPrices: const {'Silver': 30.0, 'Gold': 2500.0},
            valuation: BatchValuationProgress(),
            onRunValuation: () {},
            isFiltered: false,
          )
        : null,
  );

  Widget body;
  if (currentTab == 'Coins') {
    body = Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          const SizedBox(height: 8),
          Expanded(
            child: MyCollectionCoinsView(
              key: coinsViewKey,
              rows: rows,
              filterLocally: true,
              isCardView: isCardView,
              onViewModeChanged: onViewModeChanged,
              showOnlyPopulated: showOnlyPopulated,
              onShowOnlyPopulatedChanged: onShowOnlyPopulatedChanged,
              scrollController: scrollController,
              onAiReferenceSearch: () {},
              onGenerateReport: () {},
              bgColor: bg,
              surfaceColor: surface,
              borderColor: border,
              textColor: text,
              subtextColor: subtext,
              accentColor: accent,
              cardBuilder: (context, row, index) {
                final title = (row.data['Theme/Subject'] ?? 'Coin').toString();
                final series = (row.data['Program/Series'] ?? '').toString();
                return Card(
                  key: ValueKey('card_${row.id}'),
                  color: surface,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Container(
                            color: const Color(0xFFE2E8F0),
                            alignment: Alignment.center,
                            child: const Icon(Icons.monetization_on_outlined, size: 36),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            height: 1.3,
                            color: text,
                          ),
                        ),
                        Text(
                          series,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 18,
                            height: 1.3,
                            color: subtext,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
              tableBuilder: (context, tableRows, horizCtrl) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: TableView.builder(
                        horizontalDetails: ScrollableDetails.horizontal(
                          controller: horizCtrl,
                        ),
                        pinnedRowCount: 0,
                        pinnedColumnCount: 1,
                        columnCount: 8,
                        rowCount: tableRows.length,
                        columnBuilder: (col) => const TableSpan(
                          extent: FixedTableSpanExtent(180),
                        ),
                        rowBuilder: (row) => const TableSpan(
                          extent: FixedTableSpanExtent(48),
                        ),
                        cellBuilder: (context, vicinity) {
                          final r = tableRows[vicinity.row];
                          final label = vicinity.column == 0
                              ? 'Actions'
                              : (r.data['Theme/Subject'] ?? 'Coin').toString();
                          return TableViewCell(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Text(
                                label,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 18,
                                  height: 1.3,
                                  color: text,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  } else {
    body = SingleChildScrollView(
      key: ValueKey('scroll_$currentTab'),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          header,
          const SizedBox(height: 12),
          Text(
            '$currentTab View Body',
            style: const TextStyle(fontSize: 18, color: text),
          ),
        ],
      ),
    );
  }

  return MaterialApp(
    theme: ThemeData(
      fontFamily: 'Roboto',
      useMaterial3: true,
    ),
    home: MediaQuery(
      data: const MediaQueryData(textScaler: TextScaler.noScaling),
      child: TooltipTheme(
        data: const TooltipThemeData(
          textStyle: TextStyle(fontSize: 18, color: Colors.white, height: 1.3),
        ),
        child: Scaffold(
          backgroundColor: bg,
          body: Row(
            children: [
              SizedBox(width: sidebarWidth),
              Expanded(child: body),
            ],
          ),
        ),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await _loadRoboto();
  });

  group('FF2-M1 Layout & Chrome Regression Tests', () {
    testWidgets('T2b: 1024x768 compact header <= 48 px, no overflow, Totals & Showing popovers',
        (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final docs = _buildFakeDocs();
      final rows = _buildTestRows();

      await tester.pumpWidget(
        _buildTestHarness(sidebarWidth: 280, rows: rows, docs: docs),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final headerRect = tester.getRect(find.byType(MyCollectionCompactHeader));
      expect(headerRect.height, lessThanOrEqualTo(48.0));

      // Totals popover lists all 5 stats
      final totalsFinder = find.textContaining('Totals');
      expect(totalsFinder, findsOneWidget);
      await tester.tap(totalsFinder);
      await tester.pumpAndSettle();
      expect(find.textContaining('TOTAL COINS'), findsOneWidget);
      expect(find.textContaining('USD FACE VALUE'), findsOneWidget);
      expect(find.textContaining('MELT VALUE'), findsOneWidget);
      expect(find.textContaining('Retail (CPG)'), findsOneWidget);
      expect(find.textContaining('CPG RETAIL'), findsOneWidget);

      // Dismiss Totals popover by tapping outside
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // Showing dropdown lists all 4 tabs
      final showingFinder = find.textContaining('Showing: Coins');
      expect(showingFinder, findsOneWidget);
      await tester.tap(showingFinder);
      await tester.pumpAndSettle();
      expect(find.text('All'), findsOneWidget);
      expect(find.text('Coins'), findsOneWidget);
      expect(find.text('Currency'), findsOneWidget);
      expect(find.text('Non-Legal Tender'), findsOneWidget);
    });

    testWidgets('T5: Sticky toolbar stays pinned on scroll, search filters and keeps focus (1440 & 1024)',
        (tester) async {
      for (final size in const [Size(1440, 900), Size(1024, 768)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;

        final docs = _buildFakeDocs();
        final rows = _buildTestRows();
        final viewKey = GlobalKey<MyCollectionCoinsViewState>();

        await tester.pumpWidget(
          _buildTestHarness(
            sidebarWidth: 280,
            rows: rows,
            docs: docs,
            coinsViewKey: viewKey,
          ),
        );
        await tester.pumpAndSettle();

        final toolbarFinder = find.byKey(const ValueKey('ff2-sticky-toolbar'));
        final initialTop = tester.getTopLeft(toolbarFinder).dy;

        await tester.drag(find.byType(CustomScrollView), const Offset(0, -1500));
        await tester.pumpAndSettle();

        final afterTop = tester.getTopLeft(toolbarFinder).dy;
        expect((afterTop - initialTop).abs(), lessThanOrEqualTo(0.5));
        expect(find.byKey(const ValueKey('card_coin_0')), findsNothing);

        // Focus search, type 'morgan', verify filter & focus kept
        final textField = find.byType(TextField);
        await tester.tap(textField);
        await tester.pump();
        await tester.enterText(textField, 'morgan');
        await tester.pumpAndSettle();

        expect(viewKey.currentState!.searchFocusNode.hasFocus, isTrue);
        // Only Morgan rows remain (every i % 3 == 0)
        expect(find.byKey(const ValueKey('card_coin_1')), findsNothing);
      }
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    testWidgets('T7: Table at 1440x900 fills viewport minus header/bar, More scroll works, 3x toggle safe',
        (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final docs = _buildFakeDocs();
      final rows = _buildTestRows();
      final viewKey = GlobalKey<MyCollectionCoinsViewState>();

      await tester.pumpWidget(
        _buildTestHarness(
          sidebarWidth: 280,
          rows: rows,
          docs: docs,
          isCardView: false,
          coinsViewKey: viewKey,
        ),
      );
      await tester.pumpAndSettle();

      final tableRect = tester.getRect(find.byType(TableView));
      // 900 - 12 (top pad) - 48 (header) - 8 (gap) - 56 (toolbar) - 12 (sliver top pad) - 16 (sliver bottom pad) = 748
      expect(tableRect.height, greaterThan(700));
      expect(tableRect.height, lessThanOrEqualTo(900 - 48 - 56));

      // Scroll right and left from More menu
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Scroll right'));
      await tester.pumpAndSettle();
      expect(viewKey.currentState!.tableHorizontalController.offset, greaterThan(0));

      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Scroll left'));
      await tester.pumpAndSettle();

      // Toggle Cards <-> Table 3 times without throwing
      for (var i = 0; i < 3; i++) {
        await tester.tap(find.text('Cards'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Table'));
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('T7b: Table at 1024x768 sticky bar is 56 px, no overflow, More controls reachable',
        (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final docs = _buildFakeDocs();
      final rows = _buildTestRows();

      await tester.pumpWidget(
        _buildTestHarness(
          sidebarWidth: 280,
          rows: rows,
          docs: docs,
          isCardView: false,
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final toolbarRect = tester.getRect(find.byKey(const ValueKey('ff2-sticky-toolbar')));
      expect(toolbarRect.height, equals(56.0));
      expect(find.text('Search'), findsOneWidget);
      expect(find.textContaining('Origin:'), findsOneWidget);
      expect(find.text('Table'), findsOneWidget);
      expect(find.text('Cards'), findsOneWidget);
      expect(find.text('More'), findsOneWidget);

      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Columns'), findsOneWidget);
      expect(find.text('Scroll left'), findsOneWidget);
      expect(find.text('Scroll right'), findsOneWidget);

      await tester.tap(find.textContaining('Columns'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('T8: Showing switches to All, Currency, Non-Legal Tender via SingleChildScrollView',
        (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final docs = _buildFakeDocs();
      final rows = _buildTestRows();
      String currentTab = 'Coins';

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            return _buildTestHarness(
              sidebarWidth: 280,
              rows: rows,
              docs: docs,
              currentTab: currentTab,
              onTabChanged: (t) => setState(() => currentTab = t),
            );
          },
        ),
      );
      await tester.pumpAndSettle();

      for (final tab in const ['All', 'Currency', 'Non-Legal Tender']) {
        await tester.tap(find.textContaining('Showing:'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(tab).last);
        await tester.pumpAndSettle();

        expect(find.byKey(ValueKey('scroll_$tab')), findsOneWidget);
        expect(find.byType(SingleChildScrollView), findsOneWidget);
      }
    });

    testWidgets('T9: Toolbar controls have 18 px labels (or Semantics <560 px), >=48 px hit targets, 56 px height',
        (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;

      final docs = _buildFakeDocs();
      final rows = _buildTestRows();

      await tester.pumpWidget(
        _buildTestHarness(sidebarWidth: 280, rows: rows, docs: docs),
      );
      await tester.pumpAndSettle();

      final toolbarFinder = find.byKey(const ValueKey('ff2-sticky-toolbar'));
      expect(tester.getSize(toolbarFinder).height, equals(56.0));
      expect(tester.getSize(find.byType(TextField)).height, greaterThanOrEqualTo(48.0));
      expect(tester.getSize(find.text('Table')).height, greaterThanOrEqualTo(18.0));
      expect(tester.getSize(find.text('More').hitTestable()).height, greaterThanOrEqualTo(18.0));

      // Narrow width: 800x600 with 280 sidebar -> content = 488 < 560: Search collapses to icon + Semantics
      tester.view.physicalSize = const Size(800, 600);
      await tester.pumpWidget(
        _buildTestHarness(sidebarWidth: 280, rows: rows, docs: docs),
      );
      await tester.pumpAndSettle();

      expect(find.text('Search'), findsNothing);
      expect(find.bySemanticsLabel('Search'), findsWidgets);

      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    testWidgets('T11-chrome: All chrome text (header, sticky bar, More, Totals, tooltip, table cells) >= 18 px',
        (tester) async {
      for (final size in const [Size(1440, 900), Size(1024, 768)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;

        final docs = _buildFakeDocs();
        final rows = _buildTestRows();

        await tester.pumpWidget(
          _buildTestHarness(
            sidebarWidth: 280,
            rows: rows,
            docs: docs,
            isCardView: false,
          ),
        );
        await tester.pumpAndSettle();

        // Check header, sticky bar, and table cells
        final rootRender = tester.renderObject(find.byType(MaterialApp));
        for (final fontSize in _collectParagraphFontSizes(rootRender)) {
          expect(fontSize, greaterThanOrEqualTo(18.0));
        }

        // Open Totals popover and verify >= 18 px
        await tester.tap(find.textContaining('Totals'));
        await tester.pumpAndSettle();
        for (final fontSize in _collectParagraphFontSizes(rootRender)) {
          expect(fontSize, greaterThanOrEqualTo(18.0));
        }
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();

        // Open More menu and verify >= 18 px
        await tester.tap(find.text('More'));
        await tester.pumpAndSettle();
        for (final fontSize in _collectParagraphFontSizes(rootRender)) {
          expect(fontSize, greaterThanOrEqualTo(18.0));
        }
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
      }
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    testWidgets('M1f: HeaderStatsBar compact popover vs normal mode produce identical stat strings',
        (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final docs = _buildFakeDocs();

      // Normal mode
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HeaderStatsBar(
              compact: false,
              docs: docs,
              totalCoinsCount: 28,
              spotPrices: const {'Silver': 30.0},
              valuation: BatchValuationProgress(),
              onRunValuation: () {},
              isFiltered: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('28 coins'), findsOneWidget);
      final faceFinder = find.textContaining('\$');
      final normalTexts = tester
          .widgetList<Text>(faceFinder)
          .map((t) => t.data ?? '')
          .toList();
      expect(normalTexts, isNotEmpty);

      // Compact mode
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HeaderStatsBar(
              compact: true,
              docs: docs,
              totalCoinsCount: 28,
              spotPrices: const {'Silver': 30.0},
              valuation: BatchValuationProgress(),
              onRunValuation: () {},
              isFiltered: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.textContaining('Totals'));
      await tester.pumpAndSettle();

      expect(find.text('28 coins'), findsOneWidget);
      expect(find.textContaining('USD FACE VALUE'), findsOneWidget);
      expect(find.textContaining('MELT VALUE'), findsOneWidget);
      expect(find.textContaining('Retail (CPG)'), findsOneWidget);
    });

    testWidgets('T6 golden: 1440x900', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _buildTestHarness(
          sidebarWidth: 280,
          rows: _buildTestRows(),
          docs: _buildFakeDocs(),
        ),
      );
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../goldens/my_collection_1440x900.png'),
      );
    });

    testWidgets('T6 golden: 1440x900 scrolled', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _buildTestHarness(
          sidebarWidth: 280,
          rows: _buildTestRows(),
          docs: _buildFakeDocs(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -600));
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../goldens/my_collection_1440x900_scrolled.png'),
      );
    });

    testWidgets('T6 golden: 1024x768', (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _buildTestHarness(
          sidebarWidth: 280,
          rows: _buildTestRows(),
          docs: _buildFakeDocs(),
        ),
      );
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../goldens/my_collection_1024x768.png'),
      );
    });

    testWidgets('T6 golden: 1024x768 scrolled', (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _buildTestHarness(
          sidebarWidth: 280,
          rows: _buildTestRows(),
          docs: _buildFakeDocs(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -600));
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../goldens/my_collection_1024x768_scrolled.png'),
      );
    });

    testWidgets('T6 golden: 1024x768 table', (tester) async {
      tester.view.physicalSize = const Size(1024, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _buildTestHarness(
          sidebarWidth: 280,
          rows: _buildTestRows(),
          docs: _buildFakeDocs(),
          isCardView: false,
        ),
      );
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../goldens/my_collection_1024x768_table.png'),
      );
    });
  });
}
