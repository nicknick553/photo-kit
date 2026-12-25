import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:photo_kit/photo_meta.dart';

List<int> u16(int v) => [v >> 8 & 255, v & 255];
List<int> u32(int v) => [...u16(v >> 16), ...u16(v)];
List<int> box(String kind, List<int> body) =>
    [...u32(body.length + 8), ...kind.codeUnits, ...body];

/// The smallest file laid out like an iPhone photo: a label, an index
/// pointing at the camera details, and a taken date.
Uint8List iphonePhoto(String label) {
  const taken = '2024:12:21 23:45:10\x00';
  final tiff = [
    ...'MM'.codeUnits, ...u16(42), ...u32(8), //
    ...u16(1), ...u16(0x8769), ...u16(4), ...u32(1), ...u32(26), ...u32(0),
    ...u16(1), ...u16(0x9003), ...u16(2), ...u32(taken.length), ...u32(44),
    ...u32(0),
    ...taken.codeUnits,
  ];
  final exif = [...u32(6), ...'Exif\x00\x00'.codeUnits, ...tiff];
  final ftyp = box('ftyp', [...label.codeUnits, ...u32(0), ...'mif1'.codeUnits]);
  List<int> meta(int at) => box('meta', [
        ...u32(0),
        ...box('iinf', [
          ...u32(0),
          ...u16(1),
          ...box('infe', [
            ...u32(2 << 24), ...u16(1), ...u16(0), ...'Exif'.codeUnits, 0 //
          ]),
        ]),
        ...box('iloc', [
          ...u32(0), 0x44, 0x00, ...u16(1), //
          ...u16(1), ...u16(0), ...u16(1), ...u32(at), ...u32(exif.length),
        ]),
      ]);
  final at = ftyp.length + meta(0).length + 8;
  return Uint8List.fromList([...ftyp, ...meta(at), ...box('mdat', exif)]);
}

void main() {
  final taken = DateTime(2024, 12, 21, 23, 45, 10);

  test('every iPhone label gives up its taken date', () async {
    for (final label in ['heic', 'heix', 'hevc', 'mif1', 'msf1']) {
      final m = await readPhotoMeta(iphonePhoto(label));
      expect(m.capturedAt, taken, reason: label);
    }
  });

  test('the photo itself is never changed', () async {
    final bytes = iphonePhoto('mif1');
    final before = Uint8List.fromList(bytes);
    await readPhotoMeta(bytes);
    expect(bytes, before);
  });
}
