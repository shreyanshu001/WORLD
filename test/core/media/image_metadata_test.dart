import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:worlds/core/media/image_metadata.dart';
import 'package:worlds/core/media/picked_image.dart';

import '../../support/image_fixtures.dart';

// PNG -------------------------------------------------------------------

final _crcTable = List<int>.generate(256, (n) {
  var c = n;
  for (var k = 0; k < 8; k++) {
    c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
  }
  return c;
});

int crc32(List<int> bytes) {
  var c = 0xFFFFFFFF;
  for (final b in bytes) {
    c = _crcTable[(c ^ b) & 0xFF] ^ (c >> 8);
  }
  return c ^ 0xFFFFFFFF;
}

List<int> be32(int v) => [v >> 24, (v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF];

List<int> chunk(String type, List<int> data) {
  final typed = [...ascii(type), ...data];
  return [...be32(data.length), ...typed, ...be32(crc32(typed))];
}

/// A 2 by 2 RGBA PNG; [extra] chunks go between IHDR and IDAT.
Uint8List png({
  List<List<int>> extra = const [],
  List<int> trailer = const [],
}) {
  final rows = <int>[
    0, 255, 0, 0, 255, 0, 255, 0, 255, // filter 0, red, green
    0, 0, 0, 255, 255, 255, 255, 255, 128, // filter 0, blue, white (alpha)
  ];
  return Uint8List.fromList([
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
    ...chunk('IHDR', [...be32(2), ...be32(2), 8, 6, 0, 0, 0]),
    for (final c in extra) ...c,
    ...chunk('IDAT', ZLibCodec().encode(rows)),
    ...chunk('IEND', const []),
    ...trailer,
  ]);
}

// WebP ------------------------------------------------------------------

/// A 1 by 1 WebP with alpha (VP8X, ALPH, VP8), as used by Modernizr's WebP
/// feature detection.
final webpWithAlpha = base64Decode(
  'UklGRkoAAABXRUJQVlA4WAoAAAAQAAAAAAAAAAAAQUxQSAwAAAARBxAR/Q9ERP8DAABWUDgg'
  'GAAAABQBAJ0BKgEAAQAAAP4AAA3AAP7mtQAAAA==',
);

/// [webpWithAlpha] with EXIF and XMP chunks added and their flags set.
Uint8List webpWithMetadata() {
  List<int> le32(int v) => [
    v & 0xFF,
    (v >> 8) & 0xFF,
    (v >> 16) & 0xFF,
    v >> 24,
  ];
  List<int> riffChunk(String id, List<int> data) => [
    ...ascii(id),
    ...le32(data.length),
    ...data,
    if (data.length.isOdd) 0,
  ];
  final chunks = webpWithAlpha.sublist(12).toList();
  chunks[8] |= 0x0C; // VP8X flags: EXIF and XMP present
  final body = [
    ...chunks,
    ...riffChunk('EXIF', exifPayload(orientation: 1).sublist(6)),
    ...riffChunk('XMP ', ascii('<x:xmpmeta>XMP-SECRET</x:xmpmeta>')),
    ...riffChunk('ZZZZ', ascii('UNKNOWN-SECRET')),
  ];
  return Uint8List.fromList([
    ...ascii('RIFF'),
    ...le32(4 + body.length),
    ...ascii('WEBP'),
    ...body,
  ]);
}

// Decoding --------------------------------------------------------------

Future<({int width, int height, Uint8List rgba})> decode(Uint8List b) async {
  final codec = await ui.instantiateImageCodec(b);
  final frame = await codec.getNextFrame();
  final data = await frame.image.toByteData();
  return (
    width: frame.image.width,
    height: frame.image.height,
    rgba: data!.buffer.asUint8List(),
  );
}

Future<void> expectSamePicture(Uint8List a, Uint8List b) async {
  final x = await decode(a);
  final y = await decode(b);
  expect((y.width, y.height), (x.width, x.height));
  expect(y.rgba, x.rgba, reason: 'decoded pixels differ');
}

/// Real photos from the Flutter SDK and the pub cache, if present. They are
/// read, never committed.
File? sdkFile(String relative) {
  final root = Platform.environment['FLUTTER_ROOT'];
  if (root == null) return null;
  final f = File('$root/$relative');
  return f.existsSync() ? f : null;
}

File? pubCacheFile(String relative) {
  final cache =
      Platform.environment['PUB_CACHE'] ??
      (Platform.isWindows
          ? '${Platform.environment['LOCALAPPDATA']}/Pub/Cache'
          : '${Platform.environment['HOME']}/.pub-cache');
  final f = File('$cache/hosted/pub.dev/$relative');
  return f.existsSync() ? f : null;
}

/// The APPn segments left in a stripped JPEG, as (marker, payload start).
List<(int, List<int>)> appSegments(Uint8List b) {
  final out = <(int, List<int>)>[];
  var pos = 2;
  while (pos + 4 <= b.length && b[pos] == 0xFF) {
    final m = b[pos + 1];
    if (m == 0xDA || m == 0xD9) break;
    final len = (b[pos + 2] << 8) | b[pos + 3];
    if (m >= 0xE0 && m <= 0xEF || m == 0xFE) {
      out.add((m, b.sublist(pos + 4, pos + 2 + len)));
    }
    pos += 2 + len;
  }
  return out;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('JPEG', () {
    test('keeps the picture byte for byte and only the orientation of the '
        'Exif data', () {
      final out = stripImageMetadata(geotaggedJpeg(), ImageFormat.jpeg);
      expect(out, [
        ...soi,
        ...jfif,
        ...minimalExif(6),
        ...icc,
        ...dqt,
        ...sof,
        ...dht,
        ...sos,
        ...scan1,
        ...dht,
        ...sos,
        ...scan2,
        ...eoi,
      ]);
      expectNoSecrets(out);
    });

    test('reads a little-endian orientation', () {
      final out = stripImageMetadata(
        geotaggedJpeg(orientation: 8, little: true),
        ImageFormat.jpeg,
      );
      expect(containsSeq(out, minimalExif(8)), isTrue);
      expectNoSecrets(out);
    });

    test('an upright photo keeps no Exif block at all', () {
      final out = stripImageMetadata(
        geotaggedJpeg(orientation: 1),
        ImageFormat.jpeg,
      );
      expect(containsSeq(out, ascii('Exif')), isFalse);
      expectNoSecrets(out);
    });

    test('refuses what it cannot read', () {
      final full = geotaggedJpeg();
      for (final bad in [
        Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0, 0x10]), // cut header
        Uint8List.sublistView(full, 0, full.length - 60), // no EOI
        Uint8List.fromList([0x00, 0x00, 0xFF, 0xD9]), // no SOI
        Uint8List.fromList([...soi, 0xFF, 0xE1, 0xFF, 0xFF, 1, 2]), // length
        Uint8List.fromList([...soi, 0x12, ...eoi]), // not a marker
      ]) {
        expect(
          () => stripImageMetadata(bad, ImageFormat.jpeg),
          throwsA(isA<UnreadableImageException>()),
        );
      }
    });

    for (final (name, file) in [
      (
        'airplane.jpg (Flutter SDK)',
        sdkFile('engine/src/flutter/impeller/fixtures/airplane.jpg'),
      ),
      (
        'DashInNooglerHat.jpg (Flutter SDK)',
        sdkFile('engine/src/flutter/lib/ui/fixtures/DashInNooglerHat.jpg'),
      ),
      (
        'auto-angle.jpg (phone photo, rotated)',
        pubCacheFile('flutter_image_compress-2.5.1/example/img/auto-angle.jpg'),
      ),
    ]) {
      test('a real geotagged photo, $name, loses its GPS data and nothing '
          'of the picture', () async {
        final original = file!.readAsBytesSync();
        expect(
          containsSeq(original, [0x88, 0x25]) ||
              containsSeq(original, [0x25, 0x88]),
          isTrue,
          reason: 'the fixture should hold a GPS pointer',
        );
        final out = stripImageMetadata(original, ImageFormat.jpeg);

        for (final (marker, payload) in appSegments(out)) {
          if (marker == 0xE1) {
            // Only the minimal orientation block may remain.
            expect(payload.length, 0x22 - 2);
            expect(payload.sublist(0, 6), [...ascii('Exif'), 0, 0]);
          } else {
            bool startsWith(String id) =>
                payload.length >= id.length &&
                containsSeq(payload.sublist(0, id.length), ascii(id));
            expect(
              marker == 0xE0 && startsWith('JFIF\u0000') ||
                  marker == 0xE2 && startsWith('ICC_PROFILE\u0000') ||
                  marker == 0xEE && startsWith('Adobe'),
              isTrue,
              reason: 'APP${marker - 0xE0} should have been dropped',
            );
          }
        }
        expect(out.length, lessThan(original.length));
        await expectSamePicture(original, out);
      }, skip: file == null ? '$name is not on this computer' : false);
    }
  });

  group('PNG', () {
    final text = chunk('tEXt', [...ascii('Comment'), 0, ...ascii('SECRET')]);
    final itxt = chunk('iTXt', [
      ...ascii('XML:com.adobe.xmp'),
      0,
      0,
      0,
      0,
      0,
      ...ascii('XMP-SECRET'),
    ]);
    final exif = chunk('eXIf', exifPayload(orientation: 6).sublist(6));
    final time = chunk('tIME', [0x07, 0xEA, 11, 30, 12, 0, 0]);
    final gamma = chunk('gAMA', be32(45455));

    test('drops text, Exif and time chunks and keeps the picture', () async {
      final clean = png(extra: [gamma]);
      final dirty = png(
        extra: [text, gamma, itxt, exif, time],
        trailer: ascii('TRAILER-SECRET'),
      );
      final out = stripImageMetadata(dirty, ImageFormat.png);
      expect(out, clean);
      expectNoSecrets(out);
      await expectSamePicture(clean, out);
    });

    test('refuses an unknown critical chunk or a cut file', () {
      final unknown = png(
        extra: [
          chunk('ABCD', [1]),
        ],
      );
      final cut = png().sublist(0, 40);
      for (final bad in [unknown, cut]) {
        expect(
          () => stripImageMetadata(bad, ImageFormat.png),
          throwsA(isA<UnreadableImageException>()),
        );
      }
    });
  });

  group('WebP', () {
    test('drops EXIF, XMP and unknown chunks and clears their flags', () async {
      final out = stripImageMetadata(webpWithMetadata(), ImageFormat.webp);
      expect(out, webpWithAlpha);
      expectNoSecrets(out);
      await expectSamePicture(webpWithAlpha, out);
    });

    test('refuses a file without an image or with a bad size', () {
      final noImage = Uint8List.fromList([
        ...ascii('RIFF'), 4, 0, 0, 0, ...ascii('WEBP'), //
      ]);
      final badSize = Uint8List.fromList(webpWithAlpha)..[16] = 0xFF;
      for (final bad in [noImage, badSize]) {
        expect(
          () => stripImageMetadata(bad, ImageFormat.webp),
          throwsA(isA<UnreadableImageException>()),
        );
      }
    });
  });
}
