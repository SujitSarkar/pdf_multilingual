// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

/// Extended grapheme clusters (UAX #29, Unicode 18).
///
/// Implements GB1–GB999, including GB9c (Indic conjunct breaks:
/// `ConjunctLinker ConjunctExtender* × LinkingConsonant`), GB11 (emoji ZWJ
/// sequences) and GB12/GB13 (regional indicator pairs).
///
/// All positions are UTF-16 code unit indices. A surrogate pair is never
/// split; an unpaired surrogate is treated like any surrogate code point
/// (Grapheme_Cluster_Break=Other), so it can carry combining marks.
library;

import 'dart:typed_data';

import '../unicode/props.dart';

typedef _G = GraphemeBreakValue;

const int _incbLinker = 1;
const int _incbConsonant = 2;
const int _incbExtend = 3;

/// Code point at UTF-16 [i] (an unpaired surrogate is returned as is).
int _cpAt(String s, int i) {
  final c = s.codeUnitAt(i);
  if (c >= 0xD800 && c <= 0xDBFF && i + 1 < s.length) {
    final d = s.codeUnitAt(i + 1);
    if (d >= 0xDC00 && d <= 0xDFFF) {
      return 0x10000 + ((c - 0xD800) << 10) + (d - 0xDC00);
    }
  }
  return c;
}

/// Start index of the code point ending just before UTF-16 [i].
int _cpStartBefore(String s, int i) {
  final c = s.codeUnitAt(i - 1);
  if (c >= 0xDC00 && c <= 0xDFFF && i >= 2) {
    final h = s.codeUnitAt(i - 2);
    if (h >= 0xD800 && h <= 0xDBFF) return i - 2;
  }
  return i - 1;
}

bool _isControl(int g) => g == _G.Control || g == _G.CR || g == _G.LF;

/// Pair rules GB3–GB9b (no context needed). Returns true for "no break",
/// false for "break", null when later context rules decide.
bool? _pairRule(int prev, int cur) {
  if (prev == _G.CR && cur == _G.LF) return true; // GB3
  if (_isControl(prev) || _isControl(cur)) return false; // GB4, GB5
  if (prev == _G.L &&
      (cur == _G.L || cur == _G.V || cur == _G.LV || cur == _G.LVT)) {
    return true; // GB6
  }
  if ((prev == _G.LV || prev == _G.V) && (cur == _G.V || cur == _G.T)) {
    return true; // GB7
  }
  if ((prev == _G.LVT || prev == _G.T) && cur == _G.T) return true; // GB8
  if (cur == _G.Extend || cur == _G.ZWJ) return true; // GB9
  if (cur == _G.SpacingMark) return true; // GB9a
  if (prev == _G.Prepend) return true; // GB9b
  return null;
}

/// Grapheme cluster boundaries of [text], ascending, including 0 and
/// `text.length` (an empty string yields `[0]`). Linear time.
List<int> graphemeBoundaries(String text) {
  final flags = graphemeBoundaryFlags(text);
  final out = <int>[];
  for (var i = 0; i < flags.length; i++) {
    if (flags[i] != 0) out.add(i);
  }
  return out;
}

/// Boundary flags: `result[i] == 1` when UTF-16 index `i` (0..length) is a
/// grapheme cluster boundary. Linear time.
Uint8List graphemeBoundaryFlags(String text) {
  final n = text.length;
  final flags = Uint8List(n + 1);
  flags[0] = 1;
  flags[n] = 1;
  if (n == 0) return flags;
  var cp = _cpAt(text, 0);
  var prev = graphemeBreak(cp);
  var riCount = prev == _G.Regional_Indicator ? 1 : 0;
  var pictExt = isExtendedPictographic(cp); // ExtPict Extend*
  var zwjAfterPict = false; // ExtPict Extend* ZWJ
  var linker = indicConjunctBreak(cp) == _incbLinker; // Linker Extender*
  var i = cp > 0xFFFF ? 2 : 1;
  while (i < n) {
    cp = _cpAt(text, i);
    final cur = graphemeBreak(cp);
    final incb = indicConjunctBreak(cp);
    final pict = isExtendedPictographic(cp);
    var noBreak = _pairRule(prev, cur);
    if (noBreak == null) {
      if (linker && incb == _incbConsonant) {
        noBreak = true; // GB9c
      } else if (zwjAfterPict && pict) {
        noBreak = true; // GB11
      } else if (prev == _G.Regional_Indicator &&
          cur == _G.Regional_Indicator &&
          riCount.isOdd) {
        noBreak = true; // GB12, GB13
      } else {
        noBreak = false; // GB999
      }
    }
    if (!noBreak) flags[i] = 1;
    // Update context state.
    riCount = cur == _G.Regional_Indicator ? riCount + 1 : 0;
    zwjAfterPict = cur == _G.ZWJ && pictExt;
    pictExt = pict || (pictExt && cur == _G.Extend);
    linker = incb == _incbLinker || (linker && incb == _incbExtend);
    prev = cur;
    i += cp > 0xFFFF ? 2 : 1;
  }
  return flags;
}

/// Whether UTF-16 [index] is a grapheme cluster boundary of [text].
///
/// 0 and `text.length` are boundaries; the middle of a surrogate pair is
/// not. Looks backwards only as far as the context rules need.
bool isGraphemeBoundary(String text, int index) {
  final n = text.length;
  if (index < 0 || index > n) {
    throw RangeError.range(index, 0, n, 'index');
  }
  if (index == 0 || index == n) return true;
  final c = text.codeUnitAt(index);
  if (c >= 0xDC00 && c <= 0xDFFF) {
    final h = text.codeUnitAt(index - 1);
    if (h >= 0xD800 && h <= 0xDBFF) return false;
  }
  final cp = _cpAt(text, index);
  final cur = graphemeBreak(cp);
  final ps = _cpStartBefore(text, index);
  final pcp = _cpAt(text, ps);
  final prev = graphemeBreak(pcp);
  final r = _pairRule(prev, cur);
  if (r != null) return !r;
  // GB9c.
  if (indicConjunctBreak(cp) == _incbConsonant) {
    var j = index;
    while (j > 0) {
      final s = _cpStartBefore(text, j);
      final v = indicConjunctBreak(_cpAt(text, s));
      if (v == _incbLinker) return false;
      if (v != _incbExtend) break;
      j = s;
    }
  }
  // GB11.
  if (prev == _G.ZWJ && isExtendedPictographic(cp)) {
    var j = ps;
    while (j > 0) {
      final s = _cpStartBefore(text, j);
      final v = _cpAt(text, s);
      if (isExtendedPictographic(v)) return false;
      if (graphemeBreak(v) != _G.Extend) break;
      j = s;
    }
  }
  // GB12/13.
  if (prev == _G.Regional_Indicator && cur == _G.Regional_Indicator) {
    var count = 0;
    var j = index;
    while (j > 0) {
      final s = _cpStartBefore(text, j);
      if (graphemeBreak(_cpAt(text, s)) != _G.Regional_Indicator) break;
      count++;
      j = s;
    }
    return count.isEven;
  }
  return true;
}

/// The first grapheme boundary strictly after [index] (or `text.length`).
int nextGraphemeBoundary(String text, int index) {
  final n = text.length;
  if (index >= n) return n;
  var i = index < 0 ? 0 : index;
  do {
    i += 1;
  } while (i < n && !isGraphemeBoundary(text, i));
  return i;
}

/// The last grapheme boundary strictly before [index] (or 0).
int previousGraphemeBoundary(String text, int index) {
  if (index <= 0) return 0;
  var i = index > text.length ? text.length : index;
  do {
    i -= 1;
  } while (i > 0 && !isGraphemeBoundary(text, i));
  return i;
}

/// Grapheme clusters of [text] as UTF-16 `(start, end)` ranges.
Iterable<(int, int)> graphemeClusters(String text) sync* {
  final b = graphemeBoundaries(text);
  for (var i = 0; i + 1 < b.length; i++) {
    yield (b[i], b[i + 1]);
  }
}

/// Namespace for the grapheme functions with the short names used across
/// the package (`Graphemes.nextBoundary(text, i)`).
abstract final class Graphemes {
  static List<int> boundaries(String text) => graphemeBoundaries(text);
  static Uint8List boundaryFlags(String text) => graphemeBoundaryFlags(text);
  static bool isBoundary(String text, int index) =>
      isGraphemeBoundary(text, index);
  static int nextBoundary(String text, int index) =>
      nextGraphemeBoundary(text, index);
  static int previousBoundary(String text, int index) =>
      previousGraphemeBoundary(text, index);
  static Iterable<(int, int)> clusters(String text) => graphemeClusters(text);
}
