import 'dart:js_interop';
import 'package:flutter/foundation.dart';
import 'package:web/web.dart' as web;

typedef WebPopStateDisposer = VoidCallback;

void pushWebHistoryState(String url) {
  try {
    web.window.history.pushState(null, '', url);
  } catch (_) {}
}

void replaceWebHistoryState(String url) {
  try {
    web.window.history.replaceState(null, '', url);
  } catch (_) {}
}

WebPopStateDisposer addWebPopStateListener(VoidCallback onPopState) {
  final JSFunction listener = ((web.Event _) {
    onPopState();
  }).toJS;
  web.window.addEventListener('popstate', listener);
  return () {
    try {
      web.window.removeEventListener('popstate', listener);
    } catch (_) {}
  };
}
