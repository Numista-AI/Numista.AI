/// Normalizes long dashes / non-ASCII punctuation to ASCII so Helvetica PDFs
/// never render missing-glyph boxes.
String sanitizePdfAscii(String value) {
  return value
      .replaceAll('\u2014', '-') // em dash
      .replaceAll('\u2013', '-') // en dash
      .replaceAll('\u2212', '-') // minus sign
      .replaceAll('\u2018', "'")
      .replaceAll('\u2019', "'")
      .replaceAll('\u201C', '"')
      .replaceAll('\u201D', '"')
      .replaceAll('\u2026', '...');
}

/// Shared label/header privacy sanitizer and truncation helpers reused across
/// Physical Inventory and Cyclic Inventory (`544b0fc5` / `d58ffe31`).
String sanitizeCollectorHeaderLabel(String? rawLabel) {
  final trimmed = sanitizePdfAscii((rawLabel ?? '').trim());
  if (trimmed.isEmpty ||
      trimmed.contains('@') ||
      RegExp(r'\S+@\S+\.\S+').hasMatch(trimmed)) {
    return 'My Collection';
  }
  return trimmed;
}

/// Deterministically truncates [value] to [maxChars] with an ASCII ellipsis
/// when exceeded so thermal PDF rows never wrap or overflow.
String truncateWithEllipsis(String value, int maxChars) {
  final clean = sanitizePdfAscii(value).replaceAll(RegExp(r'\s+'), ' ').trim();
  if (maxChars <= 0) return '';
  if (clean.length <= maxChars) return clean;
  if (maxChars <= 3) return clean.substring(0, maxChars);
  return '${clean.substring(0, maxChars - 3).trimRight()}...';
}
