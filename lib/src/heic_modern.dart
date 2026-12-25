import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// Newer HEIC converter (this package's assets/heic-to.js, the unmodified browser build of
/// heic-to 1.6.7, LGPL-3.0, https://github.com/hoppergee/heic-to). It carries
/// a current HEIC decoder, for iPhone photos the older heic2any can't read.
/// About 3 MB, so it is fetched only when a photo needs it.
Future<bool>? _loading;

bool get _present => globalContext.hasProperty('HeicTo'.toJS).toDart;

Future<bool> _ensureLoaded() => _loading ??= _load();

Future<bool> _load() async {
  if (_present) return true;
  final done = Completer<bool>();
  void finish(bool ok) {
    if (!done.isCompleted) done.complete(ok);
  }

  final script =
      web.document.createElement('script') as web.HTMLScriptElement;
  script.addEventListener('load', ((web.Event _) => finish(true)).toJS);
  script.addEventListener('error', ((web.Event _) => finish(false)).toJS);
  script.src = 'assets/packages/photo_kit/assets/heic-to.js';
  web.document.head!.appendChild(script);
  final ok = await done.future
      .timeout(const Duration(seconds: 60), onTimeout: () => false);
  if (ok && _present) return true;
  _loading = null; // a dropped connection: try again on the next photo
  return false;
}

/// HEIC bytes to JPEG bytes, or null on any failure.
Future<Uint8List?> heicToJpegModern(Uint8List bytes,
    {double quality = 0.92}) async {
  try {
    if (!await _ensureLoaded()) return null;
    final opts = JSObject();
    opts.setProperty(
        'blob'.toJS,
        web.Blob(
          [bytes.toJS].toJS,
          web.BlobPropertyBag(type: 'image/heic'),
        ));
    opts.setProperty('type'.toJS, 'image/jpeg'.toJS);
    opts.setProperty('quality'.toJS, quality.toJS);
    final JSPromise<JSAny?> job =
        globalContext.callMethod('HeicTo'.toJS, opts);
    final res = await job.toDart.timeout(const Duration(seconds: 90));
    if (res == null || !res.isA<web.Blob>()) return null;
    final buf = await (res as web.Blob).arrayBuffer().toDart;
    final out = buf.toDart.asUint8List();
    return out.length < 200 ? null : out;
  } catch (_) {
    return null;
  }
}
