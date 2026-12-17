import 'package:flutter/widgets.dart';

import 'box_qr_camera_scanner_stub.dart'
    if (dart.library.js_interop) 'box_qr_camera_scanner_web.dart';

class BoxQrCameraScanOutcome {
  final String? code;
  final bool unsupported;
  final String message;

  const BoxQrCameraScanOutcome({
    this.code,
    this.unsupported = false,
    this.message = '',
  });
}

class BoxQrCameraScanner {
  BoxQrCameraScanner._();

  static bool get isSupported => isBoxQrCameraSupportedPlatform();

  static Future<BoxQrCameraScanOutcome> scanOnce(BuildContext context) =>
      scanBoxQrWithCameraPlatform(context);
}
