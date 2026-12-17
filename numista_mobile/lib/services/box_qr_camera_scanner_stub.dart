import 'package:flutter/widgets.dart';

import 'box_qr_camera_scanner.dart';

bool isBoxQrCameraSupportedPlatform() => false;

Future<BoxQrCameraScanOutcome> scanBoxQrWithCameraPlatform(
  BuildContext context,
) async {
  return const BoxQrCameraScanOutcome(
    unsupported: true,
    message:
        'Camera QR scan is only available on supported web browsers. Use your handheld scanner or paste the QR link below.',
  );
}
