import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'morgan_intro_video_frame.dart';

enum MorganIntroVideoVariant { inline, compact }

enum MorganIntroVideoSurface {
  landing,
  demoVault,
  askMorgan,
  features,
  ourTeam,
}

/// Copy, colours, and the embed URL for the Morgan introduction video.
class MorganIntroVideoSpec {
  MorganIntroVideoSpec._();

  /// 11-character YouTube id. The placeholder hides the player.
  static const String videoId = 'dlxqPNNX7lY';
  static const String placeholderVideoId = 'VIDEO_ID_PENDING';
  static const String excludedVideoId = 'dwq2cQpIZ0Q';

  static const String heading = 'Meet Morgan — 30 seconds';
  static const String playLabel = 'Play: Meet Morgan, 30 second introduction';
  static const String iframeTitle =
      "Hi, I'm Morgan: a 30 second introduction to Numista.Ai";
  static const String aiCaption =
      'Brought to life with AI \u2014 Morgan and his family are AI-generated; the coins and collections are real.';
  static const String startFreeLabel = 'Start free';
  static const String posterAsset = 'assets/morgan_intro_poster.jpg';
  static const double posterAspect = 9 / 16;
  static const String embedHost = 'https://www.youtube-nocookie.com/embed/';
  static const String closeLabel = 'Close video';
  static const String dismissTooltip = 'Hide introduction video';

  static const Color headingColor = Color(0xFF0F172A);
  static const Color captionColor = Color(0xFF334155);
  static const Color cardColor = Color(0xFFFFFFFF);
  static const Color ctaBackgroundColor = Color(0xFF1D4F91);
  static const Color ctaForegroundColor = Color(0xFFFFFFFF);
  static const double headingFontSize = 16;
  static const double landingHeadingFontSize = 18;
  static const double captionFontSize = 14;
  static const double landingCaptionFontSize = 18;
  static const double startFreeMinHeight = 56;

  static bool isConfiguredId(String id) {
    if (id.length != 11 || id == excludedVideoId) return false;
    for (final code in id.codeUnits) {
      final isDigit = code >= 48 && code <= 57;
      final isUpper = code >= 65 && code <= 90;
      final isLower = code >= 97 && code <= 122;
      final isExtra = code == 45 || code == 95;
      if (!(isDigit || isUpper || isLower || isExtra)) return false;
    }
    return true;
  }

  static bool get isConfigured => isConfiguredId(videoId);

  /// Built only after a tap when [autoplayAfterTap] is true.
  static String embedUrl(String id, {required bool autoplayAfterTap}) {
    final buffer = StringBuffer(embedHost);
    buffer.write(id);
    if (autoplayAfterTap) {
      buffer.write('?autoplay=1&rel=0&playsinline=1');
    }
    return buffer.toString();
  }
}

/// Poster facade. The iframe is created only after a tap.
class MorganIntroVideo extends StatefulWidget {
  final MorganIntroVideoSurface surface;
  final MorganIntroVideoVariant variant;
  final double? maxWidth;
  final bool centered;
  final VoidCallback? onActivated;
  final VoidCallback? onDismiss;
  final VoidCallback? onStartFree;

  /// Tests pass a stand-in id while production [MorganIntroVideoSpec.videoId] stays fixed.
  @visibleForTesting
  final String? videoIdOverride;

  const MorganIntroVideo({
    super.key,
    required this.surface,
    required this.variant,
    this.maxWidth,
    this.centered = false,
    this.onActivated,
    this.onDismiss,
    this.onStartFree,
    this.videoIdOverride,
  });

  @override
  State<MorganIntroVideo> createState() => _MorganIntroVideoState();
}

class _MorganIntroVideoState extends State<MorganIntroVideo> {
  String? _activeUrl;

  String get _id => widget.videoIdOverride ?? MorganIntroVideoSpec.videoId;

  bool get _ready => MorganIntroVideoSpec.isConfiguredId(_id);

  @override
  void didUpdateWidget(covariant MorganIntroVideo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.videoIdOverride != widget.videoIdOverride) {
      _activeUrl = null;
    }
  }

  void _playInline() {
    setState(() {
      _activeUrl = MorganIntroVideoSpec.embedUrl(_id, autoplayAfterTap: true);
    });
    widget.onActivated?.call();
  }

  Future<void> _openDialog() async {
    final id = _id;
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => _MorganPlayerDialog(videoId: id),
    );
    if (!mounted) return;
    widget.onActivated?.call();
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) return const SizedBox.shrink();
    final body = widget.variant == MorganIntroVideoVariant.inline
        ? _buildInline(context)
        : _buildCompact(context);
    return Semantics(
      container: true,
      identifier: 'morgan_intro_${widget.surface.name}',
      child: body,
    );
  }

  Widget _buildInline(BuildContext context) {
    if (widget.centered ||
        widget.surface == MorganIntroVideoSurface.landing ||
        widget.onStartFree != null) {
      return _buildLandingInline(context);
    }
    final width = widget.maxWidth ?? 220;
    final height = width / MorganIntroVideoSpec.posterAspect;
    final playing = _activeUrl != null;
    return Align(
      alignment: Alignment.centerLeft,
      child: SizedBox(
        width: width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              MorganIntroVideoSpec.heading,
              style: TextStyle(
                color: MorganIntroVideoSpec.headingColor,
                fontSize: MorganIntroVideoSpec.headingFontSize,
                fontWeight: FontWeight.w700,
                height: 1.25,
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: width,
              height: height,
              child: playing
                  ? MorganIntroVideoFrame(
                      url: _activeUrl!,
                      title: MorganIntroVideoSpec.iframeTitle,
                    )
                  : _posterTapTarget(
                      width: width,
                      height: height,
                      onActivate: _playInline,
                    ),
            ),
            const SizedBox(height: 8),
            const Text(
              MorganIntroVideoSpec.aiCaption,
              style: TextStyle(
                color: MorganIntroVideoSpec.captionColor,
                fontSize: MorganIntroVideoSpec.captionFontSize,
                height: 1.35,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLandingInline(BuildContext context) {
    final targetWidth = widget.maxWidth ?? 220;
    final playing = _activeUrl != null;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Material(
          color: MorganIntroVideoSpec.cardColor,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: Color(0xFFCBD5E1)),
          ),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final avail = constraints.maxWidth.isFinite
                    ? constraints.maxWidth
                    : targetWidth;
                var width = math.min(targetWidth, avail);
                var height = width / MorganIntroVideoSpec.posterAspect;
                if (constraints.maxHeight.isFinite) {
                  final reserved = widget.onStartFree != null ? 310.0 : 240.0;
                  final maxHeight = math.max(
                    120.0,
                    constraints.maxHeight - reserved,
                  );
                  if (height > maxHeight) {
                    height = maxHeight;
                    width = height * MorganIntroVideoSpec.posterAspect;
                  }
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      MorganIntroVideoSpec.heading,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: MorganIntroVideoSpec.headingColor,
                        fontSize: MorganIntroVideoSpec.landingHeadingFontSize,
                        fontWeight: FontWeight.w700,
                        height: 1.25,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Center(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: SizedBox(
                          width: width,
                          height: height,
                          child: playing
                              ? MorganIntroVideoFrame(
                                  url: _activeUrl!,
                                  title: MorganIntroVideoSpec.iframeTitle,
                                )
                              : _posterTapTarget(
                                  width: width,
                                  height: height,
                                  onActivate: _playInline,
                                ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      MorganIntroVideoSpec.aiCaption,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: MorganIntroVideoSpec.captionColor,
                        fontSize: MorganIntroVideoSpec.landingCaptionFontSize,
                        fontWeight: FontWeight.w500,
                        height: 1.4,
                      ),
                    ),
                    if (widget.onStartFree != null) ...[
                      const SizedBox(height: 16),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          key: const Key('morgan_intro_start_free_button'),
                          onPressed: widget.onStartFree,
                          style: ElevatedButton.styleFrom(
                            backgroundColor:
                                MorganIntroVideoSpec.ctaBackgroundColor,
                            foregroundColor:
                                MorganIntroVideoSpec.ctaForegroundColor,
                            minimumSize: const Size(
                              double.infinity,
                              MorganIntroVideoSpec.startFreeMinHeight,
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 24,
                              vertical: 16,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                            elevation: 0,
                            textStyle: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.2,
                            ),
                          ),
                          child: const Text(
                            MorganIntroVideoSpec.startFreeLabel,
                          ),
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCompact(BuildContext context) {
    return Material(
      color: MorganIntroVideoSpec.cardColor,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Color(0xFFE2E8F0)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            InkWell(
              onTap: _openDialog,
              borderRadius: BorderRadius.circular(8),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 64,
                  height: 114,
                  child: _posterImage(64, 114),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: GestureDetector(
                onTap: _openDialog,
                behavior: HitTestBehavior.opaque,
                child: const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      MorganIntroVideoSpec.heading,
                      style: TextStyle(
                        color: MorganIntroVideoSpec.headingColor,
                        fontSize: MorganIntroVideoSpec.headingFontSize,
                        fontWeight: FontWeight.w700,
                        height: 1.25,
                      ),
                    ),
                    SizedBox(height: 4),
                    Text(
                      MorganIntroVideoSpec.aiCaption,
                      style: TextStyle(
                        color: MorganIntroVideoSpec.captionColor,
                        fontSize: MorganIntroVideoSpec.captionFontSize,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            _roundPlayButton(onPressed: _openDialog),
            if (widget.onDismiss != null)
              IconButton(
                tooltip: MorganIntroVideoSpec.dismissTooltip,
                onPressed: widget.onDismiss,
                icon: const Icon(Icons.close),
                iconSize: 22,
                style: IconButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  tapTargetSize: MaterialTapTargetSize.padded,
                  padding: EdgeInsets.zero,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _posterTapTarget({
    required double width,
    required double height,
    required VoidCallback onActivate,
  }) {
    return Semantics(
      container: true,
      button: true,
      label: MorganIntroVideoSpec.playLabel,
      child: ExcludeSemantics(
        child: Material(
          color: MorganIntroVideoSpec.cardColor,
          child: InkWell(
            key: const Key('morgan_intro_play_button'),
            onTap: onActivate,
            focusColor: const Color(0x331D4F91),
            child: Stack(
              fit: StackFit.expand,
              children: [
                _posterImage(width, height),
                const Center(
                  child: SizedBox(
                    width: 64,
                    height: 64,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Color(0xCC0F172A),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.play_arrow_rounded,
                        color: Colors.white,
                        size: 40,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _roundPlayButton({required VoidCallback onPressed}) {
    return Semantics(
      container: true,
      button: true,
      label: MorganIntroVideoSpec.playLabel,
      child: ExcludeSemantics(
        child: SizedBox(
          width: 48,
          height: 48,
          child: Material(
            color: const Color(0xFF1D4F91),
            shape: const CircleBorder(),
            child: InkWell(
              key: const Key('morgan_intro_play_button'),
              customBorder: const CircleBorder(),
              onTap: onPressed,
              child: const Icon(
                Icons.play_arrow_rounded,
                color: Colors.white,
                size: 28,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _posterImage(double width, double height) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final cacheWidth = math.min(540, math.max(1, (width * dpr).round()));
    return Image.asset(
      MorganIntroVideoSpec.posterAsset,
      width: width,
      height: height,
      fit: BoxFit.cover,
      cacheWidth: cacheWidth,
      errorBuilder: (context, error, stack) => ColoredBox(
        color: const Color(0xFF0F172A),
        child: Center(
          child: Image.asset(
            'assets/morgan_avatar.png',
            width: 64,
            height: 64,
            fit: BoxFit.contain,
            errorBuilder: (context, error, stack) => const Icon(
              Icons.play_arrow_rounded,
              color: Colors.white,
              size: 48,
            ),
          ),
        ),
      ),
    );
  }
}

class _MorganPlayerDialog extends StatelessWidget {
  final String videoId;

  const _MorganPlayerDialog({required this.videoId});

  @override
  Widget build(BuildContext context) {
    final view = MediaQuery.sizeOf(context);
    var height = math.min(view.height * 0.85, 720.0);
    var width = height * MorganIntroVideoSpec.posterAspect;
    final maxWidth = math.max(120.0, view.width - 32);
    if (width > maxWidth) {
      width = maxWidth;
      height = width / MorganIntroVideoSpec.posterAspect;
    }
    final url = MorganIntroVideoSpec.embedUrl(videoId, autoplayAfterTap: true);
    return Dialog(
      backgroundColor: const Color(0xFF0F172A),
      insetPadding: const EdgeInsets.all(16),
      child: SizedBox(
        width: width,
        height: height,
        child: Stack(
          children: [
            Positioned.fill(
              child: MorganIntroVideoFrame(
                url: url,
                title: MorganIntroVideoSpec.iframeTitle,
              ),
            ),
            Positioned(
              top: 4,
              right: 4,
              child: TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: Colors.white,
                  backgroundColor: const Color(0xCC0F172A),
                  minimumSize: const Size(48, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  textStyle: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                  tapTargetSize: MaterialTapTargetSize.padded,
                ),
                onPressed: () => Navigator.of(context).pop(),
                child: const Text(MorganIntroVideoSpec.closeLabel),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
