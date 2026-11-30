import 'dart:typed_data';

import 'package:worlds/core/media/picked_image.dart';

/// Thrown when an image's structure is not understood, so its metadata
/// cannot be removed with certainty. The image must then not be uploaded.
class UnreadableImageException implements Exception {
  const UnreadableImageException(this.reason);

  final String reason;

  @override
  String toString() => 'UnreadableImageException: $reason';
}

/// Returns [bytes] without the metadata a photo can carry: GPS position,
/// camera and owner details, timestamps, comments, XMP and IPTC blocks, and
/// anything after the image's end (for example a motion photo's video).
///
/// Only what decoding and colour need is kept, copied byte for byte, so the
/// picture itself is not re-encoded and loses no quality:
/// - JPEG: every non-application segment and the scan data, the JFIF and
///   Adobe headers, the ICC colour profile, and the orientation, which is
///   written back as a minimal Exif block holding nothing else (and only
///   when the photo is not upright already).
/// - PNG: the image, palette, transparency and colour chunks.
/// - WebP: the image, alpha, animation and ICC chunks.
///
/// Fails closed: anything not understood throws [UnreadableImageException]
/// rather than letting unknown bytes through.
Uint8List stripImageMetadata(Uint8List bytes, ImageFormat format) =>
    switch (format) {
      ImageFormat.jpeg => _stripJpeg(bytes),
      ImageFormat.png => _stripPng(bytes),
      ImageFormat.webp => _stripWebp(bytes),
    };

// ---------------------------------------------------------------- JPEG ----

const _soi = 0xD8;
const _eoi = 0xD9;
const _sos = 0xDA;
const _app0 = 0xE0;
const _app1 = 0xE1;
const _app2 = 0xE2;
const _app14 = 0xEE;
const _app15 = 0xEF;
const _com = 0xFE;

Uint8List _stripJpeg(Uint8List b) {
  if (b.length < 4 || b[0] != 0xFF || b[1] != _soi) {
    throw const UnreadableImageException('JPEG does not start with SOI');
  }
  final out = BytesBuilder(copy: false)..add(const [0xFF, _soi]);
  var pos = 2;
  var sawExif = false;

  while (true) {
    if (pos >= b.length) {
      throw const UnreadableImageException('JPEG ends before EOI');
    }
    if (b[pos] != 0xFF) {
      throw UnreadableImageException('expected a marker at byte $pos');
    }
    // Any number of 0xFF fill bytes may precede a marker.
    while (pos < b.length && b[pos] == 0xFF) {
      pos++;
    }
    if (pos >= b.length) {
      throw const UnreadableImageException('JPEG ends inside a marker');
    }
    final marker = b[pos++];

    if (marker == _eoi) {
      out.add(const [0xFF, _eoi]);
      // Bytes after EOI (thumbnails, motion-photo video) are dropped.
      return out.takeBytes();
    }
    if (marker == 0x00 || marker == _soi) {
      throw UnreadableImageException('unexpected marker 0x00 or SOI at $pos');
    }
    // TEM and restart markers carry no length.
    if (marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7)) {
      out.add([0xFF, marker]);
      continue;
    }

    if (pos + 2 > b.length) {
      throw const UnreadableImageException('JPEG ends inside a length');
    }
    final length = (b[pos] << 8) | b[pos + 1];
    if (length < 2 || pos + length > b.length) {
      throw UnreadableImageException('bad segment length at byte $pos');
    }
    final payload = Uint8List.sublistView(b, pos + 2, pos + length);
    final segmentEnd = pos + length;

    if (marker == _sos) {
      out
        ..add([0xFF, marker])
        ..add(Uint8List.sublistView(b, pos, segmentEnd));
      // Entropy-coded data runs until a marker other than a stuffed 0xFF00
      // or a restart marker. Progressive files have several scans, so the
      // loop continues with whatever marker follows.
      final end = _scanEnd(b, segmentEnd);
      out.add(Uint8List.sublistView(b, segmentEnd, end));
      pos = end;
      continue;
    }

    final isApp = marker >= _app0 && marker <= _app15;
    if (!isApp && marker != _com) {
      // Tables, frame headers and every other non-application segment.
      out
        ..add([0xFF, marker])
        ..add(Uint8List.sublistView(b, pos, segmentEnd));
    } else if (_keepJpegApp(marker, payload)) {
      out
        ..add([0xFF, marker])
        ..add(Uint8List.sublistView(b, pos, segmentEnd));
    } else if (marker == _app1 && !sawExif && _startsWith(payload, _exifId)) {
      sawExif = true;
      final orientation = _exifOrientation(payload);
      if (orientation != null && orientation >= 2 && orientation <= 8) {
        out.add(_minimalExif(orientation));
      }
    }
    // Everything else (other Exif, XMP, IPTC, comments, unknown APPn) is
    // dropped.
    pos = segmentEnd;
  }
}

/// Where the entropy-coded data starting at [start] ends: the index of the
/// first 0xFF that begins a real marker (possibly after 0xFF fill bytes).
/// Inside the data, 0xFF is followed by 0x00 (a stuffed byte) or by a
/// restart marker, both of which belong to the scan.
int _scanEnd(Uint8List b, int start) {
  var i = start;
  while (true) {
    if (i >= b.length) {
      throw const UnreadableImageException('scan data runs off the end');
    }
    if (b[i] != 0xFF) {
      i++;
      continue;
    }
    var k = i + 1;
    while (k < b.length && b[k] == 0xFF) {
      k++;
    }
    if (k >= b.length) {
      throw const UnreadableImageException('scan data runs off the end');
    }
    final next = b[k];
    final isRestart = next >= 0xD0 && next <= 0xD7;
    if (next == 0x00 || isRestart) {
      i = k + 1;
      continue;
    }
    return i;
  }
}

const _exifId = [0x45, 0x78, 0x69, 0x66, 0x00, 0x00]; // "Exif\0\0"
const _jfifId = [0x4A, 0x46, 0x49, 0x46, 0x00]; // "JFIF\0"
const _jfxxId = [0x4A, 0x46, 0x58, 0x58, 0x00]; // "JFXX\0"
const _iccId = [
  0x49, 0x43, 0x43, 0x5F, 0x50, 0x52, 0x4F, 0x46, 0x49, 0x4C, 0x45, 0x00, //
]; // "ICC_PROFILE\0"
const _adobeId = [0x41, 0x64, 0x6F, 0x62, 0x65]; // "Adobe"

bool _keepJpegApp(int marker, Uint8List payload) => switch (marker) {
  // JFIF header. Its JFXX extension can hold a thumbnail, so it goes.
  _app0 => _startsWith(payload, _jfifId) && !_startsWith(payload, _jfxxId),
  _app2 => _startsWith(payload, _iccId),
  _app14 => _startsWith(payload, _adobeId),
  _ => false,
};

/// Reads tag 0x0112 from IFD0 of an Exif APP1 payload. Returns null when it
/// is absent or the block is malformed (the block is dropped either way).
int? _exifOrientation(Uint8List p) {
  const tiff = 6;
  if (p.length < tiff + 8) return null;
  final little = p[tiff] == 0x49 && p[tiff + 1] == 0x49;
  final big = p[tiff] == 0x4D && p[tiff + 1] == 0x4D;
  if (!little && !big) return null;
  int u16(int at) =>
      little ? p[at] | (p[at + 1] << 8) : (p[at] << 8) | p[at + 1];
  int u32(int at) => little
      ? p[at] | (p[at + 1] << 8) | (p[at + 2] << 16) | (p[at + 3] << 24)
      : (p[at] << 24) | (p[at + 1] << 16) | (p[at + 2] << 8) | p[at + 3];
  if (u16(tiff + 2) != 42) return null;
  final ifd = tiff + u32(tiff + 4);
  if (ifd + 2 > p.length) return null;
  final count = u16(ifd);
  for (var i = 0; i < count; i++) {
    final entry = ifd + 2 + i * 12;
    if (entry + 12 > p.length) return null;
    if (u16(entry) == 0x0112) {
      if (u16(entry + 2) != 3 || u32(entry + 4) != 1) return null;
      return u16(entry + 8);
    }
  }
  return null;
}

/// An APP1 segment holding only the orientation, big-endian.
Uint8List _minimalExif(int orientation) => Uint8List.fromList([
  0xFF, _app1, 0x00, 0x22, // marker, length 34
  ..._exifId,
  0x4D, 0x4D, 0x00, 0x2A, 0x00, 0x00, 0x00, 0x08, // TIFF header, IFD0 at 8
  0x00, 0x01, // one entry
  0x01, 0x12, 0x00, 0x03, 0x00, 0x00, 0x00, 0x01, // Orientation, SHORT, 1
  0x00, orientation, 0x00, 0x00,
  0x00, 0x00, 0x00, 0x00, // no next IFD
]);

// ----------------------------------------------------------------- PNG ----

const _pngSignature = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

/// Chunks that describe the picture. Everything else ancillary (eXIf, tEXt,
/// zTXt, iTXt, tIME and unknown chunks) is dropped.
const _keptPngChunks = {
  'IHDR', 'PLTE', 'IDAT', 'IEND', // critical
  'tRNS', 'gAMA', 'cHRM', 'sRGB', 'iCCP', 'sBIT', 'bKGD', 'pHYs', //
  'acTL', 'fcTL', 'fdAT', // animation
};

Uint8List _stripPng(Uint8List b) {
  if (!_startsWith(b, _pngSignature)) {
    throw const UnreadableImageException('PNG signature missing');
  }
  final out = BytesBuilder(copy: false)..add(_pngSignature);
  var pos = _pngSignature.length;
  var first = true;
  while (true) {
    if (pos + 12 > b.length) {
      throw const UnreadableImageException('PNG ends before IEND');
    }
    final length =
        (b[pos] << 24) | (b[pos + 1] << 16) | (b[pos + 2] << 8) | b[pos + 3];
    final type = String.fromCharCodes(b, pos + 4, pos + 8);
    final end = pos + 12 + length;
    if (length > 0x7FFFFFFF || end > b.length) {
      throw UnreadableImageException('bad PNG chunk length at byte $pos');
    }
    if (!RegExp(r'^[A-Za-z]{4}$').hasMatch(type)) {
      throw UnreadableImageException('bad PNG chunk type at byte $pos');
    }
    if (first && type != 'IHDR') {
      throw const UnreadableImageException('PNG does not start with IHDR');
    }
    first = false;
    final critical = type.codeUnitAt(0) < 0x61; // upper case first letter
    if (_keptPngChunks.contains(type)) {
      out.add(Uint8List.sublistView(b, pos, end));
    } else if (critical) {
      throw UnreadableImageException('unknown critical PNG chunk $type');
    }
    pos = end;
    if (type == 'IEND') return out.takeBytes();
  }
}

// ---------------------------------------------------------------- WebP ----

const _keptWebpChunks = {
  'VP8 ', 'VP8L', 'VP8X', 'ALPH', 'ANIM', 'ANMF', 'ICCP', //
};

Uint8List _stripWebp(Uint8List b) {
  if (b.length < 20 ||
      String.fromCharCodes(b, 0, 4) != 'RIFF' ||
      String.fromCharCodes(b, 8, 12) != 'WEBP') {
    throw const UnreadableImageException('WebP header missing');
  }
  int u32le(int at) =>
      b[at] | (b[at + 1] << 8) | (b[at + 2] << 16) | (b[at + 3] << 24);
  final riffEnd = 8 + u32le(4);
  if (riffEnd > b.length || riffEnd < 12) {
    throw const UnreadableImageException('bad RIFF size');
  }
  final body = BytesBuilder(copy: false);
  var pos = 12;
  var sawImage = false;
  while (pos < riffEnd) {
    if (pos + 8 > riffEnd) {
      throw UnreadableImageException('WebP chunk header cut at byte $pos');
    }
    final fourcc = String.fromCharCodes(b, pos, pos + 4);
    final size = u32le(pos + 4);
    final end = pos + 8 + size + (size.isOdd ? 1 : 0);
    if (end > riffEnd) {
      throw UnreadableImageException('bad WebP chunk size at byte $pos');
    }
    if (_keptWebpChunks.contains(fourcc)) {
      final chunk = Uint8List.fromList(Uint8List.sublistView(b, pos, end));
      if (fourcc == 'VP8X') {
        if (size < 10) throw const UnreadableImageException('short VP8X');
        chunk[8] &= ~0x0C; // clear the EXIF (0x08) and XMP (0x04) flags
      }
      if (fourcc == 'VP8 ' || fourcc == 'VP8L' || fourcc == 'ANMF') {
        sawImage = true;
      }
      body.add(chunk);
    }
    // EXIF, XMP and unknown chunks are dropped.
    pos = end;
  }
  if (!sawImage) throw const UnreadableImageException('WebP has no image');
  final chunks = body.takeBytes();
  final riffSize = 4 + chunks.length;
  return (BytesBuilder(copy: false)
        ..add(const [0x52, 0x49, 0x46, 0x46]) // RIFF
        ..add([
          riffSize & 0xFF,
          (riffSize >> 8) & 0xFF,
          (riffSize >> 16) & 0xFF,
          (riffSize >> 24) & 0xFF,
        ])
        ..add(const [0x57, 0x45, 0x42, 0x50]) // WEBP
        ..add(chunks))
      .takeBytes();
}

bool _startsWith(List<int> bytes, List<int> prefix) {
  if (bytes.length < prefix.length) return false;
  for (var i = 0; i < prefix.length; i++) {
    if (bytes[i] != prefix[i]) return false;
  }
  return true;
}
