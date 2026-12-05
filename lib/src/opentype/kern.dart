// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
// Ported from HarfBuzz 15.2.0 (hb-ot-kern-table.hh, hb-aat-layout-kerx-table.hh), Old MIT License; see THIRD_PARTY_NOTICES.md.

import 'reader.dart';

/// One subtable of a legacy `kern` table.
final class KernSubtable {
  KernSubtable(
    this._r,
    this._o,
    this.format,
    this.horizontal,
    this.crossStream,
    this.variation,
    this._headerSize,
  );

  final FontReader _r;
  final int _o;
  final int format;
  final bool horizontal;
  final bool crossStream;
  final bool variation;
  final int _headerSize;

  /// Kerning value in font units for the pair, 0 if none.
  int kerning(int left, int right) {
    try {
      switch (format) {
        case 0:
          return _format0(left, right);
        case 2:
          return _format2(left, right);
        case 3:
          return _format3(left, right);
        default:
          return 0;
      }
    } on FontFormatException {
      return 0;
    }
  }

  int _format0(int left, int right) {
    final r = _r;
    final o = _o + _headerSize;
    final n = r.u16(o);
    final key = (left << 16) | right;
    var lo = 0, hi = n - 1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      final p = o + 8 + 6 * mid;
      final k = (r.u16(p) << 16) | r.u16(p + 2);
      if (key < k) {
        hi = mid - 1;
      } else if (key > k) {
        lo = mid + 1;
      } else {
        return r.i16(p + 4);
      }
    }
    return 0;
  }

  int _classOf(int tableOff, int glyph) {
    final r = _r;
    final t = _o + tableOff;
    final first = r.u16(t);
    final n = r.u16(t + 2);
    final i = glyph - first;
    if (i < 0 || i >= n) return 0;
    return r.u16(t + 4 + 2 * i);
  }

  int _format2(int left, int right) {
    final r = _r;
    final o = _o + _headerSize;
    final l = _classOf(r.u16(o + 2), left);
    final rc = _classOf(r.u16(o + 4), right);
    final arrayOff = r.u16(o + 6);
    final diff = l + rc - arrayOff;
    if (diff < 0) return 0;
    final p = _o + arrayOff + 2 * (diff ~/ 2);
    if (!r.inRange(p, 2)) return 0;
    return r.i16(p);
  }

  int _format3(int left, int right) {
    final r = _r;
    final o = _o + _headerSize;
    final glyphCount = r.u16(o);
    final kernValueCount = r.u8(o + 2);
    final leftClassCount = r.u8(o + 3);
    final rightClassCount = r.u8(o + 4);
    final values = o + 6;
    final leftClass = values + 2 * kernValueCount;
    final rightClass = leftClass + glyphCount;
    final kernIndex = rightClass + glyphCount;
    final leftC = left < glyphCount ? r.u8(leftClass + left) : 0;
    final rightC = right < glyphCount ? r.u8(rightClass + right) : 0;
    if (leftC >= leftClassCount || rightC >= rightClassCount) return 0;
    final i = leftC * rightClassCount + rightC;
    final ki = r.u8(kernIndex + i);
    if (ki >= kernValueCount) return 0;
    return r.i16(values + 2 * ki);
  }
}

/// A legacy `kern` table (OpenType version 0 or Apple version 1).
final class KernTable {
  KernTable._(
    this.subtables,
    this.hasData,
    this.hasStateMachine,
    this.hasCrossStream,
  );

  static final KernTable empty = KernTable._(const [], false, false, false);

  factory KernTable.parse(FontReader? r, int numGlyphs) {
    if (r == null || r.length < 4) return empty;
    try {
      final major = r.u16(0);
      final subs = <KernSubtable>[];
      var hasSm = false, hasCs = false;
      if (major == 0) {
        final count = r.u16(2);
        var o = 4;
        for (var i = 0; i < count; i++) {
          if (!r.inRange(o, 6)) return empty;
          final length = r.u16(o + 2);
          final format = r.u8(o + 4);
          final coverage = r.u8(o + 5);
          // HB sanitizes the last subtable without length checks.
          if (length < 6 || (i < count - 1 && !r.inRange(o, length))) {
            return empty;
          }
          if (format == 1) hasSm = true;
          if (coverage & 0x04 != 0) hasCs = true;
          subs.add(
            KernSubtable(
              r,
              o,
              format,
              coverage & 0x01 != 0,
              coverage & 0x04 != 0,
              false,
              6,
            ),
          );
          o += length;
        }
        return KernTable._(
          subs,
          r.u32(0) != 0 || subs.isNotEmpty,
          hasSm,
          hasCs,
        );
      } else if (major == 1 && r.u16(2) == 0) {
        final count = r.u32(4);
        var o = 8;
        for (var i = 0; i < count; i++) {
          if (!r.inRange(o, 8)) return empty;
          final length = r.u32(o);
          final coverage = r.u8(o + 4);
          final format = r.u8(o + 5);
          if (length < 8 || (i < count - 1 && !r.inRange(o, length))) {
            return empty;
          }
          if (format == 1) hasSm = true;
          if (coverage & 0x40 != 0) hasCs = true;
          subs.add(
            KernSubtable(
              r,
              o,
              format,
              coverage & 0x80 == 0,
              coverage & 0x40 != 0,
              coverage & 0x20 != 0,
              8,
            ),
          );
          o += length;
        }
        return KernTable._(subs, true, hasSm, hasCs);
      }
      return empty;
    } on FontFormatException {
      return empty;
    }
  }

  final List<KernSubtable> subtables;
  final bool hasData;
  final bool hasStateMachine;
  final bool hasCrossStream;

  /// `get_h_kerning` (used by fallback kerning).
  int hKerning(int left, int right) {
    var v = 0;
    for (final s in subtables) {
      if (!s.horizontal || s.variation) continue;
      if (s.crossStream) continue;
      if (s.format != 0) continue;
      v += s.kerning(left, right);
    }
    return v;
  }
}
