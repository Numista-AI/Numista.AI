import 'dart:typed_data';

import 'package:firebase_storage/firebase_storage.dart';
import 'package:http/http.dart' as http;

import '../constants.dart';
import 'http_auth_client.dart';

/// Object written by [OwnerPhotoObjectStore.putData].
class OwnerPhotoStoredObject {
  const OwnerPhotoStoredObject({required this.bucket, required this.fullPath});

  final String bucket;
  final String fullPath;
}

/// Storage seam used by [OwnerPhotoUploader]. Production uses Firebase Storage.
abstract class OwnerPhotoObjectStore {
  Future<OwnerPhotoStoredObject> putData({
    required String path,
    required Uint8List data,
    required String contentType,
  });
}

class FirebaseOwnerPhotoObjectStore implements OwnerPhotoObjectStore {
  @override
  Future<OwnerPhotoStoredObject> putData({
    required String path,
    required Uint8List data,
    required String contentType,
  }) async {
    final ref = FirebaseStorage.instance.ref(path);
    await ref.putData(data, SettableMetadata(contentType: contentType));
    return OwnerPhotoStoredObject(bucket: ref.bucket, fullPath: ref.fullPath);
  }
}

/// One owner photo after the compressed and original Storage writes.
class UploadedOwnerPhoto {
  const UploadedOwnerPhoto({
    required this.id,
    required this.url,
    required this.originalUrl,
    required this.caption,
    required this.uploadedAt,
  });

  final String id;
  final String url;
  final String originalUrl;
  final String caption;
  final String uploadedAt;

  Map<String, dynamic> toMap() => {
    'id': id,
    'url': url,
    'original_url': originalUrl,
    'caption': caption,
    'uploaded_at': uploadedAt,
  };
}

/// Shared Storage upload extracted from coin-detail `_addOwnerPhoto`.
///
/// Writes the compressed object and the original object with `putData`,
/// converting HEIC/HEIF through `/api/convert_heic` first. Callers persist
/// the returned map themselves.
class OwnerPhotoUploader {
  OwnerPhotoUploader({OwnerPhotoObjectStore? store})
    : _store = store ?? FirebaseOwnerPhotoObjectStore();

  final OwnerPhotoObjectStore _store;
  int _lastPhotoMillis = 0;
  int _sameMillisCount = 0;

  /// When set, [instance] uses this uploader instead of Firebase Storage.
  static OwnerPhotoUploader? debugOverride;

  static OwnerPhotoUploader get instance =>
      debugOverride ?? OwnerPhotoUploader();

  Future<UploadedOwnerPhoto> upload({
    required String userEmail,
    required String coinId,
    required Uint8List bytes,
    required String fileExtension,
    String caption = '',
  }) async {
    var ext = fileExtension.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    if (ext.isEmpty) ext = 'jpg';
    var uploadBytes = bytes;

    if (ext == 'heic' || ext == 'heif') {
      try {
        final uri = Uri.parse('$kApiBaseUrl/api/convert_heic');
        final response = await HttpAuthClient.multipartPost(
          uri,
          files: [
            http.MultipartFile.fromBytes(
              'image',
              uploadBytes,
              filename: 'photo.$ext',
            ),
          ],
          timeout: const Duration(seconds: 30),
        );
        if (response.statusCode == 200 &&
            response.headers['x-converted'] == 'true') {
          uploadBytes = Uint8List.fromList(await response.stream.toBytes());
          ext = 'jpg';
        }
      } catch (_) {}
    }

    final photoId = _nextPhotoId();
    final compressedPath =
        'users/$userEmail/coins/$coinId/owner_photo_$photoId.$ext';
    final originalPath =
        'users/$userEmail/coins/$coinId/owner_photo_${photoId}_original.$ext';
    final contentType = 'image/$ext';

    final compressed = await _store.putData(
      path: compressedPath,
      data: uploadBytes,
      contentType: contentType,
    );
    final original = await _store.putData(
      path: originalPath,
      data: uploadBytes,
      contentType: contentType,
    );

    return UploadedOwnerPhoto(
      id: photoId,
      url: 'gs://${compressed.bucket}/${compressed.fullPath}',
      originalUrl: 'gs://${original.bucket}/${original.fullPath}',
      caption: caption,
      uploadedAt: DateTime.now().toIso8601String(),
    );
  }

  /// Millisecond id, matching coin detail. A second upload in the same
  /// millisecond gets a numeric suffix so front and back do not overwrite
  /// the same Storage object.
  String _nextPhotoId() {
    final millis = DateTime.now().millisecondsSinceEpoch;
    if (millis == _lastPhotoMillis) {
      _sameMillisCount += 1;
    } else {
      _lastPhotoMillis = millis;
      _sameMillisCount = 0;
    }
    final base = millis.toRadixString(36);
    if (_sameMillisCount == 0) return base;
    return '$base$_sameMillisCount';
  }
}
