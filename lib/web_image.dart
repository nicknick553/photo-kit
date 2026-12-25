/// Browser-side image helpers shared by the web apps (web only: import this
/// library from web code, never from a native-only file).
///
/// What's here, and the lessons baked into each:
/// - HEIC to JPEG via the bundled heic2any converter. Each app's
///   web/index.html must load it from this package:
///   `<script src="assets/packages/photo_kit/assets/heic2any.min.js" defer></script>`
///   Photos from newer iPhones it can't read go to a bigger, newer converter,
///   fetched from this package only when one turns up.
/// - Downscaling through the browser's own decoder (Safari decodes HEIC
///   natively; Flutter's wasm codecs can't), with eager release of decoded
///   bitmaps and canvases so iOS Safari doesn't run out of memory.
/// - Video poster frames, Blob handles for streaming big files, and a
///   one-click download that works on iPhone and corrects old file names.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:web/web.dart' as web;

import 'src/heic_modern.dart';

@JS('heic2any')
external JSPromise<JSAny?> _heic2anyJs(JSObject options);

/// The bundled heic2any converter (this package's assets/heic2any.min.js,
/// loaded deferred from each app's index.html) — decodes iPhone HEIC in ANY browser, including Safari
/// versions whose own <img> can't.
bool get heicConverterAvailable {
  try {
    return globalContext.hasProperty('heic2any'.toJS).toDart;
  } catch (_) {
    return false;
  }
}

/// HEIC/HEIF sniff by ISO-BMFF ftyp brand.
bool sniffIsHeic(Uint8List b) {
  if (b.length < 12) return false;
  if (String.fromCharCodes(b.sublist(4, 8)) != 'ftyp') return false;
  final brand = String.fromCharCodes(b.sublist(8, 12)).toLowerCase();
  return brand.startsWith('hei') ||
      brand.startsWith('hev') ||
      brand.startsWith('mif') ||
      brand.startsWith('msf');
}

// Set once the older converter has failed on a photo the newer one could
// read: the rest of that phone's photos will be the same, so go straight to
// the newer one.
bool _preferModernHeic = false;

/// Convert HEIC bytes to JPEG. Null on any failure.
///
/// Tries the small converter that ships with the page (heic2any) first. It
/// can't read HEIC files from some newer iPhones (its 2020-era decoder
/// rejects them), so those go to the newer, bigger converter, which is only
/// downloaded when a photo needs it.
Future<Uint8List?> heicToJpeg(Uint8List bytes,
    {double quality = 0.92}) async {
  if (_preferModernHeic) {
    return await heicToJpegModern(bytes, quality: quality) ??
        await _heic2any(bytes, quality);
  }
  final first = await _heic2any(bytes, quality);
  if (first != null) return first;
  final second = await heicToJpegModern(bytes, quality: quality);
  if (second != null) _preferModernHeic = true;
  return second;
}

Future<Uint8List?> _heic2any(Uint8List bytes, double quality) async {
  if (!heicConverterAvailable) return null;
  try {
    final blob = web.Blob(
      [bytes.toJS].toJS,
      web.BlobPropertyBag(type: 'image/heic'),
    );
    final opts = JSObject();
    opts.setProperty('blob'.toJS, blob);
    opts.setProperty('toType'.toJS, 'image/jpeg'.toJS);
    opts.setProperty('quality'.toJS, quality.toJS);
    // Never let one odd file hold up the rest of the batch.
    final res = await _heic2anyJs(opts)
        .toDart
        .timeout(const Duration(seconds: 90));
    web.Blob? out;
    if (res != null && res.isA<JSArray>()) {
      final list = (res as JSArray).toDart;
      if (list.isNotEmpty && list.first != null &&
          list.first!.isA<web.Blob>()) {
        out = list.first! as web.Blob;
      }
    } else if (res != null && res.isA<web.Blob>()) {
      out = res as web.Blob;
    }
    if (out == null) return null;
    final buf = await out.arrayBuffer().toDart;
    final result = buf.toDart.asUint8List();
    return result.length < 200 ? null : result;
  } catch (_) {
    return null;
  }
}

/// GET a (CORS-enabled) URL's bytes — used to repair stored HEIC photos.
Future<Uint8List?> fetchUrlBytes(String url) async {
  try {
    final resp = await web.window.fetch(url.toJS).toDart;
    if (!resp.ok) return null;
    final buf = await resp.arrayBuffer().toDart;
    return buf.toDart.asUint8List();
  } catch (_) {
    return null;
  }
}

/// Browser-native image downscaling: decode via an <img> element (Safari
/// decodes iPhone HEIC natively — Flutter's own wasm codecs cannot), draw to
/// a canvas at the target size, re-encode as JPEG.
///
/// Written for maximum Safari compatibility: the blob carries the REAL mime
/// type (Safari won't decode from application/octet-stream), decoding falls
/// back to the classic load event when `img.decode()` misbehaves, and export
/// uses `canvas.toDataURL` — the oldest, most portable path, no async
/// callback interop.
///
/// Returns null on any failure — callers fall back to the raw bytes /
/// Flutter-codec path.
Future<Uint8List?> downscaleImage(
  Uint8List bytes, {
  required int maxDimension,
  double quality = 0.85,
  String mime = 'image/jpeg',
}) async {
  final direct = await _downscaleViaImg(bytes, mime, maxDimension, quality);
  if (direct != null) return direct;
  // Browser couldn't decode it — iPhone HEIC on Safari versions without
  // native <img> HEIC support lands here. Convert with the bundled decoder,
  // then scale the JPEG.
  if (sniffIsHeic(bytes)) {
    final jpeg = await heicToJpeg(bytes);
    if (jpeg != null) {
      return await _downscaleViaImg(
              jpeg, 'image/jpeg', maxDimension, quality) ??
          jpeg;
    }
  }
  return null;
}

Future<Uint8List?> _downscaleViaImg(
    Uint8List bytes, String mime, int maxDimension, double quality) async {
  String? objectUrl;
  web.HTMLImageElement? img;
  try {
    final blob = web.Blob(
      [bytes.toJS].toJS,
      web.BlobPropertyBag(type: mime.isEmpty ? 'image/jpeg' : mime),
    );
    objectUrl = web.URL.createObjectURL(blob);
    img = web.document.createElement('img') as web.HTMLImageElement;
    img.src = objectUrl;
    if (!await _awaitLoad(img)) return null;
    return _drawScaled(img, maxDimension, quality);
  } catch (_) {
    return null;
  } finally {
    // Drop the decoded full-res bitmap NOW — Safari's GC is lazy about
    // multi-MB image buffers, and a repair sweep decodes many in a row.
    img?.removeAttribute('src');
    if (objectUrl != null) web.URL.revokeObjectURL(objectUrl);
  }
}

/// Same downscale, but sourced from a (CORS-enabled) URL — used to backfill
/// thumbnails for photos whose upload-time thumb failed. The storage must
/// serve `Access-Control-Allow-Origin` on download URLs so the canvas stays
/// untainted with crossOrigin=anonymous.
Future<Uint8List?> downscaleImageFromUrl(
  String url, {
  required int maxDimension,
  double quality = 0.85,
}) async {
  web.HTMLImageElement? img;
  try {
    img = web.document.createElement('img') as web.HTMLImageElement;
    img.crossOrigin = 'anonymous';
    img.src = url;
    if (!await _awaitLoad(img)) return null;
    return _drawScaled(img, maxDimension, quality);
  } catch (_) {
    return null;
  } finally {
    // Same eager release as above — this path decodes stored originals.
    img?.removeAttribute('src');
  }
}

/// True once the image has real pixels. Tries `decode()` first; if that
/// rejects or lies (Safari has done both), falls back to load/error events.
Future<bool> _awaitLoad(web.HTMLImageElement img) async {
  try {
    await img.decode().toDart;
  } catch (_) {}
  if (img.naturalWidth > 0) return true;
  final completer = Completer<bool>();
  img.addEventListener(
      'load',
      ((web.Event _) {
        if (!completer.isCompleted) completer.complete(true);
      }).toJS);
  img.addEventListener(
      'error',
      ((web.Event _) {
        if (!completer.isCompleted) completer.complete(false);
      }).toJS);
  if (img.complete) return img.naturalWidth > 0;
  try {
    final ok = await completer.future.timeout(const Duration(seconds: 20));
    return ok && img.naturalWidth > 0;
  } catch (_) {
    return false;
  }
}

Uint8List? _drawScaled(
    web.HTMLImageElement img, int maxDimension, double quality) {
  final w = img.naturalWidth;
  final h = img.naturalHeight;
  if (w == 0 || h == 0) return null;
  final long = w > h ? w : h;
  final scale = long > maxDimension ? maxDimension / long : 1.0;
  final tw = (w * scale).round();
  final th = (h * scale).round();
  final canvas =
      web.document.createElement('canvas') as web.HTMLCanvasElement;
  canvas.width = tw;
  canvas.height = th;
  canvas.context2D.drawImage(img, 0, 0, tw, th);
  final dataUrl = canvas.toDataURL('image/jpeg', quality.toJS);
  // iOS Safari keeps canvas backing stores until GC AND enforces a global
  // canvas-memory budget — zero the canvas to release the pixels now.
  canvas.width = 0;
  canvas.height = 0;
  final comma = dataUrl.indexOf(',');
  if (!dataUrl.startsWith('data:image') || comma < 0) return null;
  final out = base64Decode(dataUrl.substring(comma + 1));
  if (out.length < 200) return null; // refuse obviously-empty output
  return Uint8List.fromList(out);
}

/// Step-by-step pipeline report for one picked file — surfaced in-app so a
/// failing device can tell us exactly which leg breaks (magic bytes, Safari
/// <img> decode, canvas export, Flutter codec).
Future<String> diagnoseImagePipeline(
    Uint8List bytes, String? mime, String name) async {
  final b = StringBuffer();
  b.writeln('file: $name');
  b.writeln('picker mime: ${mime ?? '(null)'}');
  b.writeln('bytes: ${bytes.length}');
  b.writeln('sniffed: ${_sniff(bytes)}');
  b.writeln('heic2any: ${heicConverterAvailable ? 'loaded' : 'MISSING'}');
  if (sniffIsHeic(bytes)) {
    final jpeg = await heicToJpeg(bytes);
    b.writeln(
        'heic2any convert: ${jpeg == null ? 'FAILED' : '${jpeg.length} bytes'}');
  }
  String? objectUrl;
  try {
    final blob = web.Blob(
      [bytes.toJS].toJS,
      web.BlobPropertyBag(
          type: (mime == null || mime.isEmpty) ? 'image/jpeg' : mime),
    );
    objectUrl = web.URL.createObjectURL(blob);
    final img = web.document.createElement('img') as web.HTMLImageElement;
    img.src = objectUrl;
    var decodeErr = '';
    try {
      await img.decode().toDart;
    } catch (e) {
      decodeErr = '$e';
    }
    b.writeln('img.decode: ${decodeErr.isEmpty ? 'ok' : 'ERR $decodeErr'}');
    b.writeln('img natural: ${img.naturalWidth}x${img.naturalHeight}');
    if (img.naturalWidth > 0) {
      try {
        final out = _drawScaled(img, 400, 0.8);
        b.writeln(
            'canvas export: ${out == null ? 'NULL' : '${out.length} bytes'}');
      } catch (e) {
        b.writeln('canvas export: THROWS $e');
      }
    }
  } catch (e) {
    b.writeln('img path: THROWS $e');
  } finally {
    if (objectUrl != null) web.URL.revokeObjectURL(objectUrl);
  }
  try {
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: 64);
    final frame = await codec.getNextFrame();
    b.writeln('flutter codec: ok ${frame.image.width}x${frame.image.height}');
    frame.image.dispose();
  } catch (e) {
    b.writeln('flutter codec: ERR ${e.toString().split('\n').first}');
  }
  return b.toString();
}

/// Same idea for a stored photo URL — separates CORS-taint failures from
/// decode failures on the repair path.
Future<String> diagnoseUrlPipeline(String url) async {
  final b = StringBuffer();
  try {
    final img = web.document.createElement('img') as web.HTMLImageElement;
    img.src = url;
    final ok = await _awaitLoad(img);
    b.writeln(
        'img plain: ${ok ? 'ok ${img.naturalWidth}x${img.naturalHeight}' : 'FAILED'}');
  } catch (e) {
    b.writeln('img plain: THROWS $e');
  }
  try {
    final img = web.document.createElement('img') as web.HTMLImageElement;
    img.crossOrigin = 'anonymous';
    img.src = url;
    final ok = await _awaitLoad(img);
    b.writeln('img anonymous: ${ok ? 'ok' : 'FAILED'}');
    if (ok) {
      try {
        final out = _drawScaled(img, 400, 0.8);
        b.writeln(
            'export: ${out == null ? 'NULL' : '${out.length} bytes'}');
      } catch (e) {
        b.writeln('export: THROWS $e');
      }
    }
  } catch (e) {
    b.writeln('img anonymous: THROWS $e');
  }
  return b.toString();
}

String _sniff(Uint8List b) {
  if (b.length > 3 && b[0] == 0xFF && b[1] == 0xD8) return 'JPEG';
  if (b.length > 8 && b[0] == 0x89 && b[1] == 0x50) return 'PNG';
  if (b.length > 12) {
    final ftyp = String.fromCharCodes(b.sublist(4, 12));
    if (ftyp.startsWith('ftyp')) {
      return 'ISO-BMFF ftyp=${ftyp.substring(4)} (HEIC/HEIF family)';
    }
  }
  if (b.length > 4 && String.fromCharCodes(b.sublist(0, 4)) == 'RIFF') {
    return 'RIFF (WebP?)';
  }
  final magic = b
      .take(12)
      .map((x) => x.toRadixString(16).padLeft(2, '0'))
      .join(' ');
  return 'unknown ($magic)';
}

/// Handle to the browser-managed Blob behind an object URL (XFile.path on
/// web) — lets big files stream to Storage via putBlob WITHOUT reading the
/// bytes into memory (a 4K video would OOM iOS Safari otherwise).
Future<web.Blob?> blobFromObjectUrl(String objectUrl) =>
    fetchBlob(objectUrl);

/// Grab a representative frame from a video (object URL or network URL with
/// CORS) and return it as a JPEG thumbnail. Best-effort — null means the
/// tile shows a placeholder with a play icon instead.
Future<Uint8List?> videoThumbnail(
  String src, {
  int maxDimension = 400,
  double quality = 0.8,
  bool crossOrigin = false,
}) async {
  web.HTMLVideoElement? video;
  try {
    video = web.document.createElement('video') as web.HTMLVideoElement;
    if (crossOrigin) video.crossOrigin = 'anonymous';
    video.muted = true;
    video.setAttribute('playsinline', '');
    video.preload = 'auto';
    video.src = src;
    final loaded = Completer<bool>();
    video.addEventListener(
        'loadeddata',
        ((web.Event _) {
          if (!loaded.isCompleted) loaded.complete(true);
        }).toJS);
    video.addEventListener(
        'error',
        ((web.Event _) {
          if (!loaded.isCompleted) loaded.complete(false);
        }).toJS);
    video.load();
    final ok = await loaded.future
        .timeout(const Duration(seconds: 20), onTimeout: () => false);
    if (!ok) return null;
    // Seek slightly in for a non-black frame.
    if (video.duration.isFinite && video.duration > 1) {
      final seeked = Completer<bool>();
      video.addEventListener(
          'seeked',
          ((web.Event _) {
            if (!seeked.isCompleted) seeked.complete(true);
          }).toJS);
      video.currentTime = 0.5;
      final seekOk = await seeked.future
          .timeout(const Duration(seconds: 10), onTimeout: () => false);
      // Mid-seek the element can display a solid black frame; a black JPEG
      // passes the size guard and would be stored forever. Bail instead —
      // the tile shows a placeholder and the repair queue retries later.
      if (!seekOk) return null;
    }
    final w = video.videoWidth;
    final h = video.videoHeight;
    if (w == 0 || h == 0) return null;
    final long = w > h ? w : h;
    final scale = long > maxDimension ? maxDimension / long : 1.0;
    final tw = (w * scale).round();
    final th = (h * scale).round();
    final canvas =
        web.document.createElement('canvas') as web.HTMLCanvasElement;
    canvas.width = tw;
    canvas.height = th;
    canvas.context2D.drawImage(video, 0, 0, tw, th);
    final dataUrl = canvas.toDataURL('image/jpeg', quality.toJS);
    canvas.width = 0; // release the backing store (see _drawScaled)
    canvas.height = 0;
    final comma = dataUrl.indexOf(',');
    if (!dataUrl.startsWith('data:image') || comma < 0) return null;
    final out = base64Decode(dataUrl.substring(comma + 1));
    return out.length < 200 ? null : Uint8List.fromList(out);
  } catch (_) {
    return null;
  } finally {
    // preload='auto' can buffer a big slice of the file; Safari keeps it
    // until the element is GC'd. Detach and reload-empty to free it now.
    if (video != null) {
      video.removeAttribute('src');
      video.load();
    }
  }
}

bool get _isIOS {
  final ua = web.window.navigator.userAgent;
  return RegExp(r'iPad|iPhone|iPod').hasMatch(ua) ||
      (ua.contains('Mac') && web.window.navigator.maxTouchPoints > 1);
}

/// GET a (CORS-enabled) URL as a browser-managed Blob. Unlike
/// [fetchUrlBytes], the data is never copied into the app's own memory (the
/// browser can keep a big video on disk), so large downloads don't strain
/// the tab.
Future<web.Blob?> fetchBlob(String url) async {
  try {
    final resp = await web.window.fetch(url.toJS).toDart;
    if (!resp.ok) return null;
    return await resp.blob().toDart;
  } catch (_) {
    return null;
  }
}

/// The real image type of a file from its first bytes (falling back to the
/// served content type), as a file extension. Null when unknown.
String? _imageExtFor(Uint8List b, String mime) {
  if (b.length >= 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF) {
    return '.jpg';
  }
  if (b.length >= 4 &&
      b[0] == 0x89 &&
      b[1] == 0x50 &&
      b[2] == 0x4E &&
      b[3] == 0x47) {
    return '.png';
  }
  if (b.length >= 3 && b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46) {
    return '.gif';
  }
  if (b.length >= 12 &&
      String.fromCharCodes(b.sublist(0, 4)) == 'RIFF' &&
      String.fromCharCodes(b.sublist(8, 12)) == 'WEBP') {
    return '.webp';
  }
  if (sniffIsHeic(b)) return '.heic';
  final m = mime.toLowerCase();
  if (m == 'image/jpeg') return '.jpg';
  if (m == 'image/png') return '.png';
  if (m == 'image/heic' || m == 'image/heif') return '.heic';
  return null;
}

/// [name] with its extension swapped for [ext] (kept when it already
/// matches, counting .jpeg as .jpg and .heif as .heic).
String _withExt(String name, String ext) {
  String norm(String e) {
    final l = e.toLowerCase();
    if (l == '.jpeg') return '.jpg';
    if (l == '.heif') return '.heic';
    return l;
  }

  final dot = name.lastIndexOf('.');
  final hasExt = dot > 0 && name.length - dot <= 6;
  final cur = hasExt ? name.substring(dot) : '';
  if (norm(cur) == norm(ext)) return name;
  final stem = hasExt ? name.substring(0, dot) : name;
  return '$stem$ext';
}

/// Trigger a real file download of [url] to the device, named [filename].
///
/// Desktop and Android: fetch the file as a browser Blob (the storage must
/// serve CORS headers, so the fetch is clean; the data stays in the browser, not
/// the app, so big videos are fine) and click a hidden anchor with the
/// `download` attribute, a true one-click save that keeps the filename.
/// With [checkImageType], the extension is corrected to the file's real
/// type (an older upload may hold HEIC data under a .jpg name).
///
/// iPhone / iPad: Safari ignores the download attribute and blocks a new tab
/// opened after any wait, so the file itself opens in a new tab right away
/// (call this straight from the tap, before any await). Safari's viewer
/// then offers Share / Save.
///
/// Any failure falls back to opening the file in a new tab.
Future<void> downloadFile(String url, String filename,
    {bool checkImageType = false}) async {
  if (_isIOS) {
    try {
      web.window.open(url, '_blank');
    } catch (_) {}
    return;
  }
  try {
    final blob = await fetchBlob(url);
    if (blob == null) {
      web.window.open(url, '_blank');
      return;
    }
    var name = filename;
    if (checkImageType) {
      try {
        final head =
            (await blob.slice(0, 16).arrayBuffer().toDart).toDart.asUint8List();
        final real = _imageExtFor(head, blob.type);
        if (real != null) name = _withExt(name, real);
      } catch (_) {}
    }
    final objUrl = web.URL.createObjectURL(blob);
    final a = web.document.createElement('a') as web.HTMLAnchorElement;
    a.href = objUrl;
    a.download = name;
    // Some browsers only follow a click on an anchor that's in the page.
    final body = web.document.body;
    body?.appendChild(a);
    a.click();
    body?.removeChild(a);
    // Revoking at once can cancel the save in some browsers; the blob is
    // released a minute later instead.
    Future<void>.delayed(
        const Duration(seconds: 60), () => web.URL.revokeObjectURL(objUrl));
  } catch (_) {
    try {
      web.window.open(url, '_blank');
    } catch (_) {}
  }
}
