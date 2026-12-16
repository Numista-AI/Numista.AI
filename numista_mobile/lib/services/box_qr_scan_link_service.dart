/// In-memory holder for pending `/scan` deep-link payloads (`?code=...`, `?n=...`,
/// or `/?route=Scan&...`) across Firebase authentication.
///
/// Mirrors [ClaimLinkService]: stored strictly in memory (never in localStorage or
/// SharedPreferences) and consumed once after sign-in. Exposes zero private data.
class BoxQrScanLinkService {
  BoxQrScanLinkService._();

  static String? _pendingRawScan;

  static bool get hasPendingScan =>
      _pendingRawScan != null && _pendingRawScan!.isNotEmpty;

  static String? peekPendingScanRaw() => _pendingRawScan;

  /// Captures `/scan?code=...`, `/scan?n=<num>&date=...&by=...`,
  /// `/?route=Scan&code=...`, or fragment equivalents (`#/scan?code=...`).
  /// Returns true when a scan target was captured.
  static bool captureFromUri(Uri uri) {
    final extracted = extractScanTargetFromUri(uri);
    if (extracted == null || extracted.isEmpty) return false;
    _pendingRawScan = extracted;
    return true;
  }

  /// Pure extractor suitable for both startup `Uri.base` and widget unit tests.
  static String? extractScanTargetFromUri(Uri uri) {
    final pathLower = uri.path.toLowerCase();
    final routeParam =
        (uri.queryParameters['route'] ?? '').trim().toLowerCase();
    if (pathLower == '/scan' ||
        pathLower.startsWith('/scan/') ||
        routeParam == 'scan') {
      final code = (uri.queryParameters['code'] ?? '').trim();
      if (code.isNotEmpty) return code;
      final n = (uri.queryParameters['n'] ?? '').trim();
      if (n.isNotEmpty) return uri.toString();
    }

    final frag = uri.fragment.trim();
    if (frag.isNotEmpty) {
      final fragUri = Uri.tryParse(frag.startsWith('/') ? frag : '/$frag');
      if (fragUri != null) {
        final fPath = fragUri.path.toLowerCase();
        final fRoute =
            (fragUri.queryParameters['route'] ?? '').trim().toLowerCase();
        if (fPath == '/scan' ||
            fPath.startsWith('/scan/') ||
            fRoute == 'scan') {
          final code = (fragUri.queryParameters['code'] ?? '').trim();
          if (code.isNotEmpty) return code;
          final n = (fragUri.queryParameters['n'] ?? '').trim();
          if (n.isNotEmpty) return fragUri.toString();
        }
      }
    }
    return null;
  }

  /// Returns and clears the pending scan payload once.
  static String? takePendingScanRaw() {
    final raw = _pendingRawScan;
    _pendingRawScan = null;
    return raw;
  }

  static void clearForTest() => _pendingRawScan = null;
}
