// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
// Ported from HarfBuzz 15.2.0 (OT/Layout/GPOS/*.hh), Old MIT License; see THIRD_PARTY_NOTICES.md.

import '../opentype/layout.dart';
import '../opentype/layout_common.dart';
import '../opentype/reader.dart';
import 'buffer.dart';
import 'font_instance.dart';
import 'gsubgpos.dart';
import 'types.dart';

/// `attach_type_t`.
const int attachTypeMark = 1;
const int attachTypeCursive = 2;

/// Parses a GPOS subtable of (extension-resolved) [type] at [o].
Subtable? parseGposSubtable(FontReader r, int type, int o) {
  switch (type) {
    case 1:
      return _parseSingle(r, o);
    case 2:
      return _parsePair(r, o);
    case 3:
      return _parseCursive(r, o);
    case 4:
      return _parseMarkBase(r, o, false);
    case 5:
      return _parseMarkLig(r, o);
    case 6:
      return _parseMarkBase(r, o, true);
    case 7:
      return parseContext(r, o);
    case 8:
      return parseChainContext(r, o);
    default:
      return null;
  }
}

// ---------------------------------------------------------------------------
// ValueFormat

const int _xPlacement = 0x0001;
const int _yPlacement = 0x0002;
const int _xAdvance = 0x0004;
const int _yAdvance = 0x0008;
const int _xPlaDevice = 0x0010;
const int _yPlaDevice = 0x0020;
const int _xAdvDevice = 0x0040;
const int _yAdvDevice = 0x0080;
const int _devices = 0x00F0;

/// `ValueFormat::get_len` (popcount of the low 8 bits).
int valueLen(int format) {
  var v = format & 0xFF;
  var n = 0;
  while (v != 0) {
    n += v & 1;
    v >>= 1;
  }
  return n;
}

int _deviceX(ApplyContext c, FontReader r, int base, int off) {
  if (off == 0) return 0;
  final f = c.font;
  return deviceDelta(
    r,
    base + off,
    f.xPpem,
    f.xScale,
    f.hasNonzeroCoords ? f.coords : const [],
    c.varStore,
    f.emScalefXd,
  );
}

int _deviceY(ApplyContext c, FontReader r, int base, int off) {
  if (off == 0) return 0;
  final f = c.font;
  return deviceDelta(
    r,
    base + off,
    f.yPpem,
    f.yScale,
    f.hasNonzeroCoords ? f.coords : const [],
    c.varStore,
    f.emScalefYd,
  );
}

/// `ValueFormat::apply_value`: applies the value record at [p] (relative to
/// [base] for devices) to glyph [i]. Returns whether any value was non-zero.
bool applyValue(
  ApplyContext c,
  FontReader r,
  int format,
  int base,
  int p,
  int i,
) {
  if (format == 0) return false;
  var ret = false;
  final font = c.font;
  final b = c.buffer;
  final horizontal = c.direction.isHorizontal;
  int s16() {
    final v = r.i16(p);
    p += 2;
    if (v != 0) ret = true;
    return v;
  }

  if (format & _xPlacement != 0) {
    b.xOffset[i] = satAdd(b.xOffset[i], font.emScaleX(s16()));
  }
  if (format & _yPlacement != 0) {
    b.yOffset[i] = satAdd(b.yOffset[i], font.emScaleY(s16()));
  }
  if (format & _xAdvance != 0) {
    if (horizontal) {
      b.xAdvance[i] = satAdd(b.xAdvance[i], font.emScaleX(s16()));
    } else {
      p += 2;
    }
  }
  if (format & _yAdvance != 0) {
    if (!horizontal) {
      b.yAdvance[i] = satSub(b.yAdvance[i], font.emScaleY(s16()));
    } else {
      p += 2;
    }
  }
  if (format & _devices == 0) return ret;
  final useX = font.xPpem != 0 || font.hasNonzeroCoords;
  final useY = font.yPpem != 0 || font.hasNonzeroCoords;
  if (!useX && !useY) return ret;
  int dev() {
    final v = r.u16(p);
    p += 2;
    if (v != 0) ret = true;
    return v;
  }

  if (format & _xPlaDevice != 0) {
    final o = dev();
    if (useX) b.xOffset[i] = satAdd(b.xOffset[i], _deviceX(c, r, base, o));
  }
  if (format & _yPlaDevice != 0) {
    final o = dev();
    if (useY) b.yOffset[i] = satAdd(b.yOffset[i], _deviceY(c, r, base, o));
  }
  if (format & _xAdvDevice != 0) {
    final o = dev();
    if (horizontal && useX) {
      b.xAdvance[i] = satAdd(b.xAdvance[i], _deviceX(c, r, base, o));
    }
  }
  if (format & _yAdvDevice != 0) {
    final o = dev();
    if (!horizontal && useY) {
      b.yAdvance[i] = satSub(b.yAdvance[i], _deviceY(c, r, base, o));
    }
  }
  return ret;
}

/// `apply_pair_value`.
bool _applyPairValue(
  ApplyContext c,
  FontReader r,
  int format,
  int base,
  int p,
  int i,
) {
  if (format == _xAdvance) {
    if (c.direction.isHorizontal) {
      final v = r.i16(p);
      final b = c.buffer;
      b.xAdvance[i] = satAdd(b.xAdvance[i], c.font.emScaleX(v));
      return v != 0;
    }
    return false;
  }
  return applyValue(c, r, format, base, p, i);
}

// ---------------------------------------------------------------------------
// SinglePos

Subtable? _parseSingle(FontReader r, int o) {
  final format = r.u16(o);
  final cov = Coverage.parse(r, o + r.u16(o + 2));
  final vf = r.u16(o + 4);
  final len = valueLen(vf);
  switch (format) {
    case 1:
      if (!r.inRange(o + 6, 2 * len)) return null;
      return SinglePos(cov, r, o, vf, o + 6, 1, false);
    case 2:
      final count = r.u16(o + 6);
      if (!r.inRange(o + 8, 2 * len * count)) return null;
      return SinglePos(cov, r, o, vf, o + 8, count, true);
    default:
      return null;
  }
}

final class SinglePos extends Subtable {
  SinglePos(
    this.coverage,
    this.r,
    this.base,
    this.format,
    this.values,
    this.count,
    this.indexed,
  );
  @override
  final Coverage coverage;
  final FontReader r;
  final int base;
  final int format;
  final int values;
  final int count;
  final bool indexed;

  @override
  bool apply(ApplyContext c) {
    final b = c.buffer;
    final index = coverage.get(b.cp[b.idx]);
    if (index == notCovered) return false;
    var p = values;
    if (indexed) {
      if (index >= count) return false;
      p += index * valueLen(format) * 2;
    }
    applyValue(c, r, format, base, p, b.idx);
    b.idx++;
    return true;
  }
}

// ---------------------------------------------------------------------------
// PairPos

Subtable? _parsePair(FontReader r, int o) {
  final format = r.u16(o);
  switch (format) {
    case 1:
      final cov = Coverage.parse(r, o + r.u16(o + 2));
      final vf1 = r.u16(o + 4), vf2 = r.u16(o + 6);
      final n = r.u16(o + 8);
      if (!r.inRange(o + 10, 2 * n)) return null;
      final recSize = 2 * (1 + valueLen(vf1) + valueLen(vf2));
      final sets = List<int>.filled(n, -1);
      final lens = List<int>.filled(n, 0);
      for (var i = 0; i < n; i++) {
        final so = r.u16(o + 10 + 2 * i);
        if (so == 0) continue;
        final sb = o + so;
        if (!r.inRange(sb, 2)) continue;
        final cnt = r.u16(sb);
        if (!r.inRange(sb + 2, cnt * recSize)) continue;
        sets[i] = sb;
        lens[i] = cnt;
      }
      return PairPos1(cov, r, vf1, vf2, sets, lens, recSize);
    case 2:
      final cov = Coverage.parse(r, o + r.u16(o + 2));
      final vf1 = r.u16(o + 4), vf2 = r.u16(o + 6);
      final cd1 = ClassDef.parse(r, o + r.u16(o + 8));
      final cd2 = ClassDef.parse(r, o + r.u16(o + 10));
      final c1 = r.u16(o + 12), c2 = r.u16(o + 14);
      final recLen = valueLen(vf1) + valueLen(vf2);
      if (!r.inRange(o + 16, 2 * recLen * c1 * c2)) return null;
      return PairPos2(cov, r, o, vf1, vf2, cd1, cd2, c1, c2);
    default:
      return null;
  }
}

final class PairPos1 extends Subtable {
  PairPos1(
    this.coverage,
    this.r,
    this.vf1,
    this.vf2,
    this.sets,
    this.lens,
    this.recSize,
  ) : len1 = valueLen(vf1),
      len2 = valueLen(vf2);
  @override
  final Coverage coverage;
  final FontReader r;
  final int vf1, vf2;
  final List<int> sets;
  final List<int> lens;
  final int recSize;
  final int len1, len2;

  @override
  bool apply(ApplyContext c) {
    final buffer = c.buffer;
    final index = coverage.get(buffer.cp[buffer.idx]);
    if (index == notCovered) return false;
    final it = c.iterInput;
    it.resetFast(buffer.idx);
    if (!it.next()) {
      buffer.unsafeToConcat(buffer.idx, it.unsafeTo);
      return false;
    }
    var pos = it.idx;
    final sb = index < sets.length ? sets[index] : -1;
    final cnt = sb < 0 ? 0 : lens[index];
    // PairSet::apply: bsearch by second glyph.
    final g = buffer.cp[pos];
    var lo = 0, hi = cnt - 1;
    var rec = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      final p = sb + 2 + mid * recSize;
      final v = r.u16(p);
      if (g < v) {
        hi = mid - 1;
      } else if (g > v) {
        lo = mid + 1;
      } else {
        rec = p;
        break;
      }
    }
    if (rec >= 0) {
      final appliedFirst =
          len1 != 0 && _applyPairValue(c, r, vf1, sb, rec + 2, buffer.idx);
      final appliedSecond =
          len2 != 0 && applyValue(c, r, vf2, sb, rec + 2 + 2 * len1, pos);
      if (appliedFirst || appliedSecond) {
        buffer.unsafeToBreak(buffer.idx, pos + 1);
      } else {
        buffer.unsafeToConcat(buffer.idx, pos + 1);
      }
      if (len2 != 0) {
        pos++;
        buffer.unsafeToBreak(buffer.idx, pos + 1);
      }
      buffer.idx = pos;
      return true;
    }
    buffer.unsafeToConcat(buffer.idx, pos + 1);
    return false;
  }
}

final class PairPos2 extends Subtable {
  PairPos2(
    this.coverage,
    this.r,
    this.base,
    this.vf1,
    this.vf2,
    this.cd1,
    this.cd2,
    this.class1Count,
    this.class2Count,
  ) : len1 = valueLen(vf1),
      len2 = valueLen(vf2);
  @override
  final Coverage coverage;
  final FontReader r;
  final int base;
  final int vf1, vf2;
  final ClassDef cd1, cd2;
  final int class1Count, class2Count;
  final int len1, len2;

  @override
  bool apply(ApplyContext c) {
    final buffer = c.buffer;
    final index = coverage.get(buffer.cp[buffer.idx]);
    if (index == notCovered) return false;
    final it = c.iterInput;
    it.resetFast(buffer.idx);
    if (!it.next()) {
      buffer.unsafeToConcat(buffer.idx, it.unsafeTo);
      return false;
    }
    final klass1 = cd1.get(buffer.cp[buffer.idx]);
    final klass2 = cd2.get(buffer.cp[it.idx]);
    if (klass1 >= class1Count || klass2 >= class2Count) {
      buffer.unsafeToConcat(buffer.idx, it.idx + 1);
      return false;
    }
    final recordLen = len1 + len2;
    final v = base + 16 + 2 * recordLen * (klass1 * class2Count + klass2);
    final appliedFirst =
        len1 != 0 && _applyPairValue(c, r, vf1, base, v, buffer.idx);
    final appliedSecond =
        len2 != 0 && applyValue(c, r, vf2, base, v + 2 * len1, it.idx);
    if (appliedFirst || appliedSecond) {
      buffer.unsafeToBreak(buffer.idx, it.idx + 1);
    } else {
      buffer.unsafeToConcat(buffer.idx, it.idx + 1);
    }
    if (len2 != 0) {
      it.idx++;
      buffer.unsafeToBreak(buffer.idx, it.idx + 1);
    }
    buffer.idx = it.idx;
    return true;
  }
}

// ---------------------------------------------------------------------------
// Anchors

/// `Anchor::get_anchor`: returns (x, y) as float32 values.
(double, double) getAnchor(ApplyContext c, FontReader r, int o) {
  if (o < 0) return (0.0, 0.0);
  try {
    final format = r.u16(o);
    if (format < 1 || format > 3) return (0.0, 0.0);
    final font = c.font;
    var x = font.emFscaleX(r.i16(o + 2));
    var y = font.emFscaleY(r.i16(o + 4));
    if (format == 3) {
      if (font.xPpem != 0 || font.hasNonzeroCoords) {
        final xd = r.u16(o + 6);
        if (xd != 0) x = f32(x + _deviceDeltaF(c, r, o + xd, true));
      }
      if (font.yPpem != 0 || font.hasNonzeroCoords) {
        final yd = r.u16(o + 8);
        if (yd != 0) y = f32(y + _deviceDeltaF(c, r, o + yd, false));
      }
    }
    return (x, y);
  } on FontFormatException {
    return (0.0, 0.0);
  }
}

/// `Device::get_{x,y}_delta_f`.
double _deviceDeltaF(ApplyContext c, FontReader r, int o, bool isX) {
  final font = c.font;
  final format = r.u16(o + 4);
  if (format == 0x8000) {
    if (!font.hasNonzeroCoords) return 0;
    final d = c.varStore.getDelta(r.u32(o), font.coords);
    return isX ? font.emScalefXd(d) : font.emScalefYd(d);
  }
  return deviceDelta(
    r,
    o,
    isX ? font.xPpem : font.yPpem,
    isX ? font.xScale : font.yScale,
    font.coords,
    c.varStore,
    isX ? font.emScalefXd : font.emScalefYd,
  ).toDouble();
}

// ---------------------------------------------------------------------------
// CursivePos

Subtable? _parseCursive(FontReader r, int o) {
  if (r.u16(o) != 1) return null;
  final cov = Coverage.parse(r, o + r.u16(o + 2));
  final n = r.u16(o + 4);
  if (!r.inRange(o + 6, 4 * n)) return null;
  return CursivePos(cov, r, o, n);
}

void _reverseCursiveMinorOffset(
  Buffer b,
  int i,
  bool horizontal,
  int newParent,
  int nestingLevel,
) {
  if (nestingLevel > Buffer.maxNestingLevel) return;
  final chain = b.attachChain(i), type = b.attachType(i);
  if (chain == 0 || (type & attachTypeCursive) == 0) return;
  b.setAttachChain(i, 0);
  final j = i + chain;
  if (j < 0 || j >= b.len) return;
  if (j == newParent) return;
  final reversed = (-chain).toSigned(16);
  if (reversed != -chain) return;
  _reverseCursiveMinorOffset(b, j, horizontal, newParent, nestingLevel + 1);
  if (horizontal) {
    b.yOffset[j] = satSub(0, b.yOffset[i]);
  } else {
    b.xOffset[j] = satSub(0, b.xOffset[i]);
  }
  b.setAttachChain(j, reversed);
  b.setAttachType(j, type);
}

final class CursivePos extends Subtable {
  CursivePos(this.coverage, this.r, this.base, this.count);
  @override
  final Coverage coverage;
  final FontReader r;
  final int base;
  final int count;

  int _entry(int index) =>
      index == notCovered || index >= count ? 0 : r.u16(base + 6 + 4 * index);
  int _exit(int index) => index == notCovered || index >= count
      ? 0
      : r.u16(base + 6 + 4 * index + 2);

  @override
  bool apply(ApplyContext c) {
    final buffer = c.buffer;
    final entry = _entry(coverage.get(buffer.cp[buffer.idx]));
    if (entry == 0 || !r.inRange(base + entry, 2)) return false;
    final it = c.iterInput;
    it.resetFast(buffer.idx);
    if (!it.prev()) {
      buffer.unsafeToConcatFromOutbuffer(it.unsafeFrom, buffer.idx + 1);
      return false;
    }
    final exit = _exit(coverage.get(buffer.cp[it.idx]));
    if (exit == 0 || !r.inRange(base + exit, 2)) {
      buffer.unsafeToConcatFromOutbuffer(it.idx, buffer.idx + 1);
      return false;
    }
    return _applyCursiveAttachment(c, base + exit, base + entry, it.idx);
  }

  bool _applyCursiveAttachment(
    ApplyContext c,
    int exitAnchor,
    int entryAnchor,
    int i,
  ) {
    final buffer = c.buffer;
    final j = buffer.idx;
    buffer.unsafeToBreak(i, j + 1);
    final (exitX, exitY) = getAnchor(c, r, exitAnchor);
    final (entryX, entryY) = getAnchor(c, r, entryAnchor);
    final b = buffer;
    int d;
    switch (c.direction) {
      case Direction.ltr:
        b.xAdvance[i] = satAdd(clampPos(roundf(exitX)), b.xOffset[i]);
        d = satAdd(clampPos(roundf(entryX)), b.xOffset[j]);
        b.xAdvance[j] = satSub(b.xAdvance[j], d);
        b.xOffset[j] = satSub(b.xOffset[j], d);
      case Direction.rtl:
        d = satAdd(clampPos(roundf(exitX)), b.xOffset[i]);
        b.xAdvance[i] = satSub(b.xAdvance[i], d);
        b.xOffset[i] = satSub(b.xOffset[i], d);
        b.xAdvance[j] = satAdd(clampPos(roundf(entryX)), b.xOffset[j]);
      case Direction.ttb:
        b.yAdvance[i] = satAdd(clampPos(roundf(exitY)), b.yOffset[i]);
        d = satAdd(clampPos(roundf(entryY)), b.yOffset[j]);
        b.yAdvance[j] = satSub(b.yAdvance[j], d);
        b.yOffset[j] = satSub(b.yOffset[j], d);
      case Direction.btt:
        d = satAdd(clampPos(roundf(exitY)), b.yOffset[i]);
        b.yAdvance[i] = satSub(b.yAdvance[i], d);
        b.yOffset[i] = satSub(b.yOffset[i], d);
        b.yAdvance[j] = clampPos(roundf(entryY));
    }
    var child = i;
    var parent = j;
    var xOffset = clampPos(roundf(f32(entryX - exitX)));
    var yOffset = clampPos(roundf(f32(entryY - exitY)));
    if ((c.lookupProps & LookupFlag.rightToLeft) == 0) {
      final k = child;
      child = parent;
      parent = k;
      xOffset = satSub(0, xOffset);
      yOffset = satSub(0, yOffset);
    }
    final horizontal = c.direction.isHorizontal;
    _reverseCursiveMinorOffset(b, child, horizontal, parent, 0);
    final chain = parent - child;
    if (chain.toSigned(16) != chain) {
      b.setAttachChain(child, 0);
      buffer.idx++;
      return true;
    }
    b.setAttachChain(child, chain);
    b.setAttachType(child, attachTypeCursive);
    buffer.scratchFlags |= ScratchFlags.hasGposAttachment;
    if (horizontal) {
      b.yOffset[child] = yOffset;
    } else {
      b.xOffset[child] = xOffset;
    }
    if (b.attachChain(parent) == -b.attachChain(child)) {
      b.setAttachChain(parent, 0);
      if (horizontal) {
        b.yOffset[parent] = 0;
      } else {
        b.xOffset[parent] = 0;
      }
    }
    buffer.idx++;
    return true;
  }
}

// ---------------------------------------------------------------------------
// Mark attachment

/// `resolve_cross_offset`.
int _resolveCrossOffset(Buffer b, int glyphPos, bool horizontal) {
  var offset = horizontal ? b.yOffset[glyphPos] : b.xOffset[glyphPos];
  for (
    var count = 1;
    count < b.len && (b.attachType(glyphPos) & attachTypeCursive) != 0;
    count++
  ) {
    final chain = b.attachChain(glyphPos);
    if (chain == 0) break;
    final parent = glyphPos + chain;
    if (parent < 0 || parent >= b.len) break;
    glyphPos = parent;
    offset = satAdd(
      offset,
      horizontal ? b.yOffset[glyphPos] : b.xOffset[glyphPos],
    );
  }
  return offset;
}

/// `apply_mark_attachment`.
bool _applyMarkAttachment(
  ApplyContext c,
  FontReader r,
  int markAnchor,
  int glyphAnchor,
  int glyphPos,
) {
  final b = c.buffer;
  b.unsafeToBreak(glyphPos, b.idx + 1);
  final (markX, markY) = getAnchor(c, r, markAnchor);
  final (baseX, baseY) = getAnchor(c, r, glyphAnchor);
  final horizontal = b.direction!.isHorizontal;
  final baseOffset = _resolveCrossOffset(b, glyphPos, horizontal);
  final i = b.idx;
  final chain = glyphPos - i;
  if (chain.toSigned(16) != chain) {
    b.setAttachChain(i, 0);
    b.idx++;
    return true;
  }
  b.setAttachChain(i, chain);
  b.setAttachType(i, attachTypeMark);
  b.xOffset[i] = clampPos(roundf(f32(baseX - markX)));
  b.yOffset[i] = clampPos(roundf(f32(baseY - markY)));
  if (horizontal) {
    b.yOffset[i] = satAdd(b.yOffset[i], baseOffset);
  } else {
    b.xOffset[i] = satAdd(b.xOffset[i], baseOffset);
  }
  b.scratchFlags |= ScratchFlags.hasGposAttachment;
  b.idx++;
  return true;
}

/// MarkArray at [markArray]; AnchorMatrix-like accessors.
final class MarkArrayTable {
  MarkArrayTable(this.r, this.o) : count = r.u16(o) {
    if (!r.inRange(o + 2, 4 * count)) throw FontFormatException('MarkArray');
  }
  final FontReader r;
  final int o;
  final int count;

  /// `MarkArray::apply`.
  bool apply(
    ApplyContext c,
    int markIndex,
    int glyphIndex,
    AnchorMatrixTable anchors,
    int classCount,
    int glyphPos,
  ) {
    var markClass = 0;
    var markAnchor = -1; // Null record: class 0, Null anchor.
    if (markIndex < count) {
      final rec = o + 2 + 4 * markIndex;
      markClass = r.u16(rec);
      final ma = r.u16(rec + 2);
      if (ma != 0) markAnchor = o + ma;
    }
    final glyphAnchor = anchors.getAnchor(glyphIndex, markClass, classCount);
    if (glyphAnchor == null) return false;
    return _applyMarkAttachment(c, r, markAnchor, glyphAnchor, glyphPos);
  }
}

final class AnchorMatrixTable {
  AnchorMatrixTable(FontReader this.r, this.o, int cols) : rows = r.u16(o) {
    if (!r!.inRange(o + 2, 2 * rows * cols)) {
      throw FontFormatException('AnchorMatrix');
    }
  }
  static final AnchorMatrixTable nullMatrix = AnchorMatrixTable._null();
  AnchorMatrixTable._null() : r = null, o = -1, rows = 0;
  final FontReader? r;
  final int o;
  final int rows;

  /// Returns the anchor offset, or null when not found.
  int? getAnchor(int row, int col, int cols) {
    final rr = r;
    if (rr == null || row >= rows || col >= cols) return null;
    final off = rr.u16(o + 2 + 2 * (row * cols + col));
    if (off == 0) return null;
    if (!rr.inRange(o + off, 6)) return null;
    return o + off;
  }
}

Subtable? _parseMarkBase(FontReader r, int o, bool markMark) {
  if (r.u16(o) != 1) return null;
  final markCov = Coverage.parse(r, o + r.u16(o + 2));
  final baseCov = Coverage.parse(r, o + r.u16(o + 4));
  final classCount = r.u16(o + 6);
  final ma = MarkArrayTable(r, o + r.u16(o + 8));
  final bao = r.u16(o + 10);
  final ba = bao == 0
      ? AnchorMatrixTable.nullMatrix
      : AnchorMatrixTable(r, o + bao, classCount);
  return markMark
      ? MarkMarkPos(markCov, baseCov, classCount, ma, ba)
      : MarkBasePos(markCov, baseCov, classCount, ma, ba);
}

/// `MarkBasePosFormat1::accept`.
bool _accept(Buffer b, int idx) =>
    !b.multiplied(idx) ||
    b.ligComp(idx) == 0 ||
    idx == 0 ||
    b.isMark(idx - 1) ||
    !b.multiplied(idx - 1) ||
    b.ligId(idx) != b.ligId(idx - 1) ||
    b.ligComp(idx) != b.ligComp(idx - 1) + 1;

/// `MarkLigPosFormat1::accept`: only the first of a MultipleSubst sequence,
/// which might have been ligated into a preceding ligature (in which case
/// the mark attaches to that ligature).
bool _acceptLig(Buffer b, int idx) => !b.multiplied(idx) || b.ligComp(idx) == 0;

/// Shared base-search loop of MarkBase/MarkLig. Returns false when
/// shaping must stop.
bool _findBase(
  ApplyContext c,
  Coverage baseCoverage, [
  bool Function(Buffer b, int idx) accept = _accept,
]) {
  final buffer = c.buffer;
  final it = c.iterInput;
  it.lookupProps = LookupFlag.ignoreMarks;
  if (c.lastBaseUntil > buffer.idx) {
    c.lastBaseUntil = 0;
    c.lastBase = -1;
  }
  var j = buffer.idx;
  for (; j > c.lastBaseUntil; j--) {
    var match = it.matchAt(j - 1);
    if (match == iterMatch) {
      if (!accept(buffer, j - 1) &&
          baseCoverage.get(buffer.cp[j - 1]) == notCovered) {
        match = iterSkip;
      }
    }
    if (match != iterSkip) {
      c.lastBase = match == iterMatch ? j - 1 : -1;
      break;
    }
  }
  buffer.maxOps -= buffer.idx - j;
  if (buffer.maxOps < 0) {
    buffer.successful = false;
    return false;
  }
  c.lastBaseUntil = buffer.idx;
  return true;
}

final class MarkBasePos extends Subtable {
  MarkBasePos(
    this.markCoverage,
    this.baseCoverage,
    this.classCount,
    this.markArray,
    this.baseArray,
  );
  final Coverage markCoverage;
  final Coverage baseCoverage;
  final int classCount;
  final MarkArrayTable markArray;
  final AnchorMatrixTable baseArray;

  @override
  Coverage get coverage => markCoverage;

  @override
  bool apply(ApplyContext c) {
    final buffer = c.buffer;
    final markIndex = markCoverage.get(buffer.cp[buffer.idx]);
    if (markIndex == notCovered) return false;
    if (!_findBase(c, baseCoverage)) return false;
    if (c.lastBase == -1) {
      buffer.unsafeToConcatFromOutbuffer(0, buffer.idx + 1);
      return false;
    }
    final idx = c.lastBase;
    final baseIndex = baseCoverage.get(buffer.cp[idx]);
    if (baseIndex == notCovered) {
      buffer.unsafeToConcatFromOutbuffer(idx, buffer.idx + 1);
      return false;
    }
    return markArray.apply(c, markIndex, baseIndex, baseArray, classCount, idx);
  }
}

Subtable? _parseMarkLig(FontReader r, int o) {
  if (r.u16(o) != 1) return null;
  final markCov = Coverage.parse(r, o + r.u16(o + 2));
  final ligCov = Coverage.parse(r, o + r.u16(o + 4));
  final classCount = r.u16(o + 6);
  final ma = MarkArrayTable(r, o + r.u16(o + 8));
  final lao = r.u16(o + 10);
  final attaches = <AnchorMatrixTable>[];
  if (lao != 0) {
    final la = o + lao;
    final n = r.u16(la);
    if (!r.inRange(la + 2, 2 * n)) throw FontFormatException('LigatureArray');
    for (var i = 0; i < n; i++) {
      final ao = r.u16(la + 2 + 2 * i);
      if (ao == 0) {
        attaches.add(AnchorMatrixTable.nullMatrix);
        continue;
      }
      try {
        attaches.add(AnchorMatrixTable(r, la + ao, classCount));
      } on FontFormatException {
        attaches.add(AnchorMatrixTable.nullMatrix);
      }
    }
  }
  return MarkLigPos(markCov, ligCov, classCount, ma, attaches);
}

final class MarkLigPos extends Subtable {
  MarkLigPos(
    this.markCoverage,
    this.ligatureCoverage,
    this.classCount,
    this.markArray,
    this.ligatureAttach,
  );
  final Coverage markCoverage;
  final Coverage ligatureCoverage;
  final int classCount;
  final MarkArrayTable markArray;
  final List<AnchorMatrixTable> ligatureAttach;

  @override
  Coverage get coverage => markCoverage;

  @override
  bool apply(ApplyContext c) {
    final buffer = c.buffer;
    final markIndex = markCoverage.get(buffer.cp[buffer.idx]);
    if (markIndex == notCovered) return false;
    if (!_findBase(c, ligatureCoverage, _acceptLig)) return false;
    if (c.lastBase == -1) {
      buffer.unsafeToConcatFromOutbuffer(0, buffer.idx + 1);
      return false;
    }
    final idx = c.lastBase;
    final ligIndex = ligatureCoverage.get(buffer.cp[idx]);
    if (ligIndex == notCovered) {
      buffer.unsafeToConcatFromOutbuffer(idx, buffer.idx + 1);
      return false;
    }
    final ligAttach = ligIndex < ligatureAttach.length
        ? ligatureAttach[ligIndex]
        : AnchorMatrixTable.nullMatrix;
    final compCount = ligAttach.rows;
    if (compCount == 0) {
      buffer.unsafeToConcatFromOutbuffer(idx, buffer.idx + 1);
      return false;
    }
    final ligId = buffer.ligId(idx);
    final markId = buffer.ligId(buffer.idx);
    final markComp = buffer.ligComp(buffer.idx);
    int compIndex;
    if (ligId != 0 && ligId == markId && markComp > 0) {
      compIndex = (compCount < markComp ? compCount : markComp) - 1;
    } else {
      compIndex = compCount - 1;
    }
    return markArray.apply(c, markIndex, compIndex, ligAttach, classCount, idx);
  }
}

final class MarkMarkPos extends Subtable {
  MarkMarkPos(
    this.mark1Coverage,
    this.mark2Coverage,
    this.classCount,
    this.mark1Array,
    this.mark2Array,
  );
  final Coverage mark1Coverage;
  final Coverage mark2Coverage;
  final int classCount;
  final MarkArrayTable mark1Array;
  final AnchorMatrixTable mark2Array;

  @override
  Coverage get coverage => mark1Coverage;

  @override
  bool apply(ApplyContext c) {
    final buffer = c.buffer;
    final mark1Index = mark1Coverage.get(buffer.cp[buffer.idx]);
    if (mark1Index == notCovered) return false;
    final it = c.iterInput;
    it.resetFast(buffer.idx);
    it.lookupProps = c.lookupProps & ~LookupFlag.ignoreFlags;
    if (!it.prev()) {
      buffer.unsafeToConcatFromOutbuffer(it.unsafeFrom, buffer.idx + 1);
      return false;
    }
    if (!buffer.isMark(it.idx)) {
      buffer.unsafeToConcatFromOutbuffer(it.idx, buffer.idx + 1);
      return false;
    }
    final j = it.idx;
    final id1 = buffer.ligId(buffer.idx);
    final id2 = buffer.ligId(j);
    final comp1 = buffer.ligComp(buffer.idx);
    final comp2 = buffer.ligComp(j);
    var good = false;
    if (id1 == id2) {
      if (id1 == 0 || comp1 == comp2) good = true;
    } else {
      if ((id1 > 0 && comp1 == 0) || (id2 > 0 && comp2 == 0)) good = true;
    }
    if (!good) {
      buffer.unsafeToConcatFromOutbuffer(it.idx, buffer.idx + 1);
      return false;
    }
    final mark2Index = mark2Coverage.get(buffer.cp[j]);
    if (mark2Index == notCovered) {
      buffer.unsafeToConcatFromOutbuffer(it.idx, buffer.idx + 1);
      return false;
    }
    return mark1Array.apply(
      c,
      mark1Index,
      mark2Index,
      mark2Array,
      classCount,
      j,
    );
  }
}

// ---------------------------------------------------------------------------
// position_start / position_finish_offsets

/// `GPOS::position_start`.
void gposPositionStart(Buffer buffer) {
  for (var i = 0; i < buffer.len; i++) {
    buffer.posVar[i] = 0;
  }
}

void _propagateAttachmentOffsets(
  Buffer b,
  int i,
  bool horizontal,
  bool forward,
  int nestingLevel,
) {
  final chain = b.attachChain(i);
  final type = b.attachType(i);
  b.setAttachChain(i, 0);
  final j = i + chain;
  if (j < 0 || j >= b.len) return;
  if (nestingLevel == 0) return;
  if (b.attachChain(j) != 0) {
    _propagateAttachmentOffsets(b, j, horizontal, forward, nestingLevel - 1);
  }
  if ((type & attachTypeCursive) != 0) {
    if (horizontal) {
      b.yOffset[i] = satAdd(b.yOffset[i], b.yOffset[j]);
    } else {
      b.xOffset[i] = satAdd(b.xOffset[i], b.xOffset[j]);
    }
  } else {
    if (horizontal) {
      b.xOffset[i] = satAdd(b.xOffset[i], b.xOffset[j]);
    } else {
      b.yOffset[i] = satAdd(b.yOffset[i], b.yOffset[j]);
    }
    b.maxOps -= j < i ? i - j : j - i;
    if (b.maxOps < 0) {
      b.successful = false;
      return;
    }
    if (j < i) {
      if (forward) {
        for (var k = j; k < i; k++) {
          b.xOffset[i] = satSub(b.xOffset[i], b.xAdvance[k]);
          b.yOffset[i] = satSub(b.yOffset[i], b.yAdvance[k]);
        }
      } else {
        for (var k = j + 1; k < i + 1; k++) {
          b.xOffset[i] = satAdd(b.xOffset[i], b.xAdvance[k]);
          b.yOffset[i] = satAdd(b.yOffset[i], b.yAdvance[k]);
        }
      }
    } else {
      if (forward) {
        for (var k = i; k < j; k++) {
          b.xOffset[i] = satAdd(b.xOffset[i], b.xAdvance[k]);
          b.yOffset[i] = satAdd(b.yOffset[i], b.yAdvance[k]);
        }
      } else {
        for (var k = i + 1; k < j + 1; k++) {
          b.xOffset[i] = satSub(b.xOffset[i], b.xAdvance[k]);
          b.yOffset[i] = satSub(b.yOffset[i], b.yAdvance[k]);
        }
      }
    }
  }
}

/// `GPOS::position_finish_offsets`.
void gposPositionFinishOffsets(FontInstance font, Buffer buffer) {
  final len = buffer.len;
  final direction = buffer.direction!;
  if ((buffer.scratchFlags & ScratchFlags.hasGposAttachment) != 0) {
    final horizontal = direction.isHorizontal;
    final forward = direction.isForward;
    if (forward) {
      for (var i = 0; i < len && buffer.successful; i++) {
        if (buffer.attachChain(i) != 0) {
          _propagateAttachmentOffsets(
            buffer,
            i,
            horizontal,
            forward,
            Buffer.maxNestingLevel,
          );
        }
      }
    } else {
      for (var i = len - 1; i >= 0 && buffer.successful; i--) {
        if (buffer.attachChain(i) != 0) {
          _propagateAttachmentOffsets(
            buffer,
            i,
            horizontal,
            forward,
            Buffer.maxNestingLevel,
          );
        }
      }
    }
  }
}
