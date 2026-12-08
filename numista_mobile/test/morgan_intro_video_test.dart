import 'dart:convert';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:numista_ai/screens/ai_chat_screen.dart';
import 'package:numista_ai/screens/home_dashboard.dart';
import 'package:numista_ai/screens/login_screen.dart';
import 'package:numista_ai/screens/our_team_screen.dart';
import 'package:numista_ai/screens/public_info_screens.dart';
import 'package:numista_ai/services/display_preferences_service.dart';
import 'package:numista_ai/services/guest_seed_service.dart';
import 'package:numista_ai/services/morgan_prefs.dart';
import 'package:numista_ai/services/morgan_proactive_rescue_observer.dart';
import 'package:numista_ai/services/morgan_screen_state_registry.dart';
import 'package:numista_ai/utils/wcag_contrast.dart';
import 'package:numista_ai/widgets/morgan_intro_video.dart';
import 'package:numista_ai/widgets/morgan_intro_video_frame_stub.dart';

const _frameKey = Key('morgan_intro_video_frame');
const _playKey = Key('morgan_intro_play_button');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupFirebaseCoreMocks();

  setUpAll(() async {
    await Firebase.initializeApp();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    GuestSeedService.setDemoActiveForTest(false);
    DisplayPreferencesService.instance.resetForTest(initialValue: true);
  });

  tearDown(() {
    GuestSeedService.setDemoActiveForTest(false);
    MorganScreenStateRegistry.instance.resetForTesting();
    MorganProactiveRescueObserver.instance.resetForTesting();
  });

  group('T1 copy and brand', () {
    test('exact strings', () {
      expect(MorganIntroVideoSpec.heading, 'Meet Morgan — 30 seconds');
      expect(
        MorganIntroVideoSpec.playLabel,
        'Play: Meet Morgan, 30 second introduction',
      );
      expect(
        MorganIntroVideoSpec.iframeTitle,
        "Hi, I'm Morgan: a 30 second introduction to Numista.Ai",
      );
      expect(
        MorganIntroVideoSpec.aiCaption,
        'Brought to life with AI \u2014 Morgan and his family are AI-generated; the coins and collections are real.',
      );
      expect(MorganIntroVideoSpec.startFreeLabel, 'Start free');
      expect(MorganIntroVideoSpec.closeLabel, 'Close video');
    });

    test('new files stay inside the brand rules', () {
      final files = [
        'lib/widgets/morgan_intro_video.dart',
        'lib/widgets/morgan_intro_video_frame.dart',
        'lib/widgets/morgan_intro_video_frame_web.dart',
        'lib/widgets/morgan_intro_video_frame_stub.dart',
      ];
      final emoji = RegExp(
        r'[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}]',
        unicode: true,
      );
      final pronouns = RegExp(
        r'\b(she|her|hers|herself)\b',
        caseSensitive: false,
      );
      final banned = RegExp(
        r'\b(values|protects|appraises)\b',
        caseSensitive: false,
      );
      final models = RegExp(
        r'\b(gemini|gpt|claude|llama|openai)\b',
        caseSensitive: false,
      );
      final currency = RegExp(
        r'\$\s*\d|\b\d[\d,]*(?:\.\d+)?\s*(?:usd|dollars|cents)\b',
        caseSensitive: false,
      );
      for (final path in files) {
        final src = File(path).readAsStringSync();
        final withoutInterpolation = src.replaceAll(RegExp(r'\$\{[^}]+\}'), '');
        expect(withoutInterpolation.contains(r'$'), isFalse, reason: path);
        expect(currency.hasMatch(src), isFalse, reason: path);
        expect(banned.hasMatch(src), isFalse, reason: path);
        expect(emoji.hasMatch(src), isFalse, reason: path);
        expect(models.hasMatch(src), isFalse, reason: path);
        expect(pronouns.hasMatch(src), isFalse, reason: path);
        expect(src.contains('i.ytimg.com'), isFalse, reason: path);
        expect(src.contains('youtube.com/embed'), isFalse, reason: path);
      }
    });
  });

  group('T2 id rules', () {
    test('configured only for a fresh 11-character id', () {
      expect(MorganIntroVideoSpec.isConfiguredId('VIDEO_ID_PENDING'), isFalse);
      expect(MorganIntroVideoSpec.isConfiguredId('dwq2cQpIZ0Q'), isFalse);
      expect(MorganIntroVideoSpec.isConfiguredId('short'), isFalse);
      expect(MorganIntroVideoSpec.isConfiguredId('abcDEFghi12'), isTrue);
      expect(MorganIntroVideoSpec.isConfiguredId('dlxqPNNX7lY'), isTrue);
      expect(MorganIntroVideoSpec.videoId, 'dlxqPNNX7lY');
      expect(MorganIntroVideoSpec.videoId, isNot('dwq2cQpIZ0Q'));
      expect(MorganIntroVideoSpec.isConfigured, isTrue);
    });

    testWidgets('override hides a bad id and shows a valid one', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(
          const MorganIntroVideo(
            surface: MorganIntroVideoSurface.landing,
            variant: MorganIntroVideoVariant.inline,
            videoIdOverride: 'VIDEO_ID_PENDING',
          ),
        ),
      );
      expect(find.text(MorganIntroVideoSpec.heading), findsNothing);
      expect(find.byKey(_frameKey), findsNothing);

      await tester.pumpWidget(
        _app(
          const MorganIntroVideo(
            surface: MorganIntroVideoSurface.landing,
            variant: MorganIntroVideoVariant.compact,
            videoIdOverride: 'dwq2cQpIZ0Q',
          ),
        ),
      );
      expect(find.text(MorganIntroVideoSpec.heading), findsNothing);

      await tester.pumpWidget(
        _app(
          const MorganIntroVideo(
            surface: MorganIntroVideoSurface.features,
            variant: MorganIntroVideoVariant.inline,
            videoIdOverride: 'abcDEFghi12',
          ),
        ),
      );
      expect(find.text(MorganIntroVideoSpec.heading), findsOneWidget);
    });
  });

  group('T3 no iframe before tap', () {
    testWidgets('every surface starts on the poster', (tester) async {
      const cases = <(MorganIntroVideoSurface, MorganIntroVideoVariant)>[
        (MorganIntroVideoSurface.landing, MorganIntroVideoVariant.inline),
        (MorganIntroVideoSurface.landing, MorganIntroVideoVariant.compact),
        (MorganIntroVideoSurface.demoVault, MorganIntroVideoVariant.compact),
        (MorganIntroVideoSurface.askMorgan, MorganIntroVideoVariant.compact),
        (MorganIntroVideoSurface.features, MorganIntroVideoVariant.inline),
        (MorganIntroVideoSurface.features, MorganIntroVideoVariant.compact),
        (MorganIntroVideoSurface.ourTeam, MorganIntroVideoVariant.inline),
      ];
      for (final entry in cases) {
        await tester.pumpWidget(
          _app(
            MorganIntroVideo(
              surface: entry.$1,
              variant: entry.$2,
              onDismiss: entry.$1 == MorganIntroVideoSurface.askMorgan
                  ? () {}
                  : null,
            ),
          ),
        );
        await tester.pump();
        expect(find.byKey(_frameKey), findsNothing, reason: entry.$1.name);
        expect(find.byType(Dialog), findsNothing, reason: entry.$1.name);
        expect(_hasPoster(tester), isTrue, reason: entry.$1.name);
      }
    });
  });

  group('T4 tap behavior', () {
    testWidgets('inline swaps the poster for the frame', (tester) async {
      await tester.pumpWidget(
        _app(
          const MorganIntroVideo(
            surface: MorganIntroVideoSurface.landing,
            variant: MorganIntroVideoVariant.inline,
            maxWidth: 220,
          ),
        ),
      );
      await tester.tap(find.byKey(_playKey));
      await tester.pump();
      expect(find.byKey(_frameKey), findsOneWidget);
      expect(_hasPoster(tester), isFalse);
    });

    testWidgets('compact dialog closes by button, escape, and barrier', (
      tester,
    ) async {
      await _view(tester, const Size(800, 600));
      await tester.pumpWidget(
        _app(
          const MorganIntroVideo(
            surface: MorganIntroVideoSurface.demoVault,
            variant: MorganIntroVideoVariant.compact,
          ),
        ),
      );

      Future<void> open() async {
        await tester.tap(find.byKey(_playKey));
        await tester.pumpAndSettle();
        expect(find.byKey(_frameKey), findsOneWidget);
        expect(find.text(MorganIntroVideoSpec.closeLabel), findsOneWidget);
      }

      await open();
      await tester.tap(find.text(MorganIntroVideoSpec.closeLabel));
      await tester.pumpAndSettle();
      expect(find.byKey(_frameKey), findsNothing);

      await open();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(_frameKey), findsNothing);

      await open();
      await tester.tapAt(const Offset(4, 4));
      await tester.pumpAndSettle();
      expect(find.byKey(_frameKey), findsNothing);
    });
  });

  group('T5 URL and iframe contract', () {
    test('builder adds autoplay only after a tap', () {
      final before = MorganIntroVideoSpec.embedUrl(
        'dlxqPNNX7lY',
        autoplayAfterTap: false,
      );
      final after = MorganIntroVideoSpec.embedUrl(
        'dlxqPNNX7lY',
        autoplayAfterTap: true,
      );
      expect(before.contains('autoplay'), isFalse);
      expect(before, 'https://www.youtube-nocookie.com/embed/dlxqPNNX7lY');
      expect(after.contains('autoplay=1'), isTrue);
      expect(after.contains('www.youtube-nocookie.com'), isTrue);
      expect(after.contains('rel=0'), isTrue);
      expect(after.contains('youtube.com/embed'), isFalse);
      expect(
        after.startsWith('https://www.youtube-nocookie.com/embed/'),
        isTrue,
      );
    });

    test('web frame source matches the iframe contract', () {
      final widgetSrc = File(
        'lib/widgets/morgan_intro_video.dart',
      ).readAsStringSync();
      final webSrc = File(
        'lib/widgets/morgan_intro_video_frame_web.dart',
      ).readAsStringSync();
      expect('autoplay=1'.allMatches(widgetSrc).length, 1);
      expect(webSrc.contains('autoplay=1'), isFalse);
      expect(
        webSrc.contains(
          'autoplay; encrypted-media; picture-in-picture; fullscreen; web-share',
        ),
        isTrue,
      );
      expect(webSrc.contains('strict-origin-when-cross-origin'), isTrue);
      expect(webSrc.contains('allowFullscreen'), isTrue);
      expect(webSrc.contains('numista-morgan-intro-yt'), isTrue);
      expect(webSrc.contains('youtube.com/embed'), isFalse);
      expect(webSrc.contains('i.ytimg.com'), isFalse);
    });
  });

  group('T6 CSP', () {
    test('frame-src gains only the nocookie origin', () {
      final json =
          jsonDecode(File('firebase.json').readAsStringSync())
              as Map<String, dynamic>;
      final headers =
          (json['hosting'] as Map<String, dynamic>)['headers'] as List<dynamic>;
      Map<String, dynamic>? star;
      for (final block in headers) {
        final map = block as Map<String, dynamic>;
        if (map['source'] == '**') star = map;
      }
      expect(star, isNotNull);
      final headerList = star!['headers'] as List<dynamic>;
      final csp =
          headerList.cast<Map<String, dynamic>>().firstWhere(
                (h) => h['key'] == 'Content-Security-Policy',
              )['value']
              as String;
      final directives = <String, String>{};
      for (final part in csp.split(';')) {
        final trimmed = part.trim();
        final space = trimmed.indexOf(' ');
        directives[trimmed.substring(0, space)] = trimmed.substring(space + 1);
      }
      final frame = directives['frame-src']!.split(' ');
      expect(
        frame.where((t) => t == 'https://www.youtube-nocookie.com').length,
        1,
      );
      expect(frame.contains('https://accounts.google.com'), isTrue);
      expect(frame.contains('https://*.firebaseapp.com'), isTrue);
      expect(frame.contains('https://www.youtube.com'), isFalse);
      expect(frame.any((t) => t.contains('*.youtube.com')), isFalse);
      expect(directives['img-src']!.contains('ytimg'), isFalse);

      const expected = <String, String>{
        'default-src':
            "'self' https://*.googleapis.com https://*.gstatic.com https://www.gstatic.com https://*.firebaseapp.com https://*.firebase.com https://storage.googleapis.com https://*.run.app",
        'script-src':
            "'self' 'unsafe-inline' 'unsafe-eval' blob: https://apis.google.com https://*.googleapis.com https://*.gstatic.com https://www.gstatic.com https://*.run.app",
        'worker-src': "blob: 'self'",
        'style-src':
            "'self' 'unsafe-inline' https://fonts.googleapis.com https://*.gstatic.com",
        'font-src':
            "'self' https://fonts.gstatic.com https://*.gstatic.com data:",
        'img-src':
            "'self' data: blob: https://storage.googleapis.com https://firebasestorage.googleapis.com https://*.googleusercontent.com https://*.gstatic.com https://*.run.app https://upload.wikimedia.org https://commons.wikimedia.org https://*.wikimedia.org https://images.metmuseum.org https://numismatics.org",
        'connect-src':
            "'self' blob: https://*.googleapis.com https://*.gstatic.com https://www.gstatic.com https://*.firebaseio.com wss://*.firebaseio.com https://firestore.googleapis.com https://identitytoolkit.googleapis.com https://accounts.google.com https://*.run.app https://numista-backend-568985927038.us-central1.run.app https://localhost:5000 https://upload.wikimedia.org https://commons.wikimedia.org https://*.wikimedia.org https://images.metmuseum.org https://numismatics.org",
        'frame-src':
            "'self' https://apis.google.com https://accounts.google.com https://*.google.com https://*.firebaseapp.com https://*.run.app https://www.youtube-nocookie.com",
      };
      expect(directives, expected);
    });
  });

  group('T7 landing placement', () {
    testWidgets('desktop order is bullets, video, stats', (tester) async {
      await _view(tester, const Size(1280, 800));
      await tester.pumpWidget(_app(const LoginScreen()));
      await _settle(tester);
      final bullet = tester
          .getTopLeft(
            find.text('Morgan AI numismatic assistant — research any coin'),
          )
          .dy;
      final video = tester
          .getTopLeft(find.text(MorganIntroVideoSpec.heading))
          .dy;
      final stats = tester.getTopLeft(find.text('U.S. & World')).dy;
      expect(bullet, lessThan(video));
      expect(video, lessThan(stats));
    });

    testWidgets('phone order is header, card, sign in', (tester) async {
      await _view(tester, const Size(390, 844));
      await tester.pumpWidget(_app(const LoginScreen()));
      await _settle(tester);
      final title = tester.getTopLeft(find.text('NUMISTA.AI')).dy;
      final video = tester
          .getTopLeft(find.text(MorganIntroVideoSpec.heading))
          .dy;
      final signIn = tester.getTopLeft(find.text('Sign In')).dy;
      expect(title, lessThan(video));
      expect(video, lessThan(signIn));
    });

    testWidgets('no overflow at the landing sizes', (tester) async {
      final sizes = <Size>[
        const Size(1280, 800),
        const Size(1440, 860),
        const Size(390, 844),
        const Size(360, 680),
      ];
      for (final size in sizes) {
        await _view(tester, size);
        await tester.pumpWidget(_app(const LoginScreen()));
        await _settle(tester);
        expect(tester.takeException(), isNull, reason: size.toString());
      }
      await _view(tester, const Size(360, 680));
      for (final scale in <double>[1.3, 1.6]) {
        await tester.pumpWidget(_app(const LoginScreen(), textScale: scale));
        await _settle(tester);
        expect(tester.takeException(), isNull, reason: 'text scale $scale');
      }
    });
  });

  group('T8 Demo Vault', () {
    testWidgets('card is first in demo and absent when signed in', (
      tester,
    ) async {
      await _view(tester, const Size(1280, 900));
      GuestSeedService.setDemoActiveForTest(true);
      await tester.pumpWidget(
        _app(Scaffold(body: HomeDashboard(testStream: _emptyHome()))),
      );
      await _settle(tester);
      expect(find.text(MorganIntroVideoSpec.heading), findsOneWidget);
      final video = tester
          .getTopLeft(find.text(MorganIntroVideoSpec.heading))
          .dy;
      final ask = tester.getTopLeft(find.text('Ask Morgan')).dy;
      expect(video, lessThan(ask));

      GuestSeedService.setDemoActiveForTest(false);
      await tester.pumpWidget(
        _app(Scaffold(body: HomeDashboard(testStream: _emptyHome()))),
      );
      await _settle(tester);
      expect(find.text(MorganIntroVideoSpec.heading), findsNothing);
      expect(find.text('Ask Morgan'), findsOneWidget);
    });
  });

  group('T9 Ask Morgan welcome', () {
    testWidgets('dismiss sits inside the card and hides it', (tester) async {
      await _view(tester, const Size(800, 900));
      GuestSeedService.setDemoActiveForTest(true);
      await tester.pumpWidget(
        _app(const Scaffold(body: AiChatScreen(testSkipFirebase: true))),
      );
      await _settle(tester);
      expect(find.text(MorganIntroVideoSpec.heading), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(MorganIntroVideo),
          matching: find.byTooltip(MorganIntroVideoSpec.dismissTooltip),
        ),
        findsOneWidget,
      );
      final video = tester
          .getTopLeft(find.text(MorganIntroVideoSpec.heading))
          .dy;
      final pills = tester.getTopLeft(find.text('Try asking:')).dy;
      expect(video, lessThan(pills));

      await tester.tap(find.byTooltip(MorganIntroVideoSpec.dismissTooltip));
      await _settle(tester);
      expect(find.text(MorganIntroVideoSpec.heading), findsNothing);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(MorganPrefs.introVideoSeenKey), isTrue);
      expect(MorganPrefs.introVideoSeenKey, 'morgan_intro_video_seen_v1');

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        _app(const Scaffold(body: AiChatScreen(testSkipFirebase: true))),
      );
      await _settle(tester);
      expect(find.text(MorganIntroVideoSpec.heading), findsNothing);
      await _releaseChat(tester);
    });

    testWidgets('absent when the seen flag is already set', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        MorganPrefs.introVideoSeenKey: true,
      });
      GuestSeedService.setDemoActiveForTest(true);
      await _view(tester, const Size(800, 900));
      await tester.pumpWidget(
        _app(const Scaffold(body: AiChatScreen(testSkipFirebase: true))),
      );
      await _settle(tester);
      expect(find.text(MorganIntroVideoSpec.heading), findsNothing);
      expect(find.text('Try asking:'), findsOneWidget);
      await _releaseChat(tester);
    });

    testWidgets('absent when the visitor is not in Demo Vault', (tester) async {
      GuestSeedService.setDemoActiveForTest(false);
      await _view(tester, const Size(800, 900));
      await tester.pumpWidget(
        _app(const Scaffold(body: AiChatScreen(testSkipFirebase: true))),
      );
      await _settle(tester);
      expect(find.text(MorganIntroVideoSpec.heading), findsNothing);
      await _releaseChat(tester);
    });

    testWidgets('360 px at text scale 1.6 does not overflow', (tester) async {
      await _view(tester, const Size(360, 680));
      final watch = _watchOverflows();
      await tester.pumpWidget(
        _app(
          MorganIntroVideo(
            surface: MorganIntroVideoSurface.askMorgan,
            variant: MorganIntroVideoVariant.compact,
            onDismiss: () {},
          ),
          textScale: 1.6,
        ),
      );
      await tester.pump();
      watch.stop();
      expect(
        watch.errors,
        isEmpty,
        reason: watch.errors.map((e) => e.exceptionAsString()).join('\n'),
      );
      expect(
        find.descendant(
          of: find.byType(MorganIntroVideo),
          matching: find.byTooltip(MorganIntroVideoSpec.dismissTooltip),
        ),
        findsOneWidget,
      );

      GuestSeedService.setDemoActiveForTest(true);
      final screenWatch = _watchOverflows();
      await _view(tester, const Size(360, 1200));
      await tester.pumpWidget(
        _app(
          const Scaffold(body: AiChatScreen(testSkipFirebase: true)),
          textScale: 1.6,
        ),
      );
      await _settle(tester);
      screenWatch.stop();
      final placementOverflows = screenWatch.errors.where((details) {
        return details.toString().contains('morgan_intro_video.dart');
      });
      expect(
        placementOverflows,
        isEmpty,
        reason: placementOverflows.map((e) => e.exceptionAsString()).join('\n'),
      );
      expect(find.text(MorganIntroVideoSpec.heading), findsOneWidget);
      await _releaseChat(tester);
    });

    test('clearAll removes the intro flag', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        MorganPrefs.introVideoSeenKey: true,
        'morgan_guest_preferred_name': 'Ada',
      });
      expect(await MorganPrefs.isIntroVideoSeen(), isTrue);
      await MorganPrefs.clearAll();
      expect(await MorganPrefs.isIntroVideoSeen(), isFalse);
    });
  });

  group('T10 Features', () {
    testWidgets('wide row and narrow stack', (tester) async {
      final previous = FlutterError.onError;
      FlutterError.onError = (FlutterErrorDetails details) {
        final buf = StringBuffer(details.exceptionAsString());
        final collector = details.informationCollector;
        if (collector != null) {
          for (final node in collector()) {
            buf.writeln(node);
          }
        }
        final msg = buf.toString();
        if (msg.contains('overflowed') &&
            (msg.contains('appBar') ||
                msg.contains('PreferredSize') ||
                msg.contains('public_info_screens.dart:78'))) {
          return;
        }
        previous?.call(details);
      };
      addTearDown(() {
        FlutterError.onError = previous;
      });
      await _view(tester, const Size(1000, 1400));
      await tester.pumpWidget(
        _app(
          const PublicInfoShell(
            targetRoute: '/features',
            isSignedInOverride: false,
          ),
        ),
      );
      await _settle(tester);
      final title = tester
          .getTopLeft(find.text('Morgan Numismatic Assistant'))
          .dy;
      final video = tester
          .getTopLeft(find.text(MorganIntroVideoSpec.heading))
          .dy;
      expect((title - video).abs(), lessThan(80));
      expect(find.text('AI Photo Identification'), findsOneWidget);
      expect(find.text('Greysheet-Based Value Estimates'), findsOneWidget);
      expect(find.text('Estate Documentation & Reports'), findsOneWidget);

      await _view(tester, const Size(400, 1400));
      await tester.pumpWidget(
        _app(
          const PublicInfoShell(
            targetRoute: '/features',
            isSignedInOverride: false,
          ),
        ),
      );
      await _settle(tester);
      final narrowTitle = tester
          .getTopLeft(find.text('Morgan Numismatic Assistant'))
          .dy;
      final narrowVideo = tester
          .getTopLeft(find.text(MorganIntroVideoSpec.heading))
          .dy;
      expect(narrowVideo, greaterThan(narrowTitle));
      expect(find.text('AI Trainer Review Board'), findsOneWidget);
    });
  });

  group('T11 Our Team', () {
    testWidgets('tile is present at desktop and phone width', (tester) async {
      final previous = FlutterError.onError;
      FlutterError.onError = (FlutterErrorDetails details) {
        final msg = details.toString();
        if (msg.contains('NetworkImage') ||
            msg.contains('HTTP request failed') ||
            msg.contains('placehold')) {
          return;
        }
        previous?.call(details);
      };
      addTearDown(() {
        FlutterError.onError = previous;
      });
      for (final size in <Size>[
        const Size(1200, 1600),
        const Size(390, 1600),
      ]) {
        await _view(tester, size);
        await tester.pumpWidget(_app(const Scaffold(body: OurTeamScreen())));
        await _settle(tester);
        expect(
          find.text(MorganIntroVideoSpec.heading),
          findsOneWidget,
          reason: size.toString(),
        );
        expect(find.textContaining('as he uses them'), findsOneWidget);
        expect(find.textContaining('Customise his behaviour'), findsOneWidget);
        expect(tester.takeException(), isNull, reason: size.toString());
      }
    });

    test('pronoun sources', () {
      final team = File('lib/screens/our_team_screen.dart').readAsStringSync();
      expect(RegExp(r'\bshe\b').hasMatch(team), isFalse);
      expect(RegExp(r'\bher\b').hasMatch(team), isFalse);
      expect(team.contains('as he uses them'), isTrue);
      expect(team.contains('Customise his behaviour'), isTrue);
      final settings = File(
        'lib/widgets/morgan_settings_panel.dart',
      ).readAsStringSync();
      expect(settings.contains('so she can'), isFalse);
      expect(settings.contains('so he can'), isTrue);
    });
  });

  group('T12 a11y and contrast', () {
    test('contrast and caption size constants', () {
      expect(
        wcagContrastRatio(
          MorganIntroVideoSpec.headingColor,
          MorganIntroVideoSpec.cardColor,
        ),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        wcagContrastRatio(
          MorganIntroVideoSpec.captionColor,
          MorganIntroVideoSpec.cardColor,
        ),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        wcagContrastRatio(MorganIntroVideoSpec.headingColor, Colors.white),
        greaterThanOrEqualTo(10),
      );
      expect(
        wcagContrastRatio(MorganIntroVideoSpec.captionColor, Colors.white),
        greaterThanOrEqualTo(10),
      );
      expect(
        wcagContrastRatio(
          MorganIntroVideoSpec.ctaForegroundColor,
          MorganIntroVideoSpec.ctaBackgroundColor,
        ),
        greaterThanOrEqualTo(7.0),
      );
      expect(MorganIntroVideoSpec.captionFontSize, greaterThanOrEqualTo(14));
      expect(
        MorganIntroVideoSpec.landingCaptionFontSize,
        greaterThanOrEqualTo(18),
      );
      expect(
        MorganIntroVideoSpec.startFreeMinHeight,
        greaterThanOrEqualTo(56),
      );
      expect(MorganIntroVideoSpec.headingFontSize, greaterThanOrEqualTo(14));
    });

    testWidgets('tap targets and the screen-reader label', (tester) async {
      final handle = tester.ensureSemantics();
      try {
        await _view(tester, const Size(800, 900));
        await tester.pumpWidget(
          _app(
            const MorganIntroVideo(
              surface: MorganIntroVideoSurface.landing,
              variant: MorganIntroVideoVariant.inline,
              maxWidth: 220,
            ),
          ),
        );
        await tester.pump();
        final inline = tester.getSize(
          find.bySemanticsLabel(MorganIntroVideoSpec.playLabel),
        );
        expect(inline.width, greaterThanOrEqualTo(48));
        expect(inline.height, greaterThanOrEqualTo(48));
        final caption = tester.widget<Text>(
          find.text(MorganIntroVideoSpec.aiCaption),
        );
        expect(caption.style!.fontSize, greaterThanOrEqualTo(18));

        await tester.pumpWidget(
          _app(
            MorganIntroVideo(
              surface: MorganIntroVideoSurface.askMorgan,
              variant: MorganIntroVideoVariant.compact,
              onDismiss: () {},
            ),
          ),
        );
        await tester.pump();
        final play = tester.getSize(find.byKey(_playKey));
        expect(play.width, greaterThanOrEqualTo(48));
        expect(play.height, greaterThanOrEqualTo(48));
        expect(
          find.bySemanticsLabel(MorganIntroVideoSpec.playLabel),
          findsOneWidget,
        );
        final dismiss = tester.getSize(
          find.byTooltip(MorganIntroVideoSpec.dismissTooltip),
        );
        expect(dismiss.width, greaterThanOrEqualTo(48));
        expect(dismiss.height, greaterThanOrEqualTo(48));

        await tester.tap(find.byKey(_playKey));
        await tester.pumpAndSettle();
        final close = tester.getSize(
          find.widgetWithText(TextButton, MorganIntroVideoSpec.closeLabel),
        );
        expect(close.width, greaterThanOrEqualTo(48));
        expect(close.height, greaterThanOrEqualTo(48));
      } finally {
        handle.dispose();
      }
    });
  });

  group('T13 asset budget', () {
    test('poster is a 540 by 960 jpeg within 70 KB', () {
      final file = File('assets/morgan_intro_poster.jpg');
      expect(file.existsSync(), isTrue);
      final bytes = file.readAsBytesSync();
      expect(bytes.length, lessThanOrEqualTo(70 * 1024));
      final decoded = img.decodeJpg(bytes);
      expect(decoded, isNotNull);
      expect(decoded!.width, 540);
      expect(decoded.height, 960);
    });
  });

  group('T14 stub', () {
    testWidgets('keyed placeholder uses the iframe title', (tester) async {
      final handle = tester.ensureSemantics();
      try {
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 180,
                height: 320,
                child: MorganIntroVideoFrame(
                  url: 'https://www.youtube-nocookie.com/embed/dlxqPNNX7lY',
                  title: MorganIntroVideoSpec.iframeTitle,
                ),
              ),
            ),
          ),
        );
        expect(find.byKey(_frameKey), findsOneWidget);
        expect(
          find.bySemanticsLabel(MorganIntroVideoSpec.iframeTitle),
          findsOneWidget,
        );
      } finally {
        handle.dispose();
      }
    });
  });

  group('T15 homepage caption addendum and Start free CTA', () {
    const expectedCaption =
        'Brought to life with AI — Morgan and his family are AI-generated; the coins and collections are real.';

    for (final entry in <(String, Size)>[
      ('desktop 1280x800', const Size(1280, 800)),
      ('phone 390x844', const Size(390, 844)),
    ]) {
      testWidgets(
        '${entry.$1}: 9:16 centered poster, exact >=18px caption, >=56px Start free opens Free sign-up, zero prices',
        (tester) async {
          final watch = _watchOverflows();
          await _view(tester, entry.$2);
          await tester.pumpWidget(_app(const LoginScreen(initialTab: 0)));
          await _settle(tester);

          // Initially on Sign In tab, poster shown, zero iframe/autoplay.
          expect(find.byKey(_frameKey), findsNothing);
          expect(find.byKey(_playKey), findsOneWidget);
          expect(_hasPoster(tester), isTrue);
          expect(find.text('Your Name (optional)'), findsNothing);

          // 9:16 poster aspect ratio check.
          final posterRect = tester.getRect(find.byKey(_playKey));
          expect(posterRect.width / posterRect.height, closeTo(9 / 16, 0.02));

          // Centered inside the MorganIntroVideo card.
          final videoCardRect = tester.getRect(find.byType(MorganIntroVideo));
          expect(
            (posterRect.center.dx - videoCardRect.center.dx).abs(),
            lessThanOrEqualTo(2.0),
          );

          // Exact verbatim AI disclosure caption directly below the video, >= 18px.
          final captionFinder = find.text(expectedCaption);
          expect(captionFinder, findsOneWidget);
          final captionWidget = tester.widget<Text>(captionFinder);
          expect(captionWidget.style!.fontSize, greaterThanOrEqualTo(18.0));
          final captionRect = tester.getRect(captionFinder);
          expect(captionRect.top, greaterThan(posterRect.bottom));

          // "Start free" button directly below the caption, >= 56px tall.
          final startFreeFinder = find.byKey(
            const Key('morgan_intro_start_free_button'),
          );
          expect(startFreeFinder, findsOneWidget);
          expect(
            find.descendant(
              of: startFreeFinder,
              matching: find.text('Start free'),
            ),
            findsOneWidget,
          );
          final buttonRect = tester.getRect(startFreeFinder);
          expect(buttonRect.height, greaterThanOrEqualTo(56.0));
          expect(buttonRect.top, greaterThan(captionRect.bottom));

          // Zero prices or dollar totals anywhere inside the video block.
          final videoTexts = tester.widgetList<Text>(
            find.descendant(
              of: find.byType(MorganIntroVideo),
              matching: find.byType(Text),
            ),
          );
          final pricePattern = RegExp(
            r'\$|\b(?:usd|dollars|cents|per\s+month|/mo|price|pricing)\b',
            caseSensitive: false,
          );
          for (final textWidget in videoTexts) {
            final value = textWidget.data ?? '';
            expect(
              pricePattern.hasMatch(value),
              isFalse,
              reason: 'Unexpected price/dollar text in video block: $value',
            );
          }

          // Tapping "Start free" switches to existing Free-plan sign-up (Create Account tab).
          await tester.ensureVisible(startFreeFinder);
          await tester.tap(startFreeFinder);
          await _settle(tester);
          expect(find.text('Your Name (optional)'), findsOneWidget);

          watch.stop();
          expect(
            watch.errors,
            isEmpty,
            reason: watch.errors.map((e) => e.exceptionAsString()).join('\n'),
          );
          expect(tester.takeException(), isNull);
        },
      );
    }
  });
}

Widget _app(Widget home, {double textScale = 1}) {
  return MaterialApp(
    builder: (context, child) {
      final media = MediaQuery.of(context);
      return MediaQuery(
        data: media.copyWith(textScaler: TextScaler.linear(textScale)),
        child: child ?? const SizedBox.shrink(),
      );
    },
    home: home,
  );
}

Future<void> _view(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _releaseChat(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  MorganProactiveRescueObserver.instance.resetForTesting();
}

bool _hasPoster(WidgetTester tester) {
  return tester.widgetList<Image>(find.byType(Image)).any((image) {
    final provider = _assetOf(image.image);
    return provider != null &&
        provider.assetName == MorganIntroVideoSpec.posterAsset;
  });
}

AssetImage? _assetOf(ImageProvider provider) {
  if (provider is AssetImage) return provider;
  if (provider is ResizeImage) return _assetOf(provider.imageProvider);
  return null;
}

Stream<CombinedDashboardData> _emptyHome() {
  return Stream<CombinedDashboardData>.value(
    CombinedDashboardData(
      coins: const <Map<String, dynamic>>[],
      currency: const <Map<String, dynamic>>[],
      worldItems: const <Map<String, dynamic>>[],
    ),
  );
}

class _OverflowWatch {
  _OverflowWatch(this.previous) {
    FlutterError.onError = (FlutterErrorDetails details) {
      if (details.exceptionAsString().contains('overflowed')) {
        errors.add(details);
        return;
      }
      previous?.call(details);
    };
  }

  final void Function(FlutterErrorDetails details)? previous;
  final List<FlutterErrorDetails> errors = <FlutterErrorDetails>[];
  var _stopped = false;

  void stop() {
    if (_stopped) return;
    _stopped = true;
    FlutterError.onError = previous;
  }
}

_OverflowWatch _watchOverflows() {
  final watch = _OverflowWatch(FlutterError.onError);
  addTearDown(watch.stop);
  return watch;
}
