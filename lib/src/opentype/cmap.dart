// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
// Ported from HarfBuzz 15.2.0 (hb-ot-cmap-table.hh), Old MIT License; see THIRD_PARTY_NOTICES.md.

import 'dart:typed_data';

import 'arabic_pua.dart';
import 'reader.dart';

/// Result of a format 14 variation lookup.
enum GlyphVariant { notFound, found, useDefault }

/// Character to glyph mapping (the `cmap` table accelerator).
final class Cmap {
  Cmap._(this._r, this._sub, this._mode, this._uvs);

  static final Cmap empty = Cmap._(null, -1, 0, -1);

  /// Parses a cmap table. [fontPage] is `OS/2.get_font_page()`.
  factory Cmap.parse(FontReader? r, int fontPage) {
    if (r == null) return empty;
    try {
      if (r.u16(0) != 0) return empty;
      final n = r.u16(2);
      if (!r.inRange(4, n * 8)) return empty;
      int find(int platform, int encoding) {
        // Binary search like EncodingRecord::cmp (encoding 0xFFFF = any).
        var lo = 0, hi = n - 1;
        while (lo <= hi) {
          final mid = (lo + hi) >> 1;
          final p = r.u16(4 + 8 * mid);
          final e = r.u16(4 + 8 * mid + 2);
          int c;
          if (platform != p) {
            c = platform < p ? -1 : 1;
          } else if (encoding != 0xFFFF && encoding != e) {
            c = encoding < e ? -1 : 1;
          } else {
            c = 0;
          }
          if (c < 0) {
            hi = mid - 1;
          } else if (c > 0) {
            lo = mid + 1;
          } else {
            final o = r.u32(4 + 8 * mid + 4);
            if (o == 0 || o + 2 > r.length) return -1;
            return _validSubtable(r, o) ? o : -1;
          }
        }
        return -1;
      }

      // 0 normal, 1 symbol, 2 macroman, 3 mac-ascii, 4 symbol Simplified
      // Arabic, 5 symbol Traditional Arabic.
      var mode = 0;
      var sub = find(3, 0);
      if (sub >= 0) {
        mode = switch (fontPage) {
          0 => 1,
          0xB200 => 4, // FONT_PAGE_SIMP_ARABIC
          0xB300 => 5, // FONT_PAGE_TRAD_ARABIC
          _ => 0,
        };
      } else {
        for (final pe in const [
          [3, 10],
          [0, 6],
          [0, 4],
          [3, 1],
          [0, 3],
          [0, 2],
          [0, 1],
          [0, 0],
        ]) {
          sub = find(pe[0], pe[1]);
          if (sub >= 0) break;
        }
        if (sub < 0) {
          sub = find(1, 0);
          if (sub >= 0) {
            mode = 2;
          } else {
            sub = find(1, 0xFFFF);
            if (sub >= 0) mode = 3;
          }
        }
      }
      var uvs = find(0, 5);
      if (uvs >= 0 && r.u16(uvs) != 14) uvs = -1;
      return Cmap._(r, sub, mode, uvs);
    } on FontFormatException {
      return empty;
    }
  }

  static bool _validSubtable(FontReader r, int o) {
    final f = r.u16(o);
    switch (f) {
      case 0:
        return r.inRange(o, 6 + 256);
      case 4:
        return r.inRange(o, 14);
      case 6:
        return r.inRange(o, 10) && r.inRange(o + 10, r.u16(o + 8) * 2);
      case 10:
        return r.inRange(o, 20) && r.inRange(o + 20, r.u32(o + 16) * 2);
      case 12:
      case 13:
        return r.inRange(o, 16) && r.inRange(o + 16, r.u32(o + 12) * 12);
      case 14:
        return r.inRange(o, 10) && r.inRange(o + 10, r.u32(o + 6) * 11);
      default:
        return r.inRange(o, 2);
    }
  }

  final FontReader? _r;
  final int _sub;
  final int _mode;
  final int _uvs;

  // Direct-mapped cache of nominal lookups: text repeats a small set of
  // characters, and a lookup is a binary search in the font data.
  static const _cacheSize = 256;
  final Int32List _cacheKey = Int32List(_cacheSize)
    ..fillRange(0, _cacheSize, -1);
  final Int32List _cacheGlyph = Int32List(_cacheSize);

  /// Nominal glyph for [cp], or null.
  int? nominal(int cp) {
    if (_r == null || _sub < 0 || cp < 0) return null;
    final slot = cp & (_cacheSize - 1);
    if (_cacheKey[slot] == cp) {
      final g = _cacheGlyph[slot];
      return g < 0 ? null : g;
    }
    final g = _nominal(cp);
    _cacheKey[slot] = cp;
    _cacheGlyph[slot] = g ?? -1;
    return g;
  }

  int? _nominal(int cp) {
    try {
      switch (_mode) {
        case 1:
          final g = _get(cp);
          if (g != null) return g;
          if (cp <= 0xFF) return _get(0xF000 + cp);
          return null;
        case 2:
          if (cp < 0x80) {
            final g = _get(cp);
            if (g != null) return g;
          }
          final c = _unicodeToMacRoman(cp);
          return c != 0 ? _get(c) : null;
        case 3:
          return cp < 0x80 ? _get(cp) : null;
        case 4:
        case 5:
          final g = _get(cp);
          if (g != null) return g;
          final c = _mode == 4 ? arabicPuaSimpMap(cp) : arabicPuaTradMap(cp);
          return c != 0 ? _get(c) : null;
        default:
          return _get(cp);
      }
    } on FontFormatException {
      return null;
    }
  }

  int? _get(int cp) {
    final r = _r!;
    final o = _sub;
    switch (r.u16(o)) {
      case 0:
        if (cp > 255) return null;
        final g = r.u8(o + 6 + cp);
        return g == 0 ? null : g;
      case 4:
        return _format4(r, o, cp);
      case 6:
        final first = r.u16(o + 6);
        final count = r.u16(o + 8);
        final i = cp - first;
        if (i < 0 || i >= count) return null;
        final g = r.u16(o + 10 + 2 * i);
        return g == 0 ? null : g;
      case 10:
        final first = r.u32(o + 12);
        final count = r.u32(o + 16);
        final i = cp - first;
        if (i < 0 || i >= count) return null;
        final g = r.u16(o + 20 + 2 * i);
        return g == 0 ? null : g;
      case 12:
      case 13:
        final f13 = r.u16(o) == 13;
        final n = r.u32(o + 12);
        var lo = 0, hi = n - 1;
        while (lo <= hi) {
          final mid = (lo + hi) >> 1;
          final g = o + 16 + 12 * mid;
          final s = r.u32(g);
          final e = r.u32(g + 4);
          if (cp < s) {
            hi = mid - 1;
          } else if (cp > e) {
            lo = mid + 1;
          } else {
            final gid = f13
                ? r.u32(g + 8)
                : (r.u32(g + 8) + (cp - s)) & 0xFFFFFFFF;
            return gid == 0 ? null : gid;
          }
        }
        return null;
      default:
        return null;
    }
  }

  static int? _format4(FontReader r, int o, int cp) {
    if (cp > 0xFFFF) return null;
    var length = r.u16(o + 2);
    if (o + length > r.length) length = r.length - o;
    final segCount = r.u16(o + 6) ~/ 2;
    final endBase = o + 14;
    final startBase = endBase + 2 * segCount + 2;
    final deltaBase = startBase + 2 * segCount;
    final rangeBase = deltaBase + 2 * segCount;
    final glyphBase = rangeBase + 2 * segCount;
    var glyphIdArrayLength = (length - 16 - 8 * segCount) ~/ 2;
    if (glyphIdArrayLength < 0) glyphIdArrayLength = 0;
    if (!r.inRange(endBase, 8 * segCount + 2)) return null;
    var lo = 0, hi = segCount - 1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      final end = r.u16(endBase + 2 * mid);
      final start = r.u16(startBase + 2 * mid);
      if (cp > end) {
        lo = mid + 1;
      } else if (cp < start) {
        hi = mid - 1;
      } else {
        final i = mid;
        final rangeOffset = r.u16(rangeBase + 2 * i);
        int gid;
        if (rangeOffset == 0) {
          gid = cp + r.u16(deltaBase + 2 * i);
        } else {
          final index = rangeOffset ~/ 2 + (cp - start) + i - segCount;
          if (index < 0 || index >= glyphIdArrayLength) return null;
          if (!r.inRange(glyphBase + 2 * index, 2)) return null;
          gid = r.u16(glyphBase + 2 * index);
          if (gid == 0) return null;
          gid += r.u16(deltaBase + 2 * i);
        }
        gid &= 0xFFFF;
        return gid == 0 ? null : gid;
      }
    }
    return null;
  }

  /// Format 14 lookup.
  (GlyphVariant, int) variant(int cp, int vs) {
    if (_r == null || _uvs < 0) return (GlyphVariant.notFound, 0);
    final r = _r;
    final o = _uvs;
    try {
      final n = r.u32(o + 6);
      var lo = 0, hi = n - 1;
      while (lo <= hi) {
        final mid = (lo + hi) >> 1;
        final rec = o + 10 + 11 * mid;
        final sel = r.u24(rec);
        if (vs < sel) {
          hi = mid - 1;
        } else if (vs > sel) {
          lo = mid + 1;
        } else {
          final def = r.u32(rec + 3);
          if (def != 0) {
            final d = o + def;
            final dn = r.u32(d);
            var l = 0, h = dn - 1;
            while (l <= h) {
              final m = (l + h) >> 1;
              final s = r.u24(d + 4 + 4 * m);
              final e = s + r.u8(d + 4 + 4 * m + 3);
              if (cp < s) {
                h = m - 1;
              } else if (cp > e) {
                l = m + 1;
              } else {
                return (GlyphVariant.useDefault, 0);
              }
            }
          }
          final nd = r.u32(rec + 7);
          if (nd != 0) {
            final d = o + nd;
            final dn = r.u32(d);
            var l = 0, h = dn - 1;
            while (l <= h) {
              final m = (l + h) >> 1;
              final u = r.u24(d + 4 + 5 * m);
              if (cp < u) {
                h = m - 1;
              } else if (cp > u) {
                l = m + 1;
              } else {
                final g = r.u16(d + 4 + 5 * m + 3);
                if (g != 0) return (GlyphVariant.found, g);
                break;
              }
            }
          }
          return (GlyphVariant.notFound, 0);
        }
      }
    } on FontFormatException {
      // fallthrough
    }
    return (GlyphVariant.notFound, 0);
  }

  /// `get_variation_glyph`.
  int? variation(int cp, int vs) {
    final (kind, g) = variant(cp, vs);
    switch (kind) {
      case GlyphVariant.notFound:
        return null;
      case GlyphVariant.found:
        return g;
      case GlyphVariant.useDefault:
        return nominal(cp);
    }
  }

  static const List<int> _macRoman = [
    0x00C4, 0x00C5, 0x00C7, 0x00C9, 0x00D1, 0x00D6, 0x00DC, 0x00E1, //
    0x00E0, 0x00E2, 0x00E4, 0x00E3, 0x00E5, 0x00E7, 0x00E9, 0x00E8,
    0x00EA, 0x00EB, 0x00ED, 0x00EC, 0x00EE, 0x00EF, 0x00F1, 0x00F3,
    0x00F2, 0x00F4, 0x00F6, 0x00F5, 0x00FA, 0x00F9, 0x00FB, 0x00FC,
    0x2020, 0x00B0, 0x00A2, 0x00A3, 0x00A7, 0x2022, 0x00B6, 0x00DF,
    0x00AE, 0x00A9, 0x2122, 0x00B4, 0x00A8, 0x2260, 0x00C6, 0x00D8,
    0x221E, 0x00B1, 0x2264, 0x2265, 0x00A5, 0x00B5, 0x2202, 0x2211,
    0x220F, 0x03C0, 0x222B, 0x00AA, 0x00BA, 0x03A9, 0x00E6, 0x00F8,
    0x00BF, 0x00A1, 0x00AC, 0x221A, 0x0192, 0x2248, 0x2206, 0x00AB,
    0x00BB, 0x2026, 0x00A0, 0x00C0, 0x00C3, 0x00D5, 0x0152, 0x0153,
    0x2013, 0x2014, 0x201C, 0x201D, 0x2018, 0x2019, 0x00F7, 0x25CA,
    0x00FF, 0x0178, 0x2044, 0x20AC, 0x2039, 0x203A, 0xFB01, 0xFB02,
    0x2021, 0x00B7, 0x201A, 0x201E, 0x2030, 0x00C2, 0x00CA, 0x00C1,
    0x00CB, 0x00C8, 0x00CD, 0x00CE, 0x00CF, 0x00CC, 0x00D3, 0x00D4,
    0xF8FF, 0x00D2, 0x00DA, 0x00DB, 0x00D9, 0x0131, 0x02C6, 0x02DC,
    0x00AF, 0x02D8, 0x02D9, 0x02DA, 0x00B8, 0x02DD, 0x02DB, 0x02C7,
  ];

  static int _unicodeToMacRoman(int u) {
    final i = _macRoman.indexOf(u);
    return i < 0 ? 0 : 0x80 + i;
  }
}
