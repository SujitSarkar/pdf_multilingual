// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
// Ported from HarfBuzz 15.2.0 (hb-ot-shape-fallback.cc), Old MIT License; see THIRD_PARTY_NOTICES.md.

import '../opentype/font.dart' show GlyphExtents;
import 'buffer.dart';
import 'font_instance.dart';
import 'ot_tag.dart';
import 'plan.dart';
import 'types.dart';
import 'unicode_funcs.dart';

// hb_unicode_combining_class_t values used here.
const int _attachedBelowLeft = 200;
const int _attachedBelow = 202;
const int _attachedAbove = 214;
const int _attachedAboveRight = 216;
const int _belowLeft = 218;
const int _below = 220;
const int _belowRight = 222;
const int _aboveLeft = 228;
const int _above = 230;
const int _aboveRight = 232;
const int _doubleBelow = 233;
const int _doubleAbove = 234;

int _recategorizeCombiningClass(int u, int klass) {
  if (klass >= 200) return klass;
  if ((u & ~0xFF) == 0x0E00) {
    if (klass == 0) {
      switch (u) {
        case 0x0E31:
        case 0x0E34:
        case 0x0E35:
        case 0x0E36:
        case 0x0E37:
        case 0x0E47:
        case 0x0E4C:
        case 0x0E4D:
        case 0x0E4E:
          klass = _aboveRight;
        case 0x0EB1:
        case 0x0EB4:
        case 0x0EB5:
        case 0x0EB6:
        case 0x0EB7:
        case 0x0EBB:
        case 0x0ECC:
        case 0x0ECD:
          klass = _above;
        case 0x0EBC:
          klass = _below;
      }
    } else {
      if (u == 0x0E3A) klass = _belowRight;
    }
  }
  switch (klass) {
    // Hebrew
    case 22: // CCC10
    case 15: // CCC11
    case 16: // CCC12
    case 17: // CCC13
    case 23: // CCC14
    case 18: // CCC15
    case 19: // CCC16
    case 20: // CCC17
    case 21: // CCC18
    case 24: // CCC20
    case 25: // CCC22
      return _below;
    case 13: // CCC23
      return _attachedAbove;
    case 10: // CCC24
      return _aboveRight;
    case 11: // CCC25
    case 14: // CCC19
      return _aboveLeft;
    case 26: // CCC26
      return _above;
    case 12: // CCC21
      break;
    // Arabic and Syriac
    case 28: // CCC27
    case 29: // CCC28
    case 31: // CCC30
    case 32: // CCC31
    case 27: // CCC33
    case 34: // CCC34
    case 35: // CCC35
    case 36: // CCC36
      return _above;
    case 30: // CCC29
    case 33: // CCC32
      return _below;
    // Thai
    case 3: // CCC103
      return _belowRight;
    case 107: // CCC107
      return _aboveRight;
    // Lao
    case 118:
      return _below;
    case 122:
      return _above;
    // Tibetan
    case 129:
      return _below;
    case 132: // CCC130
      return _above;
    case 131: // CCC132
      return _below;
  }
  return klass;
}

/// `_hb_ot_shape_fallback_mark_position_recategorize_marks`.
void fallbackMarkPositionRecategorizeMarks(
  ShapePlan plan,
  FontInstance font,
  Buffer buffer,
) {
  for (var i = 0; i < buffer.len; i++) {
    if (buffer.generalCategory(i) == Gc.nonSpacingMark) {
      var cc = buffer.modifiedCombiningClass(i);
      cc = _recategorizeCombiningClass(buffer.cp[i], cc);
      buffer.setModifiedCombiningClass(i, cc);
    }
  }
}

void _zeroMarkAdvances(Buffer buffer, int start, int end, bool adjust) {
  for (var i = start; i < end; i++) {
    if (buffer.generalCategory(i) == Gc.nonSpacingMark) {
      if (adjust) {
        buffer.xOffset[i] = satSub(buffer.xOffset[i], buffer.xAdvance[i]);
        buffer.yOffset[i] = satSub(buffer.yOffset[i], buffer.yAdvance[i]);
      }
      buffer.xAdvance[i] = 0;
      buffer.yAdvance[i] = 0;
    }
  }
}

int _cdiv(int a, int b) => (a / b).truncate();

void _positionMark(
  ShapePlan plan,
  FontInstance font,
  Buffer buffer,
  GlyphExtents base,
  int i,
  int cc,
) {
  final mark = font.extents(buffer.cp[i]);
  if (mark == null) return;
  final yGap = _cdiv(font.yScale, 16);
  buffer.xOffset[i] = 0;
  buffer.yOffset[i] = 0;

  // X positioning.
  var done = false;
  if (cc == _doubleBelow || cc == _doubleAbove) {
    if (buffer.direction == Direction.ltr) {
      buffer.xOffset[i] = clampPos(
        base.xBearing + base.width - _cdiv(mark.width, 2) - mark.xBearing,
      );
      done = true;
    } else if (buffer.direction == Direction.rtl) {
      buffer.xOffset[i] = clampPos(
        base.xBearing - _cdiv(mark.width, 2) - mark.xBearing,
      );
      done = true;
    }
  }
  if (!done) {
    switch (cc) {
      case _attachedBelowLeft:
      case _belowLeft:
      case _aboveLeft:
        buffer.xOffset[i] = satSub(base.xBearing, mark.xBearing);
      case _attachedAboveRight:
      case _belowRight:
      case _aboveRight:
        buffer.xOffset[i] = clampPos(
          base.xBearing + base.width - mark.width - mark.xBearing,
        );
      default:
        buffer.xOffset[i] = clampPos(
          base.xBearing + _cdiv(base.width - mark.width, 2) - mark.xBearing,
        );
    }
  }

  // Y positioning.
  switch (cc) {
    case _doubleBelow:
    case _belowLeft:
    case _below:
    case _belowRight:
    case _attachedBelowLeft:
    case _attachedBelow:
      if (cc != _attachedBelowLeft && cc != _attachedBelow) {
        base.height = satSub(base.height, yGap);
      }
      buffer.yOffset[i] = clampPos(base.yBearing + base.height - mark.yBearing);
      if ((yGap > 0) == (buffer.yOffset[i] > 0)) {
        base.height = satSub(base.height, buffer.yOffset[i]);
        buffer.yOffset[i] = 0;
      }
      base.height = satAdd(base.height, mark.height);
    case _doubleAbove:
    case _aboveLeft:
    case _above:
    case _aboveRight:
    case _attachedAbove:
    case _attachedAboveRight:
      if (cc != _attachedAbove && cc != _attachedAboveRight) {
        base.yBearing = satAdd(base.yBearing, yGap);
        base.height = satSub(base.height, yGap);
      }
      buffer.yOffset[i] = clampPos(base.yBearing - mark.yBearing - mark.height);
      if ((yGap > 0) != (buffer.yOffset[i] > 0)) {
        final correction = -_cdiv(buffer.yOffset[i], 2);
        base.yBearing = satAdd(base.yBearing, correction);
        base.height = satSub(base.height, correction);
        buffer.yOffset[i] = satAdd(buffer.yOffset[i], correction);
      }
      base.yBearing = satSub(base.yBearing, mark.height);
      base.height = satAdd(base.height, mark.height);
  }
}

GlyphExtents _copy(GlyphExtents e) =>
    GlyphExtents(e.xBearing, e.yBearing, e.width, e.height);

void _positionAroundBase(
  ShapePlan plan,
  FontInstance font,
  Buffer buffer,
  int base,
  int end,
  bool adjust,
) {
  Direction? horizDir;
  buffer.unsafeToBreak(base, end);
  final be = font.extents(buffer.cp[base]);
  if (be == null) {
    _zeroMarkAdvances(buffer, base + 1, end, adjust);
    return;
  }
  final baseExtents = _copy(be);
  baseExtents.yBearing = satAdd(baseExtents.yBearing, buffer.yOffset[base]);
  baseExtents.xBearing = buffer.xOffset[base];
  baseExtents.width = font.hAdvance(buffer.cp[base]);

  final ligId = buffer.ligId(base);
  final numLigComponents = buffer.ligNumComps(base);

  var xOffset = 0, yOffset = 0;
  final forward = buffer.direction!.isForward;
  if (forward) {
    xOffset = clampPos(-buffer.xAdvance[base]);
    yOffset = clampPos(-buffer.yAdvance[base]);
  }

  var componentExtents = _copy(baseExtents);
  var lastLigComponent = -1;
  var lastCombiningClass = 255;
  var clusterExtents = _copy(baseExtents);
  for (var i = base + 1; i < end; i++) {
    if (buffer.modifiedCombiningClass(i) != 0) {
      if (numLigComponents > 1) {
        final thisLigId = buffer.ligId(i);
        var thisLigComponent = buffer.ligComp(i) - 1;
        if (ligId == 0 ||
            ligId != thisLigId ||
            thisLigComponent >= numLigComponents) {
          thisLigComponent = numLigComponents - 1;
        }
        if (lastLigComponent != thisLigComponent) {
          lastLigComponent = thisLigComponent;
          lastCombiningClass = 255;
          componentExtents = _copy(baseExtents);
          if (horizDir == null) {
            if (plan.direction.isHorizontal) {
              horizDir = plan.direction;
            } else {
              final rtl = scriptIsRtl(plan.script);
              horizDir = rtl == null
                  ? null
                  : (rtl ? Direction.rtl : Direction.ltr);
            }
          }
          if (horizDir == Direction.ltr) {
            componentExtents.xBearing = clampPos(
              componentExtents.xBearing +
                  _cdiv(
                    thisLigComponent * componentExtents.width,
                    numLigComponents,
                  ),
            );
          } else {
            componentExtents.xBearing = clampPos(
              componentExtents.xBearing +
                  _cdiv(
                    (numLigComponents - 1 - thisLigComponent) *
                        componentExtents.width,
                    numLigComponents,
                  ),
            );
          }
          componentExtents.width = _cdiv(
            componentExtents.width,
            numLigComponents,
          );
        }
      }
      final thisCombiningClass = buffer.modifiedCombiningClass(i);
      if (lastCombiningClass != thisCombiningClass) {
        lastCombiningClass = thisCombiningClass;
        clusterExtents = _copy(componentExtents);
      }
      _positionMark(plan, font, buffer, clusterExtents, i, thisCombiningClass);
      buffer.xAdvance[i] = 0;
      buffer.yAdvance[i] = 0;
      buffer.xOffset[i] = satAdd(buffer.xOffset[i], xOffset);
      buffer.yOffset[i] = satAdd(buffer.yOffset[i], yOffset);
    } else {
      if (forward) {
        xOffset = satSub(xOffset, buffer.xAdvance[i]);
        yOffset = satSub(yOffset, buffer.yAdvance[i]);
      } else {
        xOffset = satAdd(xOffset, buffer.xAdvance[i]);
        yOffset = satAdd(yOffset, buffer.yAdvance[i]);
      }
    }
  }
}

void _positionCluster(
  ShapePlan plan,
  FontInstance font,
  Buffer buffer,
  int start,
  int end,
  bool adjust,
) {
  if (end - start < 2) return;
  for (var i = start; i < end; i++) {
    if (!buffer.isUnicodeMark(i)) {
      var j = i + 1;
      for (; j < end; j++) {
        if (buffer.isHidden(j) || buffer.isDefaultIgnorable(j)) continue;
        if (!buffer.isUnicodeMark(j)) break;
      }
      _positionAroundBase(plan, font, buffer, i, j, adjust);
      i = j - 1;
    }
  }
}

/// `_hb_ot_shape_fallback_mark_position`.
void fallbackMarkPosition(
  ShapePlan plan,
  FontInstance font,
  Buffer buffer,
  bool adjustOffsetsWhenZeroing,
) {
  var start = 0;
  final count = buffer.len;
  for (var i = 1; i < count; i++) {
    if (!buffer.isUnicodeMark(i) &&
        !buffer.isHidden(i) &&
        !buffer.isDefaultIgnorable(i)) {
      _positionCluster(plan, font, buffer, start, i, adjustOffsetsWhenZeroing);
      start = i;
    }
  }
  _positionCluster(plan, font, buffer, start, count, adjustOffsetsWhenZeroing);
}

/// `_hb_ot_shape_fallback_kern`: the OpenType font functions provide no
/// kerning callback, so this is a no-op (as in HarfBuzz with hb-ot fonts).
void fallbackKern(ShapePlan plan, FontInstance font, Buffer buffer) {}

/// `_hb_ot_shape_fallback_spaces`.
void fallbackSpaces(ShapePlan plan, FontInstance font, Buffer buffer) {
  final horizontal = buffer.direction!.isHorizontal;
  for (var i = 0; i < buffer.len; i++) {
    if (!(buffer.isUnicodeSpace(i) && !buffer.ligated(i))) continue;
    if (buffer.invisible != 0 && buffer.cp[i] == buffer.invisible) {
      if (horizontal) {
        buffer.xAdvance[i] = _cdiv(font.xScale, 4);
      } else {
        buffer.yAdvance[i] = -_cdiv(font.yScale, 4);
      }
    }
    final spaceType = buffer.spaceFallbackType(i);
    switch (spaceType) {
      case SpaceType.em:
      case SpaceType.em2:
      case SpaceType.em3:
      case SpaceType.em4:
      case SpaceType.em5:
      case SpaceType.em6:
      case SpaceType.em16:
        if (horizontal) {
          buffer.xAdvance[i] = _cdiv(font.xScale + spaceType ~/ 2, spaceType);
        } else {
          buffer.yAdvance[i] = -_cdiv(font.yScale + spaceType ~/ 2, spaceType);
        }
      case SpaceType.fourEm18:
        if (horizontal) {
          buffer.xAdvance[i] = _cdiv(font.xScale * 4, 18);
        } else {
          buffer.yAdvance[i] = -_cdiv(font.yScale * 4, 18);
        }
      case SpaceType.figure:
        for (var u = 0x30; u <= 0x39; u++) {
          final g = font.nominalGlyph(u);
          if (g != null) {
            if (horizontal) {
              buffer.xAdvance[i] = font.hAdvance(g);
            } else {
              buffer.yAdvance[i] = font.vAdvance(g);
            }
            break;
          }
        }
      case SpaceType.punctuation:
        final g = font.nominalGlyph(0x2E) ?? font.nominalGlyph(0x2C);
        if (g != null) {
          if (horizontal) {
            buffer.xAdvance[i] = font.hAdvance(g);
          } else {
            buffer.yAdvance[i] = font.vAdvance(g);
          }
        }
      case SpaceType.narrow:
        if (horizontal) {
          buffer.xAdvance[i] = _cdiv(buffer.xAdvance[i], 2);
        } else {
          buffer.yAdvance[i] = _cdiv(buffer.yAdvance[i], 2);
        }
    }
  }
}
