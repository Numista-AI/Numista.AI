import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/main.dart';
import 'package:numista_ai/routing/public_catalog_route.dart';

void main() {
  group('resolveCatalogRoute (F1 Routing Tests)', () {
    test('direct path /catalog', () {
      final info = resolveCatalogRoute(Uri.parse('https://example.com/catalog'));
      expect(info.isCatalog, isTrue);
      expect(info.initialNacCode, isNull);
    });

    test('direct path with NAC code /catalog/NAC1.123', () {
      final info = resolveCatalogRoute(Uri.parse('https://example.com/catalog/NAC1.123'));
      expect(info.isCatalog, isTrue);
      expect(info.initialNacCode, equals('NAC1.123'));
    });

    test('hash fragment #/catalog', () {
      final info = resolveCatalogRoute(Uri.parse('https://example.com/#/catalog'));
      expect(info.isCatalog, isTrue);
      expect(info.initialNacCode, isNull);
    });

    test('hash fragment with NAC code #/catalog/NAC1.123', () {
      final info = resolveCatalogRoute(Uri.parse('https://example.com/#/catalog/NAC1.123'));
      expect(info.isCatalog, isTrue);
      expect(info.initialNacCode, equals('NAC1.123'));
    });

    test('hash fragment with query param #/catalog?item=NAC1.123', () {
      final info = resolveCatalogRoute(Uri.parse('https://example.com/#/catalog?item=NAC1.123'));
      expect(info.isCatalog, isTrue);
      expect(info.initialNacCode, equals('NAC1.123'));
    });

    test('non-catalog route #/claim', () {
      final info = resolveCatalogRoute(Uri.parse('https://example.com/#/claim'));
      expect(info.isCatalog, isFalse);
    });
  });

  group('extractInitialNac deep links', () {
    const realNac = 'NAC1.CN.US.1D.FLOWINGHAI.1795.P.BASE.J';

    test('/catalog/<real NAC>', () {
      expect(
        extractInitialNac(Uri.parse('https://numista.ai/catalog/$realNac')),
        realNac,
      );
    });

    test('/catalog/morgan and /catalog/1', () {
      expect(extractInitialNac(Uri.parse('https://numista.ai/catalog/morgan')), 'morgan');
      expect(extractInitialNac(Uri.parse('https://numista.ai/catalog/1')), '1');
    });

    test('trailing slash is ignored', () {
      expect(extractInitialNac(Uri.parse('https://numista.ai/catalog/morgan/')), 'morgan');
      expect(extractInitialNac(Uri.parse('https://numista.ai/catalog/')), isNull);
    });

    test('encoded code is decoded', () {
      final encoded = Uri.parse(
        'https://numista.ai/catalog/${Uri.encodeComponent('MORGAN 1795')}',
      );
      expect(extractInitialNac(encoded), 'MORGAN 1795');
    });
  });
}
