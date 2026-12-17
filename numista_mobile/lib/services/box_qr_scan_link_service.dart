/// In-memory holder for pending `/scan`, `/i/<labelId>`, and `/box/<boxNum>`
/// deep-link payloads across Firebase authentication.
///
/// Mirrors [ClaimLinkService]: stored strictly in memory (never in localStorage or
/// SharedPreferences) and consumed once after sign-in. Exposes zero private data.
class BoxQrScanLinkService {
  BoxQrScanLinkService._();

  static final RegExp _safeLabelIdRe = RegExp(r'^[A-Za-z0-9\-_]{1,32}$');
  static final RegExp _digitsRe = RegExp(r'^\d{1,6}$');

  static String? _pendingRawScan;

  static bool get hasPendingScan =>
      _pendingRawScan != null && _pendingRawScan!.isNotEmpty;

  static String? peekPendingScanRaw() => _pendingRawScan;

  /// Captures `/scan?code=...`, `/scan?n=...`, `/i/<labelId>`, `/box/<boxNum>`,
  /// `/?route=Scan&...`, or fragment equivalents (`#/i/...`, `#/box/...`).
  /// Returns true when a scan target was captured.
  static bool captureFromUri(Uri uri) {
    final extracted = extractScanTargetFromUri(uri);
    if (extracted == null || extracted.isEmpty) return false;
    _pendingRawScan = extracted;
    return true;
  }

  static String? _extractDirectUriTarget(Uri uri) {
    final rawSegs = uri.pathSegments
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    if (rawSegs.isNotEmpty) {
      final head = rawSegs.first.toLowerCase();
      if (head == 'i' && rawSegs.length >= 2) {
        final labelId = Uri.decodeComponent(rawSegs[1]).trim();
        if (_safeLabelIdRe.hasMatch(labelId)) {
          return '/i/${labelId.toUpperCase()}';
        }
        return '/i/INVALID';
      }
      if (head == 'i') return '/i/INVALID';
      if (head == 'box' && rawSegs.length >= 2) {
        final boxSeg = Uri.decodeComponent(rawSegs[1]).trim();
        if (_digitsRe.hasMatch(boxSeg)) {
          return '/box/${int.parse(boxSeg)}';
        }
        return '/box/INVALID';
      }
      if (head == 'box') return '/box/INVALID';
    }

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
    return null;
  }

  /// Pure extractor suitable for both startup `Uri.base` and widget unit tests.
  static String? extractScanTargetFromUri(Uri uri) {
    final direct = _extractDirectUriTarget(uri);
    if (direct != null && direct.isNotEmpty) return direct;

    final frag = uri.fragment.trim();
    if (frag.isNotEmpty) {
      final fragUri = Uri.tryParse(frag.startsWith('/') ? frag : '/$frag');
      if (fragUri != null) {
        final fromFrag = _extractDirectUriTarget(fragUri);
        if (fromFrag != null && fromFrag.isNotEmpty) return fromFrag;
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
