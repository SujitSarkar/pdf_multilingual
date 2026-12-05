// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
// Ported from HarfBuzz 15.2.0 (hb-ot-layout-gsubgpos.hh, hb-ot-layout.cc, hb-ot-layout-common.hh), Old MIT License; see THIRD_PARTY_NOTICES.md.

import 'dart:typed_data';

import '../opentype/layout.dart';
import '../opentype/layout_common.dart';
import '../opentype/reader.dart';
import 'buffer.dart';
import 'font_instance.dart';
import 'gpos.dart';
import 'gsub.dart';
import 'map.dart';
import 'plan.dart';
import 'types.dart';

/// Base class of parsed GSUB/GPOS subtables.
abstract class Subtable {
  /// Coverage used for the per-subtable digest.
  Coverage get coverage;

  bool apply(ApplyContext c);
}

/// Per-lookup accelerator: parsed subtables plus coverage digest.
final class LookupAccel {
  LookupAccel(this.subtables) {
    for (final s in subtables) {
      final d = SetDigest();
      s.coverage.collect(d);
      digests.add(d);
      digest.union(d);
    }
  }

  final List<Subtable> subtables;
  final List<SetDigest> digests = [];
  final SetDigest digest = SetDigest();

  bool apply(ApplyContext c) {
    final g = c.buffer.cp[c.buffer.idx];
    for (var i = 0; i < subtables.length; i++) {
      if (!digests[i].mayHave(g)) continue;
      try {
        if (subtables[i].apply(c)) return true;
      } on FontFormatException {
        // Malformed data: treat as not applied.
      } on RangeError {
        // Malformed data: treat as not applied.
      }
    }
    return false;
  }

  static LookupAccel of(LayoutTable table, Lookup lookup) {
    final a = lookup.accel;
    if (a is LookupAccel) return a;
    final subs = <Subtable>[];
    final r = table.reader;
    if (r != null) {
      void parseAll() {
        for (final o in lookup.subtableOffsets) {
          if (o < 0) continue;
          Subtable? s;
          try {
            s = table.isGpos
                ? parseGposSubtable(r, lookup.type, o)
                : parseGsubSubtable(r, lookup.type, o);
          } on FontFormatException {
            s = null;
          } on RangeError {
            s = null;
          }
          if (s != null) subs.add(s);
        }
      }

      // Lookups are parsed on first use, against the table's read budget.
      final budget = r.budget;
      if (budget == null) {
        parseAll();
      } else {
        budget.parsing(parseAll);
      }
    }
    final acc = LookupAccel(subs);
    lookup.accel = acc;
    return acc;
  }
}

/// How the skipping iterator compares glyphs against rule data.
enum MatchKind { none, always, glyph, classDef, coverage }

/// A rule-value matcher (`match_func` + `match_data`).
final class Matcher {
  const Matcher.glyph()
    : kind = MatchKind.glyph,
      classDef = null,
      coverages = null;
  const Matcher.always()
    : kind = MatchKind.always,
      classDef = null,
      coverages = null;
  const Matcher.cls(ClassDef this.classDef)
    : kind = MatchKind.classDef,
      coverages = null;
  const Matcher.cov(List<Coverage> this.coverages)
    : kind = MatchKind.coverage,
      classDef = null;

  final MatchKind kind;
  final ClassDef? classDef;
  final List<Coverage>? coverages;

  bool match(int glyph, int value) {
    switch (kind) {
      case MatchKind.none:
      case MatchKind.always:
        return true;
      case MatchKind.glyph:
        return glyph == value;
      case MatchKind.classDef:
        return classDef!.get(glyph) == value;
      case MatchKind.coverage:
        return coverages![value].get(glyph) != notCovered;
    }
  }
}

const int _skipNo = 0;
const int _skipYes = 1;
const int _skipMaybe = 2;

const int _matchNo = 0;
const int _matchYes = 1;
const int _matchMaybe = 2;

/// Results of [SkippingIterator.match].
const int iterMatch = 0;
const int iterNotMatch = 1;
const int iterSkip = 2;

/// `hb_ot_apply_context_t::skipping_iterator_t`.
final class SkippingIterator {
  SkippingIterator(this.c);

  final ApplyContext c;
  int idx = 0;
  int end = 0;

  // matcher_t
  int lookupProps = 0;
  int mask = 0xFFFFFFFF;
  bool ignoreZwnj = false;
  bool ignoreZwj = false;
  bool ignoreHidden = false;
  bool perSyllable = false;
  int syllable = 0;
  Matcher? matcher;
  List<int>? glyphData;
  int glyphDataPos = 0;

  void init(bool contextMatch) {
    end = c.buffer.len;
    glyphData = null;
    glyphDataPos = 0;
    matcher = null;
    lookupProps = c.lookupProps;
    ignoreZwnj = c.tableIndex == 1 || (contextMatch && c.autoZwnj);
    ignoreZwj = contextMatch || c.autoZwj;
    ignoreHidden = c.tableIndex == 1;
    mask = contextMatch ? 0xFFFFFFFF : c.lookupMask;
    perSyllable = c.tableIndex == 0 && c.perSyllable;
    syllable = 0;
  }

  void setMatchFunc(Matcher? m, List<int>? data, [int pos = 0]) {
    matcher = m;
    glyphData = data;
    glyphDataPos = pos;
  }

  /// For forward iteration.
  void reset(int start) {
    idx = start;
    end = c.buffer.len;
    syllable = c.buffer.syllable(c.buffer.idx);
  }

  /// For backward iteration (`reset_back`).
  void resetBack(int start) {
    idx = start;
    syllable = c.buffer.syllable(c.buffer.idx);
  }

  void resetFast(int start) => idx = start;

  int _mayMatchInfo(int m, int v1, int cp) {
    if ((m & mask) == 0) return _matchNo;
    final mt = matcher;
    if (mt != null) {
      final data = glyphData;
      final value = data == null ? 0 : data[glyphDataPos];
      return mt.match(cp, value) ? _matchYes : _matchNo;
    }
    return _matchMaybe;
  }

  int _maySkipInfo(int cp, int v1, int v2) {
    if (!c.checkGlyphPropertyRaw(cp, v1 & 0xFFFF, lookupProps)) return _skipYes;
    // _hb_glyph_info_is_default_ignorable
    if ((v2 & UProps.maskIgnorable) != 0 &&
        (v1 & GlyphProps.substituted) == 0) {
      final isFormat = (v2 & UProps.maskGenCat) == Gc.format;
      final zwnj = isFormat && (v2 & UProps.maskCfZwnj) != 0;
      final zwj = isFormat && (v2 & UProps.maskCfZwj) != 0;
      final hidden = (v2 & UProps.maskHidden) != 0;
      if ((ignoreZwnj || !zwnj) &&
          (ignoreZwj || !zwj) &&
          (ignoreHidden || !hidden)) {
        return _skipMaybe;
      }
    }
    return _skipNo;
  }

  /// `may_skip` on buffer info [i].
  int maySkip(int i) {
    final b = c.buffer;
    return _maySkipInfo(b.cp[i], b.var1[i], b.var2[i]);
  }

  /// `may_skip` on out-buffer info [i].
  int maySkipOut(int i) {
    final b = c.buffer;
    return _maySkipInfo(b.oCp[i], b.oVar1[i], b.oVar2[i]);
  }

  int _matchRaw(int cp, int m, int v1, int v2) {
    if (perSyllable && syllable != 0 && syllable != (v1 >> 24)) {
      return iterNotMatch;
    }
    final skip = _maySkipInfo(cp, v1, v2);
    if (skip == _skipYes) return iterSkip;
    final match = _mayMatchInfo(m, v1, cp);
    if (match == _matchYes || (match == _matchMaybe && skip == _skipNo)) {
      return iterMatch;
    }
    if (skip == _skipNo) return iterNotMatch;
    return iterSkip;
  }

  /// `match` on buffer info [i].
  int matchAt(int i) {
    final b = c.buffer;
    return _matchRaw(b.cp[i], b.mask[i], b.var1[i], b.var2[i]);
  }

  int unsafeTo = 0;
  int unsafeFrom = 0;

  void _chargeSkipped(int count) {
    final b = c.buffer;
    b.maxOps -= count ~/ 32;
    if (b.maxOps < 0) b.successful = false;
  }

  bool next() {
    final stop = end - 1;
    final b = c.buffer;
    final start = idx;
    while (idx < stop) {
      idx++;
      switch (_matchRaw(b.cp[idx], b.mask[idx], b.var1[idx], b.var2[idx])) {
        case iterMatch:
          if (idx - start > 1) _chargeSkipped(idx - start - 1);
          glyphDataPos++;
          return true;
        case iterNotMatch:
          if (idx - start > 1) _chargeSkipped(idx - start - 1);
          unsafeTo = idx + 1;
          return false;
        default:
          continue;
      }
    }
    if (idx - start > 1) _chargeSkipped(idx - start);
    unsafeTo = end;
    return false;
  }

  bool prev() {
    final b = c.buffer;
    final start = idx;
    while (idx > 0) {
      idx--;
      switch (_matchRaw(b.oCp[idx], b.oMask[idx], b.oVar1[idx], b.oVar2[idx])) {
        case iterMatch:
          if (start - idx > 1) _chargeSkipped(start - idx - 1);
          glyphDataPos++;
          return true;
        case iterNotMatch:
          if (start - idx > 1) _chargeSkipped(start - idx - 1);
          unsafeFrom = (idx > 1 ? idx : 1) - 1;
          return false;
        default:
          continue;
      }
    }
    if (start - idx > 1) _chargeSkipped(start - idx);
    unsafeFrom = 0;
    return false;
  }
}

/// `hb_ot_apply_context_t`.
final class ApplyContext {
  ApplyContext(this.tableIndex, this.font, this.buffer, this.table)
    : gdef = font.face.gdef,
      direction = buffer.direction!,
      hasGlyphClasses = font.face.gdef.hasGlyphClasses {
    iterInput = SkippingIterator(this);
    iterContext = SkippingIterator(this);
    digest = SetDigest();
    buffer.collectDigest(digest.add);
    initIters();
  }

  final int tableIndex;
  final FontInstance font;
  final Buffer buffer;
  final LayoutTable table;
  final Gdef gdef;
  final Direction direction;
  final bool hasGlyphClasses;
  late final SkippingIterator iterInput;
  late final SkippingIterator iterContext;
  late SetDigest digest;

  int lookupMask = 1;
  int lookupIndex = -1;
  int lookupProps = 0;
  int nestingLevelLeft = Buffer.maxNestingLevel;
  bool autoZwnj = true;
  bool autoZwj = true;
  bool perSyllable = false;
  bool random = false;
  int newSyllables = -1;
  int lastBase = -1;
  int lastBaseUntil = 0;

  ItemVariationStore get varStore => gdef.varStore;

  void initIters() {
    iterInput.init(false);
    iterContext.init(true);
  }

  void setLookupMask(int m, [bool init = true]) {
    lookupMask = m;
    lastBase = -1;
    lastBaseUntil = 0;
    if (init) initIters();
  }

  void setAutoZwj(bool v, [bool init = true]) {
    autoZwj = v;
    if (init) initIters();
  }

  void setAutoZwnj(bool v, [bool init = true]) {
    autoZwnj = v;
    if (init) initIters();
  }

  void setPerSyllable(bool v, [bool init = true]) {
    perSyllable = v;
    if (init) initIters();
  }

  void setLookupProps(int p) {
    // GDEF accelerator `sanitize_lookup_props`.
    if ((p & LookupFlag.useMarkFilteringSet) != 0 &&
        (p >> 16) >= gdef.markGlyphSetCount) {
      p &= ~LookupFlag.useMarkFilteringSet;
    }
    lookupProps = p;
    initIters();
  }

  /// Shared match-position storage (`hb_ot_apply_context_t::match_positions`).
  /// Swapped out while recursing, like `dispatch_recurse_func`.
  List<int> matchPositions = List<int>.filled(Buffer.maxContextLength + 8, 0);
  final List<List<int>> _recurseMatchPositions = [];
  int _recurseDepth = 0;
  final MatchResult matchResult = MatchResult();

  int randomNumber() {
    // uint32_t arithmetic: the product wraps modulo 2^32 before the modulus
    // (exact in doubles too, since the product is below 2^53).
    buffer.randomState =
        ((buffer.randomState * 48271) % 4294967296) % 2147483647;
    return buffer.randomState;
  }

  bool _matchPropertiesMark(int glyph, int glyphProps, int matchProps) {
    if ((matchProps & LookupFlag.useMarkFilteringSet) != 0) {
      return gdef.markSetCovers(matchProps >> 16, glyph);
    }
    if ((matchProps & LookupFlag.markAttachmentType) != 0) {
      return (matchProps & LookupFlag.markAttachmentType) ==
          (glyphProps & LookupFlag.markAttachmentType);
    }
    return true;
  }

  bool checkGlyphPropertyRaw(int glyph, int glyphProps, int matchProps) {
    if ((glyphProps & matchProps & LookupFlag.ignoreFlags) != 0) return false;
    if ((glyphProps & GlyphProps.mark) != 0) {
      return _matchPropertiesMark(glyph, glyphProps, matchProps);
    }
    return true;
  }

  bool checkGlyphProperty(int i, int matchProps) =>
      checkGlyphPropertyRaw(buffer.cp[i], buffer.glyphProps(i), matchProps);

  void _setGlyphClass(
    int glyph, [
    int classGuess = 0,
    bool ligature = false,
    bool component = false,
  ]) {
    digest.add(glyph);
    final b = buffer;
    final i = b.idx;
    if (newSyllables != -1) b.setSyllable(i, newSyllables);
    var props = b.glyphProps(i);
    props |= GlyphProps.substituted;
    if (ligature) {
      props |= GlyphProps.ligated;
      props &= ~GlyphProps.multiplied;
    }
    if (component) props |= GlyphProps.multiplied;
    if (hasGlyphClasses) {
      props &= GlyphProps.preserve;
      b.setGlyphProps(i, props | gdef.glyphProps(glyph));
    } else if (classGuess != 0) {
      props &= GlyphProps.preserve;
      b.setGlyphProps(i, props | classGuess);
    } else {
      b.setGlyphProps(i, props);
    }
  }

  void replaceGlyph(int glyph) {
    _setGlyphClass(glyph);
    buffer.replaceGlyph(glyph);
  }

  void replaceGlyphInplace(int glyph) {
    _setGlyphClass(glyph);
    buffer.cp[buffer.idx] = glyph;
  }

  void replaceGlyphWithLigature(int glyph, int classGuess) {
    _setGlyphClass(glyph, classGuess, true);
    buffer.replaceGlyph(glyph);
  }

  void outputGlyphForComponent(int glyph, int classGuess) {
    _setGlyphClass(glyph, classGuess, false, true);
    buffer.outputGlyph(glyph);
  }

  /// `recurse`.
  bool recurse(int subLookupIndex) {
    if (nestingLevelLeft == 0) {
      buffer.successful = false;
      return false;
    }
    buffer.maxOps--;
    if (buffer.maxOps < 0) {
      buffer.successful = false;
      return false;
    }
    nestingLevelLeft--;
    final ret = _recurseFunc(subLookupIndex);
    nestingLevelLeft++;
    return ret;
  }

  bool _recurseFunc(int lookupIndex) {
    if (lookupIndex >= table.lookups.length) return false;
    final l = table.lookups[lookupIndex];
    final savedProps = lookupProps;
    final savedIndex = this.lookupIndex;
    this.lookupIndex = lookupIndex;
    setLookupProps(l.props);
    // The recursed-to lookup gets its own match positions (HarfBuzz swaps
    // in a fresh vector), so the caller's survive for `apply_lookup`.
    final savedMatchPositions = matchPositions;
    if (_recurseMatchPositions.length <= _recurseDepth) {
      _recurseMatchPositions.add(
        List<int>.filled(Buffer.maxContextLength + 8, 0),
      );
    }
    matchPositions = _recurseMatchPositions[_recurseDepth++];
    final accel = LookupAccel.of(table, l);
    final bool ret;
    try {
      ret = accel.apply(this);
    } finally {
      _recurseDepth--;
      matchPositions = savedMatchPositions;
    }
    this.lookupIndex = savedIndex;
    setLookupProps(savedProps);
    return ret;
  }
}

// ---------------------------------------------------------------------------
// Matching (hb-ot-layout-gsubgpos.hh)

const int _ligbaseNotChecked = 0;
const int _ligbaseMayNotSkip = 1;
const int _ligbaseMaySkip = 2;

/// Results written by [matchInput].
final class MatchResult {
  int endPosition = 0;
  int totalComponentCount = 0;
}

/// `match_input`. [input] holds values for the 2nd..count-th glyphs starting
/// at [inputPos]. Positions go to `c.matchPositions`.
bool matchInput(
  ApplyContext c,
  int count,
  List<int> input,
  int inputPos,
  Matcher matcher,
  MatchResult res,
) {
  if (count > Buffer.maxContextLength) return false;
  final buffer = c.buffer;
  final it = c.iterInput;
  final positions = c.matchPositions;
  it.reset(buffer.idx);
  it.setMatchFunc(matcher, input, inputPos);

  var totalComponentCount = 0;
  final firstLigId = buffer.ligId(buffer.idx);
  final firstLigComp = buffer.ligComp(buffer.idx);
  var ligbase = _ligbaseNotChecked;

  for (var i = 1; i < count; i++) {
    if (!it.next()) {
      res.endPosition = it.unsafeTo;
      return false;
    }
    positions[i] = it.idx;
    final thisLigId = buffer.ligId(it.idx);
    final thisLigComp = buffer.ligComp(it.idx);
    if (firstLigId != 0 && firstLigComp != 0) {
      if (firstLigId != thisLigId || firstLigComp != thisLigComp) {
        if (ligbase == _ligbaseNotChecked) {
          var found = false;
          var j = buffer.outLen;
          while (j != 0 && buffer.oLigId(j - 1) == firstLigId) {
            if (buffer.oLigComp(j - 1) == 0) {
              j--;
              found = true;
              break;
            }
            j--;
          }
          buffer.maxOps -= buffer.outLen - j;
          if (buffer.maxOps < 0) buffer.successful = false;
          if (found && it.maySkipOut(j) == _skipYes) {
            ligbase = _ligbaseMaySkip;
          } else {
            ligbase = _ligbaseMayNotSkip;
          }
        }
        if (ligbase == _ligbaseMayNotSkip) return false;
      }
    } else {
      if (thisLigId != 0 && thisLigComp != 0 && thisLigId != firstLigId) {
        return false;
      }
    }
    totalComponentCount += buffer.ligNumCompsInLigation(it.idx);
  }
  res.endPosition = it.idx + 1;
  totalComponentCount += buffer.ligNumComps(buffer.idx);
  res.totalComponentCount = totalComponentCount;
  positions[0] = buffer.idx;
  return true;
}

/// `ligate_input`.
void ligateInput(
  ApplyContext c,
  int count,
  int matchEnd,
  int ligGlyph,
  int totalComponentCount,
) {
  final buffer = c.buffer;
  final matchPositions = c.matchPositions;
  buffer.mergeClusters(buffer.idx, matchEnd);

  var isBaseLigature = buffer.isBaseGlyph(matchPositions[0]);
  var isMarkLigature = buffer.isMark(matchPositions[0]);
  for (var i = 1; i < count; i++) {
    if (!buffer.isMark(matchPositions[i])) {
      isBaseLigature = false;
      isMarkLigature = false;
      break;
    }
  }
  final isLigature = !isBaseLigature && !isMarkLigature;
  final klass = isLigature ? GlyphProps.ligature : 0;
  final ligId = isLigature ? buffer.allocateLigId() : 0;
  var lastLigId = buffer.ligId(buffer.idx);
  var lastNumComponents = buffer.ligNumComps(buffer.idx);
  var componentsSoFar = lastNumComponents;

  if (isLigature) {
    buffer.setLigPropsForLigature(buffer.idx, ligId, totalComponentCount);
    if (buffer.generalCategory(buffer.idx) == Gc.nonSpacingMark) {
      buffer.setGeneralCategory(buffer.idx, Gc.otherLetter);
    }
  }
  c.replaceGlyphWithLigature(ligGlyph, klass);

  for (var i = 1; i < count; i++) {
    while (buffer.idx < matchPositions[i] && buffer.successful) {
      if (isLigature) {
        var thisComp = buffer.ligComp(buffer.idx);
        if (thisComp == 0) thisComp = lastNumComponents;
        final newLigComp =
            componentsSoFar -
            lastNumComponents +
            (thisComp < lastNumComponents ? thisComp : lastNumComponents);
        buffer.setLigPropsForMark(buffer.idx, ligId, newLigComp);
      }
      buffer.nextGlyph();
    }
    lastLigId = buffer.ligId(buffer.idx);
    lastNumComponents = buffer.ligNumCompsInLigation(buffer.idx);
    componentsSoFar += lastNumComponents;
    buffer.idx++;
  }

  if (!isMarkLigature && lastLigId != 0) {
    var i = buffer.idx;
    for (; i < buffer.len; i++) {
      if (lastLigId != buffer.ligId(i)) break;
      final thisComp = buffer.ligComp(i);
      if (thisComp == 0) break;
      final newLigComp =
          componentsSoFar -
          lastNumComponents +
          (thisComp < lastNumComponents ? thisComp : lastNumComponents);
      buffer.setLigPropsForMark(i, ligId, newLigComp);
    }
    buffer.maxOps -= i - buffer.idx;
    if (buffer.maxOps < 0) buffer.successful = false;
  }
}

/// `match_backtrack`; returns (ok, matchStart).
(bool, int) matchBacktrack(
  ApplyContext c,
  int count,
  List<int> backtrack,
  int pos,
  Matcher matcher,
) {
  if (count == 0) return (true, c.buffer.backtrackLen());
  final it = c.iterContext;
  it.resetBack(c.buffer.backtrackLen());
  it.setMatchFunc(matcher, backtrack, pos);
  for (var i = 0; i < count; i++) {
    if (!it.prev()) return (false, it.unsafeFrom);
  }
  return (true, it.idx);
}

/// `match_lookahead`; returns (ok, endIndex).
(bool, int) matchLookahead(
  ApplyContext c,
  int count,
  List<int> lookahead,
  int pos,
  Matcher matcher,
  int startIndex,
) {
  if (count == 0) return (true, startIndex);
  final it = c.iterContext;
  it.reset(startIndex - 1);
  it.setMatchFunc(matcher, lookahead, pos);
  for (var i = 0; i < count; i++) {
    if (!it.next()) return (false, it.unsafeTo);
  }
  return (true, it.idx + 1);
}

/// `apply_lookup`. [lookupRecords] holds (sequenceIndex, lookupIndex)
/// pairs. Match positions are read from (and shared through)
/// `c.matchPositions`, like HarfBuzz.
void applyLookup(
  ApplyContext c,
  int count,
  List<int> lookupRecords,
  int matchEnd,
) {
  final buffer = c.buffer;
  final matchPositions = c.matchPositions;
  int end;
  {
    final bl = buffer.backtrackLen();
    end = bl + matchEnd - buffer.idx;
    final delta = bl - buffer.idx;
    for (var j = 0; j < count; j++) {
      matchPositions[j] += delta;
    }
  }
  final lookupCount = lookupRecords.length ~/ 2;
  for (var i = 0; i < lookupCount && buffer.successful; i++) {
    final idx = lookupRecords[2 * i];
    if (idx >= count) {
      if (--buffer.maxOps < 0) buffer.successful = false;
      continue;
    }
    final origLen = buffer.backtrackLen() + buffer.lookaheadLen();
    if (matchPositions[idx] >= origLen) {
      if (--buffer.maxOps < 0) buffer.successful = false;
      continue;
    }
    if (!buffer.moveTo(matchPositions[idx])) break;
    if (buffer.maxOps <= 0) break;
    if (!c.recurse(lookupRecords[2 * i + 1])) continue;
    final newLen = buffer.backtrackLen() + buffer.lookaheadLen();
    var delta = newLen - origLen;
    if (delta == 0) continue;
    end += delta;
    if (end < matchPositions[idx]) {
      delta += matchPositions[idx] - end;
      end = matchPositions[idx];
    }
    var next = idx + 1;
    if (delta > 0) {
      if (delta + count > Buffer.maxContextLength) break;
    } else {
      final lim = next - count;
      if (delta < lim) delta = lim;
      next -= delta;
    }
    // Shift!
    final n = count - next;
    if (n > 0) {
      matchPositions.setRange(
        next + delta,
        next + delta + n,
        List<int>.generate(n, (k) => matchPositions[next + k]),
      );
    }
    next += delta;
    count += delta;
    for (var j = idx + 1; j < next; j++) {
      matchPositions[j] = matchPositions[j - 1] + 1;
    }
    for (; next < count; next++) {
      matchPositions[next] += delta;
    }
  }
  buffer.moveTo(end);
}

/// `context_apply_lookup`.
bool contextApplyLookup(
  ApplyContext c,
  int inputCount,
  List<int> input,
  int inputPos,
  List<int> lookupRecords,
  Matcher matcher,
) {
  if (inputCount > Buffer.maxContextLength) return false;
  if (!c.buffer.successful) return false;
  final res = c.matchResult;
  if (matchInput(c, inputCount, input, inputPos, matcher, res)) {
    final matchEnd = res.endPosition;
    c.buffer.unsafeToBreak(c.buffer.idx, matchEnd);
    applyLookup(c, inputCount, lookupRecords, matchEnd);
    return true;
  } else {
    c.buffer.unsafeToConcat(c.buffer.idx, res.endPosition);
    return false;
  }
}

/// `chain_context_apply_lookup`.
bool chainContextApplyLookup(
  ApplyContext c,
  List<int> backtrack,
  int inputCount,
  List<int> input,
  int inputPos,
  List<int> lookahead,
  List<int> lookupRecords,
  Matcher mBacktrack,
  Matcher mInput,
  Matcher mLookahead,
) {
  if (inputCount > Buffer.maxContextLength) return false;
  if (!c.buffer.successful) return false;
  final res = c.matchResult;
  var endIndex = c.buffer.idx;
  var ok = matchInput(c, inputCount, input, inputPos, mInput, res);
  final matchEnd = res.endPosition;
  if (ok) {
    endIndex = matchEnd;
    final (la, e) = matchLookahead(
      c,
      lookahead.length,
      lookahead,
      0,
      mLookahead,
      matchEnd,
    );
    endIndex = e;
    ok = la;
  }
  if (!ok) {
    c.buffer.unsafeToConcat(c.buffer.idx, endIndex);
    return false;
  }
  final (bt, startIndex) = matchBacktrack(
    c,
    backtrack.length,
    backtrack,
    0,
    mBacktrack,
  );
  if (!bt) {
    c.buffer.unsafeToConcatFromOutbuffer(startIndex, endIndex);
    return false;
  }
  c.buffer.unsafeToBreakFromOutbuffer(startIndex, endIndex);
  applyLookup(c, inputCount, lookupRecords, matchEnd);
  return true;
}

// ---------------------------------------------------------------------------
// Context / ChainContext subtables (shared by GSUB and GPOS)

/// A (non-chain) context rule.
final class Rule {
  Rule(this.input, this.lookups, [int? inputCount])
    : inputCount = inputCount ?? input.length + 1;

  /// Input values for the 2nd..n-th glyphs.
  final Uint16List input;

  /// (sequenceIndex, lookupIndex) pairs.
  final Uint16List lookups;

  /// Raw `inputCount` field (may be 0).
  final int inputCount;
}

/// A chain context rule.
final class ChainRule {
  ChainRule(
    this.backtrack,
    this.input,
    this.lookahead,
    this.lookups,
    this.inputLenP1,
  );
  final Uint16List backtrack;
  final Uint16List input;
  final Uint16List lookahead;
  final Uint16List lookups;
  final int inputLenP1;
}

Uint16List _u16s(FontReader r, int o, int n) {
  if (!r.inRange(o, n * 2)) throw FontFormatException('array out of range');
  final l = Uint16List(n);
  for (var i = 0; i < n; i++) {
    l[i] = r.u16(o + 2 * i);
  }
  return l;
}

List<Rule> _parseRuleSet(FontReader r, int o) {
  final n = r.u16(o);
  final rules = <Rule>[];
  for (var i = 0; i < n; i++) {
    final ro = r.u16(o + 2 + 2 * i);
    if (ro == 0) {
      rules.add(Rule(Uint16List(0), Uint16List(0), 0));
      continue;
    }
    final p = o + ro;
    try {
      final inputCount = r.u16(p);
      final lookupCount = r.u16(p + 2);
      final ic = inputCount == 0 ? 0 : inputCount - 1;
      final input = _u16s(r, p + 4, ic);
      final lookups = _u16s(r, p + 4 + 2 * ic, lookupCount * 2);
      rules.add(Rule(input, lookups, inputCount));
    } on FontFormatException {
      rules.add(Rule(Uint16List(0), Uint16List(0), 0));
    }
  }
  return rules;
}

List<ChainRule> _parseChainRuleSet(FontReader r, int o) {
  final n = r.u16(o);
  final rules = <ChainRule>[];
  for (var i = 0; i < n; i++) {
    final ro = r.u16(o + 2 + 2 * i);
    final empty = ChainRule(
      Uint16List(0),
      Uint16List(0),
      Uint16List(0),
      Uint16List(0),
      0,
    );
    if (ro == 0) {
      rules.add(empty);
      continue;
    }
    var p = o + ro;
    try {
      final bc = r.u16(p);
      final backtrack = _u16s(r, p + 2, bc);
      p += 2 + 2 * bc;
      final ilp1 = r.u16(p);
      final ic = ilp1 == 0 ? 0 : ilp1 - 1;
      final input = _u16s(r, p + 2, ic);
      p += 2 + 2 * ic;
      final lc = r.u16(p);
      final lookahead = _u16s(r, p + 2, lc);
      p += 2 + 2 * lc;
      final lkc = r.u16(p);
      final lookups = _u16s(r, p + 2, lkc * 2);
      rules.add(ChainRule(backtrack, input, lookahead, lookups, ilp1));
    } on FontFormatException {
      rules.add(empty);
    }
  }
  return rules;
}

/// `hb_ot_layout_ruleset_digest_t`: 64-bit mask of first-input values
/// (split in two 32-bit halves for web compatibility).
final class RulesetDigest {
  int lo = 0;
  int hi = 0;

  void setFull() {
    lo = 0xFFFFFFFF;
    hi = 0xFFFFFFFF;
  }

  void add(int v) {
    final b = v & 63;
    if (b < 32) {
      lo |= 1 << b;
    } else {
      hi |= 1 << (b - 32);
    }
  }

  bool mayHave(int v) {
    final b = v & 63;
    return b < 32 ? (lo >> b) & 1 != 0 : (hi >> (b - 32)) & 1 != 0;
  }

  static RulesetDigest ofRules(List<Rule> rules) {
    final d = RulesetDigest();
    for (final r in rules) {
      if (r.inputCount <= 1) {
        d.setFull();
        return d;
      }
      d.add(r.input[0]);
    }
    return d;
  }

  static RulesetDigest ofChainRules(List<ChainRule> rules) {
    final d = RulesetDigest();
    for (final r in rules) {
      if (r.inputLenP1 <= 1) {
        d.setFull();
        return d;
      }
      d.add(r.input[0]);
    }
    return d;
  }
}

/// `RuleSet::apply`. [digest] and [getValue] are only given for class-based
/// (format 2) subtables.
bool ruleSetApply(
  ApplyContext c,
  List<Rule> rules,
  Matcher matcher, [
  RulesetDigest? digest,
  int Function(int glyph)? getValue,
]) {
  bool slow() {
    for (final r in rules) {
      if (contextApplyLookup(c, r.inputCount, r.input, 0, r.lookups, matcher)) {
        return true;
      }
    }
    return false;
  }

  final numRules = rules.length;
  if (numRules <= 4) return slow();
  final buffer = c.buffer;
  final it = c.iterContext;
  it.reset(buffer.idx);
  it.setMatchFunc(const Matcher.always(), null);
  var unsafeTo = -1, unsafeTo1 = 0, unsafeTo2 = 0;
  var first = -1, second = -1;
  var matched = it.next();
  unsafeTo1 = it.unsafeTo;
  if (matched) {
    if (it.maySkip(it.idx) != _skipNo) return slow();
    first = buffer.cp[it.idx];
    unsafeTo1 = it.idx + 1;
    if (digest != null &&
        getValue != null &&
        !digest.mayHave(getValue(first))) {
      buffer.unsafeToConcat(buffer.idx, unsafeTo1);
      return false;
    }
  } else {
    var unsafeToConcat = false;
    var ret = false;
    for (final r in rules) {
      if (r.inputCount <= 1) {
        if (contextApplyLookup(
          c,
          r.inputCount,
          r.input,
          0,
          r.lookups,
          matcher,
        )) {
          ret = true;
          break;
        }
      } else {
        unsafeToConcat = true;
      }
    }
    if (unsafeToConcat) buffer.unsafeToConcat(buffer.idx, unsafeTo1);
    return ret;
  }
  matched = it.next();
  if (matched) {
    if (it.maySkip(it.idx) != _skipNo) return slow();
    second = buffer.cp[it.idx];
    unsafeTo2 = it.idx + 1;
  }
  final always = matcher.kind == MatchKind.none;
  for (final r in rules) {
    if (r.inputCount <= 1 || always || matcher.match(first, r.input[0])) {
      if (second < 0 ||
          r.inputCount <= 2 ||
          always ||
          matcher.match(second, r.input[1])) {
        if (contextApplyLookup(
          c,
          r.inputCount,
          r.input,
          0,
          r.lookups,
          matcher,
        )) {
          if (unsafeTo != -1) buffer.unsafeToConcat(buffer.idx, unsafeTo);
          return true;
        }
      } else {
        unsafeTo = unsafeTo2;
      }
    } else {
      if (unsafeTo == -1) unsafeTo = unsafeTo1;
    }
  }
  if (unsafeTo != -1) buffer.unsafeToConcat(buffer.idx, unsafeTo);
  return false;
}

bool _chainRuleApply(
  ApplyContext c,
  ChainRule r,
  Matcher mb,
  Matcher mi,
  Matcher ml,
) => chainContextApplyLookup(
  c,
  r.backtrack,
  r.inputLenP1,
  r.input,
  0,
  r.lookahead,
  r.lookups,
  mb,
  mi,
  ml,
);

/// `ChainRuleSet::apply`.
bool chainRuleSetApply(
  ApplyContext c,
  List<ChainRule> rules,
  Matcher mb,
  Matcher mi,
  Matcher ml, [
  RulesetDigest? digest,
  int Function(int glyph)? getInputValue,
]) {
  bool slow() {
    for (final r in rules) {
      if (_chainRuleApply(c, r, mb, mi, ml)) return true;
    }
    return false;
  }

  final numRules = rules.length;
  if (numRules <= 4) return slow();
  final buffer = c.buffer;
  final it = c.iterContext;
  it.reset(buffer.idx);
  it.setMatchFunc(const Matcher.always(), null);
  var unsafeTo = -1, unsafeTo1 = 0, unsafeTo2 = 0;
  var first = -1, second = -1;
  var matched = it.next();
  unsafeTo1 = it.unsafeTo;
  if (matched) {
    if (it.maySkip(it.idx) != _skipNo) return slow();
    first = buffer.cp[it.idx];
    unsafeTo1 = it.idx + 1;
    if (digest != null &&
        getInputValue != null &&
        !digest.mayHave(getInputValue(first))) {
      buffer.unsafeToConcat(buffer.idx, unsafeTo1);
      return false;
    }
  } else {
    var unsafeToConcat = false;
    var ret = false;
    for (final r in rules) {
      if (r.inputLenP1 <= 1 && r.lookahead.isEmpty) {
        if (_chainRuleApply(c, r, mb, mi, ml)) {
          ret = true;
          break;
        }
      } else {
        unsafeToConcat = true;
      }
    }
    if (unsafeToConcat) buffer.unsafeToConcat(buffer.idx, unsafeTo1);
    return ret;
  }
  matched = it.next();
  if (matched) {
    if (it.maySkip(it.idx) != _skipNo) return slow();
    second = buffer.cp[it.idx];
    unsafeTo2 = it.idx + 1;
  }
  for (final r in rules) {
    var lenP1 = r.inputLenP1;
    final firstOk = lenP1 > 1
        ? mi.match(first, r.input[0])
        : (r.lookahead.isEmpty || ml.match(first, r.lookahead[0]));
    if (firstOk) {
      if (lenP1 < 1) lenP1 = 1;
      final secondOk =
          second < 0 ||
          (lenP1 > 2
              ? mi.match(second, r.input[1])
              : (r.lookahead.length <= 2 - lenP1 ||
                    ml.match(second, r.lookahead[2 - lenP1])));
      if (secondOk) {
        if (_chainRuleApply(c, r, mb, mi, ml)) {
          if (unsafeTo != -1) buffer.unsafeToConcat(buffer.idx, unsafeTo);
          return true;
        }
      } else {
        unsafeTo = unsafeTo2;
      }
    } else {
      if (unsafeTo == -1) unsafeTo = unsafeTo1;
    }
  }
  if (unsafeTo != -1) buffer.unsafeToConcat(buffer.idx, unsafeTo);
  return false;
}

final class ContextFormat1 extends Subtable {
  ContextFormat1(this.coverage, this.ruleSets);
  @override
  final Coverage coverage;
  final List<List<Rule>?> ruleSets;

  @override
  bool apply(ApplyContext c) {
    final index = coverage.get(c.buffer.cp[c.buffer.idx]);
    if (index == notCovered) return false;
    final rs = index < ruleSets.length ? ruleSets[index] : null;
    if (rs == null) return false;
    return ruleSetApply(c, rs, const Matcher.glyph());
  }
}

final class ContextFormat2 extends Subtable {
  ContextFormat2(this.coverage, this.classDef, this.ruleSets)
    : digests = [
        for (final rs in ruleSets) RulesetDigest.ofRules(rs ?? const []),
      ];
  @override
  final Coverage coverage;
  final ClassDef classDef;
  final List<List<Rule>?> ruleSets;
  final List<RulesetDigest> digests;

  @override
  bool apply(ApplyContext c) {
    final g = c.buffer.cp[c.buffer.idx];
    final index = coverage.get(g);
    if (index == notCovered) return false;
    final klass = classDef.get(g);
    final rs = klass < ruleSets.length ? ruleSets[klass] : null;
    if (rs == null) return false;
    return ruleSetApply(
      c,
      rs,
      Matcher.cls(classDef),
      digests[klass],
      classDef.get,
    );
  }
}

final class ContextFormat3 extends Subtable {
  ContextFormat3(this.coverages, this.lookups);
  final List<Coverage> coverages;
  final Uint16List lookups;
  late final Uint16List _input = Uint16List.fromList([
    for (var i = 1; i < coverages.length; i++) i,
  ]);

  @override
  Coverage get coverage => coverages.isEmpty ? Coverage.empty : coverages[0];

  @override
  bool apply(ApplyContext c) {
    if (coverages.isEmpty) return false;
    final index = coverages[0].get(c.buffer.cp[c.buffer.idx]);
    if (index == notCovered) return false;
    return contextApplyLookup(
      c,
      coverages.length,
      _input,
      0,
      lookups,
      Matcher.cov(coverages),
    );
  }
}

final class ChainContextFormat1 extends Subtable {
  ChainContextFormat1(this.coverage, this.ruleSets);
  @override
  final Coverage coverage;
  final List<List<ChainRule>?> ruleSets;

  @override
  bool apply(ApplyContext c) {
    final index = coverage.get(c.buffer.cp[c.buffer.idx]);
    if (index == notCovered) return false;
    final rs = index < ruleSets.length ? ruleSets[index] : null;
    if (rs == null) return false;
    const m = Matcher.glyph();
    return chainRuleSetApply(c, rs, m, m, m);
  }
}

final class ChainContextFormat2 extends Subtable {
  ChainContextFormat2(
    this.coverage,
    this.backtrackClassDef,
    this.inputClassDef,
    this.lookaheadClassDef,
    this.ruleSets,
  ) : digests = [
        for (final rs in ruleSets) RulesetDigest.ofChainRules(rs ?? const []),
      ];
  final List<RulesetDigest> digests;
  @override
  final Coverage coverage;
  final ClassDef backtrackClassDef;
  final ClassDef inputClassDef;
  final ClassDef lookaheadClassDef;
  final List<List<ChainRule>?> ruleSets;

  @override
  bool apply(ApplyContext c) {
    final g = c.buffer.cp[c.buffer.idx];
    final index = coverage.get(g);
    if (index == notCovered) return false;
    final klass = inputClassDef.get(g);
    final rs = klass < ruleSets.length ? ruleSets[klass] : null;
    if (rs == null) return false;
    return chainRuleSetApply(
      c,
      rs,
      Matcher.cls(backtrackClassDef),
      Matcher.cls(inputClassDef),
      Matcher.cls(lookaheadClassDef),
      digests[klass],
      inputClassDef.get,
    );
  }
}

final class ChainContextFormat3 extends Subtable {
  ChainContextFormat3(this.backtrack, this.input, this.lookahead, this.lookups);
  final List<Coverage> backtrack;
  final List<Coverage> input;
  final List<Coverage> lookahead;
  final Uint16List lookups;
  late final Uint16List _b = Uint16List.fromList([
    for (var i = 0; i < backtrack.length; i++) i,
  ]);
  late final Uint16List _i = Uint16List.fromList([
    for (var i = 1; i < input.length; i++) i,
  ]);
  late final Uint16List _l = Uint16List.fromList([
    for (var i = 0; i < lookahead.length; i++) i,
  ]);

  @override
  Coverage get coverage => input.isEmpty ? Coverage.empty : input[0];

  @override
  bool apply(ApplyContext c) {
    if (input.isEmpty) return false;
    final index = input[0].get(c.buffer.cp[c.buffer.idx]);
    if (index == notCovered) return false;
    return chainContextApplyLookup(
      c,
      _b,
      input.length,
      _i,
      0,
      _l,
      lookups,
      Matcher.cov(backtrack),
      Matcher.cov(input),
      Matcher.cov(lookahead),
    );
  }
}

List<Coverage> _coverages(FontReader r, int base, int at, int n) {
  if (!r.inRange(at, 2 * n)) throw FontFormatException('coverage array');
  return [
    for (var i = 0; i < n; i++) Coverage.parse(r, base + r.u16(at + 2 * i)),
  ];
}

/// Parses a Context (GSUB 5 / GPOS 7) subtable.
Subtable? parseContext(FontReader r, int o) {
  switch (r.u16(o)) {
    case 1:
      final cov = Coverage.parse(r, o + r.u16(o + 2));
      final n = r.u16(o + 4);
      final sets = <List<Rule>?>[];
      for (var i = 0; i < n; i++) {
        final so = r.u16(o + 6 + 2 * i);
        sets.add(so == 0 ? null : _tryRuleSet(r, o + so));
      }
      return ContextFormat1(cov, sets);
    case 2:
      final cov = Coverage.parse(r, o + r.u16(o + 2));
      final cd = ClassDef.parse(r, o + r.u16(o + 4));
      final n = r.u16(o + 6);
      final sets = <List<Rule>?>[];
      for (var i = 0; i < n; i++) {
        final so = r.u16(o + 8 + 2 * i);
        sets.add(so == 0 ? null : _tryRuleSet(r, o + so));
      }
      return ContextFormat2(cov, cd, sets);
    case 3:
      final glyphCount = r.u16(o + 2);
      final lookupCount = r.u16(o + 4);
      final covs = _coverages(r, o, o + 6, glyphCount);
      final lookups = _u16s(r, o + 6 + 2 * glyphCount, lookupCount * 2);
      return ContextFormat3(covs, lookups);
    default:
      return null;
  }
}

List<Rule>? _tryRuleSet(FontReader r, int o) {
  try {
    return _parseRuleSet(r, o);
  } on FontFormatException {
    return null;
  }
}

List<ChainRule>? _tryChainRuleSet(FontReader r, int o) {
  try {
    return _parseChainRuleSet(r, o);
  } on FontFormatException {
    return null;
  }
}

/// Parses a ChainContext (GSUB 6 / GPOS 8) subtable.
Subtable? parseChainContext(FontReader r, int o) {
  switch (r.u16(o)) {
    case 1:
      final cov = Coverage.parse(r, o + r.u16(o + 2));
      final n = r.u16(o + 4);
      final sets = <List<ChainRule>?>[];
      for (var i = 0; i < n; i++) {
        final so = r.u16(o + 6 + 2 * i);
        sets.add(so == 0 ? null : _tryChainRuleSet(r, o + so));
      }
      return ChainContextFormat1(cov, sets);
    case 2:
      final cov = Coverage.parse(r, o + r.u16(o + 2));
      final bcd = ClassDef.parse(r, o + r.u16(o + 4));
      final icd = ClassDef.parse(r, o + r.u16(o + 6));
      final lcd = ClassDef.parse(r, o + r.u16(o + 8));
      final n = r.u16(o + 10);
      final sets = <List<ChainRule>?>[];
      for (var i = 0; i < n; i++) {
        final so = r.u16(o + 12 + 2 * i);
        sets.add(so == 0 ? null : _tryChainRuleSet(r, o + so));
      }
      return ChainContextFormat2(cov, bcd, icd, lcd, sets);
    case 3:
      var p = o + 2;
      final bc = r.u16(p);
      final back = _coverages(r, o, p + 2, bc);
      p += 2 + 2 * bc;
      final ic = r.u16(p);
      final inp = _coverages(r, o, p + 2, ic);
      p += 2 + 2 * ic;
      final lc = r.u16(p);
      final look = _coverages(r, o, p + 2, lc);
      p += 2 + 2 * lc;
      final lkc = r.u16(p);
      final lookups = _u16s(r, p + 2, lkc * 2);
      return ChainContextFormat3(back, inp, look, lookups);
    default:
      return null;
  }
}

// ---------------------------------------------------------------------------
// Lookup application (hb-ot-layout.cc)

bool _applyForward(ApplyContext c, LookupAccel accel) {
  var ret = false;
  final buffer = c.buffer;
  while (buffer.idx < buffer.len && buffer.successful) {
    var applied = false;
    final i = buffer.idx;
    if (accel.digest.mayHave(buffer.cp[i]) &&
        (buffer.mask[i] & c.lookupMask) != 0 &&
        c.checkGlyphProperty(i, c.lookupProps)) {
      applied = accel.apply(c);
    }
    if (applied) {
      ret = true;
    } else {
      buffer.nextGlyph();
    }
  }
  return ret;
}

bool _applyBackward(ApplyContext c, LookupAccel accel) {
  var ret = false;
  final buffer = c.buffer;
  do {
    final i = buffer.idx;
    if (accel.digest.mayHave(buffer.cp[i]) &&
        (buffer.mask[i] & c.lookupMask) != 0 &&
        c.checkGlyphProperty(i, c.lookupProps)) {
      ret |= accel.apply(c);
    }
    buffer.idx--;
  } while (buffer.idx >= 0);
  return ret;
}

bool _applyString(ApplyContext c, Lookup lookup, LookupAccel accel) {
  final buffer = c.buffer;
  if (buffer.len == 0 || c.lookupMask == 0) return false;
  c.setLookupProps(lookup.props);
  bool ret;
  final isReverse = c.tableIndex == 0 && lookup.type == 8;
  if (!isReverse) {
    if (c.tableIndex == 0) buffer.clearOutput();
    buffer.idx = 0;
    ret = _applyForward(c, accel);
    if (c.tableIndex == 0) buffer.sync();
  } else {
    buffer.idx = buffer.len - 1;
    ret = _applyBackward(c, accel);
  }
  return ret;
}

/// `hb_ot_map_t::apply` for table [tableIndex] (0 = GSUB, 1 = GPOS).
void applyMap(
  OtMap map,
  int tableIndex,
  ShapePlan plan,
  FontInstance font,
  Buffer buffer,
) {
  final table = tableIndex == 0 ? font.face.gsub : font.face.gpos;
  final c = ApplyContext(tableIndex, font, buffer, table);
  var i = 0;
  final lookups = map.lookups[tableIndex];
  for (final stage in map.stages[tableIndex]) {
    for (; i < stage.lastLookup && buffer.successful; i++) {
      final lm = lookups[i];
      final lookupIndex = lm.index;
      if (lookupIndex >= table.lookups.length) continue;
      final lookup = table.lookups[lookupIndex];
      final accel = LookupAccel.of(table, lookup);
      if (accel.digest.mayHaveDigest(c.digest)) {
        c.lookupIndex = lookupIndex;
        c.setLookupMask(lm.mask, false);
        c.setAutoZwj(lm.autoZwj, false);
        c.setAutoZwnj(lm.autoZwnj, false);
        c.random = lm.random;
        c.setPerSyllable(lm.perSyllable, false);
        _applyString(c, lookup, accel);
      }
    }
    final pf = stage.pauseFunc;
    if (pf != null) {
      if (pf(plan, font, buffer)) {
        c.digest = SetDigest();
        buffer.collectDigest(c.digest.add);
      }
    }
  }
}
