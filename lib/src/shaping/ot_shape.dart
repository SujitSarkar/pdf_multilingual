// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
// Ported from HarfBuzz 15.2.0 (hb-ot-shape.cc, hb-ot-layout.cc, hb-kern.hh, hb-aat-layout-kerx-table.hh, hb-ot-kern-table.hh), Old MIT License; see THIRD_PARTY_NOTICES.md.

import '../opentype/layout.dart' show LookupFlag;
import 'buffer.dart';
import 'fallback.dart';
import 'font_instance.dart';
import 'gpos.dart';
import 'gsubgpos.dart';
import 'normalize.dart';
import 'ot_tag.dart';
import 'plan.dart';
import 'shapers/shaper.dart';
import 'types.dart';
import 'unicode_funcs.dart' as uf;

bool _isRegionalIndicator(int u) => u >= 0x1F1E6 && u <= 0x1F1FF;

/// `hb_set_unicode_props`.
void _setUnicodeProps(Buffer buffer, int globalMask) {
  final count = buffer.len;
  for (var i = 0; i < count; i++) {
    buffer.mask[i] = globalMask;
    uf.setUnicodeProps(buffer, i);
    final u = buffer.cp[i];
    if (u < 0x80) continue;
    final gc = buffer.generalCategory(i);
    if (gc == Gc.lowercaseLetter ||
        gc == Gc.uppercaseLetter ||
        gc == Gc.titlecaseLetter ||
        gc == Gc.otherLetter ||
        gc == Gc.spaceSeparator) {
      continue;
    }
    if (gc == Gc.modifierSymbol && u >= 0x1F3FB && u <= 0x1F3FF) {
      buffer.setContinuation(i);
    } else if (i != 0 && _isRegionalIndicator(u)) {
      if (_isRegionalIndicator(buffer.cp[i - 1]) &&
          !buffer.isContinuation(i - 1)) {
        buffer.setContinuation(i);
      }
    } else if (buffer.isZwj(i)) {
      buffer.setContinuation(i);
      if (i + 1 < count && uf.isExtendedPictographic(buffer.cp[i + 1])) {
        i++;
        buffer.mask[i] = globalMask;
        uf.setUnicodeProps(buffer, i);
        buffer.setContinuation(i);
      }
    } else if ((u >= 0xFF9E && u <= 0xFF9F) || (u >= 0xE0020 && u <= 0xE007F)) {
      buffer.setContinuation(i);
    } else if (u == 0x2044) {
      buffer.scratchFlags |= ScratchFlags.hasFractionSlash;
    }
  }
}

/// `hb_insert_dotted_circle`.
void _insertDottedCircle(Buffer buffer, FontInstance font) {
  if ((buffer.flags & BufferFlags.doNotInsertDottedCircle) != 0) return;
  if ((buffer.flags & BufferFlags.bot) == 0 ||
      buffer.context0.isNotEmpty ||
      !buffer.isUnicodeMark(0)) {
    return;
  }
  if (!font.hasGlyph(0x25CC)) return;
  final props = uf.computeUnicodeProps(buffer, 0x25CC);
  buffer.clearOutput();
  buffer.idx = 0;
  buffer.outputInfo(0x25CC, buffer.mask[0], buffer.cluster[0], 0, props);
  buffer.sync();
}

/// `hb_form_clusters`.
void _formClusters(Buffer buffer) {
  if ((buffer.scratchFlags & ScratchFlags.hasContinuations) == 0) return;
  var start = 0;
  final count = buffer.len;
  while (start < count) {
    final end = buffer.graphemeEnd(start);
    buffer.mergeGraphemeClusters(start, end);
    start = end;
  }
}

/// `hb_ensure_native_direction`.
void _ensureNativeDirection(Buffer buffer) {
  final direction = buffer.direction!;
  final rtl = scriptIsRtl(buffer.script);
  Direction? horizDir = rtl == null
      ? null
      : (rtl ? Direction.rtl : Direction.ltr);
  if (horizDir == Direction.rtl && direction == Direction.ltr) {
    var foundNumber = false, foundLetter = false, foundRi = false;
    for (var i = 0; i < buffer.len; i++) {
      final gc = buffer.generalCategory(i);
      if (gc == Gc.lowercaseLetter ||
          gc == Gc.modifierLetter ||
          gc == Gc.otherLetter ||
          gc == Gc.titlecaseLetter ||
          gc == Gc.uppercaseLetter) {
        foundLetter = true;
        break;
      } else if (gc == Gc.decimalNumber) {
        foundNumber = true;
      } else if (_isRegionalIndicator(buffer.cp[i])) {
        foundRi = true;
      }
    }
    if ((foundNumber || foundRi) && !foundLetter) horizDir = Direction.ltr;
  }
  if ((direction.isHorizontal && horizDir != null && direction != horizDir) ||
      (direction.isVertical && direction != Direction.ttb)) {
    buffer.reverseGroups(
      (a, b) => buffer.isContinuation(b),
      buffer.clusterLevel == ClusterLevel.monotoneCharacters,
    );
    buffer.direction = direction.reverse;
  }
}

final class _Context {
  _Context(this.plan, this.font, this.buffer, this.userFeatures)
    : targetDirection = buffer.direction!;
  final ShapePlan plan;
  final FontInstance font;
  final Buffer buffer;
  final List<Feature> userFeatures;
  final Direction targetDirection;
}

void _rotateChars(_Context c) {
  final buffer = c.buffer;
  final count = buffer.len;
  if (c.targetDirection.isBackward) {
    final rtlmMask = c.plan.rtlmMask;
    for (var i = 0; i < count; i++) {
      final u = buffer.cp[i];
      final m = uf.mirroring(u);
      if (m != u && c.font.hasGlyph(m)) {
        buffer.cp[i] = m;
      } else {
        buffer.mask[i] |= rtlmMask;
      }
    }
  }
  if (c.targetDirection.isVertical && !c.plan.hasVert) {
    for (var i = 0; i < count; i++) {
      final u = buffer.cp[i];
      final v = uf.verticalCharFor(u);
      if (v != u && c.font.hasGlyph(v)) buffer.cp[i] = v;
    }
  }
}

void _setupMasksFraction(_Context c) {
  final buffer = c.buffer;
  final plan = c.plan;
  if ((buffer.scratchFlags & ScratchFlags.hasFractionSlash) == 0 ||
      !plan.hasFrac) {
    return;
  }
  int preMask, postMask;
  if (buffer.direction!.isForward) {
    preMask = plan.numrMask | plan.fracMask;
    postMask = plan.fracMask | plan.dnomMask;
  } else {
    preMask = plan.fracMask | plan.dnomMask;
    postMask = plan.numrMask | plan.fracMask;
  }
  final count = buffer.len;
  for (var i = 0; i < count; i++) {
    if (buffer.cp[i] != 0x2044) continue;
    var start = i, end = i + 1;
    while (start > 0 && buffer.generalCategory(start - 1) == Gc.decimalNumber) {
      start--;
    }
    while (end < count && buffer.generalCategory(end) == Gc.decimalNumber) {
      end++;
    }
    if (start == i || end == i + 1) {
      if (start == i) buffer.unsafeToConcat(start, start + 1);
      if (end == i + 1) buffer.unsafeToConcat(end - 1, end);
      continue;
    }
    buffer.unsafeToBreak(start, end);
    for (var j = start; j < i; j++) {
      buffer.mask[j] |= preMask;
    }
    buffer.mask[i] |= plan.fracMask;
    for (var j = i + 1; j < end; j++) {
      buffer.mask[j] |= postMask;
    }
    i = end - 1;
  }
}

void _setupMasks(_Context c) {
  final map = c.plan.map;
  final buffer = c.buffer;
  _setupMasksFraction(c);
  final sm = c.plan.shaper.setupMasks;
  if (sm != null) sm(c.plan, buffer, c.font);
  for (final f in c.userFeatures) {
    if (!f.isGlobal) {
      final shift = map.getShift(f.tag);
      final mask = map.getMask(f.tag);
      if (!map.isGlobal(f.tag)) {
        buffer.setMasks((f.value << shift) & 0xFFFFFFFF, mask, f.start, f.end);
      }
    }
  }
}

void _zeroWidthDefaultIgnorables(Buffer buffer) {
  if ((buffer.scratchFlags & ScratchFlags.hasDefaultIgnorables) == 0 ||
      (buffer.flags & BufferFlags.preserveDefaultIgnorables) != 0 ||
      (buffer.flags & BufferFlags.removeDefaultIgnorables) != 0) {
    return;
  }
  final horizontal = buffer.direction!.isHorizontal;
  for (var i = 0; i < buffer.len; i++) {
    if (buffer.isDefaultIgnorable(i)) {
      buffer.xAdvance[i] = 0;
      buffer.yAdvance[i] = 0;
      if (horizontal) {
        buffer.xOffset[i] = 0;
      } else {
        buffer.yOffset[i] = 0;
      }
    }
  }
}

void _dealWithVariationSelectors(Buffer buffer) {
  if ((buffer.scratchFlags & ScratchFlags.hasVariationSelectorFallback) == 0 ||
      buffer.notFoundVariationSelector == 0xFFFFFFFF) {
    return;
  }
  for (var i = 0; i < buffer.len; i++) {
    if (buffer.isVariationSelector(i)) {
      buffer.cp[i] = buffer.notFoundVariationSelector;
      buffer.xAdvance[i] = 0;
      buffer.yAdvance[i] = 0;
      buffer.xOffset[i] = 0;
      buffer.yOffset[i] = 0;
      buffer.setVariationSelector(i, false);
    }
  }
}

void _hideDefaultIgnorables(Buffer buffer, FontInstance font) {
  if ((buffer.scratchFlags & ScratchFlags.hasDefaultIgnorables) == 0 ||
      (buffer.flags & BufferFlags.preserveDefaultIgnorables) != 0) {
    return;
  }
  var invisible = buffer.invisible;
  var ok = invisible != 0;
  if (!ok) {
    final g = font.nominalGlyph(0x20);
    if (g != null) {
      invisible = g;
      ok = true;
    }
  }
  if ((buffer.flags & BufferFlags.removeDefaultIgnorables) == 0 && ok) {
    for (var i = 0; i < buffer.len; i++) {
      if (buffer.isDefaultIgnorable(i)) buffer.cp[i] = invisible;
    }
  } else {
    buffer.deleteGlyphsInplace(buffer.isDefaultIgnorable);
  }
}

void _mapGlyphsFast(Buffer buffer) {
  for (var i = 0; i < buffer.len; i++) {
    buffer.cp[i] = buffer.var1[i];
  }
}

void _synthesizeGlyphClasses(Buffer buffer) {
  for (var i = 0; i < buffer.len; i++) {
    final klass =
        (buffer.generalCategory(i) != Gc.nonSpacingMark ||
            buffer.isDefaultIgnorable(i))
        ? GlyphProps.baseGlyph
        : GlyphProps.mark;
    buffer.setGlyphProps(i, klass);
  }
}

/// `_hb_ot_layout_set_glyph_props` (`hb_ot_layout_substitute_start`).
void _substituteStart(FontInstance font, Buffer buffer) {
  final gdef = font.face.gdef;
  for (var i = 0; i < buffer.len; i++) {
    buffer.var1[i] = gdef.glyphProps(buffer.cp[i]) & 0xFFFF;
  }
}

void _substituteDefault(_Context c) {
  final buffer = c.buffer;
  _rotateChars(c);
  otShapeNormalize(c.plan, buffer, c.font);
  _setupMasks(c);
  if (c.plan.fallbackMarkPositioning) {
    fallbackMarkPositionRecategorizeMarks(c.plan, c.font, buffer);
  }
  _mapGlyphsFast(buffer);
}

void _substitutePre(_Context c) {
  _substituteDefault(c);
  _substituteStart(c.font, c.buffer);
  if (c.plan.fallbackGlyphClasses) _synthesizeGlyphClasses(c.buffer);
  applyMap(c.plan.map, 0, c.plan, c.font, c.buffer);
}

void _substitutePost(_Context c) {
  _dealWithVariationSelectors(c.buffer);
  _hideDefaultIgnorables(c.buffer, c.font);
  final pp = c.plan.shaper.postprocessGlyphs;
  if (pp != null) pp(c.plan, c.buffer, c.font);
}

void _zeroMarkWidthsByGdef(Buffer buffer, bool adjustOffsets) {
  for (var i = 0; i < buffer.len; i++) {
    if (buffer.isMark(i)) {
      if (adjustOffsets) {
        buffer.xOffset[i] = satSub(buffer.xOffset[i], buffer.xAdvance[i]);
        buffer.yOffset[i] = satSub(buffer.yOffset[i], buffer.yAdvance[i]);
      }
      buffer.xAdvance[i] = 0;
      buffer.yAdvance[i] = 0;
    }
  }
}

void _positionDefault(_Context c) {
  final buffer = c.buffer;
  final font = c.font;
  final count = buffer.len;
  if (buffer.direction!.isHorizontal) {
    for (var i = 0; i < count; i++) {
      buffer.xAdvance[i] = font.hAdvance(buffer.cp[i]);
    }
  } else {
    for (var i = 0; i < count; i++) {
      buffer.yAdvance[i] = font.vAdvance(buffer.cp[i]);
    }
    for (var i = 0; i < count; i++) {
      final (x, y) = font.vOrigin(buffer.cp[i]);
      buffer.xOffset[i] = satSub(buffer.xOffset[i], x);
      buffer.yOffset[i] = satSub(buffer.yOffset[i], y);
    }
  }
  if ((buffer.scratchFlags & ScratchFlags.hasSpaceFallback) != 0) {
    fallbackSpaces(c.plan, font, buffer);
  }
}

void _planPosition(ShapePlan plan, FontInstance font, Buffer buffer) {
  if (plan.applyGpos) applyMap(plan.map, 1, plan, font, buffer);
  if (plan.applyKern) {
    _otLayoutKern(plan, font, buffer);
  } else if (plan.applyFallbackKern) {
    fallbackKern(plan, font, buffer);
  }
}

void _positionPlan(_Context c) {
  final buffer = c.buffer;
  final plan = c.plan;
  final adjust =
      plan.adjustMarkPositioningWhenZeroing && buffer.direction!.isForward;
  gposPositionStart(buffer);
  if (plan.zeroMarks &&
      plan.shaper.zeroWidthMarks == ZeroWidthMarks.byGdefEarly) {
    _zeroMarkWidthsByGdef(buffer, adjust);
  }
  _planPosition(plan, c.font, buffer);
  if (plan.zeroMarks &&
      plan.shaper.zeroWidthMarks == ZeroWidthMarks.byGdefLate) {
    _zeroMarkWidthsByGdef(buffer, adjust);
  }
  _zeroWidthDefaultIgnorables(buffer);
  gposPositionFinishOffsets(c.font, buffer);
  if (plan.fallbackMarkPositioning) {
    fallbackMarkPosition(plan, c.font, buffer, adjust);
  }
}

void _position(_Context c) {
  c.buffer.clearPositions();
  _positionDefault(c);
  _positionPlan(c);
  if (c.buffer.direction!.isBackward) c.buffer.reverse();
}

void _propagateFlags(Buffer buffer) {
  var andMask = GlyphFlags.defined;
  if ((buffer.flags & BufferFlags.produceUnsafeToConcat) == 0) {
    andMask &= ~GlyphFlags.unsafeToConcat;
  }
  final count = buffer.len;
  final tatweel = (buffer.flags & BufferFlags.produceSafeToInsertTatweel) != 0;
  var start = 0;
  while (start < count) {
    final end = buffer.clusterEnd(start);
    if (!tatweel && end - start == 1) {
      buffer.mask[start] &= andMask;
      start = end;
      continue;
    }
    var m = 0;
    for (var i = start; i < end; i++) {
      m |= buffer.mask[i];
    }
    if (tatweel) {
      if ((m & GlyphFlags.unsafeToBreak) != 0) {
        m &= ~GlyphFlags.safeToInsertTatweel;
      }
      if ((m & GlyphFlags.safeToInsertTatweel) != 0) {
        m |= GlyphFlags.unsafeToBreak | GlyphFlags.unsafeToConcat;
      }
    }
    m &= andMask;
    for (var i = start; i < end; i++) {
      buffer.mask[i] = m;
    }
    start = end;
  }
}

/// `hb_ot_shape_internal`: shapes [buffer] (Unicode in, glyphs out).
void otShapeInternal(
  ShapePlan plan,
  FontInstance font,
  Buffer buffer,
  List<Feature> features,
) {
  final c = _Context(plan, font, buffer, features);
  _setUnicodeProps(buffer, plan.map.globalMask);
  _insertDottedCircle(buffer, font);
  _formClusters(buffer);
  _ensureNativeDirection(buffer);
  final pre = plan.shaper.preprocessText;
  if (pre != null) pre(plan, buffer, font);
  _substitutePre(c);
  _position(c);
  _substitutePost(c);
  _propagateFlags(buffer);
  buffer.direction = c.targetDirection;
}

// ---------------------------------------------------------------------------
// Legacy 'kern' table (hb_ot_layout_kern via KerxTable::apply).

void _otLayoutKern(ShapePlan plan, FontInstance font, Buffer buffer) {
  final kern = font.face.kern;
  buffer.unsafeToConcat();
  var seenCrossStream = false;
  var reversed = false;
  final direction = buffer.direction!;
  ApplyContext? ctx;
  for (final st in kern.subtables) {
    if (plan.applyGpos && (st.format == 1 || st.crossStream)) continue;
    if (st.variation) continue;
    if (direction.isHorizontal != st.horizontal) continue;
    final reverse = direction.isBackward;
    if (!seenCrossStream && st.crossStream) {
      seenCrossStream = true;
      for (var i = 0; i < buffer.len; i++) {
        buffer.setAttachType(i, attachTypeCursive);
        buffer.setAttachChain(i, direction.isForward ? -1 : 1);
      }
    }
    if (reverse != reversed) {
      buffer.reverse();
      reversed = !reversed;
    }
    if (st.format == 0 || st.format == 2 || st.format == 3) {
      if (plan.requestedKerning) {
        ctx ??= ApplyContext(1, font, buffer, font.face.gpos);
        _kernMachine(ctx, plan.kernMask, st.crossStream, st.kerning);
      }
    }
    if (!buffer.successful) break;
  }
  if (reversed) buffer.reverse();
  if (seenCrossStream &&
      (buffer.scratchFlags & ScratchFlags.hasGposAttachment) != 0) {
    buffer.unsafeToBreak();
  }
}

/// `hb_kern_machine_t::kern`.
void _kernMachine(
  ApplyContext c,
  int kernMask,
  bool crossStream,
  int Function(int left, int right) getKerning,
) {
  final buffer = c.buffer;
  final font = c.font;
  buffer.unsafeToConcat();
  c.setLookupMask(kernMask);
  c.setLookupProps(LookupFlag.ignoreMarks);
  final it = c.iterInput;
  final horizontal = buffer.direction!.isHorizontal;
  final count = buffer.len;
  var idx = 0;
  while (idx < count) {
    if ((buffer.mask[idx] & kernMask) == 0) {
      idx++;
      continue;
    }
    final i = idx;
    var j = i + 1;
    if (j == count ||
        (buffer.mask[j] & kernMask) == 0 ||
        buffer.isMark(j) ||
        buffer.isDefaultIgnorable(j)) {
      it.resetFast(i);
      if (!it.next()) {
        idx = it.unsafeTo;
        continue;
      }
      j = it.idx;
    }
    var kern = getKerning(buffer.cp[i], buffer.cp[j]);
    if (kern != 0) {
      if (crossStream && kern == -0x8000) {
        buffer.setAttachType(j, 0);
        buffer.setAttachChain(j, 0);
        if (horizontal) {
          buffer.yOffset[j] = 0;
        } else {
          buffer.xOffset[j] = 0;
        }
      } else if (horizontal) {
        if (crossStream) {
          kern = font.emScaleY(kern);
          buffer.yOffset[j] = kern;
          buffer.scratchFlags |= ScratchFlags.hasGposAttachment;
        } else {
          kern = font.emScaleX(kern);
          final kern1 = kern >> 1;
          final kern2 = kern - kern1;
          buffer.xAdvance[i] = satAdd(buffer.xAdvance[i], kern1);
          buffer.xAdvance[j] = satAdd(buffer.xAdvance[j], kern2);
          buffer.xOffset[j] = satAdd(buffer.xOffset[j], kern2);
        }
      } else {
        if (crossStream) {
          kern = font.emScaleX(kern);
          buffer.xOffset[j] = kern;
          buffer.scratchFlags |= ScratchFlags.hasGposAttachment;
        } else {
          kern = font.emScaleY(kern);
          final kern1 = kern >> 1;
          final kern2 = kern - kern1;
          buffer.yAdvance[i] = satAdd(buffer.yAdvance[i], kern1);
          buffer.yAdvance[j] = satAdd(buffer.yAdvance[j], kern2);
          buffer.yOffset[j] = satAdd(buffer.yOffset[j], kern2);
        }
      }
      buffer.unsafeToBreak(i, j + 1);
    }
    idx = j;
  }
}
