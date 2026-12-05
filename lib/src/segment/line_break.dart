// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.

/// Line breaking (UAX #14, Unicode 18).
///
/// Implements the default algorithm, rules LB1–LB31, as published for
/// Unicode 18 (including LB8a, LB9/LB10, LB15a–LB15d, LB19/LB19a with
/// East Asian width, LB20a, LB21a, LB25 in its full regular-expression form,
/// LB28a for Brahmic orthographic syllables (AK/AP/AS/VF/VI and U+25CC), LB30,
/// LB30a and LB30b).
///
/// No test-file-specific tailoring is needed: since Unicode 15.1 rule LB25 is
/// itself the "numbers" regular expression that ICU used to apply as a
/// tailoring, and LineBreakTest.txt follows the default rules exactly. The
/// only switch the conformance test flips is [respectGraphemeClusters]: the
/// default rules allow a few breaks inside extended grapheme clusters (for
/// example before an emoji modifier after a letter, or before a combining
/// mark that follows a space, LB10 + LB18), which this package suppresses
/// by default because a cluster must never be split across lines.
///
/// Complex-context (SA) scripts (Thai, Lao, Khmer, Myanmar, ...) need a
/// dictionary to find word boundaries. Plug one in with [WordSegmenter].
/// Without one, SA characters resolve per LB1 (Mn/Mc → CM, others → AL), so
/// a run of SA text is one unbreakable word, unless `breakSaAtClusters` is
/// set, which allows a break at every grapheme cluster boundary inside SA
/// runs (better than overflowing a line, worse than a dictionary).
library;

import 'dart:typed_data';

import '../unicode/props.dart';
import 'grapheme.dart';

typedef _L = LineBreakValue;

/// A line break opportunity before UTF-16 index [position].
final class LineBreakOpportunity {
  const LineBreakOpportunity(this.position, {this.mandatory = false});

  /// UTF-16 index: the line may end before `text[position]`.
  /// Always > 0; the last opportunity is at `text.length`.
  final int position;

  /// A hard break (after BK, CR, LF, NL or CR LF; rules LB4/LB5).
  final bool mandatory;

  @override
  bool operator ==(Object other) =>
      other is LineBreakOpportunity &&
      other.position == position &&
      other.mandatory == mandatory;

  @override
  int get hashCode => Object.hash(position, mandatory);

  @override
  String toString() => mandatory ? '$position!' : '$position';
}

/// Finds word boundaries inside a run of complex-context (Line_Break=SA)
/// text, e.g. with a Thai, Lao, Khmer or Myanmar dictionary.
abstract interface class WordSegmenter {
  /// Returns the UTF-16 positions strictly between [start] and [end] (indices
  /// into [text]) where a word starts. [text] is the whole string being
  /// broken, so implementations may look at surrounding context.
  ///
  /// Positions that are not grapheme cluster boundaries are ignored.
  Iterable<int> wordBoundaries(String text, int start, int end);
}

/// UAX #14 line breaker.
final class LineBreaker {
  const LineBreaker({
    this.wordSegmenter,
    this.breakSaAtClusters = false,
    this.respectGraphemeClusters = true,
  });

  /// Optional dictionary segmenter for SA runs.
  final WordSegmenter? wordSegmenter;

  /// Without a [wordSegmenter], allow breaks at every grapheme cluster
  /// boundary inside SA runs.
  final bool breakSaAtClusters;

  /// Suppress (non-mandatory) opportunities that fall inside an extended
  /// grapheme cluster. Default true; the conformance test turns it off.
  final bool respectGraphemeClusters;

  /// All break opportunities of [text], ascending. The final entry is always
  /// `text.length` (for non-empty text); 0 is never an opportunity (LB2).
  List<LineBreakOpportunity> breaks(String text) {
    final n = text.length;
    if (n == 0) return const [];
    final flags = breakFlags(text);
    final out = <LineBreakOpportunity>[];
    for (var i = 1; i <= n; i++) {
      final f = flags[i];
      if (f != 0) out.add(LineBreakOpportunity(i, mandatory: f == 2));
    }
    return out;
  }

  /// Break flags per UTF-16 position 0..length: 0 none, 1 allowed,
  /// 2 mandatory. Linear time.
  Uint8List breakFlags(String text) {
    final n = text.length;
    final flags = Uint8List(n + 1);
    if (n == 0) return flags;

    // --- Code points and resolved classes (LB1). -------------------------
    final cpStart = Int32List(n + 1);
    final cps = Int32List(n);
    var m = 0;
    for (var i = 0; i < n; i++) {
      var c = text.codeUnitAt(i);
      cpStart[m] = i;
      if (c >= 0xD800 && c <= 0xDBFF && i + 1 < n) {
        final d = text.codeUnitAt(i + 1);
        if (d >= 0xDC00 && d <= 0xDFFF) {
          c = 0x10000 + ((c - 0xD800) << 10) + (d - 0xDC00);
          i++;
        }
      }
      cps[m++] = c;
    }
    cpStart[m] = n;

    final orig = Uint8List(m); // Line_Break before LB1 (for SA detection).
    final cls = Uint8List(m);
    for (var i = 0; i < m; i++) {
      final cp = cps[i];
      final lb = lineBreak(cp);
      orig[i] = lb;
      cls[i] = switch (lb) {
        _L.AI || _L.SG || _L.XX => _L.AL,
        _L.SA => _isMnMc(cp) ? _L.CM : _L.AL,
        _L.CJ => _L.NS,
        _ => lb,
      };
    }

    // --- LB9/LB10: build items (a base plus absorbed CM/ZWJ). ------------
    // itemFirst[k] = first code point index of item k.
    final itemFirst = Int32List(m + 1);
    final icls = Uint8List(m);
    final iflags = Uint8List(m); // Bit flags, see _f* below.
    var nItems = 0;
    for (var i = 0; i < m; i++) {
      final c = cls[i];
      final isCm = c == _L.CM || c == _L.ZWJ;
      if (isCm && nItems > 0) {
        final pc = icls[nItems - 1];
        if (pc != _L.BK &&
            pc != _L.CR &&
            pc != _L.LF &&
            pc != _L.NL &&
            pc != _L.SP &&
            pc != _L.ZW) {
          // LB9: absorbed into the previous item.
          if (c == _L.ZWJ) {
            iflags[nItems - 1] |= _fEndsZwj;
          } else {
            iflags[nItems - 1] &= ~_fEndsZwj;
          }
          continue;
        }
      }
      itemFirst[nItems] = i;
      final cp = cps[i];
      var f = 0;
      if (isCm) {
        // LB10: treat as AL (not East Asian).
        icls[nItems] = _L.AL;
        if (c == _L.ZWJ) f |= _fEndsZwj;
      } else {
        icls[nItems] = c;
        final ea = eastAsianWidth(cp);
        if (ea == EastAsianWidthValue.F ||
            ea == EastAsianWidthValue.W ||
            ea == EastAsianWidthValue.H) {
          f |= _fEastAsian;
        }
        if (c == _L.QU) {
          final gc = generalCategory(cp);
          if (gc == GeneralCategoryValue.Pi) f |= _fPi;
          if (gc == GeneralCategoryValue.Pf) f |= _fPf;
        }
        if (cp == 0x25CC) f |= _fDottedCircle;
        if (isExtendedPictographic(cp) &&
            generalCategory(cp) == GeneralCategoryValue.Cn) {
          f |= _fExtPictUnassigned;
        }
      }
      iflags[nItems] = f;
      nItems++;
    }
    itemFirst[nItems] = m;

    // --- Context arrays. ---------------------------------------------------
    // prevNonSp[k]: index of last non-SP item at or before k (-1 if none).
    final prevNonSp = Int32List(nItems);
    // numSeq[k]: items ..k match NU (SY|IS)*.
    final numSeq = Uint8List(nItems);
    // riRun[k]: number of consecutive RI items ending at k.
    final riRun = Int32List(nItems);
    for (var k = 0; k < nItems; k++) {
      final c = icls[k];
      prevNonSp[k] = c == _L.SP ? (k > 0 ? prevNonSp[k - 1] : -1) : k;
      numSeq[k] = c == _L.NU
          ? 1
          : ((c == _L.SY || c == _L.IS) && k > 0 ? numSeq[k - 1] : 0);
      riRun[k] = c == _L.RI ? (k > 0 ? riRun[k - 1] + 1 : 1) : 0;
    }

    // --- Pairwise decisions between items. ---------------------------------
    for (var k = 1; k < nItems; k++) {
      final r = _decide(k, nItems, icls, iflags, prevNonSp, numSeq, riRun);
      if (r != 0) flags[cpStart[itemFirst[k]]] = r;
    }
    // LB3: always break at the end; mandatory after a hard break.
    final lastC = icls[nItems - 1];
    flags[n] = (lastC == _L.BK ||
            lastC == _L.CR ||
            lastC == _L.LF ||
            lastC == _L.NL)
        ? 2
        : 1;

    // --- Complex context (SA) runs. ----------------------------------------
    Uint8List? gflags;
    if (wordSegmenter != null || breakSaAtClusters) {
      var i = 0;
      while (i < m) {
        if (orig[i] != _L.SA) {
          i++;
          continue;
        }
        var j = i;
        while (j < m && orig[j] == _L.SA) {
          j++;
        }
        final s = cpStart[i];
        final e = cpStart[j];
        gflags ??= graphemeBoundaryFlags(text);
        if (wordSegmenter != null) {
          for (final p in wordSegmenter!.wordBoundaries(text, s, e)) {
            if (p > s && p < e && gflags[p] != 0 && flags[p] == 0) {
              flags[p] = 1;
            }
          }
        } else {
          for (var p = s + 1; p < e; p++) {
            if (gflags[p] != 0 && flags[p] == 0) flags[p] = 1;
          }
        }
        i = j;
      }
    }

    // --- Never break inside a grapheme cluster. ----------------------------
    if (respectGraphemeClusters) {
      gflags ??= graphemeBoundaryFlags(text);
      for (var p = 1; p < n; p++) {
        if (flags[p] == 1 && gflags[p] == 0) flags[p] = 0;
      }
    }
    return flags;
  }
}

const int _fEndsZwj = 1;
const int _fEastAsian = 2;
const int _fPi = 4;
const int _fPf = 8;
const int _fDottedCircle = 16;
const int _fExtPictUnassigned = 32;

bool _isMnMc(int cp) {
  final gc = generalCategory(cp);
  return gc == GeneralCategoryValue.Mn || gc == GeneralCategoryValue.Mc;
}

bool _isHard(int c) => c == _L.BK || c == _L.CR || c == _L.LF || c == _L.NL;

bool _isAkLike(int c, int f) =>
    c == _L.AK || c == _L.AS || (f & _fDottedCircle != 0);

/// Decision between items k-1 and k: 0 no break, 1 break, 2 mandatory.
int _decide(int k, int n, Uint8List icls, Uint8List iflags, Int32List prevNonSp,
    Uint8List numSeq, Int32List riRun) {
  final a = icls[k - 1];
  final b = icls[k];
  final af = iflags[k - 1];
  final bf = iflags[k];

  // LB4, LB5.
  if (a == _L.BK) return 2;
  if (a == _L.CR) return b == _L.LF ? 0 : 2;
  if (a == _L.LF || a == _L.NL) return 2;
  // LB6.
  if (_isHard(b)) return 0;
  // LB7.
  if (b == _L.SP || b == _L.ZW) return 0;
  // LB8.
  final pns = prevNonSp[k - 1];
  if (pns >= 0 && icls[pns] == _L.ZW) return 1;
  // LB8a.
  if (af & _fEndsZwj != 0) return 0;
  // LB11.
  if (a == _L.WJ || b == _L.WJ) return 0;
  // LB12, LB12a.
  if (a == _L.GL) return 0;
  if (b == _L.GL && a != _L.SP && a != _L.HY && a != _L.HH) return 0;
  // LB13.
  if (b == _L.EX || b == _L.CL || b == _L.CP || b == _L.SY) return 0;
  // LB14.
  final pc = pns >= 0 ? icls[pns] : -1;
  if (pc == _L.OP) return 0;
  // LB15a.
  if (pc == _L.QU && (iflags[pns] & _fPi != 0)) {
    if (pns == 0) return 0;
    final x = icls[pns - 1];
    if (_isHard(x) ||
        x == _L.OP ||
        x == _L.QU ||
        x == _L.GL ||
        x == _L.SP ||
        x == _L.ZW) {
      return 0;
    }
  }
  // LB15b.
  if (b == _L.QU && (bf & _fPf != 0)) {
    if (k + 1 >= n) return 0;
    final x = icls[k + 1];
    if (x == _L.SP ||
        x == _L.GL ||
        x == _L.WJ ||
        x == _L.CL ||
        x == _L.QU ||
        x == _L.CP ||
        x == _L.EX ||
        x == _L.IS ||
        x == _L.SY ||
        _isHard(x) ||
        x == _L.ZW) {
      return 0;
    }
  }
  // LB15c.
  if (a == _L.SP && b == _L.IS && k + 1 < n && icls[k + 1] == _L.NU) {
    return 1;
  }
  // LB15d.
  if (b == _L.IS) return 0;
  // LB16.
  if (b == _L.NS && (pc == _L.CL || pc == _L.CP)) return 0;
  // LB17.
  if (b == _L.B2 && pc == _L.B2) return 0;
  // LB18.
  if (a == _L.SP) return 1;
  // LB19.
  if (b == _L.QU && (bf & _fPi == 0)) return 0;
  if (a == _L.QU && (af & _fPf == 0)) return 0;
  // LB19a.
  if (b == _L.QU) {
    if (af & _fEastAsian == 0) return 0;
    if (k + 1 >= n || (iflags[k + 1] & _fEastAsian == 0)) return 0;
  }
  if (a == _L.QU) {
    if (bf & _fEastAsian == 0) return 0;
    if (k - 2 < 0 || (iflags[k - 2] & _fEastAsian == 0)) return 0;
  }
  // LB20.
  if (a == _L.CB || b == _L.CB) return 1;
  // LB20a.
  if ((a == _L.HY || a == _L.HH) && (b == _L.AL || b == _L.HL)) {
    if (k - 2 < 0) return 0;
    final x = icls[k - 2];
    if (_isHard(x) ||
        x == _L.SP ||
        x == _L.ZW ||
        x == _L.CB ||
        x == _L.GL) {
      return 0;
    }
  }
  // LB21.
  if (b == _L.BA || b == _L.HH || b == _L.HY || b == _L.NS || a == _L.BB) {
    return 0;
  }
  // LB21a.
  if ((a == _L.HY || a == _L.HH) &&
      b != _L.HL &&
      k - 2 >= 0 &&
      icls[k - 2] == _L.HL) {
    return 0;
  }
  // LB21b.
  if (a == _L.SY && b == _L.HL) return 0;
  // LB22.
  if (b == _L.IN) return 0;
  // LB23.
  final aAlpha = a == _L.AL || a == _L.HL;
  final bAlpha = b == _L.AL || b == _L.HL;
  if (aAlpha && b == _L.NU) return 0;
  if (a == _L.NU && bAlpha) return 0;
  // LB23a.
  if (a == _L.PR && (b == _L.ID || b == _L.EB || b == _L.EM)) return 0;
  if ((a == _L.ID || a == _L.EB || a == _L.EM) && b == _L.PO) return 0;
  // LB24.
  if ((a == _L.PR || a == _L.PO) && bAlpha) return 0;
  if (aAlpha && (b == _L.PR || b == _L.PO)) return 0;
  // LB25.
  if (b == _L.PO || b == _L.PR) {
    if (a == _L.CL || a == _L.CP) {
      if (k - 2 >= 0 && numSeq[k - 2] != 0) return 0;
    } else if (numSeq[k - 1] != 0) {
      return 0;
    }
  }
  if ((a == _L.PO || a == _L.PR) && b == _L.OP && k + 1 < n) {
    final x = icls[k + 1];
    if (x == _L.NU) return 0;
    if (x == _L.IS && k + 2 < n && icls[k + 2] == _L.NU) return 0;
  }
  if (b == _L.NU) {
    if (a == _L.PO || a == _L.PR || a == _L.HY || a == _L.IS) return 0;
    if (numSeq[k - 1] != 0) return 0;
  }
  // LB26.
  if (a == _L.JL &&
      (b == _L.JL || b == _L.JV || b == _L.H2 || b == _L.H3)) {
    return 0;
  }
  if ((a == _L.JV || a == _L.H2) && (b == _L.JV || b == _L.JT)) return 0;
  if ((a == _L.JT || a == _L.H3) && b == _L.JT) return 0;
  // LB27.
  final aKorean =
      a == _L.JL || a == _L.JV || a == _L.JT || a == _L.H2 || a == _L.H3;
  final bKorean =
      b == _L.JL || b == _L.JV || b == _L.JT || b == _L.H2 || b == _L.H3;
  if (aKorean && b == _L.PO) return 0;
  if (a == _L.PR && bKorean) return 0;
  // LB28.
  if (aAlpha && bAlpha) return 0;
  // LB28a.
  final aAk = _isAkLike(a, af);
  final bAk = _isAkLike(b, bf);
  if (a == _L.AP && bAk) return 0;
  if (aAk && (b == _L.VF || b == _L.VI)) return 0;
  if (a == _L.VI &&
      (b == _L.AK || (bf & _fDottedCircle != 0)) &&
      k - 2 >= 0 &&
      _isAkLike(icls[k - 2], iflags[k - 2])) {
    return 0;
  }
  if (aAk && bAk && k + 1 < n && icls[k + 1] == _L.VF) return 0;
  // LB29.
  if (a == _L.IS && bAlpha) return 0;
  // LB30.
  if ((aAlpha || a == _L.NU) && b == _L.OP && (bf & _fEastAsian == 0)) {
    return 0;
  }
  if (a == _L.CP && (af & _fEastAsian == 0) && (bAlpha || b == _L.NU)) {
    return 0;
  }
  // LB30a.
  if (a == _L.RI && b == _L.RI && riRun[k - 1].isOdd) return 0;
  // LB30b.
  if (b == _L.EM && (a == _L.EB || (af & _fExtPictUnassigned != 0))) {
    return 0;
  }
  // LB31.
  return 1;
}

/// Break opportunities of [text] with the default [LineBreaker].
List<LineBreakOpportunity> findLineBreaks(String text,
        {WordSegmenter? wordSegmenter,
        bool breakSaAtClusters = false,
        bool respectGraphemeClusters = true}) =>
    LineBreaker(
      wordSegmenter: wordSegmenter,
      breakSaAtClusters: breakSaAtClusters,
      respectGraphemeClusters: respectGraphemeClusters,
    ).breaks(text);

/// Splits one line of text into segments for `pw.RichText(lineSplitter:)`
/// of the `pdf` package.
///
/// The segments concatenate back to [line] exactly, and each ends at a UAX
/// #14 break opportunity. Whitespace stays attached to the end of the
/// preceding segment (UAX #14 puts the opportunity after a space run, LB18),
/// e.g. `"Hello world"` → `["Hello ", "world"]`.
///
/// Why: `pw.RichText` draws the segments one after another and adds
/// `wordSpacing × spaceWidth` after every segment, as if it had removed one
/// space between words. Our segments keep their real spaces (and segments
/// between CJK ideographs or after a hyphen have no space at all), so use
/// the splitter with `TextStyle(wordSpacing: 0)`; the spaces inside the
/// segments then provide exactly the original spacing. A side effect is that
/// a segment's trailing space counts toward the width when `pdf` decides
/// whether it fits on the line.
///
/// `pw.RichText` splits at `\n` before calling the splitter; other mandatory
/// breaks (e.g. U+2028) also end a segment here.
List<String> splitLineForPdf(String line,
    {LineBreaker breaker = const LineBreaker()}) {
  if (line.isEmpty) return <String>[];
  final out = <String>[];
  var start = 0;
  for (final b in breaker.breaks(line)) {
    out.add(line.substring(start, b.position));
    start = b.position;
  }
  if (start < line.length) out.add(line.substring(start));
  return out;
}
