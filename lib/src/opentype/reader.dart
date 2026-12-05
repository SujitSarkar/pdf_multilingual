// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

import 'dart:typed_data';

/// Thrown when font data is malformed. Never thrown for valid fonts.
class FontFormatException implements Exception {
  FontFormatException(this.message);

  final String message;

  @override
  String toString() => 'FontFormatException: $message';
}

/// Bounds-checked big-endian reader over a font table.
///
/// All reads are relative to [base] within [data]. Out-of-range reads throw
/// [FontFormatException] instead of RangeError, so a malformed font can be
/// reported cleanly and never crashes the host app.
final class FontReader {
  FontReader(this.data, [this.base = 0, int? length])
      : length = length ?? (data.lengthInBytes - base) {
    if (base < 0 || this.length < 0 || base + this.length > data.lengthInBytes) {
      throw FontFormatException('table out of range ($base+${this.length})');
    }
  }

  final ByteData data;
  final int base;
  final int length;

  /// A reader for the sub-range starting at [offset] (relative to this one).
  FontReader sub(int offset, [int? len]) {
    if (offset < 0 || offset > length) {
      throw FontFormatException('offset $offset outside table of $length');
    }
    final l = len ?? (length - offset);
    if (l < 0 || offset + l > length) {
      throw FontFormatException('sub-range $offset+$l outside table of $length');
    }
    return FontReader(data, base + offset, l);
  }

  /// Whether [offset]..[offset]+[size] is inside this table.
  bool inRange(int offset, int size) =>
      offset >= 0 && size >= 0 && offset + size <= length;

  void _check(int offset, int size) {
    if (offset < 0 || offset + size > length) {
      throw FontFormatException(
          'read of $size bytes at $offset outside table of $length');
    }
  }

  int u8(int o) {
    _check(o, 1);
    return data.getUint8(base + o);
  }

  int i8(int o) {
    _check(o, 1);
    return data.getInt8(base + o);
  }

  int u16(int o) {
    _check(o, 2);
    return data.getUint16(base + o);
  }

  int i16(int o) {
    _check(o, 2);
    return data.getInt16(base + o);
  }

  int u24(int o) {
    _check(o, 3);
    return (data.getUint8(base + o) << 16) | data.getUint16(base + o + 1);
  }

  int u32(int o) {
    _check(o, 4);
    return data.getUint32(base + o);
  }

  int i32(int o) {
    _check(o, 4);
    return data.getInt32(base + o);
  }

  /// 16.16 fixed.
  double fixed(int o) => i32(o) / 65536.0;

  /// 2.14 fixed.
  double f2dot14(int o) => i16(o) / 16384.0;

  String tag(int o) => String.fromCharCodes([u8(o), u8(o + 1), u8(o + 2), u8(o + 3)]);

  Uint8List bytes(int o, int len) {
    _check(o, len);
    return Uint8List.sublistView(data, base + o, base + o + len);
  }
}

/// Packs a 4-character tag into a big-endian int.
int tagFromString(String s) {
  final p = s.padRight(4);
  return (p.codeUnitAt(0) << 24) |
      (p.codeUnitAt(1) << 16) |
      (p.codeUnitAt(2) << 8) |
      p.codeUnitAt(3);
}

/// Unpacks a big-endian int tag into a 4-character string.
String tagToString(int t) => String.fromCharCodes(
    [(t >> 24) & 0xFF, (t >> 16) & 0xFF, (t >> 8) & 0xFF, t & 0xFF]);
