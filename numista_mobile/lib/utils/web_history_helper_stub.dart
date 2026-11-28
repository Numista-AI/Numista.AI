import 'package:flutter/foundation.dart';

typedef WebPopStateDisposer = VoidCallback;

void pushWebHistoryState(String url) {}

void replaceWebHistoryState(String url) {}

WebPopStateDisposer addWebPopStateListener(VoidCallback onPopState) {
  return () {};
}
