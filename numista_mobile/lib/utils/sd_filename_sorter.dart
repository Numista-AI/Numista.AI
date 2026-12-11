// Pure Dart mirror of `numista_backend/services/sd_lot_ordering.py`.
//
// Provides natural alphanumeric sorting (IMG_2 < IMG_10, 100CANON/IMG_9999 <
// 101CANON/IMG_0001), OS junk / camera RAW filtering, and rollover basename
// collision disambiguation.

const Set<String> kAllowedSdImageExtensions = <String>{
  'jpg',
  'jpeg',
  'png',
  'webp',
  'heic',
  'heif',
};

const Set<String> kUnsupportedSdRawOrVideoExtensions = <String>{
  'cr2',
  'cr3',
  'nef',
  'arw',
  'dng',
  'orf',
  'rw2',
  'mp4',
  'mov',
  'avi',
  'mkv',
};

const Set<String> kJunkSdFilenames = <String>{
  '.ds_store',
  'thumbs.db',
  'desktop.ini',
};

enum SdFileKind {
  image,
  junk,
  unsupportedRawOrVideo,
  unsupported,
}

final RegExp _naturalChunkRe = RegExp(r'(\d+|\D+)');

String extractBasename(String pathOrName) {
  final norm = pathOrName.replaceAll('\\', '/').trim();
  if (norm.isEmpty) return '';
  final idx = norm.lastIndexOf('/');
  return idx >= 0 ? norm.substring(idx + 1).trim() : norm;
}

bool isJunkSdFilename(String pathOrName) {
  final base = extractBasename(pathOrName);
  if (base.isEmpty) return true;
  final low = base.toLowerCase();
  return kJunkSdFilenames.contains(low) || base.startsWith('._');
}

SdFileKind classifySdFilename(String pathOrName) {
  if (isJunkSdFilename(pathOrName)) return SdFileKind.junk;
  final base = extractBasename(pathOrName);
  final dotIdx = base.lastIndexOf('.');
  if (dotIdx <= 0 || dotIdx == base.length - 1) return SdFileKind.unsupported;
  final ext = base.substring(dotIdx + 1).toLowerCase();
  if (kAllowedSdImageExtensions.contains(ext)) return SdFileKind.image;
  if (kUnsupportedSdRawOrVideoExtensions.contains(ext)) {
    return SdFileKind.unsupportedRawOrVideo;
  }
  return SdFileKind.unsupported;
}

/// Natural case-insensitive comparison supporting camera sequences & rollover folders.
int compareNaturalPaths(String a, String b) {
  final na = a.replaceAll('\\', '/').trim().toLowerCase();
  final nb = b.replaceAll('\\', '/').trim().toLowerCase();
  final chunksA = _naturalChunkRe.allMatches(na).map((m) => m.group(0)!).toList();
  final chunksB = _naturalChunkRe.allMatches(nb).map((m) => m.group(0)!).toList();

  final minLen = chunksA.length < chunksB.length ? chunksA.length : chunksB.length;
  for (var i = 0; i < minLen; i++) {
    final ca = chunksA[i];
    final cb = chunksB[i];
    if (ca == cb) continue;
    final ia = int.tryParse(ca);
    final ib = int.tryParse(cb);
    if (ia != null && ib != null) {
      final cmp = ia.compareTo(ib);
      if (cmp != 0) return cmp;
      // Tie-break on leading zero length if numerically equal
      if (ca.length != cb.length) return ca.length.compareTo(cb.length);
    } else if (ia != null) {
      return -1;
    } else if (ib != null) {
      return 1;
    } else {
      final cmp = ca.compareTo(cb);
      if (cmp != 0) return cmp;
    }
  }
  return chunksA.length.compareTo(chunksB.length);
}

class SdSortedManifest<T> {
  final List<T> accepted;
  final List<String> skippedJunk;
  final List<String> skippedUnsupported;
  final Map<int, String> displaySourceFilenames;

  const SdSortedManifest({
    required this.accepted,
    required this.skippedJunk,
    required this.skippedUnsupported,
    required this.displaySourceFilenames,
  });

  String? get skippedUnsupportedNotice {
    if (skippedUnsupported.isEmpty) return null;
    final sample = extractBasename(skippedUnsupported.first);
    final dotIdx = sample.lastIndexOf('.');
    final extHint = dotIdx > 0 ? sample.substring(dotIdx).toUpperCase() : sample;
    return 'Skipped ${skippedUnsupported.length} unsupported '
        '${skippedUnsupported.length == 1 ? 'file' : 'files'} '
        '(e.g., $extHint). Only JPEG, PNG, WebP, and HEIC photos are uploaded.';
  }
}

/// Filter OS junk & unsupported RAW/video files, sort naturally by relative path,
/// and compute rollover-safe display filenames (`100CANON/IMG_0001.JPG` on collision).
SdSortedManifest<T> sortAndFilterSdItems<T>({
  required Iterable<T> items,
  required String Function(T item) relativePathOf,
  required String Function(T item) basenameOf,
}) {
  final accepted = <T>[];
  final skippedJunk = <String>[];
  final skippedUnsupported = <String>[];

  for (final item in items) {
    final rel = relativePathOf(item).replaceAll('\\', '/').trim();
    final base = basenameOf(item).isNotEmpty ? basenameOf(item) : extractBasename(rel);
    final kind = classifySdFilename(base);
    switch (kind) {
      case SdFileKind.image:
        accepted.add(item);
        break;
      case SdFileKind.junk:
        skippedJunk.add(rel.isNotEmpty ? rel : base);
        break;
      case SdFileKind.unsupportedRawOrVideo:
      case SdFileKind.unsupported:
        skippedUnsupported.add(rel.isNotEmpty ? rel : base);
        break;
    }
  }

  accepted.sort((a, b) {
    final ra = relativePathOf(a).isNotEmpty ? relativePathOf(a) : basenameOf(a);
    final rb = relativePathOf(b).isNotEmpty ? relativePathOf(b) : basenameOf(b);
    return compareNaturalPaths(ra, rb);
  });

  final counts = <String, int>{};
  for (final item in accepted) {
    final base = basenameOf(item).isNotEmpty
        ? basenameOf(item)
        : extractBasename(relativePathOf(item));
    final key = base.toLowerCase();
    counts[key] = (counts[key] ?? 0) + 1;
  }

  final displayMap = <int, String>{};
  for (var i = 0; i < accepted.length; i++) {
    final item = accepted[i];
    final rel = relativePathOf(item).replaceAll('\\', '/').trim();
    final base = basenameOf(item).isNotEmpty ? basenameOf(item) : extractBasename(rel);
    if ((counts[base.toLowerCase()] ?? 0) > 1 && rel.contains('/')) {
      final parts = rel.split('/').where((s) => s.isNotEmpty).toList();
      displayMap[i] = parts.length >= 2 ? '${parts[parts.length - 2]}/${parts.last}' : base;
    } else {
      displayMap[i] = base;
    }
  }

  return SdSortedManifest<T>(
    accepted: accepted,
    skippedJunk: skippedJunk,
    skippedUnsupported: skippedUnsupported,
    displaySourceFilenames: displayMap,
  );
}

/// Sanitize a relative path so it satisfies backend segment rules (max 6 segments, no leading '/').
String normalizeRelativePathForUpload(String rawPath, String fallbackBasename) {
  final cleaned = rawPath.replaceAll('\\', '/').trim();
  if (cleaned.isEmpty) return fallbackBasename;
  final segs = cleaned
      .split('/')
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty && s != '.' && s != '..')
      .toList();
  if (segs.isEmpty) return fallbackBasename;
  final capped = segs.length > 6 ? segs.sublist(segs.length - 6) : segs;
  final joined = capped.join('/');
  return joined.length <= 256 ? joined : fallbackBasename;
}
