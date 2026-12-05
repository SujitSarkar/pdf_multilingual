// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

import 'dart:convert';
import 'dart:typed_data';

/// Read-only three-stage code point trie produced by `tool/gen_unicode.dart`.
///
/// Decoding happens once, lazily, from a base64 string constant. Lookups are
/// three array reads with no allocation.
final class CodePointTrie {
  CodePointTrie(String encoded) : _bytes = base64.decode(encoded) {
    final d = ByteData.sublistView(_bytes);
    _width = d.getUint8(0);
    _leafBits = d.getUint8(1);
    _midBits = d.getUint8(2);
    final n2 = d.getUint16(3, Endian.little);
    final n3 = d.getUint16(5, Endian.little);
    final n1 = 0x110000 >> (_leafBits + _midBits);
    var off = 7;
    _stage1 = _u16(off, n1);
    off += n1 * 2;
    final n2Entries = n2 << _midBits;
    _stage2 = _u16(off, n2Entries);
    off += n2Entries * 2;
    final n3Entries = n3 << _leafBits;
    if (_width == 1) {
      _leaf8 = Uint8List.sublistView(_bytes, off, off + n3Entries);
    } else {
      _leaf16 = _u16(off, n3Entries);
    }
    _midMask = (1 << _midBits) - 1;
    _leafMask = (1 << _leafBits) - 1;
  }

  final Uint8List _bytes;
  late final int _width;
  late final int _leafBits;
  late final int _midBits;
  late final int _midMask;
  late final int _leafMask;
  late final Uint16List _stage1;
  late final Uint16List _stage2;
  Uint8List? _leaf8;
  Uint16List? _leaf16;

  Uint16List _u16(int offset, int count) {
    // Copy into an aligned list; the base64 output may not be 2-byte aligned.
    final out = Uint16List(count);
    for (var i = 0; i < count; i++) {
      out[i] = _bytes[offset + i * 2] | (_bytes[offset + i * 2 + 1] << 8);
    }
    return out;
  }

  /// Value for [cp]. Code points outside 0..0x10FFFF return the value of
  /// U+FFFD's block default (0 for most properties).
  int operator [](int cp) {
    if (cp < 0 || cp > 0x10FFFF) return 0;
    final s2 =
        _stage2[(_stage1[cp >> (_leafBits + _midBits)] << _midBits) |
            ((cp >> _leafBits) & _midMask)];
    final i = (s2 << _leafBits) | (cp & _leafMask);
    return _width == 1 ? _leaf8![i] : _leaf16![i];
  }
}

/// Decodes a list packed by `_emitIntList` in the generator (3-byte LE values).
Int32List decodePackedInts(String encoded) {
  // Format (see tool/gen_unicode.dart): unsigned LEB128 varints. The first
  // is the stride s; each following value is stored as the zigzag-encoded
  // difference from the value s positions earlier (0 before the start).
  final b = base64.decode(encoded);
  var pos = 0;
  int next() {
    var v = 0, shift = 0;
    while (true) {
      final byte = b[pos++];
      v |= (byte & 0x7F) << shift;
      if (byte < 0x80) return v;
      shift += 7;
    }
  }

  final stride = next();
  final values = <int>[];
  while (pos < b.length) {
    final z = next();
    final delta = (z >> 1) ^ -(z & 1);
    final i = values.length;
    values.add((i >= stride ? values[i - stride] : 0) + delta);
  }
  return Int32List.fromList(values);
}
