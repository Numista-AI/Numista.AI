import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'package:web/web.dart' as web;

String? readSessionStorageItem(String key) {
  try {
    return web.window.sessionStorage.getItem(key);
  } catch (_) {
    return null;
  }
}

void writeSessionStorageItem(String key, String value) {
  try {
    web.window.sessionStorage.setItem(key, value);
  } catch (_) {
    // Ignore storage quota/security exceptions in restricted frames.
  }
}

void removeSessionStorageItem(String key) {
  try {
    web.window.sessionStorage.removeItem(key);
  } catch (_) {
    // Ignore storage security exceptions in restricted frames.
  }
}

bool isPlatformGpcActive() {
  try {
    final nav = web.window.navigator as JSObject;
    final val = nav.getProperty('globalPrivacyControl'.toJS);
    return val != null && val.isA<JSBoolean>() && (val as JSBoolean).toDart;
  } catch (_) {
    return false;
  }
}

void navigateToExternalUrl(String url) {
  web.window.location.assign(url);
}
