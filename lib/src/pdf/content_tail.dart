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
  final stack = <double>[];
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
    final tok = String.fromCharCodes(buf, t0, i);
    if (tok.startsWith('/')) continue;
    final v = double.tryParse(tok);
    if (v != null) {
      stack.add(v);
      continue;
    }
    switch (tok) {
      case 'Tf':
        if (stack.isNotEmpty) size = stack.last;
      case 'Tc':
        if (stack.isNotEmpty) tc = stack.last;
      case 'Ts':
        if (stack.isNotEmpty) ts = stack.last;
      case 'Tw' || 'Tz' || 'Tr' || 'Td' || 'TL' || 'Tm' || 'T*':
        break;
      default:
        // Something drawString doesn't write: not its prologue.
        return null;
    }
    stack.clear();
  }
  if (size == null) return null;
  return DrawStringState(size, tc, ts);
}

bool _isWhite(int c) =>
    c == 0x20 || c == 0x0A || c == 0x0D || c == 0x09 || c == 0x0C || c == 0;

/// The bytes of [s] without copying: `PdfStream.putStream` hands its
/// internal buffer to the target's `putBytes`, which [_Peek] captures. Only
/// the first `s.offset` bytes are meaningful. If a future pdf version passes
/// a copy instead, this still works (just slower).
List<int> _peek(PdfStream s) {
  final p = _Peek();
  p.putStream(s);
  return p.captured ?? Uint8List(0);
}

final class _Peek extends PdfStream {
  List<int>? captured;

  @override
  void putBytes(List<int> s) => captured = s;
}
