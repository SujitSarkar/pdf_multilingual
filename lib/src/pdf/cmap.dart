// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

import '../opentype/reader.dart';
import '../opentype/sfnt.dart';

/// A minimal reader for the `cmap` table, used by the PDF layer only for the
/// glyph → character fallback of the ToUnicode CMap and for the small `cmap`
/// written into embedded subsets.
///
/// Supports subtable formats 0, 4, 6, 12 and 13. The best Unicode subtable is
/// chosen in the usual order: (3,10), (0,6), (0,4), (3,1), (0,3), (0,*),
/// then (3,0) symbol and (1,0) Mac Roman as a last resort.
final class CmapTable {
  CmapTable._(this.mapping);

  /// An empty cmap.
  CmapTable.empty() : mapping = const {};

  /// Parses the `cmap` table of [sfnt]. Returns an empty table when the font
  /// has no usable cmap. Malformed subtables are skipped.
  factory CmapTable.parse(Sfnt sfnt) {
    final r = sfnt.table('cmap');
    if (r == null) return CmapTable.empty();
    try {
      return CmapTable._(_parse(r));
    } on FontFormatException {
      return CmapTable.empty();
    }
  }

  /// Code point → glyph ID.
  final Map<int, int> mapping;

  Map<int, int>? _reverse;

  /// Glyph ID for [rune], or 0 (.notdef).
  int glyphOf(int rune) => mapping[rune] ?? 0;

  /// Glyph ID → code point. When several code points map to one glyph, the
  /// lowest code point wins (deterministic).
  ///
  /// Compatibility presentation forms (U+FB00–FDFF, U+FE70–FEFF: Arabic
  /// contextual forms and ligatures, Latin/Armenian/Hebrew ligatures) are
  /// left out: a glyph reached that way stands for the base letters it was
  /// shaped from, not for the presentation-form code point.
  Map<int, int> get reverse {
    final cached = _reverse;
    if (cached != null) return cached;
    final rev = <int, int>{};
    final keys = mapping.keys.toList()..sort();
    for (final cp in keys) {
      if (isPresentationForm(cp)) continue;
      final g = mapping[cp]!;
      if (g != 0) rev.putIfAbsent(g, () => cp);
    }
    return _reverse = rev;
  }

  /// Whether [cp] is a compatibility presentation form.
  static bool isPresentationForm(int cp) =>
      (cp >= 0xFB00 && cp <= 0xFDFF) || (cp >= 0xFE70 && cp <= 0xFEFF);

  static Map<int, int> _parse(FontReader r) {
    final numTables = r.u16(2);
    final subtables = <int, int>{}; // (platform << 16 | encoding) -> offset
    for (var i = 0; i < numTables; i++) {
      final o = 4 + 8 * i;
      final key = (r.u16(o) << 16) | r.u16(o + 2);
      subtables.putIfAbsent(key, () => r.u32(o + 4));
    }
    const order = [
      (3 << 16) | 10,
      (0 << 16) | 6,
      (0 << 16) | 4,
      (3 << 16) | 1,
      (0 << 16) | 3,
      (0 << 16) | 2,
      (0 << 16) | 1,
      (0 << 16) | 0,
      (3 << 16) | 0,
      (1 << 16) | 0,
    ];
    for (final key in order) {
      final off = subtables[key];
      if (off == null || !r.inRange(off, 4)) continue;
      try {
        final m = _parseSubtable(r.sub(off), symbol: key == (3 << 16));
        if (m != null) return m;
      } on FontFormatException {
        continue;
      }
    }
    return const {};
  }

  static Map<int, int>? _parseSubtable(FontReader s, {required bool symbol}) {
    final format = s.u16(0);
    final m = <int, int>{};
    switch (format) {
      case 0:
        for (var c = 0; c < 256; c++) {
          final g = s.u8(6 + c);
          if (g != 0) m[c] = g;
        }
      case 4:
        final segX2 = s.u16(6);
        final endO = 14;
        final startO = endO + segX2 + 2;
        final deltaO = startO + segX2;
        final rangeO = deltaO + segX2;
        for (var i = 0; i < segX2; i += 2) {
          final end = s.u16(endO + i);
          final start = s.u16(startO + i);
          final delta = s.u16(deltaO + i);
          final ro = s.u16(rangeO + i);
          if (start > end) continue;
          for (var c = start; c <= end; c++) {
            if (c == 0xFFFF) break;
            int g;
            if (ro == 0) {
              g = (c + delta) & 0xFFFF;
            } else {
              final go = rangeO + i + ro + 2 * (c - start);
              if (!s.inRange(go, 2)) continue;
              g = s.u16(go);
              if (g != 0) g = (g + delta) & 0xFFFF;
            }
            if (g != 0) m[c] = g;
          }
        }
      case 6:
        final first = s.u16(6);
        final count = s.u16(8);
        for (var i = 0; i < count; i++) {
          final g = s.u16(10 + 2 * i);
          if (g != 0) m[first + i] = g;
        }
      case 12:
      case 13:
        final n = s.u32(12);
        for (var i = 0; i < n; i++) {
          final o = 16 + 12 * i;
          final start = s.u32(o);
          final end = s.u32(o + 4);
          final g0 = s.u32(o + 8);
          if (end < start || end > 0x10FFFF) continue;
          for (var c = start; c <= end; c++) {
            final g = format == 12 ? g0 + (c - start) : g0;
            if (g != 0 && g <= 0xFFFF) m[c] = g;
          }
        }
      default:
        return null;
    }
    if (symbol) {
      // Symbol fonts map U+F0xx; also expose the low byte as Latin-1.
      for (final e in m.entries.toList()) {
        if (e.key >= 0xF000 && e.key <= 0xF0FF) {
          m.putIfAbsent(e.key - 0xF000, () => e.value);
        }
      }
    }
    return m;
  }
}
