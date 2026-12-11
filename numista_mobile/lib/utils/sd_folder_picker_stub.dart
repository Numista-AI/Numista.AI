import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

import 'sd_filename_sorter.dart';
import 'sd_folder_picker.dart';

Future<List<SdPickedPhoto>> _pickNativeImages() async {
  // Exact file_picker ^11.0.2 static API (FilePicker.platform was removed in v11).
  final result = await FilePicker.pickFiles(
    allowMultiple: true,
    type: FileType.image,
    withData: false,
    withReadStream: true,
  );
  if (result == null || result.files.isEmpty) return const <SdPickedPhoto>[];

  final out = <SdPickedPhoto>[];
  for (final f in result.files) {
    final base = f.name.trim();
    final rel = (f.path != null && f.path!.isNotEmpty)
        ? normalizeRelativePathForUpload(f.path!, base)
        : base;
    out.add(
      SdPickedPhoto(
        relativePath: rel,
        basename: base,
        sizeBytes: f.size,
        readBytes: () async {
          if (f.path != null && f.path!.isNotEmpty) {
            return await File(f.path!).readAsBytes();
          }
          if (f.readStream != null) {
            final builder = BytesBuilder(copy: false);
            await for (final chunk in f.readStream!) {
              builder.add(chunk);
            }
            return builder.takeBytes();
          }
          return f.bytes ?? Uint8List(0);
        },
        readThumbnailBytes: null,
      ),
    );
  }
  return out;
}

Future<List<SdPickedPhoto>> pickSdFolderRaw() => _pickNativeImages();

Future<List<SdPickedPhoto>> pickSdIndividualPhotosRaw() => _pickNativeImages();
