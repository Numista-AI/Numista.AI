import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:ui_web' as ui_web;

import 'package:flutter/material.dart';
import 'package:web/web.dart' as web;

import 'box_qr_camera_scanner.dart';

bool isBoxQrCameraSupportedPlatform() {
  return web.window.has('BarcodeDetector') &&
      web.window.navigator.has('mediaDevices');
}

@JS('BarcodeDetector')
extension type _JsBarcodeDetector._(JSObject _) implements JSObject {
  external factory _JsBarcodeDetector([JSObject options]);
  external JSPromise<JSArray<JSObject>> detect(JSAny image);
}

Future<BoxQrCameraScanOutcome> scanBoxQrWithCameraPlatform(
  BuildContext context,
) async {
  if (!isBoxQrCameraSupportedPlatform()) {
    return const BoxQrCameraScanOutcome(
      unsupported: true,
      message:
          'Camera QR scanning requires a browser with BarcodeDetector (Chrome/Edge/Android Chrome). Use your handheld scanner or paste the QR link below.',
    );
  }

  final video = web.document.createElement('video') as web.HTMLVideoElement;
  video.autoplay = true;
  video.playsInline = true;
  video.muted = true;
  video.style.width = '100%';
  video.style.height = '100%';
  video.style.objectFit = 'cover';

  final viewId =
      'box-qr-cam-${DateTime.now().microsecondsSinceEpoch}';
  // ignore: undefined_prefixed_name
  ui_web.platformViewRegistry.registerViewFactory(viewId, (int _) => video);

  web.MediaStream? stream;
  Timer? pollTimer;
  var closed = false;

  void cleanup() {
    if (closed) return;
    closed = true;
    pollTimer?.cancel();
    if (stream != null) {
      for (final track in stream!.getTracks().toDart) {
        track.stop();
      }
      stream = null;
    }
    video.srcObject = null;
  }

  final result = await showDialog<BoxQrCameraScanOutcome>(
    context: context,
    barrierDismissible: true,
    builder: (dialogCtx) {
      String status = 'Starting camera...';
      var started = false;
      var scanning = false;

      return StatefulBuilder(
        builder: (ctx, setState) {
          if (!started) {
            started = true;
            () async {
              try {
                final constraints = {
                  'video': {
                    'width': {'ideal': 1280},
                    'height': {'ideal': 720},
                  },
                }.jsify() as web.MediaStreamConstraints;
                stream = await web.window.navigator.mediaDevices
                    .getUserMedia(constraints)
                    .toDart;
                if (closed) {
                  cleanup();
                  return;
                }
                video.srcObject = stream;
                await video.play().toDart;

                final detector = _JsBarcodeDetector(
                  {'formats': ['qr_code']}.jsify()! as JSObject,
                );
                if (ctx.mounted) {
                  setState(() => status = 'Point camera at QR code on label...');
                }
                pollTimer = Timer.periodic(
                  const Duration(milliseconds: 280),
                  (_) async {
                    if (closed || scanning) return;
                    if (video.readyState < 2) return;
                    scanning = true;
                    try {
                      final detected = await detector.detect(video).toDart;
                      final list = detected.toDart;
                      for (final item in list) {
                        final rawVal = item['rawValue'];
                        if (rawVal != null && rawVal.isA<JSString>()) {
                          final text = (rawVal as JSString).toDart.trim();
                          if (text.isNotEmpty) {
                            cleanup();
                            if (ctx.mounted && Navigator.of(ctx).canPop()) {
                              Navigator.of(ctx).pop(
                                BoxQrCameraScanOutcome(code: text),
                              );
                            }
                            return;
                          }
                        }
                      }
                    } catch (_) {
                      // Ignore transient frame decode errors while scanning
                    } finally {
                      scanning = false;
                    }
                  },
                );
              } catch (e) {
                if (ctx.mounted) {
                  setState(() {
                    status =
                        'Camera unavailable ($e). Use your handheld scanner or paste the link below.';
                  });
                }
              }
            }();
          }

          return AlertDialog(
            title: const Text('Scan Label QR Code'),
            content: SizedBox(
              width: 360,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    height: 240,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: HtmlElementView(viewType: viewId),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(status, style: const TextStyle(fontSize: 14)),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () {
                  cleanup();
                  Navigator.of(ctx).pop(const BoxQrCameraScanOutcome());
                },
                child: const Text('Cancel'),
              ),
            ],
          );
        },
      );
    },
  );

  cleanup();
  return result ?? const BoxQrCameraScanOutcome();
}
