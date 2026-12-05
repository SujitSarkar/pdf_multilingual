// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

import 'dart:typed_data';

import 'package:pdf/pdf.dart';

/// Text state that `PdfGraphics.drawString` wrote just before it called
/// `PdfFont.putText`.
final class DrawStringState {
  const DrawStringState(this.fontSize, this.charSpace, this.rise);

  /// The `Tf` size (text space units per em).
  final double fontSize;

  /// The `Tc` value, or 0 if drawString didn't set one.
  final double charSpace;

  /// The `Ts` value, or 0 if drawString didn't set one.
  final double rise;
}

/// Reads the operators of the current text object from the tail of [s].
///
/// `PdfGraphics.drawString` writes
/// `BT /Fn size Tf [c Tc] [w Tw] [z Tz] [r Ts] [m Tr] x y Td [` and then
/// calls `putText`. Glyph positioning needs the font size (vertical offsets
/// use `Ts`, which is in unscaled text space units) and the `Tc` value (to
/// keep letter spacing between clusters, not inside them), and must restore
/// the rise drawString set. Returns null if the tail doesn't look like a
/// drawString prologue (for example when putText is called directly).
///
/// Only the last [maxScan] bytes are examined, so this is O(1) per call.
DrawStringState? readDrawStringState(PdfStream s, {int maxScan = 2048}) {
  final end = s.offset;
  if (end == 0) return null;
  final buf = _peek(s);
  final start = end - maxScan < 0 ? 0 : end - maxScan;

  // Find the last "BT" token.
  var bt = -1;
  for (var i = end - 2; i >= start; i--) {
    if (buf[i] == 0x42 &&
        buf[i + 1] == 0x54 &&
        (i == 0 || _isWhite(buf[i - 1])) &&
        (i + 2 >= end || _isWhite(buf[i + 2]) || buf[i + 2] == 0x25)) {
      bt = i;
      break;
    }
  }
  if (bt < 0) return null;

  double? size;
  var tc = 0.0;
  var ts = 0.0;
  var last = double.nan; // last operand; NaN when there is none
  var i = bt + 2;
  while (i < end) {
    final c = buf[i];
    if (_isWhite(c) || c == 0x5B /* [ */ ) {
      i++;
      continue;
    }
    if (c == 0x25) {
      // Comment (verbose mode) up to end of line.
      while (i < end && buf[i] != 0x0A && buf[i] != 0x0D) {
        i++;
      }
      continue;
    }
    final t0 = i;
    while (i < end && !_isWhite(buf[i]) && buf[i] != 0x5B && buf[i] != 0x25) {
      i++;
    }
    if (c == 0x2F /* / */ ) continue; // a name (the font resource)
    final v = _number(buf, t0, i);
    if (v != null) {
      last = v;
      continue;
    }
    // Operators drawString writes: two bytes, 'T' and one of f c s w z r d L m *.
    if (i - t0 != 2 || c != 0x54 /* T */ ) return null;
    switch (buf[t0 + 1]) {
      case 0x66: // Tf
        if (!last.isNaN) size = last;
      case 0x63: // Tc
        if (!last.isNaN) tc = last;
      case 0x73: // Ts
        if (!last.isNaN) ts = last;
      case 0x77 || 0x7A || 0x72 || 0x64 || 0x4C || 0x6D || 0x2A:
        break; // Tw Tz Tr Td TL Tm T*
      default:
        // Something drawString doesn't write: not its prologue.
        return null;
    }
    last = double.nan;
  }
  if (size == null) return null;
  return DrawStringState(size, tc, ts);
}

const _pow10 = [
  1.0, 10.0, 100.0, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9, 1e10, 1e11, //
  1e12, 1e13, 1e14, 1e15, 1e16, 1e17, 1e18, 1e19, 1e20, 1e21, 1e22,
];

/// Parses the PDF number in `buf[start..end)` (optional sign, digits, at
/// most one point; what `PdfNum` writes), or returns null. Exact: an integer
/// mantissa below 2^53 divided by an exact power of ten is correctly
/// rounded, as `double.parse` is. Longer numbers fall back to it.
double? _number(List<int> buf, int start, int end) {
  var i = start;
  var neg = false;
  if (i < end && (buf[i] == 0x2D || buf[i] == 0x2B)) {
    neg = buf[i] == 0x2D;
    i++;
  }
  var mantissa = 0;
  var digits = 0;
  var scale = -1; // digits after the point; -1 before it
  for (; i < end; i++) {
    final c = buf[i];
    if (c >= 0x30 && c <= 0x39) {
      mantissa = mantissa * 10 + (c - 0x30);
      digits++;
      if (scale >= 0) scale++;
    } else if (c == 0x2E && scale < 0) {
      scale = 0;
    } else {
      return null;
    }
  }
  if (digits == 0) return null;
  if (digits > 15 || scale > 22) {
    return double.tryParse(String.fromCharCodes(buf, start, end));
  }
  final v = scale > 0 ? mantissa / _pow10[scale] : mantissa.toDouble();
  return neg ? -v : v;
}

bool _isWhite(int c) =>
    c == 0x20 || c == 0x0A || c == 0x0D || c == 0x09 || c == 0x0C || c == 0;

/// The bytes of [s] without copying: `PdfStream.putStream` hands its
/// internal buffer to the target's `putBytes`, which [_Peek] captures. Only
/// the first `s.offset` bytes are meaningful. If a future pdf version passes
/// a copy instead, this still works (just slower).
List<int> _peek(PdfStream s) {
  final p = _peeker;
  p.putStream(s);
  final out = p.captured ?? Uint8List(0);
  p.captured = null;
  return out;
}

// One instance: constructing a PdfStream allocates its buffer.
final _peeker = _Peek();

final class _Peek extends PdfStream {
  List<int>? captured;

  @override
  void putBytes(List<int> s) => captured = s;
}
