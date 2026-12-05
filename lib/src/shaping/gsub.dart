// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
// Ported from HarfBuzz 15.2.0 (OT/Layout/GSUB/*.hh), Old MIT License; see THIRD_PARTY_NOTICES.md.

import 'dart:typed_data';

import '../opentype/layout_common.dart';
import '../opentype/reader.dart';
import 'buffer.dart';
import 'gsubgpos.dart';

Uint16List _u16s(FontReader r, int o, int n) {
  if (!r.inRange(o, n * 2)) throw FontFormatException('array out of range');
  final l = Uint16List(n);
  for (var i = 0; i < n; i++) {
    l[i] = r.u16(o + 2 * i);
  }
  return l;
}

/// Parses a GSUB subtable of (extension-resolved) [type] at [o].
Subtable? parseGsubSubtable(FontReader r, int type, int o) {
  switch (type) {
    case 1:
      return _parseSingle(r, o);
    case 2:
      return _parseMultiple(r, o);
    case 3:
      return _parseAlternate(r, o);
    case 4:
      return _parseLigature(r, o);
    case 5:
      return parseContext(r, o);
    case 6:
      return parseChainContext(r, o);
    case 8:
      return _parseReverseChain(r, o);
    default:
      return null;
  }
}

Subtable? _parseSingle(FontReader r, int o) {
  switch (r.u16(o)) {
    case 1:
      return SingleSubst1(Coverage.parse(r, o + r.u16(o + 2)), r.u16(o + 4));
    case 2:
      final n = r.u16(o + 4);
      return SingleSubst2(
        Coverage.parse(r, o + r.u16(o + 2)),
        _u16s(r, o + 6, n),
      );
    default:
      return null;
  }
}

final class SingleSubst1 extends Subtable {
  SingleSubst1(this.coverage, this.delta);
  @override
  final Coverage coverage;
  final int delta;

  @override
  bool apply(ApplyContext c) {
    final g = c.buffer.cp[c.buffer.idx];
    if (coverage.get(g) == notCovered) return false;
    c.replaceGlyph((g + delta) & 0xFFFF);
    return true;
  }
}

final class SingleSubst2 extends Subtable {
  SingleSubst2(this.coverage, this.substitute);
  @override
  final Coverage coverage;
  final Uint16List substitute;

  @override
  bool apply(ApplyContext c) {
    final index = coverage.get(c.buffer.cp[c.buffer.idx]);
    if (index == notCovered) return false;
    if (index >= substitute.length) return false;
    c.replaceGlyph(substitute[index]);
    return true;
  }
}

List<Uint16List?> _parseSeqs(FontReader r, int o, int countAt) {
  final n = r.u16(countAt);
  final out = <Uint16List?>[];
  for (var i = 0; i < n; i++) {
    final so = r.u16(countAt + 2 + 2 * i);
    if (so == 0) {
      out.add(null);
      continue;
    }
    try {
      out.add(_u16s(r, o + so + 2, r.u16(o + so)));
    } on FontFormatException {
      out.add(null);
    }
  }
  return out;
}

Subtable? _parseMultiple(FontReader r, int o) {
  if (r.u16(o) != 1) return null;
  return MultipleSubst(
    Coverage.parse(r, o + r.u16(o + 2)),
    _parseSeqs(r, o, o + 4),
  );
}

final class MultipleSubst extends Subtable {
  MultipleSubst(this.coverage, this.sequences);
  @override
  final Coverage coverage;
  final List<Uint16List?> sequences;

  static final Uint16List _empty = Uint16List(0);

  @override
  bool apply(ApplyContext c) {
    final buffer = c.buffer;
    final index = coverage.get(buffer.cp[buffer.idx]);
    if (index == notCovered) return false;
    final seq = (index < sequences.length ? sequences[index] : null) ?? _empty;
    final count = seq.length;
    if (count == 1) {
      c.replaceGlyph(seq[0]);
      return true;
    } else if (count == 0) {
      buffer.deleteGlyph();
      return true;
    }
    final klass = buffer.isLigature(buffer.idx) ? GlyphProps.baseGlyph : 0;
    final ligId = buffer.ligId(buffer.idx);
    for (var i = 0; i < count; i++) {
      if (ligId == 0) buffer.setLigPropsForComponent(buffer.idx, i);
      c.outputGlyphForComponent(seq[i], klass);
    }
    buffer.skipGlyph();
    return true;
  }
}

Subtable? _parseAlternate(FontReader r, int o) {
  if (r.u16(o) != 1) return null;
  return AlternateSubst(
    Coverage.parse(r, o + r.u16(o + 2)),
    _parseSeqs(r, o, o + 4),
  );
}

final class AlternateSubst extends Subtable {
  AlternateSubst(this.coverage, this.sets);
  @override
  final Coverage coverage;
  final List<Uint16List?> sets;

  @override
  bool apply(ApplyContext c) {
    final buffer = c.buffer;
    final index = coverage.get(buffer.cp[buffer.idx]);
    if (index == notCovered) return false;
    final alts = index < sets.length ? sets[index] : null;
    if (alts == null) return false;
    final count = alts.length;
    if (count == 0) return false;
    final glyphMask = buffer.mask[buffer.idx];
    final lookupMask = c.lookupMask;
    var shift = 0;
    while (shift < 32 && (lookupMask >> shift) & 1 == 0) {
      shift++;
    }
    var altIndex = (lookupMask & glyphMask) >> shift;
    if (altIndex == 255 && c.random) {
      buffer.unsafeToBreak(0, buffer.len);
      altIndex = c.randomNumber() % count + 1;
    }
    if (altIndex > count || altIndex == 0) return false;
    c.replaceGlyph(alts[altIndex - 1]);
    return true;
  }
}

/// A ligature: glyph + components (2nd..n-th).
final class LigatureRecord {
  LigatureRecord(this.glyph, this.components, this.lenP1);
  final int glyph;
  final Uint16List components;
  final int lenP1;
}

Subtable? _parseLigature(FontReader r, int o) {
  if (r.u16(o) != 1) return null;
  final cov = Coverage.parse(r, o + r.u16(o + 2));
  final n = r.u16(o + 4);
  final sets = <List<LigatureRecord>?>[];
  for (var i = 0; i < n; i++) {
    final so = r.u16(o + 6 + 2 * i);
    if (so == 0) {
      sets.add(null);
      continue;
    }
    final sb = o + so;
    try {
      final lc = r.u16(sb);
      final ligs = <LigatureRecord>[];
      for (var j = 0; j < lc; j++) {
        final lo = r.u16(sb + 2 + 2 * j);
        if (lo == 0) {
          ligs.add(LigatureRecord(0, Uint16List(0), 0));
          continue;
        }
        final lb = sb + lo;
        try {
          final g = r.u16(lb);
          final lenP1 = r.u16(lb + 2);
          final comps = _u16s(r, lb + 4, lenP1 == 0 ? 0 : lenP1 - 1);
          ligs.add(LigatureRecord(g, comps, lenP1));
        } on FontFormatException {
          ligs.add(LigatureRecord(0, Uint16List(0), 0));
        }
      }
      sets.add(ligs);
    } on FontFormatException {
      sets.add(null);
    }
  }
  return LigatureSubst(cov, sets);
}

final class LigatureSubst extends Subtable {
  LigatureSubst(this.coverage, this.sets);
  @override
  final Coverage coverage;
  final List<List<LigatureRecord>?> sets;

  static bool _ligApply(ApplyContext c, LigatureRecord lig) {
    if (!c.buffer.successful) return false;
    final count = lig.lenP1;
    if (count == 0) return false;
    if (count == 1) {
      c.replaceGlyph(lig.glyph);
      return true;
    }
    if (count > Buffer.maxContextLength) return false;
    final res = c.matchResult;
    if (!matchInput(c, count, lig.components, 0, const Matcher.glyph(), res)) {
      c.buffer.unsafeToConcat(c.buffer.idx, res.endPosition);
      return false;
    }
    ligateInput(c, count, res.endPosition, lig.glyph, res.totalComponentCount);
    return true;
  }

  @override
  bool apply(ApplyContext c) {
    final buffer = c.buffer;
    final index = coverage.get(buffer.cp[buffer.idx]);
    if (index == notCovered) return false;
    final ligs = index < sets.length ? sets[index] : null;
    if (ligs == null) return false;
    final numLigs = ligs.length;
    bool slow() {
      for (final l in ligs) {
        if (_ligApply(c, l)) return true;
      }
      return false;
    }

    if (numLigs <= 1) return slow();
    final it = c.iterContext;
    it.reset(buffer.idx);
    it.setMatchFunc(const Matcher.always(), null);
    var unsafeTo = 0;
    var second = -1;
    if (it.next()) {
      second = buffer.cp[it.idx];
      unsafeTo = it.idx + 1;
      if (it.maySkip(it.idx) != 0) return slow();
    } else {
      return slow();
    }
    var unsafeToConcat = false;
    for (final l in ligs) {
      if (l.lenP1 <= 1 || l.components[0] == second) {
        if (_ligApply(c, l)) {
          if (unsafeToConcat) buffer.unsafeToConcat(buffer.idx, unsafeTo);
          return true;
        }
      } else {
        unsafeToConcat = true;
      }
    }
    if (unsafeToConcat) buffer.unsafeToConcat(buffer.idx, unsafeTo);
    return false;
  }
}

Subtable? _parseReverseChain(FontReader r, int o) {
  if (r.u16(o) != 1) return null;
  final cov = Coverage.parse(r, o + r.u16(o + 2));
  var p = o + 4;
  List<Coverage> covs(int n, int at) {
    if (!r.inRange(at, 2 * n)) throw FontFormatException('coverage array');
    return [
      for (var i = 0; i < n; i++) Coverage.parse(r, o + r.u16(at + 2 * i)),
    ];
  }

  final bc = r.u16(p);
  final back = covs(bc, p + 2);
  p += 2 + 2 * bc;
  final lc = r.u16(p);
  final look = covs(lc, p + 2);
  p += 2 + 2 * lc;
  final sc = r.u16(p);
  final subs = _u16s(r, p + 2, sc);
  return ReverseChainSingleSubst(cov, back, look, subs);
}

final class ReverseChainSingleSubst extends Subtable {
  ReverseChainSingleSubst(
    this.coverage,
    this.backtrack,
    this.lookahead,
    this.substitute,
  ) : _bIdx = List<int>.generate(backtrack.length, (i) => i),
      _lIdx = List<int>.generate(lookahead.length, (i) => i);
  @override
  final Coverage coverage;
  final List<Coverage> backtrack;
  final List<Coverage> lookahead;
  final Uint16List substitute;
  final List<int> _bIdx;
  final List<int> _lIdx;

  @override
  bool apply(ApplyContext c) {
    final buffer = c.buffer;
    final index = coverage.get(buffer.cp[buffer.idx]);
    if (index == notCovered) return false;
    if (c.nestingLevelLeft != Buffer.maxNestingLevel) return false;
    if (index >= substitute.length) return false;
    final (bt, startIndex) = matchBacktrack(
      c,
      backtrack.length,
      _bIdx,
      0,
      Matcher.cov(backtrack),
    );
    var endIndex = 0;
    var ok = bt;
    if (ok) {
      final (la, e) = matchLookahead(
        c,
        lookahead.length,
        _lIdx,
        0,
        Matcher.cov(lookahead),
        buffer.idx + 1,
      );
      endIndex = e;
      ok = la;
    }
    if (ok) {
      buffer.unsafeToBreakFromOutbuffer(startIndex, endIndex);
      c.replaceGlyphInplace(substitute[index]);
      return true;
    }
    buffer.unsafeToConcatFromOutbuffer(bt ? startIndex : startIndex, endIndex);
    return false;
  }
}
