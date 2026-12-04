import 'package:flutter/material.dart';

/// Non-web and Dart VM tests. Same semantics label as the web iframe.
class MorganIntroVideoFrame extends StatelessWidget {
  final String url;
  final String title;

  const MorganIntroVideoFrame({
    super.key,
    required this.url,
    required this.title,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: title,
      value: url,
      child: SizedBox.expand(
        key: const Key('morgan_intro_video_frame'),
        child: const ColoredBox(color: Color(0xFF0F172A)),
      ),
    );
  }
}
