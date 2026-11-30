import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';

/// Handles uploading feedback screenshots to Firebase Storage under support_screenshots/
/// (aligned with DEC-022 storage.rules — no user PII in path or custom metadata).
class BetaScreenshotService {
  static final FirebaseStorage _storage = FirebaseStorage.instance;

  /// Uploads raw image bytes under support_screenshots/beta_feedback/ and returns URL.
  /// If upload fails (e.g. offline or low bandwidth), returns null for fallback.
  static Future<String?> uploadScreenshot({
    required Uint8List imageBytes,
    required String userEmail,
  }) async {
    try {
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final fileName = 'support_screenshots/beta_feedback/fb_$timestamp.png';

      final ref = _storage.ref().child(fileName);
      final metadata = SettableMetadata(
        contentType: 'image/png',
        customMetadata: {
          'uploaded_at': DateTime.now().toIso8601String(),
        },
      );

      final uploadTask = await ref.putData(imageBytes, metadata);
      final downloadUrl = await uploadTask.ref.getDownloadURL();
      return downloadUrl;
    } catch (e) {
      debugPrint('BetaScreenshotService: GCS upload failed/fallback — $e');
      return null;
    }
  }
}
