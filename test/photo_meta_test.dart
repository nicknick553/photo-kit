import 'dart:typed_data';

import 'package:exif/exif.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_kit/photo_meta.dart';

IfdTag _ratios(List<Ratio> r) => IfdTag(
    tag: 0,
    tagType: 'Ratio',
    printable: r.toString(),
    values: IfdRatios(r));

IfdTag _ascii(String s) =>
    IfdTag(tag: 0, tagType: 'ASCII', printable: s, values: IfdBytes.empty());

void main() {
  group('parseExifDate', () {
    test('reads a normal camera date as wall clock', () {
      final d = parseExifDate('2024:07:04 18:04:11')!;
      expect(d, DateTime(2024, 7, 4, 18, 4, 11));
      expect(d.isUtc, isFalse);
    });
    test('rejects blank, zero and out of range dates', () {
      expect(parseExifDate(''), isNull);
      expect(parseExifDate('0000:00:00 00:00:00'), isNull);
      expect(parseExifDate('1970:01:01 00:00:00'), isNull);
      expect(parseExifDate('2026:02:30 10:00:00'), isNull);
    });
  });

  group('photoMetaFromTags', () {
    test('reads iPhone style GPS whose whole numbers print without /1', () {
      // Statue of Liberty: 40 deg 41' 21.37" N, 74 deg 2' 40.2" W.
      final lat = _ratios([Ratio(40, 1), Ratio(41, 1), Ratio(2137, 100)]);
      expect(lat.printable, '[40, 41, 2137/100]');
      final meta = photoMetaFromTags({
        'GPS GPSLatitude': lat,
        'GPS GPSLatitudeRef': _ascii('N'),
        'GPS GPSLongitude':
            _ratios([Ratio(74, 1), Ratio(2, 1), Ratio(402, 10)]),
        'GPS GPSLongitudeRef': _ascii('W'),
        'EXIF DateTimeOriginal': _ascii('2024:07:04 18:04:11'),
      });
      expect(meta.lat, closeTo(40.68927, 0.0001));
      expect(meta.lng, closeTo(-74.04450, 0.0001));
      expect(meta.capturedAtIso, '2024-07-04T18:04:11.000');
    });
    test('treats 0,0 and missing refs sensibly', () {
      final zero = _ratios([Ratio(0, 1), Ratio(0, 1), Ratio(0, 1)]);
      final meta =
          photoMetaFromTags({'GPS GPSLatitude': zero, 'GPS GPSLongitude': zero});
      expect(meta.hasLocation, isFalse);
      expect(meta.isEmpty, isTrue);
    });
    test('a single bad coordinate drops the whole location', () {
      final meta = photoMetaFromTags({
        'GPS GPSLatitude': _ratios([Ratio(95, 1), Ratio(0, 1), Ratio(0, 1)]),
        'GPS GPSLongitude': _ratios([Ratio(81, 1), Ratio(0, 1), Ratio(0, 1)]),
      });
      expect(meta.hasLocation, isFalse);
    });
  });

  test('readPhotoMeta never throws on junk bytes', () async {
    final meta = await readPhotoMeta(Uint8List.fromList([1, 2, 3]));
    expect(meta.isEmpty, isTrue);
  });
}
