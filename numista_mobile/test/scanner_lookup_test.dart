import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/screens/my_collection_screen.dart';
import 'package:numista_ai/services/scanner_lookup_service.dart';
import 'package:numista_ai/widgets/scan_lookup_bar.dart';

void main() {
  test('ScannerCodeParser parses all required box, batch, lot, PCGS, NGC, and SKU codes', () {
    // 1. Box
    final boxQr = ScannerCodeParser.parse('AJBOX:BOX-001');
    expect(boxQr.type, ScannerTargetType.box);
    expect(boxQr.normalizedKey, 'BOX-001');

    final boxBare = ScannerCodeParser.parse('BOX-042');
    expect(boxBare.type, ScannerTargetType.box);
    expect(boxBare.normalizedKey, 'BOX-042');

    // Deep link wrapper (/scan?code=AJBOX:BOX-001)
    final deepScan = ScannerCodeParser.parse('https://numista.ai/scan?code=AJBOX:BOX-001');
    expect(deepScan.type, ScannerTargetType.box);
    expect(deepScan.normalizedKey, 'BOX-001');

    // 2. Batch
    final batchQr = ScannerCodeParser.parse('AJBATCH:sdb_20261214_12345678');
    expect(batchQr.type, ScannerTargetType.batch);
    expect(batchQr.normalizedKey, 'sdb_20261214_12345678');

    // 3. Lot
    final lotQr = ScannerCodeParser.parse('AJLOT:AJ42');
    expect(lotQr.type, ScannerTargetType.lot);
    expect(lotQr.normalizedKey, 'AJ42');

    final lot5 = ScannerCodeParser.parse('AJ10000');
    expect(lot5.type, ScannerTargetType.lot);
    expect(lot5.normalizedKey, 'AJ10000');

    // 4a. 22-digit PCGS ITF barcode
    final pcgs22 = ScannerCodeParser.parse('0100888201650025651776');
    expect(pcgs22.type, ScannerTargetType.pcgsCert);
    expect(pcgs22.normalizedKey, '25651776');
    expect(pcgs22.pcgsSpec, '8882');
    expect(pcgs22.pcgsGrade, '65');

    // 4b. 16-digit legacy PCGS
    final pcgs16 = ScannerCodeParser.parse('8882650025651776');
    expect(pcgs16.type, ScannerTargetType.pcgsCert);
    expect(pcgs16.normalizedKey, '25651776');

    // 4c. Coin.Grade/Cert slash & URL
    final pcgsSlash = ScannerCodeParser.parse('8882.65/25651776');
    expect(pcgsSlash.type, ScannerTargetType.pcgsCert);
    expect(pcgsSlash.normalizedKey, '25651776');

    final pcgsUrl = ScannerCodeParser.parse('https://www.pcgs.com/cert/25651776');
    expect(pcgsUrl.type, ScannerTargetType.pcgsCert);
    expect(pcgsUrl.normalizedKey, '25651776');

    // 5. NGC formats
    final ngcHyphen = ScannerCodeParser.parse('1234567-003');
    expect(ngcHyphen.type, ScannerTargetType.ngcCert);
    expect(ngcHyphen.normalizedKey, '1234567-003');

    final ngcUrl = ScannerCodeParser.parse('https://www.ngccoin.com/certlookup/1234567-003/');
    expect(ngcUrl.type, ScannerTargetType.ngcCert);
    expect(ngcUrl.normalizedKey, '1234567-003');

    final ngc18 = ScannerCodeParser.parse('123456700399999999');
    expect(ngc18.type, ScannerTargetType.ngcCert);
    expect(ngc18.normalizedKey, '1234567-003');

    // 6. Serial / SKU fallback
    final sku = ScannerCodeParser.parse('WL-4806193928');
    expect(sku.type, ScannerTargetType.serialOrSku);
    expect(sku.normalizedKey, 'WL-4806193928');
  });

  test('MyCollectionScreen.matchesCollectionSearchQuery matches scanned PCGS ITF & NGC certs', () {
    final pcgsCoin = <String, dynamic>{
      'Year': '1922',
      'Denomination': 'Dollar',
      'Certification Number': '25651776',
    };
    expect(
      MyCollectionScreen.matchesCollectionSearchQuery(
        pcgsCoin,
        '0100888201650025651776',
      ),
      isTrue,
    );
    expect(
      MyCollectionScreen.matchesCollectionSearchQuery(pcgsCoin, '8882.65/25651776'),
      isTrue,
    );

    final ngcCoin = <String, dynamic>{
      'Year': '1921',
      'Certification Number': '1234567-003',
    };
    expect(
      MyCollectionScreen.matchesCollectionSearchQuery(
        ngcCoin,
        'https://www.ngccoin.com/certlookup/1234567-003/',
      ),
      isTrue,
    );
  });

  testWidgets('ScanLookupBar rejects signed-out callers cleanly', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ScanLookupBar(
              isAuthenticatedOverrideForTest: false,
            ),
          ),
        ),
      ),
    );
    await tester.enterText(find.byKey(const Key('scan_lookup_input')), 'AJBOX:BOX-001');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('scan_auth_required_card')), findsOneWidget);
    expect(find.textContaining('Sign in to scan your collection'), findsOneWidget);
  });

  testWidgets('ScanLookupBar shows clear Not Found card and has zero overflow at 390x844 @ 1.6x', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final fakeSvc = _NotFoundFakeLookupService();
    String? jumpedSearch;

    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.6)),
          child: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(12),
              child: ScanLookupBar(
                service: fakeSvc,
                isAuthenticatedOverrideForTest: true,
                ownerEmailOverrideForTest: 'grokbot@numista.ai',
                onJumpToCollectionSearch: (q, _) => jumpedSearch = q,
              ),
            ),
          ),
        ),
      ),
    );

    await tester.enterText(find.byKey(const Key('scan_lookup_input')), '0100888201650099999999');
    await tester.tap(find.byKey(const Key('scan_lookup_submit_btn')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('scan_not_found_card')), findsOneWidget);
    expect(find.text('Not Found in Your Collection'), findsOneWidget);
    expect(find.textContaining('99999999'), findsWidgets);

    await tester.ensureVisible(find.byKey(const Key('scan_not_found_search_btn')));
    await tester.tap(find.byKey(const Key('scan_not_found_search_btn')));
    await tester.pump();
    expect(jumpedSearch, '99999999');
    expect(tester.takeException(), isNull);
  });
}

class _NotFoundFakeLookupService extends ScannerLookupService {
  @override
  Future<ScannerLookupResult> lookup(
    String rawCode, {
    String? ownerEmailOverride,
  }) async {
    return ScannerLookupResult(
      found: false,
      parsed: ScannerCodeParser.parse(rawCode),
    );
  }
}
