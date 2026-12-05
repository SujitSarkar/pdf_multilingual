// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
// Ported from HarfBuzz 15.2.0 (hb-ot-shaper-indic.hh, hb-ot-layout.hh, hb.hh), Old MIT License; see THIRD_PARTY_NOTICES.md.

/// Definitions shared by the Indic, Khmer and Myanmar shapers.
///
/// The per-glyph category (`indic_category()`, `khmer_category()`,
/// `myanmar_category()`) lives in [Buffer.shaperByte2] and the position
/// (`indic_position()`, `myanmar_position()`) in [Buffer.shaperByte3]. The
/// category values are the exports of each Ragel machine ([ICat], [KCat],
/// [MCat]); `indicGetCategories` (indic_table.dart) serves all three.
library;

import '../buffer.dart';
import 'syllabic.dart';

export 'indic_machine.g.dart' show ICat, IndicSyllableType, findSyllablesIndic;
export 'indic_table.dart' show indicGetCategories;
export 'khmer_machine.g.dart' show KCat, KhmerSyllableType, findSyllablesKhmer;
export 'myanmar_machine.g.dart'
    show MCat, MyanmarSyllableType, findSyllablesMyanmar;

/// `ot_position_t`: visual positions in a syllable from left to right.
abstract final class OtPos {
  static const int start = 0;
  static const int raToBecomeReph = 1;
  static const int preM = 2;
  static const int preC = 3;
  static const int baseC = 4;
  static const int afterMain = 5;
  static const int aboveC = 6;
  static const int beforeSub = 7;
  static const int belowC = 8;
  static const int afterSub = 9;
  static const int beforePost = 10;
  static const int postC = 11;
  static const int afterPost = 12;
  static const int smvd = 13;
  static const int end = 14;
}

/// `FLAG (x)`.
int flag(int x) => 1 << x;

/// `FLAG_UNSAFE (x)`.
int flagUnsafe(int x) => x < 32 ? 1 << x : 0;

/// `FLAG_RANGE (x, y)`.
int flagRange(int x, int y) => flag(y + 1) - flag(x);

/// `_hb_next_syllable`: the end of the syllable starting at [start], cut
/// at [maxSyllableLength] glyphs.
int nextSyllable(Buffer buffer, int start) {
  final count = start + _min(buffer.len - start, maxSyllableLength);
  final syllable = buffer.syllable(start);
  while (++start < count && syllable == buffer.syllable(start)) {}
  return start;
}

/// `foreach_syllable (buffer, start, end)`.
void foreachSyllable(Buffer buffer, void Function(int start, int end) f) {
  final count = buffer.len;
  var start = 0;
  var end = count != 0 ? nextSyllable(buffer, 0) : 0;
  while (start < count) {
    f(start, end);
    start = end;
    if (start < count) end = nextSyllable(buffer, start);
  }
}

int _min(int a, int b) => a < b ? a : b;

/// Moves the glyph info at [from] to [to], shifting the infos in between
/// by one (the `t = info[from]; memmove (...); info[to] = t;` idiom).
void moveInfo(Buffer buffer, int from, int to) {
  if (from == to) return;
  final cp = buffer.cp[from], m = buffer.mask[from], cl = buffer.cluster[from];
  final v1 = buffer.var1[from], v2 = buffer.var2[from];
  if (from < to) {
    for (var k = from; k < to; k++) {
      buffer.copyInfo(k, k + 1);
    }
  } else {
    for (var k = from; k > to; k--) {
      buffer.copyInfo(k, k - 1);
    }
  }
  buffer.cp[to] = cp;
  buffer.mask[to] = m;
  buffer.cluster[to] = cl;
  buffer.var1[to] = v1;
  buffer.var2[to] = v2;
}
