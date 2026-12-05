// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

import 'dart:typed_data';

/// A growable big-endian byte buffer used to build font tables.
final class ByteWriter {
  ByteWriter([int capacity = 256])
    : _buf = Uint8List(capacity < 16 ? 16 : capacity);

  Uint8List _buf;
  int _len = 0;

  int get length => _len;

  void _ensure(int n) {
    if (_len + n <= _buf.length) return;
    var cap = _buf.length * 2;
    while (cap < _len + n) {
      cap *= 2;
    }
    final b = Uint8List(cap);
    b.setRange(0, _len, _buf);
    _buf = b;
  }

  void u8(int v) {
    _ensure(1);
    _buf[_len++] = v & 0xFF;
  }

  void u16(int v) {
    _ensure(2);
    _buf[_len++] = (v >> 8) & 0xFF;
    _buf[_len++] = v & 0xFF;
  }

  void i16(int v) => u16(v & 0xFFFF);

  void u24(int v) {
    _ensure(3);
    _buf[_len++] = (v >> 16) & 0xFF;
    _buf[_len++] = (v >> 8) & 0xFF;
    _buf[_len++] = v & 0xFF;
  }

  void u32(int v) {
    _ensure(4);
    _buf[_len++] = (v >> 24) & 0xFF;
    _buf[_len++] = (v >> 16) & 0xFF;
    _buf[_len++] = (v >> 8) & 0xFF;
    _buf[_len++] = v & 0xFF;
  }

  /// Writes an unsigned integer of [size] bytes (1 to 4).
  void uN(int v, int size) {
    switch (size) {
      case 1:
        u8(v);
      case 2:
        u16(v);
      case 3:
        u24(v);
      default:
        u32(v);
    }
  }

  void bytes(List<int> b, [int start = 0, int? end]) {
    final e = end ?? b.length;
    _ensure(e - start);
    _buf.setRange(_len, _len + e - start, b, start);
    _len += e - start;
  }

  /// Appends zero bytes until the length is a multiple of [n].
  void align(int n) {
    while (_len % n != 0) {
      u8(0);
    }
  }

  /// Overwrites a big-endian u16 at [offset].
  void setU16(int offset, int v) {
    _buf[offset] = (v >> 8) & 0xFF;
    _buf[offset + 1] = v & 0xFF;
  }

  /// Overwrites a big-endian u32 at [offset].
  void setU32(int offset, int v) {
    _buf[offset] = (v >> 24) & 0xFF;
    _buf[offset + 1] = (v >> 16) & 0xFF;
    _buf[offset + 2] = (v >> 8) & 0xFF;
    _buf[offset + 3] = v & 0xFF;
  }

  /// A copy of the written bytes.
  Uint8List toBytes() =>
      Uint8List.fromList(Uint8List.sublistView(_buf, 0, _len));
}
