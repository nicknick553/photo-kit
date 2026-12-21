/// Small helpers for uploading photos reliably. Works on web and native.
library;

import 'dart:typed_data';
import 'dart:ui' as ui;

/// Run [op], retrying with backoff (0.5s, 1s, 2s by default) to ride out the
/// network blips and storage 5xx/429 errors that are inevitable across
/// thousands of uploads. Rethrows the last error when every try fails, so
/// the caller can show a visible failure instead of silently dropping it.
Future<T> withRetry<T>(Future<T> Function() op,
    {int tries = 4,
    Duration firstDelay = const Duration(milliseconds: 500)}) async {
  var attempt = 0;
  while (true) {
    try {
      return await op();
    } catch (_) {
      attempt++;
      if (attempt >= tries) rethrow;
      await Future<void>.delayed(firstDelay * (1 << (attempt - 1)));
    }
  }
}

/// Last-resort encoder using Flutter's own image codec: scale to
/// [targetWidth] and encode as PNG. Null on any failure. Use it only when the
/// browser path fails (it can't read iPhone HEIC); the result is a PNG, so
/// store and label it as one.
Future<Uint8List?> encodePngWithFlutter(Uint8List bytes,
    {required int targetWidth}) async {
  ui.Image? img;
  try {
    final codec =
        await ui.instantiateImageCodec(bytes, targetWidth: targetWidth);
    final frame = await codec.getNextFrame();
    img = frame.image;
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    return data?.buffer.asUint8List();
  } catch (_) {
    return null;
  } finally {
    img?.dispose();
  }
}
