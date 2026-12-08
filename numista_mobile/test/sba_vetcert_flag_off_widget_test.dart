import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:numista_ai/config/sba_vetcert_config.dart';
import 'package:numista_ai/config/sba_vetcert_copy.dart';
import 'package:numista_ai/screens/login_screen.dart';
import 'package:numista_ai/screens/our_team_screen.dart';
import 'package:numista_ai/screens/privacy_screen.dart';
import 'package:numista_ai/screens/public_info_screens.dart';
import 'package:numista_ai/screens/terms_screen.dart';

void _assertZeroSbaCertifiedContent(WidgetTester tester) {
  expect(find.byKey(const Key('sba_vetcert_trust_block')), findsNothing);
  expect(find.byKey(const Key('sba_vetcert_footer_block')), findsNothing);
  expect(find.byKey(const Key('sba_vetcert_about_section')), findsNothing);
  expect(find.textContaining('SBA-certified'), findsNothing);
  expect(find.textContaining('Veteran-Owned Small Business'), findsNothing);
  expect(find.textContaining('Service-Disabled'), findsNothing);
  expect(find.textContaining(SbaVetCertCopy.w3Label), findsNothing);
  expect(find.textContaining(SbaVetCertCopy.w9ListedName), findsNothing);
  final networkImgs = find.byWidgetPredicate(
    (w) => w is Image && w.image is NetworkImage && (w.image as NetworkImage).url.contains('sba-icons'),
  );
  expect(networkImgs, findsNothing);
}

final Uint8List _kTransparentPng = Uint8List.fromList(<int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

class _TransparentPngHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _MockPngHttpClient();
}

class _MockPngHttpClient implements HttpClient {
  @override
  bool autoUncompress = true;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async => _MockHttpClientRequest(url);

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async => _MockHttpClientRequest(url);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MockHttpClientRequest implements HttpClientRequest {
  _MockHttpClientRequest(this.uri);

  @override
  final Uri uri;

  @override
  final HttpHeaders headers = _MockHttpHeaders();

  @override
  Future<HttpClientResponse> close() async => _MockHttpClientResponse();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MockHttpClientResponse extends Stream<List<int>> implements HttpClientResponse {
  @override
  int get statusCode => HttpStatus.ok;

  @override
  int get contentLength => _kTransparentPng.length;

  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream<List<int>>.fromIterable(<List<int>>[_kTransparentPng]).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MockHttpHeaders implements HttpHeaders {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('T-SBA-02 Flag OFF Widget Suite (Zero Icon & Zero SBA-certified Copy)', () {
    setUp(() {
      SbaVetCertConfig.instance.setStateForTest(
        SbaVetCertState.off,
        isWebOverride: true,
      );
    });

    tearDown(() {
      SbaVetCertConfig.instance.resetForTest();
    });

    for (final size in const [
      Size(1440, 800),
      Size(1024, 700),
      Size(768, 1024),
      Size(390, 844),
    ]) {
      testWidgets('LoginScreen Flag OFF renders zero SBA icons/copy at ${size.width.toInt()}x${size.height.toInt()}', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(const MaterialApp(home: LoginScreen()));
        await tester.pumpAndSettle();

        _assertZeroSbaCertifiedContent(tester);
        expect(find.text(SbaVetCertCopy.w1), findsOneWidget);
      });
    }

    testWidgets('PublicInfoShell /about & /pricing, TermsScreen, PrivacyScreen, OurTeamScreen Flag OFF', (tester) async {
      await HttpOverrides.runZoned(
        () async {
          tester.view.physicalSize = const Size(1280, 900);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);

          for (final w in const [
            PublicInfoShell(targetRoute: '/about', isSignedInOverride: false),
            PublicInfoShell(targetRoute: '/pricing', isSignedInOverride: false),
            TermsScreen(),
            PrivacyScreen(),
            OurTeamScreen(),
          ]) {
            await tester.pumpWidget(MaterialApp(home: w));
            await tester.pumpAndSettle();
            _assertZeroSbaCertifiedContent(tester);
          }
        },
        createHttpClient: _TransparentPngHttpOverrides().createHttpClient,
      );
    });
  });
}
