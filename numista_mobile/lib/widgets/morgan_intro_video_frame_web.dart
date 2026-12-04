import 'dart:ui_web' as ui_web;

import 'package:flutter/material.dart';
import 'package:web/web.dart' as web;

/// Web iframe. Registered once under [viewType]; each instance gets its own element.
class MorganIntroVideoFrame extends StatefulWidget {
  final String url;
  final String title;

  const MorganIntroVideoFrame({
    super.key,
    required this.url,
    required this.title,
  });

  static const String viewType = 'numista-morgan-intro-yt';

  @override
  State<MorganIntroVideoFrame> createState() => _MorganIntroVideoFrameState();
}

class _FrameRequest {
  final String url;
  final String title;
  _FrameRequest(this.url, this.title);
}

class _MorganIntroVideoFrameState extends State<MorganIntroVideoFrame> {
  static final Set<String> _registered = <String>{};
  static final List<_FrameRequest> _pending = <_FrameRequest>[];
  static final Map<int, web.HTMLIFrameElement> _byViewId =
      <int, web.HTMLIFrameElement>{};

  int? _viewId;

  @override
  void initState() {
    super.initState();
    _pending.add(_FrameRequest(widget.url, widget.title));
    if (_registered.add(MorganIntroVideoFrame.viewType)) {
      ui_web.platformViewRegistry.registerViewFactory(
        MorganIntroVideoFrame.viewType,
        (int viewId) {
          final request = _pending.isEmpty
              ? _FrameRequest('about:blank', '')
              : _pending.removeAt(0);
          final element =
              web.document.createElement('iframe') as web.HTMLIFrameElement;
          element.src = request.url;
          element.title = request.title;
          element.allow =
              'autoplay; encrypted-media; picture-in-picture; fullscreen; web-share';
          element.allowFullscreen = true;
          element.referrerPolicy = 'strict-origin-when-cross-origin';
          element.setAttribute(
            'style',
            'border:0; width:100%; height:100%; display:block',
          );
          _byViewId[viewId] = element;
          return element;
        },
      );
    }
  }

  @override
  void dispose() {
    final id = _viewId;
    if (id != null) {
      final element = _byViewId.remove(id);
      if (element != null) {
        element.src = 'about:blank';
      }
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: widget.title,
      child: HtmlElementView(
        key: const Key('morgan_intro_video_frame'),
        viewType: MorganIntroVideoFrame.viewType,
        onPlatformViewCreated: (int id) => _viewId = id,
      ),
    );
  }
}
