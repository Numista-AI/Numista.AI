import 'package:flutter/foundation.dart';

import 'sd_filename_sorter.dart';
import 'sd_folder_picker_stub.dart'
    if (dart.library.js_interop) 'sd_folder_picker_web.dart' as impl;

/// Lazy photo handle — NEVER loads all 300 photos into Dart RAM at once.
/// Bytes are read strictly inside the upload worker and released on completion.
class SdPickedPhoto {
  final String relativePath;
  final String basename;
  final int sizeBytes;
  final Future<Uint8List> Function() readBytes;
  final Future<Uint8List?> Function()? readThumbnailBytes;

  const SdPickedPhoto({
    required this.relativePath,
    required this.basename,
    required this.sizeBytes,
    required this.readBytes,
    this.readThumbnailBytes,
  });
}

class SdPickResult {
  final List<SdPickedPhoto> photos;
  final List<String> skippedJunk;
  final List<String> skippedUnsupported;
  final Map<int, String> displaySourceFilenames;
  final String? skippedNotice;

  const SdPickResult({
    required this.photos,
    required this.skippedJunk,
    required this.skippedUnsupported,
    required this.displaySourceFilenames,
    this.skippedNotice,
  });

  bool get isEmpty => photos.isEmpty;
}

class SdFolderPicker {
  SdFolderPicker._();

  @visibleForTesting
  static Future<List<SdPickedPhoto>> Function()? pickFolderOverride;

  @visibleForTesting
  static Future<List<SdPickedPhoto>> Function()? pickIndividualOverride;

  /// Pick an entire SD card folder (Web: `<input webkitdirectory>`; Mobile: multi-image stream).
  static Future<SdPickResult> pickFolder() async {
    final raw = pickFolderOverride != null
        ? await pickFolderOverride!()
        : await impl.pickSdFolderRaw();
    return _sortAndWrap(raw);
  }

  /// Pick individual photos (Web: `<input multiple>`; Mobile: static `FilePicker.pickFiles`).
  static Future<SdPickResult> pickIndividualPhotos() async {
    final raw = pickIndividualOverride != null
        ? await pickIndividualOverride!()
        : await impl.pickSdIndividualPhotosRaw();
    return _sortAndWrap(raw);
  }

  static SdPickResult _sortAndWrap(List<SdPickedPhoto> raw) {
    final sorted = sortAndFilterSdItems<SdPickedPhoto>(
      items: raw,
      relativePathOf: (p) => p.relativePath,
      basenameOf: (p) => p.basename,
    );
    return SdPickResult(
      photos: sorted.accepted,
      skippedJunk: sorted.skippedJunk,
      skippedUnsupported: sorted.skippedUnsupported,
      displaySourceFilenames: sorted.displaySourceFilenames,
      skippedNotice: sorted.skippedUnsupportedNotice,
    );
  }
}
