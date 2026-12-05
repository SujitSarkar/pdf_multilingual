// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

/// The Unicode Bidirectional Algorithm (UAX #9, Unicode 18).
///
/// Implements P1–P3, X1–X10 (including isolates and the depth limit of 125),
/// W1–W7, N0 (bracket pairs, BD16, with the canonical equivalents
/// U+2329/U+232A ≡ U+3008/U+3009), N1–N2, I1–I2, L1 and L2.
///
/// Typical use:
///
/// ```dart
/// final para = BidiParagraph.resolve(text); // once per paragraph
/// for (final (start, end) in lines) {
///   for (final run in para.visualRuns(start, end)) { ... } // visual order
/// }
/// ```
///
/// All indices are UTF-16 code unit indices; the two units of a surrogate
/// pair always share a level. Characters removed by rule X9 (BN and explicit
/// embedding controls such as ZWJ, ZWNJ, LRE, PDF) are not part of the
/// algorithm proper; they are given the level of the preceding character (or
/// the paragraph level at the start of a paragraph) so that they stay inside
/// the run of their neighbours, as suggested by UAX #9 §5.2.
///
/// Every step is linear in the paragraph length (bracket pairing uses prefix
/// counts; FSI direction detection skips nested isolates), so 100k-character
/// paragraphs are cheap.
library;

import 'dart:typed_data';

import '../unicode/props.dart';

typedef _B = BidiClassValue;

/// Maximum explicit embedding depth (BD2).
const int maxBidiDepth = 125;

/// Level value used by the low-level API for characters removed by X9.
const int bidiRemovedLevel = 255;

/// Whether an embedding [level] is right-to-left (odd).
bool isRtlLevel(int level) => level & 1 == 1;

/// Bidi_Mirroring_Glyph of [cp] (rule L4), or [cp] itself.
int mirroredCodepoint(int cp) => mirror(cp);

/// One directional run of a line, in visual order.
final class BidiRun {
  const BidiRun(this.start, this.end, this.level);

  /// Logical UTF-16 start index (inclusive).
  final int start;

  /// Logical UTF-16 end index (exclusive).
  final int end;

  /// Resolved embedding level (after L1). Odd levels are right-to-left.
  final int level;

  bool get isRtl => level & 1 == 1;
  int get length => end - start;

  @override
  bool operator ==(Object other) =>
      other is BidiRun &&
      other.start == start &&
      other.end == end &&
      other.level == level;

  @override
  int get hashCode => Object.hash(start, end, level);

  @override
  String toString() => 'BidiRun($start, $end, level $level)';
}

/// A resolved paragraph range inside a [BidiParagraph].
final class BidiParagraphRange {
  const BidiParagraphRange(this.start, this.end, this.level);

  /// UTF-16 range; [end] includes the paragraph separator, if any.
  final int start;
  final int end;

  /// Paragraph embedding level (0 = LTR, 1 = RTL).
  final int level;

  @override
  String toString() => 'BidiParagraphRange($start, $end, level $level)';
}

/// Resolved embedding levels for a text.
///
/// The text may hold several paragraphs (rule P1 splits after each
/// Paragraph_Separator); each gets its own embedding level when the base
/// direction is automatic. Lines passed to [visualRuns] should not span
/// paragraphs (if they do, the result is still well defined: each character
/// keeps its own paragraph's levels).
final class BidiParagraph {
  BidiParagraph._(this.text, this.levels, this._classes, this.paragraphs);

  /// Resolves [text].
  ///
  /// [baseLevel] forces the paragraph embedding level (0 = LTR, 1 = RTL).
  /// When null, rules P2–P3 pick it from the first strong character,
  /// falling back to [defaultLevel] (0 by default; pass 1 for "auto-RTL").
  factory BidiParagraph.resolve(
    String text, {
    int? baseLevel,
    int defaultLevel = 0,
  }) {
    if (baseLevel != null && baseLevel != 0 && baseLevel != 1) {
      throw ArgumentError.value(baseLevel, 'baseLevel', 'must be 0 or 1');
    }
    final n = text.length;
    // Code point arrays.
    final cps = Int32List(n);
    final cpStart = Int32List(n + 1);
    var m = 0;
    for (var i = 0; i < n; i++) {
      var c = text.codeUnitAt(i);
      cpStart[m] = i;
      if (c >= 0xD800 && c <= 0xDBFF && i + 1 < n) {
        final d = text.codeUnitAt(i + 1);
        if (d >= 0xDC00 && d <= 0xDFFF) {
          c = 0x10000 + ((c - 0xD800) << 10) + (d - 0xDC00);
          i++;
        } else {
          c = 0xFFFD;
        }
      } else if (c >= 0xD800 && c <= 0xDFFF) {
        c = 0xFFFD; // Unpaired surrogate.
      }
      cps[m++] = c;
    }
    cpStart[m] = n;
    final classes = Uint8List(m);
    for (var i = 0; i < m; i++) {
      classes[i] = bidiClass(cps[i]);
    }
    final cpLevels = Uint8List(m);
    final paras = <BidiParagraphRange>[];
    var ps = 0;
    while (ps < m || (m == 0 && paras.isEmpty)) {
      var pe = ps;
      while (pe < m && classes[pe] != _B.B) {
        pe++;
      }
      if (pe < m) pe++; // Include the separator.
      final level = BidiResolver._resolveInto(
        classes,
        cps,
        ps,
        pe,
        baseLevel ?? -1,
        defaultLevel,
        cpLevels,
      );
      paras.add(BidiParagraphRange(cpStart[ps], cpStart[pe], level));
      if (m == 0) break;
      ps = pe;
    }
    // Expand to UTF-16 units.
    final levels = Uint8List(n);
    final unitClasses = Uint8List(n);
    for (var i = 0; i < m; i++) {
      for (var u = cpStart[i]; u < cpStart[i + 1]; u++) {
        levels[u] = cpLevels[i];
        unitClasses[u] = classes[i];
      }
    }
    return BidiParagraph._(text, levels, unitClasses, paras);
  }

  /// The resolved text.
  final String text;

  /// Embedding level of each UTF-16 unit after rules X1–I2 (before L1).
  final Uint8List levels;

  final Uint8List _classes;

  /// Paragraphs found by rule P1, in order. Never empty.
  final List<BidiParagraphRange> paragraphs;

  /// Embedding level of the first paragraph.
  int get baseLevel => paragraphs.first.level;

  /// Whether the first paragraph is right-to-left.
  bool get isRtl => baseLevel & 1 == 1;

  /// Paragraph embedding level of the paragraph containing [index].
  int paragraphLevelAt(int index) {
    if (paragraphs.length == 1) return paragraphs.first.level;
    var lo = 0;
    var hi = paragraphs.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (paragraphs[mid].start <= index) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return paragraphs[lo].level;
  }

  /// Bidi_Class of the UTF-16 unit at [index] (both units of a pair share it).
  int bidiClassAt(int index) => _classes[index];

  void _checkLine(int start, int end) {
    if (start < 0 || end > text.length || start > end) {
      throw RangeError(
        'Invalid line range $start..$end for length '
        '${text.length}',
      );
    }
  }

  /// Levels of the line [start]..[end] after rule L1 (index 0 = [start]).
  Uint8List lineLevels(int start, int end) {
    _checkLine(start, end);
    final len = end - start;
    final out = Uint8List(len);
    for (var i = 0; i < len; i++) {
      out[i] = levels[start + i];
    }
    // L1: segment/paragraph separators, whitespace before them and at the
    // end of the line. Characters removed by X9 are treated as whitespace.
    var trailing = true; // Inside a whitespace sequence that gets reset.
    for (var i = len - 1; i >= 0; i--) {
      final c = _classes[start + i];
      if (c == _B.S || c == _B.B) {
        out[i] = paragraphLevelAt(start + i);
        trailing = true;
      } else if (_isL1Whitespace(c)) {
        if (trailing) out[i] = paragraphLevelAt(start + i);
      } else {
        trailing = false;
      }
    }
    return out;
  }

  /// Visual runs of the line [start]..[end], left to right (rules L1–L2).
  ///
  /// Each run is a maximal logical range at one level. Within an RTL run the
  /// glyphs are drawn right-to-left (the shaper reverses them); mirrored
  /// glyphs (L4) apply to characters in RTL runs.
  List<BidiRun> visualRuns(int start, int end) {
    _checkLine(start, end);
    final lv = lineLevels(start, end);
    final len = lv.length;
    if (len == 0) return const [];
    // Logical runs.
    final runStarts = <int>[];
    final runLevels = <int>[];
    for (var i = 0; i < len; i++) {
      if (i == 0 || lv[i] != lv[i - 1]) {
        runStarts.add(i);
        runLevels.add(lv[i]);
      }
    }
    final r = runStarts.length;
    final order = BidiResolver.reorderRuns(runLevels);
    final out = List<BidiRun>.generate(r, (k) {
      final j = order[k];
      final s = runStarts[j];
      final e = j + 1 < r ? runStarts[j + 1] : len;
      return BidiRun(start + s, start + e, runLevels[j]);
    }, growable: false);
    return out;
  }

  /// Logical UTF-16 indices of the line [start]..[end] in visual
  /// (left-to-right) order.
  ///
  /// The two units of a surrogate pair stay in logical order (high, low)
  /// even inside RTL runs, so `String.fromCharCodes` on the mapped units
  /// gives well-formed text.
  Int32List visualToLogical(int start, int end) {
    final runs = visualRuns(start, end);
    final out = Int32List(end - start);
    var k = 0;
    for (final run in runs) {
      if (!run.isRtl) {
        for (var i = run.start; i < run.end; i++) {
          out[k++] = i;
        }
      } else {
        var i = run.end - 1;
        while (i >= run.start) {
          final c = text.codeUnitAt(i);
          if (c >= 0xDC00 &&
              c <= 0xDFFF &&
              i - 1 >= run.start &&
              _isHigh(text.codeUnitAt(i - 1))) {
            out[k++] = i - 1;
            out[k++] = i;
            i -= 2;
          } else {
            out[k++] = i--;
          }
        }
      }
    }
    return out;
  }

  /// Inverse of [visualToLogical]: `result[logical - start]` is the visual
  /// position of each unit of the line.
  Int32List logicalToVisual(int start, int end) {
    final v2l = visualToLogical(start, end);
    final out = Int32List(v2l.length);
    for (var v = 0; v < v2l.length; v++) {
      out[v2l[v] - start] = v;
    }
    return out;
  }

  static bool _isHigh(int c) => c >= 0xD800 && c <= 0xDBFF;
}

bool _isRemovedByX9(int c) =>
    c == _B.BN ||
    c == _B.LRE ||
    c == _B.RLE ||
    c == _B.LRO ||
    c == _B.RLO ||
    c == _B.PDF;

bool _isL1Whitespace(int c) =>
    c == _B.WS ||
    c == _B.LRI ||
    c == _B.RLI ||
    c == _B.FSI ||
    c == _B.PDI ||
    _isRemovedByX9(c);

bool _isIsolateInitiator(int c) => c == _B.LRI || c == _B.RLI || c == _B.FSI;

bool _isNI(int c) =>
    c == _B.B ||
    c == _B.S ||
    c == _B.WS ||
    c == _B.ON ||
    c == _B.LRI ||
    c == _B.RLI ||
    c == _B.FSI ||
    c == _B.PDI;

/// Low-level, class-based entry points (used by the conformance tests).
abstract final class BidiResolver {
  /// Resolves one paragraph given its Bidi_Class values.
  ///
  /// [paragraphLevel] is 0, 1, or -1 for automatic (P2–P3, falling back to
  /// [defaultLevel]). [codePoints], when given, enables bracket pairing (N0);
  /// it must be parallel to [classes]. Returns the paragraph level and the
  /// levels after rules X1–I2; characters removed by X9 get
  /// [bidiRemovedLevel] when [markRemoved] is true, else the level of the
  /// preceding character.
  static (int, Uint8List) resolveClasses(
    Uint8List classes, {
    int paragraphLevel = -1,
    int defaultLevel = 0,
    Int32List? codePoints,
    bool markRemoved = true,
  }) {
    final out = Uint8List(classes.length);
    final level = _resolveInto(
      classes,
      codePoints,
      0,
      classes.length,
      paragraphLevel,
      defaultLevel,
      out,
    );
    if (markRemoved) {
      for (var i = 0; i < classes.length; i++) {
        if (_isRemovedByX9(classes[i])) out[i] = bidiRemovedLevel;
      }
    }
    return (level, out);
  }

  /// Applies rule L1 in place to the levels of one line (classes are the
  /// original Bidi_Class values of that line).
  static void applyL1(Uint8List classes, Uint8List levels, int paragraphLevel) {
    var trailing = true;
    for (var i = classes.length - 1; i >= 0; i--) {
      final c = classes[i];
      if (c == _B.S || c == _B.B) {
        levels[i] = paragraphLevel;
        trailing = true;
      } else if (_isL1Whitespace(c)) {
        if (trailing && levels[i] != bidiRemovedLevel) {
          levels[i] = paragraphLevel;
        }
      } else {
        trailing = false;
      }
    }
  }

  /// Rule L2 over a sequence of levels: returns the logical indices in
  /// visual order. Entries equal to [bidiRemovedLevel] are omitted.
  static List<int> reorder(List<int> levels) {
    final idx = <int>[];
    final lv = <int>[];
    for (var i = 0; i < levels.length; i++) {
      if (levels[i] != bidiRemovedLevel) {
        idx.add(i);
        lv.add(levels[i]);
      }
    }
    final order = reorderRuns(lv);
    return [for (final k in order) idx[k]];
  }

  /// Rule L2 on items with the given levels (typically one item per run):
  /// returns item indices in visual order. Runs in O(items × depth).
  static List<int> reorderRuns(List<int> levels) {
    final n = levels.length;
    final order = List<int>.generate(n, (i) => i);
    if (n == 0) return order;
    var maxLevel = 0;
    var minOdd = 255;
    for (final l in levels) {
      if (l > maxLevel) maxLevel = l;
      if (l & 1 == 1 && l < minOdd) minOdd = l;
    }
    for (var level = maxLevel; level >= minOdd; level--) {
      var i = 0;
      while (i < n) {
        if (levels[order[i]] >= level) {
          var j = i + 1;
          while (j < n && levels[order[j]] >= level) {
            j++;
          }
          // Reverse order[i..j).
          for (var a = i, b = j - 1; a < b; a++, b--) {
            final t = order[a];
            order[a] = order[b];
            order[b] = t;
          }
          i = j;
        } else {
          i++;
        }
      }
    }
    return order;
  }

  // ---------------------------------------------------------------------
  // Core algorithm on one paragraph [ps, pe) of a code point array.

  static int _resolveInto(
    Uint8List allClasses,
    Int32List? allCps,
    int ps,
    int pe,
    int paragraphLevel,
    int defaultLevel,
    Uint8List outLevels,
  ) {
    final n = pe - ps;
    final initial = Uint8List.sublistView(allClasses, ps, pe);
    final cps = allCps == null ? null : Int32List.sublistView(allCps, ps, pe);

    // BD9: matching PDIs.
    final matchingPdi = Int32List(n);
    final matchingInitiator = Int32List(n)..fillRange(0, n, -1);
    {
      final stack = <int>[];
      for (var i = 0; i < n; i++) {
        final c = initial[i];
        matchingPdi[i] = n;
        if (_isIsolateInitiator(c)) {
          stack.add(i);
        } else if (c == _B.PDI) {
          if (stack.isNotEmpty) {
            final o = stack.removeLast();
            matchingPdi[o] = i;
            matchingInitiator[i] = o;
          }
        } else if (c == _B.B) {
          stack.clear();
        }
      }
    }

    // P2–P3.
    int firstStrong(int from, int to) {
      var i = from;
      while (i < to) {
        final c = initial[i];
        if (c == _B.L) return 0;
        if (c == _B.R || c == _B.AL) return 1;
        if (_isIsolateInitiator(c)) {
          i = matchingPdi[i]; // Skip to the matching PDI (or the end).
          continue;
        }
        if (c == _B.B) break;
        i++;
      }
      return -1;
    }

    var paraLevel = paragraphLevel;
    if (paraLevel < 0) {
      final f = firstStrong(0, n);
      paraLevel = f < 0 ? (defaultLevel & 1) : f;
    }

    final types = Uint8List.fromList(initial);
    final levels = Uint8List(n);

    // X1–X8.
    {
      const maxStack = maxBidiDepth + 2;
      final stLevel = Uint8List(maxStack);
      final stOverride = Uint8List(maxStack); // 0 none, else _B.L / _B.R+1.
      final stIsolate = Uint8List(maxStack);
      var sp = 0;
      stLevel[0] = paraLevel;
      stOverride[0] = 0;
      stIsolate[0] = 0;
      sp = 1;
      var overflowIsolate = 0;
      var overflowEmbedding = 0;
      var validIsolate = 0;
      for (var i = 0; i < n; i++) {
        final t = types[i];
        switch (t) {
          case _B.RLE:
          case _B.LRE:
          case _B.RLO:
          case _B.LRO:
          case _B.RLI:
          case _B.LRI:
          case _B.FSI:
            final isIsolate = _isIsolateInitiator(t);
            var isRtl = t == _B.RLE || t == _B.RLO || t == _B.RLI;
            if (t == _B.FSI) {
              isRtl = firstStrong(i + 1, matchingPdi[i]) == 1;
            }
            final top = sp - 1;
            if (isIsolate) {
              levels[i] = stLevel[top];
              final ov = stOverride[top];
              if (ov != 0) types[i] = ov == 1 ? _B.L : _B.R;
            } else {
              levels[i] = stLevel[top];
            }
            final newLevel = isRtl
                ? ((stLevel[top] + 1) | 1)
                : ((stLevel[top] + 2) & ~1);
            if (newLevel <= maxBidiDepth &&
                overflowIsolate == 0 &&
                overflowEmbedding == 0) {
              if (isIsolate) validIsolate++;
              stLevel[sp] = newLevel;
              stOverride[sp] = t == _B.LRO ? 1 : (t == _B.RLO ? 2 : 0);
              stIsolate[sp] = isIsolate ? 1 : 0;
              sp++;
            } else {
              if (isIsolate) {
                overflowIsolate++;
              } else if (overflowIsolate == 0) {
                overflowEmbedding++;
              }
            }
          case _B.PDI:
            if (overflowIsolate > 0) {
              overflowIsolate--;
            } else if (validIsolate == 0) {
              // Unmatched PDI: nothing.
            } else {
              overflowEmbedding = 0;
              while (stIsolate[sp - 1] == 0) {
                sp--;
              }
              sp--;
              validIsolate--;
            }
            levels[i] = stLevel[sp - 1];
            final ov = stOverride[sp - 1];
            if (ov != 0) types[i] = ov == 1 ? _B.L : _B.R;
          case _B.PDF:
            if (overflowIsolate > 0) {
              // Nothing.
            } else if (overflowEmbedding > 0) {
              overflowEmbedding--;
            } else if (stIsolate[sp - 1] == 0 && sp >= 2) {
              sp--;
            }
            levels[i] = stLevel[sp - 1];
          case _B.B:
            levels[i] = paraLevel;
          case _B.BN:
            levels[i] = stLevel[sp - 1];
          default:
            levels[i] = stLevel[sp - 1];
            final ov = stOverride[sp - 1];
            if (ov != 0) types[i] = ov == 1 ? _B.L : _B.R;
        }
      }
    }

    // X9 + X10: level runs over the retained characters.
    final runStart = <int>[]; // Index into `kept`.
    final kept = Int32List(n);
    var nk = 0;
    for (var i = 0; i < n; i++) {
      if (!_isRemovedByX9(initial[i])) kept[nk++] = i;
    }
    final runOfKept = Int32List(nk);
    for (var k = 0; k < nk; k++) {
      if (k == 0 || levels[kept[k]] != levels[kept[k - 1]]) {
        runStart.add(k);
      }
      runOfKept[k] = runStart.length - 1;
    }
    final runCount = runStart.length;
    runStart.add(nk);
    // Map paragraph index -> kept index (only for isolate PDIs lookups).
    final keptIndexOf = Int32List(n)..fillRange(0, n, -1);
    for (var k = 0; k < nk; k++) {
      keptIndexOf[kept[k]] = k;
    }

    // Resolved levels (I1–I2) go to a separate array: sos/eos of later
    // sequences must see the explicit embedding levels.
    final resolved = Uint8List(n);

    // Shared scratch buffers for sequences.
    final seqIdx = Int32List(nk); // Paragraph indices.
    final seqTypes = Uint8List(nk);
    final prefL = Int32List(nk + 1);
    final prefR = Int32List(nk + 1);

    for (var r = 0; r < runCount; r++) {
      final firstK = runStart[r];
      final first = kept[firstK];
      if (initial[first] == _B.PDI && matchingInitiator[first] >= 0) {
        // Continuation of an earlier sequence, unless the initiator is not at
        // the end of its level run (cannot happen, see BD13).
        final ini = matchingInitiator[first];
        final ik = keptIndexOf[ini];
        if (ik >= 0 && runStart[runOfKept[ik] + 1] - 1 == ik) continue;
      }
      // Build the isolating run sequence.
      var len = 0;
      var cr = r;
      while (true) {
        for (var k = runStart[cr]; k < runStart[cr + 1]; k++) {
          seqIdx[len++] = kept[k];
        }
        final last = kept[runStart[cr + 1] - 1];
        if (_isIsolateInitiator(initial[last]) && matchingPdi[last] < n) {
          final pk = keptIndexOf[matchingPdi[last]];
          if (pk < 0) break;
          final nr = runOfKept[pk];
          if (runStart[nr] != pk) break;
          cr = nr;
        } else {
          break;
        }
      }
      _resolveSequence(
        initial,
        types,
        levels,
        resolved,
        cps,
        seqIdx,
        seqTypes,
        len,
        paraLevel,
        kept,
        keptIndexOf,
        nk,
        prefL,
        prefR,
      );
    }

    // Removed characters take the preceding character's level.
    var prev = paraLevel;
    for (var i = 0; i < n; i++) {
      if (_isRemovedByX9(initial[i])) {
        resolved[i] = prev;
      } else {
        prev = resolved[i];
      }
    }
    for (var i = 0; i < n; i++) {
      outLevels[ps + i] = resolved[i];
    }
    return paraLevel;
  }

  static void _resolveSequence(
    Uint8List initial,
    Uint8List types,
    Uint8List levels,
    Uint8List resolved,
    Int32List? cps,
    Int32List seqIdx,
    Uint8List t,
    int len,
    int paraLevel,
    Int32List kept,
    Int32List keptIndexOf,
    int nk,
    Int32List prefL,
    Int32List prefR,
  ) {
    final first = seqIdx[0];
    final last = seqIdx[len - 1];
    final level = levels[first];
    final fk = keptIndexOf[first];
    final prevLevel = fk > 0 ? levels[kept[fk - 1]] : paraLevel;
    final lk = keptIndexOf[last];
    int nextLevel;
    if (_isIsolateInitiator(initial[last]) || lk + 1 >= nk) {
      nextLevel = paraLevel;
    } else {
      nextLevel = levels[kept[lk + 1]];
    }
    final sos = ((prevLevel > level ? prevLevel : level) & 1) == 1
        ? _B.R
        : _B.L;
    final eos = ((nextLevel > level ? nextLevel : level) & 1) == 1
        ? _B.R
        : _B.L;

    for (var k = 0; k < len; k++) {
      t[k] = types[seqIdx[k]];
    }

    // W1.
    var prevType = sos;
    for (var k = 0; k < len; k++) {
      var c = t[k];
      if (c == _B.NSM) {
        c = (_isIsolateInitiator(prevType) || prevType == _B.PDI)
            ? _B.ON
            : prevType;
        t[k] = c;
      }
      prevType = c;
    }
    // W2 + W3.
    var lastStrong = sos;
    for (var k = 0; k < len; k++) {
      final c = t[k];
      if (c == _B.L || c == _B.R) {
        lastStrong = c;
      } else if (c == _B.AL) {
        lastStrong = c;
        t[k] = _B.R;
      } else if (c == _B.EN && lastStrong == _B.AL) {
        t[k] = _B.AN;
      }
    }
    // W4.
    for (var k = 1; k < len - 1; k++) {
      final c = t[k];
      if (c == _B.ES || c == _B.CS) {
        final a = t[k - 1];
        final b = t[k + 1];
        if (a == _B.EN && b == _B.EN) {
          t[k] = _B.EN;
        } else if (c == _B.CS && a == _B.AN && b == _B.AN) {
          t[k] = _B.AN;
        }
      }
    }
    // W5.
    for (var k = 0; k < len; k++) {
      if (t[k] == _B.ET) {
        var e = k;
        while (e < len && t[e] == _B.ET) {
          e++;
        }
        final adj = (k > 0 && t[k - 1] == _B.EN) || (e < len && t[e] == _B.EN);
        if (adj) {
          for (var j = k; j < e; j++) {
            t[j] = _B.EN;
          }
        }
        k = e - 1;
      }
    }
    // W6.
    for (var k = 0; k < len; k++) {
      final c = t[k];
      if (c == _B.ES || c == _B.ET || c == _B.CS) t[k] = _B.ON;
    }
    // W7.
    lastStrong = sos;
    for (var k = 0; k < len; k++) {
      final c = t[k];
      if (c == _B.L || c == _B.R) {
        lastStrong = c;
      } else if (c == _B.EN && lastStrong == _B.L) {
        t[k] = _B.L;
      }
    }

    // N0.
    if (cps != null) {
      _resolveBrackets(initial, cps, seqIdx, t, len, level, sos, prefL, prefR);
    }

    // N1 + N2.
    final e = (level & 1) == 1 ? _B.R : _B.L;
    var k = 0;
    while (k < len) {
      if (!_isNI(t[k])) {
        k++;
        continue;
      }
      var j = k;
      while (j < len && _isNI(t[j])) {
        j++;
      }
      int before;
      if (k == 0) {
        before = sos;
      } else {
        final b = t[k - 1];
        before = b == _B.L ? _B.L : _B.R; // R, EN, AN all act as R.
      }
      int after;
      if (j == len) {
        after = eos;
      } else {
        final a = t[j];
        after = a == _B.L ? _B.L : _B.R;
      }
      final dir = before == after ? before : e;
      for (var x = k; x < j; x++) {
        t[x] = dir;
      }
      k = j;
    }

    // I1 + I2.
    for (var k = 0; k < len; k++) {
      final c = t[k];
      var lv = level;
      if (level & 1 == 0) {
        if (c == _B.R) {
          lv = level + 1;
        } else if (c == _B.AN || c == _B.EN) {
          lv = level + 2;
        }
      } else if (c == _B.L || c == _B.EN || c == _B.AN) {
        lv = level + 1;
      }
      resolved[seqIdx[k]] = lv;
    }
  }

  static int _canonicalBracket(int cp) {
    if (cp == 0x2329) return 0x3008;
    if (cp == 0x232A) return 0x3009;
    return cp;
  }

  static void _resolveBrackets(
    Uint8List initial,
    Int32List cps,
    Int32List seqIdx,
    Uint8List t,
    int len,
    int level,
    int sos,
    Int32List prefL,
    Int32List prefR,
  ) {
    // BD16.
    const maxStack = 63;
    final stackBracket = Int32List(maxStack);
    final stackPos = Int32List(maxStack);
    var sp = 0;
    List<int>? pairs; // Flattened (open, close) in sequence positions.
    for (var k = 0; k < len; k++) {
      if (t[k] != _B.ON) continue;
      final cp = cps[seqIdx[k]];
      final bt = pairedBracketType(cp);
      if (bt == 0) continue;
      if (bt == 1) {
        if (sp == maxStack) break; // BD16: stop processing.
        stackBracket[sp] = _canonicalBracket(pairedBracket(cp));
        stackPos[sp] = k;
        sp++;
      } else {
        final c = _canonicalBracket(cp);
        for (var s = sp - 1; s >= 0; s--) {
          if (stackBracket[s] == c) {
            (pairs ??= <int>[])
              ..add(stackPos[s])
              ..add(k);
            sp = s;
            break;
          }
        }
      }
    }
    if (pairs == null) return;
    // Sort by opening position.
    final np = pairs.length >> 1;
    final order = List<int>.generate(np, (i) => i)
      ..sort((a, b) => pairs![a * 2] - pairs[b * 2]);

    // Prefix counts of strong types (EN/AN count as R). Pairs are resolved
    // in order of their opening bracket and nest properly, so when a pair is
    // resolved no position strictly inside it has been changed by N0 yet
    // (earlier pairs either enclose it or end before it, and the NSMs they
    // update stop at the next bracket). Static counts are therefore exact,
    // which keeps N0 linear.
    prefL[0] = 0;
    prefR[0] = 0;
    for (var k = 0; k < len; k++) {
      final c = t[k];
      prefL[k + 1] = prefL[k] + (c == _B.L ? 1 : 0);
      prefR[k + 1] =
          prefR[k] + ((c == _B.R || c == _B.EN || c == _B.AN) ? 1 : 0);
    }

    final e = (level & 1) == 1 ? _B.R : _B.L;
    final o = e == _B.L ? _B.R : _B.L;
    // Forward sweep tracking the last strong type before a position.
    var sweep = 0;
    var lastStrong = sos;
    for (final pi in order) {
      final open = pairs[pi * 2];
      final close = pairs[pi * 2 + 1];
      while (sweep < open) {
        final c = t[sweep];
        if (c == _B.L) {
          lastStrong = _B.L;
        } else if (c == _B.R || c == _B.EN || c == _B.AN) {
          lastStrong = _B.R;
        }
        sweep++;
      }
      final inL = prefL[close] - prefL[open + 1];
      final inR = prefR[close] - prefR[open + 1];
      final hasE = e == _B.L ? inL > 0 : inR > 0;
      final hasO = e == _B.L ? inR > 0 : inL > 0;
      int dir;
      if (hasE) {
        dir = e;
      } else if (hasO) {
        dir = lastStrong == o ? o : e;
      } else {
        continue;
      }
      t[open] = dir;
      t[close] = dir;
      // NSMs (original type) following each bracket take its type.
      for (var k = open + 1; k < len && initial[seqIdx[k]] == _B.NSM; k++) {
        t[k] = dir;
      }
      for (var k = close + 1; k < len && initial[seqIdx[k]] == _B.NSM; k++) {
        t[k] = dir;
      }
    }
  }
}
