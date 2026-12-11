import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'sd_filename_sorter.dart';
import 'sd_folder_picker.dart';

const int _kClientDownscaleThresholdBytes = 14 * 1024 * 1024;
const int _kClientDownscaleMaxEdge = 4000;
const int _kLocalThumbMaxEdge = 160;

// Minimal JS interop for drag-and-drop directory traversal with looped readEntries()
// (eliminates the 100-file truncation bug on Chrome/Edge).
@JS()
extension type _JsFileSystemEntry._(JSObject _) implements JSObject {
  external bool get isFile;
  external bool get isDirectory;
  external String get name;
  external String get fullPath;
  external void file(JSFunction successCallback, [JSFunction? errorCallback]);
  external _JsDirectoryReader createReader();
}

@JS()
extension type _JsDirectoryReader._(JSObject _) implements JSObject {
  external void readEntries(JSFunction successCallback, [JSFunction? errorCallback]);
}

@JS()
extension type _JsDataTransferItemExt._(JSObject _) implements JSObject {
  external _JsFileSystemEntry? webkitGetAsEntry();
}

Future<Uint8List?> _renderFileToCanvasJpeg(
  web.File file, {
  required int maxEdge,
  required double quality,
}) async {
  web.ImageBitmap? bitmap;
  try {
    bitmap = await web.window.createImageBitmap(file).toDart;
    final srcW = bitmap.width;
    final srcH = bitmap.height;
    if (srcW <= 0 || srcH <= 0) return null;

    var dstW = srcW;
    var dstH = srcH;
    final longEdge = srcW > srcH ? srcW : srcH;
    if (longEdge > maxEdge) {
      final scale = maxEdge / longEdge;
      dstW = (srcW * scale).round().clamp(1, maxEdge);
      dstH = (srcH * scale).round().clamp(1, maxEdge);
    }

    final canvas = web.HTMLCanvasElement()
      ..width = dstW
      ..height = dstH;
    final ctx = canvas.getContext('2d') as web.CanvasRenderingContext2D?;
    if (ctx == null) return null;
    ctx.drawImage(bitmap, 0, 0, dstW.toDouble(), dstH.toDouble());

    final completer = Completer<web.Blob?>();
    canvas.toBlob(
      ((web.Blob? blob) {
        if (!completer.isCompleted) completer.complete(blob);
      }).toJS,
      'image/jpeg',
      quality.toJS,
    );
    final blob = await completer.future;
    if (blob == null) return null;
    final arrBuf = await blob.arrayBuffer().toDart;
    return arrBuf.toDart.asUint8List();
  } catch (_) {
    return null;
  } finally {
    // Always release GPU bitmap immediately to keep memory flat across 300 photos.
    try {
      bitmap?.close();
    } catch (_) {}
  }
}

SdPickedPhoto _wrapWebFile(web.File file, {String? overrideRelativePath}) {
  final base = file.name.trim();
  final rawRel = overrideRelativePath ?? file.webkitRelativePath;
  final rel = normalizeRelativePathForUpload(rawRel, base);
  return SdPickedPhoto(
    relativePath: rel,
    basename: base,
    sizeBytes: file.size,
    readBytes: () async {
      if (file.size > _kClientDownscaleThresholdBytes) {
        final scaled = await _renderFileToCanvasJpeg(
          file,
          maxEdge: _kClientDownscaleMaxEdge,
          quality: 0.92,
        );
        if (scaled != null && scaled.isNotEmpty) {
          return scaled;
        }
      }
      final arrBuf = await file.arrayBuffer().toDart;
      return arrBuf.toDart.asUint8List();
    },
    readThumbnailBytes: () => _renderFileToCanvasJpeg(
      file,
      maxEdge: _kLocalThumbMaxEdge,
      quality: 0.72,
    ),
  );
}

Future<List<SdPickedPhoto>> _openFileInput({required bool directoryMode}) {
  final completer = Completer<List<SdPickedPhoto>>();
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..multiple = true
    ..accept = 'image/*,.heic,.heif'
    ..style.display = 'none';
  if (directoryMode) {
    input.setAttribute('webkitdirectory', '');
  }

  void finish(List<SdPickedPhoto> list) {
    input.remove();
    if (!completer.isCompleted) completer.complete(list);
  }

  input.addEventListener(
    'change',
    ((web.Event _) {
      final files = input.files;
      if (files == null || files.length == 0) {
        finish(const <SdPickedPhoto>[]);
        return;
      }
      final out = <SdPickedPhoto>[];
      for (var i = 0; i < files.length; i++) {
        final f = files.item(i);
        if (f != null) out.add(_wrapWebFile(f));
      }
      finish(out);
    }).toJS,
  );

  input.addEventListener(
    'cancel',
    ((web.Event _) {
      finish(const <SdPickedPhoto>[]);
    }).toJS,
  );

  web.document.body?.appendChild(input);
  input.click();
  return completer.future;
}

Future<List<SdPickedPhoto>> pickSdFolderRaw() => _openFileInput(directoryMode: true);

Future<List<SdPickedPhoto>> pickSdIndividualPhotosRaw() =>
    _openFileInput(directoryMode: false);

/// Traverse drag-and-dropped folder/file entries using a full while-loop on
/// `dirReader.readEntries()` until empty (never truncates at 100 files).
Future<List<SdPickedPhoto>> readDroppedEntriesWeb(web.DataTransfer dataTransfer) async {
  final out = <SdPickedPhoto>[];
  final items = dataTransfer.items;

  Future<void> walkEntry(_JsFileSystemEntry entry) async {
    if (entry.isFile) {
      final c = Completer<web.File?>();
      entry.file(
        ((web.File f) {
          if (!c.isCompleted) c.complete(f);
        }).toJS,
        ((JSAny? _) {
          if (!c.isCompleted) c.complete(null);
        }).toJS,
      );
      final file = await c.future;
      if (file != null) {
        final cleanPath = entry.fullPath.startsWith('/')
            ? entry.fullPath.substring(1)
            : entry.fullPath;
        out.add(_wrapWebFile(file, overrideRelativePath: cleanPath));
      }
      return;
    }
    if (entry.isDirectory) {
      final reader = entry.createReader();
      while (true) {
        final c = Completer<List<_JsFileSystemEntry>>();
        reader.readEntries(
          ((JSArray<JSAny?> batch) {
            final entries = <_JsFileSystemEntry>[];
            for (var i = 0; i < batch.length; i++) {
              final raw = batch[i];
              if (raw != null) entries.add(raw as _JsFileSystemEntry);
            }
            if (!c.isCompleted) c.complete(entries);
          }).toJS,
          ((JSAny? _) {
            if (!c.isCompleted) c.complete(const <_JsFileSystemEntry>[]);
          }).toJS,
        );
        final batch = await c.future;
        if (batch.isEmpty) break;
        for (final child in batch) {
          await walkEntry(child);
        }
      }
    }
  }

  for (var i = 0; i < items.length; i++) {
    final item = items[i];
    final ext = item as _JsDataTransferItemExt;
    final entry = ext.webkitGetAsEntry();
    if (entry != null) {
      await walkEntry(entry);
    }
  }
  return out;
}
