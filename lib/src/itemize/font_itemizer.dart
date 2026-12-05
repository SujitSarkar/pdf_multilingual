// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

/// Cluster-aware font fallback.
///
/// Fonts are chosen per extended grapheme cluster, never per character, so a
/// base letter and its marks (or an emoji ZWJ sequence, or a conjunct) are
/// always drawn with one font:
///
/// 1. the first font that covers every non-default-ignorable code point of
///    the cluster; else
/// 2. the first font that covers the cluster's base (first non-ignorable
///    code point); else
/// 3. font 0, which will draw `.notdef` (callers can report the code point
///    with [FontRun.covered] == false).
///
/// Default_Ignorable_Code_Point characters (ZWJ, ZWNJ, variation selectors,
/// bidi controls, soft hyphen, tags, ...) are never checked for coverage, so
/// they never force a font switch. A cluster made only of ignorables (e.g. a
/// stray ZWJ) takes the font of the preceding cluster, or of the following
/// one at the start of the range.
library;

import '../segment/grapheme.dart';
import '../unicode/props.dart' hide isDefaultIgnorable;
import '../unicode/props.dart' as props show isDefaultIgnorable;

/// Whether a font has a glyph for a code point.
typedef CoveragePredicate = bool Function(int codepoint);

/// A run of text drawn with one font. Indices are UTF-16 code units.
final class FontRun {
  const FontRun(this.start, this.end, this.fontIndex, {this.covered = true});

  final int start;
  final int end;

  /// Index into the font list passed to [itemizeFonts].
  final int fontIndex;

  /// False when no font covered the run's clusters (rule 3).
  final bool covered;

  @override
  bool operator ==(Object other) =>
      other is FontRun &&
      other.start == start &&
      other.end == end &&
      other.fontIndex == fontIndex &&
      other.covered == covered;

  @override
  int get hashCode => Object.hash(start, end, fontIndex, covered);

  @override
  String toString() =>
      'FontRun($start, $end, font $fontIndex${covered ? '' : ', uncovered'})';
}

/// Default_Ignorable_Code_Point (Unicode 18), re-exported from props.
bool isDefaultIgnorable(int cp) => props.isDefaultIgnorable(cp);

/// Assigns fonts to `text[start..end)` (see the library doc).
///
/// [fonts] is the fallback list in priority order. With
/// [preferPreviousForCommon], a cluster whose base has Script=Common or
/// Inherited (spaces, punctuation, digits) keeps the previous cluster's font
/// when that font covers it, instead of jumping back to an earlier font in
/// the list; this keeps punctuation inside a Bengali run in the Bengali font
/// even if a Latin font is listed first. Off by default.
///
/// Unpaired surrogates are looked up as U+FFFD. Adjacent clusters with the
/// same font are merged. Returns an empty list for an empty range or an
/// empty font list.
List<FontRun> itemizeFonts(
  String text,
  List<CoveragePredicate> fonts, {
  int start = 0,
  int? end,
  bool preferPreviousForCommon = false,
}) {
  final e = end ?? text.length;
  RangeError.checkValidRange(start, e, text.length);
  if (start == e || fonts.isEmpty) return const [];
  final sub = (start == 0 && e == text.length)
      ? text
      : text.substring(start, e);
  final bounds = graphemeBoundaries(sub);
  final nClusters = bounds.length - 1;
  final fontOf = List<int>.filled(nClusters, -1);
  final coveredOf = List<bool>.filled(nClusters, true);
  final cps = <int>[];
  var prevFont = -1;
  for (var c = 0; c < nClusters; c++) {
    cps.clear();
    for (var i = bounds[c]; i < bounds[c + 1]; i++) {
      var cp = sub.codeUnitAt(i);
      if (cp >= 0xD800 && cp <= 0xDBFF && i + 1 < bounds[c + 1]) {
        final d = sub.codeUnitAt(i + 1);
        if (d >= 0xDC00 && d <= 0xDFFF) {
          cp = 0x10000 + ((cp - 0xD800) << 10) + (d - 0xDC00);
          i++;
        } else {
          cp = 0xFFFD;
        }
      } else if (cp >= 0xD800 && cp <= 0xDFFF) {
        cp = 0xFFFD;
      }
      if (!isDefaultIgnorable(cp)) cps.add(cp);
    }
    if (cps.isEmpty) continue; // Only ignorables: resolved below.

    bool coversAll(int f) {
      final p = fonts[f];
      for (final cp in cps) {
        if (!p(cp)) return false;
      }
      return true;
    }

    var chosen = -1;
    if (preferPreviousForCommon && prevFont >= 0) {
      final s = script(cps.first);
      if ((s == ScriptValue.Zyyy || s == ScriptValue.Zinh) &&
          coversAll(prevFont)) {
        chosen = prevFont;
      }
    }
    if (chosen < 0) {
      for (var f = 0; f < fonts.length; f++) {
        if (coversAll(f)) {
          chosen = f;
          break;
        }
      }
    }
    if (chosen < 0) {
      final base = cps.first;
      for (var f = 0; f < fonts.length; f++) {
        if (fonts[f](base)) {
          chosen = f;
          break;
        }
      }
    }
    if (chosen < 0) {
      chosen = 0;
      coveredOf[c] = false;
    }
    fontOf[c] = chosen;
    prevFont = chosen;
  }
  // Ignorable-only clusters inherit from the previous cluster, or the next
  // one at the start.
  var last = -1;
  var lastCovered = true;
  for (var c = 0; c < nClusters; c++) {
    if (fontOf[c] >= 0) {
      last = fontOf[c];
      lastCovered = coveredOf[c];
    } else if (last >= 0) {
      fontOf[c] = last;
      coveredOf[c] = lastCovered;
    }
  }
  var next = 0;
  var nextCovered = true;
  for (var c = nClusters - 1; c >= 0; c--) {
    if (fontOf[c] >= 0) {
      next = fontOf[c];
      nextCovered = coveredOf[c];
    } else {
      fontOf[c] = next;
      coveredOf[c] = nextCovered;
    }
  }
  // Merge.
  final runs = <FontRun>[];
  var rs = 0;
  for (var c = 1; c <= nClusters; c++) {
    if (c == nClusters ||
        fontOf[c] != fontOf[rs] ||
        coveredOf[c] != coveredOf[rs]) {
      runs.add(
        FontRun(
          start + bounds[rs],
          start + bounds[c],
          fontOf[rs],
          covered: coveredOf[rs],
        ),
      );
      rs = c;
    }
  }
  return runs;
}
