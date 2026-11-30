import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

// Builders for hand-made files. The coordinates and texts are synthetic; the
// "SECRET" markers stand for anything that must not leave the phone.

List<int> seg(int marker, List<int> payload) => [
  0xFF,
  marker,
  (payload.length + 2) >> 8,
  (payload.length + 2) & 0xFF,
  ...payload,
];

List<int> ascii(String s) => const AsciiEncoder().convert(s);

/// An Exif APP1 payload with an orientation, a GPS IFD and a description.
List<int> exifPayload({required int orientation, bool little = false}) {
  List<int> u16(int v) => little ? [v & 0xFF, v >> 8] : [v >> 8, v & 0xFF];
  List<int> u32(int v) => little
      ? [v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, v >> 24]
      : [v >> 24, (v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF];
  const ifd0 = 8;
  const ifd0Size = 2 + 3 * 12 + 4;
  const gpsIfd = ifd0 + ifd0Size;
  const gpsSize = 2 + 1 * 12 + 4;
  const text = gpsIfd + gpsSize;
  final description = ascii('GPS-SECRET 51.5N 0.1W\u0000');
  return [
    ...ascii('Exif'), 0, 0, //
    ...(little ? ascii('II') : ascii('MM')), ...u16(42), ...u32(ifd0),
    // IFD0: ImageDescription, Orientation, GPS IFD pointer.
    ...u16(3),
    ...u16(0x010E), ...u16(2), ...u32(description.length), ...u32(text),
    ...u16(0x0112), ...u16(3), ...u32(1), ...u16(orientation), 0, 0,
    ...u16(0x8825), ...u16(4), ...u32(1), ...u32(gpsIfd),
    ...u32(0),
    // GPS IFD: GPSLatitudeRef "N".
    ...u16(1),
    ...u16(0x0001), ...u16(2), ...u32(2), ...ascii('N'), 0, 0, 0,
    ...u32(0),
    ...description,
  ];
}

final soi = [0xFF, 0xD8];
final eoi = [0xFF, 0xD9];
final jfif = seg(0xE0, [...ascii('JFIF'), 0, 1, 1, 0, 0, 1, 0, 1, 0, 0]);
final icc = seg(0xE2, [...ascii('ICC_PROFILE'), 0, 1, 1, ...ascii('icc')]);
final dqt = seg(0xDB, List.generate(65, (i) => i));
final sof = seg(0xC2, [8, 0, 16, 0, 16, 1, 1, 0x11, 0]);
final dht = seg(0xC4, [0x00, ...List.filled(16, 0), 0]);
final sos = seg(0xDA, [1, 1, 0, 0, 63, 0]);
// Scan data with a stuffed 0xFF00, a restart marker and fill bytes.
final scan1 = [0x12, 0xFF, 0x00, 0x34, 0xFF, 0xD0, 0x56];
final scan2 = [0x78, 0xFF, 0x00, 0x9A];

Uint8List geotaggedJpeg({int orientation = 6, bool little = false}) =>
    Uint8List.fromList([
      ...soi,
      ...jfif,
      ...seg(0xE1, exifPayload(orientation: orientation, little: little)),
      ...seg(0xE1, [
        ...ascii('http://ns.adobe.com/xap/1.0/'),
        0,
        ...ascii('<x:xmpmeta>XMP-SECRET</x:xmpmeta>'),
      ]),
      ...seg(0xED, [...ascii('Photoshop 3.0'), 0, ...ascii('IPTC-SECRET')]),
      ...seg(0xFE, ascii('COMMENT-SECRET')),
      ...seg(0xE2, [...ascii('MPF'), 0, ...ascii('MPF-SECRET')]),
      ...icc,
      ...dqt,
      ...sof,
      ...dht,
      ...sos,
      ...scan1,
      0xFF, 0xFF, // fill bytes before the next marker
      ...dht,
      ...sos,
      ...scan2,
      ...eoi,
      ...ascii('TRAILER-SECRET motion photo video'),
    ]);

/// The minimal Exif block the stripper writes for [orientation].
List<int> minimalExif(int orientation) => [
  0xFF, 0xE1, 0x00, 0x22, ...ascii('Exif'), 0, 0, //
  0x4D, 0x4D, 0x00, 0x2A, 0x00, 0x00, 0x00, 0x08,
  0x00, 0x01, 0x01, 0x12, 0x00, 0x03, 0x00, 0x00, 0x00, 0x01,
  0x00, orientation, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
];

bool containsSeq(List<int> haystack, List<int> needle) {
  outer:
  for (var i = 0; i + needle.length <= haystack.length; i++) {
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) continue outer;
    }
    return true;
  }
  return false;
}

void expectNoSecrets(List<int> bytes) {
  for (final s in [
    'SECRET',
    'XMP',
    'xap',
    'Photoshop',
    'TRAILER',
    'GPS',
    'COMMENT',
  ]) {
    expect(containsSeq(bytes, ascii(s)), isFalse, reason: '"$s" survived');
  }
}
