/// Photo information read from a picture's EXIF: when it was taken and where.
///
/// Pure Dart, so it works on web AND on the native apps. Read it from the
/// ORIGINAL bytes, before any downscale or re-encode (those strip EXIF).
///
/// Lessons from all three apps are merged here:
/// - GPS is read from the raw EXIF rationals, not from the printed text. The
///   printed form drops "/1" from whole numbers ("[28, 19, 4127/100]"), which
///   made a text parser read most phone GPS as 0,0 and throw it away.
/// - A location of exactly 0,0, or one outside the globe, is treated as none.
/// - Capture time is WALL CLOCK with no time zone: it comes back as a plain
///   local DateTime. Never call `.toLocal()` on it or store it with a `Z`.
/// - Garbage dates like "0000:00:00" (or anything outside 1990 to 2100) are
///   treated as no date. Saved as they are, some databases refuse them and
///   the whole upload fails.
/// - iPhone photos carry different format labels ("heic", "heix", "mif1" and
///   so on), and the EXIF reader only knows some of them. The others are read
///   from a relabelled copy; the photo's own bytes are never changed.
library;

import 'dart:typed_data';

import 'package:exif/exif.dart';

/// What a photo's EXIF says about it. Any field the camera didn't record
/// stays null.
class PhotoMeta {
  /// When the photo was taken, as the camera's own clock showed it.
  final DateTime? capturedAt;
  final double? lat;
  final double? lng;

  const PhotoMeta({this.capturedAt, this.lat, this.lng});

  bool get hasLocation => lat != null && lng != null;
  bool get isEmpty => capturedAt == null && !hasLocation;

  /// [capturedAt] as a zone-less ISO string ("2026-12-20T18:04:11.000"),
  /// or null.
  String? get capturedAtIso => capturedAt?.toIso8601String();
}

/// Read [bytes]' EXIF. Never throws: an unreadable file gives an empty
/// [PhotoMeta].
Future<PhotoMeta> readPhotoMeta(Uint8List bytes) async {
  try {
    final tags = await readExifFromBytes(_readable(bytes));
    if (tags.isEmpty) return const PhotoMeta();
    return photoMetaFromTags(tags);
  } catch (_) {
    return const PhotoMeta();
  }
}

/// [bytes] as they are, or a copy labelled "heic" when they are an iPhone
/// photo with a label the EXIF reader doesn't know.
Uint8List _readable(Uint8List bytes) {
  if (bytes.length < 12) return bytes;
  if (String.fromCharCodes(bytes, 4, 8) != 'ftyp') return bytes;
  const others = {'heix', 'hevc', 'hevx', 'heim', 'heis', 'mif1', 'msf1'};
  if (!others.contains(String.fromCharCodes(bytes, 8, 12))) return bytes;
  return Uint8List.fromList(bytes)..setRange(8, 12, 'heic'.codeUnits);
}

/// Same as [readPhotoMeta] for tags already parsed by `readExifFromBytes`.
PhotoMeta photoMetaFromTags(Map<String, IfdTag> tags) {
  var lat = _coord(tags['GPS GPSLatitude'], tags['GPS GPSLatitudeRef'], 'S',
      max: 90);
  var lng = _coord(tags['GPS GPSLongitude'], tags['GPS GPSLongitudeRef'], 'W',
      max: 180);
  if (lat == null || lng == null || (lat == 0 && lng == 0)) {
    lat = null;
    lng = null;
  }
  return PhotoMeta(capturedAt: _captured(tags), lat: lat, lng: lng);
}

DateTime? _captured(Map<String, IfdTag> tags) {
  final raw = (tags['EXIF DateTimeOriginal'] ??
          tags['EXIF DateTimeDigitized'] ??
          tags['Image DateTime'])
      ?.printable;
  if (raw == null) return null;
  return parseExifDate(raw);
}

/// Parse an EXIF date ("YYYY:MM:DD HH:MM:SS", no zone) into a plain local
/// DateTime. Null for a blank, malformed or out-of-range (before 1990 or
/// after 2100) value.
DateTime? parseExifDate(String raw) {
  final m = RegExp(r'(\d{4}):(\d{2}):(\d{2})[ T](\d{2}):(\d{2}):(\d{2})')
      .firstMatch(raw.trim());
  if (m == null) return null;
  final parts = [for (var i = 1; i <= 6; i++) int.parse(m.group(i)!)];
  final dt = DateTime(
      parts[0], parts[1], parts[2], parts[3], parts[4], parts[5]);
  // DateTime rolls invalid parts over (month 13 becomes next January), so a
  // value that doesn't round-trip was garbage.
  if (dt.year != parts[0] || dt.month != parts[1] || dt.day != parts[2]) {
    return null;
  }
  if (dt.year < 1990 || dt.year > 2100) return null;
  return dt;
}

/// GPS is three rationals (degrees, minutes, seconds); a ref of S or W is
/// negative.
double? _coord(IfdTag? tag, IfdTag? refTag, String negativeRef,
    {required double max}) {
  if (tag == null) return null;
  final v = tag.values.toList();
  if (v.length < 3) return null;
  double part(dynamic r) {
    if (r is Ratio) {
      return r.denominator == 0 ? 0 : r.numerator / r.denominator;
    }
    return double.tryParse('$r') ?? 0;
  }

  final deg = part(v[0]) + part(v[1]) / 60 + part(v[2]) / 3600;
  final ref = (refTag?.printable ?? '').trim().toUpperCase();
  final signed = ref.startsWith(negativeRef) ? -deg : deg;
  if (signed.isNaN || signed.isInfinite || signed.abs() > max) return null;
  return signed;
}
