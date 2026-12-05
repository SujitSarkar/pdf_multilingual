// Copyright 2026 Sujit Sarkar. Licensed under the Apache License, Version 2.0.
// Ported from HarfBuzz 15.2.0 (hb-ot-shape-normalize.cc, hb-ot-shape-normalize.hh), Old MIT License; see THIRD_PARTY_NOTICES.md.

import '../unicode/props.dart' as props;
import 'buffer.dart';
import 'font_instance.dart';
import 'plan.dart';
import 'shapers/shaper.dart';
import 'unicode_funcs.dart' as uf;

/// `HB_OT_SHAPE_MAX_COMBINING_MARKS`.
const int maxCombiningMarks = 32;

/// `hb_ot_shape_normalize_context_t`.
final class NormalizeContext {
  NormalizeContext(this.plan, this.buffer, this.font);

  final ShapePlan? plan;
  final Buffer buffer;
  final FontInstance font;

  /// `decompose_unicode`.
  static (int, int)? decomposeUnicode(NormalizeContext c, int ab) =>
      props.decompose(ab);

  /// `compose_unicode`.
  static int? composeUnicode(NormalizeContext c, int a, int b) {
    if (a == 0 || b == 0) return null;
    return props.compose(a, b);
  }

  (int, int)? decompose(int ab) {
    final f = plan?.shaper.decompose;
    return f != null ? f(this, ab) : decomposeUnicode(this, ab);
  }

  int? compose(int a, int b) {
    final f = plan?.shaper.compose;
    return f != null ? f(this, a, b) : composeUnicode(this, a, b);
  }
}

// The normalizer keeps the glyph index in var1 (`normalizer_glyph_index`).

void _setGlyph(Buffer b, int i, FontInstance font, int notFound) {
  b.var1[i] = font.nominalGlyph(b.cp[i]) ?? notFound;
}

void _outputChar(Buffer buffer, int unichar, int glyph) {
  buffer.var1[buffer.idx] = glyph;
  buffer.outputGlyph(unichar);
  uf.setUnicodePropsOut(buffer, buffer.outLen - 1);
}

void _nextChar(Buffer buffer, int glyph) {
  buffer.var1[buffer.idx] = glyph;
  buffer.nextGlyph();
}

int _decompose(NormalizeContext c, bool shortest, int ab) {
  final buffer = c.buffer;
  final font = c.font;
  final d = c.decompose(ab);
  if (d == null) return 0;
  final (a, b) = d;
  var bGlyph = 0;
  if (b != 0) {
    final g = font.nominalGlyph(b);
    if (g == null) return 0;
    bGlyph = g;
  }
  final ag = font.nominalGlyph(a);
  final hasA = ag != null;
  final aGlyph = ag ?? 0;
  if (shortest && hasA) {
    _outputChar(buffer, a, aGlyph);
    if (b != 0) {
      _outputChar(buffer, b, bGlyph);
      return 2;
    }
    return 1;
  }
  final ret = _decompose(c, shortest, a);
  if (ret != 0) {
    if (b != 0) {
      _outputChar(buffer, b, bGlyph);
      return ret + 1;
    }
    return ret;
  }
  if (hasA) {
    _outputChar(buffer, a, aGlyph);
    if (b != 0) {
      _outputChar(buffer, b, bGlyph);
      return 2;
    }
    return 1;
  }
  return 0;
}

void _decomposeCurrentCharacter(NormalizeContext c, bool shortest) {
  final buffer = c.buffer;
  final font = c.font;
  final u = buffer.cp[buffer.idx];
  final glyph = buffer.notFound;
  if (shortest) {
    final g = font.nominalGlyph(u);
    if (g != null) {
      _nextChar(buffer, g);
      return;
    }
  }
  if (_decompose(c, shortest, u) != 0) {
    buffer.skipGlyph();
    return;
  }
  if (!shortest) {
    final g = font.nominalGlyph(u);
    if (g != null) {
      _nextChar(buffer, g);
      return;
    }
  }
  if (buffer.isUnicodeSpace(buffer.idx)) {
    final spaceType = uf.spaceFallbackType(u);
    if (spaceType != uf.SpaceType.notSpace) {
      var spaceGlyph = font.nominalGlyph(0x0020) ?? 0;
      var ok = font.nominalGlyph(0x0020) != null;
      if (!ok) {
        spaceGlyph = buffer.invisible;
        ok = spaceGlyph != 0;
      }
      if (ok) {
        final i = buffer.idx;
        buffer.var2[i] = (buffer.var2[i] & 0xFFFF00FF) | (spaceType << 8);
        _nextChar(buffer, spaceGlyph);
        buffer.scratchFlags |= ScratchFlags.hasSpaceFallback;
        return;
      }
    }
  }
  if (u == 0x2011) {
    final other = font.nominalGlyph(0x2010);
    if (other != null) {
      _nextChar(buffer, other);
      return;
    }
  }
  _nextChar(buffer, glyph);
}

void _handleVariationSelectorCluster(NormalizeContext c, int end) {
  final buffer = c.buffer;
  final font = c.font;
  while (buffer.idx < end - 1 && buffer.successful) {
    if (uf.isVariationSelector(buffer.cp[buffer.idx + 1])) {
      final vg = font.variationGlyph(
        buffer.cp[buffer.idx],
        buffer.cp[buffer.idx + 1],
      );
      if (vg != null) {
        buffer.var1[buffer.idx] = vg;
        final unicode = buffer.cp[buffer.idx];
        buffer.replaceGlyphs(2, 1, [unicode]);
      } else {
        buffer.var1[buffer.idx] = 0;
        _setGlyph(buffer, buffer.idx, font, buffer.notFound);
        buffer.nextGlyph();
        buffer.scratchFlags |= ScratchFlags.hasVariationSelectorFallback;
        buffer.setVariationSelector(buffer.idx, true);
        if (buffer.notFoundVariationSelector != 0xFFFFFFFF) {
          buffer.clearDefaultIgnorable(buffer.idx);
        }
        _setGlyph(buffer, buffer.idx, font, buffer.notFound);
        buffer.nextGlyph();
      }
      while (buffer.idx < end &&
          buffer.successful &&
          uf.isVariationSelector(buffer.cp[buffer.idx])) {
        _setGlyph(buffer, buffer.idx, font, buffer.notFound);
        buffer.nextGlyph();
      }
    } else {
      _setGlyph(buffer, buffer.idx, font, buffer.notFound);
      buffer.nextGlyph();
    }
  }
  if (buffer.idx < end) {
    _setGlyph(buffer, buffer.idx, font, buffer.notFound);
    buffer.nextGlyph();
  }
}

void _decomposeMultiCharCluster(
  NormalizeContext c,
  int end,
  bool shortCircuit,
) {
  final buffer = c.buffer;
  for (var i = buffer.idx; i < end && buffer.successful; i++) {
    if (uf.isVariationSelector(buffer.cp[i])) {
      _handleVariationSelectorCluster(c, end);
      return;
    }
  }
  while (buffer.idx < end && buffer.successful) {
    _decomposeCurrentCharacter(c, shortCircuit);
  }
}

/// `_hb_ot_shape_normalize`.
void otShapeNormalize(ShapePlan plan, Buffer buffer, FontInstance font) {
  if (buffer.len == 0) return;
  var mode = plan.shaper.normalizationPreference;
  if (mode == NormalizationMode.auto) {
    mode = NormalizationMode.composedDiacritics;
  }
  final c = NormalizeContext(plan, buffer, font);
  final alwaysShortCircuit = mode == NormalizationMode.none;
  final mightShortCircuit =
      alwaysShortCircuit ||
      (mode != NormalizationMode.decomposed &&
          mode != NormalizationMode.composedDiacriticsNoShortCircuit);

  // First round, decompose.
  var count = buffer.len;
  var allSimple = true;
  buffer.clearOutput();
  buffer.idx = 0;
  do {
    var end = buffer.idx + 1;
    for (; end < count; end++) {
      if (buffer.isUnicodeMark(end)) break;
    }
    if (end < count) end--;
    if (mightShortCircuit) {
      // get_nominal_glyphs: stops at the first missing glyph.
      var done = 0;
      final n = end - buffer.idx;
      for (; done < n; done++) {
        final i = buffer.idx + done;
        final g = font.nominalGlyph(buffer.cp[i]);
        if (g == null) break;
        buffer.var1[i] = g;
      }
      if (!buffer.nextGlyphs(done)) break;
    }
    while (buffer.idx < end && buffer.successful) {
      _decomposeCurrentCharacter(c, mightShortCircuit);
    }
    if (buffer.idx == count || !buffer.successful) break;
    allSimple = false;
    end = buffer.idx + 1;
    for (; end < count; end++) {
      if (!buffer.isUnicodeMark(end)) break;
    }
    _decomposeMultiCharCluster(c, end, alwaysShortCircuit);
  } while (buffer.idx < count && buffer.successful);
  if (buffer.successful && buffer.outLen != count) allSimple = false;
  buffer.sync();

  // Second round, reorder (inplace).
  count = buffer.len;
  for (var i = 0; i < count; i++) {
    if (buffer.modifiedCombiningClass(i) == 0) continue;
    var end = i + 1;
    for (; end < count; end++) {
      if (buffer.modifiedCombiningClass(end) == 0) break;
    }
    if (end - i > maxCombiningMarks) {
      i = end;
      continue;
    }
    buffer.sort(
      i,
      end,
      (a, b) =>
          buffer.modifiedCombiningClass(a) - buffer.modifiedCombiningClass(b),
    );
    final rm = plan.shaper.reorderMarks;
    if (rm != null) rm(plan, buffer, i, end);
    i = end;
  }
  if ((buffer.scratchFlags & ScratchFlags.hasCgj) != 0) {
    for (var i = 1; i + 1 < count; i++) {
      if (buffer.cp[i] == 0x034F &&
          (buffer.modifiedCombiningClass(i + 1) == 0 ||
              buffer.modifiedCombiningClass(i - 1) <=
                  buffer.modifiedCombiningClass(i + 1))) {
        buffer.unhide(i);
      }
    }
  }

  // Third round, recompose.
  if (!allSimple &&
      buffer.successful &&
      (mode == NormalizationMode.composedDiacritics ||
          mode == NormalizationMode.composedDiacriticsNoShortCircuit)) {
    buffer.clearOutput();
    count = buffer.len;
    var starter = 0;
    buffer.nextGlyph();
    while (buffer.idx < count) {
      if (buffer.isUnicodeMark(buffer.idx)) {
        final prevCc = _outCc(buffer, buffer.outLen - 1);
        final curCc = buffer.modifiedCombiningClass(buffer.idx);
        if (starter == buffer.outLen - 1 || prevCc < curCc) {
          final composed = c.compose(
            buffer.oCp[starter],
            buffer.cp[buffer.idx],
          );
          if (composed != null) {
            final glyph = font.nominalGlyph(composed);
            if (glyph != null) {
              if (!buffer.nextGlyph()) break;
              buffer.mergeOutClusters(starter, buffer.outLen);
              buffer.outLen--;
              buffer.oCp[starter] = composed;
              buffer.oVar1[starter] = glyph;
              uf.setUnicodePropsOut(buffer, starter);
              continue;
            }
          }
        }
      }
      if (!buffer.nextGlyph()) break;
      if (_outCc(buffer, buffer.outLen - 1) == 0) starter = buffer.outLen - 1;
    }
    buffer.sync();
  }
}

int _outCc(Buffer b, int i) {
  final v = b.oVar2[i];
  return Gc.isMark(v & UProps.maskGenCat) ? (v & 0xFFFF) >> 8 : 0;
}
